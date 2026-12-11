begin;

create index creator_wallet_ledger_owner_history_idx
  on cosign_private.creator_wallet_ledger_entries (owner_user_id, created_at desc, id desc);
create index creator_wallet_withdrawal_owner_history_idx
  on cosign_private.creator_wallet_withdrawal_requests (owner_user_id, requested_at desc, withdrawal_id desc);

-- Wallet amounts come from the complete ledger and active reservations.
-- A provider's status and a Brand obligation never become wallet credit.
create function public.get_my_creator_wallet_overview()
returns table (
  currency_code text, balance_minor bigint, reserved_minor bigint, available_minor bigint,
  lifetime_campaign_minor bigint, awaiting_funding_minor bigint, clearing_minor bigint
)
language plpgsql stable security definer set search_path = ''
as $$
declare v_owner uuid := auth.uid();
begin
  perform cosign_private.require_complete_creator(v_owner);
  return query with ledger as (
    select entry.currency_code, sum(entry.amount_minor) as balance,
      coalesce(sum(entry.amount_minor) filter (
        where entry.entry_type = 'creator_payment' and entry.amount_minor > 0), 0) as lifetime
    from cosign_private.creator_wallet_ledger_entries entry
    where entry.owner_user_id = v_owner group by entry.currency_code
  ), reservations as (
    select request.currency_code, sum(request.amount_minor) as reserved
    from cosign_private.creator_wallet_withdrawal_requests request
    where request.owner_user_id = v_owner and request.status = 'requested'
    group by request.currency_code
  ), obligations as (
    select obligation.currency_code,
      coalesce(sum(obligation.amount_minor) filter (where obligation.funding_status = 'not_received'), 0) as awaiting,
      coalesce(sum(obligation.amount_minor) filter (where obligation.funding_status = 'received'), 0) as clearing
    from public.deal_payment_obligations obligation
    join public.deals deal on deal.id = obligation.deal_id and deal.current_contract_version = obligation.contract_version
    where deal.creator_user_id = v_owner and obligation.funding_status in ('not_received', 'received')
    group by obligation.currency_code
  ), currencies as (
    select ledger.currency_code from ledger
    union select reservations.currency_code from reservations
    union select obligations.currency_code from obligations
  )
  select currencies.currency_code,
    least(greatest(coalesce(ledger.balance, 0), -9007199254740991), 9007199254740991)::bigint,
    least(coalesce(reservations.reserved, 0), 9007199254740991)::bigint,
    least(greatest(coalesce(ledger.balance, 0) - coalesce(reservations.reserved, 0), 0), 9007199254740991)::bigint,
    least(coalesce(ledger.lifetime, 0), 9007199254740991)::bigint,
    least(coalesce(obligations.awaiting, 0), 9007199254740991)::bigint,
    least(coalesce(obligations.clearing, 0), 9007199254740991)::bigint
  from currencies
  left join ledger on ledger.currency_code = currencies.currency_code
  left join reservations on reservations.currency_code = currencies.currency_code
  left join obligations on obligations.currency_code = currencies.currency_code
  order by currencies.currency_code;
end;
$$;
revoke all on function public.get_my_creator_wallet_overview() from public, anon;
grant execute on function public.get_my_creator_wallet_overview() to authenticated;

