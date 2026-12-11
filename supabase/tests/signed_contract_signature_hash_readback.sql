-- Disposable-only regression: changing either party's signed value without
-- changing its composite digest must make the signed-record RPC fail closed.
begin;

select pg_catalog.set_config('cosign.test.signed_export_deal_id', (
  select deal.id::text
  from public.deals deal
  where deal.application_id = 'a9300000-0000-0000-0000-000000000091'
  limit 1
), true);
select pg_catalog.set_config('cosign.test.signed_export_contract_version', (
  select deal.current_contract_version::text
  from public.deals deal
  where deal.id = current_setting('cosign.test.signed_export_deal_id')::uuid
), true);
select pg_catalog.set_config('cosign.test.original_brand_signature', (
  select evidence.signature_value
  from cosign_private.deal_contract_brand_signature_evidence evidence
  where evidence.deal_id = current_setting('cosign.test.signed_export_deal_id')::uuid
    and evidence.contract_version = current_setting('cosign.test.signed_export_contract_version')::integer
), true);
select pg_catalog.set_config('cosign.test.original_creator_signature', (
  select evidence.signature_value
  from cosign_private.deal_contract_signature_evidence evidence
  where evidence.deal_id = current_setting('cosign.test.signed_export_deal_id')::uuid
    and evidence.contract_version = current_setting('cosign.test.signed_export_contract_version')::integer
), true);

-- A Brand member may read the full signed agreement only when explicitly
-- assigned campaign-scoped budget access; ordinary active membership is not
-- enough to expose commercial terms or the PDF.
insert into auth.users (id) values ('b1210000-0000-4000-8000-000000000001')
on conflict (id) do nothing;
insert into public.brand_memberships (workspace_id, user_id, role, revoked_at)
select deal.brand_workspace_id, 'b1210000-0000-4000-8000-000000000001', 'editor', null
from public.deals deal
where deal.id = current_setting('cosign.test.signed_export_deal_id')::uuid
on conflict (workspace_id, user_id) do update
  set role = 'editor', revoked_at = null;
insert into public.brand_workspace_member_access (
  workspace_id, user_id, can_view_budget, updated_by_user_id
)
select deal.brand_workspace_id, 'b1210000-0000-4000-8000-000000000001', false,
  membership.user_id
from public.deals deal
join public.brand_memberships membership
  on membership.workspace_id = deal.brand_workspace_id
  and membership.role = 'owner'
  and membership.revoked_at is null
where deal.id = current_setting('cosign.test.signed_export_deal_id')::uuid
limit 1
on conflict (workspace_id, user_id) do update
  set can_view_budget = false;

select pg_catalog.set_config('request.jwt.claim.sub',
  'b1210000-0000-4000-8000-000000000001', true);
select pg_catalog.set_config('request.jwt.claim.role', 'authenticated', true);
set local role authenticated;
do $$
declare
  v_deal_id uuid := current_setting('cosign.test.signed_export_deal_id')::uuid;
begin
  begin
    perform 1 from public.get_signed_deal_contract_record(v_deal_id);
    raise exception 'unscoped_brand_member_read_signed_contract' using errcode = 'P0001';
  exception when insufficient_privilege then
    if sqlerrm <> 'signed_contract_unavailable' then raise; end if;
  end;
end;
$$;
reset role;

update public.brand_workspace_member_access access
set can_view_budget = true
where access.user_id = 'b1210000-0000-4000-8000-000000000001'
  and access.workspace_id = (
    select deal.brand_workspace_id from public.deals deal
    where deal.id = current_setting('cosign.test.signed_export_deal_id')::uuid
  );
insert into public.brand_workspace_campaign_assignments (
  workspace_id, user_id, campaign_id, assigned_by_user_id
)
select deal.brand_workspace_id, 'b1210000-0000-4000-8000-000000000001',
  deal.campaign_id, membership.user_id
from public.deals deal
join public.brand_memberships membership
  on membership.workspace_id = deal.brand_workspace_id
  and membership.role = 'owner'
  and membership.revoked_at is null
where deal.id = current_setting('cosign.test.signed_export_deal_id')::uuid
limit 1
on conflict (workspace_id, user_id, campaign_id) do nothing;

set local role authenticated;
do $$
declare
  v_deal_id uuid := current_setting('cosign.test.signed_export_deal_id')::uuid;
  v_record_count integer;
