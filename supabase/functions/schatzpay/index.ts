// schatzpay
// SchatzPay payment gateway: merchant API, checkout page actions, in-app
// approval, refunds and webhooks. Payments come from SchatzWallet only.
//
// Deploy with "Verify JWT" OFF (the checkout page is public). Every action
// below checks who is calling by itself.
//
// MERCHANT API (header  Authorization: Bearer sk_live_...)
//   POST /schatzpay/initialize   { amount, reference, description?, callback_url?,
//                                  customer_email?, metadata? }   amount in NGN
//        -> { status, data: { checkout_url, code, reference } }
//   GET  /schatzpay/verify/<reference>
//        -> { status, data: { reference, status, amount, fee, paid_at, ... } }
//   POST /schatzpay/refund       { reference, amount?, reason? }
//
// CHECKOUT PAGE (public)
//   GET  /schatzpay/checkout/<code>                 payment details
//   GET  /schatzpay/checkout/<code>/status          status + redirect url
//   POST /schatzpay/checkout/<code>/web/start       { account, pin }  -> code sent to app
//   POST /schatzpay/checkout/<code>/web/confirm     { approval_id, code }
//   POST /schatzpay/checkout/<code>/app/request     { account }  -> card shown in app
//
// SCHATZAPP (header Authorization: Bearer <user session>)
//   POST /schatzpay/app/approve  { approval_id }   (wallet PIN checked in the app first)
//   POST /schatzpay/app/decline  { approval_id }
//
// MERCHANT DASHBOARD (user session)
//   POST /schatzpay/dashboard/refund  { payment_id, amount, reason? }
//   POST /schatzpay/dashboard/test-webhook { merchant_id }
//   POST /schatzpay/dashboard/create-link  { merchant_id, amount, description?, reference? }
//
// WEBHOOKS: POST to the merchant's URL with header
//   x-schatzpay-signature: hex HMAC-SHA512 of the raw body, key = webhook secret.
//   Events: charge.success, refund.processed
//
// Secrets: SCHATZPAY_CHECKOUT_URL (optional; default GitHub Pages test site)

import { createClient } from "https://esm.sh/@supabase/supabase-js@2";

const URL_ = Deno.env.get("SUPABASE_URL")!;
const ANON = Deno.env.get("SUPABASE_ANON_KEY")!;
const SERVICE = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;
const CHECKOUT_URL = (Deno.env.get("SCHATZPAY_CHECKOUT_URL") ||
  "https://thetechguydev.github.io/schatzpay/checkout/").replace(/\/?$/, "/");

const admin = createClient(URL_, SERVICE, { auth: { persistSession: false } });

const CODE_TTL_MIN = 5;
const MAX_CODE_TRIES = 5;
const MAX_REQUESTS_PER_PAYMENT = 10;

const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Methods": "GET, POST, OPTIONS",
  "Access-Control-Allow-Headers":
    "authorization, x-client-info, apikey, content-type, x-supabase-api-version",
  "Access-Control-Max-Age": "86400",
};

class Fail extends Error {
  constructor(public msg: string, public code = 400) {
    super(msg);
  }
}

const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), {
    status,
    headers: { ...cors, "Content-Type": "application/json" },
  });

// Friendly text for our own database errors; hide anything technical.
function clean(m: string): string {
  const known = [
    "Not enough Schatz in your wallet", "Enter your wallet PIN again",
    "Your wallet cannot pay right now", "Wallet not found", "Payment not found",
    "This payment link has expired", "This merchant cannot receive payments now",
    "You cannot pay this merchant", "Could not price this payment",
    "Merchant account is not approved yet", "Merchant plan is not active",
    "This reference was already used", "Only paid payments can be refunded",
    "Refund amount is more than what is left to refund",
    "Not enough in the Merchant Wallet for this refund", "You are not allowed to refund",
    "Customer wallet not found", "Amount too small", "callback_url must be a web address",
  ];
  for (const k of known) if (m.includes(k)) return k;
  const pay = m.match(/This payment is (\w+)/);
  if (pay) return `This payment is ${pay[1]}`;
  const amt = m.match(/Amount must be between [\d.]+ and [\d.]+ NGN/);
  if (amt) return amt[0];
  return "Something went wrong. Please try again.";
}

