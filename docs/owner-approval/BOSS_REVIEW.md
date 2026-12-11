# Cosign: approvals and Staging acceptance

Prepared 2026-11-05. This folder is ready to share with the owner’s boss and the appropriate legal, accounting, and operations reviewers.

## What to return

Please return the following assignments and decisions. Detailed checkboxes and context are in the linked forms below.

| Area | Return from the reviewer | Why it is needed |
|---|---|---|
| Legal | Name qualified counsel and confirm the jurisdictions to review; approve or mark edits required for the Creator–Brand contract/e-sign flow, Terms, Privacy Policy, Community Guidelines, and the source-derived retention/export/deletion rules. | Contract actions, public legal promises, and destructive erasure remain gated until review is complete. |
| Payments and accounting | Name the accountant; review the payment/refund/withdrawal model, fee disclosures, tax/1099 handling, and record retention. Set or recommend the refund/dispute window used to release referral rewards. | Live money movement and referral rewards need reviewed rules. Stripe setup is deferred by the owner and is not being requested from the boss now. |
| Operations | Review the launch runbook for account-data requests, support, safety/moderation, notification failures, staff access, escalation, and backup/restore procedures. | The Owner and Codex are the initial working operators for deletion/export and support; Codex can act only in active, owner-directed sessions. In-app is first; email and push remain off. Do not promise response targets without staffed coverage. |
| Staging acceptance | Name a tester or approve the owner to run the attached iOS/web route plan with controlled QA accounts; record any route that is blocked or fails. | A screen or local test does not prove the two-role workflow works end to end. Staging only; no Production data or destructive erasure. |
| Release authority | Name who can make a later, separate Production go-live decision after the above reviews and acceptance. | This packet itself does not approve a launch. |

TikTok Developer setup remains pending: Login Kit with `user.info.basic` is the only approved scope, while final public Terms/Privacy URLs and exact redirects are not ready to save; iOS review also needs a published App Store URL. A separate default-off source gate prevents requests for TikTok `video.list` until that scope is approved. Meta/Instagram provider setup is separate; the Owner is arranging Instagram access. Stripe Test setup: the dedicated restricted Staging key now has Connect > Accounts: Write and Account Links: Write, with the accidental permission on the separate onboarding key removed. The deployed `stripe-test-connect-onboarding` handler created/reused one synthetic Test connected account and generated a valid hosted Test onboarding link; status remains `action_required`, with payouts and transfers disabled. No payment or payout occurred. Complete the hosted Test onboarding and iOS Wallet return-path acceptance before considering this flow accepted; Production and money-movement gates remain off.

## What we need from reviewers

Please use the detailed forms in this folder and return decisions, edits, and named owners. Product rules already chosen by the owner are recorded in the source references; reviewers should approve or amend the legal and operational treatment rather than re-decide product behavior.

### Legal and accounting

- [ ] **Contracts and e-signatures:** counsel reviews the Creator–Brand agreement, consent/signature evidence, content rights, cancellation, dispute handling, New Jersey law, and Cosign mediation.
- [ ] **Payments and records:** counsel reviews the merchant-of-record, separate charge/transfer, fund-release, refund, chargeback, installment, withdrawal, and fee-disclosure model. The accountant confirms tax/1099 handling and record retention.
- [ ] **Privacy, export, and deletion:** counsel reviews the data/retention map, export scope, de-identification, deletion holds, backup/vendor treatment, and public descriptions. The Owner later clarified that no account-deletion cancellation duration has been approved; earlier records claiming approval were incorrect. Staging deployment/readback and updated route acceptance remain open. Actual erasure stays disabled pending legal/operations review, controlled acceptance, clearance of all remaining policy gates, and a separate release call.
- [ ] **Public policies:** counsel supplies or approves final Terms, Privacy Policy, and Community Guidelines. Current public pages are pre-launch status pages, not final legal terms.
- [ ] **Referral reward hold:** the Owner later clarified that the release period is undecided; the earlier 30-day interpretation was incorrect. The hold starts only after deal completion, Brand work approval, and provider-confirmed final payment, with the final scheduled installment controlling. Counsel/accounting review of eligibility, disclosures, refunds, and chargebacks remains. Rewards stay disabled until the Owner selects a duration, controlled acceptance is complete, and a separate release call is made.

