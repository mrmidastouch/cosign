-- Owner-controlled edits for completed Creator and Brand profiles.
-- Forward intent: profile changes are validated and committed atomically with
-- optimistic concurrency, request idempotency, and content-free audit events.
-- Existing profiles start at revision 1. No profile content is rewritten.
-- RLS/grants: editor reads and writes go through authenticated owner RPCs only.
-- Repair: correct a profile with the owner RPC; do not edit production rows.
-- Test: supabase/tests/profile_editing.sql.

alter table public.profiles
  add column profile_revision bigint not null default 1
    check (profile_revision > 0);

create table cosign_private.profile_update_requests (
  profile_id uuid not null references public.profiles (id) on delete cascade,
  actor_user_id uuid not null references auth.users (id) on delete cascade,
  request_id uuid not null,
  payload jsonb not null check (jsonb_typeof(payload) = 'object'),
  result_revision bigint not null check (result_revision > 0),
  created_at timestamptz not null default now(),
  primary key (profile_id, actor_user_id, request_id)
);
create index profile_update_requests_created_at_idx
  on cosign_private.profile_update_requests (created_at);
alter table cosign_private.profile_update_requests enable row level security;
revoke all on cosign_private.profile_update_requests
  from public, anon, authenticated;

create function public.get_my_creator_profile_for_edit(p_profile_id uuid)
returns table (
  profile_id uuid,
  profile_revision bigint,
  handle text,
  display_name text,
  avatar_path text,
  bio text,
  experience text,
  campaign_types text[],
  niches text[],
  creative_signature text[],
  work_example_urls text[]
)
language plpgsql stable security definer set search_path = ''
as $$
declare
  v_user_id uuid := auth.uid();
begin
  if v_user_id is null then
    raise exception 'authentication_required' using errcode = '28000';
  end if;

  return query
    select p.id, p.profile_revision, p.handle, p.display_name,
      p.avatar_path, p.bio, d.experience, d.campaign_types, d.niches,
      d.creative_signature, d.work_example_urls
    from public.profiles p
    join public.creator_accounts account
      on account.profile_id = p.id and account.user_id = v_user_id
        and account.onboarding_state = 'complete'
    join public.creator_profile_details d on d.profile_id = p.id
    where p.id = p_profile_id and p.kind = 'creator'
      and p.owner_user_id = v_user_id and p.published_at is not null;
end;
$$;
revoke all on function public.get_my_creator_profile_for_edit(uuid)
  from public, anon;
grant execute on function public.get_my_creator_profile_for_edit(uuid)
  to authenticated;

create function public.get_my_brand_profile_for_edit(p_profile_id uuid)
returns table (
  profile_id uuid,
  profile_revision bigint,
  handle text,
  display_name text,
  avatar_path text,
  bio text,
  contact_email text,
  work_email_verified boolean,
  website text,
  years_in_business integer,
  industry text,
  about text,
  campaign_types text[],
  partnership_goal text
)
language plpgsql stable security definer set search_path = ''
as $$
declare
  v_user_id uuid := auth.uid();
begin
  if v_user_id is null then
    raise exception 'authentication_required' using errcode = '28000';
  end if;

  return query
    select p.id, p.profile_revision, p.handle, p.display_name,
      p.avatar_path, p.bio, workspace.contact_email,
      workspace.contact_email is not null and exists (
        select 1 from cosign_private.brand_work_email_verifications verified
        where verified.profile_id = p.id
          and verified.owner_user_id = v_user_id
          and verified.verified_email = pg_catalog.lower(
            pg_catalog.btrim(workspace.contact_email)
          )
      ),
      d.website, d.years_in_business, d.industry, d.about,
      d.campaign_types, d.partnership_goal
    from public.profiles p
    join public.brand_workspaces workspace
      on workspace.profile_id = p.id
        and workspace.created_by_user_id = v_user_id
    join public.brand_memberships membership
      on membership.workspace_id = workspace.id
        and membership.user_id = v_user_id
        and membership.role = 'owner' and membership.revoked_at is null
    join public.brand_profile_details d on d.profile_id = p.id
    where p.id = p_profile_id and p.kind = 'brand'
      and p.owner_user_id = v_user_id and p.published_at is not null;
