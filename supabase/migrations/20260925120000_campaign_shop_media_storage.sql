-- Verified, owner-scoped product images for TikTok Shop campaign drafts.
-- Forward intent: Shop gallery paths must name real Storage objects owned by
-- the active Brand owner before a draft version can reference them.
-- Backfill: none. Existing Shop image rows remain historical; a future publish
-- transition must reject any image without a matching media record.
-- RLS: private bucket; active owners upload/read; anonymous reads are limited
-- to images referenced by a published public Shop version and published Brand.
-- Indexes: request-id retry key and published-image path lookup.
-- Repair: forward migration; retain registered objects and version history.
-- Test: campaign_shop_media_storage.sql covers ownership, retries, draft-save
-- checks, revocation, and anonymous visibility.

insert into storage.buckets (
  id, name, public, file_size_limit, allowed_mime_types
) values (
  'campaign-shop-media', 'campaign-shop-media', false, 5242880,
  array['image/jpeg', 'image/png', 'image/webp']::text[]
);

create table public.campaign_shop_media_records (
  campaign_id uuid not null references public.campaigns (id) on delete restrict,
  owner_user_id uuid not null references auth.users (id) on delete restrict,
  bucket_id text not null default 'campaign-shop-media'
    check (bucket_id = 'campaign-shop-media'),
  storage_path text not null,
  registration_request_id uuid not null,
  verified_at timestamptz not null default now(),
  primary key (campaign_id, storage_path),
  unique (owner_user_id, registration_request_id),
  constraint campaign_shop_media_path check (
    storage_path like bucket_id || '/' || campaign_id::text || '/_%'
  )
);
alter table public.campaign_shop_media_records enable row level security;
revoke all on public.campaign_shop_media_records
  from public, anon, authenticated;

create index campaign_shop_images_storage_path_idx
  on public.campaign_shop_images (storage_path, campaign_id, version);

-- Keep the owner/member lookup inside one constrained server-side Boolean.
-- The caller can only test its own JWT actor; no membership rows are exposed.
create function cosign_private.can_access_shop_media(
  p_name text, p_require_editable boolean
)
returns boolean
language sql stable security definer set search_path = ''
as $$
  select auth.uid() is not null and exists (
    select 1 from public.campaigns c
    join public.brand_memberships m on m.workspace_id = c.brand_workspace_id
    where c.id::text = pg_catalog.split_part(p_name, '/', 1)
      and c.kind = 'tiktok_shop'
      and (not p_require_editable
        or c.state in ('draft', 'published', 'paused'))
      and m.user_id = auth.uid()
      and m.role = 'owner' and m.revoked_at is null
  );
$$;
revoke all on function cosign_private.can_access_shop_media(text, boolean)
  from public, anon, authenticated;
grant execute on function cosign_private.can_access_shop_media(text, boolean)
  to authenticated;

create policy cosign_shop_media_owner_insert
  on storage.objects for insert to authenticated
  with check (
    bucket_id = 'campaign-shop-media'
    and owner_id = (select auth.uid()::text)
    and name ~* '^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}/[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}[.](jpg|jpeg|png|webp)$'
    and cosign_private.can_access_shop_media(name, true)
  );

-- Storage upload RETURNING and owner previews require SELECT.
create policy cosign_shop_media_owner_read
  on storage.objects for select to authenticated
  using (
    bucket_id = 'campaign-shop-media'
    and owner_id = (select auth.uid()::text)
    and cosign_private.can_access_shop_media(name, false)
  );

-- The Brand workspace mapping is private. Return only a Boolean from a
-- constrained definer helper instead of granting anonymous table access.
create function cosign_private.can_read_published_shop_media(
  p_bucket_id text, p_name text
)
returns boolean
language sql stable security definer set search_path = ''
as $$
  select p_bucket_id = 'campaign-shop-media' and exists (
    select 1 from public.campaign_shop_images image
    join public.campaign_shop_media_records media
      on media.campaign_id = image.campaign_id
        and media.storage_path = image.storage_path
    join public.campaigns c on c.id = image.campaign_id
      and c.published_version = image.version
    join public.brand_workspaces w on w.id = c.brand_workspace_id
    join public.profiles brand on brand.id = w.profile_id
    where image.storage_path = p_bucket_id || '/' || p_name
      and c.kind = 'tiktok_shop' and c.visibility = 'public'
      and c.state = 'published' and c.published_at is not null
      and brand.kind = 'brand' and brand.published_at is not null
  );
