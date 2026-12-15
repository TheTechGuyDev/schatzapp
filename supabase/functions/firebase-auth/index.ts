// firebase-auth: SMS codes come from Firebase (cheaper than Twilio); the
// account itself stays on Supabase. Deploy with "Verify JWT" OFF.
//
//   POST /firebase-auth/check         { phone }      is this number suspended? (before any SMS)
//   POST /firebase-auth/login         { id_token }   Firebase confirmed the number -> Supabase session
//   POST /firebase-auth/change-phone  { id_token }   signed-in user moves to the confirmed number
//
// The Firebase ID token is checked against Google's public keys for the
// "schatzapp-new" project, so nobody can fake a confirmed number.
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
import { createRemoteJWKSet, jwtVerify } from "https://esm.sh/jose@5.9.6";

const URL_ = Deno.env.get("SUPABASE_URL")!;
const ANON = Deno.env.get("SUPABASE_ANON_KEY")!;
const SERVICE = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;
const FIREBASE_PROJECT = Deno.env.get("FIREBASE_PROJECT_ID") || "schatzapp-new";
const MAX_TOKEN_AGE_SEC = 10 * 60; // the code must have been confirmed in the last 10 minutes

const admin = createClient(URL_, SERVICE, { auth: { persistSession: false } });
const JWKS = createRemoteJWKSet(
  new URL("https://www.googleapis.com/service_accounts/v1/jwk/securetoken@system.gserviceaccount.com"),
);

const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type, x-supabase-api-version",
  "Access-Control-Max-Age": "86400",
};
const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), { status, headers: { ...cors, "Content-Type": "application/json" } });

class Fail extends Error {
  constructor(public msg: string, public code = 400) {
    super(msg);
  }
}

const SUSPENDED = "Your account has been suspended. Contact support if you think this is a mistake.";
const digits = (p: string) => String(p ?? "").replace(/\D/g, "");

/** Phone number Firebase confirmed (digits only, e.g. 2347011803036). */
async function confirmedPhone(idToken: string): Promise<string> {
  if (!idToken || typeof idToken !== "string") throw new Fail("Missing code confirmation");
  try {
    const { payload } = await jwtVerify(idToken, JWKS, {
      issuer: `https://securetoken.google.com/${FIREBASE_PROJECT}`,
      audience: FIREBASE_PROJECT,
    });
    const authTime = Number(payload.auth_time ?? 0);
    if (!authTime || Date.now() / 1000 - authTime > MAX_TOKEN_AGE_SEC) {
      throw new Fail("This code has expired. Tap Resend.");
    }
    const phone = digits(String((payload as any).phone_number ?? ""));
    if (phone.length < 7) throw new Fail("Could not confirm this number");
    return phone;
  } catch (e) {
    if (e instanceof Fail) throw e;
    console.error("firebase token rejected", String(e));
    throw new Fail("Could not confirm the code. Please try again.", 401);
  }
}

async function userByPhone(phone: string): Promise<{ id: string; banned: boolean } | null> {
  const { data, error } = await admin.rpc("_fa_user_by_phone", { p_phone: phone });
  if (error) {
    console.error("phone lookup failed", error.message);
    throw new Fail("Could not sign in. Please try again.", 500);
  }
  const row = Array.isArray(data) ? data[0] : data;
  return row?.id ? { id: row.id, banned: row.banned === true } : null;
}

function strongPassword(): string {
  const b = crypto.getRandomValues(new Uint8Array(32));
  return btoa(String.fromCharCode(...b)).replace(/[^A-Za-z0-9]/g, "").slice(0, 40) + "Aa1!";
}

async function check(b: any) {
  const phone = digits(b.phone);
  if (phone.length < 7) throw new Fail("That phone number is not valid. Check the country and number.");
  const u = await userByPhone(phone);
  return { success: true, banned: !!u?.banned, message: u?.banned ? SUSPENDED : undefined };
}

async function login(b: any) {
  const phone = await confirmedPhone(String(b.id_token ?? ""));
  let u = await userByPhone(phone);
  if (u?.banned) return json({ success: false, banned: true, message: SUSPENDED, code: "user_banned" }, 403);

  // New number: create the SchatzApp account (same as a first SMS sign-in before).
  if (!u) {
    const { data, error } = await admin.auth.admin.createUser({ phone, phone_confirm: true });
    if (error || !data.user) {
      console.error("create user failed", error?.message);
      throw new Fail("Could not create your account. Please try again.", 500);
    }
    u = { id: data.user.id, banned: false };
  }

  // A one-time password, used right away to open a normal Supabase session.
  const password = strongPassword();
  const { error: upErr } = await admin.auth.admin.updateUserById(u.id, { password, phone_confirm: true });
  if (upErr) {
    console.error("set password failed", upErr.message);
    throw new Fail("Could not sign in. Please try again.", 500);
  }
  const r = await fetch(`${URL_}/auth/v1/token?grant_type=password`, {
    method: "POST",
    headers: { apikey: ANON, Authorization: `Bearer ${ANON}`, "Content-Type": "application/json" },
    body: JSON.stringify({ phone, password }),
  });
  const s = await r.json().catch(() => ({}));
  if (!r.ok || !s?.refresh_token) {
    const t = JSON.stringify(s).toLowerCase();
    if (t.includes("banned")) return json({ success: false, banned: true, message: SUSPENDED, code: "user_banned" }, 403);
    console.error("password grant failed", r.status, JSON.stringify(s).slice(0, 300));
    throw new Fail("Could not sign in. Please try again.", 500);
  }
  return { success: true, refresh_token: s.refresh_token, access_token: s.access_token, user_id: u.id };
}

async function changePhone(req: Request, b: any) {
  const jwt = (req.headers.get("Authorization") ?? "").replace(/^Bearer\s+/i, "");
  const { data: me } = await admin.auth.getUser(jwt);
  if (!me?.user) throw new Fail("Please sign in", 401);
  const phone = await confirmedPhone(String(b.id_token ?? ""));
  const other = await userByPhone(phone);
  if (other && other.id !== me.user.id) throw new Fail("This number is already used by another account");
  const { error } = await admin.auth.admin.updateUserById(me.user.id, { phone, phone_confirm: true });
  if (error) {
    console.error("change phone failed", error.message);
    throw new Fail("Could not change your number. Please try again.", 500);
  }
  await admin.from("profiles").update({ phone_number: phone }).eq("id", me.user.id);
  return { success: true, phone };
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  try {
    const path = new URL(req.url).pathname.replace(/^.*\/firebase-auth/, "") || "/";
    const b = req.method === "POST" ? await req.json().catch(() => ({})) : {};
    if (req.method === "POST" && path === "/check") return json(await check(b));
    if (req.method === "POST" && path === "/login") {
      const out = await login(b);
      return out instanceof Response ? out : json(out);
    }
    if (req.method === "POST" && path === "/change-phone") return json(await changePhone(req, b));
    return json({ success: false, message: "Not found" }, 404);
  } catch (e) {
    if (e instanceof Fail) return json({ success: false, message: e.msg }, e.code);
    console.error("firebase-auth error", String(e));
    return json({ success: false, message: "Something went wrong. Please try again." }, 500);
  }
});
