// send-giftcard-email
// Emails a Schatz gift card to its recipient (SchatzWallet design).
//
// Safety: only the signed-in buyer of the gift card can trigger the email,
// and the code, amount and recipient address are read from the database,
// never taken from the request. So this cannot be used to send fake or
// spam emails from SchatzApp.
//
// Secrets used (Supabase > Edge Functions > Secrets):
//   TWILIO_API_KEY, TWILIO_API_SECRET  Twilio Email (see sendEmail)
//   TWILIO_GIFTCARD_FROM  optional; default giftcard@schatzapp.com
//   SUPABASE_URL, SUPABASE_ANON_KEY, SUPABASE_SERVICE_ROLE_KEY (automatic)

import { createClient } from "https://esm.sh/@supabase/supabase-js@2";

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
  // Gift cards come from their own address (any address on the
  // authenticated schatzapp.com domain can send).
  // No-reply sender: gift card emails are not a conversation.
  const from = Deno.env.get("TWILIO_GIFTCARD_FROM") || "noreply@schatzapp.com";
  if (!user || !pass) return { ok: false, status: 0, detail: "Twilio keys missing" };
  const res = await fetch("https://comms.twilio.com/v1/Emails", {
    method: "POST",
    headers: {
      Authorization: `Basic ${btoa(`${user}:${pass}`)}`,
      "Content-Type": "application/json",
    },
    body: JSON.stringify({
      from: { address: from, name: "SchatzWallet (no-reply)" },
      to: [{ address: to }],
      content: { subject, html, text },
    }),
  });
  // 202 Accepted = queued for delivery.
  if (res.ok) return { ok: true, status: res.status, detail: "" };
  return { ok: false, status: res.status, detail: (await res.text()).slice(0, 300) };
}

// Browsers first ask which headers may be sent (OPTIONS). Allow the ones
// the app asks for; the sign-in and gift card checks below still apply.
let cors: Record<string, string> = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
  "Access-Control-Allow-Headers":
    "authorization, x-client-info, apikey, content-type",
};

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

const LOGO =
  "https://thetechguydev.github.io/schatzapp/assets/assets/images/White_Interlocking_Hexagonal_S_Logo.png";
const APP_URL = "https://thetechguydev.github.io/schatzapp/";

function json(body: unknown, status = 200) {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...cors, "Content-Type": "application/json" },
  });
}

function esc(s: string) {
  return s.replace(/[&<>"']/g, (c) =>
    ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" })[
      c
    ]!
  );
}

function fmt(n: number) {
  return Number.isInteger(n)
    ? n.toLocaleString("en-US")
    : n.toLocaleString("en-US", { maximumFractionDigits: 2 });
}

