-- Preserve access to unresolved private support conversations until they are
-- resolved. The erasure worker removes requester-owned support tickets, so a
-- deletion cannot be eligible while support still needs the account owner.
create or replace function cosign_private.account_deletion_preflight_for(
  p_owner_user_id uuid
)
returns jsonb
language plpgsql stable security definer set search_path = ''
as $$
declare
  v_workspace_transfers integer;
  v_active_deals integer;
  v_unresolved_payments integer;
  v_open_safety_cases integer;
  v_connected_social_accounts integer;
  v_unresolved_support_tickets integer;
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

  select count(*)::integer into v_active_deals
    from public.deals deal
    where deal.stage not in ('completed', 'read_only_archive')
      and (
        deal.creator_user_id = p_owner_user_id
        or exists (
          select 1 from public.brand_workspaces workspace
          where workspace.id = deal.brand_workspace_id
            and (
              workspace.created_by_user_id = p_owner_user_id
              or exists (
                select 1 from public.brand_memberships membership
                where membership.workspace_id = workspace.id
                  and membership.user_id = p_owner_user_id
                  and membership.role = 'owner'
                  and membership.revoked_at is null
              )
            )
        )
      );

  select count(*)::integer into v_unresolved_payments
    from public.deal_payment_obligations obligation
    join public.deals deal on deal.id = obligation.deal_id
    where obligation.funding_status in ('not_received', 'received')
      and (
        deal.creator_user_id = p_owner_user_id
        or exists (
          select 1 from public.brand_workspaces workspace
          where workspace.id = deal.brand_workspace_id
            and (
              workspace.created_by_user_id = p_owner_user_id
              or exists (
                select 1 from public.brand_memberships membership
                where membership.workspace_id = workspace.id
                  and membership.user_id = p_owner_user_id
                  and membership.role = 'owner'
                  and membership.revoked_at is null
              )
            )
        )
      );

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

  return pg_catalog.jsonb_build_object(
    'workspace_ownership_transfer_count', v_workspace_transfers,
    'active_deal_count', v_active_deals,
    'unresolved_payment_count', v_unresolved_payments,
    'open_safety_case_count', v_open_safety_cases,
    'connected_social_account_count', v_connected_social_accounts,
    'unresolved_support_ticket_count', v_unresolved_support_tickets,
    'eligible', v_workspace_transfers = 0
      and v_active_deals = 0
      and v_unresolved_payments = 0
      and v_open_safety_cases = 0
      and v_connected_social_accounts = 0
      and v_unresolved_support_tickets = 0
  );
end;
$$;
revoke all on function cosign_private.account_deletion_preflight_for(uuid)
  from public, anon, authenticated, service_role;

comment on function cosign_private.account_deletion_preflight_for(uuid) is
  'Returns aggregate deletion blockers. Unresolved support tickets block confirmation and erasure because the erasure worker removes requester-owned ticket history.';

-- Serialize support-case creation/reopening with deletion confirmation and the
-- worker's request-row lock. During the final processing phase, do not allow a
-- new unresolved case to appear after the worker's preflight has passed.
create or replace function cosign_private.guard_support_ticket_during_account_erasure()
returns trigger
language plpgsql security definer set search_path = ''
as $$
declare
  v_request_status text;
  v_owner_user_id uuid := new.requester_user_id;
begin
  if tg_op = 'UPDATE' then
    if new.requester_user_id is distinct from old.requester_user_id then
      raise exception 'support_ticket_owner_immutable' using errcode = '55000';
    end if;
    if new.status is not distinct from old.status then
      return new;
    end if;
  end if;

  -- Resolved cases do not block erasure. This also permits staff to finish a
  -- case if an operational repair is needed while a request is processing.
  if new.status = 'resolved' then
    return new;
  end if;

  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended(v_owner_user_id::text || ':account-deletion', 0)
  );

  select request.status into v_request_status
    from cosign_private.account_deletion_requests request
    where coalesce(request.erasure_subject_user_id, request.owner_user_id)
        = v_owner_user_id
      and request.status in (
        'requested', 'confirmed_pending_review', 'scheduled', 'processing'
      )
    order by request.requested_at desc, request.request_id desc
    limit 1
    for update;

  if v_request_status = 'processing' then
    raise exception 'support_ticket_account_deletion_processing'
      using errcode = '55000';
  end if;

  return new;
end;
$$;
revoke all on function cosign_private.guard_support_ticket_during_account_erasure()
  from public, anon, authenticated, service_role;

create trigger support_tickets_account_deletion_guard
  before insert or update of requester_user_id, status
  on cosign_private.support_tickets
  for each row execute function cosign_private.guard_support_ticket_during_account_erasure();

comment on function cosign_private.guard_support_ticket_during_account_erasure() is
  'Serializes unresolved support-case creation/reopening with account deletion. New cases remain available during the cancellation period and then block erasure in preflight; once processing begins, unresolved cases cannot be introduced.';
