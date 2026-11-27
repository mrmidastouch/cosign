begin;

-- No awards can be issued until operators explicitly enable both switches and
-- configure a task pool. Existing Credit policies and per-event awards remain.
alter table cosign_private.daily_quest_configuration
  add column awards_enabled boolean not null default false;

alter table cosign_private.creator_credit_ledger_entries
  drop constraint creator_credit_ledger_entries_source_type_check;
alter table cosign_private.creator_credit_ledger_entries
  add constraint creator_credit_ledger_entries_source_type_check check (source_type in (
    'creator_profile_completed', 'campaign_application_submitted',
    'deal_deliverable_approved', 'creator_daily_login',
    'creator_weekly_streak_bonus', 'daily_quest_completion', 'reversal'
  ));

create table cosign_private.daily_quest_completions (
  completion_id uuid primary key default gen_random_uuid(),
  creator_user_id uuid not null,
  local_date date not null,
  task_key text not null,
  target integer not null check (target > 0),
  reward_credits integer not null check (reward_credits > 0),
  evidence_ids text[] not null,
  completed_at timestamptz not null,
  unique (creator_user_id, local_date, task_key),
  foreign key (creator_user_id, local_date, task_key)
    references cosign_private.daily_quest_assignments (creator_user_id, local_date, task_key) on delete cascade,
  check (cardinality(evidence_ids) >= target)
);
alter table cosign_private.daily_quest_completions enable row level security;
revoke all on cosign_private.daily_quest_completions from public, anon, authenticated, service_role;

create function cosign_private.guard_daily_quest_completion_mutation()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if tg_op = 'DELETE' and (pg_catalog.pg_trigger_depth() > 1 or
      (cosign_private.account_deletion_redaction_context() and old.creator_user_id =
        nullif(pg_catalog.current_setting('cosign.account_deletion_owner_user_id', true), '')::uuid)) then
    return old;
  end if;
  raise exception 'daily_quest_completion_is_immutable' using errcode = '55000';
end;
$$;
revoke all on function cosign_private.guard_daily_quest_completion_mutation() from public, anon, authenticated, service_role;
create trigger daily_quest_completion_immutable before update or delete on cosign_private.daily_quest_completions
  for each row execute function cosign_private.guard_daily_quest_completion_mutation();

-- Internal callers must derive the Creator and timestamp on the server. Until
-- active-Brand and good-fit eligibility are defined, their counts are never
-- accepted as award evidence. This is not a public endpoint.
create function cosign_private.complete_daily_quest_internal(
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
  if p_task = 'public_youtube_posts' then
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
revoke all on function cosign_private.complete_daily_quest_internal(uuid, date, text, timestamptz)
  from public, anon, authenticated, service_role;
commit;
