-- Run after 20261107000600_account_deletion_retained_record_redaction.sql.
-- Uses the signed synthetic Brand contract from deal_contract_lifecycle.sql
-- in the same disposable database. No hosted data or real account is touched.

begin;

insert into cosign_private.account_deletion_requests (
  request_id, owner_user_id, status, requested_at, confirmed_at, scheduled_at,
  cancellation_deadline_at, deletion_started_at, worker_lease_until,
  erasure_phase, worker_lease_token, storage_cleanup_completed_at
) values
  (
    '00000000-0000-0000-0000-000000007061',
    '00000000-0000-0000-0000-000000000091',
    'processing', now() - interval '40 days', now() - interval '40 days',
    now() - interval '9 days', now() - interval '10 days', now() - interval '1 hour',
    now() + interval '5 minutes', 'relational',
    '00000000-0000-0000-0000-000000007161', now()
  ),
  (
    '00000000-0000-0000-0000-000000007062',
    '00000000-0000-0000-0000-000000000026',
    'processing', now() - interval '40 days', now() - interval '40 days',
    now() - interval '9 days', now() - interval '10 days', now() - interval '1 hour',
    now() + interval '5 minutes', 'relational',
    '00000000-0000-0000-0000-000000007162', now()
  );

select pg_catalog.set_config('request.jwt.claim.role', 'service_role', true);

-- A valid deletion context for the Creator cannot redact a different user's
-- Brand signature, even though the worker role can operate this private table.
select pg_catalog.set_config(
  'cosign.account_deletion_request_id',
  '00000000-0000-0000-0000-000000007061', true
);
select pg_catalog.set_config(
  'cosign.account_deletion_owner_user_id',
  '00000000-0000-0000-0000-000000000091', true
);

do $$
declare
  v_deal_id uuid;
begin
  select deal.id into v_deal_id
    from public.deals deal
    where deal.application_id = 'a9300000-0000-0000-0000-000000000091';
  if v_deal_id is null or not exists (
    select 1 from cosign_private.deal_contract_brand_signature_evidence evidence
    where evidence.deal_id = v_deal_id
      and evidence.signer_user_id = '00000000-0000-0000-0000-000000000026'
  ) then
    raise exception 'synthetic Brand signature fixture is unavailable';
  end if;

  begin
    update cosign_private.deal_contract_brand_signature_evidence evidence
      set signer_user_id = null
      where evidence.deal_id = v_deal_id
        and evidence.signer_user_id = '00000000-0000-0000-0000-000000000026';
    raise exception 'Creator deletion context redacted the Brand signer';
  exception when sqlstate '55000' then
    if sqlerrm <> 'brand_contract_signature_evidence_is_immutable' then
      raise;
    end if;
  end;

  if not exists (
    select 1 from cosign_private.deal_contract_brand_signature_evidence evidence
    where evidence.deal_id = v_deal_id
      and evidence.signer_user_id = '00000000-0000-0000-0000-000000000026'
  ) then
    raise exception 'rejected cross-account redaction changed the signer';
  end if;
end;
$$;

-- The same narrow operation succeeds when the leased context matches the
-- exact Brand signer, preserving the commercial and signature evidence.
select pg_catalog.set_config(
  'cosign.account_deletion_request_id',
  '00000000-0000-0000-0000-000000007062', true
);
select pg_catalog.set_config(
  'cosign.account_deletion_owner_user_id',
  '00000000-0000-0000-0000-000000000026', true
);

do $$
declare
  v_deal_id uuid;
  v_before jsonb;
  v_after jsonb;
begin
  select deal.id into v_deal_id
    from public.deals deal
    where deal.application_id = 'a9300000-0000-0000-0000-000000000091';
  select pg_catalog.to_jsonb(evidence) into v_before
    from cosign_private.deal_contract_brand_signature_evidence evidence
    where evidence.deal_id = v_deal_id
      and evidence.signer_user_id = '00000000-0000-0000-0000-000000000026';
  if v_before is null then
    raise exception 'synthetic Brand signature fixture is unavailable';
  end if;

  update cosign_private.deal_contract_brand_signature_evidence evidence
    set signer_user_id = null
    where evidence.deal_id = v_deal_id
      and evidence.signer_user_id = '00000000-0000-0000-0000-000000000026';

  select pg_catalog.to_jsonb(evidence) into v_after
    from cosign_private.deal_contract_brand_signature_evidence evidence
    where evidence.deal_id = v_deal_id;
  if v_after ->> 'signer_user_id' is not null
      or v_after ->> 'signature_value' <> '[redacted after account deletion]'
      or (v_after - array['signer_user_id', 'signature_value'])
        is distinct from (v_before - array['signer_user_id', 'signature_value']) then
    raise exception 'Brand signature redaction changed retained contract evidence';
  end if;
end;
$$;

rollback;

select 'account_deletion_retained_record_redaction PASS' as result;
