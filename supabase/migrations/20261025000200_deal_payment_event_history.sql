-- Read-only, participant-scoped projection of the immutable payment ledger.
-- Provider identifiers, actor IDs, request keys, amounts, and payload digests
-- remain private. Only the deal's Creator and active Brand owner may read it.

create function public.list_deal_payment_event_history(
  p_deal_id uuid,
  p_before_event_id bigint default null,
  p_limit integer default 25
)
returns table (
  event_id bigint,
  deal_id uuid,
  event_type text,
  occurred_at timestamptz,
  recorded_at timestamptz,
  has_more boolean
)
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_actor uuid := auth.uid();
  v_limit integer := coalesce(p_limit, 25);
begin
  if v_actor is null then
    raise exception 'deal_payment_history_unavailable'
      using errcode = '42501';
  end if;
  if p_deal_id is null or (p_before_event_id is not null and p_before_event_id <= 0)
      or v_limit < 1 or v_limit > 50 then
    raise exception 'invalid_deal_payment_history_request'
      using errcode = '22023';
  end if;

  -- Require an actual obligation as well as party access. The same error is
  -- returned for an unknown deal, a deal without an obligation, and a
  -- non-participant so this endpoint does not disclose whether a deal exists.
  if not exists (
    select 1
    from public.deals deal
    join public.deal_payment_obligations obligation
      on obligation.deal_id = deal.id
    where deal.id = p_deal_id
      and (
        deal.creator_user_id = v_actor
        or exists (
          select 1
          from public.brand_memberships membership
          where membership.workspace_id = deal.brand_workspace_id
            and membership.user_id = v_actor
            and membership.role = 'owner'
            and membership.revoked_at is null
        )
      )
  ) then
    raise exception 'deal_payment_history_unavailable'
      using errcode = '42501';
  end if;

  return query
  with page as (
    select event.event_id, obligation.deal_id, event.event_type,
      event.occurred_at, event.recorded_at
    from cosign_private.deal_payment_events event
    join public.deal_payment_obligations obligation
      on obligation.id = event.obligation_id
    where obligation.deal_id = p_deal_id
      and (p_before_event_id is null or event.event_id < p_before_event_id)
    order by event.event_id desc
    limit (v_limit + 1)
  ), numbered as (
    select page.*,
      pg_catalog.row_number() over (order by page.event_id desc) as row_number,
      pg_catalog.count(*) over () > v_limit as page_has_more
    from page
  )
  select numbered.event_id, numbered.deal_id, numbered.event_type,
    numbered.occurred_at, numbered.recorded_at, numbered.page_has_more
  from numbered
  where numbered.row_number <= v_limit
  order by numbered.event_id desc;
end;
$$;

revoke all on function public.list_deal_payment_event_history(uuid, bigint, integer)
  from public, anon;
grant execute on function public.list_deal_payment_event_history(uuid, bigint, integer)
  to authenticated;

comment on function public.list_deal_payment_event_history(uuid, bigint, integer) is
  'Read-only newest-first payment-event projection for the deal Creator or active Brand owner; exposes no actor, provider, request, amount, or payload metadata and returns at most 50 rows.';
