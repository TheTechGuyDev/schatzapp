-- 098: call links point to checkout.schatzpay.com/call/<code>, which opens
-- SchatzApp and joins the call. Works whether app_config.value is text or
-- jsonb.

do $$
declare
  v_type text;
  v_val text := 'https://checkout.schatzpay.com/call';
  n int;
begin
  select data_type into v_type
    from information_schema.columns
   where table_schema = 'public' and table_name = 'app_config' and column_name = 'value';

  if v_type in ('json', 'jsonb') then
    execute format('update public.app_config set value = to_jsonb(%L::text) where key = %L',
                   v_val, 'call_link_base');
    get diagnostics n = row_count;
    if n = 0 then
      execute format('insert into public.app_config (key, value) values (%L, to_jsonb(%L::text))',
                     'call_link_base', v_val);
    end if;
  else
    update public.app_config set value = v_val where key = 'call_link_base';
    if not found then
      insert into public.app_config (key, value) values ('call_link_base', v_val);
    end if;
  end if;
end $$;
