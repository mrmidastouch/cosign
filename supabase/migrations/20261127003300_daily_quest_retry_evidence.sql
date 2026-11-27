begin;
-- Evidence and frozen assignment terms survive a failed ledger transaction.
-- Failures before an assignment/evidence can be captured remain review-only.
alter table cosign_private.daily_quest_reconciliation_failures drop constraint daily_quest_reconciliation_failures_pkey;
alter table cosign_private.daily_quest_reconciliation_failures
  add column failure_id uuid not null default gen_random_uuid(),
  add column local_date date,
  add column evidence_ids text[],
  add column next_attempt_at timestamptz not null default clock_timestamp(),
  add column attempts integer not null default 0 check (attempts >= 0),
  add constraint daily_quest_reconciliation_failures_pkey primary key (creator_user_id, failure_id),
  add constraint daily_quest_reconciliation_failure_id_unique unique (failure_id),
  add constraint daily_quest_reconciliation_day_unique unique nulls not distinct (creator_user_id, task_key, local_date);

create function cosign_private.capture_daily_quest_evidence(p_creator uuid, p_date date, p_task text, p_now timestamptz)
returns text[] language plpgsql security definer set search_path = '' as $$
declare v_day cosign_private.daily_quest_days%rowtype; v_target integer; v_ids text[];
begin
  select day.* into v_day from cosign_private.daily_quest_days day
    where day.creator_user_id = p_creator and day.local_date = p_date;
  if not found or p_now < v_day.starts_at or p_now >= v_day.ends_at then return null; end if;
  select target into v_target from cosign_private.daily_quest_assignments
    where creator_user_id = p_creator and local_date = p_date and task_key = p_task;
  if v_target is null then return null; end if;
  if p_task = 'public_youtube_posts' then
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
revoke all on function cosign_private.capture_daily_quest_evidence(uuid,date,text,timestamptz) from public, anon, authenticated, service_role;

create or replace function cosign_private.process_daily_quest_evidence(p_creator uuid, p_task text)
returns void language plpgsql security definer set search_path = '' as $$
declare
  v_date date; v_now timestamptz := pg_catalog.clock_timestamp(); v_enabled boolean;
  v_completion uuid; v_evidence text[]; v_target integer;
begin
  select enabled and awards_enabled into v_enabled from cosign_private.daily_quest_configuration where singleton;
  if not coalesce(v_enabled, false) then return; end if;
  begin
    v_date := cosign_private.ensure_daily_quest_day(p_creator, v_now);
    if v_date is null then return; end if;
    select target into v_target from cosign_private.daily_quest_assignments
      where creator_user_id = p_creator and local_date = v_date and task_key = p_task;
    if v_target is null then return; end if;
    v_evidence := cosign_private.capture_daily_quest_evidence(p_creator, v_date, p_task, v_now);
  exception when others then
    insert into cosign_private.daily_quest_reconciliation_failures (creator_user_id, task_key, local_date, failed_at, sqlstate_code)
      values (p_creator, p_task, null, v_now, sqlstate)
      on conflict (creator_user_id, task_key, local_date) do update
        set sqlstate_code = excluded.sqlstate_code;
    return;
  end;
  if coalesce(cardinality(v_evidence), 0) < v_target then return; end if;
  begin
    v_completion := cosign_private.complete_daily_quest_internal(p_creator, v_date, p_task, v_now);
    if v_completion is not null then
      delete from cosign_private.daily_quest_reconciliation_failures
        where creator_user_id = p_creator and task_key = p_task and local_date = v_date;
    end if;
  exception when others then
    insert into cosign_private.daily_quest_reconciliation_failures
      (creator_user_id, task_key, local_date, evidence_ids, failed_at, sqlstate_code)
      values (p_creator, p_task, v_date, v_evidence, v_now, sqlstate)
      on conflict (creator_user_id, task_key, local_date) do update
        set sqlstate_code = excluded.sqlstate_code;
  end;
end;
$$;

