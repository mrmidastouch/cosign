create function public.get_my_support_ticket(p_ticket_id uuid)
returns table (
  ticket_id uuid, category text, subject text, status text, version integer,
  created_at timestamptz, updated_at timestamptz
)
language sql stable security definer set search_path = ''
as $$
  select ticket.id, ticket.category, ticket.subject, ticket.status, ticket.version,
    ticket.created_at, ticket.updated_at
  from cosign_private.support_tickets ticket
  where ticket.id = p_ticket_id and ticket.requester_user_id = (select auth.uid());
$$;

revoke all on function public.get_my_support_ticket(uuid) from public, anon, authenticated;
grant execute on function public.get_my_support_ticket(uuid) to authenticated;

comment on function public.get_my_support_ticket(uuid) is
  'Exact owner-only support case lookup for links and conversation refresh. Returns no rows for an unavailable case.';
