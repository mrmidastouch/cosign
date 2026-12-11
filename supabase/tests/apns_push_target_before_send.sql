-- A claimed target is only a snapshot. Exercise the exact owner, installation,
-- fingerprint and lease checks without contacting an APNs provider.
begin;

do $$
declare
  v_rpc constant text := 'public.prepare_claimed_notification_push_target(uuid,uuid,uuid,text,text,text)';
begin
  if has_function_privilege('anon', v_rpc, 'execute')
      or has_function_privilege('authenticated', v_rpc, 'execute')
      or not has_function_privilege('service_role', v_rpc, 'execute') then
    raise exception 'Push target preparation must be service-role only';
  end if;
end;
$$;

insert into auth.users (id) values
  ('a6170000-0000-4000-8000-000000000001'),
  ('a6170000-0000-4000-8000-000000000002');
insert into public.profiles (id, kind, handle, display_name, owner_user_id, published_at) values
  ('a6180000-0000-4000-8000-000000000001', 'creator', 'apns_recheck_recipient',
    'APNs Recheck Recipient', 'a6170000-0000-4000-8000-000000000001', now()),
  ('a6180000-0000-4000-8000-000000000002', 'creator', 'apns_recheck_sender',
    'APNs Recheck Sender', 'a6170000-0000-4000-8000-000000000002', now());
insert into public.creator_accounts (user_id, profile_id, onboarding_state) values
  ('a6170000-0000-4000-8000-000000000001', 'a6180000-0000-4000-8000-000000000001', 'complete'),
  ('a6170000-0000-4000-8000-000000000002', 'a6180000-0000-4000-8000-000000000002', 'complete');
insert into public.notification_preferences (user_id, role, push_enabled, category_preferences, version)
values ('a6170000-0000-4000-8000-000000000001', 'creator', true,
  '{"campaigns":false,"deals":false,"payments":false,"community":true,"progression":false,"support":false}', 1);

-- The key permits preexisting rows for two owners with the same installation
-- when their tokens differ. The normal registration RPC transfers ownership.
insert into cosign_private.apns_device_registrations (user_id, device_id, environment, bundle_id, device_token) values
  ('a6170000-0000-4000-8000-000000000001', 'a6190000-0000-4000-8000-000000000001',
    'development', 'com.join-cosign.ios', repeat('a617', 16)),
  ('a6170000-0000-4000-8000-000000000001', 'a6190000-0000-4000-8000-000000000002',
    'development', 'com.join-cosign.ios', repeat('b617', 16)),
  ('a6170000-0000-4000-8000-000000000002', 'a6190000-0000-4000-8000-000000000001',
    'development', 'com.join-cosign.ios', repeat('c617', 16));

do $$
declare
  v_owner constant uuid := 'a6170000-0000-4000-8000-000000000001';
  v_other_owner constant uuid := 'a6170000-0000-4000-8000-000000000002';
  v_recipient_profile constant uuid := 'a6180000-0000-4000-8000-000000000001';
  v_shared_device constant uuid := 'a6190000-0000-4000-8000-000000000001';
  v_sibling_device constant uuid := 'a6190000-0000-4000-8000-000000000002';
  v_event constant uuid := 'a61a0000-0000-4000-8000-000000000001';
  v_claim constant uuid := 'a61b0000-0000-4000-8000-000000000001';
  v_old_token constant text := repeat('a617', 16);
  v_sibling_token constant text := repeat('b617', 16);
  v_other_token constant text := repeat('c617', 16);
  v_replacement_token constant text := repeat('d617', 16);
  v_bundle constant text := 'com.join-cosign.ios';
  v_job uuid;
  v_targets jsonb;
  v_retired_at timestamptz;
