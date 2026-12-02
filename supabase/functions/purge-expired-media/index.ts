// purge-expired-media
// Removes the photos, videos, voice notes and files of disappearing
// messages from storage after the messages expire (queued by the
// messages_queue_media_purge trigger in SQL 016).
// Run it on a schedule: Supabase → Integrations → Cron → every 30 minutes,
// "Supabase Edge Function" → purge-expired-media (POST).
// Only the service role (used by the Cron integration) may call it.

import { createClient } from "https://esm.sh/@supabase/supabase-js@2.45.4";

Deno.serve(async (req) => {
  const serviceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;
  const auth = req.headers.get("Authorization") ?? "";
  if (auth !== `Bearer ${serviceKey}`) {
    return new Response(JSON.stringify({ error: "Forbidden" }), { status: 403 });
  }
  const admin = createClient(Deno.env.get("SUPABASE_URL")!, serviceKey, {
    auth: { persistSession: false },
  });

  let removed = 0;
  for (let round = 0; round < 10; round++) {
    const { data: rows, error } = await admin
      .from("storage_purge_queue")
      .select("id, bucket, path")
      .order("id")
      .limit(100);
    if (error) {
      console.error(error);
      break;
    }
    if (!rows || rows.length === 0) break;

    const byBucket = new Map<string, string[]>();
    for (const r of rows) {
      const list = byBucket.get(r.bucket) ?? [];
      list.push(decodeURIComponent(r.path));
      byBucket.set(r.bucket, list);
    }
    for (const [bucket, paths] of byBucket) {
      const { error: rmErr } = await admin.storage.from(bucket).remove(paths);
      if (rmErr) console.error("remove", bucket, rmErr);
      else removed += paths.length;
    }
    await admin
      .from("storage_purge_queue")
      .delete()
      .in("id", rows.map((r) => r.id));
  }
  return new Response(JSON.stringify({ removed }), {
    headers: { "Content-Type": "application/json" },
  });
});
