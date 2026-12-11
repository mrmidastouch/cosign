insert into auth.users (id) values
  ('f1100000-0000-0000-0000-000000000001');

do $$
begin
  if has_function_privilege('anon',
      'public.get_brand_contract_card(uuid,uuid)', 'execute')
      or not has_function_privilege('authenticated',
        'public.get_brand_contract_card(uuid,uuid)', 'execute') then
    raise exception 'Brand exact contract-card RPC grants are wrong';
  end if;
end;
$$;

select set_config('cosign.test.contract_card_deal', (
  select deal.id::text from public.deals deal
  where deal.application_id = 'a9300000-0000-0000-0000-000000000091'
), false);
select set_config('cosign.test.contract_card_workspace', (
  select deal.brand_workspace_id::text from public.deals deal
  where deal.id = current_setting('cosign.test.contract_card_deal')::uuid
), false);

select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000026', false);
set role authenticated;
do $$
declare
  v_deal uuid := current_setting('cosign.test.contract_card_deal')::uuid;
  v_workspace uuid := current_setting('cosign.test.contract_card_workspace')::uuid;
  v_card record;
  v_count integer;
begin
  select * into v_card from public.get_brand_contract_card(v_workspace, v_deal);
  if not found or v_card.deal_id <> v_deal
      or v_card.contract_version < 1
      or v_card.creator_profile_id is null
      or v_card.creator_handle is null
      or v_card.contract_state is null
      or pg_catalog.to_jsonb(v_card) ? 'commercial_terms'
      or pg_catalog.to_jsonb(v_card) ? 'selected_accounts' then
    raise exception 'Exact Brand contract card was missing, mismatched, or overbroad';
  end if;

  select count(*) into v_count from public.get_brand_contract_card(
    v_workspace, 'ffffffff-ffff-ffff-ffff-ffffffffffff'
  );
  if v_count <> 0 then
    raise exception 'Exact lookup returned a different deal';
  end if;

  begin
    perform * from public.get_brand_contract_card(
      'ffffffff-ffff-ffff-ffff-ffffffffffff', v_deal
    );
    raise exception 'A non-member workspace was accepted';
  exception when insufficient_privilege then
    if sqlerrm <> 'brand_contract_workspace_unavailable' then raise; end if;
  end;
end;
$$;
reset role;

select set_config('request.jwt.claim.sub',
  'f1100000-0000-0000-0000-000000000001', false);
set role authenticated;
do $$
declare
  v_workspace uuid := current_setting('cosign.test.contract_card_workspace')::uuid;
  v_deal uuid := current_setting('cosign.test.contract_card_deal')::uuid;
begin
  begin
    perform * from public.get_brand_contract_card(v_workspace, v_deal);
    raise exception 'A Creator without Brand membership could read the contract card';
  exception when insufficient_privilege then
    if sqlerrm <> 'brand_contract_workspace_unavailable' then raise; end if;
  end;
end;
$$;
reset role;

select 'brand_contract_card_by_deal PASS' as result;
