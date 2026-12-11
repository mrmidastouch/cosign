begin;

-- A failure before evidence capture can be retried only while the original
-- frozen day is still current. Missing/expired days and insufficient evidence
-- remain review cases; this function never reconstructs an old assignment.
create function public.reconcile_daily_quest_uncaptured()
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
      where failure.local_date is null and failure.evidence_ids is null and failure.next_attempt_at <= v_now
        and exists (select 1 from cosign_private.daily_quest_days day
          join cosign_private.daily_quest_assignments assignment
            on assignment.creator_user_id = day.creator_user_id and assignment.local_date = day.local_date
            and assignment.task_key = failure.task_key
          where day.creator_user_id = failure.creator_user_id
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
          insert into cosign_private.daily_quest_reconciliation_failures
            (creator_user_id, task_key, local_date, evidence_ids, failed_at, sqlstate_code)
            values (v_failure.creator_user_id, v_failure.task_key, v_date, v_evidence, v_now, v_failure.sqlstate_code)
            on conflict (creator_user_id, task_key, local_date) do update
              set evidence_ids = excluded.evidence_ids, failed_at = excluded.failed_at,
                next_attempt_at = v_now
              where cosign_private.daily_quest_reconciliation_failures.evidence_ids is null;
          delete from cosign_private.daily_quest_reconciliation_failures where failure_id = v_failure.failure_id;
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
revoke all on function public.reconcile_daily_quest_uncaptured() from public, anon, authenticated;
grant execute on function public.reconcile_daily_quest_uncaptured() to service_role;
commit;
