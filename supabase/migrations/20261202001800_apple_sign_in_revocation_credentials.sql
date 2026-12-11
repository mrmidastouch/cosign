begin;

create table cosign_private.apple_sign_in_revocation_credentials (
  owner_user_id uuid primary key references auth.users(id) on delete cascade,
  apple_subject text not null check (
    pg_catalog.octet_length(apple_subject) between 1 and 512
      and apple_subject collate "C" ~ '^[!-~]+$'
  ),
  credential_id uuid not null unique,
  encrypted_refresh_token text not null check (
    pg_catalog.octet_length(encrypted_refresh_token) between 43 and 6000
      and encrypted_refresh_token collate "C" ~ '^v1\.[A-Za-z0-9_-]{16}\.[A-Za-z0-9_-]+$'
  )
);
alter table cosign_private.apple_sign_in_revocation_credentials enable row level security;
revoke all on cosign_private.apple_sign_in_revocation_credentials
  from public, anon, authenticated, service_role;

create function public.store_apple_sign_in_revocation_credential(
  p_owner_user_id uuid,
  p_apple_subject text,
  p_credential_id uuid,
  p_encrypted_refresh_token text
)
returns boolean
language plpgsql security definer set search_path = ''
as $$
declare
  v_status text;
  v_subjects text[];
begin
  if auth.role() is distinct from 'service_role' then
    raise exception 'apple_revocation_service_required' using errcode = '42501';
  end if;
  if p_owner_user_id is null or p_apple_subject is null
      or p_credential_id is null or p_encrypted_refresh_token is null
      or pg_catalog.octet_length(p_apple_subject) not between 1 and 512
      or p_apple_subject collate "C" !~ '^[!-~]+$'
      or pg_catalog.octet_length(p_encrypted_refresh_token) not between 43 and 6000
      or p_encrypted_refresh_token collate "C" !~ '^v1\.[A-Za-z0-9_-]{16}\.[A-Za-z0-9_-]+$' then
    raise exception 'invalid_apple_revocation_credential' using errcode = '22023';
  end if;

  -- Creation uses this same account lock. Scheduling and claiming lock the
  -- request row, so a store either commits before that transition or sees it.
  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended(p_owner_user_id::text || ':account-deletion', 0)
  );
  perform 1 from auth.users account where account.id = p_owner_user_id for key share;
  if not found then
    raise exception 'apple_revocation_identity_unavailable' using errcode = '42501';
  end if;
  for v_status in
    select request.status from cosign_private.account_deletion_requests request
    where coalesce(request.erasure_subject_user_id, request.owner_user_id) = p_owner_user_id
      and request.status in ('requested', 'confirmed_pending_review', 'scheduled', 'processing')
    order by request.request_id
    for update
  loop
    if v_status in ('scheduled', 'processing') then
      raise exception 'apple_revocation_account_deletion_in_progress' using errcode = '55000';
    end if;
  end loop;

  select pg_catalog.array_agg(linked.provider_id) into v_subjects
  from (
    select identity.provider_id from auth.identities identity
    where identity.user_id = p_owner_user_id and identity.provider = 'apple'
    order by identity.provider_id
    for share
  ) linked;
  if v_subjects is distinct from array[p_apple_subject] then
    raise exception 'apple_revocation_identity_unavailable' using errcode = '42501';
  end if;

  insert into cosign_private.apple_sign_in_revocation_credentials as credential
    (owner_user_id, apple_subject, credential_id, encrypted_refresh_token)
  values (p_owner_user_id, p_apple_subject, p_credential_id, p_encrypted_refresh_token)
  on conflict (owner_user_id) do update set
    apple_subject = excluded.apple_subject,
    credential_id = excluded.credential_id,
    encrypted_refresh_token = excluded.encrypted_refresh_token
  where credential.credential_id is distinct from excluded.credential_id;
  if found then return true; end if;

  return exists (
    select 1 from cosign_private.apple_sign_in_revocation_credentials credential
    where credential.owner_user_id = p_owner_user_id
      and credential.credential_id = p_credential_id
      and credential.apple_subject = p_apple_subject
      and credential.encrypted_refresh_token = p_encrypted_refresh_token
  );
end;
$$;

create function cosign_private.lock_claimed_account_deletion_apple_revocation(
  p_request_id uuid, p_lease_token uuid, p_owner_user_id uuid
)
returns void
language plpgsql security definer set search_path = ''
as $$
declare
  v_request cosign_private.account_deletion_requests%rowtype;
  v_now timestamptz;
begin
  if auth.role() is distinct from 'service_role' then
    raise exception 'account_deletion_worker_required' using errcode = '42501';
  end if;
  if p_request_id is null or p_lease_token is null or p_owner_user_id is null then
    raise exception 'invalid_account_deletion_worker_request' using errcode = '22023';
  end if;

  perform cosign_private.lock_account_deletion_policy();
  if not exists (select 1 from cosign_private.active_account_deletion_cancellation_policy())
      or (cosign_private.account_deletion_policy_status() ->> 'policy_approved')::boolean is not true then
    raise exception 'account_deletion_policy_not_approved' using errcode = '55000';
  end if;

  select request.* into v_request from cosign_private.account_deletion_requests request
  where request.request_id = p_request_id for update;
  v_now := pg_catalog.clock_timestamp();
  if not found or v_request.status is distinct from 'processing'
      or v_request.erasure_phase not in ('storage', 'relational', 'auth')
      or coalesce(v_request.erasure_subject_user_id, v_request.owner_user_id) is distinct from p_owner_user_id
      or v_request.worker_lease_token is distinct from p_lease_token
      or v_request.worker_lease_until is null or v_request.worker_lease_until <= v_now
      or v_request.cancellation_deadline_at is null or v_request.cancellation_deadline_at > v_now then
    raise exception 'account_deletion_worker_lease_lost' using errcode = '55000';
  end if;
