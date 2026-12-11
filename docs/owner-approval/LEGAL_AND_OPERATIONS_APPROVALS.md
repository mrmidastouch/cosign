# Legal and operations approvals requested

Prepared 2026-11-05 for review by qualified counsel, the accountant, and the service owner. This is an engineering handoff, not legal advice, final policy language, or approval to enable a feature.

## Review disposition

- Reviewer / role:
- Organization:
- Date:
- Decision: ☐ Approve as written  ☐ Approve with edits  ☐ Not approved  ☐ More information needed
- Required changes / notes:

## Counsel review

### 1. Brand–Creator agreements and electronic signatures

Review the in-app agreement, typed-signature and consent flow, Creator countersignature, immutable agreement versions, signed PDF, evidence retained for each signature, negotiated changes, and the point at which work may begin. Confirm the founder-selected New Jersey governing-law and Cosign mediation terms are enforceable and appropriate. Specify any required changes to the template, assent language, versioning, records, or dispute process.

**Decision:** ☐ Approved  ☐ Changes required  ☐ Not approved

### 2. Payment, refunds, disputes, and disclosures

Review the founder-approved model: Cosign is merchant of record; Brands pay by card; Creator funds are released only after Brand work approval; fees are shown before confirmation; refunds return to the original Brand card; and there is no claim that Cosign provides escrow or guarantees a settlement date. Review separate charges/transfers, installment schedules, failed/returned funds, chargebacks, Creator withdrawal, the post-withdrawal shortfall borne initially by Cosign, and dispute handling (including the proposed mediation decision window and consequences for non-payment).

The Owner's general approval covers safe source and non-production Staging work for installment schedules. The model splits one fixed signed campaign fee into portions tied to listed deliverables and approval conditions; for example, a $1,200 contract over three equally priced deliverables can be paid as three $400 cycles after each mapped deliverable clears its approval gate. It is not consumer financing or a loan/subscription. Staging acceptance and Production payment release remain separate gates.

Confirm the user-facing fee disclosures match the approved model: Brand pays the contracted Creator amount plus a 0.5% Cosign fee and Stripe processing; Creator withdrawal has a $15 minimum, a 0.25% Cosign fee, and Stripe’s actual transfer cost shown separately. Identify any required licensing, custody, payments, consumer-protection, or other legal changes before live movement.

**Decision:** ☐ Approved for policy drafting  ☐ Changes required  ☐ Not approved

### 3. Tax and accounting

The accountant should confirm Creator tax reporting and 1099 filing, payout records, adjustments after refunds/chargebacks, and the proposed seven-year retention of contract/payment records. Confirm what Cosign must collect or retain and what must remain with Stripe/provider systems.

**Decision:** ☐ Approved  ☐ Changes required  ☐ Not approved

### 4. Privacy, data export, and account deletion

Review the source-derived data map in the included [counsel review packet](COUNSEL_REVIEW_PACKET.md), including:

- The Owner later clarified that no account-deletion cancellation duration has been approved; earlier records claiming approval were incorrect. Correction migration `20261109000100_account_deletion_duration_pending_owner_correction.sql` restores the pending gate; Staging application/readback remains pending, and requests remain reversible in staff review. Counsel/privacy and operations must review the full retention policy before scheduling or destructive execution; Production remains off.
- Removing private identity/profile data while retaining de-identified shared campaign, deal, contract, and legally required evidence.
- Holds for Brand workspace ownership transfer, active deals, unresolved payments, safety cases, and support tickets.
- Treatment of applications, private and shared messages, deliverable/media copies, support/safety records, audits, verification data, analytics, backups, CDN copies, and provider-held data.
- Support-case retention, including any screenshots or other attachments: define the retention start event, duration, deletion behavior for resolved/open cases, staff access, backup handling, and legal/safety holds. Screenshot upload stays unavailable until a private-storage flow and this retention rule are approved.
- The export allowlist, download access/expiry, retries, support handling, and the process for recording completion.

Approve or amend the table/field/object retention matrix, retention durations, access rules, backup/vendor handling, legal holds, and public descriptions. The deletion worker and destructive switches remain off until this review and the operational gates are complete; no account has been erased.

**Decision:** ☐ Approved for Staging acceptance only  ☐ Changes required  ☐ Not approved

### 5. Privacy notice, Terms, and Community Guidelines

