begin;

-- Mounted Partner pages can recheck their scope without repeatedly reading
-- campaign data or creating summary audit events.
create function public.get_my_partner_assignment_scope()
returns jsonb language plpgsql stable security definer set search_path = ''
as $$
declare v_scope jsonb;
begin
  if not public.has_current_partner_account() then
    raise exception 'partner_account_unavailable' using errcode = '42501';
  end if;
  select coalesce(pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
    'workspace_id', workspace.id, 'relationship_kind', assignment.relationship_kind
  ) order by workspace.id), '[]'::jsonb) into v_scope
  from cosign_private.partner_brand_assignments assignment
  join public.brand_workspaces workspace on workspace.id = assignment.brand_workspace_id
  join public.profiles profile on profile.id = workspace.profile_id and profile.kind = 'brand'
  where assignment.partner_user_id = auth.uid() and assignment.revoked_at is null;
  return v_scope;
end;
$$;
revoke all on function public.get_my_partner_assignment_scope() from public, anon, service_role;
grant execute on function public.get_my_partner_assignment_scope() to authenticated;

create function public.check_my_partner_management_access()
returns boolean language plpgsql stable security definer set search_path = ''
as $$
begin
  perform cosign_private.require_partner_manager();
  return true;
end;
$$;
revoke all on function public.check_my_partner_management_access() from public, anon, service_role;
grant execute on function public.check_my_partner_management_access() to authenticated;

create function public.get_my_partner_management_receipt(p_operation text, p_request_id uuid)
returns jsonb language plpgsql stable security definer set search_path = ''
as $$
declare
  v_actor uuid := cosign_private.require_partner_manager();
  v_receipt jsonb;
begin
  if p_request_id is null or p_operation is null or p_operation not in ('access', 'assignment') then
    raise exception 'invalid_partner_management_receipt' using errcode = '22023';
  end if;
  if p_operation = 'access' then
    select pg_catalog.jsonb_build_object('user_id', request.subject_user_id, 'active', request.active)
      into v_receipt from cosign_private.partner_access_requests request
      where request.actor_user_id = v_actor and request.request_id = p_request_id;
  else
    select pg_catalog.jsonb_build_object('user_id', request.partner_user_id,
      'workspace_id', request.brand_workspace_id, 'relationship_kind', request.relationship_kind,
      'assignment_id', request.assignment_id, 'active', request.active)
      into v_receipt from cosign_private.partner_assignment_requests request
      where request.actor_user_id = v_actor and request.request_id = p_request_id;
  end if;
  return v_receipt;
end;
$$;
revoke all on function public.get_my_partner_management_receipt(text,uuid) from public, anon, service_role;
grant execute on function public.get_my_partner_management_receipt(text,uuid) to authenticated;

commit;
