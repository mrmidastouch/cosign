-- Disposable PostgreSQL contract for the APNs worker and per-installation
-- retry ledger. This never contacts Apple or a hosted Supabase project.
-- Run after 20261022000700_brand_contract_card_by_deal.sql.

begin;

do $$
begin
  if has_table_privilege('authenticated',
        'cosign_private.notification_push_target_deliveries', 'select,insert,update,delete')
      or has_table_privilege('anon',
        'cosign_private.notification_push_target_deliveries', 'select,insert,update,delete')
      or has_function_privilege('authenticated',
        'public.claim_notification_push_jobs(integer,uuid)', 'execute')
      or has_function_privilege('anon',
        'public.get_claimed_notification_push_content(uuid,uuid)', 'execute')
      or has_function_privilege('authenticated',
        'public.record_notification_push_target_result(uuid,uuid,uuid,text,text,text,text,text)', 'execute')
      or not has_function_privilege('service_role',
        'public.claim_notification_push_jobs(integer,uuid)', 'execute')
      or not has_function_privilege('service_role',
        'public.get_claimed_notification_push_content(uuid,uuid)', 'execute')
      or not has_function_privilege('service_role',
        'public.record_notification_push_target_result(uuid,uuid,uuid,text,text,text,text,text)', 'execute') then
    raise exception 'APNs worker storage or RPC grants are too broad or missing';
  end if;
  if (select count(*) from pg_catalog.pg_tables
      where schemaname = 'cosign_private'
        and tablename = 'notification_push_target_deliveries'
        and rowsecurity) <> 1 then
    raise exception 'APNs target ledger must enforce RLS';
  end if;
end;
$$;

do $$
declare
  v_creator constant uuid := '00000000-0000-0000-0000-000000000001';
  v_base public.in_app_notifications%rowtype;
  v_notification uuid;
  v_job uuid;
  v_claimed record;
  v_content record;
  v_claim_token constant uuid := 'f6000000-0000-4000-8000-000000000001';
  v_retry_claim constant uuid := 'f6000000-0000-4000-8000-000000000002';
  v_invalidation_claim constant uuid := 'f6000000-0000-4000-8000-000000000003';
  v_device_one constant uuid := 'f7000000-0000-4000-8000-000000000001';
  v_device_two constant uuid := 'f7000000-0000-4000-8000-000000000002';
  v_device_three constant uuid := 'f7000000-0000-4000-8000-000000000003';
  v_token_one constant text := pg_catalog.repeat('a', 64);
  v_token_two constant text := pg_catalog.repeat('b', 64);
  v_token_three constant text := pg_catalog.repeat('c', 64);
  v_rotated_token constant text := pg_catalog.repeat('d', 64);
  v_state text;
  v_count integer;
