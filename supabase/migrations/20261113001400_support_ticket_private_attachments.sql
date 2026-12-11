-- Optional private screenshots for support tickets.
-- Uploads stay unavailable until retention and a deletion worker are approved
-- and configured. No cleanup period is inferred or seeded here.

insert into storage.buckets (
  id, name, public, file_size_limit, allowed_mime_types
) values (
  'private-support-attachments', 'private-support-attachments', false,
  2097152, array['image/jpeg']::text[]
);

create table cosign_private.support_attachment_policy (
  singleton boolean primary key default true check (singleton),
  enabled boolean not null default false,
  retention_days integer check (retention_days between 1 and 3650),
  cleanup_ready boolean not null default false,
  approved_by uuid references auth.users (id) on delete restrict,
  approved_at timestamptz,
  updated_at timestamptz not null default now(),
  check (not enabled or (
    retention_days is not null and cleanup_ready
    and approved_by is not null and approved_at is not null
  ))
);
insert into cosign_private.support_attachment_policy (singleton)
values (true);
alter table cosign_private.support_attachment_policy enable row level security;
revoke all on cosign_private.support_attachment_policy from public, anon, authenticated;

create table cosign_private.support_ticket_attachments (
  id uuid primary key default pg_catalog.gen_random_uuid(),
  ticket_id uuid not null references cosign_private.support_tickets (id) on delete cascade,
  requester_user_id uuid not null references auth.users (id) on delete cascade,
  request_id uuid not null,
  bucket_id text not null default 'private-support-attachments'
    check (bucket_id = 'private-support-attachments'),
  object_name text not null,
  content_type text not null check (content_type = 'image/jpeg'),
  expected_bytes integer not null check (expected_bytes between 1 and 2097152),
  consented_at timestamptz not null,
  intent_expires_at timestamptz not null,
  registered_at timestamptz,
  retention_expires_at timestamptz,
  created_at timestamptz not null default now(),
  unique (requester_user_id, request_id),
  unique (ticket_id),
  unique (bucket_id, object_name),
  check ((registered_at is null) = (retention_expires_at is null)),
  check (object_name = ticket_id::text || '/' || request_id::text || '.jpg')
);
create index support_ticket_attachments_ticket_idx
  on cosign_private.support_ticket_attachments (ticket_id, created_at, id)
  where registered_at is not null;
create index support_ticket_attachments_expiry_idx
  on cosign_private.support_ticket_attachments (retention_expires_at)
  where registered_at is not null;
alter table cosign_private.support_ticket_attachments enable row level security;
revoke all on cosign_private.support_ticket_attachments from public, anon, authenticated;

create function cosign_private.support_attachments_enabled()
returns boolean
language sql stable security definer set search_path = ''
as $$
  select coalesce((
    select policy.enabled and policy.retention_days is not null
      and policy.cleanup_ready and policy.approved_by is not null
      and policy.approved_at is not null
    from cosign_private.support_attachment_policy policy
    where policy.singleton
  ), false);
$$;
revoke all on function cosign_private.support_attachments_enabled()
  from public, anon, authenticated;
grant execute on function cosign_private.support_attachments_enabled()
  to authenticated;

create function cosign_private.can_upload_support_attachment(p_name text)
returns boolean
language sql stable security definer set search_path = ''
as $$
  select auth.uid() is not null
    and cosign_private.support_attachments_enabled()
    and exists (
      select 1 from cosign_private.support_ticket_attachments attachment
      join cosign_private.support_tickets ticket on ticket.id = attachment.ticket_id
      where attachment.requester_user_id = auth.uid()
        and attachment.bucket_id = 'private-support-attachments'
        and attachment.object_name = p_name
        and attachment.registered_at is null
        and attachment.intent_expires_at > pg_catalog.now()
        and ticket.requester_user_id = auth.uid()
        and ticket.status <> 'resolved'
    );
$$;
revoke all on function cosign_private.can_upload_support_attachment(text)
  from public, anon, authenticated;
grant execute on function cosign_private.can_upload_support_attachment(text)
  to authenticated;

create function cosign_private.can_read_support_attachment(p_name text)
returns boolean
language plpgsql stable security definer set search_path = ''
as $$
declare
  v_actor uuid := auth.uid();