create function public.list_my_creator_wallet_activity(
  p_history text, p_before_at timestamptz default null, p_before_id uuid default null, p_limit integer default 21
)
returns table (
  entry_id uuid, occurred_at timestamptz, currency_code text, amount_minor bigint,
  entry_type text, deal_id uuid, campaign_title text, payout_state text,
  payout_amount_minor bigint, cosign_fee_minor bigint, stripe_fee_minor bigint,
  provider_error_code text, status_at timestamptz
)
language plpgsql stable security definer set search_path = ''
as $$
declare v_owner uuid := auth.uid();
begin
  perform cosign_private.require_complete_creator(v_owner);
  if p_history is null or p_history not in ('transactions', 'withdrawals')
      or p_limit is null or p_limit not between 1 and 51 or (p_before_at is null) <> (p_before_id is null) then
    raise exception 'invalid_wallet_activity_page' using errcode = '22023';
  end if;
  if p_history = 'transactions' then
    return query
      select entry.id, entry.created_at, entry.currency_code, entry.amount_minor, entry.entry_type,
        deal.id, version.title, null::text, null::bigint, null::bigint, null::bigint, null::text, null::timestamptz
      from cosign_private.creator_wallet_ledger_entries entry
      left join public.deals deal on deal.id = entry.deal_id and deal.creator_user_id = v_owner
      left join public.campaign_versions version
        on version.campaign_id = deal.campaign_id and version.version = deal.campaign_version
      where entry.owner_user_id = v_owner
        and (p_before_at is null or (entry.created_at, entry.id) < (p_before_at, p_before_id))
      order by entry.created_at desc, entry.id desc limit p_limit;
  else
    return query
      select request.withdrawal_id, request.requested_at, request.currency_code, request.amount_minor,
        null::text, null::uuid, null::text, request.payout_state, request.payout_amount_minor,
        request.cosign_fee_minor, request.stripe_fee_minor, request.provider_error_code,
        coalesce(request.paid_at, request.cancelled_at, attempt.resolved_at, attempt.created_at)
      from cosign_private.creator_wallet_withdrawal_requests request
      left join cosign_private.creator_wallet_withdrawal_payout_attempts attempt
        on attempt.withdrawal_id = request.withdrawal_id and attempt.attempt_number = request.payout_attempt
      where request.owner_user_id = v_owner
        and (p_before_at is null or (request.requested_at, request.withdrawal_id) < (p_before_at, p_before_id))
      order by request.requested_at desc, request.withdrawal_id desc limit p_limit;
  end if;
end;
$$;
revoke all on function public.list_my_creator_wallet_activity(text, timestamptz, uuid, integer) from public, anon;
grant execute on function public.list_my_creator_wallet_activity(text, timestamptz, uuid, integer) to authenticated;

create function public.get_creator_circle_management_state(p_circle_id uuid)
returns table (role text, visibility text, invite_policy text, circle_version integer)
language sql stable security definer set search_path = ''
as $$
  select manager.role, circle.visibility, circle.invite_policy, circle.version
  from public.creator_circles circle
  join public.creator_circle_memberships manager on manager.circle_id = circle.id
  join public.creator_accounts account on account.user_id = manager.user_id and account.onboarding_state = 'complete'
  where circle.id = p_circle_id and circle.state = 'active' and manager.user_id = auth.uid()
    and manager.state = 'member' and manager.role in ('owner', 'moderator')
$$;
revoke all on function public.get_creator_circle_management_state(uuid) from public, anon;
grant execute on function public.get_creator_circle_management_state(uuid) to authenticated;

create function public.list_creator_circle_join_request_page(
  p_circle_id uuid, p_before_at timestamptz default null, p_before_profile_id uuid default null,
  p_limit integer default 21
)
returns table (
  profile_id uuid, handle text, display_name text, membership_version integer,
  requested_at timestamptz, rank_name text, mutual_friend_count integer
)
language plpgsql stable security definer set search_path = ''
as $$
declare v_actor uuid := auth.uid();
begin
  perform cosign_private.require_complete_creator(v_actor);
  if p_circle_id is null or p_limit is null or p_limit not between 1 and 51
      or (p_before_at is null) <> (p_before_profile_id is null) then
    raise exception 'invalid_creator_circle_page' using errcode = '22023';
  end if;
  if not exists (select 1 from public.get_creator_circle_management_state(p_circle_id) manager
    where manager.visibility = 'public') then
    raise exception 'creator_circle_join_requests_unavailable' using errcode = '42501';
  end if;
  return query with applicants as materialized (
    select profile.id, profile.handle, profile.display_name, member.version, member.updated_at, member.user_id
    from public.creator_circle_memberships member
    join public.creator_accounts account on account.user_id = member.user_id and account.onboarding_state = 'complete'
    join public.profiles profile on profile.id = account.profile_id and profile.owner_user_id = member.user_id
      and profile.kind = 'creator'
    where member.circle_id = p_circle_id and member.state = 'requested'
      and (p_before_at is null or (member.updated_at, profile.id) > (p_before_at, p_before_profile_id))
      and not exists (select 1 from public.creator_friend_blocks block
        where (block.blocker_user_id = v_actor and block.blocked_user_id = member.user_id)
           or (block.blocker_user_id = member.user_id and block.blocked_user_id = v_actor))
    order by member.updated_at, profile.id limit p_limit
  ), manager_friends as materialized (
    select case when connection.user_low_id = v_actor
      then connection.user_high_id else connection.user_low_id end as friend_id
    from public.creator_friend_connections connection
    where connection.state = 'accepted' and v_actor in (connection.user_low_id, connection.user_high_id)
  )
  select applicant.id, applicant.handle, applicant.display_name, applicant.version, applicant.updated_at,
    coalesce(rank.display_name, 'Starter'),
    (select count(*)::integer from manager_friends friend
      join public.creator_friend_connections connection on connection.state = 'accepted'
        and connection.user_low_id = least(applicant.user_id, friend.friend_id)
        and connection.user_high_id = greatest(applicant.user_id, friend.friend_id)
      where not exists (select 1 from public.creator_friend_blocks block
        where (block.blocker_user_id = friend.friend_id and block.blocked_user_id in (v_actor, applicant.user_id))
           or (block.blocked_user_id = friend.friend_id and block.blocker_user_id in (v_actor, applicant.user_id))))
  from applicants applicant
  left join lateral (
    select milestone.display_name
    from cosign_private.creator_circle_progress(applicant.user_id) progress
    join cosign_private.creator_rank_milestones milestone
      on milestone.active and milestone.credits_required <= progress.credits_balance
    order by milestone.credits_required desc, milestone.sort_order desc limit 1
  ) rank on true
  order by applicant.updated_at, applicant.id;