end;
$$;
revoke all on function public.get_my_brand_profile_for_edit(uuid)
  from public, anon;
grant execute on function public.get_my_brand_profile_for_edit(uuid)
  to authenticated;

create function public.update_my_creator_profile(
  p_profile_id uuid,
  p_expected_revision bigint,
  p_request_id uuid,
  p_handle text,
  p_display_name text,
  p_avatar_path text,
  p_bio text,
  p_experience text,
  p_campaign_types text[],
  p_niches text[],
  p_creative_signature text[],
  p_work_example_urls text[]
)
returns bigint
language plpgsql security definer set search_path = ''
as $$
declare
  v_user_id uuid := auth.uid();
  v_profile public.profiles%rowtype;
  v_details public.creator_profile_details%rowtype;
  v_saved_payload jsonb;
  v_saved_revision bigint;
  v_payload jsonb;
  v_handle text := pg_catalog.btrim(p_handle);
  v_display_name text := pg_catalog.btrim(p_display_name);
  v_bio text := nullif(pg_catalog.btrim(p_bio), '');
  v_experience text := pg_catalog.btrim(p_experience);
  v_campaign_types text[];
  v_niches text[];
  v_creative_signature text[];
  v_changed_fields text[] := array[]::text[];
  v_result_revision bigint;
