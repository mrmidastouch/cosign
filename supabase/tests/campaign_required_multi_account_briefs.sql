-- Exercise the version-pinned multi-account rule from Brand save through
-- published detail and Creator submission. Every fixture write is rolled back.
begin;

do $$
declare
  v_unsafe_wrappers text[];
begin
  if not exists (
      select 1 from information_schema.columns
      where table_schema = 'public' and table_name = 'campaign_versions'
        and column_name = 'required_two_account_platforms'
        and is_nullable = 'NO'
    ) or exists (
      select 1 from pg_catalog.pg_indexes
      where schemaname = 'public'
        and indexname = 'application_account_selections_one_per_platform_key'
    ) or not exists (
      select 1 from pg_catalog.pg_indexes
      where schemaname = 'public'
        and indexname = 'application_account_selections_platform_lookup_idx'
    ) or not exists (
      select 1 from pg_catalog.pg_trigger
      where tgname = 'campaign_application_account_requirements_check'
        and tgdeferrable and tginitdeferred
    ) then
    raise exception 'versioned multi-account requirements are not installed';
  end if;
  if has_table_privilege('authenticated',
      'public.application_account_selections', 'insert,update,delete')
      or has_table_privilege('authenticated', 'public.campaign_versions', 'update') then
    raise exception 'multi-account requirements widened direct client writes';
  end if;
  if (select pg_catalog.count(*) from pg_catalog.pg_proc p
      join pg_catalog.pg_namespace n on n.oid = p.pronamespace
      where n.nspname = 'public'
        and p.proname in (
          'save_shop_campaign_draft_with_account_requirements',
          'save_ugc_campaign_draft_with_account_requirements',
          'save_meta_ads_campaign_draft_with_account_requirements'
        )) <> 3 then
    raise exception 'not all three account-rule draft writers are installed';
  end if;
  select pg_catalog.array_agg(p.proname)
    into v_unsafe_wrappers
    from pg_catalog.pg_proc p
    join pg_catalog.pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public'
      and p.proname in (
        'save_shop_campaign_draft_with_account_requirements',
        'save_ugc_campaign_draft_with_account_requirements',
        'save_meta_ads_campaign_draft_with_account_requirements'
      )
      and (not p.prosecdef
        or not ('search_path=""' = any(coalesce(p.proconfig, array[]::text[])))
        or has_function_privilege('anon', p.oid, 'EXECUTE')
        or not has_function_privilege('authenticated', p.oid, 'EXECUTE')
        or p.prosrc !~* 'auth[.]uid[(]'
        or (p.proname = 'save_shop_campaign_draft_with_account_requirements'
          and p.prosrc !~* 'save_shop_campaign_draft_with_deliverables[(]')
        or (p.proname = 'save_ugc_campaign_draft_with_account_requirements'
          and p.prosrc !~* 'save_ugc_campaign_draft_with_deliverables[(]')
        or (p.proname = 'save_meta_ads_campaign_draft_with_account_requirements'
          and p.prosrc !~* 'save_meta_ads_campaign_draft_with_deliverables[(]'));
  if v_unsafe_wrappers is not null then
    raise exception 'account-rule RPC security or writer delegation is wrong: %',
      v_unsafe_wrappers;
  end if;
end;
$$;

-- Save and exact-retry through the Brand-facing API. A changed account-rule
-- payload cannot reuse the existing request key.
select set_config('cosign.test.account_rule_draft_campaign', id::text, false)
  from public.campaigns
  where create_request_id = 'a0000000-0000-0000-0000-000000000005';
select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000006', false);
set role authenticated;
do $$
declare
  v_campaign uuid := current_setting('cosign.test.account_rule_draft_campaign')::uuid;
  v_request uuid := 'd2000000-0000-0000-0000-000000000001';
  v_version integer;
