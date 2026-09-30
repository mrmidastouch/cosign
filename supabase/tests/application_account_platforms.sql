-- Run after the application, campaign, creator, and social-connection tests.
-- Wrap fixture writes in a transaction so this schema invariant test leaves
-- no application, connection, or other user data behind.
begin;

do $$
declare
  v_creator uuid := '00000000-0000-0000-0000-000000000001';
  v_profile uuid;
  v_campaign uuid;
  v_version integer;
  v_application uuid := gen_random_uuid();
  v_second_instagram uuid := gen_random_uuid();
  v_creator_five_second_instagram uuid := gen_random_uuid();
  v_creator_five_facebook uuid := gen_random_uuid();
begin
  if not exists (
      select 1 from information_schema.columns
      where table_schema = 'public'
        and table_name = 'application_account_selections'
        and column_name = 'platform'
        and is_nullable = 'NO'
    ) or not exists (
      select 1 from pg_catalog.pg_indexes
      where schemaname = 'public'
        and indexname = 'application_account_selections_one_per_platform_key'
    ) or exists (
      select 1 from public.application_account_selections selection
      join public.creator_social_connections connection
        on connection.id = selection.connection_id
          and connection.creator_user_id = selection.creator_user_id
      where selection.platform <> connection.platform
    ) then
    raise exception 'application platform invariant is not installed';
  end if;

  select profile_id into v_profile from public.creator_accounts
    where user_id = v_creator;
  select id into v_campaign from public.campaigns
    where create_request_id = 'a0000000-0000-0000-0000-000000000004';
  select min(version) into v_version from public.campaign_versions
    where campaign_id = v_campaign;
  if v_profile is null or v_campaign is null or v_version is null then
    raise exception 'application platform fixtures are unavailable';
  end if;

  insert into public.creator_social_connections (
    id, creator_user_id, platform, provider_account_id, display_handle,
    state, ownership_verified_at
  ) values (
    v_second_instagram, v_creator, 'instagram',
    'duplicate-platform-' || v_second_instagram::text,
    '@second_instagram', 'connected', now()
  ), (
    v_creator_five_second_instagram,
    '00000000-0000-0000-0000-000000000005', 'instagram',
    'duplicate-platform-' || v_creator_five_second_instagram::text,
    '@second_instagram_five', 'connected', now()
  ), (
    v_creator_five_facebook,
    '00000000-0000-0000-0000-000000000005', 'facebook',
    'platform-guard-facebook-' || v_creator_five_facebook::text,
    '@cosign_test_five', 'connected', now()
  );
  perform set_config('cosign.test.creator_five_second_instagram',
    v_creator_five_second_instagram::text, false);
  perform set_config('cosign.test.creator_five_facebook',
    v_creator_five_facebook::text, false);
  insert into public.campaign_applications (
    id, campaign_id, campaign_version, creator_user_id, creator_profile_id
  ) values (
    v_application, v_campaign, v_version, v_creator, v_profile
  );

  -- Different platforms remain valid on one application.
  insert into public.application_account_selections (
    application_id, creator_user_id, connection_id, position
  ) values (
    v_application, v_creator,
    '30000000-0000-0000-0000-000000000002', 1
  ), (
    v_application, v_creator,
    '30000000-0000-0000-0000-000000000003', 2
  );

  begin
    insert into public.application_account_selections (
      application_id, creator_user_id, connection_id, position
    ) values (v_application, v_creator, v_second_instagram, 3);
    raise exception 'same-platform account selection was accepted'
      using errcode = 'PT000';
  exception when invalid_parameter_value or unique_violation then
    null;
  end;

  if (select count(*) from public.application_account_selections
      where application_id = v_application) <> 2
      or (select count(distinct platform)
          from public.application_account_selections
          where application_id = v_application) <> 2 then
    raise exception 'application platform selection guard is inconsistent';
  end if;
end;
$$;

select set_config('cosign.test.meta_campaign_id', id::text, false)
  from public.campaigns
  where create_request_id = 'a0000000-0000-0000-0000-000000000003';
update public.campaigns
  set visibility = 'public', state = 'published', application_intake = 'open',
      applications_close_at = null, published_version = 1,
      published_at = pg_catalog.clock_timestamp()
  where id = current_setting('cosign.test.meta_campaign_id')::uuid;
select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000005', false);
set role authenticated;
do $$
declare
  v_meta uuid := current_setting('cosign.test.meta_campaign_id')::uuid;
  v_second_instagram uuid := current_setting(
    'cosign.test.creator_five_second_instagram'
  )::uuid;
  v_facebook uuid := current_setting(
    'cosign.test.creator_five_facebook'
  )::uuid;
  v_application uuid;
begin
  begin
    perform public.submit_campaign_application(
      v_meta, 1,
      array['30000000-0000-0000-0000-000000000006'::uuid,
        v_second_instagram],
      'Duplicate platform accounts',
      'd1000000-0000-0000-0000-000000000001'
    );
    raise exception 'application RPC accepted two Instagram accounts'
      using errcode = 'PT000';
  exception when invalid_parameter_value or unique_violation then
    null;
  end;

  if public.get_application_receipt(v_meta, 1) is not null then
    raise exception 'rejected same-platform application left a receipt';
  end if;
  v_application := public.submit_campaign_application(
    v_meta, 1,
    array['30000000-0000-0000-0000-000000000006'::uuid,
      v_facebook],
    'One account on each platform',
    'd1000000-0000-0000-0000-000000000002'
  );
  if v_application is null
      or public.get_application_receipt(v_meta, 1) <> v_application then
    raise exception 'distinct-platform application RPC did not succeed';
  end if;
  perform set_config('cosign.test.platform_guard_rpc_application',
    v_application::text, false);
end;
$$;
reset role;

do $$
declare
  v_application uuid := current_setting(
    'cosign.test.platform_guard_rpc_application'
  )::uuid;
begin
  if (select count(*) from public.application_account_selections
      where application_id = v_application) <> 2
      or (select count(distinct platform)
          from public.application_account_selections
          where application_id = v_application) <> 2 then
    raise exception 'RPC stored invalid account platform selections';
  end if;
end;
$$;

rollback;
select 'application_account_platforms PASS' as result;
