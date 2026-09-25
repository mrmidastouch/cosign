-- Run after all campaign and social migrations in a disposable database.
do $$
begin
  if has_function_privilege('anon',
      'public.submit_campaign_application(uuid,integer,uuid[],text,uuid)',
      'execute')
    or has_function_privilege('anon',
      'public.get_application_receipt(uuid,integer)', 'execute')
    or has_table_privilege('anon', 'public.campaign_applications', 'select')
    or has_table_privilege('authenticated',
      'public.campaign_applications', 'insert,update,delete')
    or has_table_privilege('authenticated',
      'public.application_account_selections', 'insert,update,delete')
    or has_table_privilege('authenticated',
      'cosign_private.application_submit_requests',
      'select,insert,update,delete')
    or has_table_privilege('authenticated',
      'cosign_private.application_notification_outbox',
      'select,insert,update,delete')
    or not (select rowsecurity from pg_catalog.pg_tables
      where schemaname = 'public' and tablename = 'campaign_applications')
    or not (select rowsecurity from pg_catalog.pg_tables
      where schemaname = 'public'
        and tablename = 'application_account_selections') then
    raise exception 'application grants or RLS are wrong';
  end if;
end;
$$;

select set_config('cosign.test.shop_id', id::text, false)
  from public.campaigns where create_request_id =
    'a0000000-0000-0000-0000-000000000001';
select set_config('cosign.test.ugc_id', id::text, false)
  from public.campaigns where create_request_id =
    'a0000000-0000-0000-0000-000000000002';
select set_config('cosign.test.meta_id', id::text, false)
  from public.campaigns where create_request_id =
    'a0000000-0000-0000-0000-000000000003';
select set_config('cosign.test.private_id', id::text, false)
  from public.campaigns where create_request_id =
    'a0000000-0000-0000-0000-000000000004';

select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000001', false);
set role authenticated;
do $$
declare
  v_shop uuid := current_setting('cosign.test.shop_id')::uuid;
  v_ugc uuid := current_setting('cosign.test.ugc_id')::uuid;
  v_meta uuid := current_setting('cosign.test.meta_id')::uuid;
  v_application uuid;