begin
  if v_user_id is null then
    raise exception 'authentication_required' using errcode = '28000';
  end if;
  if p_profile_id is null or p_request_id is null
      or p_expected_revision is null or p_expected_revision < 1 then
    raise exception 'invalid_profile_update_request' using errcode = '22023';
  end if;

  select * into v_profile from public.profiles p
    where p.id = p_profile_id and p.kind = 'creator'
      and p.owner_user_id = v_user_id and p.published_at is not null
    for update;
  if not found or not exists (
    select 1 from public.creator_accounts account
    where account.profile_id = p_profile_id and account.user_id = v_user_id
      and account.onboarding_state = 'complete'
  ) then
    raise exception 'creator_profile_unavailable' using errcode = '42501';
  end if;

  if v_handle = '' or pg_catalog.char_length(v_handle) > 80
      or v_display_name = '' or pg_catalog.char_length(v_display_name) > 120
      or v_experience = '' then
    raise exception 'creator_profile_invalid' using errcode = '22023';
  end if;

  select coalesce(pg_catalog.array_agg(pg_catalog.btrim(value) order by ordinality),
      array[]::text[]) into v_campaign_types
    from pg_catalog.unnest(coalesce(p_campaign_types, array[]::text[]))
      with ordinality as items(value, ordinality);
  select coalesce(pg_catalog.array_agg(pg_catalog.btrim(value) order by ordinality),
      array[]::text[]) into v_niches
    from pg_catalog.unnest(coalesce(p_niches, array[]::text[]))
      with ordinality as items(value, ordinality);
  select coalesce(pg_catalog.array_agg(pg_catalog.btrim(value) order by ordinality),
      array[]::text[]) into v_creative_signature
    from pg_catalog.unnest(coalesce(p_creative_signature, array[]::text[]))
      with ordinality as items(value, ordinality);

  if pg_catalog.cardinality(v_campaign_types) not between 1 and 3
      or exists (select 1 from pg_catalog.unnest(v_campaign_types) x
        where x is null or x not in ('tiktok_shop', 'ugc', 'meta_ads'))
      or (select count(distinct x) from pg_catalog.unnest(v_campaign_types) x)
        <> pg_catalog.cardinality(v_campaign_types)
      or pg_catalog.cardinality(v_niches) not between 1 and 5
      or exists (select 1 from pg_catalog.unnest(v_niches) x where x is null or x = '')
      or (select count(distinct x) from pg_catalog.unnest(v_niches) x)
        <> pg_catalog.cardinality(v_niches)
      or pg_catalog.cardinality(v_creative_signature) not between 3 and 5
      or exists (select 1 from pg_catalog.unnest(v_creative_signature) x
        where x is null or x = '')
      or (select count(distinct x) from pg_catalog.unnest(v_creative_signature) x)
        <> pg_catalog.cardinality(v_creative_signature)
      or pg_catalog.cardinality(coalesce(p_work_example_urls, array[]::text[]))
        not between 3 and 6
      or exists (select 1 from pg_catalog.unnest(
          coalesce(p_work_example_urls, array[]::text[])) x
        where not cosign_private.valid_onboarding_url(x))
      or (p_avatar_path is not null and not exists (
        select 1 from public.profile_media_records media
        where media.profile_id = p_profile_id
          and media.owner_user_id = v_user_id
          and media.bucket_id = 'public-profile-media'
          and media.storage_path = p_avatar_path
      )) then
    raise exception 'creator_profile_invalid' using errcode = '22023';
  end if;

  v_payload := pg_catalog.jsonb_build_object(
    'handle', v_handle, 'display_name', v_display_name,
    'avatar_path', p_avatar_path, 'bio', v_bio, 'experience', v_experience,
    'campaign_types', v_campaign_types, 'niches', v_niches,
    'creative_signature', v_creative_signature,
    'work_example_urls', coalesce(p_work_example_urls, array[]::text[])
  );
  select request.payload, request.result_revision
    into v_saved_payload, v_saved_revision
    from cosign_private.profile_update_requests request
    where request.profile_id = p_profile_id
      and request.actor_user_id = v_user_id and request.request_id = p_request_id;
  if found then
    if v_saved_payload <> v_payload then
      raise exception 'profile_update_request_reused' using errcode = '22023';
    end if;
    return v_saved_revision;
  end if;
  if v_profile.profile_revision <> p_expected_revision then
    raise exception 'profile_changed' using errcode = '40001';
  end if;

  select * into v_details from public.creator_profile_details d
    where d.profile_id = p_profile_id for update;
  if not found then
    raise exception 'creator_profile_unavailable' using errcode = '42501';
  end if;

  if v_profile.handle is distinct from v_handle then v_changed_fields := pg_catalog.array_append(v_changed_fields, 'handle'); end if;
  if v_profile.display_name is distinct from v_display_name then v_changed_fields := pg_catalog.array_append(v_changed_fields, 'display_name'); end if;
  if v_profile.avatar_path is distinct from p_avatar_path then v_changed_fields := pg_catalog.array_append(v_changed_fields, 'avatar_path'); end if;
  if v_profile.bio is distinct from v_bio then v_changed_fields := pg_catalog.array_append(v_changed_fields, 'bio'); end if;
  if v_details.experience is distinct from v_experience then v_changed_fields := pg_catalog.array_append(v_changed_fields, 'experience'); end if;
  if v_details.campaign_types is distinct from v_campaign_types then v_changed_fields := pg_catalog.array_append(v_changed_fields, 'campaign_types'); end if;
  if v_details.niches is distinct from v_niches then v_changed_fields := pg_catalog.array_append(v_changed_fields, 'niches'); end if;
  if v_details.creative_signature is distinct from v_creative_signature then v_changed_fields := pg_catalog.array_append(v_changed_fields, 'creative_signature'); end if;
  if v_details.work_example_urls is distinct from coalesce(p_work_example_urls, array[]::text[]) then v_changed_fields := pg_catalog.array_append(v_changed_fields, 'work_example_urls'); end if;

  v_result_revision := v_profile.profile_revision;
  if pg_catalog.cardinality(v_changed_fields) > 0 then
    v_result_revision := v_result_revision + 1;
    update public.profiles p set
      handle = v_handle, display_name = v_display_name,
      avatar_path = p_avatar_path, bio = v_bio,
      profile_revision = v_result_revision
      where p.id = p_profile_id;
    update public.creator_profile_details d set
      experience = v_experience, campaign_types = v_campaign_types,
      niches = v_niches, creative_signature = v_creative_signature,
      work_example_urls = coalesce(p_work_example_urls, array[]::text[])
      where d.profile_id = p_profile_id;
    insert into public.audit_events (
      actor_user_id, action, subject_type, subject_id, request_id, details
    ) values (
      v_user_id, 'creator_profile_updated', 'profile', p_profile_id,
      p_request_id,
      pg_catalog.jsonb_build_object('changed_fields', to_jsonb(v_changed_fields),
        'revision', v_result_revision)
    );
  end if;

  insert into cosign_private.profile_update_requests (
    profile_id, actor_user_id, request_id, payload, result_revision
  ) values (p_profile_id, v_user_id, p_request_id, v_payload, v_result_revision);
  return v_result_revision;