async function rpc<T = any>(fn: string, args: Record<string, unknown>): Promise<T> {
  const { data, error } = await admin.rpc(fn, args);
  if (error) {
    console.error(`${fn} failed:`, error.message);
    throw new Fail(clean(error.message));
  }
  return data as T;
}

// ---------------------------------------------------------------------
// Helpers
// ---------------------------------------------------------------------
async function sfzPerNgn(): Promise<number> {
  const r = await fetch(`${URL_}/functions/v1/fx-rate?from=NGN&to=EUR`, {
    headers: { Authorization: `Bearer ${ANON}`, apikey: ANON },
  });
  const fx = await r.json().catch(() => ({}));
  const rate = Number(fx?.rate ?? 0); // EUR per NGN
  if (!(rate > 0 && rate < 1)) throw new Fail("Could not get the exchange rate. Try again.");
  return rate * 100; // 1 EUR = 100 SFZ
}

async function userFromSession(req: Request): Promise<string> {
  const auth = req.headers.get("Authorization") ?? "";
  if (!auth.startsWith("Bearer ")) throw new Fail("Please sign in", 401);
  const c = createClient(URL_, ANON, {
    global: { headers: { Authorization: auth } },
    auth: { persistSession: false },
  });
  const { data, error } = await c.auth.getUser();
  if (error || !data?.user) throw new Fail("Please sign in", 401);
  return data.user.id;
}

async function merchantFromSecret(req: Request): Promise<string> {
  const auth = req.headers.get("Authorization") ?? "";
  const key = auth.replace(/^Bearer\s+/i, "").trim();
  if (!key.startsWith("sk_live_")) throw new Fail("Invalid secret key", 401);
  const id = await rpc<string | null>("sp_merchant_by_secret", { p_secret: key });
  if (!id) throw new Fail("Invalid secret key", 401);
  return id;
}

async function paymentByCode(code: string) {
  if (!/^sp_[0-9a-f]{24}$/.test(code)) throw new Fail("Payment not found", 404);
  const { data } = await admin.from("sp_payments").select("*").eq("code", code).maybeSingle();
  if (!data) throw new Fail("Payment not found", 404);
  if (data.status === "pending" && new Date(data.expires_at).getTime() < Date.now()) {
    await admin.from("sp_payments").update({ status: "expired" }).eq("id", data.id)
      .eq("status", "pending");
    data.status = "expired";
  }
  return data;
}

async function walletOwnerByAccount(account: string): Promise<string> {
  const acc = String(account ?? "").trim().toUpperCase();
  if (!/^SFZ[0-9A-Z]{4,20}$/.test(acc)) throw new Fail("Enter a valid SchatzWallet account (SFZ…)");
  const { data: uid, error } = await admin.rpc("_sp_user_by_account", { p_account: acc });
  if (error) {
    console.error("account lookup failed:", error.message);
    throw new Fail("Could not check this account. Please try again.");
  }
  if (!uid) throw new Fail("SchatzWallet account not found");
  return uid as string;
}

async function shortName(userId: string): Promise<string> {
  const { data, error } = await admin.from("profiles").select("full_name, username")
    .eq("id", userId).maybeSingle();
  if (error) console.error("profile lookup failed:", error.message);
  const full = String(data?.full_name ?? data?.username ?? "SchatzApp user").trim();
  const parts = full.split(/\s+/);
  return parts.length > 1 ? `${parts[0]} ${parts[parts.length - 1][0]}.` : parts[0];
}

function redirectUrl(p: any): string | null {
  if (!p.callback_url) return null;
  try {
    const u = new URL(p.callback_url);
    u.searchParams.set("reference", p.reference);
    u.searchParams.set("status", p.status);
    return u.toString();
  } catch (_) {
    return null;
  }
}

function publicPayment(p: any, m: any) {
  return {
    code: p.code,
    reference: p.reference,
    amount: Number(p.amount_ngn),
    currency: "NGN",
    description: p.description,
    status: p.status,
    expires_at: p.expires_at,
    paid_at: p.paid_at,
    merchant: {
      name: m?.business_name ?? "Merchant",
      logo_url: m?.logo_url ?? null,
      verified: !!m?.verified,
    },
    redirect_url: p.status === "success" ? redirectUrl(p) : null,
    cancel_url: p.callback_url ? redirectUrl({ ...p, status: "cancelled" }) : null,
  };
}

