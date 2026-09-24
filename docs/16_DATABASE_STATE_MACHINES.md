# DATABASE_STATE_MACHINES

## Core principle

Use explicit state machines and event/audit records instead of scattered booleans. Every consequential transition validates actor, current state, authorization, version, idempotency key where appropriate, timestamp, and notification side effects.

## Campaign

### States

- `draft`
- `pending_checks`
- `published`
- `applications_paused`
- `paused`
- `filled_or_closed`
- `archived`
- `removed`

### Transition requirements

- Reject impossible backward/sideways transitions unless an explicit correction path exists.
- Preserve prior versions/history for contracts, deliverables, payments, and material campaign edits.
- Never infer truth solely from UI color or client navigation.
- Retry-safe server mutations must not duplicate records, credits, payments, applications, or messages.

## Application

### States

- `draft`
- `submitted`
- `under_review`
- `accepted`
- `passed`
- `withdrawn_by_creator_if_supported`
- `campaign_closed`

### Transition requirements

- Reject impossible backward/sideways transitions unless an explicit correction path exists.
- Preserve prior versions/history for contracts, deliverables, payments, and material campaign edits.
- Never infer truth solely from UI color or client navigation.
- Retry-safe server mutations must not duplicate records, credits, payments, applications, or messages.

## OutreachOffer

### States

- `created`
- `sent`
- `opened`
- `negotiating`
- `contract_ready`
- `withdrawn_pre_start`
- `accepted_signed`
- `expired_if_policy_added`

### Transition requirements

- Reject impossible backward/sideways transitions unless an explicit correction path exists.
- Preserve prior versions/history for contracts, deliverables, payments, and material campaign edits.
- Never infer truth solely from UI color or client navigation.
- Retry-safe server mutations must not duplicate records, credits, payments, applications, or messages.

## Contract

### States

- `draft_generated`
- `brand_review`
- `sent`
- `creator_review`
- `negotiating`
- `superseded`
- `signed`
- `withdrawn_pre_start`
- `voided`
- `completed_archive`

### Transition requirements

- Reject impossible backward/sideways transitions unless an explicit correction path exists.
- Preserve prior versions/history for contracts, deliverables, payments, and material campaign edits.
- Never infer truth solely from UI color or client navigation.
- Retry-safe server mutations must not duplicate records, credits, payments, applications, or messages.

## Deal

### States

- `accepted_or_outreach`
- `contract_pending`
- `signed_pre_start`
- `in_progress`
- `creator_marked_complete`
- `brand_dispute`
- `approved`
- `payment_due`
- `payment_in_progress`
- `completed`
- `read_only_archive`

### Transition requirements

- Reject impossible backward/sideways transitions unless an explicit correction path exists.
- Preserve prior versions/history for contracts, deliverables, payments, and material campaign edits.
- Never infer truth solely from UI color or client navigation.
- Retry-safe server mutations must not duplicate records, credits, payments, applications, or messages.

## Deliverable

### States

- `not_started`
- `draft_link`
- `submitted`
- `replaced_pre_review`
- `in_review`
- `revision_requested`
- `resubmitted`
- `approved`

### Transition requirements

- Reject impossible backward/sideways transitions unless an explicit correction path exists.
- Preserve prior versions/history for contracts, deliverables, payments, and material campaign edits.
- Never infer truth solely from UI color or client navigation.
- Retry-safe server mutations must not duplicate records, credits, payments, applications, or messages.

## PaymentObligation

### States

- `scheduled`
- `payment_due`
- `submitted`
- `awaiting_funding`
- `pending`
- `available`
- `partially_withdrawn`
- `withdrawn`
- `canceled_pre_withdrawal`
- `failed_returned_to_brand`
- `adjusted`
- `overdue`
- `disputed`

### Transition requirements

- Reject impossible backward/sideways transitions unless an explicit correction path exists.
- Preserve prior versions/history for contracts, deliverables, payments, and material campaign edits.
- Never infer truth solely from UI color or client navigation.
- Retry-safe server mutations must not duplicate records, credits, payments, applications, or messages.

## Withdrawal

### States

- `draft`
- `requested`
- `processor_pending`
- `completed`
- `failed`
- `reversed_if_processor_reports_but_never_silent_clawback`

### Transition requirements

- Reject impossible backward/sideways transitions unless an explicit correction path exists.
- Preserve prior versions/history for contracts, deliverables, payments, and material campaign edits.
- Never infer truth solely from UI color or client navigation.
- Retry-safe server mutations must not duplicate records, credits, payments, applications, or messages.

## SocialConnection

### States

- `not_connected`
- `authorization_pending`
- `connected`
- `sync_pending`
- `healthy`
- `permission_limited`
- `disconnected`
- `revoked`
- `provider_unavailable`

### Transition requirements

