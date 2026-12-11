begin;
-- Both variants cannot be enabled at once, avoiding duplicate post rewards.
alter table cosign_private.daily_quest_rules drop constraint daily_quest_rules_task_key_check;
alter table cosign_private.daily_quest_rules add constraint daily_quest_rules_task_key_check
  check (task_key in ('campaign_applications', 'distinct_brand_replies', 'public_youtube_posts', 'public_posts', 'approved_deliverables'));
create unique index daily_quest_one_public_post_rule on cosign_private.daily_quest_rules ((true))
  where enabled and task_key in ('public_youtube_posts', 'public_posts');
alter table cosign_private.daily_quest_reconciliation_failures drop constraint daily_quest_reconciliation_failures_task_key_check;
alter table cosign_private.daily_quest_reconciliation_failures add constraint daily_quest_reconciliation_failures_task_key_check
  check (task_key in ('public_youtube_posts', 'public_posts', 'approved_deliverables'));

create or replace function cosign_private.complete_daily_quest_internal(
  p_creator uuid, p_date date, p_task text, p_now timestamptz
) returns uuid language plpgsql security definer set search_path = '' as $$
declare
  v_assignment cosign_private.daily_quest_assignments%rowtype;
  v_day cosign_private.daily_quest_days%rowtype;
  v_completion uuid;
  v_entry uuid;
  v_evidence text[];
  v_enabled boolean;
  v_awards boolean;
begin
  if p_creator is null or p_date is null or p_task is null or p_now is null then
    raise exception 'invalid_daily_quest_completion' using errcode = '22023';
  end if;
  select enabled, awards_enabled into v_enabled, v_awards
    from cosign_private.daily_quest_configuration where singleton for share;
  if not coalesce(v_enabled and v_awards, false) then return null; end if;
  perform 1 from public.creator_accounts where user_id = p_creator and onboarding_state = 'complete' for share;
  if not found then return null; end if;
  select * into v_assignment from cosign_private.daily_quest_assignments
    where creator_user_id = p_creator and local_date = p_date and task_key = p_task for update;
  if not found then return null; end if;
  select completion_id into v_completion from cosign_private.daily_quest_completions
    where creator_user_id = p_creator and local_date = p_date and task_key = p_task;
  if found then return v_completion; end if;
  select * into strict v_day from cosign_private.daily_quest_days where creator_user_id = p_creator and local_date = p_date;
  if p_now < v_day.starts_at or p_now >= v_day.ends_at then return null; end if;
  if p_task = 'public_posts' then
    v_evidence := (cosign_private.daily_quest_public_post_evidence(p_creator, v_day.starts_at, v_day.ends_at, p_now))[1:v_assignment.target];
  elsif p_task = 'public_youtube_posts' then
    select array_agg(video_id order by video_id) into v_evidence from (
      select distinct media.video_id from cosign_private.youtube_campaign_media_snapshots media
      where media.creator_user_id = p_creator and media.verified
        and media.published_at >= v_day.starts_at and media.published_at < v_day.ends_at
        and media.published_at <= p_now and media.retrieved_at <= p_now
      order by media.video_id limit v_assignment.target
    ) evidence;
  elsif p_task = 'approved_deliverables' then
    select array_agg(deliverable_id order by deliverable_id) into v_evidence from (
      select distinct review.deliverable_id::text as deliverable_id
      from cosign_private.creator_verified_progress_events event
      join public.deal_deliverable_review_events review on review.id = event.source_event_id
      join public.deal_deliverables deliverable on deliverable.id = review.deliverable_id
      join public.deals deal on deal.id = deliverable.deal_id and deal.creator_user_id = event.creator_user_id
      where event.creator_user_id = p_creator and event.source_type = 'deal_deliverable_approved'
        and review.event_type = 'approved' and event.occurred_at >= v_day.starts_at
        and event.occurred_at < v_day.ends_at and event.occurred_at <= p_now
      order by deliverable_id limit v_assignment.target
    ) evidence;
  else
    return null;
  end if;
  if coalesce(cardinality(v_evidence), 0) < v_assignment.target then return null; end if;
  insert into cosign_private.daily_quest_completions
    (creator_user_id, local_date, task_key, target, reward_credits, evidence_ids, completed_at)
    values (p_creator, p_date, p_task, v_assignment.target, v_assignment.reward_credits, v_evidence, p_now)
    returning completion_id into v_completion;
  insert into cosign_private.creator_credit_ledger_entries
    (creator_user_id, entry_type, source_type, source_event_id, amount, reason_code)
    values (p_creator, 'award', 'daily_quest_completion', v_completion, v_assignment.reward_credits, 'daily_quest_completed')
    returning entry_id into v_entry;
  insert into cosign_private.creator_credit_ledger_events (entry_id, state, actor_user_id, reason_code)
    values (v_entry, 'pending', p_creator, 'daily_quest_award_pending');
  perform cosign_private.transition_creator_credit_entry_internal(v_entry, 'posted', 'daily_quest_completed', p_creator);
  return v_completion;
