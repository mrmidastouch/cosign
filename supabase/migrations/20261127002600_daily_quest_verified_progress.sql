begin;

-- Internal building block for future daily assignments. It reads only records
-- already verified by server-owned workflows and never creates an assignment
-- or awards Credits. The caller supplies the frozen local-day UTC interval.
create function cosign_private.daily_quest_verified_progress(
  p_creator uuid, p_task text, p_start timestamptz, p_end timestamptz
) returns bigint
language plpgsql stable security definer set search_path = ''
as $$
declare v_count bigint;
begin
  if p_creator is null or p_task is null or p_start is null or p_end is null
      or p_end <= p_start or p_end - p_start > interval '26 hours' then
    raise exception 'invalid_daily_quest_progress_window' using errcode = '22023';
  end if;

  if p_task = 'campaign_applications' then
    -- Re-applying to a later version of one campaign is still one campaign.
    select count(distinct application.campaign_id) into v_count
    from cosign_private.creator_verified_progress_events event
    join public.campaign_applications application
      on application.id = event.source_event_id
      and application.creator_user_id = event.creator_user_id
    where event.creator_user_id = p_creator
      and event.source_type = 'campaign_application_submitted'
      and event.occurred_at >= p_start and event.occurred_at < p_end;
  elsif p_task = 'distinct_brand_replies' then
    -- A Creator reply counts only after the other side has sent a message in
    -- that deal. Multiple replies or deals with one Brand count only once.
    -- This factual count does not establish the separate active-Brand rule;
    -- an assignment/completion workflow must verify and freeze eligibility.
    select count(distinct deal.brand_workspace_id) into v_count
    from public.deal_private_messages message
    join public.deals deal on deal.id = message.deal_id
    where deal.creator_user_id = p_creator and message.sender_user_id = p_creator
      and message.sent_at >= p_start and message.sent_at < p_end
      and exists (
        select 1 from public.deal_private_messages prior
        where prior.thread_id = message.thread_id and prior.deal_id = message.deal_id
          and prior.sender_user_id <> p_creator
          and prior.sent_at < message.sent_at
      );
  else
    raise exception 'unknown_daily_quest_progress_type' using errcode = '22023';
  end if;
  return v_count;
end;
$$;
revoke all on function cosign_private.daily_quest_verified_progress(uuid, text, timestamptz, timestamptz)
  from public, anon, authenticated, service_role;
comment on function cosign_private.daily_quest_verified_progress(uuid, text, timestamptz, timestamptz) is
  'Internal verified evidence counter only; does not assign quests or award Credits.';

commit;