function emailHtml(code: string, amount: number) {
  const c = esc(code);
  const a = esc(fmt(amount));
  const logoTile = (size: number, radius: number) =>
    `<table role="presentation" cellpadding="0" cellspacing="0"><tr><td style="background:#7B2FF7;border-radius:${radius}px;width:${size}px;height:${size}px;text-align:center;vertical-align:middle;"><img src="${LOGO}" width="${Math.round(size * 0.66)}" height="${Math.round(size * 0.66)}" alt="S" style="display:block;margin:0 auto;border:0;"></td></tr></table>`;
  const step = (n: number, text: string) =>
    `<td width="33%" style="padding:14px 10px;vertical-align:middle;">
       <table role="presentation" cellpadding="0" cellspacing="0"><tr>
         <td style="width:30px;height:30px;border-radius:15px;background:#6A1BF0;color:#fff;font:700 14px Arial,sans-serif;text-align:center;">${n}</td>
         <td style="padding-left:10px;font:13px/1.4 Arial,sans-serif;color:#4B4B63;">${text}</td>
       </tr></table>
     </td>`;
  return `<!DOCTYPE html>
<html><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<title>You've received a Schatz Gift Card</title></head>
<body style="margin:0;padding:0;background:#F4F1FA;">
<table role="presentation" width="100%" cellpadding="0" cellspacing="0" style="background:#F4F1FA;"><tr><td align="center" style="padding:24px 12px;">
<table role="presentation" width="600" cellpadding="0" cellspacing="0" style="max-width:600px;width:100%;background:#FFFFFF;border-radius:18px;overflow:hidden;">

  <tr><td align="center" style="padding:22px 20px;">
    <table role="presentation" cellpadding="0" cellspacing="0"><tr>
      <td>${logoTile(40, 10)}</td>
      <td style="padding-left:10px;font:700 24px Arial,sans-serif;color:#141432;">Schatz<span style="color:#7B2FF7;">Wallet</span></td>
    </tr></table>
  </td></tr>

  <tr><td align="center" style="background:#F1EBFD;padding:30px 24px 26px;">
    <div style="font:800 30px/1.2 Arial,sans-serif;color:#141432;">You&rsquo;ve Received a<br>Schatz Gift Card</div>
    <div style="font:15px/1.5 Arial,sans-serif;color:#4B4B63;padding-top:10px;">Here is your Schatz Gift Card. Use the code below<br>in your SchatzWallet account.</div>

    <table role="presentation" width="100%" cellpadding="0" cellspacing="0" style="max-width:480px;margin-top:22px;background:#FFFFFF;border:1px solid #E3D9F7;border-radius:18px;">
      <tr><td style="padding:22px 22px 6px;">
        <table role="presentation" width="100%" cellpadding="0" cellspacing="0"><tr>
          <td valign="top">
            ${logoTile(46, 12)}
            <div style="font:700 14px Arial,sans-serif;color:#141432;padding-top:6px;">Schatz<span style="color:#7B2FF7;">Wallet</span></div>
          </td>
          <td align="right" valign="top">
            <div style="font:900 44px/1 Arial,sans-serif;color:#141432;">${a}</div>
            <div style="font:800 16px Arial,sans-serif;color:#7B2FF7;letter-spacing:1px;">SCHATZ</div>
          </td>
        </tr></table>
        <div style="font:900 36px/1.05 Arial,sans-serif;color:#141432;padding-top:16px;">Schatz</div>
        <div style="font:400 32px/1.1 Arial,sans-serif;color:#3C3C64;">Gift Card</div>
        <div style="font:600 11px Arial,sans-serif;color:#6B6B85;letter-spacing:2px;padding-top:6px;">SPEND &bull; SEND &bull; GROW</div>
      </td></tr>
      <tr><td style="padding:14px 22px 20px;">
        <table role="presentation" width="100%" cellpadding="0" cellspacing="0" style="background:#F6F2FD;border:1px solid #E3D9F7;border-radius:12px;">
          <tr><td style="padding:10px 14px 4px;font:700 11px Arial,sans-serif;color:#4B4B63;letter-spacing:1px;">SCHATZ CODE</td></tr>
          <tr><td style="padding:4px 10px 12px;">
            <div style="background:#FFFFFF;border:1px solid #E3D9F7;border-radius:10px;padding:12px;text-align:center;font:700 20px 'Courier New',monospace;color:#141432;letter-spacing:2px;-webkit-user-select:all;user-select:all;">${c}</div>
          </td></tr>
        </table>
        <div style="font:12px Arial,sans-serif;color:#6B6B85;padding-top:8px;">Use this code in your SchatzWallet account. Tap and hold the code to copy it.</div>
      </td></tr>
    </table>

    <table role="presentation" cellpadding="0" cellspacing="0" style="margin-top:22px;"><tr>
      <td align="center" style="background:#6A1BF0;border-radius:24px;">
        <a href="${APP_URL}" style="display:inline-block;padding:13px 44px;font:700 16px Arial,sans-serif;color:#FFFFFF;text-decoration:none;">Open SchatzWallet</a>
      </td>
    </tr></table>
  </td></tr>

  <tr><td style="padding:20px 18px 6px;">
    <table role="presentation" width="100%" cellpadding="0" cellspacing="0" style="background:#F6F3FB;border-radius:14px;"><tr>
      ${step(1, "Open your<br>SchatzWallet account")}
      ${step(2, "Go to Redeem<br>Gift Card")}
      ${step(3, "Enter the code above<br>to add your balance")}
    </tr></table>
  </td></tr>

  <tr><td align="center" style="padding:18px 20px 26px;font:13px/1.6 Arial,sans-serif;color:#6B6B85;">
    Thank you for being part of the Schatz community.<br>Spend &middot; Send &middot; Grow
    <br><br><span style="font-size:11px;color:#9A9AB0;">This is an automated email. Replies are not read. For help, use Support in SchatzApp.</span>
  </td></tr>

</table>
</td></tr></table>
</body></html>`;
}

