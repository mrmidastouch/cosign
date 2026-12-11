-- Disposable-only regression: an account export must contain the same exact
-- finalized signed record the caller can read directly, and must not expose it
-- to an unrelated account. The signed deal is created by
-- deal_contract_lifecycle.sql earlier in the ordered migration run.
begin;

select pg_catalog.set_config('cosign.test.signed_export_deal_id', (
  select deal.id::text
  from public.deals deal
  where deal.application_id = 'a9300000-0000-0000-0000-000000000091'
  limit 1
), true);
select pg_catalog.set_config('cosign.test.unrelated_export_user_id', coalesce((
  select account.id::text
  from auth.users account
  where not exists (
    select 1 from public.deals deal
    where deal.creator_user_id = account.id
       or exists (
         select 1 from public.brand_memberships membership
         where membership.workspace_id = deal.brand_workspace_id
           and membership.user_id = account.id
           and membership.revoked_at is null
       )
  )
  order by account.id
  limit 1
), ''), true);

select pg_catalog.set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000091', true);
select pg_catalog.set_config('request.jwt.claim.role', 'authenticated', true);
set local role authenticated;
do $$
declare
  v_deal_id uuid := current_setting('cosign.test.signed_export_deal_id')::uuid;
  v_export jsonb;
  v_record jsonb;
  v_expected jsonb;
begin
  v_export := public.export_my_account_data(
    'b7160000-0000-4000-8000-000000000001');
  select item.value into v_record
  from pg_catalog.jsonb_array_elements(
    v_export #> '{data,signed_contract_records}'
  ) item(value)
  where item.value ->> 'deal_id' = v_deal_id::text;
  select pg_catalog.to_jsonb(signed_record) into v_expected
  from public.get_signed_deal_contract_record(v_deal_id) signed_record;

  if v_deal_id is null
      or v_export ->> 'status' <> 'ready'
      or v_export ->> 'export_version' <> '2026-11-12.v2'
      or v_record is null
      or v_record <> (v_expected || pg_catalog.jsonb_build_object('my_role', 'creator'))
      or v_record ->> 'contract_state' not in ('signed', 'completed_archive')
      or v_record ->> 'brand_signature_value' is null
      or v_record ->> 'creator_signature_value' is null
      or v_record ->> 'brand_signature_sha256' is null
      or v_record ->> 'creator_signature_sha256' is null then
    raise exception 'Creator export does not match its finalized signed contract read';
  end if;
end;
$$;
reset role;

select pg_catalog.set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000025', true);
set local role authenticated;
do $$
declare
  v_deal_id uuid := current_setting('cosign.test.signed_export_deal_id')::uuid;
  v_export jsonb;
  v_record jsonb;
  v_expected jsonb;
begin
  v_export := public.export_my_account_data(
    'b7160000-0000-4000-8000-000000000002');
  select item.value into v_record
  from pg_catalog.jsonb_array_elements(
    v_export #> '{data,signed_contract_records}'
  ) item(value)
  where item.value ->> 'deal_id' = v_deal_id::text;
  select pg_catalog.to_jsonb(signed_record) into v_expected
  from public.get_signed_deal_contract_record(v_deal_id) signed_record;

  if v_record is null
      or v_record <> (v_expected || pg_catalog.jsonb_build_object('my_role', 'brand_member')) then
    raise exception 'authorized Brand export does not match its signed contract read';
  end if;
end;
$$;
reset role;

select pg_catalog.set_config('request.jwt.claim.sub',
  current_setting('cosign.test.unrelated_export_user_id'), true);
set local role authenticated;
do $$
declare
  v_deal_id uuid := current_setting('cosign.test.signed_export_deal_id')::uuid;
  v_export jsonb;
begin
  if current_setting('cosign.test.unrelated_export_user_id') = '' then
    raise exception 'disposable fixture has no unrelated account';
  end if;
  v_export := public.export_my_account_data(
    'b7160000-0000-4000-8000-000000000003');
  if exists (
    select 1
    from pg_catalog.jsonb_array_elements(
      v_export #> '{data,signed_contract_records}'
    ) item(value)
    where item.value ->> 'deal_id' = v_deal_id::text
  ) then
    raise exception 'unrelated account received another deal’s signed contract';
  end if;
end;
$$;
reset role;

rollback;
select 'account_export_signed_contract_records PASS' as result;
