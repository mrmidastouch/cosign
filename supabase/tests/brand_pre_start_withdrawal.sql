begin;

insert into auth.users (id, email, email_confirmed_at) values
  ('8e4b0000-0000-4000-8000-000000000001', 'withdraw-pending@example.test', now()),
  ('8e4b0000-0000-4000-8000-000000000002', 'withdraw-signed@example.test', now()),
  ('8e4b0000-0000-4000-8000-000000000003', 'withdraw-started@example.test', now());

insert into public.profiles (id, kind, handle, display_name, owner_user_id, published_at)
select gen_random_uuid(), 'creator', 'withdraw_fixture_' || right(id::text, 1),
  'Disposable Creator', id, now()
from auth.users where email in ('withdraw-pending@example.test', 'withdraw-signed@example.test', 'withdraw-started@example.test');

insert into public.creator_accounts (user_id, profile_id, onboarding_state)
select owner_user_id, id, 'complete' from public.profiles where handle like 'withdraw_fixture_%';

insert into public.creator_profile_details (profile_id, experience, campaign_types, niches, creative_signature, work_example_urls)
select id, 'Experienced', '{ugc}', '{beauty}', '{storytelling,editing,demos}',
  '{https://work.example/one,https://work.example/two,https://studio.example/three}'
from public.profiles where handle like 'withdraw_fixture_%';

do $$
declare
  v_campaign public.campaigns%rowtype;
  v_owner uuid;
  v_member constant uuid := '8e4b0000-0000-4000-8000-000000000004';
  v_creator record;
  v_deal uuid;
  v_initial_message uuid;
  v_request uuid;
  v_status record;
  v_agreement record;
  v_record_before record;
  v_record_after record;
  v_contract jsonb;
  v_signed boolean;
  v_started boolean;
