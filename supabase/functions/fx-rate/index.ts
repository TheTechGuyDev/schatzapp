// fx-rate
// Exchange rate between two currencies, used by every app (SchatzApp,
// SchatzApp Web, SchatzPay dashboard/admin/checkout, ai-companion).
//
//   GET ?from=EUR&to=NGN  ->  { success: true, rate, from, to, updated_at }
//                         ->  { success: false, message }
//   (1 EUR = 100 SFZ; callers convert.)
//
// Rates (base EUR) are fetched at most once an hour and kept in the table
// public.fx_rates (SQL 070), so the free rate feed's limit is never hit.
// Feeds, in order:
//   1. exchangerate-api.com with EXCHANGERATE_API_KEY (optional secret)
//   2. open.er-api.com (free, no key)
// If both fail, the last saved rates are used (up to 3 days old).
//
// Deploy with "Verify JWT" OFF (public rates, no user data).

import { createClient } from "https://esm.sh/@supabase/supabase-js@2";

const admin = createClient(
  Deno.env.get("SUPABASE_URL")!,
  Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!,
  { auth: { persistSession: false } },
);

const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "GET, POST, OPTIONS",
};
const json = (b: unknown, status = 200) =>
  new Response(JSON.stringify(b), { status, headers: { ...cors, "Content-Type": "application/json" } });

const FRESH_MS = 60 * 60 * 1000; // refetch after 1 hour
const STALE_MS = 3 * 24 * 60 * 60 * 1000; // use old rates up to 3 days

type Rates = Record<string, number>;
let mem: { rates: Rates; at: number } | null = null;

async function fetchFeed(): Promise<Rates | null> {
  const key = Deno.env.get("EXCHANGERATE_API_KEY");
  const urls = [
    ...(key ? [`https://v6.exchangerate-api.com/v6/${key}/latest/EUR`] : []),
    "https://open.er-api.com/v6/latest/EUR",
  ];
  for (const u of urls) {
    try {
      const r = await fetch(u);
      const d = await r.json().catch(() => ({}));
      const rates = (d?.conversion_rates ?? d?.rates) as Rates | undefined;
      if (d?.result === "success" && rates && Number(rates.NGN) > 0) return rates;
      console.error("fx feed failed", u.replace(/v6\/[^/]+\/latest/, "v6/***/latest"), d?.["error-type"] ?? r.status);
    } catch (e) {
      console.error("fx feed error", String(e).slice(0, 200));
    }
  }
  return null;
}

async function eurRates(): Promise<{ rates: Rates; at: number } | null> {
  if (mem && Date.now() - mem.at < FRESH_MS) return mem;
  let saved: { rates: Rates; at: number } | null = null;
  try {
    const { data } = await admin.from("fx_rates").select("rates, fetched_at").eq("base", "EUR").maybeSingle();
    if (data?.rates) saved = { rates: data.rates as Rates, at: new Date(data.fetched_at).getTime() };
  } catch (_) { /* table missing: feed only */ }
  if (saved && Date.now() - saved.at < FRESH_MS) return (mem = saved);
  const fresh = await fetchFeed();
  if (fresh) {
    mem = { rates: { ...fresh, EUR: 1 }, at: Date.now() };
    try {
      await admin.from("fx_rates").upsert({
        base: "EUR",
        rates: mem.rates,
        fetched_at: new Date(mem.at).toISOString(),
      });
    } catch (_) { /* keep going */ }
    return mem;
  }
  if (saved && Date.now() - saved.at < STALE_MS) return (mem = saved);
  if (mem && Date.now() - mem.at < STALE_MS) return mem;
  return null;
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  const url = new URL(req.url);
  let from = url.searchParams.get("from") ?? "";
  let to = url.searchParams.get("to") ?? "";
  if ((!from || !to) && req.method === "POST") {
    const b = await req.json().catch(() => ({}));
    from = from || String(b?.from ?? "");
    to = to || String(b?.to ?? "");
  }
  from = from.trim().toUpperCase();
  to = to.trim().toUpperCase();
  if (!/^[A-Z]{3}$/.test(from) || !/^[A-Z]{3}$/.test(to)) {
    return json({ success: false, message: "Use ?from=XXX&to=YYY" }, 400);
  }
  if (from === to) return json({ success: true, rate: 1, from, to });
  const r = await eurRates();
  if (!r) return json({ success: false, message: "Rates are unavailable. Try again." }, 503);
  const a = Number(r.rates[from]);
  const b = Number(r.rates[to]);
  if (!(a > 0) || !(b > 0)) return json({ success: false, message: `Unknown currency ${!(a > 0) ? from : to}` }, 400);
  return json({
    success: true,
    rate: b / a,
    from,
    to,
    updated_at: new Date(r.at).toISOString(),
  });
});
