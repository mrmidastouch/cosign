-- PostgreSQL must expose the same oldest notice after an insert shifts the loaded window.
begin;

create temporary table notification_window_template as
select recipient_user_id, recipient_role, event_type, source_kind,
  campaign_id, deal_id, brand_workspace_id, target_path
from public.in_app_notifications
where recipient_user_id = '00000000-0000-0000-0000-000000000001'
  and recipient_role = 'creator' and deal_id is not null
order by created_at desc, id desc limit 1;

insert into public.in_app_notifications (
  id, recipient_user_id, recipient_role, event_type, source_kind, source_message_id,
  campaign_id, deal_id, brand_workspace_id, target_path, created_at
)
select md5('notice-window-' || n)::uuid, recipient_user_id, recipient_role, event_type,
  source_kind, md5('notice-window-source-' || n)::uuid, campaign_id, deal_id,
  brand_workspace_id, target_path, '2040-11-25T02:00:00.111000Z'::timestamptz
    + (n / 2) * interval '1 microsecond'
from notification_window_template cross join generate_series(1,40) n;

select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000001', true);
set local role authenticated;
do $$
declare
  v_first record;
  v_boundary record;
begin
  select * into strict v_first from public.list_my_in_app_notifications_for_role('creator', null, null, 20)
    offset 19 limit 1;
  select * into strict v_boundary from public.list_my_in_app_notifications_for_role(
    'creator', v_first.created_at, v_first.notification_id, 20) offset 19 limit 1;
  if v_boundary.notification_id <> md5('notice-window-1')::uuid or v_boundary.read_at is not null then
    raise exception 'the oldest already-loaded notice was not the unread fixture';
  end if;
  perform set_config('cosign.test.notice_window_boundary', v_boundary.notification_id::text, true);
  perform public.mark_my_in_app_notification_read(v_boundary.notification_id);
end;
$$;
reset role;

insert into public.in_app_notifications (
  id, recipient_user_id, recipient_role, event_type, source_kind, source_message_id,
  campaign_id, deal_id, brand_workspace_id, target_path, created_at
)
select md5('notice-window-' || n)::uuid, recipient_user_id, recipient_role, event_type,
  source_kind, md5('notice-window-source-' || n)::uuid, campaign_id, deal_id,
  brand_workspace_id, target_path, '2040-11-25T02:00:00.111000Z'::timestamptz
    + (n / 2) * interval '1 microsecond'
from notification_window_template cross join generate_series(41,58) n;

set local role authenticated;
do $$
declare
  v_original uuid := current_setting('cosign.test.notice_window_boundary')::uuid;
  v_before timestamptz;
  v_before_id uuid;
  v_row record;
  v_seen uuid[] := '{}';
  v_count integer := 0;
begin
  for page in 1..3 loop
    for v_row in select * from public.list_my_in_app_notifications_for_role(
      'creator', v_before, v_before_id, 20
    ) loop
      if v_row.notification_id = any(v_seen)
          or (v_before is not null and (v_row.created_at, v_row.notification_id) >= (v_before, v_before_id)) then
        raise exception 'notification cursor repeated a row or lost microsecond/UUID order';
      end if;
      v_seen := array_append(v_seen, v_row.notification_id);
      v_before := v_row.created_at;
      v_before_id := v_row.notification_id;
      if v_row.notification_id = v_original then
        if page <> 3 or v_row.read_at is null then
          raise exception 'the exact old notice did not return at the expected page with its updated read state';
        end if;
        v_count := v_count + 1;
      end if;
    end loop;
  end loop;
  if v_count <> 1 or exists (select 1 from public.list_my_in_app_notifications_for_role('brand')
    where notification_id = v_original) then
    raise exception 'the old notice was lost or visible in another role';
  end if;

  perform set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000006', true);
  if exists (select 1 from public.list_my_in_app_notifications_for_role('creator')
    where notification_id = v_original) then
    raise exception 'the old notice was exposed to another account';
  end if;
end;
$$;
reset role;
rollback;

select 'in_app_notification_loaded_window PASS' as result;
