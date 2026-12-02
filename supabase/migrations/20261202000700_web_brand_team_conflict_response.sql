-- Deterministic version conflicts must not be retried as database serialization failures.
create function public.set_brand_workspace_member_access_web(
  p_workspace_id uuid, p_member_user_id uuid, p_expected_team_version bigint,
  p_expected_access_version bigint, p_permissions jsonb, p_campaign_ids uuid[], p_request_id uuid
) returns table (member_user_id uuid, access_version bigint)
language plpgsql security invoker set search_path = '' as $$
begin
  return query select * from public.set_brand_workspace_member_access(
    p_workspace_id, p_member_user_id, p_expected_team_version, p_expected_access_version,
    p_permissions, p_campaign_ids, p_request_id);
exception when serialization_failure then
  if sqlerrm in ('brand_workspace_team_version_changed', 'brand_workspace_access_version_changed') then
    raise exception '%', sqlerrm using errcode = 'P0001';
  end if;
  raise;
end;
$$;

create function public.cancel_brand_workspace_invitation_web(
  p_workspace_id uuid, p_invitation_id uuid, p_expected_version bigint, p_request_id uuid
) returns table (invitation_id uuid, status text, version bigint)
language plpgsql security invoker set search_path = '' as $$
begin
  return query select * from public.cancel_brand_workspace_invitation(
    p_workspace_id, p_invitation_id, p_expected_version, p_request_id);
exception when serialization_failure then
  if sqlerrm = 'brand_workspace_team_version_changed' then
    raise exception 'brand_workspace_team_version_changed' using errcode = 'P0001';
  end if;
  raise;
end;
$$;

create function public.set_brand_workspace_member_role_web(
  p_workspace_id uuid, p_member_user_id uuid, p_role text, p_expected_version bigint, p_request_id uuid
) returns table (member_user_id uuid, role text, version bigint)
language plpgsql security invoker set search_path = '' as $$
begin
  return query select * from public.set_brand_workspace_member_role(
    p_workspace_id, p_member_user_id, p_role, p_expected_version, p_request_id);
exception when serialization_failure then
  if sqlerrm = 'brand_workspace_team_version_changed' then
    raise exception 'brand_workspace_team_version_changed' using errcode = 'P0001';
  end if;
  raise;
end;
$$;

create function public.remove_brand_workspace_member_web(
  p_workspace_id uuid, p_member_user_id uuid, p_expected_version bigint, p_request_id uuid
) returns table (member_user_id uuid, role text, status text, version bigint)
language plpgsql security invoker set search_path = '' as $$
begin
  return query select * from public.remove_brand_workspace_member(
    p_workspace_id, p_member_user_id, p_expected_version, p_request_id);
exception when serialization_failure then
  if sqlerrm = 'brand_workspace_team_version_changed' then
    raise exception 'brand_workspace_team_version_changed' using errcode = 'P0001';
  end if;
  raise;
end;
$$;

revoke all on function public.set_brand_workspace_member_access_web(uuid,uuid,bigint,bigint,jsonb,uuid[],uuid) from public, anon;
revoke all on function public.cancel_brand_workspace_invitation_web(uuid,uuid,bigint,uuid) from public, anon;
revoke all on function public.set_brand_workspace_member_role_web(uuid,uuid,text,bigint,uuid) from public, anon;
revoke all on function public.remove_brand_workspace_member_web(uuid,uuid,bigint,uuid) from public, anon;
grant execute on function public.set_brand_workspace_member_access_web(uuid,uuid,bigint,bigint,jsonb,uuid[],uuid) to authenticated;
grant execute on function public.cancel_brand_workspace_invitation_web(uuid,uuid,bigint,uuid) to authenticated;
grant execute on function public.set_brand_workspace_member_role_web(uuid,uuid,text,bigint,uuid) to authenticated;
grant execute on function public.remove_brand_workspace_member_web(uuid,uuid,bigint,uuid) to authenticated;
