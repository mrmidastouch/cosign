-- Private profile-media buckets and a verified upload-to-profile handshake.
-- Forward intent: allow each identity owner to upload small immutable images,
-- then register only an object Storage says belongs to that same auth user.
-- Backfill: none; the connected project currently has no Storage buckets.
-- RLS: owner uploads/reads their own media; published avatar/logo objects are
-- readable by anyone through authenticated Storage reads or signed URLs.
-- Indexes: Storage's object key; request lookup on profile_media_records.
-- Repair: keep uploaded objects and records; correct with a forward migration.
-- Test: profile_media_storage.sql covers owner/outsider upload and registration.

insert into storage.buckets (
  id, name, public, file_size_limit, allowed_mime_types
) values
  ('public-profile-media', 'public-profile-media', false, 5242880,
    array['image/jpeg', 'image/png', 'image/webp']::text[]),
  ('brand-public-media', 'brand-public-media', false, 5242880,
    array['image/jpeg', 'image/png', 'image/webp']::text[]);

-- Storage.object.name is relative to the bucket. Client draft paths and
-- profile_media_records.storage_path include "bucket/" before that name.
create policy cosign_creator_profile_media_insert
  on storage.objects for insert to authenticated
  with check (
    bucket_id = 'public-profile-media'
    and owner_id = (select auth.uid()::text)
    and name ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}[.](jpg|jpeg|png|webp)$'
    and exists (
      select 1 from public.creator_accounts a
      where a.user_id = (select auth.uid())
        and a.profile_id::text = pg_catalog.split_part(name, '/', 1)
    )
  );
create policy cosign_brand_profile_media_insert
  on storage.objects for insert to authenticated
  with check (
    bucket_id = 'brand-public-media'
    and owner_id = (select auth.uid()::text)
    and name ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}[.](jpg|jpeg|png|webp)$'
    and exists (
      select 1 from public.brand_workspaces w
      join public.brand_memberships m on m.workspace_id = w.id
      where w.profile_id::text = pg_catalog.split_part(name, '/', 1)
        and w.created_by_user_id = (select auth.uid())
        and m.user_id = (select auth.uid())
        and m.role = 'owner' and m.revoked_at is null
    )
  );

-- SELECT is also needed for upload RETURNING and for owner draft previews.
create policy cosign_creator_profile_media_owner_read
  on storage.objects for select to authenticated
  using (
    bucket_id = 'public-profile-media'
    and owner_id = (select auth.uid()::text)
    and exists (
      select 1 from public.creator_accounts a
      where a.user_id = (select auth.uid())
        and a.profile_id::text = pg_catalog.split_part(name, '/', 1)
    )
  );
create policy cosign_brand_profile_media_owner_read
  on storage.objects for select to authenticated
  using (
    bucket_id = 'brand-public-media'
    and owner_id = (select auth.uid()::text)
    and exists (
      select 1 from public.brand_workspaces w
      join public.brand_memberships m on m.workspace_id = w.id
      where w.profile_id::text = pg_catalog.split_part(name, '/', 1)
        and w.created_by_user_id = (select auth.uid())
        and m.user_id = (select auth.uid())
        and m.role = 'owner' and m.revoked_at is null
    )
  );

-- A private bucket remains private before publication. Once a profile uses
-- the object as its published avatar/logo, anonymous signed reads are allowed.
create policy cosign_published_profile_media_read
  on storage.objects for select to anon, authenticated
  using (
    bucket_id in ('public-profile-media', 'brand-public-media')
    and exists (
      select 1 from public.profiles p
      where p.published_at is not null
        and p.avatar_path = bucket_id || '/' || name
        and ((p.kind = 'creator' and bucket_id = 'public-profile-media')
          or (p.kind = 'brand' and bucket_id = 'brand-public-media'))
    )
  );

alter table public.profile_media_records
  add column registration_request_id uuid;
