# MIGRATIONS_RLS_POLICY_PLAN

## Migration discipline
All schema changes are versioned migrations. Avoid one-off dashboard edits that cannot be reproduced. Every migration has forward intent, data/backfill note, RLS impact, index/performance note, rollback/repair strategy, and test coverage.

After applying a migration with Supabase MCP, verify the hosted history and reconcile the local filename to the exact hosted version before pushing. Supabase CLI compares migration timestamps, so matching names and SQL with different timestamps can cause a future `db push` to replay an already-applied change. Compare the hosted SQL payload with the local migration before renaming; do not mutate hosted migration history just to align local filenames.

## RLS test matrix
For each table/object, test at minimum:
- unauthenticated user
- owner creator
- unrelated creator
- authorized brand member
- unrelated brand member
- deal counterparty
- friend with no analytics share
- friend with scoped analytics share
- circle member/nonmember
- authorized staff capability
- unauthorized staff/regular account
- revoked membership/session

## High-risk write surfaces
Applications, accept/pass, campaign publish/edit, contract send/sign, deliverable state, creator completion/dispute, payment submission, payment state webhooks, withdrawal, review eligibility, quest credit ledger, rank computation, circle membership/moderation, staff actions.

These writes should generally go through constrained RPC/server functions/Edge Functions or tightly validated direct mutations where policy is provably safe. Never give broad client UPDATE access to ledger/audit/payment records.

## Storage policy
Public buckets are public only for intended objects; write ownership remains constrained. Private documents use signed URLs/auth checks and short expirations. Delete/revoke flows must clean orphaned objects according to retention rules.