begin
  if has_table_privilege('authenticated', 'cosign_private.brand_pre_start_withdrawals', 'select,insert,update,delete')
      or has_function_privilege('anon', 'public.get_brand_pre_start_withdrawal(uuid,uuid)', 'execute')
      or has_function_privilege('anon', 'public.withdraw_brand_pre_start_agreement(uuid,uuid,integer,text,uuid)', 'execute') then
    raise exception 'withdrawal ledger or RPC exposed';
  end if;
  select campaign.* into strict v_campaign from public.campaigns campaign
  join public.brand_workspaces workspace on workspace.id = campaign.brand_workspace_id
  join public.profiles brand on brand.id = workspace.profile_id
  where brand.handle = 'verified_email_brand' and campaign.kind = 'ugc'
    and campaign.visibility = 'public' and campaign.state = 'published';
  select user_id into strict v_owner from public.brand_memberships
  where workspace_id = v_campaign.brand_workspace_id and role = 'owner' and revoked_at is null;

  insert into auth.users (id) values (v_member);
  insert into public.brand_memberships (workspace_id, user_id, role)
    values (v_campaign.brand_workspace_id, v_member, 'member');
  insert into public.brand_workspace_member_access (
    workspace_id, user_id, can_message_creators, can_approve_deliverables, updated_by_user_id
  ) values (v_campaign.brand_workspace_id, v_member, true, true, v_owner);
  insert into public.brand_workspace_campaign_assignments (
    workspace_id, user_id, campaign_id, assigned_by_user_id
  ) values (v_campaign.brand_workspace_id, v_member, v_campaign.id, v_owner);

  for v_creator in
    select owner_user_id as id, profiles.id as profile_id, right(handle, 1) as fixture
      from public.profiles where handle like 'withdraw_fixture_%' order by handle
  loop
    v_request := gen_random_uuid();
    v_initial_message := gen_random_uuid();
    v_signed := v_creator.fixture in ('2', '3');
    v_started := v_creator.fixture = '3';
    perform set_config('request.jwt.claim.sub', v_owner::text, true);
    v_deal := public.send_campaign_outreach_offer(v_owner, v_campaign.brand_workspace_id,
      v_campaign.id, v_campaign.published_version, v_creator.profile_id, gen_random_uuid(),
      v_initial_message, 'Disposable conversation to retain.');
    select * into strict v_status from public.get_brand_pre_start_withdrawal(v_campaign.brand_workspace_id, v_deal);
    if v_status.withdrawn or v_status.state_token is null then raise exception 'live offer was not eligible'; end if;

    perform set_config('request.jwt.claim.sub', v_member::text, true);
    if not exists (select 1 from public.list_deal_private_messages(v_deal)
          where message_id = v_initial_message) then
      raise exception 'fixture did not grant the assigned member conversation access';
    end if;
    if exists (select 1 from public.get_brand_pre_start_withdrawal(v_campaign.brand_workspace_id, v_deal)) then
      raise exception 'assigned Brand member could read owner withdrawal control';
    end if;
    begin
      perform public.withdraw_brand_pre_start_agreement(v_campaign.brand_workspace_id,
        v_deal, v_status.contract_version, v_status.state_token, v_request);
      raise exception 'assigned Brand member withdrew an owner offer';
    exception when insufficient_privilege then null;
    end;

    perform set_config('request.jwt.claim.sub', v_creator.id::text, true);
    if exists (select 1 from public.get_brand_pre_start_withdrawal(v_campaign.brand_workspace_id, v_deal)) then
      raise exception 'Creator could read Brand withdrawal control';
    end if;
    begin
      perform public.withdraw_brand_pre_start_agreement(v_campaign.brand_workspace_id,
        v_deal, v_status.contract_version, v_status.state_token, v_request);
      raise exception 'Creator withdrew the Brand offer';
    exception when insufficient_privilege then null;
    end;

    if v_signed then
      perform * from public.respond_to_campaign_outreach_offer(v_deal, 'sent', 'accept', gen_random_uuid());
      perform set_config('request.jwt.claim.sub', v_owner::text, true);
      begin
        perform public.withdraw_brand_pre_start_agreement(v_campaign.brand_workspace_id,
          v_deal, v_status.contract_version, v_status.state_token, v_request);
        raise exception 'stale pending-offer confirmation survived Creator acceptance';
      exception when serialization_failure then null;
      end;
      -- The shared public fixture predates the explicit deliverable checklist.
      insert into public.deal_deliverables (deal_id, campaign_item_id, position, title)
        values (v_deal, gen_random_uuid(), 1, 'Disposable signed work');
      perform public.save_brand_contract_draft_terms(v_deal, v_status.contract_version,
        gen_random_uuid(), 'on_completion', 'Disposable agreement terms.');
      select * into strict v_agreement from public.get_deal_contract_lifecycle_status(v_deal);
      perform * from public.send_and_sign_deal_contract_for_creator_review(v_deal, v_agreement.contract_version,
        v_agreement.signing_policy_version, v_agreement.terms_sha256, v_agreement.signature_kind,
        'Disposable Brand', true, gen_random_uuid());
      perform set_config('request.jwt.claim.sub', v_creator.id::text, true);
      perform * from public.mark_creator_deal_contract_reviewed(v_deal, v_agreement.contract_version,
        v_agreement.signing_policy_version, gen_random_uuid());
      select * into strict v_agreement from public.get_deal_contract_lifecycle_status(v_deal);
      perform * from public.sign_current_deal_contract(v_deal, v_agreement.contract_version,
        v_agreement.signing_policy_version, v_agreement.terms_sha256, v_agreement.legal_template_sha256,
        v_agreement.signature_kind, 'Disposable Creator', true, gen_random_uuid());
      select * into strict v_record_before from public.get_signed_deal_contract_record(v_deal);
      perform set_config('request.jwt.claim.sub', v_owner::text, true);
      select * into strict v_status from public.get_brand_pre_start_withdrawal(v_campaign.brand_workspace_id, v_deal);
      if v_status.contract_state <> 'signed' then raise exception 'signed pre-start not eligible'; end if;
      begin
        update public.contract_versions set state = 'withdrawn_pre_start'
          where deal_id = v_deal and version = v_status.contract_version;
        raise exception 'direct state change bypassed the withdrawal receipt';
      exception when object_not_in_prerequisite_state then null;
      end;
    end if;

    if v_started then
      perform * from public.start_signed_deal(v_deal, v_status.contract_version,
        v_agreement.signing_policy_version, 'signed_pre_start', gen_random_uuid());
      if exists (select 1 from public.get_brand_pre_start_withdrawal(v_campaign.brand_workspace_id, v_deal)) then
        raise exception 'started contract can still be withdrawn';
      end if;
      begin
        perform public.withdraw_brand_pre_start_agreement(v_campaign.brand_workspace_id,
          v_deal, v_status.contract_version, v_status.state_token, v_request);
        raise exception 'stale pre-start confirmation survived work start';
      exception when serialization_failure then null;
      end;
      continue;
    end if;

    perform set_config('request.jwt.claim.sub', v_owner::text, true);
    select to_jsonb(contract) - 'state' into strict v_contract from public.contract_versions contract
      where deal_id = v_deal and version = v_status.contract_version;
    begin
      perform public.withdraw_brand_pre_start_agreement(v_campaign.brand_workspace_id,
        v_deal, v_status.contract_version + 1, v_status.state_token, v_request);
      raise exception 'untouched agreement accepted a stale contract version';
    exception when serialization_failure then null;
    end;
    if public.withdraw_brand_pre_start_agreement(v_campaign.brand_workspace_id, v_deal,
        v_status.contract_version, v_status.state_token, v_request) <> 'withdrawn_pre_start'
      or public.withdraw_brand_pre_start_agreement(v_campaign.brand_workspace_id, v_deal,
        v_status.contract_version, v_status.state_token, v_request) <> 'withdrawn_pre_start' then
      raise exception 'withdrawal or exact replay failed';
    end if;
    begin
      perform public.withdraw_brand_pre_start_agreement(v_campaign.brand_workspace_id,
        v_deal, v_status.contract_version + 1, v_status.state_token, v_request);
      raise exception 'mismatched replay succeeded';
    exception when unique_violation then null;
    end;
    if not exists (select 1 from public.get_brand_pre_start_withdrawal(v_campaign.brand_workspace_id, v_deal)
          where withdrawn and state_token is null and deal_id = v_deal
            and contract_version = v_status.contract_version and contract_state = v_status.contract_state)
        or (select count(*) from public.audit_events where request_id = v_request
          and action = 'contract_withdrawn_prestart' and subject_id = v_deal) <> 1
        or (select count(*) from public.in_app_notifications where deal_id = v_deal
          and event_type = 'contract_withdrawn_prestart' and recipient_user_id = v_creator.id
          and email_state = 'not_configured' and push_state = 'not_configured') <> 1
        or exists (select 1 from public.deal_payment_obligations where deal_id = v_deal)
        or not exists (select 1 from public.contract_versions contract where deal_id = v_deal
          and version = v_status.contract_version and state = 'withdrawn_pre_start'
          and (to_jsonb(contract) - 'state') = v_contract) then
      raise exception 'exact contract, notice, audit, or payment boundary changed';
    end if;

    if v_signed then
      select * into strict v_record_after from public.get_signed_deal_contract_record(v_deal);
      if v_record_after.contract_state <> 'withdrawn_pre_start'
          or v_record_after.deal_stage <> 'read_only_archive'
          or (to_jsonb(v_record_after) - 'contract_state' - 'deal_stage')
            is distinct from (to_jsonb(v_record_before) - 'contract_state' - 'deal_stage') then
        raise exception 'Brand owner did not retain the original signed copy';
      end if;
      perform set_config('request.jwt.claim.sub', v_member::text, true);
      begin
        perform * from public.get_signed_deal_contract_record(v_deal);
        raise exception 'assigned conversation member gained signed-copy access after withdrawal';
      exception when insufficient_privilege then null;
      end;
    end if;

    perform set_config('request.jwt.claim.sub', v_creator.id::text, true);
    if not exists (select 1 from public.list_my_in_app_notifications_for_role('creator', null, null, 20)
          where event_type = 'contract_withdrawn_prestart' and deal_id = v_deal)
        or not exists (select 1 from public.list_deal_private_messages(v_deal)
          where message_id = v_initial_message)
        or not exists (select 1 from public.list_creator_deal_cards(null, null, 20)
          where deal_id = v_deal and deal_stage = 'read_only_archive'
            and outreach_offer_state = 'withdrawn_pre_start') then
      raise exception 'Creator notice or read-only deal history unavailable';
    end if;
    begin
      perform public.send_deal_private_message(v_deal, gen_random_uuid(), 'Must be read only');
      raise exception 'withdrawn deal accepted a new message';
    exception when object_not_in_prerequisite_state then null;
    end;
    select * into strict v_agreement from public.get_deal_contract_lifecycle_status(v_deal);
    if v_agreement.can_sign or v_agreement.can_start or v_agreement.can_review
        or (not v_signed and (v_agreement.commercial_terms is not null or v_agreement.terms_sha256 is not null)) then
      raise exception 'withdrawn agreement exposed an action or unsent terms';
    end if;
    if v_signed then
      select * into strict v_record_after from public.get_signed_deal_contract_record(v_deal);
      if v_record_after.contract_state <> 'withdrawn_pre_start'
          or (to_jsonb(v_record_after) - 'contract_state' - 'deal_stage')
            is distinct from (to_jsonb(v_record_before) - 'contract_state' - 'deal_stage')
          or v_agreement.terms_sha256 is distinct from v_record_before.terms_sha256 then
        raise exception 'retained signed copy changed';
      end if;
    end if;
  end loop;