begin
  perform set_config('request.jwt.claim.role', '', true);
  perform set_config('request.jwt.claim.sub', v_other_owner::text, true);
  perform set_config('request.jwt.claims', jsonb_build_object('role', 'authenticated', 'sub', v_other_owner)::text, true);
  set local role authenticated;
  perform public.send_creator_friend_request(v_recipient_profile, v_event);
  reset role;

  select job.job_id into strict v_job
    from cosign_private.notification_delivery_outbox job
    join public.in_app_notifications notice on notice.id = job.notification_id
    where notice.source_message_id = v_event and job.recipient_user_id = v_owner and job.channel = 'push';
  update cosign_private.notification_delivery_outbox
    set available_at = clock_timestamp() - interval '1 day' where job_id = v_job;

  perform set_config('request.jwt.claims', '{"role":"service_role"}', true);
  set local role service_role;
  select device_targets into strict v_targets
    from public.claim_notification_push_jobs(1, v_claim) where job_id = v_job;
  if jsonb_array_length(v_targets) <> 2 or not (v_targets @> jsonb_build_array(
      jsonb_build_object('device_id', v_shared_device, 'device_token', v_old_token),
      jsonb_build_object('device_id', v_sibling_device, 'device_token', v_sibling_token))) then
    raise exception 'Claim must snapshot exactly the recipient registrations';
  end if;
  if public.prepare_claimed_notification_push_target(v_job, v_claim, v_shared_device,
      v_old_token, 'development', v_bundle) is distinct from 'ready' then
    raise exception 'Exact current registration was not ready';
  end if;
  begin
    perform public.prepare_claimed_notification_push_target(v_job, gen_random_uuid(), v_shared_device,
      v_old_token, 'development', v_bundle);
    raise exception 'Wrong claim prepared a target';
  exception when serialization_failure then
    if sqlerrm <> 'notification_claim_lost' then raise; end if;
  end;
  begin
    perform public.prepare_claimed_notification_push_target(v_job, v_claim, v_shared_device,
      v_other_token, 'development', v_bundle);
    raise exception 'Foreign token fingerprint prepared a target';
  exception when no_data_found then
    if sqlerrm <> 'notification_target_missing' then raise; end if;
  end;
  perform set_config('request.jwt.claims', '{"role":"authenticated"}', true);
  begin
    perform public.prepare_claimed_notification_push_target(v_job, v_claim, v_shared_device,
      v_old_token, 'development', v_bundle);
    raise exception 'Ordinary request claim prepared a target';
  exception when insufficient_privilege then
    if sqlerrm <> 'notification_worker_required' then raise; end if;
  end;
  reset role;

  perform set_config('request.jwt.claim.sub', v_owner::text, true);
  perform set_config('request.jwt.claims', jsonb_build_object('role', 'authenticated', 'sub', v_owner)::text, true);
  set local role authenticated;
  if public.revoke_my_apns_device(v_shared_device) is distinct from true then
    raise exception 'Captured owner did not retire the matching registration';
  end if;
  if public.revoke_my_apns_device(v_shared_device) is distinct from false then
    raise exception 'Captured owner registration removal did not replay safely';
  end if;
  reset role;
  insert into cosign_private.apns_device_registrations (user_id, device_id, environment, bundle_id, device_token)
    values (v_owner, v_shared_device, 'development', v_bundle, v_replacement_token);

  perform set_config('request.jwt.claims', '{"role":"service_role"}', true);
  set local role service_role;
  if public.prepare_claimed_notification_push_target(v_job, v_claim, v_shared_device,
      v_old_token, 'development', v_bundle) is distinct from 'invalidated'
      or public.prepare_claimed_notification_push_target(v_job, v_claim, v_sibling_device,
        v_sibling_token, 'development', v_bundle) is distinct from 'ready' then
    raise exception 'Retired target was not invalidated or active sibling was blocked';
  end if;
  reset role;

  select target.updated_at into strict v_retired_at
    from cosign_private.notification_push_target_deliveries target
    where target.job_id = v_job and target.device_id = v_shared_device
      and target.state = 'invalidated' and target.last_error_code = 'device_unregistered' and target.attempt_count = 0;
  set local role service_role;
  if public.prepare_claimed_notification_push_target(v_job, v_claim, v_shared_device,
      v_old_token, 'development', v_bundle) is distinct from 'invalidated' then
    raise exception 'Retired target did not retain its terminal decision';
  end if;
  reset role;
  if not exists (select 1 from cosign_private.notification_push_target_deliveries
        where job_id = v_job and device_id = v_shared_device and updated_at = v_retired_at)
      or not exists (select 1 from cosign_private.apns_device_registrations
        where user_id = v_owner and device_id = v_shared_device and device_token = v_replacement_token)
      or not exists (select 1 from cosign_private.apns_device_registrations
        where user_id = v_other_owner and device_id = v_shared_device and device_token = v_other_token)
      or not exists (select 1 from cosign_private.apns_device_registrations
        where user_id = v_owner and device_id = v_sibling_device and device_token = v_sibling_token) then
    raise exception 'Retirement touched a different registration or changed a terminal record on replay';
  end if;

  update cosign_private.notification_delivery_outbox
    set lease_expires_at = clock_timestamp() - interval '1 minute' where job_id = v_job;
  set local role service_role;
  begin
    perform public.prepare_claimed_notification_push_target(v_job, v_claim, v_sibling_device,
      v_sibling_token, 'development', v_bundle);
    raise exception 'Expired lease prepared an active target';
  exception when serialization_failure then
    if sqlerrm <> 'notification_claim_lost' then raise; end if;
  end;
  reset role;
end;
$$;

rollback;
select 'apns_push_target_before_send PASS' as result;
