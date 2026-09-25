-- Canonical campaign identity and category-specific versioned listing data.
-- Forward intent: let an authorized brand owner start a retry-safe draft while
-- reserving a public Board read path for the published version only.
-- Backfill: none. Existing brand workspaces have no campaigns.
-- RLS: active brand members read their workspace's records. Anonymous and
-- unrelated authenticated users read only published public listing versions.
-- No client table write grant or public/private publication operation exists.
-- Indexes: brand list access and one active public listing per brand/type.
-- Repair: apply a forward migration; never drop campaigns with attached work.
-- Test: campaign_foundation.sql exercises retry, ownership, public visibility,
-- private isolation, version isolation, direct-write denial, and listing cap.

create type public.cosign_campaign_type as enum ('tiktok_shop', 'ugc', 'meta_ads');
create type public.cosign_campaign_visibility as enum ('public', 'invite_only');
create type public.cosign_campaign_state as enum (
  'draft', 'pending_checks', 'published', 'paused',
  'filled_or_closed', 'archived', 'removed'
);
create type public.cosign_application_intake as enum ('open', 'paused', 'closed');
grant usage on type public.cosign_campaign_type,
  public.cosign_campaign_visibility, public.cosign_campaign_state,
  public.cosign_application_intake to anon, authenticated;

create table public.campaigns (
  id uuid primary key default gen_random_uuid(),
  brand_workspace_id uuid not null
    references public.brand_workspaces (id) on delete restrict,
  kind public.cosign_campaign_type not null,
  visibility public.cosign_campaign_visibility not null,
  state public.cosign_campaign_state not null default 'draft',
  application_intake public.cosign_application_intake not null default 'closed',
  capacity integer check (capacity is null or capacity > 0),
  applications_close_at timestamptz,
  latest_version integer not null default 1 check (latest_version > 0),
  published_version integer check (published_version > 0),
  published_at timestamptz,
  created_by_user_id uuid not null references auth.users (id) on delete restrict,
  create_request_id uuid not null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint campaigns_kind_key unique (id, kind),
  constraint campaigns_create_request_key unique (created_by_user_id, create_request_id),
  constraint campaigns_publication_pair check (
    (published_version is null and published_at is null)
    or (published_version is not null and published_at is not null
        and published_version <= latest_version)
  ),
  constraint campaigns_published_state check (
    state not in ('published', 'paused', 'filled_or_closed', 'archived')
    or published_version is not null
  )
);
create index campaigns_workspace_state_idx
  on public.campaigns (brand_workspace_id, state, kind);
create index campaigns_public_board_idx
  on public.campaigns (kind, published_at desc, id)
  where visibility = 'public' and state = 'published';
create unique index campaigns_one_active_public_per_type_idx
  on public.campaigns (brand_workspace_id, kind)
  where visibility = 'public'
    and state in ('published', 'paused');
create trigger campaigns_updated_at
  before update on public.campaigns
  for each row execute function cosign_private.set_updated_at();

-- Never clear or rewind the published pointer to make a prior version writable.
create function cosign_private.guard_campaign_publication_pointer()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if old.published_version is not null
     and (new.published_version is null
       or new.published_version < old.published_version) then
    raise exception 'campaign_publication_cannot_rewind' using errcode = '55000';
  end if;
  return new;
end;
$$;
create trigger campaigns_publication_pointer_guard
  before update on public.campaigns
  for each row execute function cosign_private.guard_campaign_publication_pointer();

-- A version is a stable brief/terms snapshot. Future edit operations create a
-- new version instead of overwriting what an applicant or deal referenced.
create table public.campaign_versions (
  campaign_id uuid not null,
  version integer not null check (version > 0),
  kind public.cosign_campaign_type not null,
  title text,
  brief text,
  requirements text,
  deliverables_summary text,
  rights_summary text,
  account_requirements text,
  flat_pay_minor bigint check (flat_pay_minor is null or flat_pay_minor >= 0),
  currency_code text check (
    currency_code is null or currency_code ~ '^[A-Z]{3}$'
  ),
  commission_terms text,
  product_terms text,
  reimbursement_terms text,
  due_at timestamptz,
  created_at timestamptz not null default now(),
  primary key (campaign_id, version),
  constraint campaign_versions_kind_key unique (campaign_id, version, kind),
  constraint campaign_versions_kind_fk
    foreign key (campaign_id, kind)
    references public.campaigns (id, kind) on delete restrict
);

