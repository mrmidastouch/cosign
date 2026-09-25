-- Forward intent: require actual work-email verification before Brand
-- publication. Only a trusted server worker may record proof after checking
-- a delivered challenge. Sending an email alone is never verification.
-- Existing data: no backfill; the connected project has no Brand profiles.
-- RLS/grants: private proof table has no client grants or policies. Only
-- service_role may call the recording RPC; owners can read a Boolean status.
-- Repair: if delivery is unavailable, leave drafts unpublished and retry the
-- email flow. Never insert a proof merely to bypass completion.
-- Test: supabase/tests/brand_work_email_verification.sql.

create table cosign_private.brand_work_email_verifications (
  profile_id uuid not null,
  profile_kind public.cosign_profile_kind not null default 'brand'
    check (profile_kind = 'brand'),
  owner_user_id uuid not null,
  verified_email text not null
    check (
      verified_email = pg_catalog.lower(pg_catalog.btrim(verified_email))
      and verified_email ~* '^[^[:space:]@]+@[^[:space:]@]+[.][^[:space:]@]+$'
    ),
  verification_id uuid not null unique,
  verified_at timestamptz not null default now(),
  primary key (profile_id, verified_email),
  constraint brand_work_email_verifications_profile_fk
    foreign key (profile_id, profile_kind, owner_user_id)
    references public.profiles (id, kind, owner_user_id) on delete cascade
);
alter table cosign_private.brand_work_email_verifications enable row level security;
revoke all on cosign_private.brand_work_email_verifications
  from public, anon, authenticated;

create function public.record_brand_work_email_verification(
  p_profile_id uuid,
  p_email text,
  p_verification_id uuid
)
returns uuid
language plpgsql security definer set search_path = ''
as $$
declare
  v_profile public.profiles%rowtype;
  v_draft_email text;
  v_email text := pg_catalog.lower(pg_catalog.btrim(p_email));
begin
  if p_profile_id is null or p_email is null or p_verification_id is null
      or v_email !~* '^[^[:space:]@]+@[^[:space:]@]+[.][^[:space:]@]+$' then
    raise exception 'invalid_email_verification_request' using errcode = '22023';
  end if;

  select * into v_profile from public.profiles
    where id = p_profile_id and kind = 'brand' and published_at is null
    for update;
  if not found then
    raise exception 'brand_profile_unavailable' using errcode = '42501';
  end if;
  select work_email into v_draft_email from public.brand_onboarding_drafts
    where profile_id = p_profile_id and owner_user_id = v_profile.owner_user_id
    for update;
  if not found or v_draft_email is null
      or pg_catalog.lower(pg_catalog.btrim(v_draft_email)) <> v_email then
    raise exception 'brand_work_email_changed' using errcode = '22023';
  end if;

  insert into cosign_private.brand_work_email_verifications (
    profile_id, owner_user_id, verified_email, verification_id
  ) values (
    p_profile_id, v_profile.owner_user_id, v_email, p_verification_id
  ) on conflict (profile_id, verified_email) do nothing;
  if found then
    insert into public.audit_events (
      actor_user_id, action, subject_type, subject_id, request_id, details
    ) values (
      null, 'brand_work_email_verified', 'profile', p_profile_id,
      p_verification_id,
      pg_catalog.jsonb_build_object('verification_method', 'email_link')
    );
  end if;
  return p_profile_id;
end;
$$;
revoke all on function public.record_brand_work_email_verification(uuid, text, uuid)
  from public, anon, authenticated;
grant execute on function public.record_brand_work_email_verification(uuid, text, uuid)
  to service_role;

create function public.brand_work_email_is_verified(p_profile_id uuid)
returns boolean
language plpgsql stable security definer set search_path = ''
as $$
declare
  v_user_id uuid := auth.uid();
  v_email text;
begin
  if v_user_id is null then
    raise exception 'authentication_required' using errcode = '28000';
  end if;
  if not exists (
    select 1 from public.profiles p where p.id = p_profile_id
      and p.kind = 'brand' and p.owner_user_id = v_user_id
  ) then
    raise exception 'brand_profile_unavailable' using errcode = '42501';
  end if;
  select d.work_email into v_email from public.brand_onboarding_drafts d
    where d.profile_id = p_profile_id and d.owner_user_id = v_user_id;
  return v_email is not null and exists (
    select 1 from cosign_private.brand_work_email_verifications v
    where v.profile_id = p_profile_id and v.owner_user_id = v_user_id
      and v.verified_email = pg_catalog.lower(pg_catalog.btrim(v_email))
  );
end;
$$;
revoke all on function public.brand_work_email_is_verified(uuid)
  from public, anon;
grant execute on function public.brand_work_email_is_verified(uuid)
  to authenticated;

create or replace function public.complete_brand_onboarding(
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
  v_about text;
  v_goal text;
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
      or not exists (
        select 1 from cosign_private.brand_work_email_verifications v
        where v.profile_id = p_profile_id and v.owner_user_id = v_user_id
          and v.verified_email = pg_catalog.lower(pg_catalog.btrim(v_draft.work_email))
      )
      or v_draft.years_in_business is null
      or v_draft.industry is null or pg_catalog.btrim(v_draft.industry) = ''
      or pg_catalog.cardinality(v_draft.campaign_types) < 1
      or pg_catalog.cardinality(v_draft.campaign_types) <>
         (select count(distinct x) from pg_catalog.unnest(v_draft.campaign_types) x)
      or (v_draft.website is not null
          and pg_catalog.btrim(v_draft.website) <> ''
          and not cosign_private.valid_onboarding_url(v_draft.website)) then
    raise exception 'brand_onboarding_incomplete' using errcode = '22023';
  end if;

  v_about := nullif(pg_catalog.btrim(v_draft.about), '');
  v_goal := nullif(pg_catalog.btrim(v_draft.partnership_goal), '');
  insert into public.brand_profile_details (
    profile_id, website, years_in_business, industry, about,
    campaign_types, partnership_goal
  ) values (
    p_profile_id, nullif(pg_catalog.btrim(v_draft.website), ''),
    v_draft.years_in_business, pg_catalog.btrim(v_draft.industry),
    v_about, v_draft.campaign_types, v_goal
  );
  update public.brand_workspaces set contact_email = pg_catalog.btrim(v_draft.work_email)
    where id = v_workspace_id;
  update public.profiles set avatar_path = v_draft.logo_path,
      bio = v_about, published_at = now(), completion_request_id = p_request_id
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

revoke all on function public.complete_brand_onboarding(uuid, bigint, uuid)
  from public, anon;
grant execute on function public.complete_brand_onboarding(uuid, bigint, uuid)
  to authenticated;
