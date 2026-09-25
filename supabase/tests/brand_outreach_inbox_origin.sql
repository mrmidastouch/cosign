-- Run after campaign_outreach_offers.sql with its campaign and deal fixtures.
select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000026', false);
set role authenticated;
do $$
declare
  v_workspace uuid := current_setting('cosign.test.outreach_workspace')::uuid;
  v_outreach uuid := current_setting('cosign.test.outreach_deal')::uuid;
  v_row record;
begin
  select * into v_row from public.list_brand_private_inbox(v_workspace)
    where deal_id = v_outreach;
  if not found or v_row.deal_origin <> 'brand_outreach'
      or pg_catalog.to_jsonb(v_row) ? 'outreach_offer_id' then
    raise exception 'Brand Inbox mislabeled direct outreach or exposed its offer ID';
  end if;
  select * into v_row from public.list_brand_private_inbox(v_workspace)
    where creator_profile_id = '10000000-0000-0000-0000-000000000091';
  if not found or v_row.deal_origin <> 'campaign_application' then
    raise exception 'Brand Inbox mislabeled an accepted application';
  end if;
end;
$$;
reset role;
select 'brand_outreach_inbox_origin PASS' as result;