$$;
revoke all on function cosign_private.can_read_published_shop_media(text, text)
  from public, anon, authenticated;
grant execute on function cosign_private.can_read_published_shop_media(text, text)
  to anon, authenticated;

create policy cosign_shop_media_published_read
  on storage.objects for select to anon, authenticated
  using (cosign_private.can_read_published_shop_media(bucket_id, name));

create function public.register_shop_campaign_media(
  p_campaign_id uuid,
  p_object_name text,
  p_request_id uuid
)
returns text
language plpgsql security definer set search_path = ''
as $$
declare
  v_actor uuid := auth.uid();
  v_campaign public.campaigns%rowtype;
  v_path text;
  v_prior public.campaign_shop_media_records%rowtype;
begin
  if v_actor is null then
    raise exception 'authentication_required' using errcode = '28000';
  end if;
  if p_campaign_id is null or p_request_id is null or p_object_name is null
      or p_object_name !~* '^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}/[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}[.](jpg|jpeg|png|webp)$'
      or pg_catalog.split_part(p_object_name, '/', 1) <> p_campaign_id::text then
    raise exception 'invalid_shop_media_request' using errcode = '22023';
  end if;
  v_path := 'campaign-shop-media/' || p_object_name;

  select * into v_campaign from public.campaigns c
    where c.id = p_campaign_id for update;
  if v_campaign.id is null or v_campaign.kind <> 'tiktok_shop'
      or v_campaign.state not in ('draft', 'published', 'paused') then
    raise exception 'shop_campaign_unavailable' using errcode = '42501';
  end if;
  if not exists (
    select 1 from public.brand_memberships m
    where m.workspace_id = v_campaign.brand_workspace_id
      and m.user_id = v_actor and m.role = 'owner' and m.revoked_at is null
  ) then
    raise exception 'campaign_workspace_forbidden' using errcode = '42501';
  end if;

  select * into v_prior from public.campaign_shop_media_records r
    where r.owner_user_id = v_actor
      and r.registration_request_id = p_request_id;
  if found then
    if v_prior.campaign_id = p_campaign_id and v_prior.storage_path = v_path then
      return v_path;
    end if;
    raise exception 'shop_media_request_conflict' using errcode = '23505';
  end if;
  if exists (
    select 1 from public.campaign_shop_media_records r
    where r.campaign_id = p_campaign_id and r.storage_path = v_path
  ) then
    raise exception 'shop_media_already_registered' using errcode = '23505';
  end if;
  if not exists (
    select 1 from storage.objects o
    where o.bucket_id = 'campaign-shop-media'
      and o.name = p_object_name and o.owner_id = v_actor::text
      and o.metadata->>'mimetype' in (
        'image/jpeg', 'image/png', 'image/webp'
      )
  ) then
    raise exception 'shop_media_object_unavailable' using errcode = '42501';
  end if;

  insert into public.campaign_shop_media_records (
    campaign_id, owner_user_id, storage_path, registration_request_id
  ) values (p_campaign_id, v_actor, v_path, p_request_id);
  insert into public.audit_events (
    actor_user_id, action, subject_type, subject_id, request_id, details
  ) values (
    v_actor, 'shop_media_registered', 'campaign', p_campaign_id,
    p_request_id, pg_catalog.jsonb_build_object('object_name', p_object_name)
  );
  return v_path;
end;
$$;
revoke all on function public.register_shop_campaign_media(uuid, text, uuid)
  from public, anon;
grant execute on function public.register_shop_campaign_media(uuid, text, uuid)
  to authenticated;

create function cosign_private.require_registered_shop_media()
returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  if not exists (
    select 1 from public.campaign_shop_media_records r
    where r.campaign_id = new.campaign_id
      and r.storage_path = new.storage_path
  ) then
    raise exception 'unregistered_shop_product_image' using errcode = '42501';
  end if;
  return new;
end;
$$;
revoke all on function cosign_private.require_registered_shop_media()
  from public, anon, authenticated;
create trigger campaign_shop_images_registered
  before insert or update of storage_path on public.campaign_shop_images
  for each row execute function cosign_private.require_registered_shop_media();