create table public.campaign_shop_details (
  campaign_id uuid not null,
  version integer not null,
  kind public.cosign_campaign_type not null default 'tiktok_shop'
    check (kind = 'tiktok_shop'),
  product_name text,
  shop_product_url text,
  product_video_url text,
  primary key (campaign_id, version),
  foreign key (campaign_id, version, kind)
    references public.campaign_versions (campaign_id, version, kind)
    on delete restrict
);
create table public.campaign_shop_images (
  campaign_id uuid not null,
  version integer not null,
  position smallint not null check (position between 1 and 10),
  storage_path text not null check (char_length(btrim(storage_path)) > 0),
  primary key (campaign_id, version, position),
  foreign key (campaign_id, version)
    references public.campaign_shop_details (campaign_id, version) on delete restrict
);
create table public.campaign_ugc_details (
  campaign_id uuid not null,
  version integer not null,
  kind public.cosign_campaign_type not null default 'ugc'
    check (kind = 'ugc'),
  posting_model text,
  required_platform text,
  usage_terms text,
  revision_rounds integer check (revision_rounds is null or revision_rounds >= 0),
  primary key (campaign_id, version),
  foreign key (campaign_id, version, kind)
    references public.campaign_versions (campaign_id, version, kind)
    on delete restrict
);
create table public.campaign_meta_ads_details (
  campaign_id uuid not null,
  version integer not null,
  kind public.cosign_campaign_type not null default 'meta_ads'
    check (kind = 'meta_ads'),
  creative_scope text,
  planned_ad_budget_minor bigint
    check (planned_ad_budget_minor is null or planned_ad_budget_minor >= 0),
  ad_budget_currency_code text
    check (ad_budget_currency_code is null
      or ad_budget_currency_code ~ '^[A-Z]{3}$'),
  usage_terms text,
  primary key (campaign_id, version),
  foreign key (campaign_id, version, kind)
    references public.campaign_versions (campaign_id, version, kind)
    on delete restrict
);
create table public.campaign_examples (
  campaign_id uuid not null,
  version integer not null,
  position smallint not null check (position between 1 and 3),
  reference_url text,
  note text,
  primary key (campaign_id, version, position),
  foreign key (campaign_id, version)
    references public.campaign_versions (campaign_id, version) on delete restrict
);

alter table public.campaigns
  add constraint campaigns_published_version_fk
  foreign key (id, published_version)
  references public.campaign_versions (campaign_id, version)
  deferrable initially deferred;

-- Once a version has been published, its brief, category detail, media paths,
-- and examples are fixed. A later change belongs in a newer version.
create function cosign_private.guard_published_campaign_version()
returns trigger
language plpgsql
set search_path = ''
as $$
declare
  v_campaign_id uuid;
  v_version integer;
  v_published_version integer;
begin
  if tg_op = 'DELETE' then
    v_campaign_id := old.campaign_id;
    v_version := old.version;
  else
    v_campaign_id := new.campaign_id;
    v_version := new.version;
  end if;
  select published_version into v_published_version
    from public.campaigns
    where id = v_campaign_id
    for update;
  if v_published_version is not null and v_version <= v_published_version then
    raise exception 'published_campaign_version_immutable' using errcode = '55000';
  end if;
  if tg_op = 'DELETE' then
    return old;
  end if;
  return new;
end;
$$;
create trigger campaign_versions_immutable
  before insert or update or delete on public.campaign_versions
  for each row execute function cosign_private.guard_published_campaign_version();
create trigger campaign_shop_details_immutable
  before insert or update or delete on public.campaign_shop_details
  for each row execute function cosign_private.guard_published_campaign_version();
create trigger campaign_shop_images_immutable
  before insert or update or delete on public.campaign_shop_images
  for each row execute function cosign_private.guard_published_campaign_version();
