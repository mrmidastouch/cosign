-- Disposable-only notice regression. The synthetic event/memberships are
-- rolled back; no agreement is sent or signed through the product flow.
begin;

insert into auth.users (id, email, created_at, updated_at, confirmed_at)
values
  ('f6110000-0000-4000-8000-000000000101', 'active-contract-member@example.test', now(), now(), now()),
  ('f6110000-0000-4000-8000-000000000102', 'revoked-contract-member@example.test', now(), now(), now()),
  ('f6110000-0000-4000-8000-000000000103', 'unassigned-contract-member@example.test', now(), now(), now());

do $$
declare
  v_deal public.deals%rowtype;
  v_contract public.contract_versions%rowtype;
  v_policy cosign_private.deal_contract_legal_policies%rowtype;
  v_now timestamptz := pg_catalog.clock_timestamp();
  v_terms_sha text := pg_catalog.repeat('c', 64);
  v_test_version integer;
begin
  select deal.* into v_deal
  from public.deals deal
  where deal.application_id = 'a9300000-0000-0000-0000-000000000091';
  if not found then raise exception 'synthetic lifecycle deal is missing'; end if;

  -- The publication test intentionally revoked this synthetic workspace's
  -- owner. Restore it inside this rollback-only fixture so the notice check
  -- exercises owner delivery alongside the assigned budget member.
  update public.brand_memberships set revoked_at = null
  where workspace_id = v_deal.brand_workspace_id
    and user_id = '00000000-0000-0000-0000-000000000025'
    and role = 'owner';
  if not found then raise exception 'synthetic Brand owner fixture is missing'; end if;

  insert into public.brand_memberships (workspace_id, user_id, role)
  values (v_deal.brand_workspace_id,
    'f6110000-0000-4000-8000-000000000101', 'member');
  insert into public.brand_memberships (workspace_id, user_id, role, revoked_at)
  values (v_deal.brand_workspace_id,
    'f6110000-0000-4000-8000-000000000102', 'member', v_now);
  insert into public.brand_memberships (workspace_id, user_id, role)
  values (v_deal.brand_workspace_id,
    'f6110000-0000-4000-8000-000000000103', 'member');

  -- Contract amounts and signed copies are visible only to members explicitly
  -- assigned this campaign with the budget permission.
  insert into public.brand_workspace_member_access (
    workspace_id, user_id, can_view_campaigns, can_view_budget,
    updated_by_user_id
  ) values (
    v_deal.brand_workspace_id,
    'f6110000-0000-4000-8000-000000000101', true, true,
    '00000000-0000-0000-0000-000000000025'
  );
  insert into public.brand_workspace_campaign_assignments (
    workspace_id, user_id, campaign_id, assigned_by_user_id
  ) values (
    v_deal.brand_workspace_id,
    'f6110000-0000-4000-8000-000000000101', v_deal.campaign_id,
    '00000000-0000-0000-0000-000000000025'
  );

  -- Reuse immutable terms metadata from the existing synthetic signed deal.
  -- The event below directly represents a test fixture; no signature RPC or
  -- signature evidence is created, and the whole transaction is rolled back.
  select contract.* into v_contract
  from public.contract_versions contract
  where contract.deal_id = v_deal.id and contract.version = 1;
  select policy.* into v_policy
  from cosign_private.deal_contract_legal_policies policy
  where policy.policy_version = 'test-contract-policy-v1';
  if not found or v_contract.deal_id is null then
    raise exception 'synthetic contract fixture or test policy is missing';
  end if;
  select coalesce(max(contract.version), 0) + 1 into v_test_version
  from public.contract_versions contract where contract.deal_id = v_deal.id;

  insert into public.contract_versions (
    deal_id, version, state, commercial_terms, legal_template_version,
    created_by_user_id, sent_at, signed_at, legal_template_sha256,
    signing_policy_version, commercial_terms_sha256, requires_brand_signature
  ) values (
    v_deal.id, v_test_version, 'signed', v_contract.commercial_terms,
    v_policy.legal_template_version, v_deal.creator_user_id,
    v_now, v_now, v_policy.legal_template_sha256,
    v_policy.policy_version, v_terms_sha, true
  );

  insert into cosign_private.deal_contract_lifecycle_events (
    deal_id, contract_version, event_type, actor_user_id, request_id,
    policy_version, terms_sha256, signature_sha256, occurred_at
  ) values (
    v_deal.id, v_test_version, 'creator_signed', v_deal.creator_user_id,
    'f6110000-0000-4000-8000-000000000001',
    v_policy.policy_version, v_terms_sha,
    pg_catalog.repeat('a', 64), v_now
  );
end;
$$;

