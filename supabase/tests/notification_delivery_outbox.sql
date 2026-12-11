-- Disposable PostgreSQL contract for opt-in Brevo email delivery.
-- Run immediately after 20261022000100_notification_delivery_outbox.sql.
-- The transaction uses one existing Creator notification as a private template
-- and rolls back every preference, notification, and delivery-job mutation.

begin;

create function pg_temp.create_private_message_notification(
  p_template public.in_app_notifications,
  p_message_id uuid
)
returns uuid
language plpgsql
as $$
declare
  v_thread_id uuid;
  v_sender_id uuid;
  v_sent_at timestamptz := pg_catalog.clock_timestamp();
  v_notification_id uuid;
begin
  select thread.id into v_thread_id
  from public.deal_private_threads thread
  where thread.deal_id = p_template.deal_id;
  select message.sender_user_id into v_sender_id
  from public.deal_private_messages message
  where message.id = p_template.source_message_id
    and message.deal_id = p_template.deal_id;
  if v_thread_id is null or v_sender_id is null
      or v_sender_id = p_template.recipient_user_id then
    raise exception 'notification outbox fixture has no valid message sender';
  end if;

  insert into public.deal_private_messages (
    id, deal_id, thread_id, sender_user_id, body, sent_at
  ) values (
    p_message_id, p_template.deal_id, v_thread_id, v_sender_id,
    'Email delivery regression ' || p_message_id::text, v_sent_at
  );
  insert into public.in_app_notifications (
    recipient_user_id, recipient_role, event_type, source_kind,
    source_message_id, campaign_id, deal_id, brand_workspace_id,
    target_path, created_at
  ) values (
    p_template.recipient_user_id, p_template.recipient_role,
    'private_message', 'private', p_message_id, p_template.campaign_id,
    p_template.deal_id, p_template.brand_workspace_id,
    p_template.target_path, v_sent_at
  ) returning id into v_notification_id;
  return v_notification_id;
end;
$$;

do $$
begin
  if not exists (
      select 1 from public.in_app_notifications notification
      where notification.recipient_user_id = '00000000-0000-0000-0000-000000000001'
        and notification.recipient_role = 'creator'
        and notification.event_type = 'private_message'
        and notification.deal_id is not null
    ) then
    raise exception 'notification outbox test requires an authorized Creator notification';
  end if;
  if has_table_privilege('authenticated',
        'cosign_private.notification_delivery_outbox', 'select,insert,update,delete')
      or has_table_privilege('anon',
        'cosign_private.notification_delivery_outbox', 'select,insert,update,delete')
      or has_function_privilege('authenticated',
        'public.claim_notification_email_jobs(integer,uuid)', 'execute')
      or has_function_privilege('anon',
        'public.claim_notification_email_jobs(integer,uuid)', 'execute')
      or not has_function_privilege('service_role',
        'public.claim_notification_email_jobs(integer,uuid)', 'execute')
      or has_function_privilege('authenticated',
        'public.finish_notification_email_job(uuid,uuid,text,text)', 'execute')
      or has_function_privilege('anon',
        'public.finish_notification_email_job(uuid,uuid,text,text)', 'execute')
      or not has_function_privilege('service_role',
        'public.finish_notification_email_job(uuid,uuid,text,text)', 'execute') then
    raise exception 'notification worker storage or RPC grants are too broad';
  end if;
end;
$$;

update auth.users
  set email = 'notification-outbox-creator@example.test',
      confirmed_at = now(), email_confirmed_at = now()
  where id = '00000000-0000-0000-0000-000000000001';
insert into public.notification_preferences (
  user_id, role, push_enabled, email_enabled, category_preferences, version
) values (
  '00000000-0000-0000-0000-000000000001', 'creator', false, true,
  '{"campaigns":true,"deals":true,"payments":true,"community":true,"progression":true,"support":true}'::jsonb,
  1
) on conflict (user_id, role) do update
  set push_enabled = false,
      email_enabled = excluded.email_enabled,
      category_preferences = excluded.category_preferences,
      version = public.notification_preferences.version + 1,
      updated_at = now();

do $$
declare
  v_base public.in_app_notifications%rowtype;
  v_notification uuid;
  v_job uuid;
  v_claimed record;
  v_count integer;
  v_state text;
  v_token uuid := 'f4000000-0000-4000-8000-000000000001';