begin
  v_version := public.save_shop_campaign_draft_with_account_requirements(
    p_campaign_id := v_campaign,
    p_expected_version := 1,
    p_request_id := v_request,
    p_title := 'Two Shop accounts',
    p_brief := 'Publish with two distinct verified Shop accounts.',
    p_flat_pay_minor := 1000,
    p_currency_code := 'USD',
    p_product_name := 'Test product',
    p_required_two_account_platforms := array['tiktok_shop']
  );
  if v_version <> 2 then raise exception 'account-rule save did not create version 2'; end if;
  if public.save_shop_campaign_draft_with_account_requirements(
    p_campaign_id := v_campaign,
    p_expected_version := 1,
    p_request_id := v_request,
    p_title := 'Two Shop accounts',
    p_brief := 'Publish with two distinct verified Shop accounts.',
    p_flat_pay_minor := 1000,
    p_currency_code := 'USD',
    p_product_name := 'Test product',
    p_required_two_account_platforms := array['tiktok_shop']
  ) <> 2 then raise exception 'exact account-rule retry changed its version'; end if;
  begin
    perform public.save_shop_campaign_draft_with_account_requirements(
      p_campaign_id := v_campaign,
      p_expected_version := 1,
      p_request_id := v_request,
      p_title := 'Two Shop accounts',
      p_brief := 'Publish with two distinct verified Shop accounts.',
      p_flat_pay_minor := 1000,
      p_currency_code := 'USD',
      p_product_name := 'Test product',
      p_required_two_account_platforms := '{}'::text[]
    );
    raise exception 'changed account-rule retry was accepted' using errcode = 'PT000';
  exception when unique_violation then null;
  end;
end;
$$;
reset role;

do $$
declare
  v_campaign uuid := current_setting('cosign.test.account_rule_draft_campaign')::uuid;
begin
  if (select required_two_account_platforms
      from public.campaign_versions where campaign_id = v_campaign and version = 2)
      <> array['tiktok_shop']::public.cosign_social_platform[]
    or (select count(*) from public.audit_events
      where action = 'campaign_multi_account_requirement_saved'
        and subject_id = v_campaign
        and request_id = 'd2000000-0000-0000-0000-000000000001') <> 1 then
    raise exception 'structured account rule or its audit record was not saved';
  end if;
end;
$$;

-- Save a new immutable version on the already-published campaign through the
-- Brand API, then publish that version for a Creator submission. This avoids
-- mutating version 1 after publication and keeps one public campaign per type.
select set_config('cosign.test.required_accounts_campaign', id::text, false)
  from public.campaigns
  where create_request_id = 'a0000000-0000-0000-0000-000000000001';
select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000006', false);
set role authenticated;
do $$
declare
  v_campaign uuid := current_setting('cosign.test.required_accounts_campaign')::uuid;
  v_expected_version integer;
  v_saved_version integer;
begin
  select latest_version into v_expected_version
    from public.campaigns where id = v_campaign;
  v_saved_version := public.save_shop_campaign_draft_with_account_requirements(
    p_campaign_id := v_campaign,
    p_expected_version := v_expected_version,
    p_request_id := 'd2000000-0000-0000-0000-000000000010',
    p_title := 'Two Shop accounts',
    p_brief := 'Publish with two distinct verified Shop accounts.',
    p_flat_pay_minor := 1000,
    p_currency_code := 'USD',
    p_product_name := 'Test product',
    p_required_two_account_platforms := array['tiktok_shop']
  );
  perform set_config('cosign.test.required_accounts_version',
    v_saved_version::text, false);
end;
$$;
reset role;
update public.campaigns
  set visibility = 'public', state = 'published', application_intake = 'open',
      applications_close_at = null,
      published_version = current_setting('cosign.test.required_accounts_version')::integer,
      published_at = coalesce(published_at, pg_catalog.clock_timestamp())
  where id = current_setting('cosign.test.required_accounts_campaign')::uuid;
update public.profiles profile
  set published_at = coalesce(profile.published_at, pg_catalog.clock_timestamp())
  from public.brand_workspaces workspace
  join public.campaigns campaign on campaign.brand_workspace_id = workspace.id
  where profile.id = workspace.profile_id
    and campaign.id = current_setting('cosign.test.required_accounts_campaign')::uuid;

insert into public.creator_social_connections (
  id, creator_user_id, platform, provider_account_id, display_handle,
  state, ownership_verified_at
) values
  ('30000000-0000-0000-0000-000000000051',
   '00000000-0000-0000-0000-000000000005', 'tiktok_shop',
   'shop-five-second', '@shop_five_second', 'healthy', now()),
  ('30000000-0000-0000-0000-000000000052',
   '00000000-0000-0000-0000-000000000005', 'tiktok_shop',
   'shop-five-third', '@shop_five_third', 'connected', now());

set role anon;
do $$
declare
  v_campaign uuid := current_setting('cosign.test.required_accounts_campaign')::uuid;
  v_version integer := current_setting('cosign.test.required_accounts_version')::integer;
  v_detail jsonb;
begin
  v_detail := public.get_public_campaign_detail(v_campaign);
  if v_detail -> 'required_two_account_platforms'
      <> '["tiktok_shop"]'::jsonb then
    raise exception 'public campaign detail did not expose its pinned requirement';
  end if;
end;
$$;
reset role;

