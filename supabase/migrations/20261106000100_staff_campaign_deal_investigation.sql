-- Read-only, exact-ID Staff investigation for campaign/deal state. This is
-- intentionally metadata-only: no applicant pitches, private messages,
-- contract terms, payment amounts, or provider identifiers are returned.

alter table cosign_private.staff_capabilities
  drop constraint if exists staff_capabilities_capability_check;
alter table cosign_private.staff_capabilities
  add constraint staff_capabilities_capability_check
  check (capability in (
    'creator_safety_reports:review',
    'support_tickets:review',
    'product_analytics:read',
    'account_deletion:review',
    'referral_program:review',
    'staff_access:manage',
    'audit_trail:read',
    'account_lookup:read',
    'campaign_deals:investigate'
  ));

create or replace function public.set_cosign_staff_access(
  p_subject_user_id uuid,
  p_active boolean,
  p_capabilities text[],
  p_request_id uuid
)
returns table (user_id uuid, active boolean, capabilities text[])
language plpgsql security definer set search_path = ''
as $$
declare
  v_actor uuid := cosign_private.require_staff_capability('staff_access:manage');
  v_prior cosign_private.staff_access_management_requests%rowtype;
begin
  if p_subject_user_id is null or p_request_id is null or p_active is null
      or p_capabilities is null or pg_catalog.cardinality(p_capabilities) > 9
      or exists (select 1 from pg_catalog.unnest(p_capabilities) item
        where item is null or item not in (
          'creator_safety_reports:review', 'support_tickets:review',
          'product_analytics:read', 'account_deletion:review',
          'referral_program:review', 'staff_access:manage',
          'audit_trail:read', 'account_lookup:read',
          'campaign_deals:investigate'
        ))
      or (select count(distinct item) from pg_catalog.unnest(p_capabilities) item)
        <> pg_catalog.cardinality(p_capabilities)
      or (not p_active and pg_catalog.cardinality(p_capabilities) <> 0) then
    raise exception 'invalid_cosign_staff_access' using errcode = '22023';
  end if;

  if p_active and not exists (
    select 1 from auth.users account
    where account.id = p_subject_user_id
      and account.email_confirmed_at is not null
  ) then
    raise exception 'staff_account_unavailable' using errcode = '42501';
  end if;

  if p_subject_user_id = v_actor
      and (not p_active or not ('staff_access:manage' = any(p_capabilities)))
      and not exists (
        select 1 from cosign_private.staff_accounts staff
        join cosign_private.staff_capabilities capability
          on capability.user_id = staff.user_id
          and capability.capability = 'staff_access:manage'
        where staff.user_id <> v_actor and staff.revoked_at is null
      ) then
    raise exception 'cannot_remove_last_staff_access_manager' using errcode = '42501';
  end if;

  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended(v_actor::text || p_request_id::text, 0));
  select * into v_prior from cosign_private.staff_access_management_requests request
    where request.actor_user_id = v_actor and request.request_id = p_request_id;
  if found then
    if v_prior.subject_user_id <> p_subject_user_id
        or v_prior.active <> p_active
        or v_prior.capabilities <> p_capabilities then
      raise exception 'cosign_staff_access_request_reused' using errcode = '22023';
    end if;
    return query select p_subject_user_id, p_active, p_capabilities;
    return;
  end if;

  if p_active then
    insert into cosign_private.staff_accounts as existing_staff
      (user_id, granted_by, revoked_at, revoked_by)
      values (p_subject_user_id, v_actor, null, null)
      on conflict on constraint staff_accounts_pkey do update set
        granted_by = case when existing_staff.revoked_at is not null
          then excluded.granted_by else existing_staff.granted_by end,
        granted_at = case when existing_staff.revoked_at is not null
          then pg_catalog.now() else existing_staff.granted_at end,
        revoked_at = null, revoked_by = null;
    delete from cosign_private.staff_capabilities capability
      where capability.user_id = p_subject_user_id
        and not (capability.capability = any(p_capabilities));
    insert into cosign_private.staff_capabilities(user_id, capability)
      select p_subject_user_id, item
      from pg_catalog.unnest(p_capabilities) item
      on conflict on constraint staff_capabilities_pkey do nothing;
  else
    update cosign_private.staff_accounts staff set
      revoked_at = pg_catalog.now(), revoked_by = v_actor
      where staff.user_id = p_subject_user_id and staff.revoked_at is null;
    delete from cosign_private.staff_capabilities capability
      where capability.user_id = p_subject_user_id;
    update cosign_private.staff_support_ticket_assignments assignment set
      revoked_at = pg_catalog.now(), revoked_by_user_id = v_actor
      where assignment.staff_user_id = p_subject_user_id
        and assignment.revoked_at is null;
  end if;

  insert into cosign_private.staff_access_management_requests(
    actor_user_id, request_id, subject_user_id, active, capabilities
  ) values (
    v_actor, p_request_id, p_subject_user_id, p_active, p_capabilities
  );
  insert into public.audit_events (
    actor_user_id, action, subject_type, subject_id, request_id, details
  ) values (
    v_actor, case when p_active then 'cosign_staff_access_granted' else 'cosign_staff_access_revoked' end,
    'cosign_staff_account', p_subject_user_id, p_request_id,
    pg_catalog.jsonb_build_object('capabilities', p_capabilities)
  );
  return query select p_subject_user_id, p_active, p_capabilities;
