-- A Brand billing overview can show recorded signed obligations that still
-- lack provider-confirmed receipt. This is a read-only summary: it does not
-- create obligations, accept Brand self-reports, or move funds.
create function public.get_brand_payment_obligation_summary(
  p_workspace_id uuid
)
returns table (
  currency_code text,
  awaiting_receipt_count integer,
  awaiting_receipt_amount_minor text,
  returned_count integer,
  returned_amount_minor text
)
language plpgsql stable security definer set search_path = ''
as $$
declare
  v_actor uuid := auth.uid();
begin
  if v_actor is null then
    raise exception 'authentication_required' using errcode = '28000';
  end if;
  if p_workspace_id is null then
    raise exception 'invalid_brand_payment_summary' using errcode = '22023';
  end if;
  if not exists (
    select 1 from public.brand_memberships membership
    where membership.workspace_id = p_workspace_id
      and membership.user_id = v_actor
      and membership.revoked_at is null
  ) then
    raise exception 'brand_payment_summary_unavailable' using errcode = '42501';
  end if;

  return query
  select obligation.currency_code,
    pg_catalog.count(*) filter (
      where obligation.funding_status = 'not_received'
    )::integer,
    coalesce(pg_catalog.sum(obligation.amount_minor) filter (
      where obligation.funding_status = 'not_received'
    ), 0)::text,
    pg_catalog.count(*) filter (
      where obligation.funding_status = 'returned'
    )::integer,
    coalesce(pg_catalog.sum(obligation.amount_minor) filter (
      where obligation.funding_status = 'returned'
    ), 0)::text
  from public.deal_payment_obligations obligation
  join public.deals deal on deal.id = obligation.deal_id
  where deal.brand_workspace_id = p_workspace_id
    and obligation.funding_status in ('not_received', 'returned')
  group by obligation.currency_code
  order by obligation.currency_code;
end;
$$;

revoke all on function public.get_brand_payment_obligation_summary(uuid)
  from public, anon, authenticated;
grant execute on function public.get_brand_payment_obligation_summary(uuid)
  to authenticated;
comment on function public.get_brand_payment_obligation_summary(uuid) is
  'Returns a read-only, workspace-authorized currency summary of signed obligations without provider-confirmed receipt or returned to the Brand. It never initiates or confirms a transfer.';
