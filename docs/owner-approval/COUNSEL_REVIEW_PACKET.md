# Cosign counsel review packet — privacy, contracts, and account lifecycle

Snapshot from `docs/37_COUNSEL_REVIEW_PACKET.md`, prepared 2026-10-30 with detailed Staging status updated 2026-11-02. The cover sheet and route plan carry the newer 2026-11-05 acceptance summary. Included so this review folder can be shared as a single packet. This is an engineering handoff for qualified counsel and the service owner. It is not legal advice, approved policy text, a user agreement, or authorization to process a deletion. Do not publish it as a policy.

## Current state

- Web and iOS have account export, deletion request, recent-auth confirmation, status, and cancellation flows. A request only enters a review queue; neither client performs account erasure.
- Export responses use an explicit field allowlist. Controlled Staging Creator and Brand-capable QA exports were reviewed; native export UI acceptance remains outstanding.
- Owner-approved product direction includes removal of private identity/profile data with de-identified shared history retained, Brand workspace ownership transfer first, and holds for active deals, unresolved payment obligations, safety cases, connected social accounts, and support cases. The Owner explicitly states that no account-deletion cancellation duration has been approved. Migration `20261108000200_account_deletion_owner_approved_30_day_window.sql` recorded an incorrect approval and remains reflected in Staging; forward correction `20261109000100_account_deletion_duration_pending_owner_correction.sql` is prepared but not yet applied/read back. Requests remain reversible and unscheduled. Counsel/privacy review of the full retention policy remains open; the other gates, scheduling, and destructive execution stay off.
- Migrations `20261029000700`–`20261101000500` are applied and ledger-verified in the non-production Staging project. The 2026-11-02 readback confirms the recent-auth AMR helper, idempotent confirmation function, Brand billing summary, staff review queue, support-ticket hold, and preserved staff capability constraint. The full migration suite passed on a fresh disposable PostgreSQL 17 cluster before deployment. The Staging-pinned erasure worker and gated scheduler were deployed on 2026-11-04; dedicated secrets and execution/worker/erasure switches remain absent/off, and all 11 privacy/operations gates are pending. No account or file has been erased.
- `/privacy`, `/terms`, and `/community-guidelines` are pre-launch status pages. `/account-deletion` describes the current request path, not a complete retention policy. Contract send/sign/start remains gated until an approved policy/configuration and controlled acceptance exist.

## Source-derived erasure map for review

These are current source-code effects, not recommendations about what the law requires. The migration must be revised if counsel or the service owner approves a different outcome.

| Area | Current source behavior after a due request passes all gates | Counsel / operations review needed |
|---|---|---|
| Identity and profiles | Deletes the Auth user after database work completes. Replaces the profile handle with a former-member identifier, clears display name details (sets a neutral label), avatar, bio, publication state, and completion request; removes Creator/Brand profile-detail rows. Clears the Brand workspace contact email and detaches the Creator account from the Auth user while retaining shared work references. | Confirm the identity fields removed, the neutral retained profile, public-cache invalidation, any required identity or business-verification records, and their exact retention periods. |
| Provider credentials and analytics | Requires provider connections to be disconnected before processing. Removes OAuth attempts/credentials, social connection selections, sync state, and stored performance snapshots for Instagram, TikTok, and YouTube. | Confirm provider-side revocation behavior, proof of revocation, and any vendor-side residual data. |
| Media and Storage | Removes the owner's profile and campaign media records, then deletes eligible owner-owned objects from `public-profile-media`, `brand-public-media`, and `campaign-shop-media`. The manifest excludes registered campaign Shop images and profile media referenced by another owner. Uploads remain allowed during the grace period and are blocked after processing claims the request. | Confirm treatment of shared/public copies, CDN/cache copies, backups, logs, and provider copies; verify exact bucket and shared-object exceptions. |
| Friends, Circles, and private messages | Deletes Friend relationships, blocks, consent state, requests/events, private Friend threads/messages, Circle invitations, and queued Friend-message notices. Closes Creator Circles owned by the account. Removes the account's authored deal, campaign-room, and Circle message text; redacts Circle moderation text and membership-event identity/details. | Confirm whether any private conversation, report, moderation, or shared-room evidence must instead be retained, redacted differently, or held; specify behavior for open complaints/investigations. |
| Campaigns and deals | Clears the account's application pitch while retaining the application/deal history. Retains shared campaign/deal/contract records in de-identified form. | Confirm which public/shared records remain visible to counterparties, what becomes anonymous, and whether any draft, declined application, delivered media, or campaign copy must be removed. |
| Payment, contract, and audit evidence | Keeps payment event amounts/times but clears actor attribution. Keeps contract signature evidence while clearing the signer pointer and replacing the signature value. Redacts matching account IDs and email from audit JSON and repoints account-subject audit rows to the deletion request. | Counsel must identify which financial, tax, contract, signature, and audit evidence must be retained, in what form, with what access restrictions and retention duration. Confirm whether replacing a typed signature is appropriate. |
| Private operations and progress | Deletes personal notifications, delivery outboxes, support tickets, export jobs, request-idempotency rows, account media manifests, Creator Credits/ledger entries, streak check-ins, and verified progress events. Redacts safety-report details; unresolved safety cases block processing. | Confirm retention of resolved support/safety records, fraud/abuse evidence, and request receipts; define review ownership, response target, escalation, and user contact channel. |
| Other Auth references | A final catalog-driven pass covers single-column foreign keys to `auth.users` in `public` and `cosign_private`: if the Auth reference is part of a row's primary key, the row is deleted; otherwise the Auth pointer is nulled. The deletion request owner pointer is kept until earlier redaction finishes, then removed. | Generate and review the complete table/field list against the exact Staging schema before applying. Decide how new tables and future migrations are added to this policy; do not rely on an unreviewed dynamic sweep as the sole inventory. |
| Backups and export files | The source worker handles listed live Storage objects and relational rows. Native temporary exports are app-owned and expire locally; web exports are allowlisted responses. | Backup/restore retention and purge behavior, export download access/expiry, user verification, and support handling are not settled in this packet and require explicit review. |

