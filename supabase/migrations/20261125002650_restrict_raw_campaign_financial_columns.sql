-- Authorize this only after web and native use the scoped financial reader.
-- Ordinary snapshots retain their existing rows and nonfinancial columns.
begin;

revoke select on public.campaign_versions, public.campaign_meta_ads_details
  from public, anon, authenticated;
revoke select (flat_pay_minor, currency_code, commission_terms, product_terms, reimbursement_terms)
  on public.campaign_versions from public, anon, authenticated;
revoke select (planned_ad_budget_minor, ad_budget_currency_code)
  on public.campaign_meta_ads_details from public, anon, authenticated;

grant select (
  campaign_id, version, kind, title, brief, requirements, deliverables_summary,
  rights_summary, account_requirements, due_at, created_at, deliverable_items,
  required_two_account_platforms
) on public.campaign_versions to anon, authenticated;
grant select (campaign_id, version, kind, creative_scope, usage_terms)
  on public.campaign_meta_ads_details to anon, authenticated;

commit;