function apiPayment(p: any) {
  return {
    reference: p.reference,
    code: p.code,
    status: p.status,
    amount: Number(p.amount_ngn),
    fee: Number(p.fee_ngn),
    currency: "NGN",
    amount_sfz: p.amount_sfz != null ? Number(p.amount_sfz) : null,
    refunded: Number(p.refunded_ngn ?? 0),
    method: p.method,
    description: p.description,
    customer_email: p.customer_email,
    metadata: p.metadata,
    paid_at: p.paid_at,
    created_at: p.created_at,
    checkout_url: `${CHECKOUT_URL}?p=${p.code}`,
  };
}

// ---------------------------------------------------------------------
// Webhooks
// ---------------------------------------------------------------------
async function hmacHex(secret: string, body: string): Promise<string> {
  const key = await crypto.subtle.importKey(
    "raw", new TextEncoder().encode(secret),
    { name: "HMAC", hash: "SHA-512" }, false, ["sign"],
  );
  const sig = await crypto.subtle.sign("HMAC", key, new TextEncoder().encode(body));
  return Array.from(new Uint8Array(sig)).map((b) => b.toString(16).padStart(2, "0")).join("");
}

async function sendWebhook(merchantId: string, event: string, data: unknown) {
  try {
    const { data: hook } = await admin.from("merchant_webhooks")
      .select("url, signing_secret").eq("merchant_id", merchantId).maybeSingle();
    if (!hook?.url) return { sent: false, reason: "No webhook URL set" };
    const body = JSON.stringify({ event, data, sent_at: new Date().toISOString() });
    const ctl = new AbortController();
    const t = setTimeout(() => ctl.abort(), 8000);
    const r = await fetch(hook.url, {
      method: "POST",
      headers: {
        "Content-Type": "application/json",
        "x-schatzpay-signature": await hmacHex(hook.signing_secret, body),
        "x-schatzpay-event": event,
      },
      body,
      signal: ctl.signal,
    }).finally(() => clearTimeout(t));
    return { sent: true, status: r.status };
  } catch (e) {
    console.error("webhook failed", merchantId, event, String(e));
    return { sent: false, reason: "Could not reach the webhook URL" };
  }
}

async function chargeAndNotify(paymentId: string, payer: string, method: "app" | "web") {
  const rate = await sfzPerNgn();
  const res = await rpc("sp_charge", {
    p_payment: paymentId, p_payer: payer, p_sfz_per_ngn: rate, p_method: method,
  });
  const { data: p } = await admin.from("sp_payments").select("*").eq("id", paymentId).single();
  if (!res?.already_paid) await sendWebhook(p.merchant_id, "charge.success", apiPayment(p));
  return p;
}

// ---------------------------------------------------------------------
// Checkout (public)
// ---------------------------------------------------------------------
async function checkoutGet(code: string) {
  const p = await paymentByCode(code);
  const { data: m } = await admin.from("merchants")
    .select("business_name, logo_url, verified").eq("id", p.merchant_id).maybeSingle();
  return { success: true, payment: publicPayment(p, m) };
}

async function checkPin(userId: string, pin: string) {
  if (!/^\d{4,6}$/.test(String(pin ?? ""))) throw new Fail("Enter your wallet PIN");
  const { data: s } = await admin.from("schatzpay_settings").select("*").eq("id", 1).single();
  const { data: lock } = await admin.from("sp_checkout_locks").select("*")
    .eq("user_id", userId).maybeSingle();
  if (lock?.locked_until && new Date(lock.locked_until).getTime() > Date.now()) {
    const mins = Math.ceil((new Date(lock.locked_until).getTime() - Date.now()) / 60000);
    throw new Fail(`Too many wrong PINs. Try again in ${mins} minute${mins === 1 ? "" : "s"}.`, 429);
  }
  const ok = await rpc<boolean>("sp_check_pin", { p_user: userId, p_pin: String(pin) });
  if (!ok) {
    const fails = (lock?.fails ?? 0) + 1;
    const locked = fails >= s.max_pin_fails;
    await admin.from("sp_checkout_locks").upsert({
      user_id: userId,
      fails: locked ? 0 : fails,
      locked_until: locked ? new Date(Date.now() + s.lock_minutes * 60000).toISOString() : null,
      updated_at: new Date().toISOString(),
    });
    if (locked) {
      throw new Fail(`Too many wrong PINs. Web checkout is locked for ${s.lock_minutes} minutes.`, 429);
    }
    const left = s.max_pin_fails - fails;
    throw new Fail(`Wrong PIN. ${left} ${left === 1 ? "try" : "tries"} left.`);
  }
  await admin.from("sp_checkout_locks").upsert({
    user_id: userId, fails: 0, locked_until: null, updated_at: new Date().toISOString(),
  });
}

