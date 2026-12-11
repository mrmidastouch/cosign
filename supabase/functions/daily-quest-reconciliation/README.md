# Daily quest reconciliation worker

This Staging-only worker calls the bounded `reconcile_daily_quest_awards` RPC. It returns no account identifiers or evidence, and fails the job when aggregate health reports pending work. The function and the GitHub Actions job are disabled by default. The database also requires both daily quest switches to be enabled, and no reward rules are seeded.

Before enabling in Staging, deploy the ordered daily quest migrations, complete eligibility and provider coverage, establish monitoring and manual review for failures that occurred before evidence capture, and accept the worker with disposable fixtures. Set `COSIGN_BACKEND_ENV=staging`, `COSIGN_DAILY_QUEST_RECONCILIATION_ENABLED=true`, and a dedicated `COSIGN_DAILY_QUEST_RECONCILIATION_WORKER_SECRET` of at least 32 characters in the Edge Function. The GitHub Actions repository needs the matching secret and `COSIGN_STAGING_DAILY_QUEST_RECONCILIATION_ENABLED=true`; scheduled workflows run only from the repository's default branch. The handler pins the exact Staging project and rejects browser-origin requests. No service key is placed in GitHub Actions. Production is not supported.

Local tests use mocks and do not deploy, schedule, or award Credits. No secrets or switches are configured by this source change.
