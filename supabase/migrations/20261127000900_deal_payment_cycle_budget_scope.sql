-- Installment amounts and outcomes use the same campaign budget scope as
-- payment preflight and history.
begin;

alter function public.list_deal_payment_cycles(uuid) set schema cosign_private;
revoke all on function cosign_private.list_deal_payment_cycles(uuid)
  from public, anon, authenticated, service_role;

create function public.list_deal_payment_cycles(p_deal_id uuid)
returns table (
  deal_id uuid,
  contract_version integer,
  installment_sequence integer,
  installment_count integer,
  payment_schedule text,
  due_on date,
  amount_minor bigint,
  currency_code text,
  contract_total_amount_minor bigint,
  obligation_id uuid,
  funding_status text,
  submission_status text,
  payment_version integer,
  deliverable_count integer,
  approved_deliverable_count integer,
  cycle_state text
)
language plpgsql stable security definer set search_path = ''
as $$
declare
  v_actor uuid := auth.uid();
begin
  if v_actor is null then
    raise exception 'authentication_required' using errcode = '28000';
  end if;
  if p_deal_id is null then
    raise exception 'invalid_deal_payment_query' using errcode = '22023';
  end if;
  if not exists (
    select 1 from public.deals deal where deal.id = p_deal_id
      and (deal.creator_user_id = v_actor
        or cosign_private.brand_workspace_member_has_permission(
          deal.brand_workspace_id, v_actor, 'view_budget', deal.campaign_id
        ))
  ) then
    raise exception 'deal_payment_unavailable' using errcode = '42501';
  end if;
  return query select * from cosign_private.list_deal_payment_cycles(p_deal_id);
end;
$$;
revoke all on function public.list_deal_payment_cycles(uuid)
  from public, anon, authenticated, service_role;
grant execute on function public.list_deal_payment_cycles(uuid) to authenticated;

comment on function public.list_deal_payment_cycles(uuid) is
  'Returns the current signed installment schedule to the deal Creator or Brand members with budget access for the campaign.';

commit;
