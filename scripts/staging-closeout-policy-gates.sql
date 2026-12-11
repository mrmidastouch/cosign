-- Cosign Staging-only Closeout Policy Gates
-- Safe for non-production Staging (`uezrfdruqotvwzlzglqi`) ONLY.
-- NEVER run this in Production (`hecmarjdbxnconcipnxp`).
--
-- Enables:
--   1. Staging-only e-sign policy (`staging-qa-v1`) so signed deals + Stripe Test checkout/payout can run end-to-end
--   2. Account-deletion 30-day cancellation window (destructive erasure switches remain OFF)
--   3. Referral reward 30-day refund/dispute hold window (program remains disabled until explicitly enabled)
--   4. Deal review 14-day (1,209,600s) submission window
--   5. Daily Creator Quests enabled + awards enabled (requires migration 20261211000700 applied first)

BEGIN;

-- 1. Staging-only E-sign / Contract Lifecycle Policy
DO $$
DECLARE
  v_approver_id uuid;
  v_template text := 'Cosign Staging QA Creator-Brand Campaign Agreement (Non-Production Test Policy v1). Governed by New Jersey law. Commercial scope, deliverables, and compensation are pinned to the accepted campaign snapshot.';
  v_consent text := 'I agree to sign this Staging QA agreement electronically and understand this is a non-production test contract.';
BEGIN
  SELECT id INTO v_approver_id FROM auth.users ORDER BY created_at ASC LIMIT 1;
  IF v_approver_id IS NULL THEN
    RAISE EXCEPTION 'No auth.users row found to record Staging QA approver';
  END IF;

  INSERT INTO cosign_private.deal_contract_legal_policies (
    policy_version,
    legal_template_version,
    legal_template,
    legal_template_sha256,
    consent_statement,
    consent_statement_sha256,
    signature_kind,
    retention_policy_version,
    legal_review_reference,
    approved_by_user_id,
    approved_at
  ) VALUES (
    'staging-qa-v1',
    'staging-tpl-v1',
    v_template,
    encode(sha256(convert_to(v_template, 'UTF8')), 'hex'),
    v_consent,
    encode(sha256(convert_to(v_consent, 'UTF8')), 'hex'),
    'typed_name',
    'staging-retention-v1',
    'STAGING-QA-OWNER-AUTHORIZED-2026-12-11',
    v_approver_id,
    now()
  )
  ON CONFLICT (policy_version) DO NOTHING;

  INSERT INTO cosign_private.deal_contract_lifecycle_config (
    singleton,
    enabled,
    active_policy_version,
    updated_at
  ) VALUES (
    true,
    true,
    'staging-qa-v1',
    now()
  )
  ON CONFLICT (singleton) DO UPDATE
    SET enabled = true,
        active_policy_version = excluded.active_policy_version,
        updated_at = now();
END $$;

-- 2. Account-deletion 30-day cancellation window (Staging only; destructive execution remains OFF)
UPDATE cosign_private.account_lifecycle_policy_gates
SET disposition = 'approved',
    reviewer_reference = 'STAGING-QA-30D-2026-12-11',
    approved_at = now(),
    updated_at = now()
WHERE disposition = 'pending';

UPDATE cosign_private.account_lifecycle_policy_control
SET policy_version = 'staging-qa-30d.v1',
    deletion_cancellation_days = 30,
    updated_at = now()
WHERE singleton;

-- 3. Referral reward 30-day hold window (Staging only)
UPDATE cosign_private.referral_program_configuration
SET refund_dispute_window_days = 30,
    configuration_version = configuration_version + 1,
    updated_at = now()
WHERE singleton;

-- 4. Deal review 14-day submission window (1,209,600 seconds)
UPDATE cosign_private.deal_review_configuration
SET submission_window_seconds = 1209600,
    configured_at = clock_timestamp()
WHERE singleton;

-- 5. Enable Daily Creator Quests in Staging (if table exists after 20261127002800..20261211000700)
DO $$
BEGIN
  IF EXISTS (
    SELECT 1 FROM information_schema.tables
    WHERE table_schema = 'cosign_private' AND table_name = 'daily_quest_configuration'
  ) THEN
    INSERT INTO cosign_private.daily_quest_configuration (singleton, enabled, awards_enabled, updated_at)
    VALUES (true, true, true, now())
    ON CONFLICT (singleton) DO UPDATE
      SET enabled = true,
          awards_enabled = true,
          updated_at = now();
  END IF;
END $$;

COMMIT;
