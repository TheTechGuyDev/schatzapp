-- 084: "RLS Policy Always True" on active_incoming_calls.
-- Before: any signed-in user could write or overwrite ANY user's incoming
-- call slot (fake incoming calls, or wiping someone's real ring).
-- Now:
--  * a slot can only be written with yourself as the caller (or by the
--    person it belongs to, e.g. declining);
--  * another caller can only replace a slot that is yours, finished, or
--    stale (no update for 1 minute), so nobody can wipe an active ring.
-- The app's calling code does not change.
-- Safe to run more than once.

drop policy if exists "Callers can upsert a callee's incoming call slot" on public.active_incoming_calls;
create policy "Callers can upsert a callee's incoming call slot" on public.active_incoming_calls
  for insert to authenticated
  with check (caller_id = auth.uid() or user_id = auth.uid());

drop policy if exists "Callers can update a callee's incoming call slot" on public.active_incoming_calls;
create policy "Callers can update a callee's incoming call slot" on public.active_incoming_calls
  for update to authenticated
  using (
    user_id = auth.uid()
    or caller_id = auth.uid()
    or coalesce(status::text, '') <> 'ringing'
    or coalesce(updated_at, 'epoch'::timestamptz) < now() - interval '1 minute'
  )
  with check (caller_id = auth.uid() or user_id = auth.uid());
