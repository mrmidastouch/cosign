-- Bind Brand deal reviews to the same campaign-scoped review permission as
-- deliverables. Recheck authorization before returning an immutable receipt
-- and serialize same-ID retries. Review duration stays operator-configured.
begin;

create or replace function public.get_my_deal_review_state(p_deal_id uuid)
returns table (
  review_available boolean,
  review_submitted boolean,
  review_published boolean,
  my_rating smallint,
  counterpart_rating smallint,
  review_window_closes_at timestamptz
)
language plpgsql stable security definer set search_path = '' as $$
declare
  v_actor uuid := auth.uid();
  v_deal public.deals%rowtype;
  v_side text;
  v_counterpart_side text;
  v_window cosign_private.deal_review_windows%rowtype;
  v_has_paid_wallet_credit boolean := false;
  v_mine smallint;
  v_theirs smallint;
  v_any_review boolean := false;
  v_published boolean := false;
begin
  if v_actor is null then
    raise exception 'authentication_required' using errcode = '28000';
  end if;
  select deal.* into v_deal
  from public.deals deal
  where deal.id = p_deal_id;
  if not found then
    raise exception 'deal_unavailable' using errcode = '42501';
  end if;

  if v_actor = v_deal.creator_user_id then
    v_side := 'creator';
    v_counterpart_side := 'brand';
  elsif cosign_private.brand_workspace_member_has_permission(
    v_deal.brand_workspace_id, v_actor, 'approve_deliverables', v_deal.campaign_id
  ) then
    v_side := 'brand';
    v_counterpart_side := 'creator';
  else
    raise exception 'deal_unavailable' using errcode = '42501';
  end if;

  select review_window.* into v_window
  from cosign_private.deal_review_windows review_window
  where review_window.deal_id = p_deal_id;
  select exists (
    select 1
    from cosign_private.creator_wallet_ledger_entries entry
    where entry.deal_id = p_deal_id
      and entry.entry_type = 'creator_payment'
      and entry.amount_minor > 0
  ) and v_deal.stage = 'completed'
  into v_has_paid_wallet_credit;

  select review.rating into v_mine
  from cosign_private.deal_reviews review
  where review.deal_id = p_deal_id and review.reviewer_side = v_side;
  select review.rating into v_theirs
  from cosign_private.deal_reviews review
  where review.deal_id = p_deal_id and review.reviewer_side = v_counterpart_side;
  v_any_review := v_mine is not null or v_theirs is not null;
  v_published := (v_mine is not null and v_theirs is not null)
    or (v_window.deal_id is not null and v_window.closes_at <= pg_catalog.clock_timestamp()
      and v_any_review);

  review_available := v_has_paid_wallet_credit
    and v_window.deal_id is not null
    and v_window.closes_at > pg_catalog.clock_timestamp()
    and v_mine is null;
  review_submitted := v_mine is not null;
  review_published := v_published;
  my_rating := v_mine;
  counterpart_rating := case when v_published then v_theirs else null end;
  review_window_closes_at := v_window.closes_at;
  return next;
end;
$$;

create or replace function public.submit_my_deal_review(
  p_deal_id uuid,
  p_rating smallint,
  p_request_id uuid
)
returns void language plpgsql security definer set search_path = '' as $$
declare
  v_actor uuid := auth.uid();
  v_deal public.deals%rowtype;
  v_side text;
  v_window cosign_private.deal_review_windows%rowtype;
  v_existing cosign_private.deal_reviews%rowtype;
  v_prior cosign_private.deal_reviews%rowtype;
begin
  if v_actor is null then
    raise exception 'authentication_required' using errcode = '28000';
  end if;
  if p_deal_id is null or p_rating is null or p_rating < 1 or p_rating > 5 or p_request_id is null then
    raise exception 'invalid_review' using errcode = '22023';
  end if;

  -- Serialize exact request IDs before deal locks, including reuse on another deal.
  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(
    'cosign:deal-review:' || v_actor::text || ':' || p_request_id::text, 0
  ));
  select deal.* into v_deal
  from public.deals deal where deal.id = p_deal_id
  for update;
  if not found then
    raise exception 'review_unavailable' using errcode = '42501';
  end if;
  if v_actor = v_deal.creator_user_id then
    v_side := 'creator';
  elsif cosign_private.brand_workspace_member_has_permission(
    v_deal.brand_workspace_id, v_actor, 'approve_deliverables', v_deal.campaign_id
  ) then
    v_side := 'brand';
  else
    raise exception 'review_unavailable' using errcode = '42501';
  end if;

  select review.* into v_prior
  from cosign_private.deal_reviews review
  where review.submitted_by_user_id = v_actor and review.request_id = p_request_id;
  if found then
    if v_prior.deal_id = p_deal_id and v_prior.rating = p_rating then return; end if;
    raise exception 'review_request_conflict' using errcode = '23505';
  end if;

  if v_deal.stage <> 'completed' or not exists (
    select 1 from cosign_private.creator_wallet_ledger_entries entry
    where entry.deal_id = p_deal_id and entry.entry_type = 'creator_payment' and entry.amount_minor > 0
  ) then
    raise exception 'review_unavailable' using errcode = '55000';
  end if;
  perform cosign_private.ensure_deal_review_window(p_deal_id);
  select review_window.* into v_window
  from cosign_private.deal_review_windows review_window
  where review_window.deal_id = p_deal_id
  for update;
  if not found then
    raise exception 'review_window_not_configured' using errcode = '55000';
  end if;
  if v_window.closes_at <= pg_catalog.clock_timestamp() then
    raise exception 'review_window_closed' using errcode = '55000';
  end if;

  select review.* into v_existing
  from cosign_private.deal_reviews review
  where review.deal_id = p_deal_id and review.reviewer_side = v_side;
  if found then
    raise exception 'review_already_submitted' using errcode = '23505';
  end if;

  insert into cosign_private.deal_reviews(
    deal_id, reviewer_side, submitted_by_user_id, rating, request_id
  ) values (p_deal_id, v_side, v_actor, p_rating, p_request_id);

  -- Keep the score and counterpart status out of the audit log.
  insert into public.audit_events (actor_user_id, action, subject_type, subject_id, request_id, details)
  values (v_actor, 'deal_review_submitted', 'deal', p_deal_id, p_request_id,
    pg_catalog.jsonb_build_object('side', v_side));
end;
$$;

commit;
