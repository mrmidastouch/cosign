-- Run after accept_application_deal_draft.sql in a disposable database.
do $$
begin
  if has_function_privilege('anon',
      'public.list_creator_deal_cards(timestamptz,uuid,integer)', 'execute')
      or not has_function_privilege('authenticated',
        'public.list_creator_deal_cards(timestamptz,uuid,integer)', 'execute')
      or (select count(*) from public.deals) <> 2 then
    raise exception 'Creator Deals read grant or fixture is wrong';
  end if;
end;
$$;

select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000001', false);
set role authenticated;
do $$
declare v_card record;
begin
  select * into v_card from public.list_creator_deal_cards();
  if not found or (select count(*) from public.list_creator_deal_cards()) <> 1
      or v_card.campaign_version <> 1
      or v_card.campaign_type <> 'tiktok_shop'
      or v_card.deal_stage <> 'contract_pending'
      or v_card.brand_display_name is null
      or v_card.title <> 'Shop public v1'
      or v_card.campaign_id <> current_setting('cosign.test.shop_id')::uuid then
    raise exception 'Creator did not see one pinned accepted deal';
  end if;
  if pg_catalog.to_jsonb(v_card) ? 'commercial_terms'
      or pg_catalog.to_jsonb(v_card) ? 'legal_template_version'
      or pg_catalog.to_jsonb(v_card) ? 'brand_workspace_id'
      or pg_catalog.to_jsonb(v_card) ? 'accepted_by_user_id' then
    raise exception 'private Brand or contract draft fields leaked';
  end if;
  if (select count(*) from public.list_creator_deal_cards(
      p_before_at => v_card.accepted_at, p_before_id => v_card.deal_id
    )) <> 0 then
    raise exception 'Creator Deals cursor repeated its last row';
  end if;
  begin
    perform * from public.list_creator_deal_cards(p_limit => 51);
    raise exception 'unbounded Creator Deals page accepted';
  exception when invalid_parameter_value then
    if sqlerrm <> 'invalid_creator_deal_query' then raise; end if;
  end;
  begin
    perform * from public.list_creator_deal_cards(p_before_at => now());
    raise exception 'half a Creator Deals cursor accepted';
  exception when invalid_parameter_value then
    if sqlerrm <> 'invalid_creator_deal_query' then raise; end if;
  end;
end;
$$;
reset role;

-- A closed public listing does not erase accepted work from Creator Deals.
begin;
update public.campaigns set state = 'filled_or_closed',
  application_intake = 'closed'
  where id = current_setting('cosign.test.shop_id')::uuid;
set local role authenticated;
do $$
begin
  if (select count(*) from public.list_creator_deal_cards()) <> 1 then
    raise exception 'closing the listing hid accepted work';
  end if;
end;
$$;
rollback;

select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000007', false);
set role authenticated;
do $$
begin
  if (select count(*) from public.list_creator_deal_cards()) <> 1 then
    raise exception 'second accepted Creator could not see their deal';
  end if;
end;
$$;
reset role;

select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000005', false);
set role authenticated;
do $$
begin
  if exists (select 1 from public.list_creator_deal_cards()) then
    raise exception 'passed Creator saw a Deals card';
  end if;
end;
$$;
reset role;

select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000006', false);
set role authenticated;
do $$
begin
  if exists (select 1 from public.list_creator_deal_cards()) then
    raise exception 'Brand member saw Creator Deals cards';
  end if;
end;
$$;
reset role;

select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000004', false);
set role authenticated;
do $$
begin
  if exists (select 1 from public.list_creator_deal_cards()) then
    raise exception 'unrelated user saw accepted work';
  end if;
end;
$$;
reset role;

select 'creator_deal_cards PASS' as result;
