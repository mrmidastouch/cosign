begin;

-- Share the hold criteria with deletion preflight, while keeping historical
-- workspace attribution separate from current permission to show deal details.
create function cosign_private.account_deletion_deal_holds_for(p_owner_user_id uuid)
returns table (
  deal_id uuid, is_creator boolean, is_brand_owner boolean,
  active_deal boolean, unresolved_payment_count bigint
)
language sql stable set search_path = '' as $$
  select deal.id, coalesce(deal.creator_user_id = p_owner_user_id, false), ownership.current_owner,
    deal.stage not in ('completed', 'read_only_archive'), payments.open_count
  from public.deals deal
  join public.brand_workspaces workspace on workspace.id = deal.brand_workspace_id
  cross join lateral (
    select exists (
      select 1 from public.brand_memberships membership
      where membership.workspace_id = workspace.id and membership.user_id = p_owner_user_id
        and membership.role = 'owner' and membership.revoked_at is null
    ) as current_owner
  ) ownership
  cross join lateral (
    select count(*) as open_count from public.deal_payment_obligations obligation
    where obligation.deal_id = deal.id and obligation.funding_status in ('not_received', 'received')
  ) payments
  where (deal.creator_user_id = p_owner_user_id or workspace.created_by_user_id = p_owner_user_id
      or ownership.current_owner)
    and (deal.stage not in ('completed', 'read_only_archive') or payments.open_count > 0);
$$;
revoke all on function cosign_private.account_deletion_deal_holds_for(uuid)
  from public, anon, authenticated, service_role;

create or replace function cosign_private.account_deletion_preflight_for(
  p_owner_user_id uuid
)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare
  v_workspace_transfers integer;
  v_active_deals integer;
  v_unresolved_payments integer;
  v_open_safety_cases integer;
  v_connected_social_accounts integer;
  v_unresolved_support_tickets integer;
  v_open_wallet_withdrawals integer;
begin
  select count(*)::integer into v_workspace_transfers
    from public.brand_workspaces workspace
    where workspace.created_by_user_id = p_owner_user_id
      or exists (
        select 1 from public.brand_memberships membership
        where membership.workspace_id = workspace.id
          and membership.user_id = p_owner_user_id
          and membership.role = 'owner'
          and membership.revoked_at is null
      );

  select (count(*) filter (where held.active_deal))::integer,
    coalesce(sum(held.unresolved_payment_count), 0)::integer
    into v_active_deals, v_unresolved_payments
    from cosign_private.account_deletion_deal_holds_for(p_owner_user_id) held;

  select count(*)::integer into v_open_safety_cases
    from cosign_private.creator_safety_reports report
    where report.state in ('open', 'reviewing')
      and (report.reporter_user_id = p_owner_user_id
        or report.target_user_id = p_owner_user_id);

  select count(*)::integer into v_connected_social_accounts from (
    select connection.id as connection_id
      from public.creator_social_connections connection
      where connection.creator_user_id = p_owner_user_id
        and connection.state not in ('disconnected', 'revoked', 'provider_unavailable')
    union
    select credential.connection_id
      from cosign_private.instagram_connection_credentials credential
      where credential.creator_user_id = p_owner_user_id
    union
    select credential.connection_id
      from cosign_private.tiktok_connection_credentials credential
      where credential.creator_user_id = p_owner_user_id
    union
    select credential.connection_id
      from cosign_private.youtube_connection_credentials credential
      where credential.creator_user_id = p_owner_user_id
  ) connected;

  select count(*)::integer into v_unresolved_support_tickets
    from cosign_private.support_tickets ticket
    where ticket.requester_user_id = p_owner_user_id
      and ticket.status <> 'resolved';

  select count(*)::integer into v_open_wallet_withdrawals
    from cosign_private.creator_wallet_withdrawal_requests withdrawal
    where withdrawal.owner_user_id = p_owner_user_id
      and withdrawal.status = 'requested';

  return pg_catalog.jsonb_build_object(
    'workspace_ownership_transfer_count', v_workspace_transfers,
    'active_deal_count', v_active_deals,
    'unresolved_payment_count', v_unresolved_payments,
    'open_safety_case_count', v_open_safety_cases,
    'connected_social_account_count', v_connected_social_accounts,
    'unresolved_support_ticket_count', v_unresolved_support_tickets,
    'open_wallet_withdrawal_count', v_open_wallet_withdrawals,
    'eligible', v_workspace_transfers = 0
      and v_active_deals = 0
      and v_unresolved_payments = 0
      and v_open_safety_cases = 0
      and v_connected_social_accounts = 0
      and v_unresolved_support_tickets = 0
      and v_open_wallet_withdrawals = 0
  );
end;
$$;
revoke all on function cosign_private.account_deletion_preflight_for(uuid)
  from public, anon, authenticated, service_role;

create function public.list_my_account_deletion_deal_holds(
  p_before_at timestamptz default null,
  p_before_id uuid default null,
  p_limit integer default 21
)
returns table (
  deal_id uuid, workspace_id uuid, campaign_title text, accepted_at timestamptz,
  active_deal boolean, unresolved_payment boolean
)
language plpgsql stable security definer set search_path = '' as $$
declare
  v_actor uuid := auth.uid();
begin
  if v_actor is null then
    raise exception 'authentication_required' using errcode = '28000';
  end if;
  if p_limit is null or p_limit not between 1 and 50
      or (p_before_at is null) <> (p_before_id is null) then
    raise exception 'invalid_account_deletion_deal_hold_page' using errcode = '22023';
  end if;

  return query
    select deal.id, case when held.is_creator then null else deal.brand_workspace_id end,
      version.title, deal.accepted_at, held.active_deal, held.unresolved_payment_count > 0
    from cosign_private.account_deletion_deal_holds_for(v_actor) held
    join public.deals deal on deal.id = held.deal_id
    left join public.campaign_versions version on version.campaign_id = deal.campaign_id
      and version.version = deal.campaign_version
    where (held.is_creator or (held.is_brand_owner and cosign_private.brand_workspace_member_has_permission(
      deal.brand_workspace_id, v_actor, 'view_budget', deal.campaign_id
    )))
      and (p_before_at is null or (deal.accepted_at, deal.id) < (p_before_at, p_before_id))
    order by deal.accepted_at desc, deal.id desc
    limit p_limit;
end;
$$;
revoke all on function public.list_my_account_deletion_deal_holds(timestamptz, uuid, integer)
  from public, anon, authenticated, service_role;
grant execute on function public.list_my_account_deletion_deal_holds(timestamptz, uuid, integer)
  to authenticated;

commit;
