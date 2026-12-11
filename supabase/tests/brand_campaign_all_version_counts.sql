-- Run after close_campaign_listing.sql and its campaign summary migration.
select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000025', false);
set role authenticated;
do $$
declare
  v_campaign uuid;
  v_summary record;
begin
  v_campaign := current_setting('cosign.test.close_new_ugc_id')::uuid;
  select * into v_summary from public.list_brand_campaign_summaries(
    current_setting('cosign.test.close_ugc_workspace')::uuid
  ) summary where summary.campaign_id = v_campaign;
  if not found or v_summary.published_version <> 2
      or v_summary.applicant_count <> 1
      or v_summary.pending_review_count <> 1
      or v_summary.all_pending_review_count <> 2 then
    raise exception 'Brand summary did not expose pending applications across brief versions';
  end if;
end;
$$;
reset role;

select 'brand_campaign_all_version_counts PASS' as result;