begin
  select count(*) into v_record_count
  from public.get_signed_deal_contract_record(v_deal_id);
  if v_record_count <> 1 then
    raise exception 'budget_scoped_brand_member_could_not_read_signed_contract';
  end if;
end;
$$;
reset role;

-- Verify the returned record is exactly the current signed content and both
-- immutable signatures for that same version.
do $$
declare
  v_deal_id uuid := current_setting('cosign.test.signed_export_deal_id')::uuid;
  v_record record;
  v_contract public.contract_versions%rowtype;
  v_artifact cosign_private.deal_contract_lifecycle_artifacts%rowtype;
  v_brand cosign_private.deal_contract_brand_signature_evidence%rowtype;
  v_creator cosign_private.deal_contract_signature_evidence%rowtype;
begin
  select * into v_record from public.get_signed_deal_contract_record(v_deal_id);
  if not found then raise exception 'signed_contract_record_disappeared'; end if;
  select contract.* into v_contract
  from public.contract_versions contract
  where contract.deal_id = v_deal_id
    and contract.version = (select deal.current_contract_version
      from public.deals deal where deal.id = v_deal_id);
  select artifact.* into v_artifact
  from cosign_private.deal_contract_lifecycle_artifacts artifact
  where artifact.deal_id = v_deal_id and artifact.contract_version = v_contract.version;
  select evidence.* into v_brand
  from cosign_private.deal_contract_brand_signature_evidence evidence
  where evidence.deal_id = v_deal_id and evidence.contract_version = v_contract.version;
  select evidence.* into v_creator
  from cosign_private.deal_contract_signature_evidence evidence
  where evidence.deal_id = v_deal_id and evidence.contract_version = v_contract.version;
  if v_record.contract_version <> v_contract.version
      or v_record.contract_state <> v_contract.state
      or v_record.deal_stage <> (select deal.stage from public.deals deal where deal.id = v_deal_id)
      or v_record.signing_policy_version <> v_contract.signing_policy_version
      or v_record.legal_template_version <> v_artifact.legal_template_version
      or v_record.legal_template <> v_artifact.legal_template
      or v_record.legal_template_sha256 <> v_contract.legal_template_sha256
      or v_record.legal_template_sha256 <> pg_catalog.encode(
        pg_catalog.sha256(pg_catalog.convert_to(v_record.legal_template, 'UTF8')), 'hex'
      )
      or v_record.consent_statement <> v_artifact.consent_statement
      or v_record.consent_statement_sha256 <> v_artifact.consent_statement_sha256
      or v_record.consent_statement_sha256 <> pg_catalog.encode(
        pg_catalog.sha256(pg_catalog.convert_to(v_record.consent_statement, 'UTF8')), 'hex'
      )
      or v_record.commercial_terms_json <> v_contract.commercial_terms::text
      or v_record.terms_sha256 <> v_contract.commercial_terms_sha256
      or v_record.brand_signature_value <> v_brand.signature_value
      or v_record.brand_signature_sha256 <> v_brand.signature_sha256
      or v_record.brand_signed_at <> v_brand.signed_at
      or v_record.creator_signature_value <> v_creator.signature_value
      or v_record.creator_signature_sha256 <> v_creator.signature_sha256
      or v_record.creator_signed_at <> v_creator.signed_at then
    raise exception 'signed_record_does_not_match_exact_current_version_evidence';
  end if;
end;
$$;

-- The same signed-in member must lose access on a fresh read after their
-- exact campaign assignment is removed, even with the original JWT.
delete from public.brand_workspace_campaign_assignments assignment
using public.deals deal
where deal.id = current_setting('cosign.test.signed_export_deal_id')::uuid
  and assignment.workspace_id = deal.brand_workspace_id
  and assignment.campaign_id = deal.campaign_id
  and assignment.user_id = 'b1210000-0000-4000-8000-000000000001';

set local role authenticated;
do $$
begin
  begin
    perform 1 from public.get_signed_deal_contract_record(
      current_setting('cosign.test.signed_export_deal_id')::uuid
    );
    raise exception 'unassigned_brand_member_read_previously_authorized_contract' using errcode = 'P0001';
  exception when insufficient_privilege then
    if sqlerrm <> 'signed_contract_unavailable' then raise; end if;
  end;
end;
$$;
reset role;

