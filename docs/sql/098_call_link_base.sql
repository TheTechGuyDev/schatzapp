-- 098: call links point to checkout.schatzpay.com/call/<code>, which opens
-- SchatzApp and joins the call.

update public.app_config
   set value = 'https://checkout.schatzpay.com/call'
 where key = 'call_link_base';

insert into public.app_config (key, value)
select 'call_link_base', 'https://checkout.schatzpay.com/call'
 where not exists (select 1 from public.app_config where key = 'call_link_base');
