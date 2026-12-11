-- Run after public_brand_campaign_cards.sql and its campaign fixtures.
do $$
begin
  if has_function_privilege('anon',
      'public.list_brand_contract_cards(uuid,timestamptz,uuid,integer)', 'execute')
      or not has_function_privilege('authenticated',
        'public.list_brand_contract_cards(uuid,timestamptz,uuid,integer)', 'execute')
      or has_function_privilege('anon',
        'public.save_brand_contract_draft_terms(uuid,integer,uuid,text,text)', 'execute')
      or not has_function_privilege('authenticated',
        'public.save_brand_contract_draft_terms(uuid,integer,uuid,text,text)', 'execute') then
    raise exception 'Brand contract RPC grants are wrong';
  end if;
  if has_table_privilege('authenticated',
      'cosign_private.brand_contract_draft_requests', 'select')
      or has_table_privilege('authenticated',
        'cosign_private.brand_contract_draft_requests', 'insert')
      or has_table_privilege('authenticated',
        'public.contract_versions', 'insert')
      or has_table_privilege('authenticated',
        'public.contract_versions', 'update') then
    raise exception 'Brand contract draft tables allow direct writes or request reads';
  end if;
end;
$$;

select set_config('cosign.test.contract_deal', (
  select deal.id::text from public.deals deal
  where deal.application_id = 'a9300000-0000-0000-0000-000000000091'
), false);
select set_config('cosign.test.contract_workspace',
  (select deal.brand_workspace_id::text from public.deals deal
    where deal.id = current_setting('cosign.test.contract_deal')::uuid), false);
select set_config('cosign.test.contract_original_terms', (
  select contract.commercial_terms::text from public.contract_versions contract
  where contract.deal_id = current_setting('cosign.test.contract_deal')::uuid
    and contract.version = 1
), false);

select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000026', false);
set role authenticated;
do $$
declare
  v_deal uuid := current_setting('cosign.test.contract_deal')::uuid;
  v_workspace uuid := current_setting('cosign.test.contract_workspace')::uuid;
  v_card record;
  v_version integer;
begin
  select * into v_card from public.list_brand_contract_cards(v_workspace, null, null, 50)
    where deal_id = v_deal;
  if not found or v_card.contract_version <> 1
      or v_card.contract_state <> 'draft_generated'
      or v_card.campaign_title is null or v_card.creator_handle is null
      or v_card.flat_pay_minor is null or v_card.payment_schedule is not null
      or pg_catalog.to_jsonb(v_card) ? 'commercial_terms'
      or pg_catalog.to_jsonb(v_card) ? 'selected_accounts' then
    raise exception 'Brand contract card mismatch (version_ok %, state_ok %, title_present %, handle_present %, fee_present %, schedule_absent %, raw_snapshot_absent %, selected_accounts_absent %)',
      coalesce(v_card.contract_version = 1, false),
      coalesce(v_card.contract_state = 'draft_generated', false),
      v_card.campaign_title is not null,
      v_card.creator_handle is not null,
      v_card.flat_pay_minor is not null,
      v_card.payment_schedule is null,
      not (pg_catalog.to_jsonb(v_card) ? 'commercial_terms'),
      not (pg_catalog.to_jsonb(v_card) ? 'selected_accounts');
  end if;
  begin
    perform * from public.list_brand_contract_cards(v_workspace, null, null, 0);
    raise exception 'invalid Brand contract list limit was accepted';
  exception when invalid_parameter_value then
    if sqlerrm <> 'invalid_brand_contract_list_request' then raise; end if;
  end;

  select result.contract_version into v_version from
    public.save_brand_contract_draft_terms(
      v_deal, 1, 'b5100000-0000-0000-0000-000000000001', 'monthly',
      'Post two short product videos.'
    ) result;
  if v_version <> 2 then
    raise exception 'first draft save did not append version two';
  end if;
  select result.contract_version into v_version from
    public.save_brand_contract_draft_terms(
      v_deal, 1, 'b5100000-0000-0000-0000-000000000001', 'monthly',
      '  Post two short product videos.  '
    ) result;
  if v_version <> 2 then
    raise exception 'normalized retry did not return its original version';
  end if;
  begin
    perform * from public.save_brand_contract_draft_terms(
      v_deal, 1, 'b5100000-0000-0000-0000-000000000001', 'monthly',
      'Changed terms under a reused key'
    );
    raise exception 'changed terms reused an idempotency key';
  exception when unique_violation then
    if sqlerrm <> 'brand_contract_draft_request_conflict' then raise; end if;
  end;
  begin
    perform * from public.save_brand_contract_draft_terms(
      v_deal, 1, 'b5100000-0000-0000-0000-000000000002', 'monthly',
      'Stale version'
    );
    raise exception 'stale draft version was accepted';
  exception when serialization_failure then
    if sqlerrm <> 'brand_contract_draft_version_changed' then raise; end if;
  end;
  begin
    perform * from public.save_brand_contract_draft_terms(
      v_deal, 2, 'b5100000-0000-0000-0000-000000000003', 'quarterly', ''
    );
    raise exception 'unsupported payment schedule was accepted';
  exception when invalid_parameter_value then
    if sqlerrm <> 'invalid_brand_contract_draft_request' then raise; end if;
  end;
  begin
    perform * from public.save_brand_contract_draft_terms(
      v_deal, 2, 'b5100000-0000-0000-0000-000000000004', 'weekly',
      pg_catalog.repeat('x', 5001)
    );
    raise exception 'oversized draft terms were accepted';
  exception when invalid_parameter_value then
    if sqlerrm <> 'invalid_brand_contract_draft_request' then raise; end if;
  end;
  begin
    perform * from public.save_brand_contract_draft_terms(
      current_setting('cosign.test.outreach_capacity_deal')::uuid, 1,
      'b5100000-0000-0000-0000-000000000007', 'monthly', ''
    );
    raise exception 'signed outreach contract remained editable';
  exception when object_not_in_prerequisite_state then
    if sqlerrm <> 'brand_contract_draft_not_editable' then raise; end if;
  end;