do $$
declare
  v_deal public.deals%rowtype;
  v_owner_notice public.in_app_notifications%rowtype;
  v_member_notice public.in_app_notifications%rowtype;
  v_revoked_count integer;
  v_unassigned_count integer;
  v_source constant uuid := 'f6110000-0000-4000-8000-000000000001';
begin
  select deal.* into v_deal
  from public.deals deal
  where deal.application_id = 'a9300000-0000-0000-0000-000000000091';
  select notification.* into v_owner_notice
  from public.in_app_notifications notification
  where notification.source_kind = 'contract'
    and notification.source_message_id = v_source
    and notification.recipient_user_id = '00000000-0000-0000-0000-000000000025';
  select notification.* into v_member_notice
  from public.in_app_notifications notification
  where notification.source_kind = 'contract'
    and notification.source_message_id = v_source
    and notification.recipient_user_id = 'f6110000-0000-4000-8000-000000000101';
  select count(*) into v_revoked_count
  from public.in_app_notifications notification
  where notification.source_kind = 'contract'
    and notification.source_message_id = v_source
    and notification.recipient_user_id = 'f6110000-0000-4000-8000-000000000102';
  select count(*) into v_unassigned_count
  from public.in_app_notifications notification
  where notification.source_kind = 'contract'
    and notification.source_message_id = v_source
    and notification.recipient_user_id = 'f6110000-0000-4000-8000-000000000103';

  if v_owner_notice.id is null or v_member_notice.id is null or v_revoked_count <> 0
      or v_unassigned_count <> 0
      or v_owner_notice.event_type <> 'creator_contract_signed'
      or v_owner_notice.recipient_role <> 'brand'
      or v_owner_notice.campaign_id <> v_deal.campaign_id
      or v_owner_notice.deal_id <> v_deal.id
      or v_owner_notice.brand_workspace_id <> v_deal.brand_workspace_id
      or v_owner_notice.target_path <> '/brand/contracts?workspace='
        || v_deal.brand_workspace_id::text || '&deal=' || v_deal.id::text
      or v_owner_notice.created_at <> v_member_notice.created_at
      or v_owner_notice.email_state <> 'not_configured'
      or v_owner_notice.push_state <> 'not_configured' then
    raise exception 'Creator signature notice scope, destination, or channel state is wrong';
  end if;

  perform set_config('request.jwt.claim.sub',
    '00000000-0000-0000-0000-000000000025', false);
  if not cosign_private.can_read_in_app_notification(
      v_owner_notice.id, '00000000-0000-0000-0000-000000000025'
    ) then
    raise exception 'workspace owner cannot read the contract notice';
  end if;

  perform set_config('request.jwt.claim.sub',
    'f6110000-0000-4000-8000-000000000101', false);
  if not cosign_private.can_read_in_app_notification(
      v_member_notice.id, 'f6110000-0000-4000-8000-000000000101'
    ) then
    raise exception 'campaign-assigned budget member cannot read the contract notice';
  end if;

  perform set_config('request.jwt.claim.sub',
    'f6110000-0000-4000-8000-000000000102', false);
  if cosign_private.can_read_in_app_notification(
      v_member_notice.id, 'f6110000-0000-4000-8000-000000000102'
    ) then
    raise exception 'revoked member can read the contract notice';
  end if;

  perform set_config('request.jwt.claim.sub',
    'f6110000-0000-4000-8000-000000000103', false);
  if cosign_private.can_read_in_app_notification(
      v_member_notice.id, 'f6110000-0000-4000-8000-000000000103'
    ) then
    raise exception 'unassigned member can read the contract notice';
  end if;

  perform set_config('request.jwt.claim.sub',
    '00000000-0000-0000-0000-000000000091', false);
  if cosign_private.can_read_in_app_notification(
      v_owner_notice.id, '00000000-0000-0000-0000-000000000091'
    ) then
    raise exception 'notice read access is not restricted to active Brand members';
  end if;

  if exists (select 1 from cosign_private.notification_delivery_outbox job
      where job.notification_id in (v_owner_notice.id, v_member_notice.id)) then
    raise exception 'contract notice queued email or push before acceptance';
  end if;

  update public.brand_memberships set revoked_at = pg_catalog.clock_timestamp()
  where workspace_id = v_deal.brand_workspace_id
    and user_id = 'f6110000-0000-4000-8000-000000000101';
  if cosign_private.can_read_in_app_notification(
      v_member_notice.id, 'f6110000-0000-4000-8000-000000000101'
    ) then
    raise exception 'former Brand member retained notice access';
  end if;
end;
$$;

-- The notification fixture checked the post-revocation read gate above. Restore
-- the assigned member for the separate contract-access assertions below.
update public.brand_memberships set revoked_at = null
where user_id = 'f6110000-0000-4000-8000-000000000101'
  and workspace_id = (
    select deal.brand_workspace_id from public.deals deal
    where deal.application_id = 'a9300000-0000-0000-0000-000000000091'
  );