- Reject impossible backward/sideways transitions unless an explicit correction path exists.
- Preserve prior versions/history for contracts, deliverables, payments, and material campaign edits.
- Never infer truth solely from UI color or client navigation.
- Retry-safe server mutations must not duplicate records, credits, payments, applications, or messages.

## Friendship

### States

- `none`
- `outgoing_pending`
- `incoming_pending`
- `friends`
- `removed`
- `blocked`

### Transition requirements

- Reject impossible backward/sideways transitions unless an explicit correction path exists.
- Preserve prior versions/history for contracts, deliverables, payments, and material campaign edits.
- Never infer truth solely from UI color or client navigation.
- Retry-safe server mutations must not duplicate records, credits, payments, applications, or messages.

## CircleMembership

### States

- `none`
- `invited`
- `requested_if_policy_allows`
- `member`
- `moderator_if_policy_allows`
- `owner`
- `left`
- `removed`
- `blocked`

### Transition requirements

- Reject impossible backward/sideways transitions unless an explicit correction path exists.
- Preserve prior versions/history for contracts, deliverables, payments, and material campaign edits.
- Never infer truth solely from UI color or client navigation.
- Retry-safe server mutations must not duplicate records, credits, payments, applications, or messages.

## QuestAssignment

### States

- `assigned`
- `in_progress`
- `completed_uncredited`
- `credited`
- `expired`
- `voided_or_corrected`

### Transition requirements

- Reject impossible backward/sideways transitions unless an explicit correction path exists.
- Preserve prior versions/history for contracts, deliverables, payments, and material campaign edits.
- Never infer truth solely from UI color or client navigation.
- Retry-safe server mutations must not duplicate records, credits, payments, applications, or messages.

## Notification

### States

- `created`
- `push_queued`
- `push_delivered_or_failed`
- `unread`
- `read`
- `archived_if_supported`

### Transition requirements

- Reject impossible backward/sideways transitions unless an explicit correction path exists.
- Preserve prior versions/history for contracts, deliverables, payments, and material campaign edits.
- Never infer truth solely from UI color or client navigation.
- Retry-safe server mutations must not duplicate records, credits, payments, applications, or messages.

## SupportTicket

### States

- `draft`
- `submitted`
- `triaged`
- `waiting_on_user`
- `in_progress`
- `resolved`
- `closed`
- `reopened`

### Transition requirements

- Reject impossible backward/sideways transitions unless an explicit correction path exists.
- Preserve prior versions/history for contracts, deliverables, payments, and material campaign edits.
- Never infer truth solely from UI color or client navigation.
- Retry-safe server mutations must not duplicate records, credits, payments, applications, or messages.

## Data record register

| Record | Essential responsibility |
|---|---|
| UserIdentity | auth user ID, provider identities, verified contacts, account status, security events |
| WorkspaceMembership | user, creator/brand/staff context, workspace, capability/role, invite/revoke state |
| CreatorProfile | public identity, handle, bio, portrait, experience, interests, niches, signature, privacy |
| BrandWorkspace | brand identity, handle, logo, verified contact/business state, about, industry |
| SocialConnection | platform/provider account ID, owner, authorization state, token reference, scopes, sync/revoke state |
| FeaturedAccount | creator, social connection, order, visibility |
| PortfolioItem | creator, source/link/media, type, order, visibility, moderation |
| Campaign | brand, type, title, brief/terms, status, intake state, version, publish/close dates |
| CampaignMedia | brand logo ref, Shop product gallery, optional Shop product video, reference examples |
| Application | creator, campaign/version, account IDs, pitch, brand-side status, timestamps |
| Deal | campaign/application/outreach relation, signed terms snapshot, stage, parties, dates, closeout |
| Contract | deal, version, terms, document/hash if used, signature/audit events |
| Deliverable | deal, label, submitted link, versions, review/revision state, due date |
| PaymentSchedule | deal, cadence, amount/formula, due dates, source contract version |
| PaymentTransaction | obligation, processor refs, state, amount/currency, adjustments/failures |
| WalletLedger | creator money ledger events and available/pending derivation |
| Withdrawal | creator, amount, destination token/ref, processor state, timestamps |
| Review | deal, reviewer/reviewed party, anonymous/reveal state, eligibility, rolling-window inclusion |
| MetricSnapshot | source, account/deal/creative, period, units, sync state, provenance |
| QuestAssignment | creator/date/type/target/reward/progress/completion/source events |
| CreditLedger | role-scoped immutable credit earn/reversal entries |
| Friendship | pair, request/accept/remove/block state |
| Circle | owner, focus, description, privacy, channel config |
| CircleMembership | circle, user, role/state/invite source |
| Thread | scope type, campaign/deal/circle/friend reference, participants |
| Message | thread, sender, body/link/media ref if allowed, delivery/read state |
| Notification | event, object, recipient, read/push/email delivery, deep link |
| SupportTicket | reporter, context, description, attachment refs, routing/resolution |
| AuditEvent | actor, action, object, version/prior/new reference, request/device context |