Use [Legal and operations approvals](LEGAL_AND_OPERATIONS_APPROVALS.md) to record the reviewer, decision, and required changes. Legal review does not authorize Production launch or live money movement.

### Operations

- [x] The Owner and Codex are the initial working operators for deletion/export and support; the Owner retains final authority, and Codex can act only during an active, owner-directed session. In-app is first. Email and push remain disabled pending consent, provider setup, and acceptance.
- [ ] Review the runbook for safety reports, moderation, notification failures, holds, retries, completion confirmation, escalation, and backup/restore handling. Set completion targets only where staffed coverage can meet them.
- [ ] Name the Production release owner who will make a separate go-live decision after reviews, setup, and acceptance.

Record decisions and owners in [Legal and operations approvals](LEGAL_AND_OPERATIONS_APPROVALS.md). This packet does not provision staff access, enable delivery, publish legal promises, or turn on destructive deletion.

### Staging route acceptance

Use [Staging route acceptance](STAGING_ROUTE_ACCEPTANCE.md) for controlled, non-production iOS and web walkthroughs. Record each route group as **Pass**, **Issue**, or **Blocked**, with tester/build and minimal sanitized evidence. Do not mark a feature accepted because its screen exists or its local tests pass.

The owner has authorized safe Staging changes that are judged ready. This route sheet records whether the user-facing workflows work; it is not permission to bypass verification, permissions, feature gates, or safety checks. Never use Production data, fabricate provider/payment events, send real notifications, or execute account erasure during acceptance.

## Current evidence and remaining acceptance

- Focused iOS local regression: **100/100 passed** on 2026-11-05; Preview Simulator-target build passed. This is source evidence, not end-to-end acceptance.
- Selected Creator read routes and the locked Training state passed a synthetic Staging route tour. Several focused routes (including account-data entry and pending referral) also have recorded passes. These do not count as full Creator acceptance.
- Brand Account & data entry has a focused pass, but the available Brand QA profile is still stopped at required work-email verification. Full Brand workspace and write-route acceptance has not passed; do not bypass this gate.
- Selected website typecheck, build, and route checks passed. Authenticated two-role route and interaction acceptance remain open.
- No two-account chat send, live payment, social OAuth, push delivery, or destructive account erasure is counted as accepted. The route sheet lists what is safe to exercise and what depends on provider/device setup.

## Separate setup items, not boss approvals in this packet

- **Stripe:** the owner will return to Stripe setup later. No Stripe key or credential is requested here. Legal may review the model now; Test payment acceptance waits for Stripe setup and a genuine signed Staging obligation. No Live charge, transfer, or payout is authorized.
- **Instagram and TikTok:** the owner reports signing into TikTok Developers; the active app page shows Pending, but the portal account email could not be independently read. The intended account is `cosignteam@yahoo.com`. Meta provider setup and review remain unverified. This is an owner setup action, not a boss approval. Do not reuse or modify an unrelated app already listed in the Meta account. Provider app review and controlled OAuth acceptance remain separate gates; no passwords, tokens, or secrets belong in this folder. TikTok Shop access is separate from TikTok Login Kit.

## Files in this folder

1. [Legal and operations approvals](LEGAL_AND_OPERATIONS_APPROVALS.md) — counsel/accounting and operational decisions.
2. [Counsel review packet](COUNSEL_REVIEW_PACKET.md) — source-derived data/retention map and review questions.
3. [Staging route acceptance](STAGING_ROUTE_ACCEPTANCE.md) — controlled iOS and web route walkthrough and acceptance record.
4. [README](README.md) — scope, safety boundaries, and source references.

## Source references

- [iOS completion checklist](../IOS_APP_COMPLETION_CHECKLIST.md)
- [Website completion checklist](../WEB_COMPLETION_CHECKLIST.md)
- [Counsel review packet](../37_COUNSEL_REVIEW_PACKET.md)
- [Account lifecycle readiness](../31_ACCOUNT_LIFECYCLE_READINESS.md)
- [Open decisions](../32_OPEN_DECISIONS.md)