async function tooManyRequests(paymentId: string) {
  const { count } = await admin.from("sp_approvals").select("id", { count: "exact", head: true })
    .eq("payment_id", paymentId);
  if ((count ?? 0) >= MAX_REQUESTS_PER_PAYMENT) {
    throw new Fail("Too many attempts for this payment. Ask the merchant for a new link.", 429);
  }
}

async function webStart(code: string, b: any) {
  const p = await paymentByCode(code);
  if (p.status !== "pending") throw new Fail(`This payment is ${p.status}`);
  await tooManyRequests(p.id);
  const userId = await walletOwnerByAccount(b.account);
  await checkPin(userId, b.pin);
  const otp = String(crypto.getRandomValues(new Uint32Array(1))[0] % 1000000).padStart(6, "0");
  // Older codes for this payment stop working.
  await admin.from("sp_approvals").update({ status: "expired" })
    .eq("payment_id", p.id).eq("user_id", userId).eq("status", "pending");
  const { data: a, error } = await admin.from("sp_approvals").insert({
    payment_id: p.id, user_id: userId, kind: "code", code: otp,
    expires_at: new Date(Date.now() + CODE_TTL_MIN * 60000).toISOString(),
  }).select("id").single();
  if (error) throw new Fail("Could not send the code. Try again.");
  return { success: true, approval_id: a.id, name: await shortName(userId), expires_in: CODE_TTL_MIN * 60 };
}

async function webConfirm(code: string, b: any) {
  const p = await paymentByCode(code);
  const { data: a } = await admin.from("sp_approvals").select("*")
    .eq("id", String(b.approval_id ?? "")).eq("payment_id", p.id).maybeSingle();
  if (!a || a.kind !== "code") throw new Fail("Start again: enter your account and PIN");
  if (a.status !== "pending" || new Date(a.expires_at).getTime() < Date.now()) {
    throw new Fail("This code has expired. Tap Resend Code.");
  }
  if (a.attempts >= MAX_CODE_TRIES) throw new Fail("Too many wrong codes. Tap Resend Code.");
  if (String(b.code ?? "").trim() !== a.code) {
    await admin.from("sp_approvals").update({ attempts: a.attempts + 1 }).eq("id", a.id);
    const left = MAX_CODE_TRIES - a.attempts - 1;
    throw new Fail(left > 0 ? `Wrong code. ${left} ${left === 1 ? "try" : "tries"} left.` : "Too many wrong codes. Tap Resend Code.");
  }
  await admin.from("sp_approvals").update({ status: "approved" }).eq("id", a.id);
  // The PIN was checked in webStart; mark the wallet verified for this charge.
  await admin.from("wallets").update({
    pin_verified_until: new Date(Date.now() + 2 * 60000).toISOString(),
  }).eq("user_id", a.user_id);
  const paid = await chargeAndNotify(p.id, a.user_id, "web");
  return { success: true, status: paid.status, redirect_url: redirectUrl(paid) };
}

async function appRequest(code: string, b: any) {
  const p = await paymentByCode(code);
  if (p.status !== "pending") throw new Fail(`This payment is ${p.status}`);
  await tooManyRequests(p.id);
  const userId = await walletOwnerByAccount(b.account);
  await admin.from("sp_approvals").update({ status: "expired" })
    .eq("payment_id", p.id).eq("user_id", userId).eq("status", "pending");
  const { error } = await admin.from("sp_approvals").insert({
    payment_id: p.id, user_id: userId, kind: "app",
    expires_at: new Date(Date.now() + 10 * 60000).toISOString(),
  });
  if (error) throw new Fail("Could not reach your SchatzApp. Try again.");
  return { success: true, name: await shortName(userId) };
}