create trigger campaign_ugc_details_immutable
  before insert or update or delete on public.campaign_ugc_details
  for each row execute function cosign_private.guard_published_campaign_version();
create trigger campaign_meta_ads_details_immutable
  before insert or update or delete on public.campaign_meta_ads_details
  for each row execute function cosign_private.guard_published_campaign_version();
create trigger campaign_examples_immutable
  before insert or update or delete on public.campaign_examples
  for each row execute function cosign_private.guard_published_campaign_version();

alter table public.campaigns enable row level security;
alter table public.campaign_versions enable row level security;
alter table public.campaign_shop_details enable row level security;
alter table public.campaign_shop_images enable row level security;
alter table public.campaign_ugc_details enable row level security;
alter table public.campaign_meta_ads_details enable row level security;
alter table public.campaign_examples enable row level security;

revoke all on public.campaigns, public.campaign_versions,
  public.campaign_shop_details, public.campaign_shop_images,
  public.campaign_ugc_details, public.campaign_meta_ads_details,
  public.campaign_examples from public, anon, authenticated;
grant select (
  id, brand_workspace_id, kind, visibility, state, application_intake,
  capacity, applications_close_at, latest_version, published_version,
  published_at, created_at, updated_at
) on public.campaigns to anon, authenticated;
grant select on public.campaign_versions, public.campaign_shop_details,
  public.campaign_shop_images, public.campaign_ugc_details,
  public.campaign_meta_ads_details, public.campaign_examples
  to anon, authenticated;

create policy campaigns_anon_public_read on public.campaigns
  for select to anon
  using (visibility = 'public' and state = 'published'
    and published_version is not null);
create policy campaigns_authenticated_read on public.campaigns
  for select to authenticated
  using (
    (visibility = 'public' and state = 'published'
      and published_version is not null)
    or exists (
      select 1 from public.brand_memberships membership
      where membership.workspace_id = campaigns.brand_workspace_id
        and membership.user_id = (select auth.uid())
        and membership.revoked_at is null
    )
  );

-- Anonymous users cannot invoke auth.uid() or read memberships. Keep public
-- and member checks separate so an anonymous JWT subject cannot expose drafts.
create function cosign_private.can_read_public_campaign_version(
  p_campaign_id uuid, p_version integer
)
returns boolean
language sql stable
set search_path = ''
as $$
  select exists (
    select 1 from public.campaigns campaign
    where campaign.id = p_campaign_id
      and campaign.visibility = 'public'
      and campaign.state = 'published'
      and campaign.published_version = p_version
  );
$$;
create function cosign_private.can_read_member_campaign_version(
  p_campaign_id uuid
)
returns boolean
language sql stable
set search_path = ''
as $$
  select exists (
    select 1 from public.campaigns campaign
    join public.brand_memberships membership
      on membership.workspace_id = campaign.brand_workspace_id
    where campaign.id = p_campaign_id
      and membership.user_id = auth.uid()
      and membership.revoked_at is null
  );
$$;
revoke execute on all functions in schema cosign_private
  from public, anon, authenticated;
alter default privileges in schema cosign_private
  revoke execute on functions from public, anon, authenticated;
grant usage on schema cosign_private to anon, authenticated;
grant execute on function cosign_private.can_read_public_campaign_version(uuid, integer)
  to anon, authenticated;
grant execute on function cosign_private.can_read_member_campaign_version(uuid)
  to authenticated;

create policy campaign_versions_anon_read on public.campaign_versions
  for select to anon
  using (cosign_private.can_read_public_campaign_version(campaign_id, version));
create policy campaign_versions_authenticated_read on public.campaign_versions
  for select to authenticated
  using (cosign_private.can_read_public_campaign_version(campaign_id, version)
    or cosign_private.can_read_member_campaign_version(campaign_id));
create policy campaign_shop_details_anon_read on public.campaign_shop_details
  for select to anon
  using (cosign_private.can_read_public_campaign_version(campaign_id, version));