-- Service-only bounded reconciliation never accepts identity, evidence, or
-- timestamps from the caller. It uses captured proof and the frozen day.
create function public.reconcile_daily_quest_awards()
returns integer language plpgsql security definer set search_path = '' as $$
declare
  v_failure cosign_private.daily_quest_reconciliation_failures%rowtype;
  v_assignment cosign_private.daily_quest_assignments%rowtype;
  v_day cosign_private.daily_quest_days%rowtype;
  v_completion uuid; v_entry uuid; v_count integer := 0; v_enabled boolean;
begin
  if auth.role() is distinct from 'service_role' then
    raise exception 'daily_quest_reconciliation_unavailable' using errcode = '42501';
  end if;
  select enabled and awards_enabled into v_enabled from cosign_private.daily_quest_configuration where singleton for share;
  if not coalesce(v_enabled, false) then return 0; end if;
  for v_failure in select * from cosign_private.daily_quest_reconciliation_failures
      where local_date is not null and evidence_ids is not null and next_attempt_at <= pg_catalog.clock_timestamp() order by failed_at, failure_id
      limit 100 for update skip locked
  loop
    begin
      select * into v_assignment from cosign_private.daily_quest_assignments
        where creator_user_id = v_failure.creator_user_id and local_date = v_failure.local_date
          and task_key = v_failure.task_key for update;
      if not found then
        update cosign_private.daily_quest_reconciliation_failures set attempts = attempts + 1, next_attempt_at = pg_catalog.clock_timestamp() + interval '15 minutes' where failure_id = v_failure.failure_id;
        continue;
      end if;
      select * into strict v_day from cosign_private.daily_quest_days
        where creator_user_id = v_failure.creator_user_id and local_date = v_failure.local_date;
      if v_failure.failed_at < v_day.starts_at or v_failure.failed_at >= v_day.ends_at
          or cardinality(v_failure.evidence_ids) < v_assignment.target
          or not exists (select 1 from public.creator_accounts where user_id = v_failure.creator_user_id and onboarding_state = 'complete') then
        update cosign_private.daily_quest_reconciliation_failures set attempts = attempts + 1, next_attempt_at = pg_catalog.clock_timestamp() + interval '15 minutes' where failure_id = v_failure.failure_id;
        continue;
      end if;
      select completion_id into v_completion from cosign_private.daily_quest_completions
        where creator_user_id = v_failure.creator_user_id and local_date = v_failure.local_date and task_key = v_failure.task_key;
      if v_completion is null then
        insert into cosign_private.daily_quest_completions
          (creator_user_id, local_date, task_key, target, reward_credits, evidence_ids, completed_at)
          values (v_failure.creator_user_id, v_failure.local_date, v_failure.task_key,
            v_assignment.target, v_assignment.reward_credits, v_failure.evidence_ids, v_failure.failed_at)
          returning completion_id into v_completion;
        insert into cosign_private.creator_credit_ledger_entries
          (creator_user_id, entry_type, source_type, source_event_id, amount, reason_code)
          values (v_failure.creator_user_id, 'award', 'daily_quest_completion', v_completion, v_assignment.reward_credits, 'daily_quest_completed')
          returning entry_id into v_entry;
        insert into cosign_private.creator_credit_ledger_events (entry_id, state, actor_user_id, reason_code)
          values (v_entry, 'pending', v_failure.creator_user_id, 'daily_quest_award_pending');
        perform cosign_private.transition_creator_credit_entry_internal(v_entry, 'posted', 'daily_quest_completed', v_failure.creator_user_id);
        v_count := v_count + 1;
      end if;
      delete from cosign_private.daily_quest_reconciliation_failures where failure_id = v_failure.failure_id;
    exception when others then
      update cosign_private.daily_quest_reconciliation_failures set sqlstate_code = sqlstate, attempts = attempts + 1, next_attempt_at = pg_catalog.clock_timestamp() + interval '15 minutes' where failure_id = v_failure.failure_id;
    end;
  end loop;
  return v_count;
end;
$$;
revoke all on function public.reconcile_daily_quest_awards() from public, anon, authenticated;
grant execute on function public.reconcile_daily_quest_awards() to service_role;
commit;