end;
$$;
revoke all on function public.update_my_creator_profile(
  uuid, bigint, uuid, text, text, text, text, text, text[], text[], text[], text[]
) from public, anon;
grant execute on function public.update_my_creator_profile(
  uuid, bigint, uuid, text, text, text, text, text, text[], text[], text[], text[]
) to authenticated;

create function public.update_my_brand_profile(
  p_profile_id uuid,
  p_expected_revision bigint,
  p_request_id uuid,
  p_handle text,
  p_display_name text,
  p_avatar_path text,
  p_website text,
  p_years_in_business integer,
  p_industry text,
  p_about text,
  p_campaign_types text[],
  p_partnership_goal text
)
returns bigint
language plpgsql security definer set search_path = ''
as $$
declare
  v_user_id uuid := auth.uid();
  v_profile public.profiles%rowtype;
  v_details public.brand_profile_details%rowtype;
  v_saved_payload jsonb;
  v_saved_revision bigint;
  v_payload jsonb;
  v_handle text := pg_catalog.btrim(p_handle);
  v_display_name text := pg_catalog.btrim(p_display_name);
  v_website text := nullif(pg_catalog.btrim(p_website), '');
  v_industry text := pg_catalog.btrim(p_industry);
  v_about text := nullif(pg_catalog.btrim(p_about), '');
  v_partnership_goal text := nullif(pg_catalog.btrim(p_partnership_goal), '');
  v_campaign_types text[];
  v_changed_fields text[] := array[]::text[];
  v_result_revision bigint;
