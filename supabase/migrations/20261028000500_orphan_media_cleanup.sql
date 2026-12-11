-- Reclaim only unregistered Cosign media uploads after a conservative grace
-- period. Registered profile/work-sample and campaign media is never removed.
-- The cleanup worker is source-only and default-off; it is Staging/local only.
-- Backfill: none. Existing registered rows and legacy campaign image references
-- remain protected regardless of age.

begin;

create table cosign_private.orphan_media_cleanup_claims (
  bucket_id text not null check (bucket_id in (
    'public-profile-media', 'brand-public-media', 'campaign-shop-media'
  )),
  object_name text not null check (char_length(object_name) between 3 and 512),
  claim_token uuid not null,
  claimed_at timestamptz not null,
  lease_expires_at timestamptz not null,
  primary key (bucket_id, object_name),
  constraint orphan_media_cleanup_claim_lease check (lease_expires_at > claimed_at)
);
alter table cosign_private.orphan_media_cleanup_claims enable row level security;
revoke all on cosign_private.orphan_media_cleanup_claims
  from public, anon, authenticated, service_role;

create function cosign_private.is_stale_orphan_media_object(
  p_bucket_id text,
  p_object_name text
)
returns boolean
language sql stable security definer set search_path = ''
as $$
  select p_bucket_id in (
      'public-profile-media', 'brand-public-media', 'campaign-shop-media'
    )
    and p_object_name is not null
    and (
      (p_bucket_id in ('public-profile-media', 'brand-public-media')
        and p_object_name ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}[.](jpg|jpeg|png|webp)$')
      or (p_bucket_id = 'campaign-shop-media'
        and p_object_name ~* '^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}/[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}[.](jpg|jpeg|png|webp)$')
    )
    and exists (
      select 1 from storage.objects object_row
      where object_row.bucket_id = p_bucket_id
        and object_row.name = p_object_name
        and object_row.owner_id is not null
        and object_row.created_at < pg_catalog.now() - interval '90 days'
    )
    and not exists (
      select 1 from public.profile_media_records media
      where media.bucket_id = p_bucket_id
        and media.storage_path = p_bucket_id || '/' || p_object_name
    )
    and not exists (
      select 1 from public.profiles profile
      where pg_catalog.strpos(
        coalesce(profile.avatar_path, ''), p_bucket_id || '/' || p_object_name
      ) > 0
    )
    and not exists (
      select 1 from public.campaign_shop_media_records media
      where media.bucket_id = p_bucket_id
        and media.storage_path = p_bucket_id || '/' || p_object_name
    )
    and not exists (
      select 1 from public.campaign_shop_images image
      where pg_catalog.strpos(
        image.storage_path, p_bucket_id || '/' || p_object_name
      ) > 0
    )
    and not exists (
      select 1
      from public.creator_profile_details details
      cross join lateral pg_catalog.unnest(details.work_example_urls) as sample_url(value)
      where pg_catalog.strpos(
        sample_url.value, p_bucket_id || '/' || p_object_name
      ) > 0
    )
    and not exists (
      select 1 from public.campaign_examples example
      where pg_catalog.strpos(
        coalesce(example.reference_url, ''), p_bucket_id || '/' || p_object_name
      ) > 0
    );
$$;
revoke all on function cosign_private.is_stale_orphan_media_object(text, text)
  from public, anon, authenticated, service_role;

create function cosign_private.media_object_cleanup_claimed(
  p_bucket_id text,
  p_object_name text
)
returns boolean
language sql stable security definer set search_path = ''
as $$
  select exists (
    select 1 from cosign_private.orphan_media_cleanup_claims claim
    where claim.bucket_id = p_bucket_id
      and claim.object_name = p_object_name
      and claim.lease_expires_at > pg_catalog.now()
  );
$$;
revoke all on function cosign_private.media_object_cleanup_claimed(text, text)
  from public, anon, authenticated, service_role;
grant execute on function cosign_private.media_object_cleanup_claimed(text, text)
  to authenticated;

-- A cleanup claim and a media registration serialize on the Storage row. This
-- prevents the worker deleting an upload that is being attached to a profile
-- or campaign while it checks the references.
create function cosign_private.protect_media_registration_from_cleanup()
returns trigger
language plpgsql security definer set search_path = ''
as $$
declare
  v_object_name text;