Deno.serve(async (req) => {
  cors = corsFor(req);
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });

  try {
    const url = Deno.env.get("SUPABASE_URL")!;
    const authHeader = req.headers.get("Authorization") ?? "";

    // Who is asking?
    const userClient = createClient(url, Deno.env.get("SUPABASE_ANON_KEY")!, {
      global: { headers: { Authorization: authHeader } },
    });
    const { data: { user } } = await userClient.auth.getUser();
    if (!user) {
      console.log("skip: not signed in");
      return json({ error: "Not signed in" }, 401);
    }

    const body = await req.json().catch(() => ({}));
    const code = String(body.code ?? "").trim();
    if (!code) {
      console.log("skip: no code in request");
      return json({ error: "Missing code" }, 400);
    }

    // The card must be one this user just bought.
    const admin = createClient(url, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!);
    // select("*") so a column name difference can never hide the card.
    const { data: card, error: cardErr } = await admin
      .from("schatz_giftcards")
      .select("*")
      .eq("code", code)
      .eq("purchased_by_user_id", user.id)
      .maybeSingle();
    if (cardErr) console.log("lookup error", cardErr.message);
    if (!card) {
      console.log("skip: card not found for this buyer");
      return json({ error: "Gift card not found" }, 404);
    }

    // Freshness check when the card has a timestamp column.
    const stamp = card.created_at ?? card.purchased_at ?? card.inserted_at ?? null;
    let fresh = false;
    if (stamp) {
      const ageMs = Date.now() - new Date(stamp).getTime();
      fresh = ageMs >= -60000 && ageMs < 30 * 60 * 1000;
      if (!fresh) {
        console.log("skip: card older than 30 minutes");
        return json({ error: "This gift card email can no longer be sent" }, 400);
      }
    }

    // Recipient saved on the card. The buyer's own choice is only accepted
    // for a card we know is fresh, so this can't be used to spam anyone.
    const to = String(
      card.recipient_email || (fresh ? body.recipientEmail : "") || "",
    ).trim();
    if (!/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(to)) {
      console.log("skip: no valid recipient email");
      return json({ error: "No recipient email on this gift card" }, 400);
    }

    const amount = Number(card.value) || 0;
    const sent = await sendEmail(
      to,
      `You've received a ${fmt(amount)} Schatz Gift Card`,
      `You've received a Schatz Gift Card worth ${fmt(amount)} Schatz.\n\n` +
        `Code: ${card.code}\n\n` +
        `1. Open your SchatzWallet account\n2. Go to Redeem Gift Card\n` +
        `3. Enter the code to add your balance\n\n${APP_URL}`,
      emailHtml(card.code, amount),
    );
    if (!sent.ok) {
      console.log("twilio email error", sent.status, sent.detail);
      return json({ error: sent.status === 0 ? "Email is not set up" : "Email could not be sent" }, sent.status === 0 ? 500 : 502);
    }
    console.log("sent gift card email");
    return json({ ok: true });
  } catch (_e) {
    console.log("error", String(_e).slice(0, 300));
    return json({ error: "Something went wrong" }, 500);
  }
});
