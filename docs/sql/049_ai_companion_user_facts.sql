-- 049 AI Companion: user facts from the verified wallet + plan eligibility
-- * _parse_dob: reads the date of birth typed at wallet verification
--   (accepts 24041992, 1990-05-24, 24/05/1990, 24-05-1990, 24.05.1990, 24 May 1990 ...).
-- * user_wallet_facts(user): first name, country, region, age, verified.
--   Server only (edge functions).
-- * my_plan_eligibility(): what the app asks before showing Subscription Plans.
--   Plans show only when the wallet is verified AND the user is 18 or over.
-- Safe to run more than once.

create or replace function public._parse_dob(p text)
returns date language plpgsql stable as $$
declare
  s text := btrim(coalesce(p, ''));
  f text;
  d date;
begin
  if s = '' then return null; end if;
  -- Digits only, e.g. 24041992 (DDMMYYYY, as typed at wallet verification).
  if s ~ '^[0-9]{8}$' then
    foreach f in array array['DDMMYYYY', 'YYYYMMDD', 'MMDDYYYY'] loop
      begin
        d := to_date(s, f);
        if to_char(d, f) = s and d between date '1900-01-01' and current_date then
          return d;
        end if;
      exception when others then
      end;
    end loop;
  end if;
  foreach f in array array[
    'YYYY-MM-DD', 'YYYY/MM/DD', 'DD/MM/YYYY', 'DD-MM-YYYY', 'DD.MM.YYYY',
    'DD Mon YYYY', 'DD Month YYYY', 'Mon DD, YYYY', 'Month DD, YYYY', 'Mon DD YYYY', 'Month DD YYYY'
  ] loop
    begin
      d := to_date(s, f);
      if d between date '1900-01-01' and current_date then return d; end if;
    exception when others then
      -- try the next format
    end;
  end loop;
  begin
    d := s::timestamptz::date;   -- ISO timestamps
    if d between date '1900-01-01' and current_date then return d; end if;
  exception when others then
  end;
  return null;
end $$;

create or replace function public._region_of_country(p text)
returns text language sql immutable as $$
  select case
    when lower(coalesce(p, '')) in (
      'nigeria','ghana','kenya','south africa','egypt','ethiopia','tanzania','uganda',
      'cameroon','senegal','ivory coast','côte d''ivoire','cote d''ivoire','benin','togo',
      'rwanda','zambia','zimbabwe','morocco','algeria','tunisia','angola','botswana',
      'namibia','sierra leone','liberia','gambia','mali','niger','burkina faso','sudan',
      'malawi','mozambique','gabon','congo','dr congo','democratic republic of the congo')
      then 'africa'
    when lower(coalesce(p, '')) in (
      'united kingdom','uk','england','scotland','wales','ireland','germany','france',
      'spain','italy','portugal','netherlands','belgium','switzerland','austria','sweden',
      'norway','denmark','finland','poland','greece','czech republic','czechia','hungary',
      'romania','ukraine','russia','croatia','serbia','bulgaria','slovakia','slovenia',
      'estonia','latvia','lithuania','iceland','luxembourg','malta','cyprus')
      then 'europe'
    when lower(coalesce(p, '')) in (
      'china','japan','india','south korea','korea','philippines','vietnam','thailand',
      'indonesia','malaysia','singapore','pakistan','bangladesh','sri lanka','nepal',
      'taiwan','hong kong','united arab emirates','uae','saudi arabia','qatar','turkey',
      'israel','iran','iraq','kazakhstan','myanmar','cambodia','laos','mongolia')
      then 'asia'
    else null
  end;
$$;

create or replace function public.user_wallet_facts(p_user uuid)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare
  w record;
  k record;
  dob date;
  v_age int;
begin
  select kyc_status::text as kyc_status into w from public.wallets where user_id = p_user limit 1;
  select first_name::text as first_name, country::text as country,
         gender::text as gender, date_of_birth::text as date_of_birth into k
    from public.kyc_submissions
   where user_id = p_user
   order by (lower(coalesce(status::text, '')) in ('verified', 'approved')) desc,
            coalesce(reviewed_at, submitted_at, created_at) desc nulls last
   limit 1;
  dob := public._parse_dob(k.date_of_birth);
  v_age := case when dob is null then null
                else extract(year from age(current_date, dob))::int end;
  return jsonb_build_object(
    'verified',   lower(coalesce(w.kyc_status, '')) in ('verified', 'approved'),
    'first_name', nullif(initcap(btrim(coalesce(k.first_name, ''))), ''),
    'country',    nullif(btrim(coalesce(k.country, '')), ''),
    'region',     public._region_of_country(btrim(coalesce(k.country, ''))),
    'gender',     nullif(lower(btrim(coalesce(k.gender, ''))), ''),
    'age',        v_age,
    'adult',      coalesce(v_age >= 18, false)
  );
end $$;
revoke all on function public.user_wallet_facts(uuid) from public, anon, authenticated;
grant execute on function public.user_wallet_facts(uuid) to service_role;

-- For the app: only the yes/no answers, never someone else's data.
create or replace function public.my_plan_eligibility()
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare
  f jsonb;
begin
  if auth.uid() is null then
    return jsonb_build_object('verified', false, 'adult', false, 'can_subscribe', false);
  end if;
  f := public.user_wallet_facts(auth.uid());
  return jsonb_build_object(
    'verified', (f->>'verified')::boolean,
    'adult', (f->>'adult')::boolean,
    'region', f->>'region',
    'can_subscribe', (f->>'verified')::boolean and (f->>'adult')::boolean
  );
end $$;
revoke all on function public.my_plan_eligibility() from public, anon;
grant execute on function public.my_plan_eligibility() to authenticated;

notify pgrst, 'reload schema';

-- Check: your own facts.
select w.schatz_account_number, public.user_wallet_facts(w.user_id) as facts
  from public.wallets w
 where upper(w.schatz_account_number) = 'SFZ81390227392';
