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

-- Exercise more than two pages, including identical acceptance times and
-- distinct microseconds within one millisecond. These fixtures roll back.
begin;
insert into public.campaign_versions (campaign_id, version, kind, title)
select deal.campaign_id, 100 + n, version.kind, 'Disposable paged deal'
from public.deals deal
join public.campaign_versions version on version.campaign_id = deal.campaign_id
  and version.version = deal.campaign_version
cross join generate_series(1, 42) n
where deal.creator_user_id = '00000000-0000-0000-0000-000000000001';

insert into public.campaign_applications (
  id, campaign_id, campaign_version, creator_user_id, creator_profile_id, state
)
select ('ac000000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid,
  deal.campaign_id, 100 + n, deal.creator_user_id, deal.creator_profile_id, 'accepted'
from public.deals deal
cross join generate_series(1, 42) n
where deal.creator_user_id = '00000000-0000-0000-0000-000000000001';

insert into public.deals (
  id, application_id, campaign_id, campaign_version, brand_workspace_id,
  creator_user_id, creator_profile_id, accepted_by_user_id, accepted_at
)
select ('ad000000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid,
  ('ac000000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid,
  deal.campaign_id, 100 + n, deal.brand_workspace_id, deal.creator_user_id,
  deal.creator_profile_id, deal.accepted_by_user_id,
  date_trunc('second', now() + interval '1 day') +
    case when n = 1 then interval '2 microseconds' else interval '1 microsecond' end
from public.deals deal
cross join generate_series(1, 42) n
where deal.creator_user_id = '00000000-0000-0000-0000-000000000001';

select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000001', true);
set local role authenticated;
do $$
declare
  v_before_at timestamptz;
  v_before_id uuid;
  v_row record;
  v_page_size integer;
  v_ids uuid[] := '{}';
  v_expected uuid[];
begin
  select array_agg(deal.id order by deal.accepted_at desc, deal.id desc)
    into v_expected from public.deals deal;
  for page in 1..3 loop
    v_page_size := 0;
    for v_row in select * from public.list_creator_deal_cards(v_before_at, v_before_id, 20)
    loop
      v_ids := array_append(v_ids, v_row.deal_id);
      v_before_at := v_row.accepted_at;
      v_before_id := v_row.deal_id;
      v_page_size := v_page_size + 1;
    end loop;
    if v_page_size <> (case when page < 3 then 20 else 3 end) then
      raise exception 'unexpected Creator Deals page size at page %', page;
    end if;
  end loop;
  if v_ids is distinct from v_expected
      or v_ids[1] <> 'ad000000-0000-4000-8000-000000000001'
      or exists (select 1 from public.list_creator_deal_cards(v_before_at, v_before_id, 20)) then
    raise exception 'Creator Deals cursor lost, repeated, or misordered a deal';
  end if;
end;
$$;
rollback;

select 'creator_deal_cards PASS' as result;
