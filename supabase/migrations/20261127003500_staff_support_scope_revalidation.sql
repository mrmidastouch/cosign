-- Return only exact support-ticket IDs the current AAL2 Staff session may
-- access. This is a read-only revalidation receipt for live UI state; it
-- intentionally returns no ticket metadata and creates no audit events.
create function public.get_my_staff_support_ticket_scope(p_ticket_ids uuid[])
returns jsonb
language plpgsql stable security definer set search_path = ''
as $$
declare
  v_actor uuid := auth.uid();
  v_can_manage boolean := cosign_private.current_staff_can_manage_access();
  v_result uuid[];
begin
  -- Match list_support_tickets: an AAL2 active access manager can see the
  -- whole queue; every other staff reader needs the active review capability.
  if not v_can_manage then
    v_actor := cosign_private.require_staff_capability('support_tickets:review');
  end if;

  if p_ticket_ids is null
      or pg_catalog.cardinality(p_ticket_ids) > 100
      or exists (
        select 1 from pg_catalog.unnest(p_ticket_ids) requested(ticket_id)
        where requested.ticket_id is null
      ) then
    raise exception 'invalid_support_ticket_scope' using errcode = '22023';
  end if;

  select coalesce(
    pg_catalog.array_agg(distinct ticket.id order by ticket.id),
    array[]::uuid[]
  )
  into v_result
  from pg_catalog.unnest(p_ticket_ids) requested(ticket_id)
  join cosign_private.support_tickets ticket on ticket.id = requested.ticket_id
  where v_can_manage
     or cosign_private.staff_can_access_support_ticket(v_actor, ticket.id);

  return pg_catalog.jsonb_build_object(
    'ticket_ids', v_result,
    'can_manage_assignments', v_can_manage
  );
end;
$$;

revoke all on function public.get_my_staff_support_ticket_scope(uuid[])
  from public, anon, authenticated, service_role;
grant execute on function public.get_my_staff_support_ticket_scope(uuid[])
  to authenticated;
comment on function public.get_my_staff_support_ticket_scope(uuid[]) is
  'Read-only authenticated AAL2 Staff revalidation of up to 100 exact support ticket IDs. Returns only existing IDs in the caller’s active assigned scope, or all existing IDs to an active support access manager, together with the caller’s current can_manage_assignments capability. Unknown and unauthorized IDs are omitted; duplicates are collapsed. It returns no ticket fields and writes no audit events.';
