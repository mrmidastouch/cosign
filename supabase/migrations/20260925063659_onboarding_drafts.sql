-- Typed, owner-private drafts for the two separate onboarding flows.
-- Forward intent: preserve incomplete creator and brand input across devices.
-- Backfill: none; existing identities simply have no draft until first save.
-- RLS: authenticated identity owners can read, create, and edit only their own
-- unpublished drafts. No anonymous access or client delete is granted.
-- Indexes: primary keys for profile lookups and owner indexes for resume.
-- Repair: use a forward migration; do not discard a user's in-progress input.
-- Test: supabase/tests/onboarding_drafts.sql covers ownership, role boundaries,
-- unpublished-only writes, limits, and revision bumps.

create function cosign_private.touch_onboarding_draft()
returns trigger
language plpgsql
set search_path = pg_catalog
as $$
begin
  new.revision = old.revision + 1;
  new.updated_at = now();
  return new;
end;
$$;

create table public.creator_onboarding_drafts (
  profile_id uuid primary key,
  profile_kind public.cosign_profile_kind not null default 'creator'
    check (profile_kind = 'creator'),
  owner_user_id uuid not null,
  current_screen text not null default 'CON-ONB-001'
    check (current_screen in (
      'CON-ONB-001', 'CON-ONB-002', 'CON-ONB-003',
      'CON-ONB-004', 'CON-ONB-005'
    )),
  avatar_path text,
  experience text,
  campaign_types text[] not null default '{}'
    check (campaign_types <@ array['tiktok_shop', 'ugc', 'meta_ads']::text[]),
  bio text,
  niches text[] not null default '{}'
    check (cardinality(niches) <= 5),
  creative_signature text[] not null default '{}'
    check (cardinality(creative_signature) <= 5),
  work_example_urls text[] not null default '{}'
    check (cardinality(work_example_urls) <= 6),
  revision bigint not null default 1 check (revision > 0),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint creator_onboarding_drafts_owner_fk
    foreign key (profile_id, profile_kind, owner_user_id)
    references public.profiles (id, kind, owner_user_id) on delete cascade
);
create index creator_onboarding_drafts_owner_idx
  on public.creator_onboarding_drafts (owner_user_id);
create trigger creator_onboarding_drafts_touch
  before update on public.creator_onboarding_drafts
  for each row execute function cosign_private.touch_onboarding_draft();

create table public.brand_onboarding_drafts (
  profile_id uuid primary key,
  profile_kind public.cosign_profile_kind not null default 'brand'
    check (profile_kind = 'brand'),
  owner_user_id uuid not null,
  current_screen text not null default 'BR-ONB-001'
    check (current_screen in ('BR-ONB-001', 'BR-ONB-002', 'BR-ONB-003')),
  logo_path text,
  work_email text,
  website text,
  phone text,
  years_in_business integer check (years_in_business >= 0),
  industry text,
  about text,
  campaign_types text[] not null default '{}'
    check (campaign_types <@ array['tiktok_shop', 'ugc', 'meta_ads']::text[]),
  partnership_goal text,
  revision bigint not null default 1 check (revision > 0),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint brand_onboarding_drafts_owner_fk
    foreign key (profile_id, profile_kind, owner_user_id)
    references public.profiles (id, kind, owner_user_id) on delete cascade
);
create index brand_onboarding_drafts_owner_idx
  on public.brand_onboarding_drafts (owner_user_id);
create trigger brand_onboarding_drafts_touch
  before update on public.brand_onboarding_drafts
  for each row execute function cosign_private.touch_onboarding_draft();

alter table public.creator_onboarding_drafts enable row level security;
alter table public.brand_onboarding_drafts enable row level security;

revoke all on public.creator_onboarding_drafts from public, anon, authenticated;
revoke all on public.brand_onboarding_drafts from public, anon, authenticated;

grant select on public.creator_onboarding_drafts to authenticated;
grant insert (
  profile_id, owner_user_id, current_screen, avatar_path, experience,
  campaign_types, bio, niches, creative_signature, work_example_urls
) on public.creator_onboarding_drafts to authenticated;
grant update (
  current_screen, avatar_path, experience, campaign_types, bio, niches,
  creative_signature, work_example_urls
) on public.creator_onboarding_drafts to authenticated;

grant select on public.brand_onboarding_drafts to authenticated;
grant insert (
  profile_id, owner_user_id, current_screen, logo_path, work_email, website,
  phone, years_in_business, industry, about, campaign_types, partnership_goal
) on public.brand_onboarding_drafts to authenticated;
grant update (
  current_screen, logo_path, work_email, website, phone, years_in_business,
  industry, about, campaign_types, partnership_goal
) on public.brand_onboarding_drafts to authenticated;

create policy creator_onboarding_drafts_owner_read
  on public.creator_onboarding_drafts for select to authenticated
  using (owner_user_id = (select auth.uid()));
create policy creator_onboarding_drafts_owner_insert
  on public.creator_onboarding_drafts for insert to authenticated
  with check (
    owner_user_id = (select auth.uid())
    and exists (
      select 1 from public.profiles profile
      where profile.id = profile_id and profile.published_at is null
    )
  );
create policy creator_onboarding_drafts_owner_update
  on public.creator_onboarding_drafts for update to authenticated
  using (
    owner_user_id = (select auth.uid())
    and exists (
      select 1 from public.profiles profile
      where profile.id = profile_id and profile.published_at is null
    )
  )
  with check (owner_user_id = (select auth.uid()));

create policy brand_onboarding_drafts_owner_read
  on public.brand_onboarding_drafts for select to authenticated
  using (owner_user_id = (select auth.uid()));
create policy brand_onboarding_drafts_owner_insert
  on public.brand_onboarding_drafts for insert to authenticated
  with check (
    owner_user_id = (select auth.uid())
    and exists (
      select 1 from public.profiles profile
      where profile.id = profile_id and profile.published_at is null
    )
  );
create policy brand_onboarding_drafts_owner_update
  on public.brand_onboarding_drafts for update to authenticated
  using (
    owner_user_id = (select auth.uid())
    and exists (
      select 1 from public.profiles profile
      where profile.id = profile_id and profile.published_at is null
    )
  )
  with check (owner_user_id = (select auth.uid()));

comment on table public.creator_onboarding_drafts is
  'Private, incomplete creator input. Final profile fields require separate validation.';
comment on table public.brand_onboarding_drafts is
  'Private, incomplete brand input; work_email is not verified by this table.';
