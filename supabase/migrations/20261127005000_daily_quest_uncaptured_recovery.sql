begin;

-- A failure before evidence capture can be retried only while the original
-- frozen day is still current. Missing/expired days and insufficient evidence
-- remain review cases; this function never reconstructs an old assignment.
create function public.reconcile_daily_quest_uncaptured()
returns integer language plpgsql security definer set search_path = '' as $$
declare
  v_failure cosign_private.daily_quest_reconciliation_failures%rowtype;
  v_date date; v_now timestamptz := pg_catalog.clock_timestamp();
  v_completion uuid; v_count integer := 0; v_enabled boolean;
begin
  if auth.role() is distinct from 'service_role' then
    raise exception 'daily_quest_reconciliation_unavailable' using errcode = '42501';
  end if;
  select enabled and awards_enabled into v_enabled
    from cosign_private.daily_quest_configuration where singleton for share;
  if not coalesce(v_enabled, false) then return 0; end if;
  for v_failure in select * from cosign_private.daily_quest_reconciliation_failures
      where local_date is null and evidence_ids is null and next_attempt_at <= v_now
      order by failed_at, failure_id limit 100 for update skip locked
  loop
    begin
      v_date := null;
      select day.local_date into v_date from cosign_private.daily_quest_days day
        join cosign_private.daily_quest_assignments assignment
          on assignment.creator_user_id = day.creator_user_id and assignment.local_date = day.local_date
          and assignment.task_key = v_failure.task_key
        where day.creator_user_id = v_failure.creator_user_id
          and v_failure.failed_at >= day.starts_at and v_failure.failed_at < day.ends_at
          and v_now >= day.starts_at and v_now < day.ends_at;
      if v_date is not null then
        v_completion := cosign_private.complete_daily_quest_internal(
          v_failure.creator_user_id, v_date, v_failure.task_key, v_now);
        if v_completion is not null then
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
