-- Translate deterministic stale Circle versions for web without changing native RPCs.
create function public.respond_to_creator_circle_join_request_version_web(
  p_circle_id uuid, p_profile_id uuid, p_expected_version integer, p_action text, p_request_id uuid
) returns table (circle_id uuid, profile_id uuid, membership_state text, membership_version integer)
language plpgsql security invoker set search_path = '' as $$
begin
  return query select * from public.respond_to_creator_circle_join_request_version(
    p_circle_id, p_profile_id, p_expected_version, p_action, p_request_id
  );
exception when serialization_failure then
  if sqlerrm = 'creator_circle_join_request_changed' then
    raise exception 'creator_circle_join_request_changed' using errcode = 'P0001';
  end if;
  raise;
end;
$$;
revoke all on function public.respond_to_creator_circle_join_request_version_web(uuid, uuid, integer, text, uuid) from public, anon;
grant execute on function public.respond_to_creator_circle_join_request_version_web(uuid, uuid, integer, text, uuid) to authenticated;

create function public.update_creator_circle_invite_policy_version_web(
  p_circle_id uuid, p_expected_version integer, p_expected_invite_policy text, p_invite_policy text, p_request_id uuid
) returns integer
language plpgsql security invoker set search_path = '' as $$
begin
  return public.update_creator_circle_invite_policy_version(
    p_circle_id, p_expected_version, p_expected_invite_policy, p_invite_policy, p_request_id
  );
exception when serialization_failure then
  if sqlerrm = 'creator_circle_invite_policy_changed' then
    raise exception 'creator_circle_invite_policy_changed' using errcode = 'P0001';
  end if;
  raise;
end;
$$;
revoke all on function public.update_creator_circle_invite_policy_version_web(uuid, integer, text, text, uuid) from public, anon;
grant execute on function public.update_creator_circle_invite_policy_version_web(uuid, integer, text, text, uuid) to authenticated;
