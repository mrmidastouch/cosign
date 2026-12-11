begin;

-- The completion workroom is available to assigned reviewers without budget
-- access. Return only the stage and evidence necessary for completion.
create function public.get_my_deal_completion_status(p_deal_id uuid, p_workspace_id uuid default null)
returns table (
  deal_id uuid,
  workspace_id uuid,
  deal_stage public.cosign_deal_stage,
  contract_version integer,
  deliverables_approved boolean,
  can_submit boolean
)
language plpgsql stable security definer set search_path = ''
as $$
declare
  v_actor uuid := auth.uid();
  v_deal public.deals%rowtype;
  v_contract_version integer;
  v_deliverables_approved boolean;
begin
  if v_actor is null then
    raise exception 'authentication_required' using errcode = '28000';
  end if;
  select deal.* into v_deal from public.deals deal
  where deal.id = p_deal_id and (
    (p_workspace_id is null and deal.creator_user_id = v_actor)
    or (deal.brand_workspace_id = p_workspace_id and deal.creator_user_id <> v_actor
      and cosign_private.brand_workspace_member_has_permission(
        p_workspace_id, v_actor, 'approve_deliverables', deal.campaign_id
      ))
  );
  if not found then
    raise exception 'deal_completion_unavailable' using errcode = '42501';
  end if;

  select contract.version into v_contract_version from public.contract_versions contract
    where contract.deal_id = v_deal.id and contract.version = v_deal.current_contract_version
      and contract.state = 'signed' and contract.signed_at is not null
      and contract.legal_template_version is not null;
  v_deliverables_approved := not exists (
    select 1 from public.deal_deliverables item
    where item.deal_id = v_deal.id and item.state <> 'approved'
  );

  return query select v_deal.id, p_workspace_id, v_deal.stage, v_contract_version,
    v_deliverables_approved,
    v_contract_version is not null and v_deliverables_approved and (
      (p_workspace_id is null and v_deal.stage = 'in_progress')
      or (p_workspace_id is not null and v_deal.stage = 'creator_marked_complete' and exists (
        select 1 from cosign_private.deal_completion_requests receipt
        where receipt.deal_id = v_deal.id and receipt.actor_user_id = v_deal.creator_user_id
          and receipt.operation = 'mark_complete' and receipt.contract_version = v_contract_version
      ))
    );
end;
$$;

revoke all on function public.get_my_deal_completion_status(uuid, uuid)
  from public, anon, authenticated, service_role;
grant execute on function public.get_my_deal_completion_status(uuid, uuid) to authenticated;

commit;
