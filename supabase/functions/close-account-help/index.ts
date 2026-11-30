// close-account-help
// Lets someone temporarily lock an account whose phone was lost/stolen,
// with a code texted to one of that account's trusted contacts.
//
// Actions (POST JSON):
//   { action: "lookup", phone }                  -> { contacts: [{slot, masked}] }
//   { action: "send", phone, slot, reason }      -> { request_id }
//   { action: "verify", request_id, code }       -> { ok: true }
//
// Secrets (Supabase > Edge Functions > Secrets):
//   TWILIO_ACCOUNT_SID, TWILIO_AUTH_TOKEN, and either
//   TWILIO_MESSAGING_SERVICE_SID (same as Auth > Phone provider) or TWILIO_FROM
// SUPABASE_URL and SUPABASE_SERVICE_ROLE_KEY are provided automatically.

import { createClient } from "https://esm.sh/@supabase/supabase-js@2.45.4";

const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers":
    "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

const admin = createClient(
  Deno.env.get("SUPABASE_URL")!,
  Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!,
  { auth: { persistSession: false } },
);

const CODE_MINUTES = 10;
const MAX_ATTEMPTS = 5;
const MAX_SENDS_PER_TARGET_HOUR = 3;
const MAX_SENDS_PER_IP_HOUR = 10;
const LOCK_DURATION = "720h"; // 30 days; support can unlock sooner.

function reply(body: unknown, status = 200) {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...cors, "Content-Type": "application/json" },
  });
}

const fail = (msg: string, status = 400) => reply({ error: msg }, status);
const digits = (v: unknown) => String(v ?? "").replace(/\D/g, "");

function mask(d: string) {
  if (d.length < 6) return "****";
  return `+${d.slice(0, 3)} ${"*".repeat(Math.max(3, d.length - 7))}${d.slice(-4)}`;
}

async function sha256(text: string) {
  const buf = await crypto.subtle.digest(
    "SHA-256",
    new TextEncoder().encode(text),
  );
  return Array.from(new Uint8Array(buf))
    .map((b) => b.toString(16).padStart(2, "0"))
    .join("");
}

function sixDigits() {
  const a = new Uint32Array(1);
  crypto.getRandomValues(a);
  return String(a[0] % 1_000_000).padStart(6, "0");
}

async function findTarget(phone: string) {
  // Match on digits only; profiles may store "+234 801..." or "234801...".
  const last = phone.slice(-9);
  const { data, error } = await admin
    .from("profiles")
    .select("id, phone_number")
    .ilike("phone_number", `%${last}%`)
    .limit(20);
  if (error) throw error;
  const hit = (data ?? []).find((r) => digits(r.phone_number) === phone);
  return hit?.id as string | undefined;
}

async function contactsFor(userId: string) {
  const { data } = await admin
    .from("trusted_contacts")
    .select("contact1, contact2")
    .eq("user_id", userId)
    .maybeSingle();
  return data as { contact1: string; contact2: string } | null;
}