begin
  begin
    perform public.submit_campaign_application(
      v_shop, 1,
      array['30000000-0000-0000-0000-000000000001'::uuid,
        '30000000-0000-0000-0000-000000000001'::uuid],
      'Duplicate accounts', 'd0000000-0000-0000-0000-000000000001'
    );
    raise exception 'duplicate account selection accepted'
      using errcode = 'PT000';
  exception when invalid_parameter_value then null;
  end;
  begin
    perform public.submit_campaign_application(
      v_shop, 1, array['30000000-0000-0000-0000-000000000003'::uuid],
      'Wrong platform', 'd0000000-0000-0000-0000-000000000002'
    );
    raise exception 'non-Shop identity accepted for Shop'
      using errcode = 'PT000';
  exception when invalid_parameter_value then null;
  end;
  begin
    perform public.submit_campaign_application(
      v_shop, 1, array['30000000-0000-0000-0000-000000000005'::uuid],
      'Other creator account', 'd0000000-0000-0000-0000-000000000003'
    );
    raise exception 'other creator account accepted'
      using errcode = 'PT000';
  exception when insufficient_privilege then null;
  end;
  begin
    perform public.submit_campaign_application(
      v_ugc, 1, array['30000000-0000-0000-0000-000000000004'::uuid],
      'Disconnected identity', 'd0000000-0000-0000-0000-000000000004'
    );
    raise exception 'disconnected account accepted'
      using errcode = 'PT000';
  exception when insufficient_privilege then null;
  end;
  begin
    perform public.submit_campaign_application(
      v_shop, 2, array['30000000-0000-0000-0000-000000000001'::uuid],
      'Stale version', 'd0000000-0000-0000-0000-000000000005'
    );
    raise exception 'unpublished version accepted'
      using errcode = 'PT000';
  exception when sqlstate 'P0001' then null;
  end;
  begin
    perform public.submit_campaign_application(
      current_setting('cosign.test.private_id')::uuid, 1,
      array['30000000-0000-0000-0000-000000000001'::uuid],
      'Private campaign', 'd0000000-0000-0000-0000-000000000006'
    );
    raise exception 'private campaign accepted public application'
      using errcode = 'PT000';
  exception when object_not_in_prerequisite_state then null;
  end;

  v_application := public.submit_campaign_application(
    v_shop, 1, array['30000000-0000-0000-0000-000000000001'::uuid],
    'I can make a Shop demo.', 'd0000000-0000-0000-0000-000000000007'
  );
  perform set_config('cosign.test.shop_application_id',
    v_application::text, false);
  if public.submit_campaign_application(
    v_shop, 1, array['30000000-0000-0000-0000-000000000001'::uuid],
    'I can make a Shop demo.', 'd0000000-0000-0000-0000-000000000007'
  ) <> v_application
    or public.submit_campaign_application(
      v_shop, 1, array['30000000-0000-0000-0000-000000000001'::uuid],
      'I can make a Shop demo.', 'd0000000-0000-0000-0000-000000000008'
    ) <> v_application
    or public.get_application_receipt(v_shop, 1) <> v_application then
    raise exception 'Shop submission retry or receipt failed';
  end if;
  begin
    perform public.submit_campaign_application(
      v_shop, 1, array['30000000-0000-0000-0000-000000000001'::uuid],
      'Changed pitch', 'd0000000-0000-0000-0000-000000000009'
    );
    raise exception 'changed duplicate application accepted'
      using errcode = 'PT000';
  exception when unique_violation then null;
  end;
  begin
    perform public.submit_campaign_application(
      v_shop, 1, array['30000000-0000-0000-0000-000000000001'::uuid],
      'Changed retry', 'd0000000-0000-0000-0000-000000000007'
    );
    raise exception 'changed request key was accepted'
      using errcode = 'PT000';
  exception when unique_violation then null;
  end;
  if public.submit_campaign_application(
    v_meta, 1, array['30000000-0000-0000-0000-000000000002'::uuid],
    'I can make paid creative.',
    'd0000000-0000-0000-0000-000000000010'
  ) is null
    or public.submit_campaign_application(
      v_ugc, 1, '{}'::uuid[], null,
      'd0000000-0000-0000-0000-000000000011'
    ) is null then
    raise exception 'Meta or content-only UGC submission failed';
  end if;
  if exists (select 1 from public.campaign_applications)
    or exists (select 1 from public.application_account_selections) then
    raise exception 'creator can enumerate a pending application queue';
  end if;
end;
$$;
reset role;

select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000006', false);
set role authenticated;
do $$
begin
  if (select count(*) from public.campaign_applications) <> 3
    or (select count(*) from public.application_account_selections) <> 2
    or (select count(*) from public.creator_social_connections) <> 2
    or (select state from public.campaign_applications
      where id = current_setting('cosign.test.shop_application_id')::uuid)
      <> 'submitted' then
    raise exception 'brand applicant queue or selected account scope failed';
  end if;
  if public.get_application_receipt(
      current_setting('cosign.test.shop_id')::uuid, 1) is not null then
    raise exception 'brand could read creator receipt';
  end if;
  if public.set_campaign_application_intake(
    current_setting('cosign.test.shop_id')::uuid,
    1, 'open', 'paused',
    'd0000000-0000-0000-0000-000000000012'
  ) <> 'paused' then
    raise exception 'brand could not pause intake';
  end if;
end;
$$;
reset role;

select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000005', false);
set role authenticated;
do $$
begin
  if exists (select 1 from public.campaign_applications)
    or exists (select 1 from public.application_account_selections) then
    raise exception 'unrelated creator saw applicant queue';
  end if;
  if public.get_application_receipt(
      current_setting('cosign.test.shop_id')::uuid, 1) is not null then
    raise exception 'second creator saw first creator receipt';
  end if;
  begin
    perform public.submit_campaign_application(
      current_setting('cosign.test.shop_id')::uuid, 1,
      array['30000000-0000-0000-0000-000000000005'::uuid],
      'Apply after pause', 'd0000000-0000-0000-0000-000000000013'
    );
    raise exception 'paused intake accepted application'
      using errcode = 'PT000';
  exception when object_not_in_prerequisite_state then null;
  end;
