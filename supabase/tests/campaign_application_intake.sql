-- Run after the campaign foundation, save, and intake migrations in a
-- disposable PostgreSQL database with the Supabase Auth test stand-in.
do $$
begin
  if has_function_privilege('anon',
      'public.set_campaign_application_intake(uuid,integer,public.cosign_application_intake,public.cosign_application_intake,uuid)',
      'execute')
    or not has_function_privilege('authenticated',
      'public.set_campaign_application_intake(uuid,integer,public.cosign_application_intake,public.cosign_application_intake,uuid)',
      'execute')
    or has_table_privilege('authenticated', 'public.campaigns', 'update')
    or has_table_privilege('authenticated',
      'cosign_private.campaign_intake_requests', 'select,insert,update,delete')
    or not (select rowsecurity from pg_catalog.pg_tables
      where schemaname = 'cosign_private'
        and tablename = 'campaign_intake_requests') then
    raise exception 'campaign intake access grants are wrong';
  end if;
end;
$$;

select set_config('cosign.test.shop_id', id::text, false)
  from public.campaigns where create_request_id =
    'a0000000-0000-0000-0000-000000000001';
select set_config('cosign.test.draft_id', id::text, false)
  from public.campaigns where create_request_id =
    'a0000000-0000-0000-0000-000000000005';
select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000006', false);
set role authenticated;
do $$
declare
  v_shop uuid := current_setting('cosign.test.shop_id')::uuid;
begin
  if public.set_campaign_application_intake(
    v_shop, 1, 'open', 'paused',
    'c0000000-0000-0000-0000-000000000001'
  ) <> 'paused' then
    raise exception 'owner could not pause applications';
  end if;
  if public.set_campaign_application_intake(
    v_shop, 1, 'open', 'paused',
    'c0000000-0000-0000-0000-000000000001'
  ) <> 'paused' then
    raise exception 'intake retry did not return original result';
  end if;
  begin
    perform public.set_campaign_application_intake(
      v_shop, 1, 'paused', 'open',
      'c0000000-0000-0000-0000-000000000001'
    );
    raise exception 'changed retry was accepted' using errcode = 'PT000';
  exception when unique_violation then null;
  end;
  begin
    perform public.set_campaign_application_intake(
      v_shop, 1, 'open', 'paused',
      'c0000000-0000-0000-0000-000000000002'
    );
    raise exception 'stale intake was accepted' using errcode = 'PT000';
  exception when sqlstate 'P0001' then null;
  end;
  begin
    perform public.set_campaign_application_intake(
      v_shop, 2, 'paused', 'open',
      'c0000000-0000-0000-0000-000000000003'
    );
    raise exception 'stale published version was accepted'
      using errcode = 'PT000';
  exception when sqlstate 'P0001' then null;
  end;
  begin
    perform public.set_campaign_application_intake(
      v_shop, 1, 'paused', 'closed',
      'c0000000-0000-0000-0000-000000000004'
    );
    raise exception 'closed target was accepted' using errcode = 'PT000';
  exception when invalid_parameter_value then null;
  end;
  begin
    perform public.set_campaign_application_intake(
      current_setting('cosign.test.draft_id')::uuid,
      1, 'open', 'paused',
      'c0000000-0000-0000-0000-000000000005'
    );
    raise exception 'unpublished campaign intake changed'
      using errcode = 'PT000';
  exception when object_not_in_prerequisite_state then null;
  end;
  if (select state from public.campaigns where id = v_shop) <> 'published'
      or (select published_version from public.campaigns
        where id = v_shop) <> 1
      or (select latest_version from public.campaigns
        where id = v_shop) <> 3
      or (select application_intake from public.campaigns
        where id = v_shop) <> 'paused' then
    raise exception 'pausing intake changed campaign or brief state';
  end if;
end;
$$;
reset role;

-- Pausing new applications does not remove the listing from public Board
-- reads or expose its unpublished newer brief.
set role anon;
do $$
begin
  if (select count(*) from public.campaigns) <> 3
      or (select application_intake from public.campaigns
        where id = current_setting('cosign.test.shop_id')::uuid) <> 'paused'
      or (select count(*) from public.campaign_versions
        where campaign_id = current_setting('cosign.test.shop_id')::uuid) <> 1 then
    raise exception 'paused intake changed public campaign visibility';
  end if;
end;
$$;
reset role;

select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000003', false);
set role authenticated;
do $$
begin
  begin
    perform public.set_campaign_application_intake(
      current_setting('cosign.test.shop_id')::uuid,
      1, 'paused', 'open',
      'c0000000-0000-0000-0000-000000000006'
    );
    raise exception 'editor changed intake' using errcode = 'PT000';
  exception when insufficient_privilege then null;
  end;
end;
$$;
reset role;

select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000005', false);
set role authenticated;
do $$
begin
  begin
    perform public.set_campaign_application_intake(
      current_setting('cosign.test.shop_id')::uuid,
      1, 'paused', 'open',
      'c0000000-0000-0000-0000-000000000007'
    );
    raise exception 'creator changed brand intake' using errcode = 'PT000';
  exception when insufficient_privilege then null;
  end;
end;
$$;
reset role;

select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000006', false);
set role authenticated;
do $$
begin
  if public.set_campaign_application_intake(
    current_setting('cosign.test.shop_id')::uuid,
    1, 'paused', 'open',
    'c0000000-0000-0000-0000-000000000008'
  ) <> 'open' then
    raise exception 'owner could not resume applications';
  end if;
end;
$$;
reset role;

do $$
begin
  if (select count(*) from public.audit_events
      where action in ('campaign_applications_paused',
        'campaign_applications_resumed')) <> 2
    or (select count(*) from cosign_private.campaign_intake_requests) <> 2
    or (select application_intake from public.campaigns
      where id = current_setting('cosign.test.shop_id')::uuid) <> 'open'
    or (select published_version from public.campaigns
      where id = current_setting('cosign.test.shop_id')::uuid) <> 1 then
    raise exception 'intake transition audit or final state is wrong';
  end if;
end;
$$;
select 'campaign_application_intake PASS' as result;