end;
$$;
revoke all on function public.set_cosign_staff_access(uuid, boolean, text[], uuid)
  from public, anon, authenticated;
grant execute on function public.set_cosign_staff_access(uuid, boolean, text[], uuid)
  to authenticated;

create function public.get_staff_campaign_deal_investigation(
  p_entity_type text,
  p_entity_id uuid
)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_actor uuid := cosign_private.require_staff_capability('campaign_deals:investigate');
  v_result jsonb;
  v_request_id uuid := pg_catalog.gen_random_uuid();
begin
  if p_entity_type is null or p_entity_type not in ('campaign', 'deal') or p_entity_id is null then
    raise exception 'invalid_staff_campaign_deal_lookup' using errcode = '22023';
  end if;

  if p_entity_type = 'campaign' then
    select pg_catalog.jsonb_build_object(
      'entity_type', 'campaign',
      'entity_id', campaign.id,
      'found', true,
      'campaign_type', campaign.kind::text,
      'visibility', campaign.visibility::text,
      'state', campaign.state::text,
      'application_intake', campaign.application_intake::text,
      'published_version', campaign.published_version,
      'created_at', campaign.created_at,
      'updated_at', campaign.updated_at,
      'applications', (
        select pg_catalog.jsonb_build_object(
          'submitted', count(*) filter (where a.state = 'submitted'),
          'under_review', count(*) filter (where a.state = 'under_review'),
          'accepted', count(*) filter (where a.state = 'accepted'),
          'passed', count(*) filter (where a.state = 'passed'),
          'withdrawn_by_creator', count(*) filter (where a.state = 'withdrawn_by_creator'),
          'campaign_closed', count(*) filter (where a.state = 'campaign_closed')
        )
        from public.campaign_applications a
        where a.campaign_id = campaign.id
      ),
      'deal_count', (select count(*) from public.deals d where d.campaign_id = campaign.id)
    ) into v_result
    from public.campaigns campaign
    where campaign.id = p_entity_id;
  else
    select pg_catalog.jsonb_build_object(
      'entity_type', 'deal',
      'entity_id', deal.id,
      'found', true,
      'campaign_id', deal.campaign_id,
      'campaign_type', brief.kind::text,
      'stage', deal.stage::text,
      'accepted_at', deal.accepted_at,
      'created_at', deal.created_at,
      'updated_at', deal.updated_at,
      'contract_version', contract.version,
      'contract_state', contract.state::text,
      'deliverables', (
        select pg_catalog.jsonb_build_object(
          'total', count(*),
          'not_started', count(*) filter (where deliverable.state = 'not_started'),
          'submitted', count(*) filter (where deliverable.state = 'submitted'),
          'replaced_pre_review', count(*) filter (where deliverable.state = 'replaced_pre_review'),
          'in_review', count(*) filter (where deliverable.state = 'in_review'),
          'revision_requested', count(*) filter (where deliverable.state = 'revision_requested'),
          'resubmitted', count(*) filter (where deliverable.state = 'resubmitted'),
          'approved', count(*) filter (where deliverable.state = 'approved')
        )
        from public.deal_deliverables deliverable
        where deliverable.deal_id = deal.id
      ),
      'payment', (
        select case when count(*) = 0 then null else pg_catalog.jsonb_build_object(
          'total', count(*),
          'funding_status_counts', pg_catalog.jsonb_build_object(
            'not_received', count(*) filter (where obligation.funding_status = 'not_received'),
            'received', count(*) filter (where obligation.funding_status = 'received'),
            'cleared', count(*) filter (where obligation.funding_status = 'cleared'),
            'returned', count(*) filter (where obligation.funding_status = 'returned')
          ),
          'submission_status_counts', pg_catalog.jsonb_build_object(
            'not_reported', count(*) filter (where obligation.submission_status = 'not_reported'),
            'brand_reported_sent', count(*) filter (where obligation.submission_status = 'brand_reported_sent'),
            'brand_reported_cancelled', count(*) filter (where obligation.submission_status = 'brand_reported_cancelled')
          )
        ) end
        from public.deal_payment_obligations obligation
        where obligation.deal_id = deal.id
      )
    ) into v_result
    from public.deals deal
    join public.campaign_versions brief
      on brief.campaign_id = deal.campaign_id and brief.version = deal.campaign_version
    join public.contract_versions contract
      on contract.deal_id = deal.id and contract.version = deal.current_contract_version
    where deal.id = p_entity_id;
  end if;

  v_result := coalesce(v_result, pg_catalog.jsonb_build_object(
    'entity_type', p_entity_type, 'entity_id', p_entity_id, 'found', false
  ));

  insert into public.audit_events (
    actor_user_id, action, subject_type, subject_id, request_id, details
  ) values (
    v_actor, 'staff_campaign_deal_investigation', p_entity_type,
    p_entity_id, v_request_id,
    pg_catalog.jsonb_build_object('entity_type', p_entity_type, 'found', (v_result ->> 'found')::boolean)
  );

  return v_result;
end;
$$;
revoke all on function public.get_staff_campaign_deal_investigation(text, uuid)
  from public, anon, authenticated;
grant execute on function public.get_staff_campaign_deal_investigation(text, uuid)
  to authenticated;
comment on function public.get_staff_campaign_deal_investigation(text, uuid) is
  'AAL2 campaign_deals:investigate. Exact-ID, metadata-only and read-only campaign/deal lookup. Every attempt is audited without private content; pitches, messages, contract terms, payment amounts, provider IDs, and owner contact data are never returned.';
