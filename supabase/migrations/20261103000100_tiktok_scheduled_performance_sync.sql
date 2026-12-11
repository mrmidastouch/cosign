-- Keep eligible TikTok Creator connections discoverable by the default-off
-- scheduled performance worker. The schedule stores lease metadata only;
-- provider credentials remain in the existing encrypted private table.

begin;

create table cosign_private.creator_performance_sync_schedule (
  connection_id uuid primary key,
  creator_user_id uuid not null,
  lease_token uuid,
  lease_expires_at timestamptz,
  created_at timestamptz not null default pg_catalog.clock_timestamp(),
  updated_at timestamptz not null default pg_catalog.clock_timestamp(),
  constraint creator_performance_schedule_owner_fk
    foreign key (connection_id, creator_user_id)
    references public.creator_social_connections (id, creator_user_id)
    on delete cascade,
  constraint creator_performance_schedule_lease_pair
    check (lease_token is null or lease_expires_at is not null)
);
alter table cosign_private.creator_performance_sync_schedule enable row level security;
revoke all on cosign_private.creator_performance_sync_schedule
  from public, anon, authenticated, service_role;

create function cosign_private.refresh_creator_performance_sync_schedule(
  p_creator_user_id uuid,
  p_connection_id uuid
)
returns void
language plpgsql security definer set search_path = ''
as $$
begin
  if exists (
    select 1
    from public.creator_social_connections connection
    join cosign_private.tiktok_connection_credentials credentials
      on credentials.connection_id = connection.id
     and credentials.creator_user_id = connection.creator_user_id
    where connection.id = p_connection_id
      and connection.creator_user_id = p_creator_user_id
      and connection.platform = 'tiktok'
      and connection.state in ('connected', 'healthy', 'permission_limited')
      and credentials.granted_scopes @> array['video.list']::text[]
      and not credentials.revocation_pending
  ) then
    insert into cosign_private.creator_performance_sync_schedule (
      connection_id, creator_user_id
    ) values (
      p_connection_id, p_creator_user_id
    ) on conflict (connection_id) do nothing;
  else
    delete from cosign_private.creator_performance_sync_schedule schedule
      where schedule.connection_id = p_connection_id
        and schedule.creator_user_id = p_creator_user_id;
  end if;
end;
$$;
revoke all on function cosign_private.refresh_creator_performance_sync_schedule(uuid, uuid)
  from public, anon, authenticated, service_role;

create function cosign_private.maintain_creator_performance_connection_schedule()
returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  if tg_op = 'DELETE' then
    perform cosign_private.refresh_creator_performance_sync_schedule(
      old.creator_user_id, old.id
    );
    return old;
  end if;
  perform cosign_private.refresh_creator_performance_sync_schedule(
    new.creator_user_id, new.id
  );
  return new;
end;
$$;
revoke all on function cosign_private.maintain_creator_performance_connection_schedule()
  from public, anon, authenticated, service_role;

create trigger creator_performance_schedule_connection_changed
  after insert or update or delete on public.creator_social_connections
  for each row execute function cosign_private.maintain_creator_performance_connection_schedule();

create function cosign_private.maintain_creator_performance_credential_schedule()
returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  if tg_op = 'DELETE' then
    perform cosign_private.refresh_creator_performance_sync_schedule(
      old.creator_user_id, old.connection_id
    );
    return old;
  end if;
  perform cosign_private.refresh_creator_performance_sync_schedule(
    new.creator_user_id, new.connection_id
  );
  return new;
end;
$$;
revoke all on function cosign_private.maintain_creator_performance_credential_schedule()
  from public, anon, authenticated, service_role;

create trigger creator_performance_schedule_credentials_changed
  after insert or update or delete on cosign_private.tiktok_connection_credentials
  for each row execute function cosign_private.maintain_creator_performance_credential_schedule();

insert into cosign_private.creator_performance_sync_schedule (
  connection_id, creator_user_id
)
select connection.id, connection.creator_user_id
from public.creator_social_connections connection
join cosign_private.tiktok_connection_credentials credentials
  on credentials.connection_id = connection.id
 and credentials.creator_user_id = connection.creator_user_id
where connection.platform = 'tiktok'
  and connection.state in ('connected', 'healthy', 'permission_limited')
  and credentials.granted_scopes @> array['video.list']::text[]
  and not credentials.revocation_pending
on conflict (connection_id) do nothing;