async function checkoutStatus(code: string) {
  const p = await paymentByCode(code);
  return { success: true, status: p.status, redirect_url: p.status === "success" ? redirectUrl(p) : null };
}

// ---------------------------------------------------------------------
// SchatzApp (signed-in payer)
// ---------------------------------------------------------------------
async function appDecide(req: Request, b: any, approve: boolean) {
  const userId = await userFromSession(req);
  const { data: a } = await admin.from("sp_approvals").select("*")
    .eq("id", String(b.approval_id ?? "")).eq("user_id", userId).maybeSingle();
  if (!a || a.kind !== "app") throw new Fail("Payment request not found", 404);
  if (a.status !== "pending" || new Date(a.expires_at).getTime() < Date.now()) {
    throw new Fail("This payment request has expired");
  }
  if (!approve) {
    await admin.from("sp_approvals").update({ status: "declined" }).eq("id", a.id);
    return { success: true, status: "declined" };
  }
  // The app has just checked the PIN with verify_wallet_pin, which marks the
  // wallet verified; sp_charge refuses if it was not.
  await admin.from("sp_approvals").update({ status: "approved" }).eq("id", a.id);
  const paid = await chargeAndNotify(a.payment_id, userId, "app");
  return { success: true, status: paid.status };
}

// ---------------------------------------------------------------------
// Merchant API
// ---------------------------------------------------------------------
async function apiInitialize(req: Request, b: any) {
  const merchantId = await merchantFromSecret(req);
  const amount = Number(b.amount);
  const reference = String(b.reference ?? "").trim() ||
    `ref_${Date.now()}_${Math.random().toString(36).slice(2, 8)}`;
  if (!Number.isFinite(amount)) throw new Fail("amount (in NGN) is required");
  const p = await rpc("sp_create_payment", {
    p_merchant: merchantId,
    p_amount_ngn: amount,
    p_reference: reference,
    p_description: b.description ? String(b.description).slice(0, 140) : null,
    p_callback_url: b.callback_url ? String(b.callback_url) : null,
    p_customer_email: b.customer_email ? String(b.customer_email) : null,
    p_metadata: b.metadata && typeof b.metadata === "object" ? b.metadata : {},
  });
  return {
    status: true,
    message: "Payment created",
    data: { checkout_url: `${CHECKOUT_URL}?p=${p.code}`, code: p.code, reference: p.reference },
  };
}

async function apiVerify(req: Request, reference: string) {
  const merchantId = await merchantFromSecret(req);
  const { data: p } = await admin.from("sp_payments").select("*")
    .eq("merchant_id", merchantId).eq("reference", decodeURIComponent(reference)).maybeSingle();
  if (!p) throw new Fail("Payment not found", 404);
  return { status: true, data: apiPayment(p) };
}

async function doRefund(byUser: string, p: any, amount: number | null, reason: string | null) {
  const amt = amount ?? Number(p.amount_ngn) - Number(p.refunded_ngn ?? 0);
  const res = await rpc("sp_refund", {
    p_by: byUser, p_payment: p.id, p_amount_ngn: amt, p_reason: reason,
  });
  const { data: after } = await admin.from("sp_payments").select("*").eq("id", p.id).single();
  await sendWebhook(p.merchant_id, "refund.processed", {
    ...apiPayment(after), refund: { amount: amt, reason, reference: res.reference },
  });
  return { refund_reference: res.reference, amount: amt, payment: apiPayment(after) };
}

async function apiRefund(req: Request, b: any) {
  const merchantId = await merchantFromSecret(req);
  const { data: p } = await admin.from("sp_payments").select("*")
    .eq("merchant_id", merchantId).eq("reference", String(b.reference ?? "")).maybeSingle();
  if (!p) throw new Fail("Payment not found", 404);
  const { data: m } = await admin.from("merchants").select("owner_id").eq("id", merchantId).single();
  const amount = b.amount != null ? Number(b.amount) : null;
  return { status: true, data: await doRefund(m.owner_id, p, amount, b.reason ? String(b.reason) : null) };
}