create policy campaign_shop_details_authenticated_read on public.campaign_shop_details
  for select to authenticated
  using (cosign_private.can_read_public_campaign_version(campaign_id, version)
    or cosign_private.can_read_member_campaign_version(campaign_id));
create policy campaign_shop_images_anon_read on public.campaign_shop_images
  for select to anon
  using (cosign_private.can_read_public_campaign_version(campaign_id, version));
create policy campaign_shop_images_authenticated_read on public.campaign_shop_images
  for select to authenticated
  using (cosign_private.can_read_public_campaign_version(campaign_id, version)
    or cosign_private.can_read_member_campaign_version(campaign_id));
create policy campaign_ugc_details_anon_read on public.campaign_ugc_details
  for select to anon
  using (cosign_private.can_read_public_campaign_version(campaign_id, version));
create policy campaign_ugc_details_authenticated_read on public.campaign_ugc_details
  for select to authenticated
  using (cosign_private.can_read_public_campaign_version(campaign_id, version)
    or cosign_private.can_read_member_campaign_version(campaign_id));
create policy campaign_meta_ads_details_anon_read on public.campaign_meta_ads_details
  for select to anon
  using (cosign_private.can_read_public_campaign_version(campaign_id, version));
create policy campaign_meta_ads_details_authenticated_read on public.campaign_meta_ads_details
  for select to authenticated
  using (cosign_private.can_read_public_campaign_version(campaign_id, version)
    or cosign_private.can_read_member_campaign_version(campaign_id));
create policy campaign_examples_anon_read on public.campaign_examples
  for select to anon
  using (cosign_private.can_read_public_campaign_version(campaign_id, version));
create policy campaign_examples_authenticated_read on public.campaign_examples
  for select to authenticated
  using (cosign_private.can_read_public_campaign_version(campaign_id, version)
    or cosign_private.can_read_member_campaign_version(campaign_id));

create function public.create_campaign_draft(
  p_workspace_id uuid,
  p_kind public.cosign_campaign_type,
  p_visibility public.cosign_campaign_visibility,
  p_request_id uuid
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_actor uuid := auth.uid();
  v_campaign public.campaigns%rowtype;
begin
  if v_actor is null then
    raise exception 'authentication_required' using errcode = '28000';
  end if;
  if p_workspace_id is null or p_kind is null or p_visibility is null
      or p_request_id is null then
    raise exception 'invalid_campaign_draft_request' using errcode = '22023';
  end if;
  if not exists (
    select 1 from public.brand_memberships membership
    where membership.workspace_id = p_workspace_id
      and membership.user_id = v_actor
      and membership.role = 'owner'
      and membership.revoked_at is null
  ) then
    raise exception 'campaign_workspace_forbidden' using errcode = '42501';
  end if;

  insert into public.campaigns (
    brand_workspace_id, kind, visibility, created_by_user_id, create_request_id
  ) values (p_workspace_id, p_kind, p_visibility, v_actor, p_request_id)
  on conflict (created_by_user_id, create_request_id) do nothing
  returning * into v_campaign;

  if v_campaign.id is null then
    select * into v_campaign from public.campaigns campaign
    where campaign.created_by_user_id = v_actor
      and campaign.create_request_id = p_request_id;
    if v_campaign.id is null or v_campaign.brand_workspace_id <> p_workspace_id
        or v_campaign.kind <> p_kind or v_campaign.visibility <> p_visibility then
      raise exception 'campaign_request_conflict' using errcode = '23505';
    end if;
    return v_campaign.id;
  end if;

  insert into public.campaign_versions (campaign_id, version, kind)
    values (v_campaign.id, 1, p_kind);
  insert into public.audit_events (
    actor_user_id, action, subject_type, subject_id, request_id
  ) values (
    v_actor, 'campaign_draft_created', 'campaign', v_campaign.id, p_request_id
  );
  return v_campaign.id;
end;
$$;
revoke all on function public.create_campaign_draft(
  uuid, public.cosign_campaign_type, public.cosign_campaign_visibility, uuid
) from public, anon;
grant execute on function public.create_campaign_draft(
  uuid, public.cosign_campaign_type, public.cosign_campaign_visibility, uuid
) to authenticated;