-- The submission transaction must fail if a Creator provides only one of a
-- required pair. A second Creator keeps this negative case independent from
-- the successful two-account submission below.
select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000001', false);
set role authenticated;
do $$
declare
  v_campaign uuid := current_setting('cosign.test.required_accounts_campaign')::uuid;
  v_version integer := current_setting('cosign.test.required_accounts_version')::integer;
begin
  begin
    perform public.submit_campaign_application(
      v_campaign, v_version,
      array['30000000-0000-0000-0000-000000000001'::uuid],
      'One Shop account', 'd2000000-0000-0000-0000-000000000002'
    );
    set constraints campaign_application_account_requirements_check immediate;
    raise exception 'application missing its required second account was accepted'
      using errcode = 'PT000';
  exception when sqlstate '22023' then null;
  end;
  set constraints campaign_application_account_requirements_check deferred;
  if exists (
    select 1 from public.campaign_applications application
    where application.campaign_id = v_campaign
      and application.campaign_version = v_version
      and application.creator_user_id = '00000000-0000-0000-0000-000000000001'
  ) then
    raise exception 'incomplete account-pair application persisted after rejection';
  end if;
end;
$$;
reset role;

select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000005', false);
set role authenticated;
do $$
declare
  v_campaign uuid := current_setting('cosign.test.required_accounts_campaign')::uuid;
  v_version integer := current_setting('cosign.test.required_accounts_version')::integer;
  v_application uuid;
begin
  begin
    perform public.submit_campaign_application(
      v_campaign, v_version + 1,
      array['30000000-0000-0000-0000-000000000005'::uuid,
        '30000000-0000-0000-0000-000000000051'::uuid],
      'Stale brief', 'd2000000-0000-0000-0000-000000000005'
    );
    raise exception 'application accepted a different published version' using errcode = 'PT000';
  exception when raise_exception then
    if sqlerrm <> 'campaign_version_conflict' then raise; end if;
  end;
  begin
    perform public.submit_campaign_application(
      v_campaign, v_version,
      array['30000000-0000-0000-0000-000000000005'::uuid,
        '30000000-0000-0000-0000-000000000001'::uuid],
      'Another Creator account', 'd2000000-0000-0000-0000-000000000006'
    );
    raise exception 'application accepted another Creator account' using errcode = 'PT000';
  exception when insufficient_privilege then
    if sqlerrm <> 'application_account_unavailable' then raise; end if;
  end;
  if exists (
    select 1 from public.campaign_applications application
    where application.campaign_id = v_campaign
      and application.creator_user_id = '00000000-0000-0000-0000-000000000005'
  ) then raise exception 'rejected account pair persisted an application'; end if;

  begin
    perform public.submit_campaign_application(
      v_campaign, v_version,
      array['30000000-0000-0000-0000-000000000005'::uuid,
        '30000000-0000-0000-0000-000000000051'::uuid,
        '30000000-0000-0000-0000-000000000052'::uuid],
      'Three Shop accounts', 'd2000000-0000-0000-0000-000000000003'
    );
    raise exception 'application accepted more than the required two accounts'
      using errcode = 'PT000';
  exception when sqlstate '22023' then null;
  end;

  v_application := public.submit_campaign_application(
    v_campaign, v_version,
    array['30000000-0000-0000-0000-000000000005'::uuid,
      '30000000-0000-0000-0000-000000000051'::uuid],
    'Two distinct Shop accounts', 'd2000000-0000-0000-0000-000000000004'
  );
  if v_application is null
      or public.get_application_receipt(v_campaign, v_version) <> v_application then
    raise exception 'application with its exact required pair failed';
  end if;
  perform set_config('cosign.test.required_accounts_application',
    v_application::text, false);
end;
$$;
\if :{?check_pairs_as_creator}
-- Flush the deferred insert constraint after the submission RPC has returned,
-- with the caller still under Creator RLS just as at a real HTTP commit.
set constraints campaign_application_account_requirements_check immediate;
\endif
reset role;

do $$
declare
  v_application uuid := current_setting('cosign.test.required_accounts_application')::uuid;
begin
  begin
    insert into public.application_account_selections (
      application_id, creator_user_id, connection_id, position
    ) values (
      v_application, '00000000-0000-0000-0000-000000000005',
      '30000000-0000-0000-0000-000000000052', 3
    );
    raise exception 'selection guard accepted a third account'
      using errcode = 'PT000';
  exception when invalid_parameter_value then null;
  end;
  if (select count(*) from public.application_account_selections
      where application_id = v_application) <> 2 then
    raise exception 'rejected third account changed the saved application';
  end if;
end;
$$;

rollback;
select 'campaign_required_multi_account_briefs PASS' as result;
