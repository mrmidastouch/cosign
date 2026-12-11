-- Bind each outreach attempt to the actor who prepared it. This closes the
-- gap between a client-side session check and SECURITY DEFINER execution.
begin;

drop function public.send_campaign_outreach_offer(uuid, uuid, integer, uuid, uuid, uuid, text);

create function public.send_campaign_outreach_offer(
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

  if v_campaign.visibility <> 'public'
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
