-- Let a Circle owner change who may invite accepted Cosign friends after
-- creation. Keep the decision owner-only, serialized, idempotent, and audited.
alter table cosign_private.creator_circle_command_receipts
  drop constraint creator_circle_command_receipts_operation_check;
alter table cosign_private.creator_circle_command_receipts
  add constraint creator_circle_command_receipts_operation_check check (operation in (
    'create', 'join', 'respond_join_request', 'invite', 'respond_invite', 'leave',
    'transfer_owner', 'moderator', 'update_invite_policy', 'remove_member', 'close',
    'create_channel', 'archive_channel', 'send_message', 'redact_message', 'report'
  ));

alter table cosign_private.creator_circle_membership_events
  drop constraint creator_circle_membership_events_action_check;
alter table cosign_private.creator_circle_membership_events
  add constraint creator_circle_membership_events_action_check check (action in (
    'created', 'joined', 'invited', 'accepted_invite', 'declined_invite',
    'left', 'removed', 'ownership_transferred', 'closed', 'channel_created',
    'channel_archived', 'message_redacted', 'reported', 'moderator_promoted',
    'moderator_demoted', 'invite_policy_updated'
  ));

create function public.update_creator_circle_invite_policy(
  p_circle_id uuid,
  p_expected_invite_policy text,
  p_invite_policy text,
  p_request_id uuid
)
returns integer language plpgsql security definer set search_path = ''
as $$
declare
  v_actor uuid := auth.uid();
  v_circle public.creator_circles%rowtype;
  v_payload jsonb;
  v_prior jsonb;
  v_version integer;
begin
  perform cosign_private.require_complete_creator(v_actor);
  if p_circle_id is null or p_request_id is null
      or p_expected_invite_policy is null or p_invite_policy is null
      or p_expected_invite_policy not in ('managers_only', 'members')
      or p_invite_policy not in ('managers_only', 'members')
      or p_expected_invite_policy = p_invite_policy then
    raise exception 'invalid_creator_circle_invite_policy' using errcode = '22023';
  end if;

  v_payload := pg_catalog.jsonb_build_object(
    'circle_id', p_circle_id,
    'expected_invite_policy', p_expected_invite_policy,
    'invite_policy', p_invite_policy
  );
  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(
    v_actor::text || ':circle-request:' || p_request_id::text, 0));
  v_prior := cosign_private.creator_circle_check_receipt(
    v_actor, p_request_id, 'update_invite_policy', v_payload);
  if v_prior is not null then
    return (v_prior ->> 'version')::integer;
  end if;

  select * into v_circle from public.creator_circles circle
    where circle.id = p_circle_id for update;
  if not found or v_circle.owner_user_id <> v_actor or v_circle.state <> 'active' then
    raise exception 'creator_circle_invite_policy_unavailable' using errcode = '42501';
  end if;
  if v_circle.invite_policy <> p_expected_invite_policy then
    raise exception 'creator_circle_invite_policy_changed' using errcode = '40001';
  end if;

  update public.creator_circles circle set
    invite_policy = p_invite_policy,
    version = circle.version + 1
    where circle.id = p_circle_id
    returning version into v_version;

  insert into cosign_private.creator_circle_membership_events (
    circle_id, actor_user_id, request_id, action, details
  ) values (p_circle_id, v_actor, p_request_id, 'invite_policy_updated',
    pg_catalog.jsonb_build_object(
      'previous_invite_policy', p_expected_invite_policy,
      'invite_policy', p_invite_policy
    ));
  insert into public.audit_events (
    actor_user_id, action, subject_type, subject_id, request_id, details
  ) values (v_actor, 'creator_circle_invite_policy_updated', 'creator_circle',
    p_circle_id, p_request_id, pg_catalog.jsonb_build_object(
      'previous_invite_policy', p_expected_invite_policy,
      'invite_policy', p_invite_policy
    ));
  perform cosign_private.creator_circle_save_receipt(v_actor, p_request_id,
    'update_invite_policy', v_payload, pg_catalog.jsonb_build_object('version', v_version));
  return v_version;
end;
$$;
revoke all on function public.update_creator_circle_invite_policy(uuid, text, text, uuid)
  from public, anon, authenticated;
grant execute on function public.update_creator_circle_invite_policy(uuid, text, text, uuid)
  to authenticated;