## Decisions requested from counsel

### Privacy, retention, and deletion

1. Identify applicable company/user jurisdictions and the correct privacy-law review scope.
2. Approve or amend each row in the erasure map, review the unresolved account-deletion cancellation duration, and review the listed holds for additional holds or exceptions. Any change to the selected duration requires fresh Owner approval.
3. Supply a table/field/object retention matrix with the event that starts each period, the period itself, access restrictions, deletion or de-identification action, backup/vendor treatment, and legal-hold behavior.
4. Decide how retained contract, payment/tax, audit, safety, support, campaign, deliverable, and message records should be de-identified and who may access them.
5. Approve the export allowlist, delivery/access model, expiry, failure/retry handling, and user-facing description.
6. Review provider disconnection/revocation and the treatment of data already copied to provider or CDN systems.

### Contracts and Terms

1. Approve the applicable jurisdiction, agreement parties, contract template, electronic-signature method, consent wording, versioning, and evidence required to demonstrate assent.
2. Review Creator/Brand duties, deliverable acceptance and content rights/licenses, campaign cancellation/termination, compensation schedules, late payment, refunds/disputes, taxes, and changes after signing.
3. Confirm which features remain disabled until the reviewed terms and policy/configuration are installed. Do not enable contract lifecycle actions from this packet alone.

### Public policies, community, and support

1. Review eligibility/account rules, platform role, prohibited conduct, reporting, moderation, enforcement, appeals, and Circle/message safety rules for Terms and Community Guidelines.
2. Review the Privacy Policy against actual collection, purpose, sharing, analytics, social metrics, payments, security, and retention behavior.
3. Decide whether Discord remains the only public support route, and approve the support staffing/contact and any response-time commitment before private-ticket or staffed-support promises are enabled.

## Decisions requested from the service owner

- Name the counsel/privacy reviewer and the service owner who will approve the operational runbook.
- Define who receives deletion requests, completion verification, escalation/retry ownership, and the user-facing completion target.
- Confirm backup and restore procedures, supported provider disconnects, and how a deletion request is handled if an external service cannot revoke access.
- Approve the exact policy version only after counsel's written review; keep migration, scheduler, and worker flags off until Staging schema inspection and controlled acceptance are complete.

## Safe next sequence

1. Counsel reviews this snapshot alongside [`31_ACCOUNT_LIFECYCLE_READINESS.md`](../31_ACCOUNT_LIFECYCLE_READINESS.md), [`10_PAYMENTS_WALLET_CONTRACTS.md`](../10_PAYMENTS_WALLET_CONTRACTS.md), [`26_WEB_LEGAL_SUPPORT_PAGES.md`](../26_WEB_LEGAL_SUPPORT_PAGES.md), and [`19_SUPPORT_MODERATION_ADMIN.md`](../19_SUPPORT_MODERATION_ADMIN.md) when those source references are available.
2. Record approvals and unresolved items in the open-decisions log; revise the field-level matrix and source migrations to match.
3. Apply and inspect the deletion migrations in Staging only after approval. Keep the worker and schedule off during schema/privilege review.
4. Run controlled disposable-account acceptance with every switch still default-off until the review, operations path, and Staging acceptance are recorded.
5. Make a separate release decision before any Production deployment or destructive execution. Publish final policy text only after counsel review.

No external message has been sent, no hosted database was changed, and no legal text or destructive operation was enabled while preparing this packet.
