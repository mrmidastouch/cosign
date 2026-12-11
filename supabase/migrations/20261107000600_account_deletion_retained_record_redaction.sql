-- The erasure worker clears Auth references before deleting auth.users.
-- Keep payment and contract evidence immutable while allowing only the exact
-- owner-bound identity fields to be de-identified under its leased request.

begin;

create or replace function cosign_private.reject_creator_payment_adjustment_mutation()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_erasure_owner uuid := nullif(pg_catalog.current_setting(
    'cosign.account_deletion_owner_user_id', true
  ), '')::uuid;
begin
  if old.creator_user_id is not null and new.creator_user_id is null
      and (not exists (
        select 1 from auth.users account where account.id = old.creator_user_id
      ) or (
        cosign_private.account_deletion_redaction_context()
        and old.creator_user_id = v_erasure_owner
      ))
      and (pg_catalog.to_jsonb(new) - 'creator_user_id')
        = (pg_catalog.to_jsonb(old) - 'creator_user_id') then
    return new;
  end if;
  raise exception 'creator_payment_adjustment_history_is_immutable'
    using errcode = '55000';
end;
$$;

revoke all on function cosign_private.reject_creator_payment_adjustment_mutation()
  from public, anon, authenticated, service_role;

create or replace function cosign_private.guard_creator_wallet_withdrawal_quote()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_erasure_owner uuid := nullif(pg_catalog.current_setting(
    'cosign.account_deletion_owner_user_id', true
  ), '')::uuid;
begin
  if tg_op = 'DELETE' then
    raise exception 'creator_wallet_withdrawal_quote_is_immutable'
      using errcode = '55000';
  end if;
  if old.owner_user_id is not null and new.owner_user_id is null
      and (not exists (
        select 1 from auth.users account where account.id = old.owner_user_id
      ) or (
        cosign_private.account_deletion_redaction_context()
        and old.owner_user_id = v_erasure_owner
      ))
      and new.quote_id = old.quote_id
      and new.wallet_id = old.wallet_id
      and new.currency_code = old.currency_code
      and new.amount_minor = old.amount_minor
      and new.cosign_fee_minor = old.cosign_fee_minor
      and new.stripe_fee_minor = old.stripe_fee_minor
      and new.payout_amount_minor = old.payout_amount_minor
      and new.wallet_revision = old.wallet_revision
      and new.minimum_amount_minor = old.minimum_amount_minor
      and new.fee_schedule_reference = old.fee_schedule_reference
      and new.quoted_at = old.quoted_at
      and new.expires_at = old.expires_at
      and new.consumed_by_request_id is not distinct from old.consumed_by_request_id
      and new.consumed_at is not distinct from old.consumed_at then
    return new;
  end if;
  if new.quote_id is distinct from old.quote_id
      or new.wallet_id is distinct from old.wallet_id
      or new.owner_user_id is distinct from old.owner_user_id
      or new.currency_code is distinct from old.currency_code
      or new.amount_minor is distinct from old.amount_minor
      or new.cosign_fee_minor is distinct from old.cosign_fee_minor
      or new.stripe_fee_minor is distinct from old.stripe_fee_minor
      or new.payout_amount_minor is distinct from old.payout_amount_minor
      or new.wallet_revision is distinct from old.wallet_revision
      or new.minimum_amount_minor is distinct from old.minimum_amount_minor
      or new.fee_schedule_reference is distinct from old.fee_schedule_reference
      or new.quoted_at is distinct from old.quoted_at
      or new.expires_at is distinct from old.expires_at
      or old.consumed_by_request_id is not null
      or new.consumed_by_request_id is null
      or new.consumed_at is null then
    raise exception 'creator_wallet_withdrawal_quote_is_immutable'
      using errcode = '55000';
  end if;
  return new;
end;
$$;
revoke all on function cosign_private.guard_creator_wallet_withdrawal_quote()
  from public, anon, authenticated, service_role;

create or replace function cosign_private.guard_creator_wallet_withdrawal_request()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_erasure_owner uuid := nullif(pg_catalog.current_setting(
    'cosign.account_deletion_owner_user_id', true
  ), '')::uuid;
