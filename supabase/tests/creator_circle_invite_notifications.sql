-- Run after migrations through 20260926160000 in the shared disposable test DB.
insert into auth.users (id) values
  ('f0000000-0000-4000-8000-000000000061'),
  ('f0000000-0000-4000-8000-000000000062');
insert into public.profiles (id, kind, handle, display_name, owner_user_id) values
  ('f1000000-0000-4000-8000-000000000061','creator','circle_notify_owner',
    'Circle Notify Owner','f0000000-0000-4000-8000-000000000061'),
  ('f1000000-0000-4000-8000-000000000062','creator','circle_notify_target',
    'Circle Notify Target','f0000000-0000-4000-8000-000000000062');
insert into public.creator_accounts (user_id, profile_id, onboarding_state) values
  ('f0000000-0000-4000-8000-000000000061','f1000000-0000-4000-8000-000000000061','complete'),
  ('f0000000-0000-4000-8000-000000000062','f1000000-0000-4000-8000-000000000062','complete');
insert into public.creator_friend_connections
  (user_low_id, user_high_id, requested_by_user_id, state) values
  ('f0000000-0000-4000-8000-000000000051',
   'f0000000-0000-4000-8000-000000000062',
   'f0000000-0000-4000-8000-000000000051','accepted');

select set_config('request.jwt.claim.sub','f0000000-0000-4000-8000-000000000051',false);
set role authenticated;
do $$
declare
  v_circle uuid;
  v_invitation uuid;
begin
  select circle.id into v_circle from public.creator_circles circle
    where circle.owner_user_id = 'f0000000-0000-4000-8000-000000000051'
      and circle.name = 'Private Studio' and circle.state = 'active';
  if v_circle is null then raise exception 'Circle notification fixture is missing'; end if;
  v_invitation := public.invite_creator_to_circle(
    v_circle, 'f1000000-0000-4000-8000-000000000062',
    'f4000000-0000-4000-8000-000000000061');
  perform pg_catalog.set_config(
    'cosign.test.circle_notification_invitation', v_invitation::text, false);
end;
$$;
reset role;

select set_config('request.jwt.claim.sub','f0000000-0000-4000-8000-000000000062',false);
set role authenticated;
do $$
declare
  v_invitation uuid := current_setting('cosign.test.circle_notification_invitation')::uuid;
  v_notification record;
begin
  select * into v_notification
    from public.list_my_in_app_notifications_for_role('creator') notification
    where notification.event_type = 'circle_invite'
      and notification.source_message_id = v_invitation;
  if v_notification.notification_id is null
      or v_notification.campaign_id is not null
      or v_notification.deal_id is not null
      or v_notification.target_path <>
        '/app/creator/community?circleInvite=' || v_invitation::text then
    raise exception 'Circle invite notification did not expose its exact safe target';
  end if;
  if public.count_my_unread_in_app_notifications_for_role('creator') <> 1 then
    raise exception 'Circle invite did not increment the Creator unread count';
  end if;
  if public.mark_my_in_app_notification_read(v_notification.notification_id) is null then
    raise exception 'Circle invite notification could not be marked read';
  end if;
end;
$$;
reset role;

insert into public.creator_friend_blocks (blocker_user_id, blocked_user_id)
  values ('f0000000-0000-4000-8000-000000000062',
    'f0000000-0000-4000-8000-000000000051');
select set_config('request.jwt.claim.sub','f0000000-0000-4000-8000-000000000062',false);
set role authenticated;
do $$
begin
  if (select count(*) from public.list_my_in_app_notifications_for_role('creator')
      where event_type = 'circle_invite') <> 0 then
    raise exception 'Blocked Circle invitation remained readable';
  end if;
end;
$$;
reset role;
delete from public.creator_friend_blocks
  where blocker_user_id = 'f0000000-0000-4000-8000-000000000062'
    and blocked_user_id = 'f0000000-0000-4000-8000-000000000051';

select set_config('request.jwt.claim.sub','f0000000-0000-4000-8000-000000000062',false);
set role authenticated;
do $$
declare
  v_invitation uuid := current_setting('cosign.test.circle_notification_invitation')::uuid;
begin
  perform * from public.respond_to_creator_circle_invitation(
    v_invitation, 'decline', 'f4000000-0000-4000-8000-000000000062');
  if (select count(*) from public.list_my_in_app_notifications_for_role('creator')
      where event_type = 'circle_invite') <> 0 then
    raise exception 'Resolved Circle invitation remained readable';
  end if;
end;
$$;
reset role;
