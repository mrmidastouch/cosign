-- Delete private support screenshots and abandoned upload intents after their
-- server-recorded expiry. The cleanup endpoint and policy remain default-off;
-- this migration does not choose a retention period or approve uploads.

begin;

create table cosign_private.support_attachment_cleanup_claims (
  attachment_id uuid primary key
    references cosign_private.support_ticket_attachments (id) on delete cascade,
  claim_token uuid not null,
  claimed_at timestamptz not null,
  lease_expires_at timestamptz not null,
  constraint support_attachment_cleanup_claim_lease
    check (lease_expires_at > claimed_at)
);
alter table cosign_private.support_attachment_cleanup_claims enable row level security;
revoke all on cosign_private.support_attachment_cleanup_claims
  from public, anon, authenticated, service_role;

create function cosign_private.support_attachment_is_expired(p_attachment_id uuid)
returns boolean
language sql stable security definer set search_path = ''
as $$
  select exists (
    select 1 from cosign_private.support_ticket_attachments attachment
    where attachment.id = p_attachment_id
      and attachment.bucket_id = 'private-support-attachments'
      and attachment.object_name ~* '^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}/[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}[.]jpg$'
      and (
        (attachment.registered_at is null
          and attachment.retention_expires_at is null
          and attachment.intent_expires_at <= pg_catalog.now())
        or (attachment.registered_at is not null
          and attachment.retention_expires_at is not null
          and attachment.retention_expires_at <= pg_catalog.now())
      )
  );
$$;
revoke all on function cosign_private.support_attachment_is_expired(uuid)
  from public, anon, authenticated, service_role;

create function public.claim_expired_support_ticket_attachments(
  p_limit integer,
  p_claim_token uuid
)
returns table (
  attachment_id uuid,
  bucket_id text,
  object_name text,
  expires_at timestamptz
)
language plpgsql security definer set search_path = ''
as $$
declare
  v_now timestamptz := pg_catalog.clock_timestamp();
begin
  if coalesce(auth.jwt() ->> 'role', '') <> 'service_role' then
    raise exception 'support_attachment_cleanup_worker_required' using errcode = '42501';
  end if;
  if p_limit is null or p_limit < 1 or p_limit > 50 or p_claim_token is null then
    raise exception 'invalid_support_attachment_cleanup_batch' using errcode = '22023';
  end if;

  return query
    with candidates as (
      select attachment.id, attachment.bucket_id, attachment.object_name,
        coalesce(attachment.retention_expires_at, attachment.intent_expires_at) as expires_at
      from cosign_private.support_ticket_attachments attachment
      where cosign_private.support_attachment_is_expired(attachment.id)
        and not exists (
          select 1 from cosign_private.support_attachment_cleanup_claims claim
          where claim.attachment_id = attachment.id
            and claim.lease_expires_at > v_now
        )
      order by coalesce(attachment.retention_expires_at, attachment.intent_expires_at),
        attachment.id
      for update of attachment skip locked
      limit p_limit
    ), claimed as (
      insert into cosign_private.support_attachment_cleanup_claims as claim (
        attachment_id, claim_token, claimed_at, lease_expires_at
      )
      select candidate.id, p_claim_token, v_now, v_now + interval '5 minutes'
      from candidates candidate
      on conflict (attachment_id) do update
        set claim_token = excluded.claim_token,
            claimed_at = excluded.claimed_at,
            lease_expires_at = excluded.lease_expires_at
        where claim.lease_expires_at <= v_now
      returning claim.attachment_id
    )
    select candidate.id, candidate.bucket_id, candidate.object_name, candidate.expires_at
    from candidates candidate
    join claimed on claimed.attachment_id = candidate.id;
end;
$$;
revoke all on function public.claim_expired_support_ticket_attachments(integer, uuid)
  from public, anon, authenticated;
grant execute on function public.claim_expired_support_ticket_attachments(integer, uuid)
  to service_role;

create function public.is_claimed_expired_support_ticket_attachment(
  p_attachment_id uuid,
  p_claim_token uuid
)
returns boolean
language sql stable security definer set search_path = ''
as $$
  select coalesce(auth.jwt() ->> 'role', '') = 'service_role'
    and p_attachment_id is not null
    and p_claim_token is not null
    and exists (
      select 1 from cosign_private.support_attachment_cleanup_claims claim
      where claim.attachment_id = p_attachment_id
        and claim.claim_token = p_claim_token
        and claim.lease_expires_at > pg_catalog.now()
    )
    and cosign_private.support_attachment_is_expired(p_attachment_id);
$$;
revoke all on function public.is_claimed_expired_support_ticket_attachment(uuid, uuid)
  from public, anon, authenticated;
grant execute on function public.is_claimed_expired_support_ticket_attachment(uuid, uuid)
  to service_role;

create function public.finish_expired_support_ticket_attachment(
  p_attachment_id uuid,
  p_claim_token uuid,
  p_removed boolean
)
returns boolean
language plpgsql security definer set search_path = ''
as $$
declare
  v_attachment cosign_private.support_ticket_attachments%rowtype;
  v_count integer;
begin
  if coalesce(auth.jwt() ->> 'role', '') <> 'service_role' then
    raise exception 'support_attachment_cleanup_worker_required' using errcode = '42501';
  end if;
  if p_attachment_id is null or p_claim_token is null or p_removed is null then
    raise exception 'invalid_support_attachment_cleanup_result' using errcode = '22023';
  end if;
  if p_removed then
    select attachment.* into v_attachment
    from cosign_private.support_ticket_attachments attachment
    join cosign_private.support_attachment_cleanup_claims claim
      on claim.attachment_id = attachment.id
    where attachment.id = p_attachment_id
      and claim.claim_token = p_claim_token
      and claim.lease_expires_at > pg_catalog.clock_timestamp()
      and cosign_private.support_attachment_is_expired(attachment.id)
    for update of attachment;
    if not found then
      return false;
    end if;
    delete from cosign_private.support_ticket_attachments attachment
      where attachment.id = p_attachment_id;
    insert into public.audit_events (
      actor_user_id, action, subject_type, subject_id, details
    ) values (
      null,
      case when v_attachment.registered_at is null
        then 'support_attachment_intent_expired'
        else 'support_attachment_retention_expired' end,
      'support_ticket', v_attachment.ticket_id,
      pg_catalog.jsonb_build_object('attachment_id', v_attachment.id)
    );
  else
    update cosign_private.support_attachment_cleanup_claims claim
      set claimed_at = pg_catalog.clock_timestamp(),
          lease_expires_at = pg_catalog.clock_timestamp() + interval '5 minutes'
      where claim.attachment_id = p_attachment_id
        and claim.claim_token = p_claim_token
        and claim.lease_expires_at > pg_catalog.clock_timestamp();
    get diagnostics v_count = row_count;
    return v_count = 1;
  end if;
  return true;
end;
$$;
revoke all on function public.finish_expired_support_ticket_attachment(uuid, uuid, boolean)
  from public, anon, authenticated;
grant execute on function public.finish_expired_support_ticket_attachment(uuid, uuid, boolean)
  to service_role;

comment on function public.claim_expired_support_ticket_attachments(integer, uuid) is
  'Claims only support screenshot objects whose server-stamped upload intent or approved retention period has expired.';

commit;