begin
  if v_actor is null or not cosign_private.support_attachments_enabled() then
    return false;
  end if;
  if exists (
    select 1 from cosign_private.support_ticket_attachments attachment
    where attachment.object_name = p_name
      and attachment.requester_user_id = v_actor
      and attachment.registered_at is null
      and attachment.intent_expires_at > pg_catalog.now()
  ) then
    return true;
  end if;
  if exists (
    select 1 from cosign_private.support_ticket_attachments attachment
    where attachment.object_name = p_name
      and attachment.registered_at is not null
      and attachment.retention_expires_at > pg_catalog.now()
      and attachment.requester_user_id = v_actor
  ) then
    return true;
  end if;
  begin
    perform cosign_private.require_staff_capability('support_tickets:review');
    return exists (
      select 1
      from cosign_private.support_ticket_attachments attachment
      where attachment.object_name = p_name
        and attachment.registered_at is not null
        and attachment.retention_expires_at > pg_catalog.now()
        and (
          cosign_private.current_staff_can_manage_access()
          or cosign_private.staff_can_access_support_ticket(v_actor, attachment.ticket_id)
        )
    );
  exception when insufficient_privilege then
    return false;
  end;
end;
$$;
revoke all on function cosign_private.can_read_support_attachment(text)
  from public, anon, authenticated;
grant execute on function cosign_private.can_read_support_attachment(text)
  to authenticated;

create policy cosign_support_attachment_owner_upload
  on storage.objects for insert to authenticated
  with check (
    bucket_id = 'private-support-attachments'
    and owner_id = (select auth.uid()::text)
    and name ~* '^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}/[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}[.]jpg$'
    and cosign_private.can_upload_support_attachment(name)
  );
create policy cosign_support_attachment_private_read
  on storage.objects for select to authenticated
  using (
    bucket_id = 'private-support-attachments'
    and cosign_private.can_read_support_attachment(name)
  );

create function public.support_ticket_attachments_available()
returns boolean
language sql stable security definer set search_path = ''
as $$
  select auth.uid() is not null and cosign_private.support_attachments_enabled();
$$;
revoke all on function public.support_ticket_attachments_available()
  from public, anon, authenticated;
grant execute on function public.support_ticket_attachments_available()
  to authenticated;

create function public.create_support_ticket_attachment_intent(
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
      and ticket.status <> 'resolved';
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
revoke all on function public.create_support_ticket_attachment_intent(uuid, uuid, text, integer, boolean)
  from public, anon, authenticated;
grant execute on function public.create_support_ticket_attachment_intent(uuid, uuid, text, integer, boolean)
  to authenticated;

create function public.register_support_ticket_attachment(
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
      and attachment.request_id = p_request_id;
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
revoke all on function public.register_support_ticket_attachment(uuid, uuid)
  from public, anon, authenticated;
grant execute on function public.register_support_ticket_attachment(uuid, uuid)
  to authenticated;

create function public.list_support_ticket_attachments(p_ticket_id uuid)
returns table (
  attachment_id uuid, bucket_id text, object_name text,
  content_type text, byte_count integer, uploaded_at timestamptz
)
language plpgsql security definer set search_path = ''
as $$
declare
  v_actor uuid := auth.uid();
  v_is_requester boolean;
  v_count integer;
begin
  if v_actor is null then
    raise exception 'support_attachment_auth_required' using errcode = '42501';
  end if;
  if not cosign_private.support_attachments_enabled() then
    return;
  end if;
  select exists (
    select 1 from cosign_private.support_tickets ticket
    where ticket.id = p_ticket_id and ticket.requester_user_id = v_actor
  ) into v_is_requester;
  if not v_is_requester then
    perform cosign_private.require_staff_capability('support_tickets:review');
    if not exists (
      select 1 from cosign_private.support_tickets ticket
      where ticket.id = p_ticket_id
        and (cosign_private.current_staff_can_manage_access()
          or cosign_private.staff_can_access_support_ticket(v_actor, ticket.id))
    ) then
      raise exception 'support_ticket_unavailable' using errcode = '42501';
    end if;
  end if;
  return query
  select attachment.id, attachment.bucket_id, attachment.object_name,
    attachment.content_type, attachment.expected_bytes, attachment.registered_at
  from cosign_private.support_ticket_attachments attachment
  where attachment.ticket_id = p_ticket_id
    and attachment.registered_at is not null
    and attachment.retention_expires_at > pg_catalog.now()
  order by attachment.created_at, attachment.id;
  get diagnostics v_count = row_count;
  if v_count > 0 then
    insert into public.audit_events (
      actor_user_id, action, subject_type, subject_id, details
    ) values (
      v_actor, 'support_attachment_list_read', 'support_ticket', p_ticket_id,
      pg_catalog.jsonb_build_object('count', v_count)
    );
  end if;
end;
$$;
revoke all on function public.list_support_ticket_attachments(uuid)
  from public, anon, authenticated;
grant execute on function public.list_support_ticket_attachments(uuid)
  to authenticated;

comment on table cosign_private.support_attachment_policy is
  'No uploads until privacy retention is approved, an expunger is ready, and a trusted owner configures all fields.';
comment on table cosign_private.support_ticket_attachments is
  'Consent-backed private support screenshots; retention and access are server-enforced. Never expose public URLs.';
