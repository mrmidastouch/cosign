-- Recheck access on an open Audit Trail page without reading or auditing another page of events.
create function public.can_read_staff_audit_events()
returns boolean
language plpgsql stable security definer set search_path = ''
as $$
begin
  perform cosign_private.require_staff_capability('audit_trail:read');
  return true;
exception when insufficient_privilege then
  return false;
end;
$$;

revoke all on function public.can_read_staff_audit_events() from public, anon, authenticated;
grant execute on function public.can_read_staff_audit_events() to authenticated;
