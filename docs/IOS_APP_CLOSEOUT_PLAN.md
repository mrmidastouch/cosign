# Cosign iOS App Closeout Plan

## Goal

Complete the remaining iOS product work and controlled Staging acceptance. Keep this to the six workstreams below; do not turn them into a growing pile of unrelated subtasks. Use [the detailed iOS completion checklist](IOS_APP_COMPLETION_CHECKLIST.md) as the evidence log for implementation and acceptance results.

The Owner confirmed on December 3 that day one must support real signed and paid deals on the public website and iOS app. The signed agreement, payment, and payout journeys must pass with test funds before the separate Production release decision.

## Completion rule

A workstream closes when its intended app flow is implemented, the focused controlled-account/device acceptance passes, any failures are fixed and rechecked, and the evidence is recorded in the detailed checklist. If an external or legal gate prevents activation, finish all independent work and record the exact gate and affected action.

Use a short loop: implement one concrete slice; have up to two agents focus on accepting and fixing that slice while the next implementation slice begins; record the result; move on. Avoid audit-only work and repeated broad status reviews.

## Six workstreams

### 1. Campaign-to-deal lifecycle

- Complete Creator application and Brand acceptance/invitation paths, including rank-gated campaign access and Brand Creator ranking.
- Complete versioned contract send, Creator/Brand signatures, countersignature, and party-authorized PDF record.
- Complete installment agreement presentation as part of the signed terms.
- Complete deal chat, live refresh, unread/notice updates, and exact deep-link destinations across both roles.
- Complete deliverable submission, Brand review/approval, completion dispute, Creator response, and authorized staff resolution.

### 2. Payments, Brand verification, and referrals

- Configure and accept Brand business verification in Persona Sandbox; confirm the server payment gate stays closed for unverified workspaces.
- Accept the Stripe Test flow using a synthetic, signed agreement: exact obligation, checkout, provider webhook settlement, Creator ledger credit, Test payout, and retry/reversal handling.
- Accept installment payment cycles end to end, including assigned deliverables, staged obligations, per-cycle settlement, and final-cycle approval.
- Complete Production-capable checkout, signed Stripe event handling, Brand verification, Creator onboarding and payout, and refund/dispute reconciliation. Verify the test and live configurations stay separate, and confirm the approved payment model and tax operations before activation.
- Accept referral attribution, reward accrual, reversal, claim, and staff controls. Keep referral rewards and claims disabled while the reward hold decision is unresolved.
- Keep live money and Production payment settings off during implementation and controlled acceptance.

### 3. Social accounts and content tracking

- Complete Meta/Instagram connection, callback, revocation, refresh, account selection, and authorized post sync using the Owner-ready Meta account.
- Complete TikTok sandbox setup and the approved read-only Login Kit/video scopes; finish connection, revocation, feed sync, and post matching. Do not request posting scopes.
- Complete YouTube read-only OAuth, account selection, sync, and post matching.
- Complete campaign post matching and the Creator content calendar. Display only provider-verified accounts, posts, and metrics.

### 4. Creator community and workspace access

- Accept Circle join, request, approval, membership policy, and member access paths.
- Accept live friend/community message delivery and privacy boundaries.
- Accept Brand workspace owner/member permissions and campaign assignment scoping.
- Accept support escalation, staff and Partner queues, AAL2 permissions, and assigned-case actions.

### 5. Account data, notifications, and analytics

- Accept Creator and Brand data export, reversible deletion request/cancel, preflight holds, and staff review through app routes.
- Keep actual erasure disabled until its wait period and retention policy are explicitly approved.
- Accept cross-account in-app notices, saved preferences, unread state, and deep links.
- Accept push delivery on a signed iPhone and widgets on a signed device; keep push delivery off until its consent/provider/release gates are met.
- Accept consent-based product analytics preference storage and event collection.
- Keep outbound email and push disabled until consent, provider setup, and acceptance are complete.

### 6. iOS release readiness

- Finish Apple signing and a usable TestFlight build path.
- After feature work, complete focused route, authorization, accessibility, and signed-device regression; fix failures and update the detailed checklist.
- Leave Production and release gates off until acceptance is complete and the Owner gives the release call.

## Fixed scope and gates

- Training stays locked by product direction. Android and website work are out of scope for this plan.
- Safe synthetic-account Staging implementation and acceptance are authorized.
- The deletion wait duration and referral reward hold duration are unresolved Owner decisions. Reversible deletion flows may be accepted, but erasure must not run; referral mechanics may be completed, but rewards must not activate.
- Final contract, privacy, and policy approval—including electronic-signature sufficiency—remains an Owner/counsel gate.
- No Production release, live payment, referral reward, destructive deletion, or outbound notification delivery without its explicit gate and release authorization.

## Current status source

This plan defines the bounded workstreams. [IOS_APP_COMPLETION_CHECKLIST.md](IOS_APP_COMPLETION_CHECKLIST.md) holds detailed source, Staging, acceptance, and release evidence. Reconcile stale entries there as work is completed; do not duplicate that long-running evidence log here.
