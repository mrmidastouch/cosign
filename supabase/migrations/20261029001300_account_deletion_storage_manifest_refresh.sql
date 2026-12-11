-- The owner may keep using Cosign during the 30-day cancellation window.
-- Capture any new account-owned media at the first due worker claim, and
-- serialize uploads against that claim so a file cannot slip between the
-- final manifest scan and the account entering irreversible processing.

create function cosign_private.refresh_account_deletion_storage_manifest()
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
    and object.bucket_id in (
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
  on conflict (request_id, bucket_id, object_name) do nothing;

  return new;
end;
$$;
revoke all on function cosign_private.refresh_account_deletion_storage_manifest()
  from public, anon, authenticated, service_role;

create trigger account_deletion_refresh_storage_manifest
  after update of status, erasure_phase
  on cosign_private.account_deletion_requests
  for each row
  when (new.status = 'processing' and new.erasure_phase = 'storage')
  execute function cosign_private.refresh_account_deletion_storage_manifest();

create function cosign_private.guard_storage_writes_during_account_erasure()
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

  -- The share lock makes the upload and worker claim mutually ordered. If the
  -- upload wins, the worker skips this request and the next claim sees the
  -- committed object. If the worker wins, new writes are rejected once it has
  -- refreshed the manifest and moved the request to processing.
  select request.status into v_request_status
  from cosign_private.account_deletion_requests request
  where request.owner_user_id::text = v_owner_user_id
    and request.status in ('confirmed_pending_review', 'scheduled', 'processing')
  order by request.requested_at desc, request.request_id desc
  limit 1
  for share;

  if v_request_status = 'processing' then
    raise exception 'account_deletion_processing' using errcode = '55000';
  end if;

  return new;
end;
$$;
revoke all on function cosign_private.guard_storage_writes_during_account_erasure()
  from public, anon, authenticated, service_role;

create trigger guard_storage_writes_during_account_erasure
  before insert or update of bucket_id, name, owner_id
  on storage.objects
  for each row
  execute function cosign_private.guard_storage_writes_during_account_erasure();

