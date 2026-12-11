-- Disposable regression for the exact inclusive 28-day YouTube report window.
-- The synthetic writer calls are rejected before needing a connected channel.
begin;

select pg_catalog.set_config('request.jwt.claim.role', 'service_role', true);
set local role service_role;

do $$
declare
  v_error text;
begin
  if not exists (
    select 1 from pg_catalog.pg_constraint constraint_row
    where constraint_row.conrelid = 'cosign_private.youtube_performance_snapshots'::regclass
      and constraint_row.conname = 'youtube_snapshot_exact_28_day_period'
      and constraint_row.convalidated
  ) then
    raise exception 'youtube_snapshot_exact_28_day_period_constraint_missing';
  end if;

  begin
    perform public.record_youtube_performance_snapshot(
      'f8100000-0000-4000-8000-000000000001',
      'f8200000-0000-4000-8000-000000000001',
      'UCexamplechannel', '2026-10-02', '2026-10-28', '[]'::jsonb
    );
    raise exception 'expected_short_youtube_window_rejection';
  exception when others then
    get stacked diagnostics v_error = message_text;
    if v_error <> 'invalid_youtube_snapshot' then raise; end if;
  end;

  begin
    perform public.record_youtube_performance_snapshot(
      'f8100000-0000-4000-8000-000000000001',
      'f8200000-0000-4000-8000-000000000001',
      'UCexamplechannel', '2026-09-30', '2026-10-28', '[]'::jsonb
    );
    raise exception 'expected_long_youtube_window_rejection';
  exception when others then
    get stacked diagnostics v_error = message_text;
    if v_error <> 'invalid_youtube_snapshot' then raise; end if;
  end;

  begin
    perform public.record_youtube_performance_snapshot(
      'f8100000-0000-4000-8000-000000000001',
      'f8200000-0000-4000-8000-000000000001',
      'UCexamplechannel', '2026-10-29', '2026-10-28', '[]'::jsonb
    );
    raise exception 'expected_reversed_youtube_window_rejection';
  exception when others then
    get stacked diagnostics v_error = message_text;
    if v_error <> 'invalid_youtube_snapshot' then raise; end if;
  end;

  begin
    perform public.record_youtube_performance_snapshot(
      'f8100000-0000-4000-8000-000000000001',
      'f8200000-0000-4000-8000-000000000001',
      'UCexamplechannel', '2026-10-01', '2026-10-28', '[]'::jsonb
    );
    raise exception 'expected_exact_window_to_reach_connection_check';
  exception when others then
    get stacked diagnostics v_error = message_text;
    if v_error <> 'youtube_connection_unavailable' then raise; end if;
  end;
end;
$$;

rollback;