begin
  select * into v_base from public.in_app_notifications notification
    where notification.recipient_user_id = '00000000-0000-0000-0000-000000000001'
      and notification.recipient_role = 'creator'
      and notification.event_type = 'private_message'
      and notification.deal_id is not null
    order by notification.created_at, notification.id limit 1;

  -- An enabled channel/category queues exactly one private job while the
  -- in-app notification remains independently available.
  v_notification := pg_temp.create_private_message_notification(
    v_base, 'f3000000-0000-4000-8000-000000000001'
  );
  if (select count(*) from cosign_private.notification_delivery_outbox job
        where job.notification_id = v_notification and job.channel = 'email'
          and job.state = 'queued' and job.category = 'deals') <> 1
      or (select email_state from public.in_app_notifications
        where id = v_notification) <> 'pending'
      or (select in_app_delivered_at from public.in_app_notifications
        where id = v_notification) is null then
    raise exception 'opted-in notification did not queue email independently of in-app delivery';
  end if;
  select job_id into v_job from cosign_private.notification_delivery_outbox
    where notification_id = v_notification and channel = 'email';

  -- A disabled channel leaves the in-app event intact and creates no email job.
  update public.notification_preferences set email_enabled = false,
    version = version + 1, updated_at = now()
    where user_id = v_base.recipient_user_id and role = 'creator';
  v_notification := pg_temp.create_private_message_notification(
    v_base, 'f3000000-0000-4000-8000-000000000002'
  );
  if exists (select 1 from cosign_private.notification_delivery_outbox
      where notification_id = v_notification)
      or (select email_state from public.in_app_notifications
        where id = v_notification) <> 'not_configured'
      or (select in_app_delivered_at from public.in_app_notifications
        where id = v_notification) is null then
    raise exception 'email opt-out suppressed or hid the in-app notification incorrectly';
  end if;
  update public.notification_preferences set email_enabled = true,
    version = version + 1, updated_at = now()
    where user_id = v_base.recipient_user_id and role = 'creator';

  -- Only the service role can claim a job. Returned data is limited to the
  -- generic worker contract: IDs, role, event/category, and confirmed email.
  perform set_config('request.jwt.claim.role', 'service_role', true);
  select * into v_claimed from public.claim_notification_email_jobs(1, v_token);
  if v_claimed.job_id is distinct from v_job
      or v_claimed.email is distinct from 'notification-outbox-creator@example.test'
      or v_claimed.recipient_role is distinct from 'creator'
      or v_claimed.category is distinct from 'deals'
      or v_claimed.event_type is distinct from 'private_message' then
    raise exception 'worker did not claim the expected eligible email job';
  end if;
  select count(*) into v_count from public.claim_notification_email_jobs(
    1, 'f4000000-0000-4000-8000-000000000002'
  );
  if v_count <> 0 then raise exception 'claimed job was concurrently claimable'; end if;
  begin
    perform public.finish_notification_email_job(
      v_job, 'f4000000-0000-4000-8000-000000000099', 'delivered', null
    );
    raise exception 'a stale claim token finished the email job';
  exception when serialization_failure then
    if sqlerrm <> 'notification_claim_lost' then raise; end if;
  end;
  v_state := public.finish_notification_email_job(
    v_job, v_token, 'retry', 'rate_limited'
  );
  if v_state is distinct from 'queued'
      or (select attempt_count from cosign_private.notification_delivery_outbox
        where job_id = v_job) <> 1
      or (select last_error_code from cosign_private.notification_delivery_outbox
        where job_id = v_job) <> 'rate_limited'
      or (select available_at <= now() from cosign_private.notification_delivery_outbox
        where job_id = v_job)
      or (select email_state from public.in_app_notifications
        where id = (select notification_id from cosign_private.notification_delivery_outbox
          where job_id = v_job)) <> 'pending' then
    raise exception 'retry did not preserve state and apply a delayed backoff';
  end if;
  perform set_config('request.jwt.claim.role', '', true);

  -- Make the retry eligible in the disposable database, claim it again with a
  -- fresh token, then confirm provider acceptance updates both durable states.
  update cosign_private.notification_delivery_outbox set available_at = now() - interval '1 second'
    where job_id = v_job;
  perform set_config('request.jwt.claim.role', 'service_role', true);
  select * into v_claimed from public.claim_notification_email_jobs(
    1, 'f4000000-0000-4000-8000-000000000003'
  );
  if v_claimed.job_id is distinct from v_job
      or (select attempt_count from cosign_private.notification_delivery_outbox
        where job_id = v_job) <> 2 then
    raise exception 'eligible retry was not reclaimed exactly once';
  end if;
  v_state := public.finish_notification_email_job(
    v_job, 'f4000000-0000-4000-8000-000000000003', 'delivered', null
  );
  if v_state is distinct from 'delivered'
      or (select email_state from public.in_app_notifications
        where id = (select notification_id from cosign_private.notification_delivery_outbox
          where job_id = v_job)) <> 'delivered'
      or (select delivered_at from cosign_private.notification_delivery_outbox
        where job_id = v_job) is null then
    raise exception 'provider acceptance did not confirm durable delivery';
  end if;
  perform set_config('request.jwt.claim.role', '', true);

  -- A queued job is suppressed before send if consent is withdrawn after it
  -- was queued. No message body or private path is exposed to the worker.
  update public.notification_preferences set email_enabled = true,
    version = version + 1, updated_at = now()
    where user_id = v_base.recipient_user_id and role = 'creator';
  v_notification := pg_temp.create_private_message_notification(
    v_base, 'f3000000-0000-4000-8000-000000000003'
  );
  update public.notification_preferences set email_enabled = false,
    version = version + 1, updated_at = now()
    where user_id = v_base.recipient_user_id and role = 'creator';
  perform set_config('request.jwt.claim.role', 'service_role', true);
  select count(*) into v_count from public.claim_notification_email_jobs(
    10, 'f4000000-0000-4000-8000-000000000004'
  );
  if v_count <> 0
      or (select state from cosign_private.notification_delivery_outbox
        where notification_id = v_notification and channel = 'email') is distinct from 'suppressed'
      or (select last_error_code from cosign_private.notification_delivery_outbox
        where notification_id = v_notification and channel = 'email') is distinct from 'preference_disabled'
      or (select email_state from public.in_app_notifications
        where id = v_notification) is distinct from 'not_configured' then
    raise exception 'withdrawn email consent did not suppress the queued job';
  end if;
  perform set_config('request.jwt.claim.role', '', true);

  update public.notification_preferences set email_enabled = true,
    version = version + 1, updated_at = now()
    where user_id = v_base.recipient_user_id and role = 'creator';
  v_notification := pg_temp.create_private_message_notification(
    v_base, 'f3000000-0000-4000-8000-000000000004'
  );
  update auth.users set email_confirmed_at = null, confirmed_at = null
    where id = v_base.recipient_user_id;
  perform set_config('request.jwt.claim.role', 'service_role', true);
  select count(*) into v_count from public.claim_notification_email_jobs(
    10, 'f4000000-0000-4000-8000-000000000005'
  );
  if v_count <> 0
      or (select state from cosign_private.notification_delivery_outbox
        where notification_id = v_notification and channel = 'email') is distinct from 'suppressed'
      or (select last_error_code from cosign_private.notification_delivery_outbox
        where notification_id = v_notification and channel = 'email') is distinct from 'email_unconfirmed' then
    raise exception 'unconfirmed email was not suppressed';
  end if;
  perform set_config('request.jwt.claim.role', '', true);

  -- A permanent provider rejection is terminal and reflected on the in-app row.
  update auth.users set email_confirmed_at = now(), confirmed_at = now()
    where id = v_base.recipient_user_id;
  v_notification := pg_temp.create_private_message_notification(
    v_base, 'f3000000-0000-4000-8000-000000000005'
  );
  perform set_config('request.jwt.claim.role', 'service_role', true);
  select count(*) into v_count from public.claim_notification_email_jobs(
    1, 'f4000000-0000-4000-8000-000000000008'
  );
  select job_id into v_job from cosign_private.notification_delivery_outbox
    where notification_id = v_notification and channel = 'email';
  v_state := public.finish_notification_email_job(
    v_job, 'f4000000-0000-4000-8000-000000000008', 'failed', 'provider_rejected'
  );
  if v_count <> 1
      or v_state is distinct from 'failed'
      or (select state from cosign_private.notification_delivery_outbox
        where job_id = v_job) is distinct from 'failed'
      or (select last_error_code from cosign_private.notification_delivery_outbox
        where job_id = v_job) is distinct from 'provider_rejected'
      or (select email_state from public.in_app_notifications
        where id = v_notification) is distinct from 'failed' then
    raise exception 'permanent provider rejection was not recorded as terminal';
  end if;
  perform set_config('request.jwt.claim.role', '', true);

  -- Exhausted jobs fail closed instead of being retried indefinitely.
  v_notification := pg_temp.create_private_message_notification(
    v_base, 'f3000000-0000-4000-8000-000000000006'
  );
  update cosign_private.notification_delivery_outbox set attempt_count = 8
    where notification_id = v_notification and channel = 'email';
  perform set_config('request.jwt.claim.role', 'service_role', true);
  select count(*) into v_count from public.claim_notification_email_jobs(
    10, 'f4000000-0000-4000-8000-000000000009'
  );
  if v_count <> 0
      or (select state from cosign_private.notification_delivery_outbox
        where notification_id = v_notification and channel = 'email') is distinct from 'failed'
      or (select last_error_code from cosign_private.notification_delivery_outbox
        where notification_id = v_notification and channel = 'email') is distinct from 'attempt_limit'
      or (select email_state from public.in_app_notifications
        where id = v_notification) is distinct from 'failed' then
    raise exception 'attempt limit did not terminate the exhausted job';
  end if;
  perform set_config('request.jwt.claim.role', '', true);

  -- Invalid batch parameters are rejected before touching jobs.
  perform set_config('request.jwt.claim.role', 'service_role', true);
  begin
    perform * from public.claim_notification_email_jobs(21,
      'f4000000-0000-4000-8000-000000000007');
    raise exception 'oversized worker batch was accepted';
  exception when invalid_parameter_value then
    if sqlerrm <> 'invalid_notification_batch' then raise; end if;
  end;
  perform set_config('request.jwt.claim.role', '', true);
end;
$$;

rollback;
select 'notification_delivery_outbox PASS' as result;