-- The same owner/budget-assignment fixture exercises the contract read gates
-- added after the original signed-contract tests. Membership alone must not
-- expose compensation or a signed agreement to an unassigned editor.
select set_config('cosign.test.contract_scope_deal', deal.id::text, false)
from public.deals deal
where deal.application_id = 'a9300000-0000-0000-0000-000000000091';
select set_config('cosign.test.contract_scope_workspace', deal.brand_workspace_id::text, false)
from public.deals deal
where deal.id = current_setting('cosign.test.contract_scope_deal')::uuid;

select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000025', false);
set role authenticated;
do $$
declare
  v_deal uuid := current_setting('cosign.test.contract_scope_deal')::uuid;
  v_workspace uuid := current_setting('cosign.test.contract_scope_workspace')::uuid;
  v_count integer;
begin
  select count(*) into v_count
  from public.get_brand_contract_card(v_workspace, v_deal);
  if v_count <> 1 then raise exception 'workspace owner lost Brand contract-card access'; end if;
  select count(*) into v_count
  from public.get_signed_deal_contract_record(v_deal);
  if v_count <> 1 then raise exception 'workspace owner lost signed-contract access'; end if;
  select count(*) into v_count
  from public.get_deal_contract_lifecycle_status(v_deal);
  if v_count <> 1 then raise exception 'workspace owner lost lifecycle access'; end if;
end;
$$;
reset role;

select set_config('request.jwt.claim.sub',
  'f6110000-0000-4000-8000-000000000101', false);
set role authenticated;
do $$
declare
  v_deal uuid := current_setting('cosign.test.contract_scope_deal')::uuid;
  v_workspace uuid := current_setting('cosign.test.contract_scope_workspace')::uuid;
  v_count integer;
begin
  select count(*) into v_count
  from public.get_brand_contract_card(v_workspace, v_deal);
  if v_count <> 1 then raise exception 'assigned budget member could not read contract card'; end if;
  select count(*) into v_count
  from public.get_signed_deal_contract_record(v_deal);
  if v_count <> 1 then raise exception 'assigned budget member could not read signed contract'; end if;
  select count(*) into v_count
  from public.get_deal_contract_lifecycle_status(v_deal);
  if v_count <> 1 then raise exception 'assigned budget member could not read contract lifecycle'; end if;
end;
$$;
reset role;

select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000026', false);
set role authenticated;
do $$
declare
  v_deal uuid := current_setting('cosign.test.contract_scope_deal')::uuid;
  v_workspace uuid := current_setting('cosign.test.contract_scope_workspace')::uuid;
  v_count integer;
begin
  select count(*) into v_count
  from public.get_brand_contract_card(v_workspace, v_deal);
  if v_count <> 0 then raise exception 'unassigned editor received budget contract card'; end if;
  begin
    perform * from public.get_signed_deal_contract_record(v_deal);
    raise exception 'unassigned editor read signed contract' using errcode = 'PT000';
  exception when insufficient_privilege then
    if sqlerrm <> 'signed_contract_unavailable' then raise; end if;
  end;
  begin
    perform * from public.get_deal_contract_lifecycle_status(v_deal);
    raise exception 'unassigned editor read contract lifecycle' using errcode = 'PT000';
  exception when insufficient_privilege then
    if sqlerrm <> 'deal_contract_unavailable' then raise; end if;
  end;
end;
$$;
reset role;

select set_config('cosign.test.contract_notification_deal', deal.id::text, false)
from public.deals deal
where deal.application_id = 'a9300000-0000-0000-0000-000000000091';
select set_config('cosign.test.contract_notification_path',
  '/brand/contracts?workspace=' || deal.brand_workspace_id::text
    || '&deal=' || deal.id::text, false)
from public.deals deal
where deal.application_id = 'a9300000-0000-0000-0000-000000000091';
select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000025', false);
set role authenticated;
do $$
declare
  v_count integer;
begin
  select count(*) into v_count
  from public.list_my_in_app_notifications_for_role('brand') notification
  where notification.event_type = 'creator_contract_signed'
    and notification.deal_id = current_setting(
      'cosign.test.contract_notification_deal')::uuid
    and notification.source_message_id = 'f6110000-0000-4000-8000-000000000001'
    and notification.target_path = current_setting(
      'cosign.test.contract_notification_path');
  if v_count <> 1 then
    raise exception 'Brand owner cannot load the exact contract notice from the feed';
  end if;
end;
$$;
reset role;

rollback;
select 'creator_contract_signed_brand_notification PASS' as result;
