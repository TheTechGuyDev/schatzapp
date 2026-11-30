-- 012: Help & Support (Contact Support + Report a Problem)
create table if not exists public.support_requests (
  id             uuid primary key default gen_random_uuid(),
  user_id        uuid not null references auth.users(id) on delete cascade,
  kind           text not null check (kind in ('contact', 'problem')),
  category       text,
  subject        text,
  message        text not null check (char_length(message) between 1 and 4000),
  screenshot_url text,
  app_info       jsonb not null default '{}'::jsonb,
  status         text not null default 'open'
                 check (status in ('open', 'in_progress', 'resolved', 'closed')),
  created_at     timestamptz not null default now()
);

create index if not exists support_requests_user_idx
  on public.support_requests (user_id, created_at desc);
create index if not exists support_requests_status_idx
  on public.support_requests (status, created_at desc);

alter table public.support_requests enable row level security;

drop policy if exists support_requests_insert_own on public.support_requests;
create policy support_requests_insert_own on public.support_requests
  for insert to authenticated
  with check (user_id = auth.uid() and status = 'open');

drop policy if exists support_requests_select_own on public.support_requests;
create policy support_requests_select_own on public.support_requests
  for select to authenticated
  using (user_id = auth.uid());
-- No update/delete for users. The admin dashboard reads and updates these
-- with the service role.