// ---------------------------------------------------------------------
// Merchant dashboard (signed-in team member)
// ---------------------------------------------------------------------
async function dashRefund(req: Request, b: any) {
  const userId = await userFromSession(req);
  const { data: p } = await admin.from("sp_payments").select("*")
    .eq("id", String(b.payment_id ?? "")).maybeSingle();
  if (!p) throw new Fail("Payment not found", 404);
  const amount = b.amount != null ? Number(b.amount) : null;
  return { success: true, ...(await doRefund(userId, p, amount, b.reason ? String(b.reason) : null)) };
}

// Payment link from the dashboard (any team member). No API key needed.
async function dashCreateLink(req: Request, b: any) {
  const userId = await userFromSession(req);
  const merchantId = String(b.merchant_id ?? "");
  const { data: mm } = await admin.from("merchant_members").select("role")
    .eq("merchant_id", merchantId).eq("user_id", userId).maybeSingle();
  if (!mm) throw new Fail("You are not on this business's team", 403);
  const amount = Number(b.amount);
  if (!Number.isFinite(amount)) throw new Fail("Enter an amount");
  const reference = String(b.reference ?? "").trim() ||
    `LINK-${Date.now().toString(36).toUpperCase()}${Math.random().toString(36).slice(2, 5).toUpperCase()}`;
  const p = await rpc("sp_create_payment", {
    p_merchant: merchantId,
    p_amount_ngn: amount,
    p_reference: reference,
    p_description: b.description ? String(b.description).slice(0, 140) : null,
    p_callback_url: null,
    p_customer_email: null,
    p_metadata: { created_from: "dashboard", created_by: userId },
  });
  return { success: true, checkout_url: `${CHECKOUT_URL}?p=${p.code}`, reference: p.reference, code: p.code };
}

async function dashTestWebhook(req: Request, b: any) {
  const userId = await userFromSession(req);
  const merchantId = String(b.merchant_id ?? "");
  const { data: mm } = await admin.from("merchant_members").select("role")
    .eq("merchant_id", merchantId).eq("user_id", userId).maybeSingle();
  if (mm?.role !== "owner") throw new Fail("Only the owner can test the webhook", 403);
  const r = await sendWebhook(merchantId, "test", { message: "SchatzPay webhook test" });
  return { success: !!r.sent, ...r };
}

// ---------------------------------------------------------------------
Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  const path = new URL(req.url).pathname.replace(/^.*\/schatzpay/, "").replace(/\/+$/, "");
  const parts = path.split("/").filter(Boolean);
  let b: any = {};
  if (req.method === "POST") {
    try {
      b = await req.json();
    } catch (_) {
      b = {};
    }
  }

  try {
    // Merchant API
    if (req.method === "POST" && path === "/initialize") return json(await apiInitialize(req, b));
    if (req.method === "GET" && parts[0] === "verify" && parts[1]) return json(await apiVerify(req, parts[1]));
    if (req.method === "POST" && path === "/refund") return json(await apiRefund(req, b));

    // Checkout
    if (parts[0] === "checkout" && parts[1]) {
      const code = parts[1];
      const rest = parts.slice(2).join("/");
      if (req.method === "GET" && rest === "") return json(await checkoutGet(code));
      if (req.method === "GET" && rest === "status") return json(await checkoutStatus(code));
      if (req.method === "POST" && rest === "web/start") return json(await webStart(code, b));
      if (req.method === "POST" && rest === "web/confirm") return json(await webConfirm(code, b));
      if (req.method === "POST" && rest === "app/request") return json(await appRequest(code, b));
    }

    // SchatzApp
    if (req.method === "POST" && path === "/app/approve") return json(await appDecide(req, b, true));
    if (req.method === "POST" && path === "/app/decline") return json(await appDecide(req, b, false));

    // Dashboard
    if (req.method === "POST" && path === "/dashboard/refund") return json(await dashRefund(req, b));
    if (req.method === "POST" && path === "/dashboard/test-webhook") return json(await dashTestWebhook(req, b));
    if (req.method === "POST" && path === "/dashboard/create-link") return json(await dashCreateLink(req, b));

    return json({ success: false, status: false, message: "Not found" }, 404);
  } catch (e) {
    if (e instanceof Fail) return json({ success: false, status: false, message: e.msg }, e.code);
    console.error("schatzpay error:", String(e));
    return json({ success: false, status: false, message: "Something went wrong. Please try again." }, 500);
  }
});
