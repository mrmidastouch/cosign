-- Finalize the two role-specific onboarding drafts into canonical profile data.
-- Forward intent: Desk access and public profile publication follow one validated,
-- authenticated, retry-safe transition instead of a client-controlled flag.
-- Backfill: none. Existing published profiles are not retroactively completed.
-- RLS: finalized details are readable only with their published profile;
-- trusted media records and finalized-detail writes are server-only.
-- Indexes: profile primary keys; profile publication lookup exists already.
-- Repair: correct data with a forward migration; never erase completed profiles.
-- Test: complete_onboarding.sql exercises validation, ownership, retries, RLS.

alter table public.profiles add column completion_request_id uuid;

-- A trusted upload adapter verifies Storage ownership/object existence before
-- recording a claim. Client-supplied draft paths alone never prove ownership.
create table public.profile_media_records (
  profile_id uuid not null,
  profile_kind public.cosign_profile_kind not null,
  owner_user_id uuid not null,
  bucket_id text not null check (bucket_id in (
    'public-profile-media', 'brand-public-media'
  )),
  storage_path text not null,
  verified_at timestamptz not null,
  primary key (profile_id, storage_path),
  constraint profile_media_records_owner_fk
    foreign key (profile_id, profile_kind, owner_user_id)
    references public.profiles (id, kind, owner_user_id) on delete restrict,
  constraint profile_media_records_kind_bucket check (
    (profile_kind = 'creator' and bucket_id = 'public-profile-media') or
    (profile_kind = 'brand' and bucket_id = 'brand-public-media')
  ),
  constraint profile_media_records_owner_path check (
    storage_path like bucket_id || '/' || profile_id::text || '/_%'
  )
);
create index profile_media_records_owner_idx
  on public.profile_media_records (owner_user_id, profile_id);
alter table public.profile_media_records enable row level security;
revoke all on public.profile_media_records from public, anon, authenticated;

create table public.creator_profile_details (
  profile_id uuid primary key references public.profiles (id) on delete restrict,
  experience text not null,
  campaign_types text[] not null,
  niches text[] not null,
  creative_signature text[] not null,
  work_example_urls text[] not null,
  created_at timestamptz not null default now()
);
create table public.brand_profile_details (
  profile_id uuid primary key references public.profiles (id) on delete restrict,
  website text,
  years_in_business integer not null,
  industry text not null,
  about text not null,
  campaign_types text[] not null,
  partnership_goal text not null,
  created_at timestamptz not null default now()
);

alter table public.creator_profile_details enable row level security;
alter table public.brand_profile_details enable row level security;
revoke all on public.creator_profile_details from public, anon, authenticated;
revoke all on public.brand_profile_details from public, anon, authenticated;
grant select on public.creator_profile_details to anon, authenticated;
grant select on public.brand_profile_details to anon, authenticated;
create policy creator_profile_details_published_read
  on public.creator_profile_details for select to anon, authenticated
  using (exists (
    select 1 from public.profiles p
    where p.id = profile_id and p.published_at is not null
  ));
create policy brand_profile_details_published_read
  on public.brand_profile_details for select to anon, authenticated
  using (exists (
    select 1 from public.profiles p
    where p.id = profile_id and p.published_at is not null
  ));

create function cosign_private.valid_onboarding_url(p_url text)
returns boolean
language sql immutable
set search_path = ''
as $$
  select p_url is not null
    and p_url = pg_catalog.btrim(p_url)
    and pg_catalog.char_length(p_url) between 10 and 2048
    and p_url ~* '^https?://[a-z0-9.-]+(:[0-9]{1,5})?(/[^[:space:]]*)?$'
    and p_url !~* '^https?://[.-]';
$$;
revoke all on function cosign_private.valid_onboarding_url(text)
  from public, anon, authenticated;

create function public.complete_creator_onboarding(
  p_profile_id uuid,
  p_expected_revision bigint,
  p_request_id uuid
)
returns uuid
language plpgsql security definer set search_path = ''
as $$
declare
  v_user_id uuid := auth.uid();
  v_profile public.profiles%rowtype;
  v_draft public.creator_onboarding_drafts%rowtype;
