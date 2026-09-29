-- A capability is not a substitute for the separately provisioned Staff
-- account. Revoking the Staff identity must immediately close every private
-- Staff operation, even if a capability row was not also removed.
create or replace function cosign_private.require_staff_capability(p_capability text)
returns uuid
language plpgsql security definer set search_path = ''
as $$
declare
  v_actor uuid := auth.uid();
begin
  if v_actor is null or coalesce(auth.jwt() ->> 'aal', 'aal1') <> 'aal2'
      or not exists (
        select 1 from cosign_private.staff_accounts staff
        where staff.user_id = v_actor and staff.revoked_at is null
      )
      or not exists (
        select 1 from cosign_private.staff_capabilities capability
        where capability.user_id = v_actor
          and capability.capability = p_capability
      ) then
    raise exception 'staff_operation_unavailable' using errcode = '42501';
  end if;
  return v_actor;
end;
$$;
revoke all on function cosign_private.require_staff_capability(text)
  from public, anon, authenticated;
comment on function cosign_private.require_staff_capability(text) is
  'Requires an active separately provisioned Staff account, AAL2, and the requested private operation capability.';