begin
  if tg_op = 'DELETE' then
    raise exception 'creator_wallet_withdrawal_history_is_immutable'
      using errcode = '55000';
  end if;
  if old.owner_user_id is not null and new.owner_user_id is null
      and (not exists (
        select 1 from auth.users account where account.id = old.owner_user_id
      ) or (
        cosign_private.account_deletion_redaction_context()
        and old.owner_user_id = v_erasure_owner
      ))
      and new.withdrawal_id = old.withdrawal_id
      and new.request_id = old.request_id
      and new.quote_id = old.quote_id
      and new.wallet_id = old.wallet_id
      and new.currency_code = old.currency_code
      and new.amount_minor = old.amount_minor
      and new.cosign_fee_minor = old.cosign_fee_minor
      and new.stripe_fee_minor = old.stripe_fee_minor
      and new.payout_amount_minor = old.payout_amount_minor
      and new.fee_schedule_reference = old.fee_schedule_reference
      and new.status = old.status
      and new.requested_at = old.requested_at
      and new.cancelled_at is not distinct from old.cancelled_at then
    return new;
  end if;
  if new.withdrawal_id is distinct from old.withdrawal_id
      or new.request_id is distinct from old.request_id
      or new.quote_id is distinct from old.quote_id
      or new.wallet_id is distinct from old.wallet_id
      or (new.owner_user_id is distinct from old.owner_user_id
        and new.owner_user_id is not null)
      or new.currency_code is distinct from old.currency_code
      or new.amount_minor is distinct from old.amount_minor
      or new.cosign_fee_minor is distinct from old.cosign_fee_minor
      or new.stripe_fee_minor is distinct from old.stripe_fee_minor
      or new.payout_amount_minor is distinct from old.payout_amount_minor
      or new.fee_schedule_reference is distinct from old.fee_schedule_reference
      or new.requested_at is distinct from old.requested_at
      or old.status <> 'requested'
      or new.status <> 'cancelled'
      or new.cancelled_at is null then
    raise exception 'creator_wallet_withdrawal_history_is_immutable'
      using errcode = '55000';
  end if;
  return new;
end;
$$;
revoke all on function cosign_private.guard_creator_wallet_withdrawal_request()
  from public, anon, authenticated, service_role;

-- Keep the immutable contract history guards narrowly bound to the identity
-- being erased. A valid worker context alone must not permit redacting another
-- account's approval or signature evidence.
create or replace function cosign_private.guard_deal_contract_legal_policy_update()
returns trigger
language plpgsql security definer set search_path = ''
as $$
declare
  v_erasure_owner uuid := nullif(pg_catalog.current_setting(
    'cosign.account_deletion_owner_user_id', true
  ), '')::uuid;
begin
  if tg_op = 'UPDATE'
      and cosign_private.account_deletion_redaction_context()
      and old.approved_by_user_id = v_erasure_owner
      and new.approved_by_user_id is null
      and (pg_catalog.to_jsonb(new) - 'approved_by_user_id')
          = (pg_catalog.to_jsonb(old) - 'approved_by_user_id') then
    return new;
  end if;
  raise exception 'deal_contract_legal_policy_is_immutable'
    using errcode = '55000';
end;
$$;
revoke all on function cosign_private.guard_deal_contract_legal_policy_update()
  from public, anon, authenticated, service_role;

create or replace function cosign_private.guard_deal_contract_lifecycle_artifact_write()
returns trigger
language plpgsql security definer set search_path = ''
as $$
declare
  v_erasure_owner uuid := nullif(pg_catalog.current_setting(
    'cosign.account_deletion_owner_user_id', true
  ), '')::uuid;
begin
  if tg_op = 'UPDATE'
      and cosign_private.account_deletion_redaction_context()
      and old.approved_by_user_id = v_erasure_owner
      and new.approved_by_user_id is null
      and (pg_catalog.to_jsonb(new) - 'approved_by_user_id')
          = (pg_catalog.to_jsonb(old) - 'approved_by_user_id') then
    return new;
  end if;
  raise exception 'deal_contract_lifecycle_artifacts_are_immutable'
    using errcode = '55000';
end;
$$;
revoke all on function cosign_private.guard_deal_contract_lifecycle_artifact_write()
  from public, anon, authenticated, service_role;

create or replace function cosign_private.guard_deal_contract_signature_evidence_write()
returns trigger
language plpgsql security definer set search_path = ''
as $$
declare
  v_erasure_owner uuid := nullif(pg_catalog.current_setting(
    'cosign.account_deletion_owner_user_id', true
  ), '')::uuid;
begin
  if tg_op = 'UPDATE'
      and cosign_private.account_deletion_redaction_context()
      and old.signer_user_id = v_erasure_owner
      and new.signer_user_id is null
      and new.signature_value = '[redacted after account deletion]'
      and (pg_catalog.to_jsonb(new) - array['signer_user_id', 'signature_value'])
          = (pg_catalog.to_jsonb(old) - array['signer_user_id', 'signature_value']) then
    return new;
  end if;
  raise exception 'deal_contract_signature_evidence_is_immutable'
    using errcode = '55000';
