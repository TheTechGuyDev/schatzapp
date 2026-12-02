// delete-account
// Called by the app after the user confirms "SchatzApp" on Delete Account.
// 1. Runs delete_my_account() as the user (wallet must be empty; leaves
//    chats, removes contacts, stories, links, devices; scrubs the profile).
// 2. Removes the login (soft delete), so the phone number is free again.
// SUPABASE_URL, SUPABASE_ANON_KEY and SUPABASE_SERVICE_ROLE_KEY are
// provided automatically.

import { createClient } from "https://esm.sh/@supabase/supabase-js@2.45.4";

const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers":
    "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

function reply(body: unknown, status = 200) {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...cors, "Content-Type": "application/json" },
  });
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  if (req.method !== "POST") return reply({ error: "Method not allowed" }, 405);

  const auth = req.headers.get("Authorization") ?? "";
  if (!auth.startsWith("Bearer ")) return reply({ error: "Not signed in" }, 401);

  const url = Deno.env.get("SUPABASE_URL")!;
  const asUser = createClient(url, Deno.env.get("SUPABASE_ANON_KEY")!, {
    global: { headers: { Authorization: auth } },
    auth: { persistSession: false },
  });
  const admin = createClient(url, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!, {
    auth: { persistSession: false },
  });

  const { data: who, error: whoErr } = await asUser.auth.getUser();
  if (whoErr || !who?.user) return reply({ error: "Not signed in" }, 401);
  const uid = who.user.id;

  let body: Record<string, unknown> = {};
  try {
    body = await req.json();
  } catch { /* empty body is fine */ }
  if (body.confirm !== "SchatzApp") {
    return reply({ error: "Type SchatzApp to confirm" }, 400);
  }

  const { error: rpcErr } = await asUser.rpc("delete_my_account");
  if (rpcErr) return reply({ error: rpcErr.message }, 400);

  const { error: delErr } = await admin.auth.admin.deleteUser(uid, true);
  if (delErr) {
    console.error("deleteUser", delErr);
    return reply({ error: "Your data was removed but the login could not be closed. Contact support." }, 500);
  }
  return reply({ ok: true });
});