end;
$$;
reset role;

select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000003', false);
set role authenticated;
do $$
begin
  if (select count(*) from public.campaign_applications) <> 3 then
    raise exception 'active brand editor cannot inspect queue';
  end if;
end;
$$;
reset role;

update public.brand_memberships set revoked_at = now()
  where user_id = '00000000-0000-0000-0000-000000000003'
    and workspace_id = (select brand_workspace_id from public.campaigns
      where id = current_setting('cosign.test.shop_id')::uuid);
select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000003', false);
set role authenticated;
do $$
begin
  if exists (select 1 from public.campaign_applications)
    or exists (select 1 from public.application_account_selections)
    or exists (select 1 from public.creator_social_connections) then
    raise exception 'revoked brand member retained applicant data';
  end if;
end;
$$;
reset role;

select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000002', false);
set role authenticated;
do $$
begin
  if exists (select 1 from public.campaign_applications)
    or exists (select 1 from public.creator_social_connections) then
    raise exception 'unrelated brand saw private applicant data';
  end if;
end;
$$;
reset role;

-- A new published brief version can receive a separate application.
update public.campaigns set published_version = 2, published_at = now()
  where id = current_setting('cosign.test.ugc_id')::uuid;
select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000001', false);
set role authenticated;
do $$
begin
  begin
    perform public.submit_campaign_application(
      current_setting('cosign.test.ugc_id')::uuid, 2,
      '{}'::uuid[], null,
      'd0000000-0000-0000-0000-000000000014'
    );
    raise exception 'required UGC account was omitted'
      using errcode = 'PT000';
  exception when invalid_parameter_value then null;
  end;
  begin
    perform public.submit_campaign_application(
      current_setting('cosign.test.ugc_id')::uuid, 2,
      array['30000000-0000-0000-0000-000000000002'::uuid],
      'Wrong UGC account',
      'd0000000-0000-0000-0000-000000000017'
    );
    raise exception 'UGC platform requirement accepted Instagram'
      using errcode = 'PT000';
  exception when invalid_parameter_value then null;
  end;
  if public.submit_campaign_application(
    current_setting('cosign.test.ugc_id')::uuid, 2,
    array['30000000-0000-0000-0000-000000000003'::uuid],
    'I can post to TikTok.',
    'd0000000-0000-0000-0000-000000000015'
  ) is null then
    raise exception 'new published UGC version rejected application';
  end if;
  if public.get_application_receipt(
      current_setting('cosign.test.ugc_id')::uuid, 1) is null
    or public.get_application_receipt(
      current_setting('cosign.test.ugc_id')::uuid, 2) is null then
    raise exception 'versioned application receipts were lost';
  end if;
end;
$$;
reset role;

-- The optional closing date is a separate intake guard.
update public.campaigns set applications_close_at = now() - interval '1 minute'
  where id = current_setting('cosign.test.meta_id')::uuid;
select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000005', false);
set role authenticated;
do $$
begin
  begin
    perform public.submit_campaign_application(
      current_setting('cosign.test.meta_id')::uuid, 1,
      array['30000000-0000-0000-0000-000000000006'::uuid],
      'Too late', 'd0000000-0000-0000-0000-000000000016'
    );
    raise exception 'past closing date accepted application'
      using errcode = 'PT000';
  exception when object_not_in_prerequisite_state then null;
  end;
end;
$$;
reset role;

do $$
begin
  if (select count(*) from public.campaign_applications) <> 4
    or (select count(*) from public.audit_events
      where action = 'campaign_application_submitted') <> 4
    or (select count(*) from cosign_private.application_submit_requests) <> 5
    or (select count(*) from cosign_private.application_notification_outbox
      where delivered_at is null) <> 4
    or (select count(*) from public.application_account_selections) <> 3 then
    raise exception 'application submission/audit counts are wrong';
  end if;
end;
$$;
select 'campaign_applications PASS' as result;
