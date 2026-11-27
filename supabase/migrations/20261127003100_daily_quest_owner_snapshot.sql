begin;
-- A separate contract preserves the existing web/iOS lifetime-task RPC.
-- This snapshot is unavailable until private configuration is enabled. It
-- does not issue Credits; completion processing needs an event-driven caller.
create function public.get_my_daily_quest_snapshot()
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  v_actor uuid := auth.uid();
  v_now timestamptz := pg_catalog.clock_timestamp();
  v_date date;
  v_day cosign_private.daily_quest_days%rowtype;
  v_assignment record;
  v_rows jsonb := '[]'::jsonb;
  v_progress bigint;
  v_completed boolean;
  v_awards boolean;
begin
  perform cosign_private.require_complete_creator(v_actor);
  v_date := cosign_private.ensure_daily_quest_day(v_actor, v_now);
  if v_date is null then return pg_catalog.jsonb_build_object('state', 'unavailable'); end if;
  select * into strict v_day from cosign_private.daily_quest_days where creator_user_id = v_actor and local_date = v_date;
  if v_now < v_day.starts_at or v_now >= v_day.ends_at then
    return pg_catalog.jsonb_build_object('state', 'unavailable');
  end if;
  select awards_enabled into v_awards from cosign_private.daily_quest_configuration where singleton;
  for v_assignment in select * from cosign_private.daily_quest_assignments
    where creator_user_id = v_actor and local_date = v_date order by position
  loop
    select exists (select 1 from cosign_private.daily_quest_completions c
      where c.creator_user_id = v_actor and c.local_date = v_date and c.task_key = v_assignment.task_key) into v_completed;
    v_progress := null;
    if v_completed then
      v_progress := v_assignment.target;
    elsif v_assignment.task_key = 'public_youtube_posts' then
      select count(distinct media.video_id) into v_progress from cosign_private.youtube_campaign_media_snapshots media
        where media.creator_user_id = v_actor and media.verified
          and media.published_at >= v_day.starts_at and media.published_at < v_day.ends_at
          and media.published_at <= v_now and media.retrieved_at <= v_now;
    elsif v_assignment.task_key = 'approved_deliverables' then
      select count(distinct review.deliverable_id) into v_progress
      from cosign_private.creator_verified_progress_events event
      join public.deal_deliverable_review_events review on review.id = event.source_event_id
      join public.deal_deliverables deliverable on deliverable.id = review.deliverable_id
      join public.deals deal on deal.id = deliverable.deal_id and deal.creator_user_id = event.creator_user_id
      where event.creator_user_id = v_actor and event.source_type = 'deal_deliverable_approved'
        and review.event_type = 'approved' and event.occurred_at >= v_day.starts_at
        and event.occurred_at < v_day.ends_at and event.occurred_at <= v_now;
    end if;
    v_rows := v_rows || pg_catalog.jsonb_build_array(pg_catalog.jsonb_build_object(
      'task_key', v_assignment.task_key, 'title', v_assignment.title, 'category', v_assignment.category,
      'target', v_assignment.target, 'progress', case when v_progress is null then null else least(v_progress, v_assignment.target) end,
      'reward_credits', v_assignment.reward_credits, 'completed', v_completed,
      'verification_available', v_progress is not null));
  end loop;
  return pg_catalog.jsonb_build_object('state', 'ready', 'local_date', v_day.local_date,
    'time_zone', v_day.time_zone, 'starts_at', v_day.starts_at, 'ends_at', v_day.ends_at,
    'awards_enabled', coalesce(v_awards, false), 'quests', v_rows);
end;
$$;
revoke all on function public.get_my_daily_quest_snapshot() from public, anon, authenticated;
grant execute on function public.get_my_daily_quest_snapshot() to authenticated;
comment on function public.get_my_daily_quest_snapshot() is
  'Owner-scoped daily assignment snapshot; unavailable by default, never issues Credits, and leaves unsupported eligibility unverified.';
commit;
