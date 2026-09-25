-- Disposable contract: a typed work email is never verified by itself.
do $$
begin
  if has_table_privilege('anon',
      'cosign_private.brand_work_email_verifications', 'select')
      or has_table_privilege('authenticated',
        'cosign_private.brand_work_email_verifications', 'insert')
      or has_function_privilege('anon',
        'public.brand_work_email_is_verified(uuid)', 'execute')
      or has_function_privilege('authenticated',
        'public.record_brand_work_email_verification(uuid,text,uuid)', 'execute')
      or not has_function_privilege('service_role',
        'public.record_brand_work_email_verification(uuid,text,uuid)', 'execute') then
    raise exception 'work-email verification grants are incorrect';
  end if;
end;
$$;

insert into auth.users (id) values
  ('00000000-0000-0000-0000-000000000025'),
  ('00000000-0000-0000-0000-000000000026');
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000025', false);
set role authenticated;
select public.begin_brand_signup('verified_email_brand', 'Verified Email Brand');
reset role;

insert into public.profile_media_records (
  profile_id, profile_kind, owner_user_id, bucket_id, storage_path, verified_at
)
select id, kind, owner_user_id, 'brand-public-media',
  'brand-public-media/' || id::text || '/logo.png', now()
from public.profiles where handle = 'verified_email_brand';

set role authenticated;
insert into public.brand_onboarding_drafts (
  profile_id, owner_user_id, current_screen, logo_path, work_email,
  years_in_business, industry, campaign_types
)
select p.id, auth.uid(), 'BR-ONB-003',
  'brand-public-media/' || p.id::text || '/logo.png',
  'Team@Example.com', 2, 'Beauty', array['ugc']
from public.profiles p where p.handle = 'verified_email_brand';

do $$
declare v_id uuid;
begin
  select id into v_id from public.profiles where handle = 'verified_email_brand';
  if public.brand_work_email_is_verified(v_id) then
    raise exception 'typed work email was treated as verified';
  end if;
  begin
    perform public.complete_brand_onboarding(
      v_id, 1, '30000000-0000-0000-0000-000000000025');
    raise exception 'Brand completed without work-email proof';
  exception when invalid_parameter_value then
    if sqlerrm <> 'brand_onboarding_incomplete' then raise; end if;
  end;
  begin
    perform public.record_brand_work_email_verification(
      v_id, 'team@example.com', '40000000-0000-0000-0000-000000000025');
    raise exception 'owner recorded their own work-email proof';
  exception when insufficient_privilege then null;
  end;
end;
$$;
reset role;

select set_config('cosign.test_brand_profile_id',
  (select id::text from public.profiles where handle = 'verified_email_brand'),
  false);
set role service_role;
do $$
declare v_id uuid;
begin
  v_id := current_setting('cosign.test_brand_profile_id')::uuid;
  begin
    perform public.record_brand_work_email_verification(
      v_id, 'wrong@example.com', '40000000-0000-0000-0000-000000000026');
    raise exception 'unmatched address received work-email proof';
  exception when invalid_parameter_value then
    if sqlerrm <> 'brand_work_email_changed' then raise; end if;
  end;
  if public.record_brand_work_email_verification(
      v_id, 'team@example.com', '40000000-0000-0000-0000-000000000025') <> v_id
      or public.record_brand_work_email_verification(
        v_id, 'TEAM@example.com', '40000000-0000-0000-0000-000000000025') <> v_id then
    raise exception 'trusted verification or idempotent retry failed';
  end if;
end;
$$;
reset role;

set role authenticated;
do $$
declare v_id uuid;
begin
  select id into v_id from public.profiles where handle = 'verified_email_brand';
  if not public.brand_work_email_is_verified(v_id) then
    raise exception 'owner could not see verified status';
  end if;
  update public.brand_onboarding_drafts set work_email = 'other@example.com'
    where profile_id = v_id;
  if public.brand_work_email_is_verified(v_id) then
    raise exception 'changed work email inherited old proof';
  end if;
  begin
    perform public.complete_brand_onboarding(
      v_id, 2, '30000000-0000-0000-0000-000000000025');
    raise exception 'changed work email completed Brand setup';
  exception when invalid_parameter_value then
    if sqlerrm <> 'brand_onboarding_incomplete' then raise; end if;
  end;
  update public.brand_onboarding_drafts set work_email = 'team@example.com'
    where profile_id = v_id;
  if not public.brand_work_email_is_verified(v_id) then
    raise exception 'restored verified email did not regain proof';
  end if;
  if public.complete_brand_onboarding(
      v_id, 3, '30000000-0000-0000-0000-000000000025') <> v_id
      or public.complete_brand_onboarding(
        v_id, 3, '30000000-0000-0000-0000-000000000025') <> v_id then
    raise exception 'verified Brand completion or retry failed';
  end if;
end;
$$;
reset role;

select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000026', false);
set role authenticated;
do $$
declare v_id uuid;
begin
  select id into v_id from public.profiles where handle = 'verified_email_brand';
  begin
    perform public.brand_work_email_is_verified(v_id);
    raise exception 'other user read work-email status';
  exception when insufficient_privilege then null;
  end;
  begin
    perform 1 from cosign_private.brand_work_email_verifications;
    raise exception 'authenticated user read private proof';
  exception when insufficient_privilege then null;
  end;
end;
$$;
reset role;

do $$
begin
  if (select count(*) from cosign_private.brand_work_email_verifications v
      join public.profiles p on p.id = v.profile_id
      where p.handle = 'verified_email_brand'
        and v.verified_email = 'team@example.com') <> 1 then
    raise exception 'work-email proof count or normalization is wrong';
  end if;
  if (select count(*) from public.audit_events a
      join public.profiles p on p.id = a.subject_id
      where p.handle = 'verified_email_brand'
        and a.action = 'brand_work_email_verified') <> 1 then
    raise exception 'work-email proof audit was missing or duplicated';
  end if;
  if (select count(*) from public.audit_events a
      join public.brand_workspaces w on w.id = a.subject_id
      join public.profiles p on p.id = w.profile_id
      where p.handle = 'verified_email_brand'
        and a.action = 'brand_onboarding_completed') <> 1 then
    raise exception 'verified Brand completion audit was wrong';
  end if;
end;
$$;
