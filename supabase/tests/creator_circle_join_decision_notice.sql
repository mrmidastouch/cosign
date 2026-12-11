-- Decisions are produced by the Circle RPCs and rolled back with the fixture.
begin;

insert into auth.users (id) values
  ('e9560000-0000-4000-8000-000000000001'),
  ('e9560000-0000-4000-8000-000000000002'),
  ('e9560000-0000-4000-8000-000000000003');
insert into public.profiles (id, kind, handle, display_name, owner_user_id)
select gen_random_uuid(), 'creator', 'join_decision_' || right(id::text, 1),
  'Join Decision Creator ' || right(id::text, 1), id
from auth.users where id::text like 'e9560000-0000-4000-8000-00000000000%';
insert into public.creator_accounts (user_id, profile_id, onboarding_state)
select owner_user_id, id, 'complete' from public.profiles
where owner_user_id::text like 'e9560000-0000-4000-8000-00000000000%';
with awards as (
  insert into cosign_private.creator_credit_ledger_entries
    (entry_id, creator_user_id, entry_type, source_type, source_event_id, amount, reason_code)
  select gen_random_uuid(), id, 'award', 'creator_profile_completed', gen_random_uuid(), 3500,
    'test_join_decision_notice'
  from auth.users where id::text like 'e9560000-0000-4000-8000-00000000000%'
  returning entry_id
)
insert into cosign_private.creator_credit_ledger_events (entry_id, state, reason_code)
select entry_id, 'posted', 'test_join_decision_notice' from awards;

do $$
declare
  v_manager constant uuid := 'e9560000-0000-4000-8000-000000000001';
  v_requester constant uuid := 'e9560000-0000-4000-8000-000000000002';
  v_outsider constant uuid := 'e9560000-0000-4000-8000-000000000003';
  v_requester_profile uuid;
  v_public_circle uuid;
  v_closed_circle uuid;
  v_tied_circle uuid;
  v_other_circle uuid;
  v_join_key uuid := gen_random_uuid();
  v_decline_key uuid := gen_random_uuid();
  v_approve_key uuid := gen_random_uuid();
  v_closed_approve_key uuid := gen_random_uuid();
  v_shared_decline_key uuid := gen_random_uuid();
  v_join_notice uuid;
  v_decline_notice uuid;
  v_approve_notice uuid;
  v_closed_approve_notice uuid;
  v_ambiguous_notice uuid;
  v_decided_at timestamptz;
  v_version integer;
  v_other_version integer;
  v_decision record;
