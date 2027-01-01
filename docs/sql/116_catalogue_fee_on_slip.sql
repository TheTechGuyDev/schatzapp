-- 116: Show the catalogue fee on the seller's "Money Received" slip.
-- The seller's incoming payment row gets the fee and order reference in its
-- metadata (catalogueFee, orderReference). New orders are tagged by the fee
-- trigger; old orders are tagged once by the backfill below. Safe to run again.

create or replace function public._catalogue_order_fee()
returns trigger
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  w public.wallets;
  v_fee numeric;
  v_in uuid;
begin
  select * into w from public.wallets where user_id = new.owner_id for update;
  if not found then return new; end if;

  select fee_sfz into v_fee from public.catalogue_web_fees
   where region = public._catalogue_fee_region(w.currency::text);
  v_fee := least(coalesce(v_fee, 0), greatest(coalesce(new.sfz_amount, 0), 0));
  if v_fee <= 0 then return new; end if;

  update public.wallets
     set schatz_balance = schatz_balance - v_fee,
         balance = greatest(coalesce(balance, 0) - public._sfz_to_local(v_fee, w.currency::text, 0), 0),
         updated_at = now()
   where id = w.id;

  begin
    insert into public.wallet_transactions
      (wallet_id, user_id, type, status, amount, fee_amount, currency, balance_after,
       provider, reference, metadata)
    values (w.id, new.owner_id, 'send_money_out', 'success', v_fee, 0, 'SFZ',
            coalesce(w.schatz_balance, 0) - v_fee, 'internal', 'FEE-' || new.reference,
            jsonb_build_object('note', 'Catalogue fee', 'kind', 'catalogue_fee',
                               'recipient_handle', 'Catalogue fee',
                               'order_reference', new.reference));
  exception when others then
    raise notice 'fee record skipped: %', sqlerrm;
  end;

  -- Put the fee on the seller's incoming payment (same transaction).
  begin
    select t.id into v_in
      from public.wallet_transactions t
     where t.user_id = new.owner_id
       and t.type::text = 'send_money_in'
       and t.metadata::jsonb->>'senderUserId' = new.customer_id::text
       and t.metadata::jsonb->>'note' like 'Catalogue order:%'
       and t.metadata::jsonb->>'catalogueFee' is null
       and t.amount = new.sfz_amount
       and t.created_at >= now() - interval '5 minutes'
     order by t.created_at desc
     limit 1;
    if v_in is not null then
      update public.wallet_transactions
         set metadata = coalesce(metadata::jsonb, '{}'::jsonb)
                        || jsonb_build_object('catalogueFee', v_fee,
                                              'orderReference', new.reference)
       where id = v_in;
    end if;
  exception when others then
    raise notice 'fee tag skipped: %', sqlerrm;
  end;
  return new;
end;
$$;
revoke all on function public._catalogue_order_fee() from public, anon, authenticated;

-- Backfill: tag old incoming catalogue payments that already had a fee.
do $$
declare
  r record;
  v_in uuid;
begin
  for r in
    select o.owner_id, o.customer_id, o.sfz_amount, o.reference, o.created_at,
           f.amount as fee
      from public.catalogue_orders o
      join public.wallet_transactions f
        on f.user_id = o.owner_id and f.reference = 'FEE-' || o.reference
     where f.amount > 0
  loop
    select t.id into v_in
      from public.wallet_transactions t
     where t.user_id = r.owner_id
       and t.type::text = 'send_money_in'
       and t.metadata::jsonb->>'senderUserId' = r.customer_id::text
       and t.metadata::jsonb->>'note' like 'Catalogue order:%'
       and t.metadata::jsonb->>'catalogueFee' is null
       and t.amount = r.sfz_amount
       and t.created_at between r.created_at - interval '2 minutes'
                            and r.created_at + interval '2 minutes'
     order by abs(extract(epoch from t.created_at - r.created_at))
     limit 1;
    if v_in is not null then
      update public.wallet_transactions
         set metadata = coalesce(metadata::jsonb, '{}'::jsonb)
                        || jsonb_build_object('catalogueFee', r.fee,
                                              'orderReference', r.reference)
       where id = v_in;
    end if;
  end loop;
end $$;