begin
  v_object_name := pg_catalog.substr(
    new.storage_path, pg_catalog.char_length(new.bucket_id) + 2
  );
  perform 1
    from storage.objects object_row
    where object_row.bucket_id = new.bucket_id
      and object_row.name = v_object_name
    for update;
  if not found then
    -- Registrations and profile paths must never point at an object that was
    -- concurrently removed or was never uploaded. Fail closed on that race.
    raise exception 'media_upload_unavailable' using errcode = '42501';
  end if;
  if cosign_private.media_object_cleanup_claimed(new.bucket_id, v_object_name) then
    raise exception 'media_cleanup_in_progress' using errcode = '42501';
  end if;
  return new;
end;
$$;
revoke all on function cosign_private.protect_media_registration_from_cleanup()
  from public, anon, authenticated, service_role;

create trigger profile_media_cleanup_guard
  before insert or update of bucket_id, storage_path on public.profile_media_records
  for each row execute function cosign_private.protect_media_registration_from_cleanup();
create trigger campaign_shop_media_cleanup_guard
  before insert or update of bucket_id, storage_path on public.campaign_shop_media_records
  for each row execute function cosign_private.protect_media_registration_from_cleanup();

-- Example links may point at Cosign Storage URLs rather than canonical
-- bucket/path values. Lock any matching object as the link is saved so a
-- cleanup claim cannot race a new profile or campaign reference.
create function cosign_private.protect_media_url_reference_from_cleanup(p_url text)
returns void
language plpgsql security definer set search_path = ''
as $$
declare
  v_parts text[];
begin
  if p_url is null then
    return;
  end if;
  v_parts := pg_catalog.regexp_match(
    p_url,
    '/(public-profile-media|brand-public-media|campaign-shop-media)/([0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}[.](jpg|jpeg|png|webp))([?#].*)?$',
    'i'
  );
  if v_parts is null then
    return;
  end if;
  perform 1 from storage.objects object_row
    where object_row.bucket_id = v_parts[1]
      and object_row.name = v_parts[2]
    for update;
  if not found then
    return;
  end if;
  if cosign_private.media_object_cleanup_claimed(v_parts[1], v_parts[2]) then
    raise exception 'media_cleanup_in_progress' using errcode = '42501';
  end if;
end;
$$;
revoke all on function cosign_private.protect_media_url_reference_from_cleanup(text)
  from public, anon, authenticated, service_role;

create function cosign_private.guard_creator_example_media_reference()
returns trigger
language plpgsql security definer set search_path = ''
as $$
declare
  v_url text;
begin
  foreach v_url in array coalesce(new.work_example_urls, array[]::text[]) loop
    perform cosign_private.protect_media_url_reference_from_cleanup(v_url);
  end loop;
  return new;
end;
$$;
revoke all on function cosign_private.guard_creator_example_media_reference()
  from public, anon, authenticated, service_role;
create trigger creator_example_media_cleanup_guard
  before insert or update of work_example_urls on public.creator_profile_details
  for each row execute function cosign_private.guard_creator_example_media_reference();

create function cosign_private.guard_campaign_example_media_reference()
returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  perform cosign_private.protect_media_url_reference_from_cleanup(new.reference_url);
  return new;
end;
$$;
revoke all on function cosign_private.guard_campaign_example_media_reference()
  from public, anon, authenticated, service_role;
create trigger campaign_example_media_cleanup_guard
  before insert or update of reference_url on public.campaign_examples
  for each row execute function cosign_private.guard_campaign_example_media_reference();

-- Block a new upload to a path while its stale object is being removed.
create policy cosign_media_cleanup_claim_blocks_upload
  on storage.objects as restrictive for insert to authenticated
  with check (
    not cosign_private.media_object_cleanup_claimed(bucket_id, name)
  );

create function public.claim_stale_orphan_media_objects(
  p_limit integer,
  p_claim_token uuid
)
returns table (bucket_id text, object_name text, created_at timestamptz)
language plpgsql security definer set search_path = ''
as $$
declare
  v_now timestamptz := pg_catalog.clock_timestamp();