end;
$$;
reset role;

-- A second save appends another immutable version without changing the
-- campaign-pinned compensation or any prior snapshot.
select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000026', false);
set role authenticated;
do $$
declare
  v_deal uuid := current_setting('cosign.test.contract_deal')::uuid;
  v_result record;
begin
  select * into v_result from public.save_brand_contract_draft_terms(
    v_deal, 2, 'b5100000-0000-0000-0000-000000000005', 'weekly', ''
  );
  if v_result.contract_version <> 3
      or v_result.contract_state <> 'draft_generated'
      or v_result.payment_schedule <> 'weekly'
      or v_result.additional_terms is not null then
    raise exception 'second draft save returned unexpected terms';
  end if;
end;
$$;
reset role;

do $$
declare
  v_deal uuid := current_setting('cosign.test.contract_deal')::uuid;
  v_original jsonb := current_setting('cosign.test.contract_original_terms')::jsonb;
  v_version_one jsonb;
  v_version_two jsonb;
  v_version_three jsonb;
  v_audit jsonb;
begin
  select commercial_terms into v_version_one from public.contract_versions
    where deal_id = v_deal and version = 1;
  select commercial_terms into v_version_two from public.contract_versions
    where deal_id = v_deal and version = 2;
  select commercial_terms into v_version_three from public.contract_versions
    where deal_id = v_deal and version = 3;
  if v_version_one <> v_original or v_version_one ? 'draft_terms'
      or v_version_two #>> '{draft_terms,payment_schedule}' <> 'monthly'
      or v_version_two #>> '{draft_terms,additional_terms}' <>
        'Post two short product videos.'
      or v_version_three #>> '{draft_terms,payment_schedule}' <> 'weekly'
      or v_version_three #>> '{draft_terms,additional_terms}' is not null
      or (v_version_one ->> 'flat_pay_minor') is distinct from
        (v_version_three ->> 'flat_pay_minor')
      or (select current_contract_version from public.deals where id = v_deal) <> 3
      or (select state from public.contract_versions
        where deal_id = v_deal and version = 3) <> 'draft_generated'
      or (select sent_at from public.contract_versions
        where deal_id = v_deal and version = 3) is not null
      or (select signed_at from public.contract_versions
        where deal_id = v_deal and version = 3) is not null then
    raise exception 'draft save changed pinned campaign terms or legal state';
  end if;
  select pg_catalog.jsonb_agg(event.details) into v_audit
    from public.audit_events event
    where event.subject_type = 'deal' and event.subject_id = v_deal
      and event.action = 'brand_contract_draft_terms_saved';
  if pg_catalog.jsonb_array_length(v_audit) <> 2
      or v_audit::text like '%Post two short product videos.%' then
    raise exception 'draft audit omitted versions or stored free-text content';
  end if;
end;
$$;

select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000091', false);
set role authenticated;
do $$
declare v_deal uuid := current_setting('cosign.test.contract_deal')::uuid;
begin
  if (select count(*) from public.contract_versions where deal_id = v_deal) <> 0 then
    raise exception 'Creator could read a private Brand contract draft';
  end if;
  begin
    perform * from public.list_brand_contract_cards(
      current_setting('cosign.test.contract_workspace')::uuid, null, null, 50
    );
    raise exception 'Creator read the Brand contract list';
  exception when insufficient_privilege then
    if sqlerrm <> 'brand_contract_workspace_unavailable' then raise; end if;
  end;
end;
$$;
reset role;

select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000093', false);
set role authenticated;
do $$
begin
  begin
    perform * from public.save_brand_contract_draft_terms(
      current_setting('cosign.test.contract_deal')::uuid, 3,
      'b5100000-0000-0000-0000-000000000006', 'monthly', ''
    );
    raise exception 'unrelated Brand edited another workspace contract';
  exception when insufficient_privilege then
    if sqlerrm <> 'brand_contract_unavailable' then raise; end if;
  end;
end;
$$;
reset role;

select 'brand_contract_draft_terms PASS' as result;
