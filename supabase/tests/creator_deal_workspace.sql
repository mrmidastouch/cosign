-- Run after brand_outreach_inbox_origin.sql and its deal fixtures.
do $$
begin
  if has_function_privilege('anon',
      'public.get_creator_deal_workspace(uuid)', 'execute')
      or not has_function_privilege('authenticated',
        'public.get_creator_deal_workspace(uuid)', 'execute') then
    raise exception 'Creator workspace RPC grants are wrong';
  end if;
end;
$$;

select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000090', false);
set role authenticated;
do $$
declare
  v_workspace record;
  v_deal uuid := current_setting('cosign.test.outreach_deal')::uuid;
begin
  select * into v_workspace
    from public.get_creator_deal_workspace(v_deal);
  if not found or v_workspace.deal_id <> v_deal
      or v_workspace.campaign_version < 1
      or v_workspace.deal_origin <> 'brand_outreach'
      or v_workspace.deal_stage <> 'accepted_or_outreach'
      or v_workspace.title is null
      or jsonb_typeof(v_workspace.examples) <> 'array'
      or jsonb_typeof(v_workspace.shop_images) <> 'array'
      or pg_catalog.to_jsonb(v_workspace) ? 'commercial_terms'
      or pg_catalog.to_jsonb(v_workspace) ? 'contract_version' then
    raise exception 'Creator workspace missed pinned context, origin, or privacy';
  end if;
end;
$$;
reset role;

-- A different Creator must not use a deal UUID as a private-data oracle.
select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000091', false);
set role authenticated;
do $$
begin
  begin
    perform * from public.get_creator_deal_workspace(
      current_setting('cosign.test.outreach_deal')::uuid);
    raise exception 'another Creator read a private deal workspace';
  exception when insufficient_privilege then
    if sqlerrm <> 'creator_deal_unavailable' then raise; end if;
  end;
end;
$$;
reset role;

select 'creator_deal_workspace PASS' as result;
