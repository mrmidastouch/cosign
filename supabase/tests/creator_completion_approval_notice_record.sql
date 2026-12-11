-- Exercise real completion and approval RPCs in a rollback-only fixture.
begin;
set constraints deals_current_contract_version_fk deferred;

do $$
declare
  v_brand constant uuid := '00000000-0000-0000-0000-000000000006';
  v_unrelated constant uuid := '00000000-0000-0000-0000-000000000001';
  v_wrong_id constant uuid := 'ecff0000-0000-4000-8000-000000000099';
  v_case record;
  v_campaign record;
  v_creator uuid;
  v_profile uuid;
  v_application uuid;
  v_deal uuid;
  v_other_deal uuid;
  v_deliverable uuid;
  v_mark uuid;
  v_approval uuid;
  v_transition record;
  v_notice public.in_app_notifications%rowtype;
  v_receipt cosign_private.deal_completion_requests%rowtype;
  v_history record;
  v_wrong_input text;
  v_related_notice_count bigint;
  v_related_audit_count bigint;
  v_related_outbox_count bigint;
  v_obligations jsonb;
  v_outbound_jobs bigint;
  v_anon_denied boolean := false;
begin
  if not has_function_privilege('authenticated',
      'public.get_my_creator_completion_approval_notice_record(uuid,uuid,uuid)', 'execute')
      or has_function_privilege('anon',
      'public.get_my_creator_completion_approval_notice_record(uuid,uuid,uuid)', 'execute')
      or has_function_privilege('service_role',
      'public.get_my_creator_completion_approval_notice_record(uuid,uuid,uuid)', 'execute') then
    raise exception 'Approval notice record grants are not authenticated-only';
  end if;
  set local role anon;
  begin
    perform public.get_my_creator_completion_approval_notice_record(v_wrong_id, v_wrong_id, v_wrong_id);
  exception when insufficient_privilege then
    v_anon_denied := true;
  end;
  reset role;
  if not v_anon_denied then
    raise exception 'Anonymous role accessed approval notice record RPC';
  end if;

  select campaign.id, campaign.brand_workspace_id into strict v_campaign
  from public.campaigns campaign
  where campaign.create_request_id = 'a0000000-0000-0000-0000-000000000001';
  select deal.id into strict v_other_deal from public.deals deal
  where deal.creator_user_id = v_unrelated order by deal.id limit 1;
  perform pg_catalog.set_config('request.jwt.claim.role', 'authenticated', true);

  for v_case in
    select * from (values
      ('on_completion', 'payment_due'::public.cosign_deal_stage, null::text),
      ('invoice', 'approved'::public.cosign_deal_stage, 'unsupported_contract_payment_terms')
    ) as fixtures(schedule, stage, blocker)
  loop
    v_creator := gen_random_uuid();
    v_profile := gen_random_uuid();
    v_application := gen_random_uuid();
    v_deal := gen_random_uuid();
    v_deliverable := gen_random_uuid();
    v_mark := gen_random_uuid();
    v_approval := gen_random_uuid();

    insert into auth.users (id) values (v_creator);
    insert into public.profiles (id, kind, handle, display_name, owner_user_id, published_at)
    values (v_profile, 'creator', 'approval_notice_' || v_case.schedule,
      'Completion Approval Notice Creator', v_creator, now());
    insert into public.creator_accounts (user_id, profile_id) values (v_creator, v_profile);
    insert into public.campaign_applications (
      id, campaign_id, campaign_version, creator_user_id, creator_profile_id, state
    ) values (v_application, v_campaign.id, 1, v_creator, v_profile, 'accepted');
    insert into public.deals (
      id, application_id, campaign_id, campaign_version, brand_workspace_id,
      creator_user_id, creator_profile_id, stage, current_contract_version, accepted_by_user_id
    ) values (
      v_deal, v_application, v_campaign.id, 1, v_campaign.brand_workspace_id,
      v_creator, v_profile, 'in_progress', 1, v_brand
    );
    insert into public.contract_versions (
      deal_id, version, state, commercial_terms, legal_template_version, created_by_user_id, sent_at, signed_at
    ) values (v_deal, 1, 'signed', jsonb_build_object(
      'flat_pay_minor', 12500, 'currency_code', 'USD', 'commission_terms', null,
      'draft_terms', jsonb_build_object('payment_schedule', v_case.schedule)
    ), 'local-completion-approval-fixture-v1', v_brand, now(), now());
    insert into public.deal_deliverables (id, deal_id, campaign_item_id, position, title)
    values (v_deliverable, v_deal, gen_random_uuid(), 50, 'Approval notice test deliverable');

    perform pg_catalog.set_config('request.jwt.claim.sub', v_creator::text, true);
    set local role authenticated;
    perform public.submit_deal_deliverable_link(
      v_deal, v_deliverable, 0, gen_random_uuid(), 'https://creator.example/approval-notice-work'
    );
    perform pg_catalog.set_config('request.jwt.claim.sub', v_brand::text, true);
    perform public.begin_deal_deliverable_review(v_deal, v_deliverable, 1, gen_random_uuid());
    perform public.approve_deal_deliverable(v_deal, v_deliverable, 1, gen_random_uuid());

    perform pg_catalog.set_config('request.jwt.claim.sub', v_creator::text, true);
    select * into strict v_transition from public.submit_my_deal_completion_action(v_deal, 'mark_complete', v_mark, 1);
    if v_transition.resulting_stage <> 'creator_marked_complete' then
      raise exception 'Creator completion did not enter Brand review';
    end if;
    reset role;

    perform pg_catalog.set_config('request.jwt.claim.sub', v_brand::text, true);
    set local role authenticated;
    select * into strict v_transition from public.submit_my_deal_completion_action(v_deal, 'approve_completion', v_approval, 1);
    if v_transition.resulting_stage is distinct from v_case.stage
        or v_transition.payment_blocker is distinct from v_case.blocker then
      raise exception 'Brand approval did not record expected payment outcome for %', v_case.schedule;
    end if;
    reset role;

    select * into strict v_notice from public.in_app_notifications
    where source_kind = 'completion' and source_message_id = v_approval and recipient_user_id = v_creator;
    select * into strict v_receipt from cosign_private.deal_completion_requests
    where request_id = v_approval and actor_user_id = v_brand and operation = 'approve_completion';
    if v_notice.created_at is distinct from v_receipt.created_at or v_notice.read_at is not null then
      raise exception 'Brand approval did not create the original unread Creator notice';
    end if;
    if v_case.blocker is null and not exists (
        select 1 from public.deal_payment_obligations
        where id = v_transition.obligation_id and deal_id = v_deal
          and contract_version = 1 and amount_minor = 12500 and currency_code = 'USD'
      ) then
      raise exception 'Supported approval did not create the expected synthetic payment obligation';
    end if;
    if v_case.blocker is not null and exists (
        select 1 from public.deal_payment_obligations where deal_id = v_deal
      ) then
      raise exception 'Unsupported approval created a payment obligation';
    end if;
    select count(*) into v_related_notice_count from public.in_app_notifications where deal_id = v_deal;
    select count(*) into v_related_audit_count from public.audit_events where subject_type = 'deal' and subject_id = v_deal;
    select count(*) into v_related_outbox_count from cosign_private.notification_delivery_outbox delivery
    join public.in_app_notifications notice on notice.id = delivery.notification_id where notice.deal_id = v_deal;
    select jsonb_agg(to_jsonb(obligation) order by obligation.id) into v_obligations
    from public.deal_payment_obligations obligation where deal_id = v_deal;

    perform pg_catalog.set_config('request.jwt.claim.sub', v_creator::text, true);
    set local role authenticated;
    select * into strict v_history from public.get_my_creator_completion_approval_notice_record(
      v_notice.id, v_deal, v_approval
    );
    if v_history.notification_id is distinct from v_notice.id
        or v_history.deal_id is distinct from v_deal
        or v_history.completion_request_id is distinct from v_approval
        or v_history.contract_version is distinct from 1
        or v_history.approved_at is distinct from v_receipt.created_at
        or v_history.payment_blocker is distinct from v_case.blocker then
      raise exception 'Creator read returned a mismatched approval for %', v_case.schedule;
    end if;
    select invalid.scenario into v_wrong_input from (values
      ('notice', v_wrong_id, v_deal, v_approval),
      ('deal', v_notice.id, v_other_deal, v_approval),
      ('request', v_notice.id, v_deal, v_mark),
      ('missing request', v_notice.id, v_deal, null::uuid)
    ) as invalid(scenario, notification_id, deal_id, request_id)
    cross join lateral public.get_my_creator_completion_approval_notice_record(
      invalid.notification_id, invalid.deal_id, invalid.request_id
    ) result limit 1;
    if found then
      raise exception 'Approval record accepted the wrong %', v_wrong_input;
    end if;
    reset role;

    perform pg_catalog.set_config('request.jwt.claim.sub', v_unrelated::text, true);
    set local role authenticated;
    if exists (select 1 from public.get_my_creator_completion_approval_notice_record(v_notice.id, v_deal, v_approval)) then
      raise exception 'Unrelated Creator read the approval record';
    end if;
    perform pg_catalog.set_config('request.jwt.claim.sub', v_brand::text, true);
    if exists (select 1 from public.get_my_creator_completion_approval_notice_record(v_notice.id, v_deal, v_approval)) then
      raise exception 'Brand approval actor read the Creator-owned approval notice';
    end if;
    reset role;

    -- Preserve the receipt and change the current deal independently of it.
    insert into public.contract_versions (deal_id, version, commercial_terms, created_by_user_id)
    values (v_deal, 2, '{}'::jsonb, v_brand);
    update public.deals set stage = 'read_only_archive', current_contract_version = 2 where id = v_deal;

    -- These corruptions are confined to the synthetic notice in this transaction.
    perform pg_catalog.set_config('request.jwt.claim.sub', v_creator::text, true);
    update public.in_app_notifications set recipient_role = 'brand', event_type = 'completion_submitted'
    where id = v_notice.id;
    set local role authenticated;
    if exists (select 1 from public.get_my_creator_completion_approval_notice_record(v_notice.id, v_deal, v_approval)) then
      raise exception 'Creator read accepted a notice with the wrong recipient role';
    end if;
    reset role;
    update public.in_app_notifications set recipient_role = 'creator', event_type = 'completion_approved',
      created_at = v_notice.created_at + interval '1 second'
    where id = v_notice.id;
    set local role authenticated;
    if exists (select 1 from public.get_my_creator_completion_approval_notice_record(v_notice.id, v_deal, v_approval)) then
      raise exception 'Creator read accepted a notice issued at a different time from the receipt';
    end if;
    reset role;
    update public.in_app_notifications set created_at = v_notice.created_at where id = v_notice.id;

    set local role authenticated;
    select * into strict v_history from public.get_my_creator_completion_approval_notice_record(v_notice.id, v_deal, v_approval);
    perform public.get_my_creator_completion_approval_notice_record(v_notice.id, v_deal, v_approval);
    if v_history.contract_version is distinct from 1 or v_history.approved_at is distinct from v_receipt.created_at
        or v_history.payment_blocker is distinct from v_case.blocker then
      raise exception 'After archive and a new version, Creator lost the original approval for %', v_case.schedule;
    end if;
    reset role;
    select count(*) into v_outbound_jobs from cosign_private.notification_delivery_outbox where notification_id = v_notice.id;
    if not exists (select 1 from public.in_app_notifications notice where notice is not distinct from v_notice)
        or not exists (select 1 from cosign_private.deal_completion_requests receipt where receipt is not distinct from v_receipt)
        or (select count(*) from public.in_app_notifications where deal_id = v_deal) <> v_related_notice_count
        or (select count(*) from public.audit_events where subject_type = 'deal' and subject_id = v_deal) <> v_related_audit_count
        or (select count(*) from cosign_private.notification_delivery_outbox delivery
          join public.in_app_notifications notice on notice.id = delivery.notification_id where notice.deal_id = v_deal)
          <> v_related_outbox_count or v_outbound_jobs <> 0
        or (select jsonb_agg(to_jsonb(obligation) order by obligation.id)
          from public.deal_payment_obligations obligation where deal_id = v_deal) is distinct from v_obligations
        or not exists (select 1 from public.deals where id = v_deal and stage = 'read_only_archive' and current_contract_version = 2) then
      raise exception 'Approval read mutated history, deal state, notifications or outbound delivery';
    end if;
    raise notice 'Creator completion approval notice % PASS: original approval, access and read-only behavior', v_case.schedule;
  end loop;
end;
$$;

rollback;
select 'creator_completion_approval_notice_record PASS' as result;