begin
  select * into v_base from public.in_app_notifications notification
    where notification.recipient_user_id = v_creator
      and notification.recipient_role = 'creator'
      and notification.event_type = 'private_message'
      and notification.deal_id is not null
    order by notification.created_at, notification.id limit 1;
  if v_base.id is null then
    raise exception 'APNs worker test requires an authorized Creator private-message notification fixture';
  end if;

  insert into public.notification_preferences (
    user_id, role, push_enabled, category_preferences, version
  ) values (
    v_creator, 'creator', true,
    '{"campaigns":true,"deals":true,"payments":true,"community":true,"progression":true,"support":true}'::jsonb,
    10
  ) on conflict (user_id, role) do update
    set push_enabled = true,
        category_preferences = excluded.category_preferences,
        version = public.notification_preferences.version + 1,
        updated_at = pg_catalog.clock_timestamp();

  insert into cosign_private.apns_device_registrations (
    user_id, device_id, environment, bundle_id, device_token
  ) values
    (v_creator, v_device_one, 'development', 'com.join-cosign.ios', v_token_one),
    (v_creator, v_device_two, 'development', 'com.join-cosign.ios', v_token_two);

  insert into public.in_app_notifications (
    recipient_user_id, recipient_role, event_type, source_kind,
    source_message_id, campaign_id, deal_id, brand_workspace_id,
    target_path, created_at
  ) values (
    v_base.recipient_user_id, 'creator', 'private_message', 'private',
    'f8000000-0000-4000-8000-000000000001', v_base.campaign_id,
    v_base.deal_id, v_base.brand_workspace_id,
    v_base.target_path, pg_catalog.clock_timestamp()
  ) returning id into v_notification;
  select job_id into v_job from cosign_private.notification_delivery_outbox
    where notification_id = v_notification and channel = 'push';
  if v_job is null then raise exception 'opted-in notification did not queue push'; end if;

  perform pg_catalog.set_config('request.jwt.claim.role', 'service_role', true);
  select * into v_claimed from public.claim_notification_push_jobs(10, v_claim_token)
    where job_id = v_job;
  if v_claimed.job_id is distinct from v_job
      or pg_catalog.jsonb_array_length(v_claimed.device_targets) <> 2
      or not exists (select 1 from pg_catalog.jsonb_array_elements(v_claimed.device_targets) as target(value)
        where target.value ->> 'device_id' = v_device_one::text
          and target.value ->> 'device_token' = v_token_one)
      or not exists (select 1 from pg_catalog.jsonb_array_elements(v_claimed.device_targets) as target(value)
        where target.value ->> 'device_id' = v_device_two::text
          and target.value ->> 'device_token' = v_token_two) then
    raise exception 'claim did not return only the owner-scoped APNs device targets';
  end if;

  select * into v_content from public.get_claimed_notification_push_content(
    v_job, v_claim_token
  );
  if v_content.delivery_status is distinct from 'ready'
      or v_content.event_type is distinct from 'private_message'
      or v_content.target_path is distinct from v_base.target_path
      or v_content.campaign_id is distinct from v_base.campaign_id
      or v_content.deal_id is distinct from v_base.deal_id then
    raise exception 'claimed push context did not preserve the exact authorized route metadata';
  end if;

  select count(*) into v_count from public.claim_notification_push_jobs(
    10, 'f6000000-0000-4000-8000-000000000009'
  ) where job_id = v_job;
  if v_count <> 0 then raise exception 'active APNs claim was returned a second time'; end if;

  v_state := public.record_notification_push_target_result(
    v_job, v_claim_token, v_device_one, v_token_one, 'development',
    'com.join-cosign.ios', 'delivered', null
  );
  if v_state is distinct from 'delivered' then
    raise exception 'successful APNs target was not recorded';
  end if;
  begin
    perform public.record_notification_push_target_result(
      v_job, 'f6000000-0000-4000-8000-000000000099', v_device_two,
      v_token_two, 'development', 'com.join-cosign.ios', 'retry', 'rate_limited'
    );
    raise exception 'stale APNs claim recorded a target result';
  exception when serialization_failure then
    if sqlerrm <> 'notification_claim_lost' then raise; end if;
  end;
  v_state := public.record_notification_push_target_result(
    v_job, v_claim_token, v_device_two, v_token_two, 'development',
    'com.join-cosign.ios', 'retry', 'rate_limited'
  );
  if v_state is distinct from 'pending' then
    raise exception 'transient APNs failure did not stay retryable';
  end if;
  v_state := public.finish_notification_push_job(
    v_job, v_claim_token, 'retry', 'rate_limited'
  );
  if v_state is distinct from 'queued'
      or (select attempt_count from cosign_private.notification_delivery_outbox
        where job_id = v_job) <> 1
      or (select available_at <= pg_catalog.clock_timestamp()
        from cosign_private.notification_delivery_outbox where job_id = v_job) then
    raise exception 'APNs transient failure did not preserve a delayed retry';
  end if;

  update cosign_private.notification_delivery_outbox
    set available_at = pg_catalog.clock_timestamp() - interval '1 second'
    where job_id = v_job;
  select * into v_claimed from public.claim_notification_push_jobs(10, v_retry_claim)
    where job_id = v_job;
  if v_claimed.job_id is distinct from v_job
      or pg_catalog.jsonb_array_length(v_claimed.device_targets) <> 1
      or v_claimed.device_targets -> 0 ->> 'device_id' is distinct from v_device_two::text then
    raise exception 'APNs retry repeated a device that already succeeded';
  end if;
  v_state := public.record_notification_push_target_result(
    v_job, v_retry_claim, v_device_two, v_token_two, 'development',
    'com.join-cosign.ios', 'delivered', null
  );
  if v_state is distinct from 'delivered' then
    raise exception 'successful APNs retry target was not recorded';
  end if;
  v_state := public.finish_notification_push_job(v_job, v_retry_claim, 'delivered', null);
  if v_state is distinct from 'delivered'
      or (select push_state from public.in_app_notifications where id = v_notification)
        is distinct from 'delivered' then
    raise exception 'APNs job and in-app delivery state did not reconcile';
  end if;

  -- A token can rotate after the APNs request starts. A late 410 for the old
  -- token must never delete the new registration for the same installation.
  delete from cosign_private.apns_device_registrations
    where user_id = v_creator and device_id in (v_device_one, v_device_two);
  insert into cosign_private.apns_device_registrations (
    user_id, device_id, environment, bundle_id, device_token
  ) values (v_creator, v_device_three, 'development', 'com.join-cosign.ios', v_token_three);
  insert into public.in_app_notifications (
    recipient_user_id, recipient_role, event_type, source_kind,
    source_message_id, campaign_id, deal_id, brand_workspace_id,
    target_path, created_at
  ) values (
    v_base.recipient_user_id, 'creator', 'private_message', 'private',
    'f8000000-0000-4000-8000-000000000002', v_base.campaign_id,
    v_base.deal_id, v_base.brand_workspace_id,
    v_base.target_path, pg_catalog.clock_timestamp()
  ) returning id into v_notification;
  select job_id into v_job from cosign_private.notification_delivery_outbox
    where notification_id = v_notification and channel = 'push';
  select * into v_claimed from public.claim_notification_push_jobs(10, v_invalidation_claim)
    where job_id = v_job;
  if v_claimed.job_id is distinct from v_job
      or pg_catalog.jsonb_array_length(v_claimed.device_targets) <> 1 then
    raise exception 'APNs invalidation claim did not return the expected installation';
  end if;
  update cosign_private.apns_device_registrations
    set device_token = v_rotated_token, updated_at = pg_catalog.clock_timestamp()
    where user_id = v_creator and device_id = v_device_three;
  v_state := public.record_notification_push_target_result(
    v_job, v_invalidation_claim, v_device_three, v_token_three, 'development',
    'com.join-cosign.ios', 'invalidated', 'device_unregistered'
  );
  if v_state is distinct from 'invalidated'
      or not exists (select 1 from cosign_private.apns_device_registrations
        where user_id = v_creator and device_id = v_device_three
          and device_token = v_rotated_token) then
    raise exception 'late APNs invalidation deleted the rotated device token';
  end if;
  v_state := public.finish_notification_push_job(
    v_job, v_invalidation_claim, 'failed', 'device_unregistered'
  );
  if v_state is distinct from 'failed'
      or (select push_state from public.in_app_notifications where id = v_notification)
        is distinct from 'failed' then
    raise exception 'fully invalidated APNs job did not reach a failed terminal state';
  end if;
end;
$$;

rollback;
select 'apns_push_delivery PASS' as result;