create function public.claim_due_tiktok_performance_syncs(
  p_limit integer default 1,
  p_lease_seconds integer default 300
)
returns table (creator_user_id uuid, connection_id uuid, lease_token uuid)
language plpgsql security definer set search_path = ''
as $$
declare
  v_now timestamptz := pg_catalog.clock_timestamp();
begin
  if coalesce(auth.jwt() ->> 'role', '') <> 'service_role' then
    raise exception 'performance_service_role_required' using errcode = '42501';
  end if;
  if p_limit is null or p_limit not between 1 and 3
      or p_lease_seconds is null or p_lease_seconds not between 120 and 600 then
    raise exception 'invalid_performance_schedule_claim' using errcode = '22023';
  end if;

  return query
  with eligible as (
    select schedule.connection_id, schedule.creator_user_id
    from cosign_private.creator_performance_sync_schedule schedule
    join public.creator_social_connections connection
      on connection.id = schedule.connection_id
     and connection.creator_user_id = schedule.creator_user_id
    join cosign_private.tiktok_connection_credentials credentials
      on credentials.connection_id = schedule.connection_id
     and credentials.creator_user_id = schedule.creator_user_id
    left join cosign_private.creator_performance_sync_state sync
      on sync.connection_id = schedule.connection_id
     and sync.creator_user_id = schedule.creator_user_id
    where connection.platform = 'tiktok'
      and connection.state in ('connected', 'healthy', 'permission_limited')
      and credentials.granted_scopes @> array['video.list']::text[]
      and not credentials.revocation_pending
      and (schedule.lease_expires_at is null or schedule.lease_expires_at <= v_now)
      and (sync.last_success_at is null
        or sync.last_success_at <= v_now - interval '6 hours')
      and (sync.last_attempt_at is null or sync.last_attempt_at <= v_now - case
        when sync.state = 'syncing' then interval '15 minutes'
        when sync.state = 'unavailable' then interval '1 hour'
        else interval '30 seconds'
      end)
    order by sync.last_success_at nulls first, schedule.created_at
    limit p_limit
    for update of schedule skip locked
  ), claimed as (
    update cosign_private.creator_performance_sync_schedule schedule
      set lease_token = pg_catalog.gen_random_uuid(),
          lease_expires_at = v_now + pg_catalog.make_interval(secs => p_lease_seconds),
          updated_at = v_now
      from eligible
      where schedule.connection_id = eligible.connection_id
        and schedule.creator_user_id = eligible.creator_user_id
    returning schedule.creator_user_id, schedule.connection_id, schedule.lease_token
  )
  select claimed.creator_user_id, claimed.connection_id, claimed.lease_token
  from claimed;
end;
$$;
revoke all on function public.claim_due_tiktok_performance_syncs(integer, integer)
  from public, anon, authenticated;
grant execute on function public.claim_due_tiktok_performance_syncs(integer, integer)
  to service_role;

create function public.finish_tiktok_performance_scheduled_sync(
  p_creator_user_id uuid,
  p_connection_id uuid,
  p_lease_token uuid,
  p_outcome text
)
returns boolean
language plpgsql security definer set search_path = ''
as $$
declare
  v_updated integer;
  v_now timestamptz := pg_catalog.clock_timestamp();
begin
  if coalesce(auth.jwt() ->> 'role', '') <> 'service_role' then
    raise exception 'performance_service_role_required' using errcode = '42501';
  end if;
  if p_creator_user_id is null or p_connection_id is null or p_lease_token is null
      or p_outcome is null or p_outcome not in ('success', 'failure') then
    raise exception 'invalid_performance_schedule_finish' using errcode = '22023';
  end if;
  update cosign_private.creator_performance_sync_schedule schedule
    set lease_token = null,
        lease_expires_at = case when p_outcome = 'failure'
          then v_now + interval '15 minutes' else null end,
        updated_at = v_now
    where schedule.connection_id = p_connection_id
      and schedule.creator_user_id = p_creator_user_id
      and schedule.lease_token = p_lease_token;
  get diagnostics v_updated = row_count;
  return v_updated = 1;
end;
$$;
revoke all on function public.finish_tiktok_performance_scheduled_sync(uuid, uuid, uuid, text)
  from public, anon, authenticated;
grant execute on function public.finish_tiktok_performance_scheduled_sync(uuid, uuid, uuid, text)
  to service_role;

comment on table cosign_private.creator_performance_sync_schedule is
  'Service-only due-work leases for consented TikTok Creator performance sync. Contains no provider credential or metric data.';

commit;
