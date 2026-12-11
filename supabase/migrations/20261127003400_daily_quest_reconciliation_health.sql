begin;
-- Aggregate-only health: no identity, evidence, or provider details leave the
-- service boundary. The scheduler can flag unresolved or deferred work.
create function public.get_daily_quest_reconciliation_health()
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v_due bigint; v_deferred bigint; v_review bigint;
begin
  if auth.role() is distinct from 'service_role' then
    raise exception 'daily_quest_reconciliation_unavailable' using errcode = '42501';
  end if;
  select count(*) filter (where local_date is not null and evidence_ids is not null and next_attempt_at <= pg_catalog.clock_timestamp()),
    count(*) filter (where local_date is not null and evidence_ids is not null and next_attempt_at > pg_catalog.clock_timestamp()),
    count(*) filter (where local_date is null or evidence_ids is null)
  into v_due, v_deferred, v_review from cosign_private.daily_quest_reconciliation_failures;
  return pg_catalog.jsonb_build_object('due', v_due, 'deferred', v_deferred, 'review', v_review);
end;
$$;
revoke all on function public.get_daily_quest_reconciliation_health() from public, anon, authenticated;
grant execute on function public.get_daily_quest_reconciliation_health() to service_role;
commit;
