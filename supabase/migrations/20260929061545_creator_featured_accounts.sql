-- Creators explicitly choose which currently verified accounts appear publicly.
-- Deal-selected accounts remain attached only to their application/deal.
-- No provider identifiers, tokens, or non-featured handles are exposed publicly.
-- RLS/grants: all writes use owner RPC; owner reads use an owner RPC; public
-- reads are limited to selected accounts on published Creator profiles.
-- Repair: use the owner RPC; never update these records directly.
-- Test: supabase/tests/creator_featured_accounts.sql.

create table public.creator_featured_social_accounts (
  creator_user_id uuid not null
    references public.creator_accounts (user_id) on delete cascade,
  connection_id uuid not null,
  created_at timestamptz not null default now(),
  primary key (creator_user_id, connection_id),
  foreign key (connection_id, creator_user_id)
    references public.creator_social_connections (id, creator_user_id)
    on delete restrict
);
alter table public.creator_featured_social_accounts enable row level security;
revoke all on public.creator_featured_social_accounts from public, anon, authenticated;

create table cosign_private.creator_featured_account_requests (
  profile_id uuid not null references public.profiles (id) on delete cascade,
  actor_user_id uuid not null references auth.users (id) on delete cascade,
  request_id uuid not null,
  payload jsonb not null check (jsonb_typeof(payload) = 'object'),
  result_revision bigint not null check (result_revision > 0),
  created_at timestamptz not null default now(),
  primary key (profile_id, actor_user_id, request_id)
);
create index creator_featured_account_requests_created_at_idx
  on cosign_private.creator_featured_account_requests (created_at);
alter table cosign_private.creator_featured_account_requests enable row level security;
revoke all on cosign_private.creator_featured_account_requests
  from public, anon, authenticated;

create function public.get_my_creator_account_settings(p_profile_id uuid)
returns jsonb
language plpgsql stable security definer set search_path = ''
as $$
declare
  v_user_id uuid := auth.uid();
  v_result jsonb;
begin
  if v_user_id is null then
    raise exception 'authentication_required' using errcode = '28000';
  end if;
  select pg_catalog.jsonb_build_object(
      'profile_revision', p.profile_revision,
      'connections', coalesce(pg_catalog.jsonb_agg(
        pg_catalog.jsonb_build_object(
          'connection_id', c.id, 'platform', c.platform,
          'display_handle', c.display_handle, 'state', c.state,
          'ownership_verified_at', c.ownership_verified_at,
          'last_synced_at', c.last_synced_at,
          'is_featured', featured.connection_id is not null
        ) order by c.platform, c.created_at, c.id
      ) filter (where c.id is not null), '[]'::jsonb)
    ) into v_result
    from public.profiles p
    join public.creator_accounts account
      on account.profile_id = p.id and account.user_id = v_user_id
        and account.onboarding_state = 'complete'
    left join public.creator_social_connections c
      on c.creator_user_id = account.user_id
    left join public.creator_featured_social_accounts featured
      on featured.creator_user_id = account.user_id
        and featured.connection_id = c.id
    where p.id = p_profile_id and p.kind = 'creator'
      and p.owner_user_id = v_user_id and p.published_at is not null
    group by p.profile_revision;
  if not found then
    raise exception 'creator_profile_unavailable' using errcode = '42501';
  end if;
  return v_result;
end;
$$;
revoke all on function public.get_my_creator_account_settings(uuid)
  from public, anon;
grant execute on function public.get_my_creator_account_settings(uuid)
  to authenticated;
comment on function public.get_my_creator_account_settings(uuid) is
  'Loads only the signed-in Creator’s safe account status and featured selection.';

create function public.set_my_creator_featured_accounts(
  p_profile_id uuid,
  p_expected_revision bigint,
  p_request_id uuid,
  p_connection_ids uuid[]
)
returns bigint
language plpgsql security definer set search_path = ''
as $$
declare
  v_user_id uuid := auth.uid();
  v_profile_revision bigint;
  v_ids uuid[];
  v_current_ids uuid[];
  v_payload jsonb;
  v_saved_payload jsonb;
  v_saved_revision bigint;
  v_result_revision bigint;
