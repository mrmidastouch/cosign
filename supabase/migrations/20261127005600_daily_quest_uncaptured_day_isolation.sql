begin;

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
    -- Recover the already-frozen day after the failed subtransaction. An old
    -- undated review marker must not swallow a new day's recoverable failure.
    v_date := null;
    begin
      select day.local_date into v_date from cosign_private.daily_quest_days day
        join cosign_private.daily_quest_assignments assignment
          on assignment.creator_user_id = day.creator_user_id and assignment.local_date = day.local_date
          and assignment.task_key = p_task
        where day.creator_user_id = p_creator and v_now >= day.starts_at and v_now < day.ends_at;
    exception when others then
      v_date := null;
    end;
    insert into cosign_private.daily_quest_reconciliation_failures (creator_user_id, task_key, local_date, failed_at, sqlstate_code)
      values (p_creator, p_task, v_date, v_now, sqlstate)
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
        set sqlstate_code = excluded.sqlstate_code,
          failed_at = case when cosign_private.daily_quest_reconciliation_failures.evidence_ids is null
            then excluded.failed_at else cosign_private.daily_quest_reconciliation_failures.failed_at end,
          evidence_ids = coalesce(cosign_private.daily_quest_reconciliation_failures.evidence_ids, excluded.evidence_ids),
          next_attempt_at = least(cosign_private.daily_quest_reconciliation_failures.next_attempt_at, excluded.next_attempt_at);
  end;
end;
$$;


create or replace function public.reconcile_daily_quest_uncaptured()
returns integer language plpgsql security definer set search_path = '' as $$
declare
  v_failure cosign_private.daily_quest_reconciliation_failures%rowtype;
  v_date date; v_now timestamptz := pg_catalog.clock_timestamp();
  v_target integer; v_evidence text[]; v_count integer := 0; v_enabled boolean;
begin
  if auth.role() is distinct from 'service_role' then
    raise exception 'daily_quest_reconciliation_unavailable' using errcode = '42501';
  end if;
  select enabled and awards_enabled into v_enabled
    from cosign_private.daily_quest_configuration where singleton for share;
  if not coalesce(v_enabled, false) then return 0; end if;
  for v_failure in select failure.* from cosign_private.daily_quest_reconciliation_failures failure
      where failure.evidence_ids is null and failure.next_attempt_at <= v_now
        and exists (select 1 from cosign_private.daily_quest_days day
          join cosign_private.daily_quest_assignments assignment
            on assignment.creator_user_id = day.creator_user_id and assignment.local_date = day.local_date
            and assignment.task_key = failure.task_key
          where (failure.local_date is null or failure.local_date = day.local_date) and day.creator_user_id = failure.creator_user_id
            and failure.failed_at >= day.starts_at and failure.failed_at < day.ends_at
            and v_now >= day.starts_at and v_now < day.ends_at)
      order by failure.failed_at, failure.failure_id limit 100 for update of failure skip locked
  loop
    begin
      v_date := null;
      select day.local_date, assignment.target into v_date, v_target from cosign_private.daily_quest_days day
        join cosign_private.daily_quest_assignments assignment
          on assignment.creator_user_id = day.creator_user_id and assignment.local_date = day.local_date
          and assignment.task_key = v_failure.task_key
        where day.creator_user_id = v_failure.creator_user_id
          and (v_failure.local_date is null or v_failure.local_date = day.local_date)
          and v_failure.failed_at >= day.starts_at and v_failure.failed_at < day.ends_at
          and v_now >= day.starts_at and v_now < day.ends_at;
      if v_date is not null then
        if exists (select 1 from cosign_private.daily_quest_completions completion
            where completion.creator_user_id = v_failure.creator_user_id
              and completion.local_date = v_date and completion.task_key = v_failure.task_key) then
          delete from cosign_private.daily_quest_reconciliation_failures where failure_id = v_failure.failure_id;
          v_count := v_count + 1;
          continue;
        end if;
        v_evidence := cosign_private.capture_daily_quest_evidence(
          v_failure.creator_user_id, v_date, v_failure.task_key, v_now);
        if coalesce(cardinality(v_evidence), 0) >= v_target then
          -- Commit evidence before the separate ledger retry. A later provider
          -- refresh or failed award must not erase this verified proof.
          if v_failure.local_date is not null then
            update cosign_private.daily_quest_reconciliation_failures
              set evidence_ids = v_evidence, failed_at = v_now, next_attempt_at = v_now
              where failure_id = v_failure.failure_id and evidence_ids is null;
          else
            insert into cosign_private.daily_quest_reconciliation_failures
              (creator_user_id, task_key, local_date, evidence_ids, failed_at, sqlstate_code)
              values (v_failure.creator_user_id, v_failure.task_key, v_date, v_evidence, v_now, v_failure.sqlstate_code)
              on conflict (creator_user_id, task_key, local_date) do update
                set evidence_ids = excluded.evidence_ids, failed_at = excluded.failed_at,
                  next_attempt_at = v_now
                where cosign_private.daily_quest_reconciliation_failures.evidence_ids is null;
            delete from cosign_private.daily_quest_reconciliation_failures where failure_id = v_failure.failure_id;
          end if;
          v_count := v_count + 1;
          continue;
        end if;
      end if;
      update cosign_private.daily_quest_reconciliation_failures
        set attempts = attempts + 1, next_attempt_at = v_now + interval '15 minutes'
        where failure_id = v_failure.failure_id;
    exception when others then
      update cosign_private.daily_quest_reconciliation_failures
        set sqlstate_code = sqlstate, attempts = attempts + 1,
          next_attempt_at = v_now + interval '15 minutes' where failure_id = v_failure.failure_id;
    end;
  end loop;
  return v_count;
end;
$$;

commit;
