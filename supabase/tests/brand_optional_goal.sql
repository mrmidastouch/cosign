-- REF-053: a Brand may complete setup without a written success goal.
do $$
begin
  if exists (
    select 1 from information_schema.columns
    where table_schema = 'public' and table_name = 'brand_profile_details'
      and column_name = 'partnership_goal' and is_nullable <> 'YES'
  ) then
    raise exception 'brand success goal column still requires a value';
  end if;
  if has_function_privilege('anon',
      'public.complete_brand_onboarding(uuid,bigint,uuid)', 'execute') then
    raise exception 'anonymous Brand completion was granted';
  end if;
end;
$$;

insert into auth.users (id) values ('00000000-0000-0000-0000-000000000022');
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000022', false);
set role authenticated;
select public.begin_brand_signup('optional_goal_null', 'No Goal Brand');
select public.begin_brand_signup('optional_goal_blank', 'Blank Goal Brand');
reset role;

insert into public.profile_media_records (
  profile_id, profile_kind, owner_user_id, bucket_id, storage_path, verified_at
)
select id, kind, owner_user_id, 'brand-public-media',
  'brand-public-media/' || id::text || '/logo.png', now()
from public.profiles where handle in ('optional_goal_null', 'optional_goal_blank');

set role authenticated;
insert into public.brand_onboarding_drafts (
  profile_id, owner_user_id, current_screen, logo_path, work_email,
  years_in_business, industry, about, campaign_types, partnership_goal
)
select p.id, auth.uid(), 'BR-ONB-003',
  'brand-public-media/' || p.id::text || '/logo.png',
  'brand@example.com', 0, 'Beauty', 'A small brand',
  array['ugc'], case when p.handle = 'optional_goal_blank' then '   ' else null end
from public.profiles p
where p.handle in ('optional_goal_null', 'optional_goal_blank');

do $$
declare
  v_profile_id uuid;
  v_request_id uuid;
begin
  select id into v_profile_id from public.profiles where handle = 'optional_goal_null';
  v_request_id := '30000000-0000-0000-0000-000000000023';
  if public.complete_brand_onboarding(v_profile_id, 1, v_request_id) <> v_profile_id
      or public.complete_brand_onboarding(v_profile_id, 1, v_request_id) <> v_profile_id then
    raise exception 'null success goal completion or retry failed';
  end if;
  select id into v_profile_id from public.profiles where handle = 'optional_goal_blank';
  v_request_id := '30000000-0000-0000-0000-000000000024';
  if public.complete_brand_onboarding(v_profile_id, 1, v_request_id) <> v_profile_id then
    raise exception 'blank success goal completion failed';
  end if;
end;
$$;
reset role;

do $$
begin
  if (select count(*) from public.brand_profile_details d
      join public.profiles p on p.id = d.profile_id
      where p.handle in ('optional_goal_null', 'optional_goal_blank')
        and d.partnership_goal is null and d.about = 'A small brand') <> 2 then
    raise exception 'optional success goal was not stored as null';
  end if;
  if (select count(*) from public.profiles
      where handle in ('optional_goal_null', 'optional_goal_blank')
        and published_at is not null and bio = 'A small brand') <> 2 then
    raise exception 'optional success goal profile publication failed';
  end if;
  if (select count(*) from public.audit_events
      where actor_user_id = '00000000-0000-0000-0000-000000000022'
        and action = 'brand_onboarding_completed') <> 2 then
    raise exception 'optional success goal completions were not audited once';
  end if;
end;
$$;
