-- Disposable PostgreSQL contract for role-specific completion.
do $$
begin
  if has_function_privilege('anon',
      'public.complete_creator_onboarding(uuid,bigint,uuid)', 'execute')
      or has_function_privilege('anon',
        'public.complete_brand_onboarding(uuid,bigint,uuid)', 'execute')
      or has_function_privilege('authenticated',
        'cosign_private.valid_onboarding_url(text)', 'execute') then
    raise exception 'completion grants are too broad';
  end if;
  if has_table_privilege('anon', 'public.profile_media_records', 'select')
      or has_table_privilege('authenticated', 'public.profile_media_records', 'select')
      or has_table_privilege('authenticated', 'public.creator_profile_details', 'insert')
      or has_table_privilege('authenticated', 'public.brand_profile_details', 'update')
      or has_table_privilege('authenticated', 'public.profile_media_records', 'insert') then
    raise exception 'media or finalized profile grants are too broad';
  end if;
end;
$$;

insert into auth.users (id) values
  ('00000000-0000-0000-0000-000000000017'),
  ('00000000-0000-0000-0000-000000000018');

select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000017', false);
set role authenticated;
select public.begin_creator_signup('complete_creator', 'Complete Creator');
do $$
declare v_id uuid;
begin
  select profile_id into v_id from public.creator_accounts where user_id = auth.uid();
  insert into public.creator_onboarding_drafts (
    profile_id, owner_user_id, current_screen, experience, campaign_types,
    niches, creative_signature, work_example_urls
  ) values (
    v_id, auth.uid(), 'CON-ONB-005', 'Experienced', array['ugc'],
    array['beauty'], array['storytelling', 'editing', 'voiceover'],
    array['https://example.com/a', 'https://example.com/b', 'https://example.com/c']
  );
  begin
    perform public.complete_creator_onboarding(
      v_id, 1, '30000000-0000-0000-0000-000000000017');
    raise exception 'creator completed without verified account';
  exception when invalid_parameter_value then
    if sqlerrm <> 'verified_social_connection_required' then raise; end if;
  end;
end;
$$;
reset role;

insert into public.creator_social_connections (
  creator_user_id, platform, provider_account_id, state, ownership_verified_at
) values (
  '00000000-0000-0000-0000-000000000017', 'instagram',
  'provider-account-17', 'healthy', now()
);

select set_config('cosign.test.creator_id',
  (select id::text from public.profiles where handle = 'complete_creator'), false);
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000018', false);
set role authenticated;
do $$
declare v_id uuid;
begin
  v_id := current_setting('cosign.test.creator_id')::uuid;
  begin
    perform public.complete_creator_onboarding(
      v_id, 1, '30000000-0000-0000-0000-000000000018');
    raise exception 'other user completed creator profile';
  exception when insufficient_privilege then null;
  end;
end;
$$;
select public.begin_brand_signup('complete_brand', 'Complete Brand');
reset role;
insert into public.profile_media_records (
  profile_id, profile_kind, owner_user_id, bucket_id, storage_path, verified_at
)
select id, kind, owner_user_id, 'brand-public-media',
  'brand-public-media/' || id::text || '/logo.png', now()
