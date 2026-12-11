-- Disposable-only regression for owner-visible Brand verification export data.
begin;

insert into auth.users (id, email, created_at, updated_at, confirmed_at)
values
  ('b7100000-0000-4000-8000-000000000001', 'verification-owner@example.test', now(), now(), now()),
  ('b7100000-0000-4000-8000-000000000002', 'verification-other@example.test', now(), now(), now());
insert into public.profiles (id, kind, handle, display_name, owner_user_id)
values
  ('b7110000-0000-4000-8000-000000000001', 'brand', 'verification-owner', 'Verification Owner',
    'b7100000-0000-4000-8000-000000000001'),
  ('b7110000-0000-4000-8000-000000000002', 'brand', 'verification-other', 'Verification Other',
    'b7100000-0000-4000-8000-000000000002');
insert into public.brand_workspaces (id, profile_id, created_by_user_id)
values
  ('b7120000-0000-4000-8000-000000000001', 'b7110000-0000-4000-8000-000000000001',
    'b7100000-0000-4000-8000-000000000001'),
  ('b7120000-0000-4000-8000-000000000002', 'b7110000-0000-4000-8000-000000000002',
    'b7100000-0000-4000-8000-000000000002');
insert into public.brand_memberships (workspace_id, user_id, role)
values ('b7120000-0000-4000-8000-000000000001',
  'b7100000-0000-4000-8000-000000000001', 'owner');
insert into cosign_private.brand_business_verifications (
  workspace_id, status, provider_code, provider_reference,
  provider_occurred_at, verified_at
) values
  ('b7120000-0000-4000-8000-000000000001', 'verified', 'persona',
    'persona-reference-must-not-export', now(), now()),
  ('b7120000-0000-4000-8000-000000000002', 'pending', 'persona',
    'other-workspace-reference-must-not-export', now(), null);
insert into cosign_private.brand_business_verification_attempts (
  workspace_id, request_id, provider_reference, status, provider_occurred_at
) values
  ('b7120000-0000-4000-8000-000000000001',
    'b7130000-0000-4000-8000-000000000001', 'inq_OwnerOpaqueReference', 'verified', now()),
  ('b7120000-0000-4000-8000-000000000002',
    'b7130000-0000-4000-8000-000000000002', 'inq_OtherOpaqueReference', 'pending', now());

select pg_catalog.set_config('request.jwt.claim.sub',
  'b7100000-0000-4000-8000-000000000001', true);
select pg_catalog.set_config('request.jwt.claim.role', 'authenticated', true);
set local role authenticated;

do $$
declare
  v_export jsonb;
begin
  v_export := public.export_my_account_data(
    'b7140000-0000-4000-8000-000000000001');

  if v_export ->> 'status' <> 'ready'
      or v_export ->> 'export_version' <> '2026-11-07.v1'
      or v_export #>> '{data,brand_business_verifications,0,status}' <> 'verified'
      or v_export #>> '{data,brand_business_verifications,0,provider_code}' <> 'persona'
      or v_export #>> '{data,brand_business_verification_attempts,0,status}' <> 'verified'
      or pg_catalog.jsonb_array_length(v_export #> '{data,brand_business_verifications}') <> 1
      or pg_catalog.jsonb_array_length(v_export #> '{data,brand_business_verification_attempts}') <> 1 then
    raise exception 'Brand verification state is missing or crossed workspace scope';
  end if;

  if v_export::text like '%must-not-export%'
      or v_export::text like '%OpaqueReference%'
      or (v_export #> '{data,brand_business_verifications,0}') ? 'provider_reference'
      or (v_export #> '{data,brand_business_verification_attempts,0}') ? 'request_id' then
    raise exception 'Brand verification export leaked provider or request identifiers';
  end if;
end;
$$;
reset role;

rollback;
select 'account_export_brand_business_verification PASS' as result;
