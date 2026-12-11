-- The founder accepted Cosign's conservative account-deletion defaults on
-- 2026-10-29: 30 days to cancel, retained shared history de-identified,
-- Brand ownership transferred first, and unresolved deals/payments/safety
-- cases held. Record that product decision independently from privacy/legal
-- and operational review. This migration does not enable destructive work.

update cosign_private.account_lifecycle_policy_control
set policy_version = '2026-10-29.founder-deletion-defaults.v1',
    updated_at = pg_catalog.now()
where singleton
  and policy_version = 'pending-founder-and-privacy-review';