begin
  if has_function_privilege('anon', 'public.get_my_creator_circle_join_decision_notice(uuid)', 'execute')
    or has_function_privilege('service_role', 'public.get_my_creator_circle_join_decision_notice(uuid)', 'execute')
    or not has_function_privilege('authenticated',
      'public.get_my_creator_circle_join_decision_notice(uuid)', 'execute') then
    raise exception 'Circle join-decision lookup grants are incorrect';
  end if;
  select id into strict v_requester_profile from public.profiles where owner_user_id = v_requester;

  set local role authenticated;
  perform set_config('request.jwt.claim.sub', v_manager::text, true);
  v_public_circle := public.create_creator_circle(
    'Join decision fixture', 'ugc', null, 'Disposable decision notification fixture.',
    'public', 'managers_only', gen_random_uuid());
  v_closed_circle := public.create_creator_circle(
    'Join decision closed fixture', 'ugc', null, 'Disposable closed Circle fixture.',
    'public', 'managers_only', gen_random_uuid());

  perform set_config('request.jwt.claim.sub', v_requester::text, true);
  select membership_version into strict v_version from public.join_creator_circle(v_public_circle, v_join_key);
  perform set_config('request.jwt.claim.sub', v_manager::text, true);
  select notification_id into strict v_join_notice from public.list_my_in_app_notifications_for_role('creator')
    where source_message_id = v_join_key and event_type = 'circle_join_request';
  if exists (select 1 from public.get_my_creator_circle_join_decision_notice(v_join_notice)) then
    raise exception 'a manager join request was treated as a requester decision';
  end if;
  perform * from public.respond_to_creator_circle_join_request_version(
    v_public_circle, v_requester_profile, v_version, 'decline', v_decline_key);

  perform set_config('request.jwt.claim.sub', v_requester::text, true);
  select notification_id, created_at into strict v_decline_notice, v_decided_at
  from public.list_my_in_app_notifications_for_role('creator')
  where source_message_id = v_decline_key and event_type = 'circle_join_declined';
  select * into strict v_decision from public.get_my_creator_circle_join_decision_notice(v_decline_notice);
  if v_decision.notification_id is distinct from v_decline_notice
    or v_decision.circle_id is distinct from v_public_circle
    or v_decision.decision is distinct from 'declined'
    or v_decision.decided_at is distinct from v_decided_at
    or v_decision.circle_name is distinct from 'Join decision fixture'
    or v_decision.can_open_circle is distinct from false then
    raise exception 'the initial decline did not return the exact decision and public Circle name';
  end if;

  select membership_version into strict v_version
    from public.join_creator_circle(v_public_circle, gen_random_uuid());
  perform set_config('request.jwt.claim.sub', v_manager::text, true);
  perform * from public.respond_to_creator_circle_join_request_version(
    v_public_circle, v_requester_profile, v_version, 'approve', v_approve_key);
  perform set_config('request.jwt.claim.sub', v_requester::text, true);
  select notification_id into strict v_approve_notice from public.list_my_in_app_notifications_for_role('creator')
    where source_message_id = v_approve_key and event_type = 'circle_join_approved';
  if not exists (select 1 from public.get_my_creator_circle_join_decision_notice(v_decline_notice)
        where circle_id = v_public_circle and decision = 'declined' and decided_at = v_decided_at and can_open_circle)
    or not exists (select 1 from public.get_my_creator_circle_join_decision_notice(v_approve_notice)
        where circle_id = v_public_circle and decision = 'approved' and can_open_circle) then
    raise exception 'reapplication rewrote a decision or failed to grant current room access';
  end if;

  perform public.leave_creator_circle(v_public_circle, gen_random_uuid());
  if not exists (select 1 from public.get_my_creator_circle_join_decision_notice(v_approve_notice)
      where decision = 'approved' and circle_name = 'Join decision fixture' and not can_open_circle) then
    raise exception 'leaving lost the old approval or retained room access';
  end if;
  select membership_version into strict v_version
    from public.join_creator_circle(v_public_circle, gen_random_uuid());
  perform set_config('request.jwt.claim.sub', v_manager::text, true);
  perform * from public.respond_to_creator_circle_join_request_version(
    v_public_circle, v_requester_profile, v_version, 'approve', gen_random_uuid());
  perform public.remove_creator_circle_member(v_public_circle, v_requester_profile, gen_random_uuid());
  perform set_config('request.jwt.claim.sub', v_requester::text, true);
  if not exists (select 1 from public.get_my_creator_circle_join_decision_notice(v_approve_notice)
      where decision = 'approved' and circle_name = 'Join decision fixture' and not can_open_circle) then
    raise exception 'removal lost the old approval or retained room access';
  end if;

  select membership_version into strict v_version
    from public.join_creator_circle(v_closed_circle, gen_random_uuid());
  perform set_config('request.jwt.claim.sub', v_manager::text, true);
  perform * from public.respond_to_creator_circle_join_request_version(
    v_closed_circle, v_requester_profile, v_version, 'approve', v_closed_approve_key);
  perform public.close_creator_circle(v_closed_circle, gen_random_uuid());
  perform set_config('request.jwt.claim.sub', v_requester::text, true);
  select notification_id into strict v_closed_approve_notice from public.list_my_in_app_notifications_for_role('creator')
    where source_message_id = v_closed_approve_key and event_type = 'circle_join_approved';
  if not exists (select 1 from public.get_my_creator_circle_join_decision_notice(v_closed_approve_notice)
        where decision = 'approved' and circle_name = 'Join decision closed fixture' and can_open_circle)
    or not exists (select 1 from public.get_creator_circle_room(v_closed_circle) where state = 'closed') then
    raise exception 'closure revoked access to the still-joined read-only room';
  end if;
  perform public.leave_creator_circle(v_closed_circle, gen_random_uuid());
  if not exists (select 1 from public.get_my_creator_circle_join_decision_notice(v_closed_approve_notice)
      where decision = 'approved' and circle_id is null and circle_name is null and not can_open_circle) then
    raise exception 'the historical decision disclosed a closed room after the member left';
  end if;

  perform set_config('request.jwt.claim.sub', v_outsider::text, true);
  if exists (select 1 from public.get_my_creator_circle_join_decision_notice(v_decline_notice))
    or exists (select 1 from public.get_my_creator_circle_join_decision_notice(v_approve_notice)) then
    raise exception 'another Creator could read the requester’s decision';
  end if;
  perform set_config('request.jwt.claim.sub', v_manager::text, true);
  if exists (select 1 from public.get_my_creator_circle_join_decision_notice(v_approve_notice)) then
    raise exception 'the Circle manager could read a requester-owned decision notice';
  end if;

  reset role;
  -- Simulate a later visibility change with a fixture-only update. A private
  -- room is outside the directory even if the recipient remembers its ID.
  update public.creator_circles set visibility = 'private' where id = v_public_circle;
  set local role authenticated;
  perform set_config('request.jwt.claim.sub', v_requester::text, true);
  if not exists (select 1 from public.get_my_creator_circle_join_decision_notice(v_approve_notice)
      where decision = 'approved' and circle_id is null and circle_name is null and not can_open_circle)
    or not exists (select 1 from public.get_my_creator_circle_join_decision_notice(v_decline_notice)
      where decision = 'declined' and circle_id is null and circle_name is null and not can_open_circle) then
    raise exception 'the historical decision disclosed a private room to a former member';
  end if;

  reset role;
  -- A valid-looking UUID and event type cannot replace the decision's path or date.
  update public.in_app_notifications set target_path = '/app/creator/community?circle=' || v_closed_circle::text
    where id = v_approve_notice;
  set local role authenticated;
  if exists (select 1 from public.get_my_creator_circle_join_decision_notice(v_approve_notice)) then
    raise exception 'a substituted Circle target matched the approval';
  end if;
  reset role;
  update public.in_app_notifications
    set target_path = '/app/creator/community?circle=' || v_public_circle::text,
      created_at = created_at + interval '1 second'
    where id = v_approve_notice;
  set local role authenticated;
  if exists (select 1 from public.get_my_creator_circle_join_decision_notice(v_approve_notice)) then
    raise exception 'a substituted decision timestamp matched the approval';
  end if;
  reset role;
  update public.in_app_notifications
    set target_path = '/app/creator/community',
      created_at = created_at - interval '1 second', event_type = 'circle_join_declined'
    where id = v_approve_notice;
  set local role authenticated;
  if exists (select 1 from public.get_my_creator_circle_join_decision_notice(v_approve_notice))
    or exists (select 1 from public.get_my_creator_circle_join_decision_notice(null)) then
    raise exception 'a mismatched decision action or absent ID matched the decision';
  end if;

  -- Request IDs are scoped to the manager. Two managers can reuse a key in
  -- one transaction, leaving an old decline path with no unique event.
  perform set_config('request.jwt.claim.sub', v_manager::text, true);
  v_tied_circle := public.create_creator_circle(
    'Join decision tied fixture', 'ugc', null, 'Disposable shared decline key fixture.',
    'public', 'managers_only', gen_random_uuid());
  perform set_config('request.jwt.claim.sub', v_outsider::text, true);
  v_other_circle := public.create_creator_circle(
    'Join decision other fixture', 'ugc', null, 'Disposable other manager fixture.',
    'public', 'managers_only', gen_random_uuid());
  perform set_config('request.jwt.claim.sub', v_requester::text, true);
  select membership_version into strict v_version from public.join_creator_circle(v_tied_circle, gen_random_uuid());
  select membership_version into strict v_other_version from public.join_creator_circle(v_other_circle, gen_random_uuid());
  perform set_config('request.jwt.claim.sub', v_manager::text, true);
  perform * from public.respond_to_creator_circle_join_request_version(
    v_tied_circle, v_requester_profile, v_version, 'decline', v_shared_decline_key);
  perform set_config('request.jwt.claim.sub', v_outsider::text, true);
  perform * from public.respond_to_creator_circle_join_request_version(
    v_other_circle, v_requester_profile, v_other_version, 'decline', v_shared_decline_key);
  perform set_config('request.jwt.claim.sub', v_requester::text, true);
  select notification_id into strict v_ambiguous_notice from public.list_my_in_app_notifications_for_role('creator')
    where source_message_id = v_shared_decline_key and event_type = 'circle_join_declined';
  if exists (select 1 from public.get_my_creator_circle_join_decision_notice(v_ambiguous_notice)) then
    raise exception 'a shared request key and timestamp resolved an ambiguous decline';
  end if;
  reset role;
end;
$$;

rollback;
select 'creator_circle_join_decision_notice PASS' as result;
