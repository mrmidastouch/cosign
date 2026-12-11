-- Complete private campaign publication and direct invitation. Invite-only
-- briefs stay out of public reads and cannot accept applications. A Brand may
-- send them only to Creators whose current server-verified rank qualifies.

begin;

create function cosign_private.creator_has_private_campaign_access(
  p_creator_user_id uuid
)
returns boolean
language sql stable security definer set search_path = ''
as $$
  with balance as (
    select coalesce(sum(entry.amount), 0)::bigint as credits
    from cosign_private.creator_credit_ledger_entries entry
    join lateral (
      select event.state
      from cosign_private.creator_credit_ledger_events event
      where event.entry_id = entry.entry_id
      order by event.event_id desc
      limit 1
    ) latest on latest.state = 'posted'
    where entry.creator_user_id = p_creator_user_id
  )
  select exists (
    select 1
    from balance
    join cosign_private.creator_rank_milestones milestone on true
    where milestone.active
      and milestone.private_campaign_access
      and milestone.credits_required <= balance.credits
  );
$$;
revoke all on function cosign_private.creator_has_private_campaign_access(uuid)
  from public, anon, authenticated, service_role;

create function public.get_brand_creator_invite_eligibility(
  p_workspace_id uuid,
  p_creator_profile_id uuid
)
returns jsonb
language plpgsql stable security definer set search_path = ''
as $$
declare
  v_actor uuid := auth.uid();
  v_creator_user_id uuid;
  v_balance bigint;
  v_rank cosign_private.creator_rank_milestones%rowtype;
begin
  if v_actor is null then
    raise exception 'authentication_required' using errcode = '28000';
  end if;
  if p_workspace_id is null or p_creator_profile_id is null then
    raise exception 'invalid_creator_invite_eligibility_query' using errcode = '22023';
  end if;
  if not exists (
    select 1 from public.brand_memberships membership
    join public.brand_workspaces workspace on workspace.id = membership.workspace_id
    join public.profiles brand on brand.id = workspace.profile_id
    where membership.workspace_id = p_workspace_id
      and membership.user_id = v_actor
      and membership.revoked_at is null
      and brand.kind = 'brand' and brand.published_at is not null
  ) then
    raise exception 'brand_discovery_unavailable' using errcode = '42501';
  end if;

  select account.user_id into v_creator_user_id
    from public.creator_accounts account
    join public.profiles creator on creator.id = account.profile_id
    join public.creator_profile_details details on details.profile_id = creator.id
    where creator.id = p_creator_profile_id
      and creator.owner_user_id = account.user_id
      and creator.kind = 'creator'
      and creator.published_at is not null
      and account.onboarding_state = 'complete';
  if v_creator_user_id is null then
    raise exception 'creator_outreach_unavailable' using errcode = '42501';
  end if;

  select coalesce(sum(entry.amount), 0)::bigint into v_balance
    from cosign_private.creator_credit_ledger_entries entry
    join lateral (
      select event.state
      from cosign_private.creator_credit_ledger_events event
      where event.entry_id = entry.entry_id
      order by event.event_id desc
      limit 1
    ) latest on latest.state = 'posted'
    where entry.creator_user_id = v_creator_user_id;
  select * into v_rank
    from cosign_private.creator_rank_milestones milestone
    where milestone.active and milestone.credits_required <= v_balance
    order by milestone.credits_required desc, milestone.sort_order desc
    limit 1;

  return pg_catalog.jsonb_build_object(
    'rank_name', v_rank.display_name,
    'private_campaign_access', coalesce(v_rank.private_campaign_access, false)
  );
end;
$$;
revoke all on function public.get_brand_creator_invite_eligibility(uuid, uuid)
  from public, anon, authenticated;
grant execute on function public.get_brand_creator_invite_eligibility(uuid, uuid)
  to authenticated;

-- Older invite-only drafts predate this invariant. Close their public intake
-- before validating the rule; they were never meant to be application listings.
update public.campaigns
  set application_intake = 'closed'
  where visibility = 'invite_only' and application_intake <> 'closed';

-- Application intake is structurally closed for private campaigns.
alter table public.campaigns
  add constraint campaigns_invite_only_intake_closed
  check (visibility <> 'invite_only' or application_intake = 'closed') not valid;
alter table public.campaigns
  validate constraint campaigns_invite_only_intake_closed;

