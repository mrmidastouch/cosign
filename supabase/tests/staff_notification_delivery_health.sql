-- Run after 20261106000200_staff_notification_delivery_health.sql.
-- Exercises only synthetic queue rows and rolls all changes back.
begin;

do $$
declare
  v_base public.in_app_notifications%rowtype;
  v_notification uuid;
begin
  select * into v_base
  from public.in_app_notifications notification
  where notification.recipient_user_id = '00000000-0000-0000-0000-000000000001'
    and notification.recipient_role = 'creator'
    and notification.event_type = 'private_message'
    and notification.deal_id is not null
  order by notification.created_at, notification.id
  limit 1;
  if not found then
    raise exception 'delivery-health test requires the disposable Creator notification fixture';
  end if;

  insert into public.in_app_notifications (
    recipient_user_id, recipient_role, event_type, source_kind,
    source_message_id, campaign_id, deal_id, brand_workspace_id,
    target_path, created_at
  ) values (
    v_base.recipient_user_id, 'creator', 'private_message', v_base.source_kind,
    'f3000000-0000-4000-8000-000000000701', v_base.campaign_id,
    v_base.deal_id, v_base.brand_workspace_id, v_base.target_path, now()
  ) returning id into v_notification;

  insert into cosign_private.notification_delivery_outbox (
    notification_id, recipient_user_id, recipient_role, channel, category,
    state, available_at, last_error_code, lease_expires_at
  ) values
    (v_notification, v_base.recipient_user_id, 'creator', 'email', 'deals',
      'queued', now() - interval '10 minutes', null, null),
    (v_notification, v_base.recipient_user_id, 'creator', 'push', 'deals',
      'sending', now(), null, now() - interval '1 minute')
  on conflict (notification_id, channel) do update set
    state = excluded.state,
    available_at = excluded.available_at,
    last_error_code = excluded.last_error_code,
    lease_expires_at = excluded.lease_expires_at,
    created_at = now(),
    updated_at = now();
end;
$$;

insert into auth.users (id, email, email_confirmed_at)
values ('f6100000-0000-0000-0000-000000000701', 'delivery-health@example.test', now());
select set_config('request.jwt.claim.sub', 'f6100000-0000-0000-0000-000000000701', false);
select set_config('request.jwt.claim.aal', 'aal2', false);
insert into cosign_private.staff_accounts(user_id)
values ('f6100000-0000-0000-0000-000000000701');
insert into cosign_private.staff_capabilities(user_id, capability)
values ('f6100000-0000-0000-0000-000000000701', 'notification_delivery:read');

set role authenticated;
do $$
declare v_health jsonb;
begin
  v_health := public.get_staff_notification_delivery_health();
  if v_health ->> 'window_days' <> '7'
      or v_health #>> '{channels,email,states,queued}' <> '1'
      or v_health #>> '{channels,push,states,sending}' <> '1'
      or v_health #>> '{attention,overdue_queued}' <> '1'
      or v_health #>> '{attention,expired_sending_leases}' <> '1' then
    raise exception 'aggregate delivery health did not report the synthetic states: %', v_health;
  end if;
  if (v_health ?| array['recipient_user_id', 'notification_id', 'target_path', 'email', 'token'])
      or (v_health #> '{channels,email}') ?| array['recipient', 'content', 'destination', 'provider_response'] then
    raise exception 'aggregate delivery health leaked recipient or delivery content';
  end if;
  if not has_function_privilege('authenticated',
        'public.get_staff_notification_delivery_health()', 'execute')
      or has_function_privilege('anon',
        'public.get_staff_notification_delivery_health()', 'execute') then
    raise exception 'delivery-health RPC grants are incorrect';
  end if;
end;
$$;
reset role;

select set_config('request.jwt.claim.aal', 'aal1', false);
set role authenticated;
do $$
declare v_denied boolean := false;
begin
  begin
    perform public.get_staff_notification_delivery_health();
  exception when insufficient_privilege then
    v_denied := true;
  end;
  if not v_denied then raise exception 'AAL1 Staff user read delivery health'; end if;
end;
$$;
reset role;

do $$
begin
  if (select count(*) from public.audit_events event
      where event.actor_user_id = 'f6100000-0000-0000-0000-000000000701'
        and event.action = 'staff_notification_delivery_health_read'
        and event.subject_type = 'notification_delivery_health') <> 1 then
    raise exception 'successful delivery-health read was not audited once';
  end if;
  if has_table_privilege('authenticated',
        'cosign_private.notification_delivery_outbox', 'select') then
    raise exception 'Staff gained direct notification outbox access';
  end if;
end;
$$;

select 'staff_notification_delivery_health PASS' as result;
rollback;