begin
  if v_user_id is null then
    raise exception 'authentication_required' using errcode = '28000';
  end if;
  if p_profile_id is null or p_request_id is null
      or p_expected_revision is null or p_expected_revision < 1 then
    raise exception 'invalid_profile_update_request' using errcode = '22023';
  end if;

  select * into v_profile from public.profiles p
    where p.id = p_profile_id and p.kind = 'brand'
      and p.owner_user_id = v_user_id and p.published_at is not null
    for update;
  if not found or not exists (
    select 1 from public.brand_workspaces workspace
    join public.brand_memberships membership
      on membership.workspace_id = workspace.id
        and membership.user_id = v_user_id
        and membership.role = 'owner' and membership.revoked_at is null
    where workspace.profile_id = p_profile_id
      and workspace.created_by_user_id = v_user_id
  ) then
    raise exception 'brand_profile_unavailable' using errcode = '42501';
  end if;

  if v_handle = '' or pg_catalog.char_length(v_handle) > 80
      or v_display_name = '' or pg_catalog.char_length(v_display_name) > 120
      or p_avatar_path is null or pg_catalog.btrim(p_avatar_path) = ''
      or p_years_in_business is null or p_years_in_business < 0
      or v_industry = '' then
    raise exception 'brand_profile_invalid' using errcode = '22023';
  end if;
  if v_website is not null and not cosign_private.valid_onboarding_url(v_website) then
    raise exception 'brand_profile_invalid' using errcode = '22023';
  end if;
  if not exists (
    select 1 from public.profile_media_records media
    where media.profile_id = p_profile_id and media.owner_user_id = v_user_id
      and media.bucket_id = 'brand-public-media'
      and media.storage_path = p_avatar_path
  ) then
    raise exception 'brand_profile_invalid' using errcode = '22023';
  end if;

  select coalesce(pg_catalog.array_agg(pg_catalog.btrim(value) order by ordinality),
      array[]::text[]) into v_campaign_types
    from pg_catalog.unnest(coalesce(p_campaign_types, array[]::text[]))
      with ordinality as items(value, ordinality);
  if pg_catalog.cardinality(v_campaign_types) not between 1 and 3
      or exists (select 1 from pg_catalog.unnest(v_campaign_types) x
        where x is null or x not in ('tiktok_shop', 'ugc', 'meta_ads'))
      or (select count(distinct x) from pg_catalog.unnest(v_campaign_types) x)
        <> pg_catalog.cardinality(v_campaign_types) then
    raise exception 'brand_profile_invalid' using errcode = '22023';
  end if;

  v_payload := pg_catalog.jsonb_build_object(
    'handle', v_handle, 'display_name', v_display_name,
    'avatar_path', p_avatar_path, 'website', v_website,
    'years_in_business', p_years_in_business, 'industry', v_industry,
    'about', v_about, 'campaign_types', v_campaign_types,
    'partnership_goal', v_partnership_goal
  );
  select request.payload, request.result_revision
    into v_saved_payload, v_saved_revision
    from cosign_private.profile_update_requests request
    where request.profile_id = p_profile_id
      and request.actor_user_id = v_user_id and request.request_id = p_request_id;
  if found then
    if v_saved_payload <> v_payload then
      raise exception 'profile_update_request_reused' using errcode = '22023';
    end if;
    return v_saved_revision;
  end if;
  if v_profile.profile_revision <> p_expected_revision then
    raise exception 'profile_changed' using errcode = '40001';
  end if;

  select * into v_details from public.brand_profile_details d
    where d.profile_id = p_profile_id for update;
  if not found then
    raise exception 'brand_profile_unavailable' using errcode = '42501';
  end if;

  if v_profile.handle is distinct from v_handle then v_changed_fields := pg_catalog.array_append(v_changed_fields, 'handle'); end if;
  if v_profile.display_name is distinct from v_display_name then v_changed_fields := pg_catalog.array_append(v_changed_fields, 'display_name'); end if;
  if v_profile.avatar_path is distinct from p_avatar_path then v_changed_fields := pg_catalog.array_append(v_changed_fields, 'avatar_path'); end if;
  if v_profile.bio is distinct from v_about or v_details.about is distinct from v_about then v_changed_fields := pg_catalog.array_append(v_changed_fields, 'about'); end if;
  if v_details.website is distinct from v_website then v_changed_fields := pg_catalog.array_append(v_changed_fields, 'website'); end if;
  if v_details.years_in_business is distinct from p_years_in_business then v_changed_fields := pg_catalog.array_append(v_changed_fields, 'years_in_business'); end if;
  if v_details.industry is distinct from v_industry then v_changed_fields := pg_catalog.array_append(v_changed_fields, 'industry'); end if;
  if v_details.campaign_types is distinct from v_campaign_types then v_changed_fields := pg_catalog.array_append(v_changed_fields, 'campaign_types'); end if;
  if v_details.partnership_goal is distinct from v_partnership_goal then v_changed_fields := pg_catalog.array_append(v_changed_fields, 'partnership_goal'); end if;

  v_result_revision := v_profile.profile_revision;
  if pg_catalog.cardinality(v_changed_fields) > 0 then
    v_result_revision := v_result_revision + 1;
    update public.profiles p set
      handle = v_handle, display_name = v_display_name,
      avatar_path = p_avatar_path, bio = v_about,
      profile_revision = v_result_revision
      where p.id = p_profile_id;
    update public.brand_profile_details d set
      website = v_website, years_in_business = p_years_in_business,
      industry = v_industry, about = v_about,
      campaign_types = v_campaign_types,
      partnership_goal = v_partnership_goal
      where d.profile_id = p_profile_id;
    insert into public.audit_events (
      actor_user_id, action, subject_type, subject_id, request_id, details
    ) values (
      v_user_id, 'brand_profile_updated', 'profile', p_profile_id,
      p_request_id,
      pg_catalog.jsonb_build_object('changed_fields', to_jsonb(v_changed_fields),
        'revision', v_result_revision)
    );
  end if;

  insert into cosign_private.profile_update_requests (
    profile_id, actor_user_id, request_id, payload, result_revision
  ) values (p_profile_id, v_user_id, p_request_id, v_payload, v_result_revision);
  return v_result_revision;
end;
$$;
revoke all on function public.update_my_brand_profile(
  uuid, bigint, uuid, text, text, text, text, integer, text, text, text[], text
) from public, anon;
grant execute on function public.update_my_brand_profile(
  uuid, bigint, uuid, text, text, text, text, integer, text, text, text[], text
) to authenticated;

comment on column public.profiles.profile_revision is
  'Private optimistic concurrency token returned only by owner profile-editor RPCs.';
comment on table cosign_private.profile_update_requests is
  'Private idempotency payloads for authenticated owner profile edits.';