from public.profiles where handle = 'complete_brand';
set role authenticated;
do $$
declare v_id uuid;
begin
  select id into v_id from public.profiles where handle = 'complete_brand';
  insert into public.brand_onboarding_drafts (
    profile_id, owner_user_id, current_screen, logo_path, work_email,
    website, years_in_business, industry, about, campaign_types,
    partnership_goal
  ) values (
    v_id, auth.uid(), 'BR-ONB-003',
    'brand-public-media/' || v_id::text || '/logo.png',
    'team@example.com', 'https://example.com', 2, 'Beauty',
    'Thoughtful cosmetics', array['ugc'], 'Find creative partners'
  );
  begin
    update public.brand_onboarding_drafts set work_email = 'not-an-email'
      where profile_id = v_id;
    perform public.complete_brand_onboarding(
      v_id, 2, '30000000-0000-0000-0000-000000000021');
    raise exception 'invalid work email completed brand setup';
  exception when invalid_parameter_value then
    if sqlerrm <> 'brand_onboarding_incomplete' then raise; end if;
  end;
  begin
    update public.brand_onboarding_drafts
      set logo_path = 'brand-public-media/' || v_id::text || '/other.png'
      where profile_id = v_id;
    perform public.complete_brand_onboarding(
      v_id, 2, '30000000-0000-0000-0000-000000000023');
    raise exception 'unverified logo completed brand setup';
  exception when invalid_parameter_value then
    if sqlerrm <> 'brand_onboarding_incomplete' then raise; end if;
  end;
  begin
    perform public.complete_brand_onboarding(
      v_id, 2, '30000000-0000-0000-0000-000000000019');
    raise exception 'stale brand revision completed';
  exception when serialization_failure then null;
  end;
  if public.complete_brand_onboarding(
      v_id, 1, '30000000-0000-0000-0000-000000000019') <> v_id then
    raise exception 'brand completion returned wrong profile';
  end if;
  if public.complete_brand_onboarding(
      v_id, 1, '30000000-0000-0000-0000-000000000019') <> v_id then
    raise exception 'brand retry failed';
  end if;
  begin
    perform public.complete_brand_onboarding(
      v_id, 1, '30000000-0000-0000-0000-000000000020');
    raise exception 'different brand request reused completed transition';
  exception when unique_violation then null;
  end;
  if (select count(*) from public.brand_profile_details where profile_id = v_id) <> 1 then
    raise exception 'brand details were not finalized once';
  end if;
  update public.brand_onboarding_drafts set about = 'unapproved change'
    where profile_id = v_id;
  if found then
    raise exception 'brand draft changed after publication';
  end if;
end;
$$;
reset role;

select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000017', false);
set role authenticated;
do $$
declare v_id uuid;
begin
  select profile_id into v_id from public.creator_accounts where user_id = auth.uid();
  begin
    update public.creator_onboarding_drafts
      set work_example_urls = array['https://example.com/a',
        'javascript:alert(1)', 'https://example.com/c']
      where profile_id = v_id;
    perform public.complete_creator_onboarding(
      v_id, 2, '30000000-0000-0000-0000-000000000022');
    raise exception 'unsafe work URL completed creator setup';
  exception when invalid_parameter_value then
    if sqlerrm <> 'creator_onboarding_incomplete' then raise; end if;
  end;
  begin
    perform public.complete_creator_onboarding(
      v_id, 2, '30000000-0000-0000-0000-000000000017');
    raise exception 'stale creator revision completed';
  exception when serialization_failure then null;
  end;
  if public.complete_creator_onboarding(
      v_id, 1, '30000000-0000-0000-0000-000000000017') <> v_id then
    raise exception 'creator completion returned wrong profile';
  end if;
  if public.complete_creator_onboarding(
      v_id, 1, '30000000-0000-0000-0000-000000000017') <> v_id then
    raise exception 'creator retry failed';
  end if;
  if (select onboarding_state from public.creator_accounts where user_id = auth.uid())
      <> 'complete' then
    raise exception 'creator account remained incomplete';
  end if;
  update public.creator_onboarding_drafts set bio = 'unapproved change'
    where profile_id = v_id;
  if found then
    raise exception 'creator draft changed after publication';
  end if;
end;
$$;
reset role;

do $$
begin
  if (select count(*) from public.audit_events where action =
      'creator_onboarding_completed' and subject_id =
      (select id from public.profiles where handle = 'complete_creator')) <> 1
      or (select count(*) from public.audit_events where action =
      'brand_onboarding_completed' and subject_id =
      (select id from public.brand_workspaces where profile_id =
        (select id from public.profiles where handle = 'complete_brand'))) <> 1 then
    raise exception 'completion audit duplicated or missing';
  end if;
end;
$$;

set role anon;
do $$
begin
  if (select count(*) from public.creator_profile_details c
      join public.profiles p on p.id = c.profile_id
      where p.handle = 'complete_creator') <> 1 then
    raise exception 'completed creator details not public';
  end if;
  if (select count(*) from public.brand_profile_details b
      join public.profiles p on p.id = b.profile_id
      where p.handle = 'complete_brand') <> 1 then
    raise exception 'completed brand details not public';
  end if;
  if has_column_privilege(current_user, 'public.profiles',
      'completion_request_id', 'select') then
    raise exception 'completion token visible publicly';
  end if;
end;
$$;
reset role;

select 'complete_onboarding PASS' as result;
