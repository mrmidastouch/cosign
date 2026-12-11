begin;
-- Activity hooks are inert until both independent private switches are enabled.
-- Failures must not block a provider sync or Brand review; they leave a small
-- owner-scoped retry marker for a future bounded reconciliation worker.
create table cosign_private.daily_quest_reconciliation_failures (
  creator_user_id uuid not null references auth.users(id) on delete cascade,
  task_key text not null check (task_key in ('public_youtube_posts', 'approved_deliverables')),
  failed_at timestamptz not null,
  sqlstate_code text not null check (sqlstate_code ~ '^[0-9A-Z]{5}$'),
  primary key (creator_user_id, task_key)
);
alter table cosign_private.daily_quest_reconciliation_failures enable row level security;
revoke all on cosign_private.daily_quest_reconciliation_failures from public, anon, authenticated, service_role;

create function cosign_private.process_daily_quest_evidence(p_creator uuid, p_task text)
returns void language plpgsql security definer set search_path = '' as $$
declare v_date date; v_now timestamptz := pg_catalog.clock_timestamp(); v_enabled boolean; v_completion uuid;
begin
  select enabled and awards_enabled into v_enabled from cosign_private.daily_quest_configuration where singleton;
  if not coalesce(v_enabled, false) then return; end if;
  begin
    v_date := cosign_private.ensure_daily_quest_day(p_creator, v_now);
    if v_date is not null then
      v_completion := cosign_private.complete_daily_quest_internal(p_creator, v_date, p_task, v_now);
    end if;
    if v_completion is not null then
      delete from cosign_private.daily_quest_reconciliation_failures failure
        where failure.creator_user_id = p_creator and failure.task_key = p_task
          and exists (select 1 from cosign_private.daily_quest_days day
            where day.creator_user_id = p_creator and day.local_date = v_date
              and failure.failed_at >= day.starts_at and failure.failed_at < day.ends_at);
    end if;
  exception when others then
    insert into cosign_private.daily_quest_reconciliation_failures (creator_user_id, task_key, failed_at, sqlstate_code)
      values (p_creator, p_task, v_now, sqlstate)
      on conflict (creator_user_id, task_key) do update set failed_at = least(cosign_private.daily_quest_reconciliation_failures.failed_at, excluded.failed_at), sqlstate_code = excluded.sqlstate_code;
  end;
end;
$$;
revoke all on function cosign_private.process_daily_quest_evidence(uuid, text) from public, anon, authenticated, service_role;

create function cosign_private.process_daily_quest_youtube_snapshot()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if new.verified then perform cosign_private.process_daily_quest_evidence(new.creator_user_id, 'public_youtube_posts'); end if;
  return new;
end;
$$;
revoke all on function cosign_private.process_daily_quest_youtube_snapshot() from public, anon, authenticated, service_role;
create trigger daily_quest_youtube_snapshot after insert or update on cosign_private.youtube_campaign_media_snapshots
  for each row execute function cosign_private.process_daily_quest_youtube_snapshot();

create function cosign_private.process_daily_quest_approval_event()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if new.source_type = 'deal_deliverable_approved' then
    perform cosign_private.process_daily_quest_evidence(new.creator_user_id, 'approved_deliverables');
  end if;
  return new;
end;
$$;
revoke all on function cosign_private.process_daily_quest_approval_event() from public, anon, authenticated, service_role;
create trigger daily_quest_approval_event after insert on cosign_private.creator_verified_progress_events
  for each row execute function cosign_private.process_daily_quest_approval_event();
commit;