end;
$$;

create function public.get_claimed_account_deletion_apple_revocation(
  p_request_id uuid, p_lease_token uuid, p_owner_user_id uuid
)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_credential jsonb;
begin
  perform cosign_private.lock_claimed_account_deletion_apple_revocation(
    p_request_id, p_lease_token, p_owner_user_id
  );
  select pg_catalog.jsonb_build_object(
    'credential_id', credential.credential_id,
    'apple_subject', credential.apple_subject,
    'encrypted_refresh_token', credential.encrypted_refresh_token
  ) into v_credential
  from cosign_private.apple_sign_in_revocation_credentials credential
  where credential.owner_user_id = p_owner_user_id;
  return v_credential;
end;
$$;

create function public.complete_claimed_account_deletion_apple_revocation(
  p_request_id uuid, p_lease_token uuid, p_owner_user_id uuid, p_credential_id uuid
)
returns boolean
language plpgsql security definer set search_path = ''
as $$
begin
  perform cosign_private.lock_claimed_account_deletion_apple_revocation(
    p_request_id, p_lease_token, p_owner_user_id
  );
  if p_credential_id is null then
    raise exception 'invalid_account_deletion_worker_request' using errcode = '22023';
  end if;
  delete from cosign_private.apple_sign_in_revocation_credentials credential
    where credential.owner_user_id = p_owner_user_id
      and credential.credential_id = p_credential_id;
  return found;
end;
$$;

revoke all on function cosign_private.lock_claimed_account_deletion_apple_revocation(uuid, uuid, uuid)
  from public, anon, authenticated, service_role;
revoke all on function public.store_apple_sign_in_revocation_credential(uuid, text, uuid, text),
  public.get_claimed_account_deletion_apple_revocation(uuid, uuid, uuid),
  public.complete_claimed_account_deletion_apple_revocation(uuid, uuid, uuid, uuid)
  from public, anon, authenticated, service_role;
grant execute on function public.store_apple_sign_in_revocation_credential(uuid, text, uuid, text),
  public.get_claimed_account_deletion_apple_revocation(uuid, uuid, uuid),
  public.complete_claimed_account_deletion_apple_revocation(uuid, uuid, uuid, uuid)
  to service_role;

create function cosign_private.require_account_deletion_apple_revocation(p_owner_user_id uuid)
returns void
language plpgsql security definer set search_path = ''
as $$
begin
  if exists (select 1 from cosign_private.apple_sign_in_revocation_credentials credential
      where credential.owner_user_id = p_owner_user_id) then
    raise exception 'account_deletion_apple_revocation_pending' using errcode = '55000';
  end if;
end;
$$;

create function cosign_private.guard_account_deletion_apple_revocation_phase()
returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  perform cosign_private.require_account_deletion_apple_revocation(
    coalesce(old.erasure_subject_user_id, old.owner_user_id)
  );
  return new;
end;
$$;
revoke all on function cosign_private.require_account_deletion_apple_revocation(uuid),
  cosign_private.guard_account_deletion_apple_revocation_phase()
  from public, anon, authenticated, service_role;

create trigger account_deletion_apple_revocation_phase_guard
before update of erasure_phase on cosign_private.account_deletion_requests
for each row when (new.erasure_phase in ('relational', 'auth', 'complete')
  and old.erasure_phase is distinct from new.erasure_phase)
execute function cosign_private.guard_account_deletion_apple_revocation_phase();

-- Guard old workers before they receive Storage paths or start relational
-- cleanup. The latter traverses Auth foreign keys and could otherwise remove
-- the pending credential before reaching its ordinary phase transition.
do $$
declare
  v_definition text;
  v_storage_anchor constant text := $anchor$  return query
  select manifest.bucket_id, manifest.object_name$anchor$;
  v_relational_anchor constant text := $anchor$  if v_request.erasure_phase = 'auth'$anchor$;
begin
  v_definition := pg_catalog.pg_get_functiondef(
    'public.list_account_deletion_storage_work(uuid,uuid,integer)'::regprocedure
  );
  if length(v_definition) - length(replace(v_definition, v_storage_anchor, '')) <> length(v_storage_anchor) then
    raise exception 'account_deletion_storage_apple_revocation_guard_anchor_missing';
  end if;
  execute replace(v_definition, v_storage_anchor, $guard$  perform cosign_private.require_account_deletion_apple_revocation((
    select coalesce(request.erasure_subject_user_id, request.owner_user_id)
    from cosign_private.account_deletion_requests request
    where request.request_id = p_request_id
  ));

$guard$ || v_storage_anchor);

  v_definition := pg_catalog.pg_get_functiondef(
    'public.prepare_account_deletion_relational_erasure(uuid,uuid,uuid)'::regprocedure
  );
  if length(v_definition) - length(replace(v_definition, v_relational_anchor, '')) <> length(v_relational_anchor) then
    raise exception 'account_deletion_relational_apple_revocation_guard_anchor_missing';
  end if;
  execute replace(v_definition, v_relational_anchor, $guard$  perform cosign_private.require_account_deletion_apple_revocation(
    coalesce(v_request.erasure_subject_user_id, v_request.owner_user_id)
  );

$guard$ || v_relational_anchor);
end;
$$;

comment on table cosign_private.apple_sign_in_revocation_credentials is
  'One encrypted Apple refresh credential per Auth owner, readable only through an approved erasure lease.';

commit;
