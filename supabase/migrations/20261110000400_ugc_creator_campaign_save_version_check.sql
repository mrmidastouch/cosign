-- Fix UGC Creator-condition saves to validate the locked pre-save version.
create or replace function public.save_ugc_campaign_draft_with_creator_requirements(
  p_campaign_id uuid, p_expected_version integer, p_request_id uuid,
  p_title text default null, p_brief text default null,
  p_requirements text default null, p_deliverables_summary text default null,
  p_rights_summary text default null, p_account_requirements text default null,
  p_flat_pay_minor bigint default null, p_currency_code text default null,
  p_commission_terms text default null, p_product_terms text default null,
  p_reimbursement_terms text default null, p_due_at timestamptz default null,
  p_example_urls text[] default '{}', p_example_notes text[] default '{}',
  p_posting_model text default null, p_required_platform text default null,
  p_usage_terms text default null, p_revision_rounds integer default null,
  p_deliverable_items jsonb default '[]'::jsonb,
  p_required_two_account_platforms text[] default '{}',
  p_creator_account_setup text default null,
  p_follower_minimum integer default null,
  p_account_age_minimum text default null
)
returns integer
language plpgsql security definer set search_path = ''
as $$
declare
  v_actor uuid := auth.uid();
  v_campaign public.campaigns%rowtype;
  v_prior cosign_private.ugc_creator_condition_save_requests%rowtype;
  v_input jsonb;
  v_version integer;
  v_current public.campaign_ugc_details%rowtype;
begin
  if v_actor is null then
    raise exception 'authentication_required' using errcode = '28000';
  end if;
  if p_campaign_id is null or p_expected_version is null
      or p_expected_version < 1 or p_request_id is null then
    raise exception 'invalid_ugc_creator_requirements' using errcode = '22023';
  end if;
  if (p_creator_account_setup is not null
        and p_creator_account_setup not in ('new_account', 'existing_account'))
      or (p_creator_account_setup = 'new_account' and p_account_age_minimum is not null)
      or (p_creator_account_setup = 'existing_account'
        and p_account_age_minimum is not null
        and p_account_age_minimum not in ('none', '3_months', '6_months', '1_year'))
      or (p_account_age_minimum is not null
        and p_creator_account_setup is distinct from 'existing_account')
      or (p_follower_minimum is not null
        and p_follower_minimum not between 0 and 100000000) then
    raise exception 'invalid_ugc_creator_requirements' using errcode = '22023';
  end if;

  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(
    'cosign:ugc-creator-requirements:' || v_actor::text || ':' || p_request_id::text, 0
  ));
  select * into v_campaign from public.campaigns campaign
    where campaign.id = p_campaign_id for update;
  if v_campaign.id is null or v_campaign.kind <> 'ugc'
      or not exists (
        select 1 from public.brand_memberships membership
        where membership.workspace_id = v_campaign.brand_workspace_id
          and membership.user_id = v_actor and membership.role = 'owner'
          and membership.revoked_at is null
      ) then
    raise exception 'campaign_draft_unavailable' using errcode = '42501';
  end if;

  v_input := pg_catalog.jsonb_build_object(
    'campaign_id', p_campaign_id,
    'expected_version', p_expected_version,
    'creator_account_setup', p_creator_account_setup,
    'follower_minimum', p_follower_minimum,
    'account_age_minimum', p_account_age_minimum
  );
  select * into v_prior from cosign_private.ugc_creator_condition_save_requests request
    where request.actor_user_id = v_actor and request.request_id = p_request_id;
  if v_prior.request_id is not null and (
      v_prior.campaign_id <> p_campaign_id
      or v_prior.expected_version <> p_expected_version
      or v_prior.input <> v_input
  ) then
    raise exception 'campaign_request_conflict' using errcode = '23505';
  end if;

  v_version := public.save_ugc_campaign_draft_with_account_requirements(
    p_campaign_id := p_campaign_id,
    p_expected_version := p_expected_version,
    p_request_id := p_request_id,
    p_title := p_title, p_brief := p_brief,
    p_requirements := p_requirements,
    p_deliverables_summary := p_deliverables_summary,
    p_rights_summary := p_rights_summary,
    p_account_requirements := p_account_requirements,
    p_flat_pay_minor := p_flat_pay_minor, p_currency_code := p_currency_code,
    p_commission_terms := p_commission_terms, p_product_terms := p_product_terms,
    p_reimbursement_terms := p_reimbursement_terms, p_due_at := p_due_at,
    p_example_urls := p_example_urls, p_example_notes := p_example_notes,
    p_posting_model := p_posting_model,
    p_required_platform := p_required_platform,
    p_usage_terms := p_usage_terms, p_revision_rounds := p_revision_rounds,
    p_deliverable_items := p_deliverable_items,
    p_required_two_account_platforms := p_required_two_account_platforms
  );
  if v_prior.saved_version is not null and v_prior.saved_version <> v_version then
    raise exception 'campaign_version_conflict' using errcode = 'P0001';
  end if;

  select * into v_current from public.campaign_ugc_details detail
    where detail.campaign_id = p_campaign_id and detail.version = v_version;
  if v_current.campaign_id is null then
    raise exception 'campaign_brief_unavailable' using errcode = '55000';
  end if;
  if v_prior.saved_version is not null then
    if v_current.creator_account_setup is distinct from p_creator_account_setup
        or v_current.follower_minimum is distinct from p_follower_minimum
        or v_current.account_age_minimum is distinct from p_account_age_minimum then
      raise exception 'campaign_request_conflict' using errcode = '23505';
    end if;
  elsif v_campaign.published_version = v_version then
    if v_current.creator_account_setup is distinct from p_creator_account_setup
        or v_current.follower_minimum is distinct from p_follower_minimum
        or v_current.account_age_minimum is distinct from p_account_age_minimum then
      raise exception 'campaign_version_conflict' using errcode = 'P0001';
    end if;
  else
    -- v_campaign is the row image captured before the nested draft save.
    -- The nested writer advances campaigns.latest_version to v_version, so
    -- compare the captured base to the caller's expected version instead of
    -- comparing that stale row image with the newly-created version.
    if v_campaign.latest_version <> p_expected_version then
      raise exception 'campaign_version_conflict' using errcode = 'P0001';
    end if;
    update public.campaign_ugc_details set
      creator_account_setup = p_creator_account_setup,
      follower_minimum = p_follower_minimum,
      account_age_minimum = p_account_age_minimum
    where campaign_id = p_campaign_id and version = v_version;
  end if;

  if v_prior.request_id is null then
    insert into cosign_private.ugc_creator_condition_save_requests (
      actor_user_id, request_id, campaign_id, expected_version,
      saved_version, input
    ) values (
      v_actor, p_request_id, p_campaign_id, p_expected_version,
      v_version, v_input
    );
    insert into public.audit_events (
      actor_user_id, action, subject_type, subject_id, request_id, details
    ) values (
      v_actor, 'ugc_creator_requirements_saved', 'campaign', p_campaign_id,
      p_request_id, pg_catalog.jsonb_build_object(
        'version', v_version,
        'creator_account_setup', p_creator_account_setup,
        'follower_minimum', p_follower_minimum,
        'account_age_minimum', p_account_age_minimum
      )
    );
  end if;
  return v_version;
end;
$$;
