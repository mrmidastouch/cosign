-- A claim contains a snapshot of the targets. As close to dispatch as
-- possible, verify that the same owner/device/token remains registered.
create function public.prepare_claimed_notification_push_target(
  p_job_id uuid,
  p_claim_token uuid,
  p_device_id uuid,
  p_device_token text,
  p_environment text,
  p_bundle_id text
)
returns text
language plpgsql security definer set search_path = ''
as $$
declare
  v_job cosign_private.notification_delivery_outbox%rowtype;
  v_target cosign_private.notification_push_target_deliveries%rowtype;
  v_token_hash text;
begin
  if auth.role() is distinct from 'service_role' then
    raise exception 'notification_worker_required' using errcode = '42501';
  end if;
  if p_job_id is null or p_claim_token is null or p_device_id is null
      or p_device_token is null or pg_catalog.length(p_device_token) not between 64 and 512
      or pg_catalog.length(p_device_token) % 2 <> 0
      or p_device_token !~ '^[0-9a-f]+$'
      or p_environment is null or p_environment not in ('development', 'production')
      or p_bundle_id is null then
    raise exception 'invalid_notification_target' using errcode = '22023';
  end if;
  v_token_hash := pg_catalog.md5(p_device_token);

  select * into v_job from cosign_private.notification_delivery_outbox job
    where job.job_id = p_job_id and job.channel = 'push' for update;
  if not found then raise exception 'notification_job_missing' using errcode = 'P0002'; end if;
  if v_job.state is distinct from 'sending' or v_job.claim_token is distinct from p_claim_token
      or v_job.lease_expires_at is null or v_job.lease_expires_at <= pg_catalog.clock_timestamp() then
    raise exception 'notification_claim_lost' using errcode = '40001';
  end if;

  select * into v_target from cosign_private.notification_push_target_deliveries target
    where target.job_id = p_job_id and target.recipient_user_id = v_job.recipient_user_id
      and target.device_id = p_device_id and target.environment = p_environment
      and target.bundle_id = p_bundle_id and target.device_token_hash = v_token_hash
    for update;
  if not found then raise exception 'notification_target_missing' using errcode = 'P0002'; end if;
  if v_target.state <> 'pending' then return v_target.state; end if;

  if exists (
    select 1 from cosign_private.apns_device_registrations registration
    where registration.user_id = v_job.recipient_user_id and registration.device_id = p_device_id
      and registration.environment = p_environment and registration.bundle_id = p_bundle_id
      and registration.device_token = p_device_token
  ) then
    return 'ready';
  end if;

  -- Only retire the outbox target. A registration created after this read
  -- must survive rather than being deleted by the old target's result.
  update cosign_private.notification_push_target_deliveries target
    set state = 'invalidated', last_error_code = 'device_unregistered',
        updated_at = pg_catalog.clock_timestamp()
    where target.job_id = p_job_id and target.device_id = p_device_id
      and target.environment = p_environment and target.bundle_id = p_bundle_id
      and target.device_token_hash = v_token_hash;
  return 'invalidated';
end;
$$;

revoke all on function public.prepare_claimed_notification_push_target(uuid, uuid, uuid, text, text, text)
  from public, anon, authenticated, service_role;
grant execute on function public.prepare_claimed_notification_push_target(uuid, uuid, uuid, text, text, text)
  to service_role;
