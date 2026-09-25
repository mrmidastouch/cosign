-- Forward intent: align Brand completion with REF-052, where About is optional.
-- Existing data: no backfill; existing non-null descriptions remain intact.
-- RLS/grants: unchanged. The completion RPC keeps owner, revision, logo,
-- validation, idempotency, and audit checks. No new client write grant.
-- Indexes/performance: unchanged; the completion path has the same lookups.
-- Repair: a future migration can restore a required description only after a
-- founder decision and backfill. Do not discard published Brand profiles.
-- Test: supabase/tests/brand_optional_about.sql.

alter table public.brand_profile_details alter column about drop not null;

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

  v_about := nullif(pg_catalog.btrim(v_draft.about), '');
  insert into public.brand_profile_details (
    profile_id, website, years_in_business, industry, about,
    campaign_types, partnership_goal
  ) values (
    p_profile_id, nullif(pg_catalog.btrim(v_draft.website), ''),
    v_draft.years_in_business, pg_catalog.btrim(v_draft.industry),
    v_about, v_draft.campaign_types,
    pg_catalog.btrim(v_draft.partnership_goal)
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
