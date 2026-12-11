-- Serialize receipt checks with their insert or update. Exact retries from
-- two tabs must return the same attachment and preserve its original expiry.

create or replace function public.create_support_ticket_attachment_intent(
  p_ticket_id uuid,
  p_request_id uuid,
  p_content_type text,
  p_expected_bytes integer,
  p_consent boolean
)
returns table (attachment_id uuid, bucket_id text, object_name text)
language plpgsql security definer set search_path = ''
as $$
declare
  v_actor uuid := auth.uid();
  v_attachment cosign_private.support_ticket_attachments%rowtype;
  v_ticket cosign_private.support_tickets%rowtype;
  v_name text;
begin
  if v_actor is null then
    raise exception 'support_attachment_auth_required' using errcode = '42501';
  end if;
  if not cosign_private.support_attachments_enabled() then
    raise exception 'support_attachment_unavailable' using errcode = '42501';
  end if;
  if p_ticket_id is null or p_request_id is null or p_content_type <> 'image/jpeg'
      or p_expected_bytes is null or p_expected_bytes not between 1 and 2097152
      or p_consent is distinct from true then
    raise exception 'invalid_support_attachment' using errcode = '22023';
  end if;
  select * into v_ticket from cosign_private.support_tickets ticket
    where ticket.id = p_ticket_id and ticket.requester_user_id = v_actor
      and ticket.status <> 'resolved'
    for update;
  if not found then
    raise exception 'support_attachment_unavailable' using errcode = '42501';
  end if;
  v_name := p_ticket_id::text || '/' || p_request_id::text || '.jpg';
  select * into v_attachment from cosign_private.support_ticket_attachments attachment
    where attachment.requester_user_id = v_actor and attachment.request_id = p_request_id;
  if found then
    if v_attachment.ticket_id <> p_ticket_id
        or v_attachment.content_type <> p_content_type
        or v_attachment.expected_bytes <> p_expected_bytes
        or v_attachment.object_name <> v_name then
      raise exception 'support_attachment_request_reused' using errcode = '22023';
    end if;
    if v_attachment.registered_at is null
        and v_attachment.intent_expires_at <= pg_catalog.now() then
      raise exception 'support_attachment_intent_expired' using errcode = '42501';
    end if;
    return query select v_attachment.id, v_attachment.bucket_id, v_attachment.object_name;
    return;
  end if;
  if exists (
    select 1 from cosign_private.support_ticket_attachments attachment
    where attachment.ticket_id = p_ticket_id
  ) then
    raise exception 'support_attachment_slot_in_use' using errcode = '23505';
  end if;
  insert into cosign_private.support_ticket_attachments (
    ticket_id, requester_user_id, request_id, object_name, content_type,
    expected_bytes, consented_at, intent_expires_at
  ) values (
    p_ticket_id, v_actor, p_request_id, v_name, p_content_type,
    p_expected_bytes, pg_catalog.now(), pg_catalog.now() + interval '30 minutes'
  ) returning * into v_attachment;
  insert into public.audit_events (
    actor_user_id, action, subject_type, subject_id, request_id, details
  ) values (
    v_actor, 'support_attachment_upload_authorized', 'support_ticket', p_ticket_id,
    p_request_id, pg_catalog.jsonb_build_object('content_type', p_content_type,
      'bytes', p_expected_bytes)
  );
  return query select v_attachment.id, v_attachment.bucket_id, v_attachment.object_name;
end;
$$;
create or replace function public.register_support_ticket_attachment(
  p_attachment_id uuid,
  p_request_id uuid
)
returns table (
  attachment_id uuid, bucket_id text, object_name text,
  content_type text, uploaded_at timestamptz
)
language plpgsql security definer set search_path = ''
as $$
declare
  v_actor uuid := auth.uid();
  v_attachment cosign_private.support_ticket_attachments%rowtype;
  v_retention_days integer;
begin
  if v_actor is null then
    raise exception 'support_attachment_auth_required' using errcode = '42501';
  end if;
  if not cosign_private.support_attachments_enabled() then
    raise exception 'support_attachment_unavailable' using errcode = '42501';
  end if;
  select * into v_attachment from cosign_private.support_ticket_attachments attachment
    where attachment.id = p_attachment_id and attachment.requester_user_id = v_actor
      and attachment.request_id = p_request_id
    for update;
  if not found then
    raise exception 'support_attachment_unavailable' using errcode = '42501';
  end if;
  if v_attachment.registered_at is not null then
    return query select v_attachment.id, v_attachment.bucket_id,
      v_attachment.object_name, v_attachment.content_type, v_attachment.registered_at;
    return;
  end if;
  if v_attachment.intent_expires_at <= pg_catalog.now() then
    raise exception 'support_attachment_intent_expired' using errcode = '42501';
  end if;
  if not exists (
    select 1 from storage.objects object_row
    where object_row.bucket_id = v_attachment.bucket_id
      and object_row.name = v_attachment.object_name
      and object_row.owner_id = v_actor::text
      and object_row.metadata->>'mimetype' = v_attachment.content_type
      and case when object_row.metadata->>'size' ~ '^[0-9]+$'
        then (object_row.metadata->>'size')::bigint = v_attachment.expected_bytes
        else false end
  ) then
    raise exception 'support_attachment_object_unavailable' using errcode = '42501';
  end if;
  select policy.retention_days into v_retention_days
    from cosign_private.support_attachment_policy policy where policy.singleton
      and policy.enabled and policy.cleanup_ready
      and policy.approved_by is not null and policy.approved_at is not null;
  if v_retention_days is null then
    raise exception 'support_attachment_unavailable' using errcode = '42501';
  end if;
  update cosign_private.support_ticket_attachments attachment
    set registered_at = pg_catalog.now(),
        retention_expires_at = pg_catalog.now() + pg_catalog.make_interval(days => v_retention_days)
    where attachment.id = p_attachment_id
    returning * into v_attachment;
  insert into public.audit_events (
    actor_user_id, action, subject_type, subject_id, request_id, details
  ) values (
    v_actor, 'support_attachment_registered', 'support_ticket', v_attachment.ticket_id,
    p_request_id, pg_catalog.jsonb_build_object('attachment_id', p_attachment_id)
  );
  return query select v_attachment.id, v_attachment.bucket_id,
    v_attachment.object_name, v_attachment.content_type, v_attachment.registered_at;
end;
$$;