create unique index profile_media_records_request_idx
  on public.profile_media_records (owner_user_id, registration_request_id)
  where registration_request_id is not null;

create function public.register_profile_media(
  p_profile_id uuid,
  p_bucket_id text,
  p_object_name text,
  p_request_id uuid
)
returns text
language plpgsql security definer set search_path = ''
as $$
declare
  v_actor uuid := auth.uid();
  v_kind public.cosign_profile_kind;
  v_path text;
  v_prior public.profile_media_records%rowtype;
begin
  if v_actor is null then
    raise exception 'authentication_required' using errcode = '28000';
  end if;
  if p_profile_id is null or p_request_id is null or p_bucket_id is null
      or p_bucket_id not in ('public-profile-media', 'brand-public-media')
      or p_object_name is null
      or p_object_name !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}[.](jpg|jpeg|png|webp)$'
      or pg_catalog.split_part(p_object_name, '/', 1) <> p_profile_id::text then
    raise exception 'invalid_profile_media_request' using errcode = '22023';
  end if;
  v_path := p_bucket_id || '/' || p_object_name;

  -- The profile row serializes concurrent retries for this identity.
  select p.kind into v_kind from public.profiles p
    where p.id = p_profile_id and p.owner_user_id = v_actor for update;
  if not found then
    raise exception 'profile_media_owner_required' using errcode = '42501';
  end if;
  if (v_kind = 'creator' and p_bucket_id <> 'public-profile-media')
      or (v_kind = 'brand' and p_bucket_id <> 'brand-public-media') then
    raise exception 'profile_media_role_mismatch' using errcode = '22023';
  end if;
  if v_kind = 'creator' and not exists (
      select 1 from public.creator_accounts a
      where a.profile_id = p_profile_id and a.user_id = v_actor
    ) then
    raise exception 'creator_account_unavailable' using errcode = '42501';
  end if;
  if v_kind = 'brand' and not exists (
      select 1 from public.brand_workspaces w
      join public.brand_memberships m on m.workspace_id = w.id
      where w.profile_id = p_profile_id and w.created_by_user_id = v_actor
        and m.user_id = v_actor and m.role = 'owner' and m.revoked_at is null
    ) then
    raise exception 'brand_owner_membership_required' using errcode = '42501';
  end if;

  select * into v_prior from public.profile_media_records m
    where m.owner_user_id = v_actor
      and m.registration_request_id = p_request_id;
  if found then
    if v_prior.profile_id = p_profile_id and v_prior.storage_path = v_path then
      return v_path;
    end if;
    raise exception 'profile_media_request_conflict' using errcode = '23505';
  end if;
  if exists (
    select 1 from public.profile_media_records m
    where m.profile_id = p_profile_id and m.storage_path = v_path
  ) then
    raise exception 'profile_media_already_registered' using errcode = '23505';
  end if;

  if not exists (
    select 1 from storage.objects o
    where o.bucket_id = p_bucket_id and o.name = p_object_name
      and o.owner_id = v_actor::text
  ) then
    raise exception 'profile_media_object_unavailable' using errcode = '42501';
  end if;
  insert into public.profile_media_records (
    profile_id, profile_kind, owner_user_id, bucket_id, storage_path,
    verified_at, registration_request_id
  ) values (
    p_profile_id, v_kind, v_actor, p_bucket_id, v_path, now(), p_request_id
  );
  insert into public.audit_events (
    actor_user_id, action, subject_type, subject_id, request_id, details
  ) values (
    v_actor, 'profile_media_registered', 'profile', p_profile_id, p_request_id,
    pg_catalog.jsonb_build_object('bucket_id', p_bucket_id,
      'object_name', p_object_name)
  );
  return v_path;
end;
$$;
revoke all on function public.register_profile_media(uuid, text, text, uuid)
  from public, anon;
grant execute on function public.register_profile_media(uuid, text, text, uuid)
  to authenticated;