end;
$$;
revoke all on function cosign_private.guard_deal_contract_signature_evidence_write()
  from public, anon, authenticated, service_role;

create or replace function cosign_private.guard_brand_contract_signature_evidence_write()
returns trigger
language plpgsql security definer set search_path = ''
as $$
declare
  v_erasure_owner uuid := nullif(pg_catalog.current_setting(
    'cosign.account_deletion_owner_user_id', true
  ), '')::uuid;
begin
  if tg_op = 'UPDATE'
      and cosign_private.account_deletion_redaction_context()
      and old.signer_user_id = v_erasure_owner
      and new.signer_user_id is null
      and (pg_catalog.to_jsonb(new) - array['signer_user_id', 'signature_value'])
          = (pg_catalog.to_jsonb(old) - array['signer_user_id', 'signature_value']) then
    new.signature_value := '[redacted after account deletion]';
    return new;
  end if;
  raise exception 'brand_contract_signature_evidence_is_immutable'
    using errcode = '55000';
end;
$$;
revoke all on function cosign_private.guard_brand_contract_signature_evidence_write()
  from public, anon, authenticated, service_role;

create or replace function cosign_private.guard_deal_contract_lifecycle_record_write()
returns trigger
language plpgsql security definer set search_path = ''
as $$
declare
  v_erasure_owner uuid := nullif(pg_catalog.current_setting(
    'cosign.account_deletion_owner_user_id', true
  ), '')::uuid;
begin
  if tg_op = 'UPDATE'
      and tg_table_name = 'deal_contract_lifecycle_events'
      and cosign_private.account_deletion_redaction_context()
      and old.actor_user_id = v_erasure_owner
      and new.actor_user_id is null
      and (pg_catalog.to_jsonb(new) - 'actor_user_id')
          = (pg_catalog.to_jsonb(old) - 'actor_user_id') then
    return new;
  end if;
  if tg_op = 'DELETE'
      and tg_table_name = 'deal_contract_lifecycle_requests'
      and cosign_private.account_deletion_redaction_context()
      and old.actor_user_id = v_erasure_owner then
    return old;
  end if;
  raise exception 'deal_contract_lifecycle_records_are_immutable'
    using errcode = '55000';
end;
$$;
revoke all on function cosign_private.guard_deal_contract_lifecycle_record_write()
  from public, anon, authenticated, service_role;

create or replace function cosign_private.audit_staff_support_ticket_assignment()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_actor uuid;
  v_action text;
  v_ticket_id uuid;
  v_staff_user_id uuid;
  v_erasure_owner uuid := nullif(pg_catalog.current_setting(
    'cosign.account_deletion_owner_user_id', true
  ), '')::uuid;
begin
  -- The deletion worker records the lifecycle phase separately. Suppress the
  -- ordinary assignment audit trigger while it clears staff foreign keys so
  -- this cleanup cannot append a fresh, unredacted staff UUID after the
  -- worker's audit-redaction pass. Keep the suppression limited to rows that
  -- actually reference the account being erased.
  if tg_op in ('UPDATE', 'DELETE')
      and cosign_private.account_deletion_redaction_context()
      and (old.staff_user_id = v_erasure_owner
        or old.assigned_by_user_id = v_erasure_owner
        or old.revoked_by_user_id = v_erasure_owner) then
    if tg_op = 'DELETE' then return old; end if;
    return new;
  end if;

  if tg_op = 'DELETE' then
    v_actor := auth.uid();
    v_action := 'support_ticket_assignment_removed';
    v_ticket_id := old.ticket_id;
    v_staff_user_id := old.staff_user_id;
  elsif tg_op = 'INSERT' then
    v_actor := coalesce(new.assigned_by_user_id, auth.uid());
    v_action := 'support_ticket_assigned';
    v_ticket_id := new.ticket_id;
    v_staff_user_id := new.staff_user_id;
  else
    v_actor := coalesce(new.revoked_by_user_id, new.assigned_by_user_id, auth.uid());
    v_action := case when old.revoked_at is null and new.revoked_at is not null
      then 'support_ticket_assignment_revoked' else 'support_ticket_assignment_updated' end;
    v_ticket_id := new.ticket_id;
    v_staff_user_id := new.staff_user_id;
  end if;
  insert into public.audit_events (
    actor_user_id, action, subject_type, subject_id, details
  ) values (
    v_actor, v_action, 'support_ticket', v_ticket_id,
    pg_catalog.jsonb_build_object('staff_user_id', v_staff_user_id)
  );
  if tg_op = 'DELETE' then return old; end if;
  return new;
end;
$$;
revoke all on function cosign_private.audit_staff_support_ticket_assignment()
  from public, anon, authenticated, service_role;

commit;
