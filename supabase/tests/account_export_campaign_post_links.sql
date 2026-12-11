-- Disposable-only regression for the current export wrapper chain.
begin;

insert into auth.users (id, email, created_at, updated_at, confirmed_at)
values ('67200000-0000-4000-8000-000000000001',
  'campaign-export-owner@example.test', now(), now(), now());
insert into public.profiles (id, kind, handle, display_name, owner_user_id)
values ('67300000-0000-4000-8000-000000000001', 'creator',
  'campaign-export-owner', 'Campaign Export Owner',
  '67200000-0000-4000-8000-000000000001');
insert into public.creator_accounts (user_id, profile_id, onboarding_state)
values ('67200000-0000-4000-8000-000000000001',
  '67300000-0000-4000-8000-000000000001', 'complete');

select pg_catalog.set_config('request.jwt.claim.sub',
  '67200000-0000-4000-8000-000000000001', true);
select pg_catalog.set_config('request.jwt.claim.role', 'authenticated', true);
set local role authenticated;

do $$
declare
  v_export jsonb;
begin
  v_export := public.export_my_account_data(
    '67400000-0000-4000-8000-000000000001');

  if v_export ->> 'status' <> 'ready'
      or v_export ->> 'export_version' <> '2026-11-02.v4'
      or v_export #>> '{data,creator_campaign_linked_tiktok_posts}' <> '[]'
      or pg_catalog.jsonb_typeof(v_export #> '{data,referral_codes}') <> 'array'
      or pg_catalog.jsonb_array_length(v_export #> '{data,referral_codes}') < 1
      or v_export #>> '{data,referral_reward_reversals}' <> '[]' then
    raise exception 'post tracking export fields mismatch (status %, version %, links %, codes %, reversals %)',
      v_export ->> 'status', v_export ->> 'export_version',
      v_export #>> '{data,creator_campaign_linked_tiktok_posts}',
      v_export #>> '{data,referral_codes}',
      v_export #>> '{data,referral_reward_reversals}';
  end if;
end;
$$;
reset role;

rollback;

select 'account_export_campaign_post_links PASS' as result;