begin
  if coalesce(auth.jwt() ->> 'role', '') <> 'service_role' then
    raise exception 'media_cleanup_worker_required' using errcode = '42501';
  end if;
  if p_limit is null or p_limit < 1 or p_limit > 50 or p_claim_token is null then
    raise exception 'invalid_media_cleanup_batch' using errcode = '22023';
  end if;

  delete from cosign_private.orphan_media_cleanup_claims claim
    where claim.lease_expires_at <= v_now
      and not exists (
        select 1 from storage.objects object_row
        where object_row.bucket_id = claim.bucket_id
          and object_row.name = claim.object_name
      );

  return query
    with candidates as (
      select object_row.bucket_id, object_row.name, object_row.created_at
      from storage.objects object_row
      where cosign_private.is_stale_orphan_media_object(
          object_row.bucket_id, object_row.name
        )
        and not exists (
          select 1 from cosign_private.orphan_media_cleanup_claims claim
          where claim.bucket_id = object_row.bucket_id
            and claim.object_name = object_row.name
            and claim.lease_expires_at > v_now
        )
      order by object_row.created_at, object_row.bucket_id, object_row.name
      for update of object_row skip locked
      limit p_limit
    ), claimed as (
      insert into cosign_private.orphan_media_cleanup_claims as claim (
        bucket_id, object_name, claim_token, claimed_at, lease_expires_at
      )
      select candidate.bucket_id, candidate.name, p_claim_token, v_now,
        v_now + interval '5 minutes'
      from candidates candidate
      on conflict (bucket_id, object_name) do update
        set claim_token = excluded.claim_token,
            claimed_at = excluded.claimed_at,
            lease_expires_at = excluded.lease_expires_at
        where claim.lease_expires_at <= v_now
      returning claim.bucket_id, claim.object_name
    )
    select candidate.bucket_id, candidate.name, candidate.created_at
    from candidates candidate
    join claimed on claimed.bucket_id = candidate.bucket_id
      and claimed.object_name = candidate.name;
end;
$$;
revoke all on function public.claim_stale_orphan_media_objects(integer, uuid)
  from public, anon, authenticated;
grant execute on function public.claim_stale_orphan_media_objects(integer, uuid)
  to service_role;

create function public.finish_stale_orphan_media_object(
  p_bucket_id text,
  p_object_name text,
  p_claim_token uuid,
  p_removed boolean
)
returns boolean
language plpgsql security definer set search_path = ''
as $$
declare
  v_count integer;
begin
  if coalesce(auth.jwt() ->> 'role', '') <> 'service_role' then
    raise exception 'media_cleanup_worker_required' using errcode = '42501';
  end if;
  if p_bucket_id not in (
      'public-profile-media', 'brand-public-media', 'campaign-shop-media'
    ) or p_object_name is null or p_claim_token is null or p_removed is null then
    raise exception 'invalid_media_cleanup_result' using errcode = '22023';
  end if;
  if p_removed then
    delete from cosign_private.orphan_media_cleanup_claims claim
      where claim.bucket_id = p_bucket_id
        and claim.object_name = p_object_name
        and claim.claim_token = p_claim_token;
  else
    update cosign_private.orphan_media_cleanup_claims claim
      set lease_expires_at = pg_catalog.clock_timestamp() + interval '5 minutes'
      where claim.bucket_id = p_bucket_id
        and claim.object_name = p_object_name
        and claim.claim_token = p_claim_token;
  end if;
  get diagnostics v_count = row_count;
  return v_count = 1;
end;
$$;
revoke all on function public.finish_stale_orphan_media_object(text, text, uuid, boolean)
  from public, anon, authenticated;
grant execute on function public.finish_stale_orphan_media_object(text, text, uuid, boolean)
  to service_role;

create function public.is_claimed_stale_orphan_media_object(
  p_bucket_id text,
  p_object_name text,
  p_claim_token uuid
)
returns boolean
language sql stable security definer set search_path = ''
as $$
  select coalesce(auth.jwt() ->> 'role', '') = 'service_role'
    and p_claim_token is not null
    and exists (
      select 1 from cosign_private.orphan_media_cleanup_claims claim
      where claim.bucket_id = p_bucket_id
        and claim.object_name = p_object_name
        and claim.claim_token = p_claim_token
        and claim.lease_expires_at > pg_catalog.now()
    )
    and cosign_private.is_stale_orphan_media_object(p_bucket_id, p_object_name);
$$;
revoke all on function public.is_claimed_stale_orphan_media_object(text, text, uuid)
  from public, anon, authenticated;
grant execute on function public.is_claimed_stale_orphan_media_object(text, text, uuid)
  to service_role;

comment on function public.claim_stale_orphan_media_objects(integer, uuid) is
  'Claims only unregistered, unreferenced Cosign image uploads older than 90 days; registered media is preserved.';

commit;