Review the actual collection and use of account/profile information, social connections and metrics, campaigns/deals, contracts, messages/Circles, analytics, payment/provider data, support, export, and deletion. Review eligibility, user duties, content rights, moderation/reporting/appeals, suspension, and governing terms. Product-specific drafts are now attached: [Terms](TERMS_DRAFT_FOR_COUNSEL.md), [Privacy Policy](PRIVACY_POLICY_DRAFT_FOR_COUNSEL.md), and [Community Guidelines](COMMUNITY_GUIDELINES_DRAFT_FOR_COUNSEL.md). The drafts contain explicit open items and are not final enforceable language. Approve or amend them before the public policy routes stop showing their pre-launch status.

**Decision:** ☐ Approved for final drafting  ☐ Changes required  ☐ Not approved

### 6. Referral rewards and refund/dispute release window

Review referral eligibility, disclosures, reward amounts, abuse handling, and refund/chargeback reversals. The Owner has not selected a referral release period and said rewards must stay off until that number exists. If installments are used, the hold would start after the final approved payment cycle clears. Later refunds/chargebacks must reconcile against pending or available rewards. The separate 14-day product-review window is provisional and is not the referral hold. General approval for safe source/Staging implementation did not approve a duration; the program stays disabled.

**Decision / duration:** ☐ Pending Owner selection. Counsel must review the disclosures and refund/chargeback handling. Keep referral rewards disabled until the duration is selected, controlled acceptance is complete, and the Owner gives a separate release call; Production remains gated.

## Service-owner and operations review

### 7. Deletion/export operations

Name the responsible operator(s) and approve:

- Who receives and reviews deletion requests, and who may see the restricted staff queue.
- How preflight holds, reauthentication, retries, completion, failures, and appeals are handled.
- Completion target, escalation path, monitoring, backup/restore handling, provider disconnection, and incident response.
- The support channel and actual staffing/capacity. Do not promise a response time until it is staffed.

**Owner / target / escalation:** Owner-approved direction (2026-11-08): the Founder/Owner and Codex are the initial working operators for deletion/export requests and the restricted staff queue, with the Owner retaining final authority. Codex can act only during an active, owner-directed session; this does not provide background or on-call coverage. The account-deletion cancellation duration remains undecided. Keep automated erasure off; full legal review, remaining policy gates, controlled acceptance, and a separate Production release remain required.

### 8. Support and notification operations

Confirm who monitors the support channel and handles abuse, payment, safety, and privacy reports. Approve what may be sent through in-app, push, and email channels, what requires opt-in, which events must never include sensitive content, and how delivery failures are monitored. Keep email and push delivery off until channel consent, provider configuration, and controlled acceptance are complete.

**Owner / approved channels / escalation:** Owner-approved direction (2026-11-08): the Founder/Owner and Codex are the initial support operators, with in-app as the first support and notification channel. Codex can monitor or act only during an active, owner-directed session and cannot provide background coverage. Keep outbound email and push disabled until consent, provider configuration, and controlled acceptance are complete.

### 9. Production gate

Production activation is a separate release decision. Do not enable live payment, referral rewards, push/email delivery, legal-policy promises, or destructive deletion based only on this review packet. Record the approved policy/configuration version, accountable operator, and explicit release decision before activation.

**Decision:** ☒ Keep all gates off pending acceptance and a separate explicit release call. No live payments, referral accrual/claims, push/email delivery, or destructive deletion. The Owner approved this operating gate on 2026-11-07 and reaffirmed it on 2026-11-08.

## Current implementation boundary

Most user flows and their server-side safeguards exist in source. This review is for legal and operational approval; it is not asking reviewers to approve source code as legal policy. Staging route acceptance is tracked separately in [STAGING_ROUTE_ACCEPTANCE.md](STAGING_ROUTE_ACCEPTANCE.md).

## Owner direction — 2026-11-08

On 2026-11-08, the Owner approved pending safe source and non-production Staging work, including installment schedule work. That general approval did not select a referral reward release period; the Owner later clarified that referrals must stay off until a duration exists. The account-deletion cancellation duration also remains unresolved; its earlier 30-day value was corrected in Staging by `20261109000100_account_deletion_duration_pending_owner_correction.sql`. Referral rewards stay off; installment checkout/settlement remain gated; deletion requests stay reversible and unscheduled while the remaining policy and acceptance gates are open. For deletion/export and support, the Owner is accountable and Codex may assist during owner-directed sessions. This does not authorize Production activation, live delivery, or destructive execution; all Production gates stay off until acceptance is complete and the Owner gives a separate release call.
