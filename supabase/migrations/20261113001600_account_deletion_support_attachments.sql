-- Include requester-owned private support screenshots in the account-erasure
-- manifest. Uploads are serialized against deletion confirmation and rejected
-- while a deletion request is active. All erasure switches remain unchanged.

begin;

alter table cosign_private.account_deletion_storage_manifest
  drop constraint account_deletion_storage_manifest_bucket_id_check,
  add constraint account_deletion_storage_manifest_bucket_id_check
    check (bucket_id in (
      'public-profile-media', 'brand-public-media', 'campaign-shop-media',
      'private-support-attachments'
    ));

create or replace function cosign_private.capture_account_deletion_support_attachments()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if old.status <> 'requested' or new.status <> 'confirmed_pending_review' then
    return new;
  end if;

  insert into cosign_private.account_deletion_storage_manifest (
    request_id, owner_user_id, bucket_id, object_name
  )
  select new.request_id, new.owner_user_id, object.bucket_id, object.name
  from storage.objects object
  join cosign_private.support_ticket_attachments attachment
    on attachment.bucket_id = object.bucket_id
    and attachment.object_name = object.name
    and attachment.requester_user_id = new.owner_user_id
  where object.owner_id = new.owner_user_id::text
    and object.bucket_id = 'private-support-attachments'
    and object.name ~* '^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}/[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}[.]jpg$'
  on conflict (request_id, bucket_id, object_name) do nothing;

  return new;
end;
$$;
revoke all on function cosign_private.capture_account_deletion_support_attachments()
  from public, anon, authenticated, service_role;

create trigger account_deletion_capture_support_attachments
  after update of status on cosign_private.account_deletion_requests
  for each row
  when (old.status = 'requested' and new.status = 'confirmed_pending_review')
  execute function cosign_private.capture_account_deletion_support_attachments();

-- Catch any object committed before confirmation obtained its row lock. This
-- runs before a due request starts deleting Storage objects.
create or replace function cosign_private.refresh_account_deletion_storage_manifest()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_owner_user_id uuid;
begin
  if new.status <> 'processing' or new.erasure_phase <> 'storage' then
    return new;
  end if;

  v_owner_user_id := coalesce(new.erasure_subject_user_id, new.owner_user_id);
  if v_owner_user_id is null then
    return new;
  end if;

  insert into cosign_private.account_deletion_storage_manifest (
    request_id, owner_user_id, bucket_id, object_name
  )
  select new.request_id, v_owner_user_id, object.bucket_id, object.name
  from storage.objects object
  where object.owner_id = v_owner_user_id::text
    and (
      (
        object.bucket_id in (
          'public-profile-media', 'brand-public-media', 'campaign-shop-media'
        )
        and not exists (
          select 1 from public.profile_media_records media
          where media.bucket_id = object.bucket_id
            and media.storage_path = object.bucket_id || '/' || object.name
            and media.owner_user_id <> v_owner_user_id
        )
        and not exists (
          select 1 from public.campaign_shop_media_records media
          where media.bucket_id = object.bucket_id
            and media.storage_path = object.bucket_id || '/' || object.name
        )
      )
      or (
        object.bucket_id = 'private-support-attachments'
        and object.name ~* '^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}/[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}[.]jpg$'
        and exists (
          select 1 from cosign_private.support_ticket_attachments attachment
          where attachment.bucket_id = object.bucket_id
            and attachment.object_name = object.name
            and attachment.requester_user_id = v_owner_user_id
        )
      )
    )
  on conflict (request_id, bucket_id, object_name) do nothing;

  return new;
end;
$$;
revoke all on function cosign_private.refresh_account_deletion_storage_manifest()
  from public, anon, authenticated, service_role;

-- Do not let a pre-confirmation signed upload finish after the deletion
-- snapshot. The row share lock serializes Storage writes with confirmation.
create or replace function cosign_private.can_upload_support_attachment(p_name text)
returns boolean
language sql stable security definer set search_path = ''
as $$
  select auth.uid() is not null
    and cosign_private.support_attachments_enabled()
    and not exists (
      select 1 from cosign_private.account_deletion_requests request
      where request.owner_user_id = auth.uid()
        and request.status in (
          'requested', 'confirmed_pending_review', 'scheduled', 'processing'
        )
    )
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

create or replace function cosign_private.guard_storage_writes_during_account_erasure()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_owner_user_id text := coalesce(nullif(new.owner_id, ''), auth.uid()::text);
  v_request_status text;
begin
  if v_owner_user_id is null then
    return new;
  end if;

  select request.status into v_request_status
  from cosign_private.account_deletion_requests request
  where request.owner_user_id::text = v_owner_user_id
    and request.status in (
      'requested', 'confirmed_pending_review', 'scheduled', 'processing'
    )
  order by request.requested_at desc, request.request_id desc
  limit 1
  for share;

  if v_request_status = 'processing' then
    raise exception 'account_deletion_processing' using errcode = '55000';
  end if;
  if new.bucket_id = 'private-support-attachments'
      and v_request_status in (
        'requested', 'confirmed_pending_review', 'scheduled', 'processing'
      ) then
    raise exception 'support_attachment_account_deletion_active'
      using errcode = '55000';
  end if;

  return new;
end;
$$;
revoke all on function cosign_private.guard_storage_writes_during_account_erasure()
  from public, anon, authenticated, service_role;

commit;