end;
$$;
create or replace function cosign_private.capture_daily_quest_evidence(p_creator uuid, p_date date, p_task text, p_now timestamptz)
returns text[] language plpgsql security definer set search_path = '' as $$
declare v_day cosign_private.daily_quest_days%rowtype; v_target integer; v_ids text[];
begin
  select day.* into v_day from cosign_private.daily_quest_days day
    where day.creator_user_id = p_creator and day.local_date = p_date;
  if not found or p_now < v_day.starts_at or p_now >= v_day.ends_at then return null; end if;
  select target into v_target from cosign_private.daily_quest_assignments
    where creator_user_id = p_creator and local_date = p_date and task_key = p_task;
  if v_target is null then return null; end if;
  if p_task = 'public_posts' then
    v_ids := (cosign_private.daily_quest_public_post_evidence(p_creator, v_day.starts_at, v_day.ends_at, p_now))[1:v_target];
  elsif p_task = 'public_youtube_posts' then
    select array_agg(video_id order by video_id) into v_ids from (
      select distinct media.video_id from cosign_private.youtube_campaign_media_snapshots media
      where media.creator_user_id = p_creator and media.verified and media.published_at >= v_day.starts_at
        and media.published_at < v_day.ends_at and media.published_at <= p_now and media.retrieved_at <= p_now
      order by media.video_id limit v_target
    ) evidence;
  elsif p_task = 'approved_deliverables' then
    select array_agg(deliverable_id order by deliverable_id) into v_ids from (
      select distinct review.deliverable_id::text as deliverable_id
      from cosign_private.creator_verified_progress_events event
      join public.deal_deliverable_review_events review on review.id = event.source_event_id
      join public.deal_deliverables deliverable on deliverable.id = review.deliverable_id
      join public.deals deal on deal.id = deliverable.deal_id and deal.creator_user_id = event.creator_user_id
      where event.creator_user_id = p_creator and event.source_type = 'deal_deliverable_approved' and review.event_type = 'approved'
        and event.occurred_at >= v_day.starts_at and event.occurred_at < v_day.ends_at and event.occurred_at <= p_now
      order by deliverable_id limit v_target
    ) evidence;
  end if;
  return v_ids;
end;
$$;
create or replace function public.get_my_daily_quest_snapshot()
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
    elsif v_assignment.task_key = 'public_posts' then
      v_progress := cardinality(cosign_private.daily_quest_public_post_evidence(v_actor, v_day.starts_at, v_day.ends_at, v_now));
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

create or replace function cosign_private.process_daily_quest_youtube_snapshot()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if new.verified then
    perform cosign_private.process_daily_quest_evidence(new.creator_user_id, 'public_youtube_posts');
    perform cosign_private.process_daily_quest_evidence(new.creator_user_id, 'public_posts');
  end if;
  return new;
end; $$;
create function cosign_private.process_daily_quest_tiktok_snapshot()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if new.verified and new.granted_scopes @> array['video.list']::text[] then
    perform cosign_private.process_daily_quest_evidence(new.creator_user_id, 'public_posts');
  end if;
  return new;
end; $$;
revoke all on function cosign_private.process_daily_quest_tiktok_snapshot() from public, anon, authenticated, service_role;
create trigger daily_quest_tiktok_snapshot after insert or update on cosign_private.creator_performance_snapshots
  for each row execute function cosign_private.process_daily_quest_tiktok_snapshot();
commit;
