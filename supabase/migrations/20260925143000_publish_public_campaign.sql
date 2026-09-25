-- First publication of one public Brand campaign draft.
-- Forward intent: make a validated immutable version visible on Board, while
-- leaving later published-brief edits and private rank-gated invites separate.
-- Backfill: none. Existing draft and published rows retain their current state.
-- RLS: no table write grants; active Brand owners use one constrained RPC.
-- Retry: actor/request key returns the original version for identical input.
-- Repair: forward migration; never erase published versions or audit history.
-- Test: supabase/tests/publish_public_campaign.sql.

create table cosign_private.campaign_publish_requests (
  actor_user_id uuid not null references auth.users (id) on delete restrict,
  request_id uuid not null,
  campaign_id uuid not null references public.campaigns (id) on delete restrict,
  input jsonb not null check (jsonb_typeof(input) = 'object'),
  published_version integer not null check (published_version > 0),
  created_at timestamptz not null default now(),
  primary key (actor_user_id, request_id)
);
alter table cosign_private.campaign_publish_requests enable row level security;
revoke all on cosign_private.campaign_publish_requests
  from public, anon, authenticated;

create function public.publish_public_campaign(
  p_campaign_id uuid,
  p_expected_version integer,
  p_request_id uuid
)
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_actor uuid := auth.uid();
  v_campaign public.campaigns%rowtype;
  v_version public.campaign_versions%rowtype;
  v_prior cosign_private.campaign_publish_requests%rowtype;
  v_workspace public.brand_workspaces%rowtype;
  v_input jsonb := pg_catalog.jsonb_build_object(
    'campaign_id', p_campaign_id, 'expected_version', p_expected_version
  );
  v_image_count integer;