begin
  if v_user_id is null then
    raise exception 'authentication_required' using errcode = '28000';
  end if;
  if p_request_id is null or p_profile_id is null
      or p_expected_revision is null or p_expected_revision < 1 then
    raise exception 'invalid_completion_request' using errcode = '22023';
  end if;

  select * into v_profile from public.profiles
    where id = p_profile_id and kind = 'creator' and owner_user_id = v_user_id
    for update;
  if not found then
    raise exception 'creator_profile_unavailable' using errcode = '42501';
  end if;
  if v_profile.published_at is not null then
    if v_profile.completion_request_id = p_request_id then
      return p_profile_id;
    end if;
    raise exception 'onboarding_already_complete' using errcode = '23505';
  end if;
  if not exists (
    select 1 from public.creator_accounts a
    where a.user_id = v_user_id and a.profile_id = p_profile_id
      and a.onboarding_state = 'in_progress'
  ) then
    raise exception 'creator_account_unavailable' using errcode = '42501';
  end if;

  select * into v_draft from public.creator_onboarding_drafts
    where profile_id = p_profile_id and owner_user_id = v_user_id for update;
  if not found or v_draft.revision <> p_expected_revision then
    raise exception 'onboarding_draft_changed' using errcode = '40001';
  end if;
  if v_draft.current_screen <> 'CON-ONB-005'
      or (v_draft.avatar_path is not null and not exists (
        select 1 from public.profile_media_records m
        where m.profile_id = p_profile_id and m.owner_user_id = v_user_id
          and m.bucket_id = 'public-profile-media'
          and m.storage_path = v_draft.avatar_path
      ))
      or v_draft.experience is null or pg_catalog.btrim(v_draft.experience) = ''
      or pg_catalog.cardinality(v_draft.campaign_types) < 1
      or pg_catalog.cardinality(v_draft.campaign_types) <>
         (select count(distinct x) from pg_catalog.unnest(v_draft.campaign_types) x)
      or pg_catalog.cardinality(v_draft.niches) not between 1 and 5
      or pg_catalog.cardinality(v_draft.creative_signature) not between 3 and 5
      or pg_catalog.cardinality(v_draft.work_example_urls) not between 3 and 6
      or exists (select 1 from pg_catalog.unnest(v_draft.niches) x
                 where x is null or pg_catalog.btrim(x) = '')
      or exists (select 1 from pg_catalog.unnest(v_draft.creative_signature) x
                 where x is null or pg_catalog.btrim(x) = '')
      or exists (select 1 from pg_catalog.unnest(v_draft.work_example_urls) x
                 where not cosign_private.valid_onboarding_url(x))
      or (select count(distinct x) from pg_catalog.unnest(v_draft.niches) x)
         <> pg_catalog.cardinality(v_draft.niches)
      or (select count(distinct x) from pg_catalog.unnest(v_draft.creative_signature) x)
         <> pg_catalog.cardinality(v_draft.creative_signature) then
    raise exception 'creator_onboarding_incomplete' using errcode = '22023';
  end if;
  if not exists (
    select 1 from public.creator_social_connections c
    where c.creator_user_id = v_user_id
      and c.state in ('connected', 'sync_pending', 'healthy', 'permission_limited')
      and c.ownership_verified_at is not null
  ) then
    raise exception 'verified_social_connection_required' using errcode = '22023';
  end if;
  if exists (
    select 1 from public.creator_social_connections c
    where c.creator_user_id = v_user_id
      and c.state in ('connected', 'sync_pending', 'healthy', 'permission_limited')
    group by c.platform having count(*) > 2
  ) then
    raise exception 'onboarding_social_connection_limit' using errcode = '22023';
  end if;

  insert into public.creator_profile_details (
    profile_id, experience, campaign_types, niches,
    creative_signature, work_example_urls
  ) values (
    p_profile_id, pg_catalog.btrim(v_draft.experience), v_draft.campaign_types,
    v_draft.niches, v_draft.creative_signature, v_draft.work_example_urls
  );
  update public.profiles set avatar_path = v_draft.avatar_path,
      bio = v_draft.bio, published_at = now(), completion_request_id = p_request_id
    where id = p_profile_id;
  update public.creator_accounts set onboarding_state = 'complete'
    where user_id = v_user_id and profile_id = p_profile_id;
  insert into public.audit_events (
    actor_user_id, action, subject_type, subject_id, request_id,
    details
  ) values (
    v_user_id, 'creator_onboarding_completed', 'profile', p_profile_id,
    p_request_id, pg_catalog.jsonb_build_object('draft_revision', v_draft.revision)
  );
  return p_profile_id;
end;
$$;

