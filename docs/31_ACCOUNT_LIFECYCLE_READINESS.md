# ACCOUNT_LIFECYCLE_READINESS

Engineering inventory for account deletion and data export. This is not a retention policy or legal advice. No deletion/export operation is implemented by this document.

## Current implementation facts

- The web and iOS clients can sign out. Neither client can delete an Auth user; no account-deletion service or export endpoint exists.
- `/account-deletion` explains that deletion cannot currently be requested or scheduled. The web Creator and Brand profile settings link to that status page.
- Social provider authorization/token storage and provider revocation are not implemented. A saved/displayed handle is not an OAuth connection.
- The confirmed production database has migrations 1–60 applied, most recently reverified read-only on 2026-09-30. The newer local campaign-rule migrations 61–62 are not applied: migration 61 was stopped by the migration-specific production approval gate, and both remain pending explicit approval. Neither migration is required for account deletion or export. This does not provide approval for an account-deletion or export workflow; those still require the product, privacy, and retention decisions below.
- A source scan of local `CREATE TABLE` definitions through migration 47 found 40 direct `auth.users ON DELETE RESTRICT` foreign-key references across 34 tables. The scan did not count transitive references through profiles, workspaces, campaigns, applications, or deals. Core identity rows (`profiles`, `creator_accounts`, `brand_workspaces`, and `brand_memberships`) themselves have restrictive ownership references. Deleting an Auth user directly is therefore expected to fail while dependent data exists.
- Some Auth relationships cascade (for example, preferences and several private retry/request rows); `audit_events.actor_user_id` becomes null. Cascade and nullification alone do not describe what should happen to copied content, subject IDs, audit details, or counterpart-visible records.
- Profile and campaign media objects live in Storage as well as database references. The documented orphan cleanup path is not implemented. A database-only delete could leave private or previously public objects behind.

## Data classes whose disposition must be decided

| Data class | Examples in the current schema | Decision required before implementation |
|---|---|---|
| Sign-in and identity | `auth.users`, `profiles`, `creator_accounts`, `brand_workspaces`, `brand_memberships`, role onboarding drafts | Immediate erase, unpublish then erase, workspace ownership transfer, or a mix; define how a Brand workspace behaves when its owner leaves. |
| Public profile and media | profile details, selected social handles, `profile_media_records`, profile Storage objects | Which fields and objects are removed, how public URLs/caches are invalidated, and when orphaned files are purged. |
| Shared work | campaigns, applications, outreach offers, deals, contract versions, room and private messages, deliverable submissions/reviews | What counterpart users retain, whether authorship is anonymized, and what happens to in-progress work and unresolved disputes. |
| Private operations | notifications, request-idempotency rows, delivery outboxes, support tickets/messages, safety reports/review history | Which records are erased, detached, or preserved, and how access to retained content is limited. Migration 47's support tables are hosted; their retention behavior is still undecided. |
| Audit and evidence | `audit_events` and domain review/history rows | Which actor and subject identifiers are removed or pseudonymized, which content is retained, and for how long. `ON DELETE SET NULL` does not settle these questions. |
| External services | social providers, email, future payments/tax | Confirm whether any external account or credential exists, how revocation/deletion is confirmed, and what externally held records remain. Provider-backed social linking and payment movement are not implemented. |
| User exports | profile, workspace, campaign/deal, message, submission, notification, and account metadata | Exact scope, supported format, privacy of generated files, download expiry, delivery confirmation, and treatment of other people's messages or shared work. No export flow exists. |

## Required product and operational decisions

Before destructive execution or a publishable deletion promise, the founder and counsel/privacy reviewer must approve:

1. Which account types can delete, including the owner/member behavior for a Brand workspace.
2. Re-authentication/MFA requirements, confirmation language, retry behavior, request cancellation, and whether there is a waiting period.
3. A field/table/object retention matrix for identity, private messages, shared campaign/deal records, audit, safety, support, financial/tax evidence, backups, and Storage.
4. The expected treatment of counterpart-visible work, open applications/deals, unpaid obligations, complaints, investigations, and reports.
5. Provider disconnect behavior and whether credentials/authorizations exist outside Cosign.
6. Data export contents, delivery, access control, expiry, and support/failure handling.
7. Who receives requests, how completion is verified, the response/completion target, escalations, and the staffed contact channel.

## Safe implementation sequence after decisions

1. Turn the approved matrix into an explicit schema-by-schema deletion/anonymization plan, including media object cleanup and retained-record access rules.
2. Implement a server-only, owner-verified, idempotent request/confirmation flow. Keep the account active until a durable state transition is committed; do not expose a service-role credential to either client.
3. Execute approved redaction/deletion in a retryable workflow that records content-free audit evidence and handles Auth deletion separately from the database transaction.
4. Verify database rows, counterpart views, signed/public media access, retries, partial failure recovery, and export isolation on disposable and controlled accounts.
5. Publish final user instructions and retention language only after counsel/privacy review and the staffed operations path are ready.

Do not convert this inventory into an automatic cascade, a broad client delete policy, or a claim that deleting the login erases every related record.