begin
  if v_actor is null then
    raise exception 'authentication_required' using errcode = '28000';
  end if;
  if p_campaign_id is null or p_expected_version is null
      or p_expected_version < 1 or p_request_id is null then
    raise exception 'invalid_campaign_publish_request' using errcode = '22023';
  end if;

  -- Serialize reuse of one request ID across campaigns and lock the selected
  -- campaign so a simultaneous save or publish cannot change its version.
  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(
    'cosign:campaign:publish:' || v_actor::text || ':' || p_request_id::text, 0
  ));
  select * into v_campaign from public.campaigns campaign
    where campaign.id = p_campaign_id for update;
  if v_campaign.id is null then
    raise exception 'campaign_unavailable' using errcode = '42501';
  end if;
  if not exists (
    select 1 from public.brand_memberships membership
    where membership.workspace_id = v_campaign.brand_workspace_id
      and membership.user_id = v_actor
      and membership.role = 'owner' and membership.revoked_at is null
  ) then
    raise exception 'campaign_workspace_forbidden' using errcode = '42501';
  end if;

  select * into v_prior from cosign_private.campaign_publish_requests prior
    where prior.actor_user_id = v_actor and prior.request_id = p_request_id;
  if v_prior.request_id is not null then
    if v_prior.campaign_id <> p_campaign_id or v_prior.input <> v_input then
      raise exception 'campaign_request_conflict' using errcode = '23505';
    end if;
    return v_prior.published_version;
  end if;

  -- Private invite-only publication needs a rank eligibility contract, which
  -- is still an explicit open decision. Already-published edits have their own
  -- version and application-history implications; this RPC is first publish.
  if v_campaign.visibility <> 'public' or v_campaign.state <> 'draft'
      or v_campaign.published_version is not null then
    raise exception 'campaign_not_publishable' using errcode = '55000';
  end if;
  if v_campaign.latest_version <> p_expected_version then
    raise exception 'campaign_version_conflict' using errcode = 'P0001';
  end if;

  select * into v_workspace from public.brand_workspaces workspace
    where workspace.id = v_campaign.brand_workspace_id;
  if v_workspace.id is null or v_workspace.contact_email is null
      or not exists (
        select 1 from public.profiles brand
        join public.brand_profile_details details
          on details.profile_id = brand.id
        where brand.id = v_workspace.profile_id
          and brand.kind = 'brand' and brand.published_at is not null
      ) or not exists (
        select 1 from cosign_private.brand_work_email_verifications proof
        where proof.profile_id = v_workspace.profile_id
          and proof.verified_email = pg_catalog.lower(
            pg_catalog.btrim(v_workspace.contact_email)
          )
      ) then
    raise exception 'brand_not_verified_for_publication' using errcode = '42501';
  end if;

  select * into v_version from public.campaign_versions version
    where version.campaign_id = p_campaign_id
      and version.version = p_expected_version
      and version.kind = v_campaign.kind;
  if v_version.campaign_id is null
      or nullif(pg_catalog.btrim(v_version.title), '') is null
      or nullif(pg_catalog.btrim(v_version.brief), '') is null
      or nullif(pg_catalog.btrim(v_version.deliverables_summary), '') is null
      or (
        coalesce(v_version.flat_pay_minor, 0) = 0
        and nullif(pg_catalog.btrim(v_version.commission_terms), '') is null
        and nullif(pg_catalog.btrim(v_version.product_terms), '') is null
        and nullif(pg_catalog.btrim(v_version.reimbursement_terms), '') is null
      )
      or (v_version.due_at is not null and v_version.due_at <= now())
      or (v_campaign.applications_close_at is not null
        and v_campaign.applications_close_at <= now()) then
    raise exception 'campaign_brief_incomplete' using errcode = '22023';
  end if;

  case v_campaign.kind
    when 'tiktok_shop' then
      if not exists (
        select 1 from public.campaign_shop_details detail
        where detail.campaign_id = p_campaign_id
          and detail.version = p_expected_version
          and nullif(pg_catalog.btrim(detail.product_name), '') is not null
          and detail.shop_product_url ~* '^https?://[^[:space:]/]+(/[^[:space:]]*)?$'
      ) then
        raise exception 'shop_campaign_details_incomplete' using errcode = '22023';
      end if;
      select count(*) into v_image_count from public.campaign_shop_images image
        where image.campaign_id = p_campaign_id
          and image.version = p_expected_version;
      if v_image_count < 3 or v_image_count > 10
          or (select count(distinct image.storage_path)
              from public.campaign_shop_images image
              where image.campaign_id = p_campaign_id
                and image.version = p_expected_version) <> v_image_count
          or exists (
            select 1 from public.campaign_shop_images image
            where image.campaign_id = p_campaign_id
              and image.version = p_expected_version
              and not exists (
                select 1 from public.campaign_shop_media_records media
                where media.campaign_id = p_campaign_id
                  and media.storage_path = image.storage_path
                  and exists (
                    select 1 from storage.objects object
                    where object.bucket_id = media.bucket_id
                      and object.name = pg_catalog.substr(media.storage_path,
                        pg_catalog.length(media.bucket_id) + 2)
                      and object.owner_id = media.owner_user_id::text
                      and object.metadata->>'mimetype' in (
                        'image/jpeg', 'image/png', 'image/webp'
                      )
                  )
              )
          ) then
        raise exception 'shop_campaign_images_incomplete' using errcode = '22023';
      end if;
    when 'ugc' then
      if not exists (
        select 1 from public.campaign_ugc_details detail
        where detail.campaign_id = p_campaign_id
          and detail.version = p_expected_version
          and nullif(pg_catalog.btrim(detail.posting_model), '') is not null
          and nullif(pg_catalog.btrim(detail.usage_terms), '') is not null
      ) then
        raise exception 'ugc_campaign_details_incomplete' using errcode = '22023';
      end if;
    when 'meta_ads' then
      if not exists (
        select 1 from public.campaign_meta_ads_details detail
        where detail.campaign_id = p_campaign_id
          and detail.version = p_expected_version
          and nullif(pg_catalog.btrim(detail.creative_scope), '') is not null
          and nullif(pg_catalog.btrim(detail.usage_terms), '') is not null
      ) then
        raise exception 'meta_campaign_details_incomplete' using errcode = '22023';
      end if;
  end case;

  update public.campaigns set state = 'published',
      published_version = p_expected_version,
      published_at = now(), application_intake = 'open'
    where id = p_campaign_id and latest_version = p_expected_version
      and published_version is null and state = 'draft';
  if not found then
    raise exception 'campaign_version_conflict' using errcode = 'P0001';
  end if;
  insert into cosign_private.campaign_publish_requests (
    actor_user_id, request_id, campaign_id, input, published_version
  ) values (v_actor, p_request_id, p_campaign_id, v_input, p_expected_version);
  insert into public.audit_events (
    actor_user_id, action, subject_type, subject_id, request_id, details
  ) values (
    v_actor, 'campaign_published', 'campaign', p_campaign_id, p_request_id,
    pg_catalog.jsonb_build_object('version', p_expected_version)
  );
  return p_expected_version;
end;
$$;
revoke execute on function public.publish_public_campaign(uuid, integer, uuid)
  from public, anon;
grant execute on function public.publish_public_campaign(uuid, integer, uuid)
  to authenticated;
