// wallet-email-otp
// Sends and checks the 6-digit email code used when creating a SchatzWallet.
// Email aliases (name+tag@, Gmail dots) count as the same email (SQL 069).
// Codes are emailed with Twilio Email (same sender as gift card emails) and
// only a hash is stored. Signed-in users only.
//
//   POST { action: "start", destination }        -> { success }
//   POST { action: "check", destination, code }  -> { success }
//
// Secrets: TWILIO_API_KEY, TWILIO_API_SECRET, TWILIO_EMAIL_FROM (see sendEmail).
// Deploy with "Verify JWT" OFF (the function checks the session itself).

import { createClient } from "https://esm.sh/@supabase/supabase-js@2";

let cors: Record<string, string> = {};
function corsFor(req: Request): Record<string, string> {
  const asked = req.headers.get("Access-Control-Request-Headers");
  return {
    "Access-Control-Allow-Origin": "*",
    "Access-Control-Allow-Methods": "POST, OPTIONS",
    "Access-Control-Allow-Headers": asked ||
      "authorization, x-client-info, apikey, content-type, x-supabase-api-version",
    "Access-Control-Max-Age": "86400",
  };
}
function json(body: unknown, status = 200) {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...cors, "Content-Type": "application/json" },
  });
}

// ---- Twilio Email (https://comms.twilio.com/v1/Emails) ----
// Secrets: TWILIO_API_KEY + TWILIO_API_SECRET (or TWILIO_ACCOUNT_SID +
// TWILIO_AUTH_TOKEN), and TWILIO_EMAIL_FROM (an address on the domain
// authenticated in Twilio Email, e.g. contact@schatzapp.com).
async function sendEmail(
  to: string,
  subject: string,
  text: string,
  html: string,
): Promise<{ ok: boolean; status: number; detail: string }> {
  const user = Deno.env.get("TWILIO_API_KEY") || Deno.env.get("TWILIO_ACCOUNT_SID");
  const pass = Deno.env.get("TWILIO_API_SECRET") || Deno.env.get("TWILIO_AUTH_TOKEN");
  const from = Deno.env.get("TWILIO_EMAIL_FROM") || "contact@schatzapp.com";
  if (!user || !pass) return { ok: false, status: 0, detail: "Twilio keys missing" };
  const res = await fetch("https://comms.twilio.com/v1/Emails", {
    method: "POST",
    headers: {
      Authorization: `Basic ${btoa(`${user}:${pass}`)}`,
      "Content-Type": "application/json",
    },
    body: JSON.stringify({
      from: { address: from, name: "SchatzWallet" },
      to: [{ address: to }],
      content: { subject, html, text },
    }),
  });
  // 202 Accepted = queued for delivery.
  if (res.ok) return { ok: true, status: res.status, detail: "" };
  return { ok: false, status: res.status, detail: (await res.text()).slice(0, 300) };
}

const URL_ = Deno.env.get("SUPABASE_URL")!;
const admin = createClient(URL_, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!, {
  auth: { persistSession: false },
});
const LOGO =
  "https://thetechguydev.github.io/schatzapp/assets/assets/images/White_Interlocking_Hexagonal_S_Logo.png";
const CODE_MINUTES = 10;
const RESEND_SECONDS = 40;
const MAX_SENDS_PER_HOUR = 8;
const MAX_ATTEMPTS = 6;

async function sha256(s: string): Promise<string> {
  const d = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(s));
  return [...new Uint8Array(d)].map((b) => b.toString(16).padStart(2, "0")).join("");
}

function sixDigits(): string {
  const a = new Uint32Array(1);
  crypto.getRandomValues(a);
  return String(a[0] % 1000000).padStart(6, "0");
}

function html(code: string) {
  return `<!DOCTYPE html><html><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"></head>
<body style="margin:0;padding:0;background:#F4F1FA;">
<table role="presentation" width="100%" cellpadding="0" cellspacing="0" style="background:#F4F1FA;"><tr><td align="center" style="padding:24px 12px;">
<table role="presentation" width="520" cellpadding="0" cellspacing="0" style="max-width:520px;width:100%;background:#FFFFFF;border-radius:18px;">
<tr><td align="center" style="padding:26px 20px 8px;">
  <table role="presentation" cellpadding="0" cellspacing="0"><tr>
    <td style="background:#7B2FF7;border-radius:10px;width:40px;height:40px;text-align:center;vertical-align:middle;"><img src="${LOGO}" width="26" height="26" alt="S" style="display:block;margin:0 auto;border:0;"></td>
    <td style="padding-left:10px;font:700 22px Arial,sans-serif;color:#141432;">Schatz<span style="color:#7B2FF7;">Wallet</span></td>
  </tr></table>
</td></tr>
<tr><td align="center" style="padding:12px 28px 4px;font:800 22px Arial,sans-serif;color:#141432;">Verify your email</td></tr>
<tr><td align="center" style="padding:6px 28px 18px;font:15px/1.5 Arial,sans-serif;color:#4B4B63;">Enter this code in SchatzApp to continue creating your SchatzWallet.</td></tr>
<tr><td align="center" style="padding:0 28px 18px;">
  <div style="display:inline-block;background:#F1EBFD;border-radius:14px;padding:14px 26px;font:800 34px Arial,sans-serif;letter-spacing:8px;color:#141432;">${code}</div>
</td></tr>
<tr><td align="center" style="padding:0 28px 28px;font:13px/1.5 Arial,sans-serif;color:#8A8AA0;">The code expires in ${CODE_MINUTES} minutes. If you did not ask for it, you can ignore this email. Never share this code with anyone.</td></tr>
</table></td></tr></table></body></html>`;
}