end;
$$;
revoke all on function public.list_creator_circle_join_request_page(uuid, timestamptz, uuid, integer) from public, anon;
grant execute on function public.list_creator_circle_join_request_page(uuid, timestamptz, uuid, integer) to authenticated;

create function public.get_my_creator_circle_management_receipt(p_circle_id uuid, p_request_id uuid)
returns table (operation text, version integer)
language sql stable security definer set search_path = ''
as $$
  select receipt.operation, (receipt.result ->> 'version')::integer
  from public.get_creator_circle_management_state(p_circle_id) manager
  join cosign_private.creator_circle_command_receipts receipt
    on receipt.actor_user_id = auth.uid() and receipt.request_id = p_request_id
    and receipt.payload ->> 'circle_id' = p_circle_id::text
  where (receipt.operation = 'update_invite_policy' and manager.role = 'owner')
    or (receipt.operation = 'respond_join_request' and manager.visibility = 'public')
$$;
revoke all on function public.get_my_creator_circle_management_receipt(uuid, uuid) from public, anon;
grant execute on function public.get_my_creator_circle_management_receipt(uuid, uuid) to authenticated;

create function public.update_creator_circle_invite_policy_version(
  p_circle_id uuid, p_expected_version integer, p_expected_invite_policy text,
  p_invite_policy text, p_request_id uuid
)
returns integer
language plpgsql security definer set search_path = ''
as $$
declare
  v_actor uuid := auth.uid();
  v_version integer;
  v_prior jsonb;
begin
  perform cosign_private.require_complete_creator(v_actor);
  if p_circle_id is null or p_request_id is null or p_expected_version is null or p_expected_version < 1 then
    raise exception 'invalid_creator_circle_invite_policy' using errcode = '22023';
  end if;
  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(
    v_actor::text || ':circle-request:' || p_request_id::text, 0));
  select circle.version into v_version from public.creator_circles circle
  where circle.id = p_circle_id and circle.owner_user_id = v_actor and circle.state = 'active'
  for update;
  if not found then
    raise exception 'creator_circle_invite_policy_unavailable' using errcode = '42501';
  end if;
  v_prior := cosign_private.creator_circle_check_receipt(v_actor, p_request_id, 'update_invite_policy',
    pg_catalog.jsonb_build_object('circle_id', p_circle_id, 'expected_invite_policy', p_expected_invite_policy,
      'invite_policy', p_invite_policy));
  if v_prior is null and v_version <> p_expected_version then
    raise exception 'creator_circle_invite_policy_changed' using errcode = '40001';
  end if;
  return public.update_creator_circle_invite_policy(p_circle_id, p_expected_invite_policy, p_invite_policy, p_request_id);
end;
$$;
revoke all on function public.update_creator_circle_invite_policy_version(uuid, integer, text, text, uuid) from public, anon;
grant execute on function public.update_creator_circle_invite_policy_version(uuid, integer, text, text, uuid) to authenticated;

commit;
