-- Return the idempotency key for each review event so the clients can confirm
-- the exact review attempt after a dropped response instead of inferring it
-- from action/version/feedback alone.

create or replace function public.list_deal_deliverables(p_deal_id uuid)
returns table (
  deliverable_id uuid,
  campaign_item_id uuid,
  item_position integer,
  title text,
  instructions text,
  state public.cosign_deliverable_state,
  current_version integer,
  workflow_open boolean,
  reviewed_version integer,
  review_started_at timestamptz,
  current_url text,
  current_request_id uuid,
  current_submitted_at timestamptz,
  current_submitted_by_me boolean,
  submission_history jsonb,
  review_history jsonb
)
language plpgsql stable security definer set search_path = ''
as $$
declare v_actor uuid := auth.uid();
begin
  if v_actor is null then
    raise exception 'authentication_required' using errcode = '28000';
  end if;
  if p_deal_id is null or not exists (
      select 1 from public.deals deal
      where deal.id = p_deal_id and (
        deal.creator_user_id = v_actor or exists (
          select 1 from public.brand_memberships membership
          where membership.workspace_id = deal.brand_workspace_id
            and membership.user_id = v_actor and membership.revoked_at is null
        )
      )
    ) then
    raise exception 'deal_deliverable_unavailable' using errcode = '42501';
  end if;

  return query
    select item.id, item.campaign_item_id, item.position, item.title,
      item.instructions, item.state, item.current_version,
      (deal.stage = 'in_progress'::public.cosign_deal_stage and exists (
        select 1 from public.contract_versions contract
        where contract.deal_id = deal.id
          and contract.version = deal.current_contract_version
          and contract.state = 'signed'::public.cosign_contract_state
          and contract.signed_at is not null
      )),
      item.reviewed_version, item.review_started_at,
      current_submission.url, current_submission.request_id,
      current_submission.submitted_at,
      coalesce(current_submission.submitted_by_user_id = v_actor, false),
      coalesce(history.submissions, '[]'::jsonb),
      coalesce(reviews.events, '[]'::jsonb)
    from public.deal_deliverables item
    join public.deals deal on deal.id = item.deal_id
    left join public.deal_deliverable_submissions current_submission
      on current_submission.deliverable_id = item.id
        and current_submission.version = item.current_version
    left join lateral (
      select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
        'version', submission.version,
        'url', submission.url,
        'request_id', submission.request_id,
        'submitted_at', submission.submitted_at,
        'submitted_by_me', submission.submitted_by_user_id = v_actor
      ) order by submission.version desc) as submissions
      from public.deal_deliverable_submissions submission
      where submission.deliverable_id = item.id
        and (item.review_started_at is not null
          or submission.version = item.current_version)
    ) history on true
    left join lateral (
      select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
        'version', event.submission_version,
        'event', event.event_type,
        'request_id', event.request_id,
        'feedback', event.feedback,
        'occurred_at', event.occurred_at,
        'by_me', event.actor_user_id = v_actor
      ) order by event.occurred_at, event.id) as events
      from public.deal_deliverable_review_events event
      where event.deliverable_id = item.id
    ) reviews on true
    where item.deal_id = p_deal_id
    order by item.position, item.id;
end;
$$;

revoke all on function public.list_deal_deliverables(uuid)
  from public, anon, authenticated;
grant execute on function public.list_deal_deliverables(uuid)
  to authenticated;
