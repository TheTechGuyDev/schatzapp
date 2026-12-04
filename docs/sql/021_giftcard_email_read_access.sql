-- Lets the send-giftcard-email Edge Function (server only) read gift cards.
-- service_role is never in the app, so users gain no new access.
grant usage on schema public to service_role;
grant select on table public.schatz_giftcards to service_role;