async function sendSms(to: string, body: string) {
  const sid = Deno.env.get("TWILIO_ACCOUNT_SID");
  const token = Deno.env.get("TWILIO_AUTH_TOKEN");
  const service = Deno.env.get("TWILIO_MESSAGING_SERVICE_SID");
  const from = Deno.env.get("TWILIO_FROM");
  if (!sid || !token || (!service && !from)) {
    throw new Error("SMS is not set up yet");
  }
  const params: Record<string, string> = { To: `+${to}`, Body: body };
  if (service) params.MessagingServiceSid = service;
  else params.From = from!;
  const res = await fetch(
    `https://api.twilio.com/2010-04-01/Accounts/${sid}/Messages.json`,
    {
      method: "POST",
      headers: {
        Authorization: "Basic " + btoa(`${sid}:${token}`),
        "Content-Type": "application/x-www-form-urlencoded",
      },
      body: new URLSearchParams(params),
    },
  );
  if (!res.ok) {
    console.error("twilio", res.status, await res.text());
    throw new Error("Could not send the SMS. Try again later.");
  }
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  if (req.method !== "POST") return fail("Method not allowed", 405);

  let body: Record<string, unknown>;
  try {
    body = await req.json();
  } catch {
    return fail("Invalid request");
  }
  const ip = (req.headers.get("x-forwarded-for") ?? "").split(",")[0].trim();

  try {
    const action = String(body.action ?? "");

    if (action === "lookup") {
      const phone = digits(body.phone);
      if (phone.length < 8) return fail("Enter the account phone number");
      const target = await findTarget(phone);
      if (!target) return fail("No SchatzApp account uses this number");
      const c = await contactsFor(target);
      if (!c) return reply({ contacts: [] });
      return reply({
        contacts: [
          { slot: 1, masked: mask(c.contact1) },
          { slot: 2, masked: mask(c.contact2) },
        ],
      });
    }

    if (action === "send") {
      const phone = digits(body.phone);
      const slot = Number(body.slot);
      if (slot !== 1 && slot !== 2) return fail("Choose a trusted contact");
      const target = await findTarget(phone);
      if (!target) return fail("No SchatzApp account uses this number");
      const c = await contactsFor(target);
      if (!c) return fail("This account has no trusted contacts set up");

      const hourAgo = new Date(Date.now() - 3600_000).toISOString();
      const { count: perTarget } = await admin
        .from("account_lock_requests")
        .select("id", { count: "exact", head: true })
        .eq("target_user", target)
        .gte("created_at", hourAgo);
      if ((perTarget ?? 0) >= MAX_SENDS_PER_TARGET_HOUR) {
        return fail("Too many codes sent. Try again in an hour.", 429);
      }
      if (ip) {
        const { count: perIp } = await admin
          .from("account_lock_requests")
          .select("id", { count: "exact", head: true })
          .eq("requester_ip", ip)
          .gte("created_at", hourAgo);
        if ((perIp ?? 0) >= MAX_SENDS_PER_IP_HOUR) {
          return fail("Too many requests. Try again later.", 429);
        }
      }

      const id = crypto.randomUUID();
      const code = sixDigits();
      const reason = String(body.reason ?? "").slice(0, 120);
      const { error } = await admin.from("account_lock_requests").insert({
        id,
        target_user: target,
        slot,
        reason,
        code_hash: await sha256(`${id}:${code}`),
        expires_at: new Date(Date.now() + CODE_MINUTES * 60_000).toISOString(),
        requester_ip: ip || null,
      });
      if (error) throw error;

      const to = slot === 1 ? c.contact1 : c.contact2;
      await sendSms(
        to,
        `SchatzApp: someone is asking to lock the account +${phone} because "${reason}". ` +
          `Only if you know and trust them, give them this code: ${code}. ` +
          `It expires in ${CODE_MINUTES} minutes.`,
      );
      return reply({ request_id: id });
    }

    if (action === "verify") {
      const id = String(body.request_id ?? "");
      const code = digits(body.code);
      if (!id || code.length !== 6) return fail("Enter the 6-digit code");

      const { data: r } = await admin
        .from("account_lock_requests")
        .select("id, target_user, code_hash, attempts, expires_at, used_at")
        .eq("id", id)
        .maybeSingle();
      if (!r) return fail("Request not found. Send a new code.");
      if (r.used_at) return fail("This code was already used");
      if (new Date(r.expires_at).getTime() < Date.now()) {
        return fail("The code has expired. Send a new one.");
      }
      if (r.attempts >= MAX_ATTEMPTS) {
        return fail("Too many wrong tries. Send a new code.", 429);
      }

      if ((await sha256(`${id}:${code}`)) !== r.code_hash) {
        await admin
          .from("account_lock_requests")
          .update({ attempts: r.attempts + 1 })
          .eq("id", id);
        return fail("Wrong code");
      }

      await admin
        .from("account_lock_requests")
        .update({ used_at: new Date().toISOString() })
        .eq("id", id);

      const { error: banErr } = await admin.auth.admin.updateUserById(
        r.target_user,
        { ban_duration: LOCK_DURATION },
      );
      if (banErr) throw banErr;
      await admin
        .from("profiles")
        .update({ locked_by_close_account_at: new Date().toISOString() })
        .eq("id", r.target_user);

      return reply({ ok: true });
    }

    return fail("Unknown action");
  } catch (e) {
    console.error(e);
    return fail(e instanceof Error ? e.message : "Something went wrong", 500);
  }
});