end;
$$;

-- An accepted application uses the same private agreement operation without
-- an outreach row. The accepted application stays part of the campaign record.
do $$
declare
  v_deal public.deals%rowtype;
  v_owner uuid;
  v_status record;
begin
  select * into strict v_deal from public.deals
    where application_id is not null and stage = 'contract_pending'
    order by id limit 1;
  select user_id into strict v_owner from public.brand_memberships
    where workspace_id = v_deal.brand_workspace_id and role = 'owner' and revoked_at is null;
  perform set_config('request.jwt.claim.sub', v_owner::text, true);
  select * into strict v_status from public.get_brand_pre_start_withdrawal(v_deal.brand_workspace_id, v_deal.id);
  if exists (select 1 from public.get_brand_pre_start_withdrawal(gen_random_uuid(), v_deal.id)) then
    raise exception 'owner withdrawal control exposed the wrong workspace';
  end if;
  begin
    perform public.withdraw_brand_pre_start_agreement(gen_random_uuid(), v_deal.id,
      v_status.contract_version, v_status.state_token, gen_random_uuid());
    raise exception 'withdrawal accepted the wrong workspace';
  exception when insufficient_privilege then null;
  end;
  perform public.withdraw_brand_pre_start_agreement(v_deal.brand_workspace_id, v_deal.id,
    v_status.contract_version, v_status.state_token, gen_random_uuid());
  if not exists (select 1 from public.deals where id = v_deal.id
    and application_id = v_deal.application_id and stage = 'read_only_archive')
      or not exists (select 1 from public.campaign_applications where id = v_deal.application_id and state = 'accepted') then
    raise exception 'application-origin withdrawal changed the accepted application history';
  end if;
end;
$$;

rollback;
select 'brand_pre_start_withdrawal PASS' as result;