-- Rank-gated private publication reuses the same version validation and
-- idempotency rules as public publishing, but never opens applications.
create or replace function public.publish_invite_only_campaign(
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
  v_first_publication boolean;
  v_previous_published_version integer;
begin
  if v_actor is null then
    raise exception 'authentication_required' using errcode = '28000';
  end if;
  if p_campaign_id is null or p_expected_version is null
      or p_expected_version < 1 or p_request_id is null then
    raise exception 'invalid_campaign_publish_request' using errcode = '22023';
  end if;

  -- Serialize reuse of one request ID across campaigns and lock the selected
  -- campaign so a simultaneous save or publication cannot move its version.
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

  if v_campaign.visibility <> 'invite_only' then
    raise exception 'campaign_not_invite_only' using errcode = '55000';
  end if;
  if not exists (
    select 1 from cosign_private.creator_rank_milestones milestone
    where milestone.active and milestone.private_campaign_access
  ) then
    raise exception 'private_campaign_access_unavailable' using errcode = '55000';
  end if;
  v_first_publication := v_campaign.published_version is null;
  v_previous_published_version := v_campaign.published_version;
  if (v_first_publication and v_campaign.state <> 'draft')
      or (not v_first_publication and v_campaign.state <> 'published') then
    raise exception 'campaign_not_publishable' using errcode = '55000';
  end if;
  if not v_first_publication
      and p_expected_version <= v_campaign.published_version then
    raise exception 'campaign_version_not_newer' using errcode = '55000';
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

  if v_first_publication then
    update public.campaigns set state = 'published',
        published_version = p_expected_version,
        published_at = now(), application_intake = 'closed'
      where id = p_campaign_id and latest_version = p_expected_version
        and published_version is null and state = 'draft';
  else
    update public.campaigns set
        published_version = p_expected_version,
        published_at = now(), application_intake = 'closed'
      where id = p_campaign_id and latest_version = p_expected_version
        and published_version = v_previous_published_version
        and state = 'published';
  end if;
  if not found then
    raise exception 'campaign_version_conflict' using errcode = 'P0001';
  end if;

  insert into cosign_private.campaign_publish_requests (
    actor_user_id, request_id, campaign_id, input, published_version
  ) values (v_actor, p_request_id, p_campaign_id, v_input, p_expected_version);
  insert into public.audit_events (
    actor_user_id, action, subject_type, subject_id, request_id, details
  ) values (
    v_actor,
    case when v_first_publication then 'invite_only_campaign_published'
      else 'invite_only_campaign_listing_updated' end,
    'campaign', p_campaign_id, p_request_id,
    pg_catalog.jsonb_build_object(
      'version', p_expected_version,
      'previous_published_version', v_previous_published_version
    )
  );
  return p_expected_version;
end;
$$;
revoke all on function public.publish_invite_only_campaign(uuid, integer, uuid)
  from public, anon, authenticated;
grant execute on function public.publish_invite_only_campaign(uuid, integer, uuid)
  to authenticated;

-- Private outreach still creates the same immutable deal snapshot and
-- notification, with eligibility checked at send time by the ledger.
create or replace function public.send_campaign_outreach_offer(
  p_expected_actor_id uuid,
  p_workspace_id uuid,
  p_campaign_id uuid,
  p_expected_version integer,
  p_creator_profile_id uuid,
  p_request_id uuid,
  p_message_id uuid,
  p_message text
)
returns uuid
language plpgsql security definer set search_path = ''
as $$
declare
  v_actor uuid := auth.uid();
  v_campaign public.campaigns%rowtype;
  v_creator_user_id uuid;
  v_version public.campaign_versions%rowtype;
  v_category jsonb;
  v_examples jsonb;
  v_shop_images jsonb;
  v_offer_id uuid;
  v_deal_id uuid;
  v_thread_id uuid;
  v_body text := pg_catalog.regexp_replace(
    p_message, '^[[:space:]]+|[[:space:]]+$', '', 'g');
  v_prior cosign_private.campaign_outreach_requests%rowtype;
  v_prior_message public.deal_private_messages%rowtype;
begin
  if v_actor is null then
    raise exception 'authentication_required' using errcode = '28000';
  end if;
  if p_expected_actor_id is null or p_expected_actor_id <> v_actor then
    raise exception 'campaign_outreach_actor_mismatch' using errcode = '42501';
  end if;
  if p_workspace_id is null or p_campaign_id is null
      or p_expected_version is null or p_expected_version < 1
      or p_creator_profile_id is null or p_request_id is null
      or p_message_id is null or p_message is null
      or pg_catalog.char_length(p_message) > 4000
      or pg_catalog.char_length(v_body) < 1 then
    raise exception 'invalid_campaign_outreach' using errcode = '22023';
  end if;

  -- Serialize outreach, application acceptance, and campaign state edits.
  select * into v_campaign from public.campaigns campaign
    where campaign.id = p_campaign_id for update;
  if v_campaign.id is null or v_campaign.brand_workspace_id <> p_workspace_id
      or not exists (
        select 1 from public.brand_memberships membership
        where membership.workspace_id = p_workspace_id
          and membership.user_id = v_actor
          and membership.revoked_at is null
      ) or not exists (
        select 1 from public.brand_workspaces workspace
        join public.profiles brand on brand.id = workspace.profile_id
        where workspace.id = p_workspace_id
          and brand.kind = 'brand' and brand.published_at is not null
      ) then
    raise exception 'campaign_outreach_unavailable' using errcode = '42501';
  end if;

  select * into v_prior from cosign_private.campaign_outreach_requests request
    where request.actor_user_id = v_actor
      and request.request_id = p_request_id;
  if v_prior.request_id is not null then
    select * into v_prior_message from public.deal_private_messages message
      where message.id = v_prior.message_id;
    if v_prior.campaign_id <> p_campaign_id
        or v_prior.campaign_version <> p_expected_version
        or v_prior.creator_profile_id <> p_creator_profile_id
        or v_prior.message_id <> p_message_id
        or v_prior_message.deal_id <> v_prior.deal_id
        or v_prior_message.sender_user_id <> v_actor
        or v_prior_message.body <> v_body
        or not exists (select 1 from public.deals deal
          where deal.id = v_prior.deal_id
            and deal.outreach_offer_id = v_prior.offer_id) then
      raise exception 'campaign_outreach_request_conflict'
        using errcode = '23505';
    end if;
    return v_prior.deal_id;
  end if;

  if v_campaign.visibility not in ('public', 'invite_only')
      or v_campaign.state <> 'published'
      or v_campaign.published_version <> p_expected_version
      or v_campaign.published_at is null then
    raise exception 'campaign_outreach_not_available' using errcode = '55000';
  end if;
  if exists (select 1 from public.deal_private_messages message
      where message.id = p_message_id) then
    raise exception 'campaign_outreach_request_conflict'
      using errcode = '23505';
  end if;

  select account.user_id into v_creator_user_id
    from public.creator_accounts account
    join public.profiles creator on creator.id = account.profile_id
    join public.creator_profile_details details
      on details.profile_id = creator.id
    where creator.id = p_creator_profile_id
      and creator.owner_user_id = account.user_id
      and creator.kind = 'creator' and creator.published_at is not null
      and account.onboarding_state = 'complete';
  if v_creator_user_id is null then
    raise exception 'creator_outreach_unavailable' using errcode = '42501';
  end if;
  if v_campaign.visibility = 'invite_only'
      and not cosign_private.creator_has_private_campaign_access(v_creator_user_id) then
    raise exception 'creator_not_eligible_for_private_campaign'
      using errcode = '42501';
  end if;
  if exists (select 1 from public.campaign_outreach_offers offer
      where offer.campaign_id = p_campaign_id
        and offer.creator_profile_id = p_creator_profile_id
        and offer.state <> 'withdrawn_pre_start')
      or exists (select 1 from public.deals deal
        where deal.campaign_id = p_campaign_id
          and deal.creator_user_id = v_creator_user_id
          and deal.stage not in ('completed', 'read_only_archive'))
      or exists (select 1 from public.campaign_applications application
        where application.campaign_id = p_campaign_id
          and application.creator_profile_id = p_creator_profile_id
          and application.state in ('submitted', 'under_review', 'accepted')) then
    raise exception 'creator_campaign_already_in_progress'
      using errcode = '55000';
  end if;

  select * into v_version from public.campaign_versions version
    where version.campaign_id = p_campaign_id
      and version.version = p_expected_version;
  if v_version.campaign_id is null then
    raise exception 'campaign_brief_unavailable' using errcode = '55000';
  end if;
  case v_version.kind
    when 'tiktok_shop' then
      select pg_catalog.to_jsonb(detail) - 'campaign_id' - 'version' - 'kind'
        into v_category from public.campaign_shop_details detail
        where detail.campaign_id = p_campaign_id
          and detail.version = p_expected_version;
    when 'ugc' then
      select pg_catalog.to_jsonb(detail) - 'campaign_id' - 'version' - 'kind'
        into v_category from public.campaign_ugc_details detail
        where detail.campaign_id = p_campaign_id
          and detail.version = p_expected_version;
    when 'meta_ads' then
      select pg_catalog.to_jsonb(detail) - 'campaign_id' - 'version' - 'kind'
        into v_category from public.campaign_meta_ads_details detail
        where detail.campaign_id = p_campaign_id
          and detail.version = p_expected_version;
  end case;
  if v_category is null then
    raise exception 'campaign_brief_unavailable' using errcode = '55000';
  end if;
  select coalesce(pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
      'position', example.position,
      'reference_url', example.reference_url,
      'note', example.note
    ) order by example.position), '[]'::jsonb)
    into v_examples from public.campaign_examples example
    where example.campaign_id = p_campaign_id
      and example.version = p_expected_version;
  select coalesce(pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
      'position', image.position, 'storage_path', image.storage_path
    ) order by image.position), '[]'::jsonb)
    into v_shop_images from public.campaign_shop_images image
    where image.campaign_id = p_campaign_id
      and image.version = p_expected_version;

  insert into public.campaign_outreach_offers (
    campaign_id, campaign_version, brand_workspace_id,
    creator_user_id, creator_profile_id, state, created_by_user_id,
    initial_message_id
  ) values (
    p_campaign_id, p_expected_version, p_workspace_id,
    v_creator_user_id, p_creator_profile_id, 'sent', v_actor,
    p_message_id
  ) returning id into v_offer_id;
  insert into public.deals (
    application_id, outreach_offer_id, campaign_id, campaign_version,
    brand_workspace_id, creator_user_id, creator_profile_id, stage,
    current_contract_version, accepted_by_user_id
  ) values (
    null, v_offer_id, p_campaign_id, p_expected_version,
    p_workspace_id, v_creator_user_id, p_creator_profile_id,
    'accepted_or_outreach', 1, v_actor
  ) returning id into v_deal_id;
  insert into public.contract_versions (
    deal_id, version, state, commercial_terms, created_by_user_id
  ) values (
    v_deal_id, 1, 'draft_generated',
    pg_catalog.jsonb_build_object(
      'campaign_id', p_campaign_id,
      'campaign_version', v_version.version,
      'kind', v_version.kind,
      'title', v_version.title,
      'brief', v_version.brief,
      'requirements', v_version.requirements,
      'deliverables_summary', v_version.deliverables_summary,
      'rights_summary', v_version.rights_summary,
      'account_requirements', v_version.account_requirements,
      'flat_pay_minor', v_version.flat_pay_minor,
      'currency_code', v_version.currency_code,
      'commission_terms', v_version.commission_terms,
      'product_terms', v_version.product_terms,
      'reimbursement_terms', v_version.reimbursement_terms,
      'due_at', v_version.due_at,
      'category_details', v_category,
      'examples', v_examples,
      'shop_images', v_shop_images,
      'selected_accounts', '[]'::jsonb
    ), v_actor
  );
  select thread.id into v_thread_id from public.deal_private_threads thread
    where thread.deal_id = v_deal_id;
  if v_thread_id is null then
    raise exception 'campaign_outreach_thread_unavailable' using errcode = '55000';
  end if;
  insert into public.deal_private_messages (
    id, deal_id, thread_id, sender_user_id, body
  ) values (p_message_id, v_deal_id, v_thread_id, v_actor, v_body);
  insert into cosign_private.deal_message_notification_outbox (
    message_id, recipient_user_id
  ) values (p_message_id, v_creator_user_id);
  insert into cosign_private.campaign_outreach_requests (
    actor_user_id, request_id, campaign_id, campaign_version,
    creator_profile_id, message_id, offer_id, deal_id
  ) values (
    v_actor, p_request_id, p_campaign_id, p_expected_version,
    p_creator_profile_id, p_message_id, v_offer_id, v_deal_id
  );
  insert into public.audit_events (
    actor_user_id, action, subject_type, subject_id, request_id, details
  ) values (
    v_actor, 'campaign_outreach_offer_sent', 'outreach_offer', v_offer_id,
    p_request_id, pg_catalog.jsonb_build_object(
      'campaign_id', p_campaign_id,
      'campaign_version', p_expected_version,
      'campaign_visibility', v_campaign.visibility,
      'creator_profile_id', p_creator_profile_id,
      'deal_id', v_deal_id,
      'message_id', p_message_id
    )
  );
  return v_deal_id;
end;
$$;

revoke all on function public.send_campaign_outreach_offer(
  uuid, uuid, uuid, integer, uuid, uuid, uuid, text
) from public, anon, authenticated;
grant execute on function public.send_campaign_outreach_offer(
  uuid, uuid, uuid, integer, uuid, uuid, uuid, text
) to authenticated;

commit;