begin
  if v_user_id is null then
    raise exception 'authentication_required' using errcode = '28000';
  end if;
  if p_expected_revision is null or p_expected_revision < 1 or p_request_id is null then
    raise exception 'creator_featured_accounts_invalid' using errcode = '22023';
  end if;

  select p.profile_revision into v_profile_revision
    from public.profiles p
    join public.creator_accounts account
      on account.profile_id = p.id and account.user_id = v_user_id
        and account.onboarding_state = 'complete'
    where p.id = p_profile_id and p.kind = 'creator'
      and p.owner_user_id = v_user_id and p.published_at is not null
    for update of p;
  if not found then
    raise exception 'creator_profile_unavailable' using errcode = '42501';
  end if;

  if exists (select 1 from pg_catalog.unnest(
      coalesce(p_connection_ids, array[]::uuid[])) input(id) where id is null)
      or (select count(*) from pg_catalog.unnest(
        coalesce(p_connection_ids, array[]::uuid[])) input(id))
        <> (select count(distinct id) from pg_catalog.unnest(
          coalesce(p_connection_ids, array[]::uuid[])) input(id)) then
    raise exception 'creator_featured_accounts_invalid' using errcode = '22023';
  end if;
  select coalesce(pg_catalog.array_agg(id order by id), array[]::uuid[])
    into v_ids from pg_catalog.unnest(
      coalesce(p_connection_ids, array[]::uuid[])) input(id);
  v_payload := pg_catalog.jsonb_build_object('connection_ids', to_jsonb(v_ids));

  select request.payload, request.result_revision
    into v_saved_payload, v_saved_revision
    from cosign_private.creator_featured_account_requests request
    where request.profile_id = p_profile_id
      and request.actor_user_id = v_user_id
      and request.request_id = p_request_id;
  if found then
    if v_saved_payload <> v_payload then
      raise exception 'creator_featured_request_reused' using errcode = '22023';
    end if;
    return v_saved_revision;
  end if;
  if v_profile_revision <> p_expected_revision then
    raise exception 'profile_changed' using errcode = '40001';
  end if;
  if exists (
      select 1 from pg_catalog.unnest(v_ids) requested(connection_id)
      where not exists (
        select 1 from public.creator_social_connections c
        where c.id = requested.connection_id
          and c.creator_user_id = v_user_id
          and c.ownership_verified_at is not null
          and c.state in ('connected', 'sync_pending', 'healthy', 'permission_limited')
      )
    ) then
    raise exception 'creator_featured_accounts_invalid' using errcode = '22023';
  end if;

  select coalesce(pg_catalog.array_agg(featured.connection_id order by featured.connection_id),
      array[]::uuid[]) into v_current_ids
    from public.creator_featured_social_accounts featured
    where featured.creator_user_id = v_user_id;
  v_result_revision := v_profile_revision;
  if v_current_ids is distinct from v_ids then
    delete from public.creator_featured_social_accounts featured
      where featured.creator_user_id = v_user_id
        and not (featured.connection_id = any(v_ids));
    insert into public.creator_featured_social_accounts (creator_user_id, connection_id)
      select v_user_id, requested.connection_id
      from pg_catalog.unnest(v_ids) requested(connection_id)
      where not exists (
        select 1 from public.creator_featured_social_accounts existing
        where existing.creator_user_id = v_user_id
          and existing.connection_id = requested.connection_id
      );

    v_result_revision := v_profile_revision + 1;
    update public.profiles p set profile_revision = v_result_revision
      where p.id = p_profile_id;
    insert into public.audit_events (
      actor_user_id, action, subject_type, subject_id, request_id, details
    ) values (
      v_user_id, 'creator_featured_accounts_updated', 'profile', p_profile_id,
      p_request_id,
      pg_catalog.jsonb_build_object('account_count', pg_catalog.cardinality(v_ids),
        'revision', v_result_revision)
    );
  end if;

  insert into cosign_private.creator_featured_account_requests (
    profile_id, actor_user_id, request_id, payload, result_revision
  ) values (p_profile_id, v_user_id, p_request_id, v_payload, v_result_revision);
  return v_result_revision;
end;
$$;
revoke all on function public.set_my_creator_featured_accounts(uuid, bigint, uuid, uuid[])
  from public, anon;
grant execute on function public.set_my_creator_featured_accounts(uuid, bigint, uuid, uuid[])
  to authenticated;

create function public.list_public_creator_featured_accounts(p_handle text)
returns table (
  platform public.cosign_social_platform,
  display_handle text
)
language sql stable security definer set search_path = ''
as $$
  select c.platform, c.display_handle
  from public.profiles p
  join public.creator_accounts account on account.profile_id = p.id
  join public.creator_featured_social_accounts featured
    on featured.creator_user_id = account.user_id
  join public.creator_social_connections c
    on c.id = featured.connection_id
      and c.creator_user_id = featured.creator_user_id
  where p.handle = p_handle and p.kind = 'creator'
    and p.published_at is not null
    and c.ownership_verified_at is not null
    and c.state in ('connected', 'sync_pending', 'healthy', 'permission_limited')
  order by c.platform, c.display_handle;
$$;
revoke all on function public.list_public_creator_featured_accounts(text)
  from public;
grant execute on function public.list_public_creator_featured_accounts(text)
  to anon, authenticated;
comment on function public.list_public_creator_featured_accounts(text) is
  'Lists only the currently verified accounts explicitly featured on a published Creator profile.';
