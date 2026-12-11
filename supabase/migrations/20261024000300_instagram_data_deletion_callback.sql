-- Meta Instagram data-deletion callback and privacy-safe completion status.
-- Deletes only provider-derived Instagram identity/credentials. Historical
-- application references keep a stripped connection tombstone so campaign
-- records and their approved retention remain intact.

create table cosign_private.instagram_data_deletion_requests (
  callback_hash text primary key check (callback_hash ~ '^[0-9a-f]{64}$'),
  confirmation_code_hash text not null unique
    check (confirmation_code_hash ~ '^[0-9a-f]{64}$'),
  status text not null default 'processing'
    check (status in ('processing', 'completed')),
  requested_at timestamptz not null default now(),
  completed_at timestamptz,
  constraint instagram_data_deletion_completion_order check (
    (status = 'completed') = (completed_at is not null)
  )
);
alter table cosign_private.instagram_data_deletion_requests enable row level security;
revoke all on cosign_private.instagram_data_deletion_requests
  from public, anon, authenticated, service_role;

create or replace function public.complete_instagram_data_deletion(
  p_callback_hash text,
  p_confirmation_code_hash text,
  p_app_scoped_user_id text
)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_inserted integer;
  v_existing_code_hash text;
  v_status text;
  v_connection_id uuid;
  v_creator_user_id uuid;
  v_now timestamptz := pg_catalog.clock_timestamp();
begin
  if coalesce(auth.jwt() ->> 'role', '') <> 'service_role' then
    raise exception 'instagram_service_role_required' using errcode = '42501';
  end if;
  if p_callback_hash is null or p_callback_hash !~ '^[0-9a-f]{64}$'
      or p_confirmation_code_hash is null
      or p_confirmation_code_hash !~ '^[0-9a-f]{64}$'
      or p_app_scoped_user_id is null
      or p_app_scoped_user_id !~ '^[0-9]{1,32}$' then
    raise exception 'invalid_instagram_data_deletion' using errcode = '22023';
  end if;

  insert into cosign_private.instagram_data_deletion_requests (
    callback_hash, confirmation_code_hash
  ) values (p_callback_hash, p_confirmation_code_hash)
  on conflict (callback_hash) do nothing;
  get diagnostics v_inserted = row_count;
  if v_inserted = 0 then
    select request.confirmation_code_hash, request.status
      into v_existing_code_hash, v_status
      from cosign_private.instagram_data_deletion_requests request
      where request.callback_hash = p_callback_hash
      for update;
    if v_existing_code_hash is distinct from p_confirmation_code_hash then
      raise exception 'instagram_data_deletion_replay_mismatch'
        using errcode = '22023';
    end if;
    if v_status = 'completed' then
      return pg_catalog.jsonb_build_object('status', 'completed');
    end if;
  end if;

  -- Keep the internal connection row for historical campaign references, but
  -- clear the Meta identity, handle, verification timestamp and provider sync.
  -- Campaign/deal and other creator-owned records remain under their own policy.
  for v_connection_id, v_creator_user_id in
    select connection.id, connection.creator_user_id
      from cosign_private.instagram_connection_credentials credentials
      join public.creator_social_connections connection
        on connection.id = credentials.connection_id
          and connection.creator_user_id = credentials.creator_user_id
          and connection.platform = 'instagram'
      where credentials.app_scoped_user_id = p_app_scoped_user_id
      for update of credentials, connection
  loop
    delete from public.creator_featured_social_accounts featured
      where featured.connection_id = v_connection_id
        and featured.creator_user_id = v_creator_user_id;

    update public.creator_social_connections connection
      set provider_account_id = null,
          display_handle = null,
          provider_display_name = null,
          ownership_verified_at = null,
          last_synced_at = null,
          disconnected_at = coalesce(connection.disconnected_at, v_now),
          state = 'provider_unavailable'
      where connection.id = v_connection_id
        and connection.creator_user_id = v_creator_user_id;

    delete from cosign_private.instagram_connection_credentials credentials
      where credentials.connection_id = v_connection_id
        and credentials.creator_user_id = v_creator_user_id;

    -- Keep only a content-free operational audit entry. Do not retain the
    -- provider ID, handle, callback payload, confirmation code, or user ID.
    insert into public.audit_events (
      actor_user_id, action, subject_type, subject_id, details
    ) values (
      null, 'instagram_provider_data_deleted', 'social_connection', v_connection_id,
      pg_catalog.jsonb_build_object('platform', 'instagram')
    );
  end loop;

  update cosign_private.instagram_data_deletion_requests request
    set status = 'completed', completed_at = v_now
    where request.callback_hash = p_callback_hash;
  return pg_catalog.jsonb_build_object('status', 'completed');
end;
$$;
revoke all on function public.complete_instagram_data_deletion(text, text, text)
  from public, anon, authenticated;
grant execute on function public.complete_instagram_data_deletion(text, text, text)
  to service_role;

create or replace function public.get_instagram_data_deletion_status(
  p_confirmation_code_hash text
)
returns text
language plpgsql stable security definer set search_path = ''
as $$
declare
  v_status text;
begin
  if coalesce(auth.jwt() ->> 'role', '') <> 'service_role' then
    raise exception 'instagram_service_role_required' using errcode = '42501';
  end if;
  if p_confirmation_code_hash is null
      or p_confirmation_code_hash !~ '^[0-9a-f]{64}$' then
    raise exception 'invalid_instagram_data_deletion_status' using errcode = '22023';
  end if;
  select request.status into v_status
    from cosign_private.instagram_data_deletion_requests request
    where request.confirmation_code_hash = p_confirmation_code_hash;
  return v_status;
end;
$$;
revoke all on function public.get_instagram_data_deletion_status(text)
  from public, anon, authenticated;
grant execute on function public.get_instagram_data_deletion_status(text)
  to service_role;

comment on function public.complete_instagram_data_deletion(text, text, text) is
  'Processes Meta Instagram data deletion for the verified app-scoped account; preserves Cosign campaign history and account identity.';
comment on function public.get_instagram_data_deletion_status(text) is
  'Returns only the completion status for an opaque Meta data-deletion confirmation code.';
