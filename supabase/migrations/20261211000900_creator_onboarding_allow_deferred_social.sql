-- Allow Creators to finish onboarding without a pre-linked verified social account.
-- Forward intent: Creators can complete onboarding and reach Creator Desk when social
-- OAuth linking is deferred or unavailable, while keeping all profile/draft/ownership/
-- idempotency checks and all downstream campaign-application & payout social-verification
-- gates intact.
-- Backfill: none.
-- RLS / grants: unchanged; re-assert function execute grants for authenticated only.
-- Repair: correct via forward migration.

create or replace function public.complete_creator_onboarding(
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

revoke all on function public.complete_creator_onboarding(uuid, bigint, uuid)
  from public, anon;
grant execute on function public.complete_creator_onboarding(uuid, bigint, uuid)
  to authenticated;