// Checks the domain accepts email (MX records), using DNS over HTTPS.
// If the lookup itself fails, the email is allowed rather than blocked.
async function domainTakesMail(domain: string): Promise<boolean> {
  try {
    const r = await fetch(`https://dns.google/resolve?name=${encodeURIComponent(domain)}&type=MX`, {
      headers: { accept: "application/dns-json" },
    });
    if (!r.ok) return true;
    const j = await r.json();
    if (j.Status === 3) return false; // the domain does not exist
    return Array.isArray(j.Answer) && j.Answer.some((a: any) => a.type === 15);
  } catch {
    return true;
  }
}

Deno.serve(async (req) => {
  cors = corsFor(req);
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  if (req.method !== "POST") return json({ success: false, error: "Not found" }, 404);

  // Who is asking?
  const userClient = createClient(URL_, Deno.env.get("SUPABASE_ANON_KEY")!, {
    global: { headers: { Authorization: req.headers.get("Authorization") ?? "" } },
    auth: { persistSession: false },
  });
  const { data: { user } } = await userClient.auth.getUser();
  if (!user) return json({ success: false, error: "Please sign in" }, 401);

  const b = await req.json().catch(() => ({}));
  const action = String(b.action ?? "");
  // "name+anything@x.com" reaches the same inbox as "name@x.com", so the
  // +part is dropped: the code goes to, and is checked for, the plain address.
  const typed = String(b.destination ?? "").trim().toLowerCase();
  const at = typed.lastIndexOf("@");
  const email = at > 0
    ? `${typed.slice(0, at).split("+")[0]}@${typed.slice(at + 1)}`
    : typed;
  if (!/^[^\s@+]+@[^\s@]+\.[^\s@]+$/.test(email) || email.length > 254) {
    return json({ success: false, error: "Enter a valid email address" }, 400);
  }

  const { data: row } = await admin.from("wallet_email_codes").select("*")
    .eq("user_id", user.id).maybeSingle();

  if (action === "start") {
    // Already used by another person's wallet?
    // Aliases count too: name+1@, and dots in Gmail (SQL 069).
    const { data: taken, error: takenErr } = await admin.rpc("wallet_email_taken", {
      p_email: email,
      p_user: user.id,
    });
    let inUse = taken === true;
    if (takenErr) {
      console.error("wallet_email_taken", takenErr.message);
      const { data: rows } = await admin.from("wallets").select("user_id")
        .ilike("email", email).neq("user_id", user.id).limit(1);
      inUse = (rows ?? []).length > 0;
    }
    if (inUse) {
      return json({ success: false, error: "This email is already used by another wallet. Use a different email." }, 409);
    }
    // A real email domain: it must accept mail (has MX records).
    if (!(await domainTakesMail(email.split("@")[1]))) {
      return json({ success: false, error: "Enter a real email address (for example name@gmail.com)." }, 400);
    }
    const now = Date.now();
    if (row) {
      const since = (now - new Date(row.sent_at).getTime()) / 1000;
      if (since < RESEND_SECONDS) {
        return json({ success: false, error: `Please wait ${Math.ceil(RESEND_SECONDS - since)}s` }, 429);
      }
      const inHour = now - new Date(row.hour_start).getTime() < 3600 * 1000;
      if (inHour && row.sends_hour >= MAX_SENDS_PER_HOUR) {
        return json({ success: false, error: "Too many codes. Try again in an hour." }, 429);
      }
    }
    const code = sixDigits();
    const sent = await sendEmail(
      email,
      `${code} is your SchatzWallet code`,
      `Your SchatzWallet code is ${code}. It expires in ${CODE_MINUTES} minutes. Never share it with anyone.`,
      html(code),
    );
    if (!sent.ok) {
      console.error("twilio email error", sent.status, sent.detail);
      return json({
        success: false,
        error: sent.status === 0
          ? "Email is not set up"
          : `Email could not be sent (Twilio ${sent.status})`,
        detail: sent.detail,
      }, sent.status === 0 ? 500 : 502);
    }
    console.log("wallet email code sent", user.id, email.replace(/^(.).*@/, "$1***@"));
    const inHour = row && now - new Date(row.hour_start).getTime() < 3600 * 1000;
    await admin.from("wallet_email_codes").upsert({
      user_id: user.id,
      email,
      code_hash: await sha256(`${user.id}:${email}:${code}`),
      expires_at: new Date(now + CODE_MINUTES * 60 * 1000).toISOString(),
      attempts: 0,
      sent_at: new Date(now).toISOString(),
      sends_hour: inHour ? row.sends_hour + 1 : 1,
      hour_start: inHour ? row.hour_start : new Date(now).toISOString(),
      verified_at: null,
    });
    return json({ success: true });
  }

  if (action === "check") {
    const code = String(b.code ?? "").trim();
    if (!/^\d{6}$/.test(code)) return json({ success: false, error: "Enter the 6-digit code" });
    if (!row || row.email !== email) return json({ success: false, error: "Send a new code" });
    if (new Date(row.expires_at).getTime() < Date.now()) {
      return json({ success: false, error: "This code has expired. Send a new one." });
    }
    if (row.attempts >= MAX_ATTEMPTS) {
      return json({ success: false, error: "Too many tries. Send a new code." });
    }
    const ok = row.code_hash === await sha256(`${user.id}:${email}:${code}`);
    await admin.from("wallet_email_codes").update(
      ok
        ? { verified_at: new Date().toISOString(), expires_at: new Date().toISOString() }
        : { attempts: row.attempts + 1 },
    ).eq("user_id", user.id);
    return json(ok ? { success: true } : { success: false, error: "Wrong code" });
  }

  return json({ success: false, error: "Unknown action" }, 400);
});