create function public.complete_brand_onboarding(
  p_profile_id uuid,
  p_expected_revision bigint,
  p_request_id uuid
)
returns uuid
language plpgsql security definer set search_path = ''
as $$
declare
  v_user_id uuid := auth.uid();
  v_profile public.profiles%rowtype;
  v_draft public.brand_onboarding_drafts%rowtype;
  v_workspace_id uuid;
begin
  if v_user_id is null then
    raise exception 'authentication_required' using errcode = '28000';
  end if;
  if p_request_id is null or p_profile_id is null
      or p_expected_revision is null or p_expected_revision < 1 then
    raise exception 'invalid_completion_request' using errcode = '22023';
  end if;

  select * into v_profile from public.profiles
    where id = p_profile_id and kind = 'brand' and owner_user_id = v_user_id
    for update;
  if not found then
    raise exception 'brand_profile_unavailable' using errcode = '42501';
  end if;
  select w.id into v_workspace_id from public.brand_workspaces w
    join public.brand_memberships m on m.workspace_id = w.id
    where w.profile_id = p_profile_id and w.created_by_user_id = v_user_id
      and m.user_id = v_user_id and m.role = 'owner'
      and m.revoked_at is null;
  if v_workspace_id is null then
    raise exception 'brand_owner_membership_required' using errcode = '42501';
  end if;
  if v_profile.published_at is not null then
    if v_profile.completion_request_id = p_request_id then
      return p_profile_id;
    end if;
    raise exception 'onboarding_already_complete' using errcode = '23505';
  end if;

  select * into v_draft from public.brand_onboarding_drafts
    where profile_id = p_profile_id and owner_user_id = v_user_id for update;
  if not found or v_draft.revision <> p_expected_revision then
    raise exception 'onboarding_draft_changed' using errcode = '40001';
  end if;
  if v_draft.current_screen <> 'BR-ONB-003'
      or v_draft.logo_path is null or not exists (
        select 1 from public.profile_media_records m
        where m.profile_id = p_profile_id and m.owner_user_id = v_user_id
          and m.bucket_id = 'brand-public-media'
          and m.storage_path = v_draft.logo_path
      )
      or v_draft.work_email is null
      or v_draft.work_email !~* '^[^[:space:]@]+@[^[:space:]@]+[.][^[:space:]@]+$'
      or v_draft.years_in_business is null
      or v_draft.industry is null or pg_catalog.btrim(v_draft.industry) = ''
      or v_draft.about is null or pg_catalog.btrim(v_draft.about) = ''
      or v_draft.partnership_goal is null
      or pg_catalog.btrim(v_draft.partnership_goal) = ''
      or pg_catalog.cardinality(v_draft.campaign_types) < 1
      or pg_catalog.cardinality(v_draft.campaign_types) <>
         (select count(distinct x) from pg_catalog.unnest(v_draft.campaign_types) x)
      or (v_draft.website is not null
          and pg_catalog.btrim(v_draft.website) <> ''
          and not cosign_private.valid_onboarding_url(v_draft.website)) then
    raise exception 'brand_onboarding_incomplete' using errcode = '22023';
  end if;

  insert into public.brand_profile_details (
    profile_id, website, years_in_business, industry, about,
    campaign_types, partnership_goal
  ) values (
    p_profile_id, nullif(pg_catalog.btrim(v_draft.website), ''),
    v_draft.years_in_business, pg_catalog.btrim(v_draft.industry),
    pg_catalog.btrim(v_draft.about), v_draft.campaign_types,
    pg_catalog.btrim(v_draft.partnership_goal)
  );
  update public.brand_workspaces set contact_email = pg_catalog.btrim(v_draft.work_email)
    where id = v_workspace_id;
  update public.profiles set avatar_path = v_draft.logo_path,
      bio = v_draft.about, published_at = now(), completion_request_id = p_request_id
    where id = p_profile_id;
  insert into public.audit_events (
    actor_user_id, action, subject_type, subject_id, request_id, details
  ) values (
    v_user_id, 'brand_onboarding_completed', 'workspace', v_workspace_id,
    p_request_id, pg_catalog.jsonb_build_object('draft_revision', v_draft.revision)
  );
  return p_profile_id;
end;
$$;

revoke all on function public.complete_creator_onboarding(uuid, bigint, uuid)
  from public, anon;
revoke all on function public.complete_brand_onboarding(uuid, bigint, uuid)
  from public, anon;
grant execute on function public.complete_creator_onboarding(uuid, bigint, uuid)
  to authenticated;
grant execute on function public.complete_brand_onboarding(uuid, bigint, uuid)
  to authenticated;