select pg_catalog.set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000091', true);
select pg_catalog.set_config('request.jwt.claim.role', 'authenticated', true);
set local role authenticated;
do $$
declare
  v_deal_id uuid := current_setting('cosign.test.signed_export_deal_id')::uuid;
  v_record_count integer;
begin
  select count(*) into v_record_count
  from public.get_signed_deal_contract_record(v_deal_id);
  if v_record_count <> 1 then
    raise exception 'valid_signed_contract_evidence_was_not_readable';
  end if;
end;
$$;
reset role;

-- A different Creator is not one of this deal's parties and cannot read its
-- signature values or commercial terms.
select pg_catalog.set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000090', true);
select pg_catalog.set_config('request.jwt.claim.role', 'authenticated', true);
set local role authenticated;
do $$
declare
  v_deal_id uuid := current_setting('cosign.test.signed_export_deal_id')::uuid;
begin
  begin
    perform 1 from public.get_signed_deal_contract_record(v_deal_id);
    raise exception 'unrelated_creator_read_signed_contract' using errcode = 'P0001';
  exception when insufficient_privilege then
    if sqlerrm <> 'signed_contract_unavailable' then raise; end if;
  end;
end;
$$;
reset role;

alter table cosign_private.deal_contract_brand_signature_evidence
  disable trigger deal_contract_brand_signature_evidence_immutable;
update cosign_private.deal_contract_brand_signature_evidence
set signature_value = 'Tampered Brand signature'
where deal_id = current_setting('cosign.test.signed_export_deal_id')::uuid
  and contract_version = current_setting('cosign.test.signed_export_contract_version')::integer;
alter table cosign_private.deal_contract_brand_signature_evidence
  enable trigger deal_contract_brand_signature_evidence_immutable;

select pg_catalog.set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000091', true);
select pg_catalog.set_config('request.jwt.claim.role', 'authenticated', true);
set local role authenticated;
do $$
declare
  v_deal_id uuid := current_setting('cosign.test.signed_export_deal_id')::uuid;
begin
  begin
    perform 1 from public.get_signed_deal_contract_record(v_deal_id);
    raise exception 'tampered_brand_signature_digest_was_accepted' using errcode = 'P0001';
  exception when sqlstate '55000' then
    if sqlerrm <> 'signed_contract_evidence_unavailable' then raise; end if;
  end;
end;
$$;
reset role;

alter table cosign_private.deal_contract_brand_signature_evidence
  disable trigger deal_contract_brand_signature_evidence_immutable;
update cosign_private.deal_contract_brand_signature_evidence
set signature_value = current_setting('cosign.test.original_brand_signature')
where deal_id = current_setting('cosign.test.signed_export_deal_id')::uuid
  and contract_version = current_setting('cosign.test.signed_export_contract_version')::integer;
alter table cosign_private.deal_contract_brand_signature_evidence
  enable trigger deal_contract_brand_signature_evidence_immutable;

alter table cosign_private.deal_contract_signature_evidence
  disable trigger deal_contract_signature_evidence_immutable;
update cosign_private.deal_contract_signature_evidence
set signature_value = 'Tampered Creator signature'
where deal_id = current_setting('cosign.test.signed_export_deal_id')::uuid
  and contract_version = current_setting('cosign.test.signed_export_contract_version')::integer;
alter table cosign_private.deal_contract_signature_evidence
  enable trigger deal_contract_signature_evidence_immutable;

set local role authenticated;
do $$
declare
  v_deal_id uuid := current_setting('cosign.test.signed_export_deal_id')::uuid;
begin
  begin
    perform 1 from public.get_signed_deal_contract_record(v_deal_id);
    raise exception 'tampered_creator_signature_digest_was_accepted' using errcode = 'P0001';
  exception when sqlstate '55000' then
    if sqlerrm <> 'signed_contract_evidence_unavailable' then raise; end if;
  end;
end;
$$;
reset role;

alter table cosign_private.deal_contract_signature_evidence
  disable trigger deal_contract_signature_evidence_immutable;
update cosign_private.deal_contract_signature_evidence
set signature_value = current_setting('cosign.test.original_creator_signature')
where deal_id = current_setting('cosign.test.signed_export_deal_id')::uuid
  and contract_version = current_setting('cosign.test.signed_export_contract_version')::integer;
alter table cosign_private.deal_contract_signature_evidence
  enable trigger deal_contract_signature_evidence_immutable;

rollback;
select 'signed_contract_signature_hash_readback PASS' as result;
