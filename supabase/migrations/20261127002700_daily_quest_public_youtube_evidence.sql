begin;

-- A provider-fetched public YouTube video can be evidence for a later daily
-- posting quest. This counter does not assign a quest or award Credits.
create function cosign_private.daily_quest_public_youtube_posts(
  p_creator uuid, p_start timestamptz, p_end timestamptz
) returns bigint
language plpgsql stable security definer set search_path = ''
as $$
declare v_count bigint;
begin
  if p_creator is null or p_start is null or p_end is null
      or p_end <= p_start or p_end - p_start > interval '26 hours' then
    raise exception 'invalid_daily_quest_progress_window' using errcode = '22023';
  end if;
  -- These snapshots are written only after the YouTube sync checks the exact
  -- selected channel and public privacy status. Count a video once even if a
  -- provider returns it through more than one connection. Snapshot refreshes
  -- can remove rows, so a future completion workflow must freeze proof when
  -- it records a completion; this live count is not an award receipt.
  select count(distinct media.video_id) into v_count
  from cosign_private.youtube_campaign_media_snapshots media
  where media.creator_user_id = p_creator and media.verified
    and media.published_at >= p_start and media.published_at < p_end;
  return v_count;
end;
$$;
revoke all on function cosign_private.daily_quest_public_youtube_posts(uuid, timestamptz, timestamptz)
  from public, anon, authenticated, service_role;
comment on function cosign_private.daily_quest_public_youtube_posts(uuid, timestamptz, timestamptz) is
  'Internal provider-verified public YouTube evidence only; no assignment or Credit award.';

create function cosign_private.daily_quest_approved_deliverables(
  p_creator uuid, p_start timestamptz, p_end timestamptz
) returns bigint
language plpgsql stable security definer set search_path = '' as $$
declare v_count bigint;
begin
  if p_creator is null or p_start is null or p_end is null
      or p_end <= p_start or p_end - p_start > interval '26 hours' then
    raise exception 'invalid_daily_quest_progress_window' using errcode = '22023';
  end if;
  select count(distinct review.deliverable_id) into v_count
  from cosign_private.creator_verified_progress_events event
  join public.deal_deliverable_review_events review on review.id = event.source_event_id
  join public.deal_deliverables deliverable on deliverable.id = review.deliverable_id
  join public.deals deal on deal.id = deliverable.deal_id and deal.creator_user_id = event.creator_user_id
  where event.creator_user_id = p_creator and event.source_type = 'deal_deliverable_approved'
    and review.event_type = 'approved' and event.occurred_at >= p_start and event.occurred_at < p_end;
  return v_count;
end;
$$;
revoke all on function cosign_private.daily_quest_approved_deliverables(uuid, timestamptz, timestamptz)
  from public, anon, authenticated, service_role;
comment on function cosign_private.daily_quest_approved_deliverables(uuid, timestamptz, timestamptz) is
  'Internal verified approval evidence only; no assignment or Credit award.';

commit;
