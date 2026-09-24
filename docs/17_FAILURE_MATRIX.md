# FAILURE_MATRIX

Each entry is an implementation/test contract. Critical hand-authored failures appear first; generated systematic coverage follows.

## AUTH-001 — Auth / Sign in

- **Trigger:** Apple/Google/email provider returns error
- **Risk:** User cannot access account; duplicate retries may create confusion
- **Required behavior:** Preserve route; show provider-specific safe error; allow retry/alternate provider; never create duplicate profile
- **User-facing direction:** We couldn’t sign you in. Try again or use another sign-in option.
- **Telemetry/event:** `auth_signin_failed`
- **Privacy/security:** No additional privacy note beyond domain policy.
- **Test:** Simulate provider denial/network failure
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## AUTH-002 — Auth / Onboarding save

- **Trigger:** Network fails after user completes a step
- **Risk:** Lost setup data and user distrust
- **Required behavior:** Persist local draft safely and reconcile to server; retry without clearing fields
- **User-facing direction:** Your info is saved on this device. Reconnect to continue.
- **Telemetry/event:** `onboarding_save_failed`
- **Privacy/security:** No additional privacy note beyond domain policy.
- **Test:** Drop network after tapping Continue
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## AUTH-003 — Auth / Handle reservation

- **Trigger:** Two users claim same handle concurrently
- **Risk:** Duplicate public identity
- **Required behavior:** Atomic unique constraint/reservation; one succeeds, one gets alternate prompt
- **User-facing direction:** That username was just taken. Try another.
- **Telemetry/event:** `handle_conflict`
- **Privacy/security:** No additional privacy note beyond domain policy.
- **Test:** Concurrent reservation test
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## APP-001 — Application / Submit application

- **Trigger:** Server commits but response is lost
- **Risk:** Duplicate applications/quest credit
- **Required behavior:** Idempotency key; on retry query existing application; award quest once
- **User-facing direction:** Application sent.
- **Telemetry/event:** `application_retry_reconciled`
- **Privacy/security:** No additional privacy note beyond domain policy.
- **Test:** Kill network after commit before response
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## APP-002 — Application / Submit application

- **Trigger:** Campaign pauses/closes between detail view and submit
- **Risk:** Invalid application
- **Required behavior:** Server checks current campaign intake state; preserve pitch/account selection and explain
- **User-facing direction:** Applications just closed for this campaign.
- **Telemetry/event:** `application_campaign_closed`
- **Privacy/security:** No additional privacy note beyond domain policy.
- **Test:** Close campaign in parallel with submit
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## APP-003 — Application / Accept creator

- **Trigger:** Two brand staff accept concurrently with configured cap
- **Risk:** Over-accept/corrupt capacity
- **Required behavior:** Transactional acceptance and current-state checks; if no cap, both may be allowed according to configured capacity
- **User-facing direction:** This campaign changed while you were reviewing it.
- **Telemetry/event:** `application_accept_conflict`
- **Privacy/security:** No additional privacy note beyond domain policy.
- **Test:** Concurrent staff actions
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## CON-001 — Contract / Sign

- **Trigger:** Contract version changes while creator has old screen open
- **Risk:** Creator signs stale terms
- **Required behavior:** Signing endpoint requires exact version/hash; reject stale signature and show new version
- **User-facing direction:** The terms changed. Review the latest version before signing.
- **Telemetry/event:** `contract_stale_sign_blocked`
- **Privacy/security:** No additional privacy note beyond domain policy.
- **Test:** Open v1, issue v2, attempt v1 sign
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## CON-002 — Contract / Withdraw pre-start

- **Trigger:** Brand withdraws signed offer before start
- **Risk:** Creator may begin work based on stale assumption
- **Required behavior:** Record withdrawal event, notify creator immediately, move deal to withdrawn pre-start, preserve history
- **User-facing direction:** This offer was withdrawn before the campaign started.
- **Telemetry/event:** `contract_withdrawn_prestart`
- **Privacy/security:** No additional privacy note beyond domain policy.
- **Test:** Withdraw signed pre-start contract
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## DEL-001 — Deliverable / Replace link

- **Trigger:** Creator replaces link while brand begins review
- **Risk:** Brand/creator see different versions
- **Required behavior:** Versioned submission; brand review locks/reference exact version; creator sees which version is under review
- **User-facing direction:** Your latest version is saved.
- **Telemetry/event:** `deliverable_version_race`
- **Privacy/security:** No additional privacy note beyond domain policy.
- **Test:** Simultaneous replace/review
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## DEL-002 — Deliverable / Open linked content

- **Trigger:** Source platform removes/private content
- **Risk:** Brand cannot review
- **Required behavior:** Show unavailable/source error, retain link/version, prompt creator to replace if allowed
- **User-facing direction:** This link is no longer available.
- **Telemetry/event:** `deliverable_link_unavailable`
- **Privacy/security:** No additional privacy note beyond domain policy.
- **Test:** Use 404/private link
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## DEAL-001 — Deal / Mark complete

- **Trigger:** Creator marks complete while deliverables incomplete
- **Risk:** Premature payment due
- **Required behavior:** Server validates required deliverable states/contract schedule; explain missing items
- **User-facing direction:** Complete the required deliverables before marking the campaign complete.
- **Telemetry/event:** `deal_complete_blocked`
- **Privacy/security:** No additional privacy note beyond domain policy.
- **Test:** Attempt complete with missing required deliverable
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## DEAL-002 — Deal / Completion dispute

- **Trigger:** Brand disputes after previously raising no issues
- **Risk:** Potential retroactive pay cut
- **Required behavior:** Allow dispute record/reason but do not permit automatic pay reduction; surface feedback history and locked contract amount
- **User-facing direction:** The brand disputed completion. Your agreed amount cannot be reduced without your approval.
- **Telemetry/event:** `deal_completion_disputed`
- **Privacy/security:** No additional privacy note beyond domain policy.
- **Test:** Dispute after silent campaign
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## PAY-001 — Payment / Submit payment

- **Trigger:** Brand submits when funding source cannot capture
- **Risk:** Creator may think money exists
- **Required behavior:** Create visible transaction as Awaiting funding, not Pending/Available; notify with accurate copy
- **User-facing direction:** Payment submitted. Waiting for funding.
- **Telemetry/event:** `payment_awaiting_funding`
- **Privacy/security:** No additional privacy note beyond domain policy.
- **Test:** Processor capture failure
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## PAY-002 — Payment / Funding callback

- **Trigger:** Processor sends same webhook multiple times
- **Risk:** Duplicate wallet credit
- **Required behavior:** Idempotent event processing by provider event ID/transaction state
- **User-facing direction:** No duplicate user-facing event.
- **Telemetry/event:** `payment_webhook_duplicate`
- **Privacy/security:** No additional privacy note beyond domain policy.
- **Test:** Replay identical webhook repeatedly
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## PAY-003 — Payment / Withdrawal

- **Trigger:** Creator requests below $15
- **Risk:** Invalid withdrawal
- **Required behavior:** Server rejects; UI shows minimum before submit
- **User-facing direction:** $15 minimum withdrawal.
- **Telemetry/event:** `withdrawal_below_min`
- **Privacy/security:** No additional privacy note beyond domain policy.
- **Test:** Request $14.99
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## PAY-004 — Payment / Withdrawal

- **Trigger:** Two withdrawal requests race against same available balance
- **Risk:** Negative/overspent balance
- **Required behavior:** Transactional ledger reservation; only valid amount succeeds
- **User-facing direction:** Your available balance changed. Review and try again.
- **Telemetry/event:** `withdrawal_balance_conflict`
- **Privacy/security:** No additional privacy note beyond domain policy.
- **Test:** Concurrent withdrawal requests
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## PAY-005 — Payment / Withdrawal processor failure

- **Trigger:** Processor fails after request accepted
- **Risk:** Creator uncertain; funds could double-spend
- **Required behavior:** Move withdrawal to failed/returned state according to provider semantics; restore available balance only after authoritative failure; notify
- **User-facing direction:** Withdrawal failed. Your balance has been updated.
- **Telemetry/event:** `withdrawal_failed`
- **Privacy/security:** No additional privacy note beyond domain policy.
- **Test:** Simulate provider failure
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## PAY-006 — Payment / Cancel wrong payout

- **Trigger:** Creator already withdrew
- **Risk:** Unsafe clawback
- **Required behavior:** Reject cancellation; create adjustment workflow instead
- **User-facing direction:** This payment was already withdrawn. Create an adjustment instead.
- **Telemetry/event:** `payment_cancel_after_withdrawal_blocked`
- **Privacy/security:** No additional privacy note beyond domain policy.
- **Test:** Cancel withdrawn transaction
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## ANA-001 — Analytics / Sync

- **Trigger:** Provider token expires
- **Risk:** Stale metrics shown as current
- **Required behavior:** Mark disconnected/permission expired, retain historical values + timestamp, prompt reconnect
- **User-facing direction:** Reconnect to update results.
- **Telemetry/event:** `analytics_token_expired`
- **Privacy/security:** No additional privacy note beyond domain policy.
- **Test:** Expire token
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## ANA-002 — Analytics / Sync

- **Trigger:** Cosign total differs from provider
- **Risk:** Wrong source of truth
- **Required behavior:** Flag discrepancy, retain provider value as authoritative, queue reconciliation
- **User-facing direction:** We’re checking a sync difference. Platform data is shown as the source of truth.
- **Telemetry/event:** `analytics_discrepancy`
- **Privacy/security:** No additional privacy note beyond domain policy.
- **Test:** Inject conflicting aggregate
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## MSG-001 — Messaging / Send

- **Trigger:** Network times out after server persisted message
- **Risk:** Duplicate message on retry
- **Required behavior:** Client-generated message ID/idempotency; reconcile thread before retry
- **User-facing direction:** Message sent.
- **Telemetry/event:** `message_retry_reconciled`
- **Privacy/security:** No additional privacy note beyond domain policy.
- **Test:** Drop response after commit
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## MSG-002 — Messaging / Post announcement

- **Trigger:** Creator attempts brand-only announcement
- **Risk:** Permission leak
- **Required behavior:** Server authorization rejects regardless of UI
- **User-facing direction:** You don’t have permission to post announcements.
- **Telemetry/event:** `announcement_permission_denied`
- **Privacy/security:** No additional privacy note beyond domain policy.
- **Test:** Call API as creator
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## CIR-001 — Circles / Open private circle

- **Trigger:** Nonmember guesses route/ID
- **Risk:** Private messages leak
- **Required behavior:** RLS/server denies content; may show public metadata only if policy permits
- **User-facing direction:** This circle is private.
- **Telemetry/event:** `circle_private_denied`
- **Privacy/security:** No additional privacy note beyond domain policy.
- **Test:** Direct URL/API fetch as nonmember
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## RANK-001 — Credits / Quest completion

- **Trigger:** Client replays completion event
- **Risk:** Credit inflation
- **Required behavior:** Unique source event/day/quest; immutable ledger; duplicate ignored
- **User-facing direction:** Quest already counted.
- **Telemetry/event:** `quest_duplicate_ignored`
- **Privacy/security:** No additional privacy note beyond domain policy.
- **Test:** Replay identical event
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## NOT-001 — Notifications / Push delivery

- **Trigger:** Push fails but in-app event exists
- **Risk:** User may miss event
- **Required behavior:** Persist notification regardless of push; record push failure and retry if appropriate
- **User-facing direction:** In-app item remains available.
- **Telemetry/event:** `push_delivery_failed`
- **Privacy/security:** No additional privacy note beyond domain policy.
- **Test:** Invalidate APNs token
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## SUP-001 — Support / Bug report

- **Trigger:** Ticket service unavailable
- **Risk:** User thinks report sent when not
- **Required behavior:** Do not show success until persisted; preserve draft and allow retry
- **User-facing direction:** Couldn’t send your report. Your text is still here.
- **Telemetry/event:** `support_submit_failed`
- **Privacy/security:** No additional privacy note beyond domain policy.
- **Test:** Simulate support backend failure
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## SEC-001 — Security / Private object access

- **Trigger:** Brand A requests Brand B applicants
- **Risk:** Sensitive data breach
- **Required behavior:** RLS + server capability check denies; audit suspicious access
- **User-facing direction:** You don’t have access to this.
- **Telemetry/event:** `authorization_denied`
- **Privacy/security:** No additional privacy note beyond domain policy.
- **Test:** Cross-tenant access test
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1001 — Auth / signup

- **Trigger:** Network unavailable before request leaves device
- **Risk:** Incorrect or duplicated `signup` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** No mutation should be claimed; preserve input/state and offer retry. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `auth_signup_network_unavailable`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: signup with network_unavailable; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1002 — Auth / signup

- **Trigger:** Request may have committed but client timed out
- **Risk:** Incorrect or duplicated `signup` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reconcile authoritative object before retry; use idempotency. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `auth_signup_timeout_unknown_result`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: signup with timeout_unknown_result; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1003 — Auth / signup

- **Trigger:** Actor lost permission/session/membership during action
- **Risk:** Incorrect or duplicated `signup` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reject server-side; refresh permissions and route to safe state. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `auth_signup_permission_changed`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: signup with permission_changed; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1004 — Auth / signup

- **Trigger:** Object changed after screen loaded
- **Risk:** Incorrect or duplicated `signup` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Require version/state check; refresh and explain changed data. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `auth_signup_stale_version`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: signup with stale_version; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1005 — Auth / signup

- **Trigger:** User double taps or job/webhook retries
- **Risk:** Incorrect or duplicated `signup` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Deduplicate by idempotency/source ID; never duplicate money/credits/records. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `auth_signup_duplicate_action`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: signup with duplicate_action; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1006 — Auth / signup

- **Trigger:** External provider/service unavailable
- **Risk:** Incorrect or duplicated `signup` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Show truthful degraded/unavailable state; queue safe retry when appropriate. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `auth_signup_dependency_outage`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: signup with dependency_outage; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1007 — Auth / signin

- **Trigger:** Network unavailable before request leaves device
- **Risk:** Incorrect or duplicated `signin` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** No mutation should be claimed; preserve input/state and offer retry. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `auth_signin_network_unavailable`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: signin with network_unavailable; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1008 — Auth / signin

- **Trigger:** Request may have committed but client timed out
- **Risk:** Incorrect or duplicated `signin` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reconcile authoritative object before retry; use idempotency. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `auth_signin_timeout_unknown_result`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: signin with timeout_unknown_result; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1009 — Auth / signin

- **Trigger:** Actor lost permission/session/membership during action
- **Risk:** Incorrect or duplicated `signin` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reject server-side; refresh permissions and route to safe state. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `auth_signin_permission_changed`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: signin with permission_changed; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1010 — Auth / signin

- **Trigger:** Object changed after screen loaded
- **Risk:** Incorrect or duplicated `signin` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Require version/state check; refresh and explain changed data. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `auth_signin_stale_version`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: signin with stale_version; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1011 — Auth / signin

- **Trigger:** User double taps or job/webhook retries
- **Risk:** Incorrect or duplicated `signin` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Deduplicate by idempotency/source ID; never duplicate money/credits/records. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `auth_signin_duplicate_action`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: signin with duplicate_action; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1012 — Auth / signin

- **Trigger:** External provider/service unavailable
- **Risk:** Incorrect or duplicated `signin` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Show truthful degraded/unavailable state; queue safe retry when appropriate. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `auth_signin_dependency_outage`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: signin with dependency_outage; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1013 — Auth / signout

- **Trigger:** Network unavailable before request leaves device
- **Risk:** Incorrect or duplicated `signout` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** No mutation should be claimed; preserve input/state and offer retry. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `auth_signout_network_unavailable`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: signout with network_unavailable; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1014 — Auth / signout

- **Trigger:** Request may have committed but client timed out
- **Risk:** Incorrect or duplicated `signout` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reconcile authoritative object before retry; use idempotency. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `auth_signout_timeout_unknown_result`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: signout with timeout_unknown_result; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1015 — Auth / signout

- **Trigger:** Actor lost permission/session/membership during action
- **Risk:** Incorrect or duplicated `signout` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reject server-side; refresh permissions and route to safe state. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `auth_signout_permission_changed`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: signout with permission_changed; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1016 — Auth / signout

- **Trigger:** Object changed after screen loaded
- **Risk:** Incorrect or duplicated `signout` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Require version/state check; refresh and explain changed data. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `auth_signout_stale_version`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: signout with stale_version; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1017 — Auth / signout

- **Trigger:** User double taps or job/webhook retries
- **Risk:** Incorrect or duplicated `signout` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Deduplicate by idempotency/source ID; never duplicate money/credits/records. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `auth_signout_duplicate_action`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: signout with duplicate_action; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1018 — Auth / signout

- **Trigger:** External provider/service unavailable
- **Risk:** Incorrect or duplicated `signout` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Show truthful degraded/unavailable state; queue safe retry when appropriate. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `auth_signout_dependency_outage`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: signout with dependency_outage; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1019 — Auth / session_refresh

- **Trigger:** Network unavailable before request leaves device
- **Risk:** Incorrect or duplicated `session_refresh` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** No mutation should be claimed; preserve input/state and offer retry. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `auth_session_refresh_network_unavailable`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: session_refresh with network_unavailable; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1020 — Auth / session_refresh

- **Trigger:** Request may have committed but client timed out
- **Risk:** Incorrect or duplicated `session_refresh` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reconcile authoritative object before retry; use idempotency. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `auth_session_refresh_timeout_unknown_result`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: session_refresh with timeout_unknown_result; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1021 — Auth / session_refresh

- **Trigger:** Actor lost permission/session/membership during action
- **Risk:** Incorrect or duplicated `session_refresh` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reject server-side; refresh permissions and route to safe state. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `auth_session_refresh_permission_changed`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: session_refresh with permission_changed; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1022 — Auth / session_refresh

- **Trigger:** Object changed after screen loaded
- **Risk:** Incorrect or duplicated `session_refresh` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Require version/state check; refresh and explain changed data. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `auth_session_refresh_stale_version`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: session_refresh with stale_version; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1023 — Auth / session_refresh

- **Trigger:** User double taps or job/webhook retries
- **Risk:** Incorrect or duplicated `session_refresh` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Deduplicate by idempotency/source ID; never duplicate money/credits/records. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `auth_session_refresh_duplicate_action`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: session_refresh with duplicate_action; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1024 — Auth / session_refresh

- **Trigger:** External provider/service unavailable
- **Risk:** Incorrect or duplicated `session_refresh` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Show truthful degraded/unavailable state; queue safe retry when appropriate. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `auth_session_refresh_dependency_outage`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: session_refresh with dependency_outage; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1025 — Auth / password_recovery

- **Trigger:** Network unavailable before request leaves device
- **Risk:** Incorrect or duplicated `password_recovery` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** No mutation should be claimed; preserve input/state and offer retry. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `auth_password_recovery_network_unavailable`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: password_recovery with network_unavailable; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1026 — Auth / password_recovery

- **Trigger:** Request may have committed but client timed out
- **Risk:** Incorrect or duplicated `password_recovery` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reconcile authoritative object before retry; use idempotency. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `auth_password_recovery_timeout_unknown_result`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: password_recovery with timeout_unknown_result; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1027 — Auth / password_recovery

- **Trigger:** Actor lost permission/session/membership during action
- **Risk:** Incorrect or duplicated `password_recovery` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reject server-side; refresh permissions and route to safe state. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `auth_password_recovery_permission_changed`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: password_recovery with permission_changed; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1028 — Auth / password_recovery

- **Trigger:** Object changed after screen loaded
- **Risk:** Incorrect or duplicated `password_recovery` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Require version/state check; refresh and explain changed data. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `auth_password_recovery_stale_version`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: password_recovery with stale_version; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1029 — Auth / password_recovery

- **Trigger:** User double taps or job/webhook retries
- **Risk:** Incorrect or duplicated `password_recovery` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Deduplicate by idempotency/source ID; never duplicate money/credits/records. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `auth_password_recovery_duplicate_action`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: password_recovery with duplicate_action; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1030 — Auth / password_recovery

- **Trigger:** External provider/service unavailable
- **Risk:** Incorrect or duplicated `password_recovery` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Show truthful degraded/unavailable state; queue safe retry when appropriate. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `auth_password_recovery_dependency_outage`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: password_recovery with dependency_outage; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1031 — Auth / email_verification

- **Trigger:** Network unavailable before request leaves device
- **Risk:** Incorrect or duplicated `email_verification` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** No mutation should be claimed; preserve input/state and offer retry. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `auth_email_verification_network_unavailable`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: email_verification with network_unavailable; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1032 — Auth / email_verification

- **Trigger:** Request may have committed but client timed out
- **Risk:** Incorrect or duplicated `email_verification` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reconcile authoritative object before retry; use idempotency. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `auth_email_verification_timeout_unknown_result`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: email_verification with timeout_unknown_result; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1033 — Auth / email_verification

- **Trigger:** Actor lost permission/session/membership during action
- **Risk:** Incorrect or duplicated `email_verification` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reject server-side; refresh permissions and route to safe state. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `auth_email_verification_permission_changed`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: email_verification with permission_changed; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1034 — Auth / email_verification

- **Trigger:** Object changed after screen loaded
- **Risk:** Incorrect or duplicated `email_verification` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Require version/state check; refresh and explain changed data. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `auth_email_verification_stale_version`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: email_verification with stale_version; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1035 — Auth / email_verification

- **Trigger:** User double taps or job/webhook retries
- **Risk:** Incorrect or duplicated `email_verification` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Deduplicate by idempotency/source ID; never duplicate money/credits/records. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `auth_email_verification_duplicate_action`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: email_verification with duplicate_action; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1036 — Auth / email_verification

- **Trigger:** External provider/service unavailable
- **Risk:** Incorrect or duplicated `email_verification` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Show truthful degraded/unavailable state; queue safe retry when appropriate. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `auth_email_verification_dependency_outage`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: email_verification with dependency_outage; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1037 — Auth / provider_link

- **Trigger:** Network unavailable before request leaves device
- **Risk:** Incorrect or duplicated `provider_link` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** No mutation should be claimed; preserve input/state and offer retry. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `auth_provider_link_network_unavailable`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: provider_link with network_unavailable; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1038 — Auth / provider_link

- **Trigger:** Request may have committed but client timed out
- **Risk:** Incorrect or duplicated `provider_link` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reconcile authoritative object before retry; use idempotency. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `auth_provider_link_timeout_unknown_result`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: provider_link with timeout_unknown_result; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1039 — Auth / provider_link

- **Trigger:** Actor lost permission/session/membership during action
- **Risk:** Incorrect or duplicated `provider_link` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reject server-side; refresh permissions and route to safe state. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `auth_provider_link_permission_changed`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: provider_link with permission_changed; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1040 — Auth / provider_link

- **Trigger:** Object changed after screen loaded
- **Risk:** Incorrect or duplicated `provider_link` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Require version/state check; refresh and explain changed data. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `auth_provider_link_stale_version`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: provider_link with stale_version; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1041 — Auth / provider_link

- **Trigger:** User double taps or job/webhook retries
- **Risk:** Incorrect or duplicated `provider_link` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Deduplicate by idempotency/source ID; never duplicate money/credits/records. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `auth_provider_link_duplicate_action`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: provider_link with duplicate_action; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1042 — Auth / provider_link

- **Trigger:** External provider/service unavailable
- **Risk:** Incorrect or duplicated `provider_link` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Show truthful degraded/unavailable state; queue safe retry when appropriate. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `auth_provider_link_dependency_outage`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: provider_link with dependency_outage; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1043 — Auth / account_delete

- **Trigger:** Network unavailable before request leaves device
- **Risk:** Incorrect or duplicated `account_delete` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** No mutation should be claimed; preserve input/state and offer retry. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `auth_account_delete_network_unavailable`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: account_delete with network_unavailable; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1044 — Auth / account_delete

- **Trigger:** Request may have committed but client timed out
- **Risk:** Incorrect or duplicated `account_delete` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reconcile authoritative object before retry; use idempotency. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `auth_account_delete_timeout_unknown_result`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: account_delete with timeout_unknown_result; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1045 — Auth / account_delete

- **Trigger:** Actor lost permission/session/membership during action
- **Risk:** Incorrect or duplicated `account_delete` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reject server-side; refresh permissions and route to safe state. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `auth_account_delete_permission_changed`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: account_delete with permission_changed; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1046 — Auth / account_delete

- **Trigger:** Object changed after screen loaded
- **Risk:** Incorrect or duplicated `account_delete` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Require version/state check; refresh and explain changed data. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `auth_account_delete_stale_version`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: account_delete with stale_version; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1047 — Auth / account_delete

- **Trigger:** User double taps or job/webhook retries
- **Risk:** Incorrect or duplicated `account_delete` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Deduplicate by idempotency/source ID; never duplicate money/credits/records. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `auth_account_delete_duplicate_action`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: account_delete with duplicate_action; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1048 — Auth / account_delete

- **Trigger:** External provider/service unavailable
- **Risk:** Incorrect or duplicated `account_delete` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Show truthful degraded/unavailable state; queue safe retry when appropriate. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `auth_account_delete_dependency_outage`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: account_delete with dependency_outage; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1049 — Auth / data_export

- **Trigger:** Network unavailable before request leaves device
- **Risk:** Incorrect or duplicated `data_export` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** No mutation should be claimed; preserve input/state and offer retry. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `auth_data_export_network_unavailable`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: data_export with network_unavailable; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1050 — Auth / data_export

- **Trigger:** Request may have committed but client timed out
- **Risk:** Incorrect or duplicated `data_export` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reconcile authoritative object before retry; use idempotency. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `auth_data_export_timeout_unknown_result`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: data_export with timeout_unknown_result; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1051 — Auth / data_export

- **Trigger:** Actor lost permission/session/membership during action
- **Risk:** Incorrect or duplicated `data_export` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reject server-side; refresh permissions and route to safe state. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `auth_data_export_permission_changed`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: data_export with permission_changed; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1052 — Auth / data_export

- **Trigger:** Object changed after screen loaded
- **Risk:** Incorrect or duplicated `data_export` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Require version/state check; refresh and explain changed data. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `auth_data_export_stale_version`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: data_export with stale_version; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1053 — Auth / data_export

- **Trigger:** User double taps or job/webhook retries
- **Risk:** Incorrect or duplicated `data_export` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Deduplicate by idempotency/source ID; never duplicate money/credits/records. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `auth_data_export_duplicate_action`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: data_export with duplicate_action; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1054 — Auth / data_export

- **Trigger:** External provider/service unavailable
- **Risk:** Incorrect or duplicated `data_export` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Show truthful degraded/unavailable state; queue safe retry when appropriate. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `auth_data_export_dependency_outage`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: data_export with dependency_outage; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1055 — Profiles / load_profile

- **Trigger:** Network unavailable before request leaves device
- **Risk:** Incorrect or duplicated `load_profile` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** No mutation should be claimed; preserve input/state and offer retry. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `profiles_load_profile_network_unavailable`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: load_profile with network_unavailable; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1056 — Profiles / load_profile

- **Trigger:** Request may have committed but client timed out
- **Risk:** Incorrect or duplicated `load_profile` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reconcile authoritative object before retry; use idempotency. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `profiles_load_profile_timeout_unknown_result`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: load_profile with timeout_unknown_result; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1057 — Profiles / load_profile

- **Trigger:** Actor lost permission/session/membership during action
- **Risk:** Incorrect or duplicated `load_profile` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reject server-side; refresh permissions and route to safe state. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `profiles_load_profile_permission_changed`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: load_profile with permission_changed; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1058 — Profiles / load_profile

- **Trigger:** Object changed after screen loaded
- **Risk:** Incorrect or duplicated `load_profile` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Require version/state check; refresh and explain changed data. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `profiles_load_profile_stale_version`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: load_profile with stale_version; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1059 — Profiles / load_profile

- **Trigger:** User double taps or job/webhook retries
- **Risk:** Incorrect or duplicated `load_profile` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Deduplicate by idempotency/source ID; never duplicate money/credits/records. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `profiles_load_profile_duplicate_action`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: load_profile with duplicate_action; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1060 — Profiles / load_profile

- **Trigger:** External provider/service unavailable
- **Risk:** Incorrect or duplicated `load_profile` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Show truthful degraded/unavailable state; queue safe retry when appropriate. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `profiles_load_profile_dependency_outage`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: load_profile with dependency_outage; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1061 — Profiles / save_profile

- **Trigger:** Network unavailable before request leaves device
- **Risk:** Incorrect or duplicated `save_profile` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** No mutation should be claimed; preserve input/state and offer retry. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `profiles_save_profile_network_unavailable`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: save_profile with network_unavailable; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1062 — Profiles / save_profile

- **Trigger:** Request may have committed but client timed out
- **Risk:** Incorrect or duplicated `save_profile` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reconcile authoritative object before retry; use idempotency. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `profiles_save_profile_timeout_unknown_result`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: save_profile with timeout_unknown_result; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1063 — Profiles / save_profile

- **Trigger:** Actor lost permission/session/membership during action
- **Risk:** Incorrect or duplicated `save_profile` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reject server-side; refresh permissions and route to safe state. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `profiles_save_profile_permission_changed`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: save_profile with permission_changed; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1064 — Profiles / save_profile

- **Trigger:** Object changed after screen loaded
- **Risk:** Incorrect or duplicated `save_profile` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Require version/state check; refresh and explain changed data. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `profiles_save_profile_stale_version`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: save_profile with stale_version; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1065 — Profiles / save_profile

- **Trigger:** User double taps or job/webhook retries
- **Risk:** Incorrect or duplicated `save_profile` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Deduplicate by idempotency/source ID; never duplicate money/credits/records. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `profiles_save_profile_duplicate_action`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: save_profile with duplicate_action; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1066 — Profiles / save_profile

- **Trigger:** External provider/service unavailable
- **Risk:** Incorrect or duplicated `save_profile` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Show truthful degraded/unavailable state; queue safe retry when appropriate. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `profiles_save_profile_dependency_outage`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: save_profile with dependency_outage; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1067 — Profiles / avatar_change

- **Trigger:** Network unavailable before request leaves device
- **Risk:** Incorrect or duplicated `avatar_change` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** No mutation should be claimed; preserve input/state and offer retry. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `profiles_avatar_change_network_unavailable`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: avatar_change with network_unavailable; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1068 — Profiles / avatar_change

- **Trigger:** Request may have committed but client timed out
- **Risk:** Incorrect or duplicated `avatar_change` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reconcile authoritative object before retry; use idempotency. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `profiles_avatar_change_timeout_unknown_result`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: avatar_change with timeout_unknown_result; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1069 — Profiles / avatar_change

- **Trigger:** Actor lost permission/session/membership during action
- **Risk:** Incorrect or duplicated `avatar_change` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reject server-side; refresh permissions and route to safe state. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `profiles_avatar_change_permission_changed`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: avatar_change with permission_changed; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1070 — Profiles / avatar_change

- **Trigger:** Object changed after screen loaded
- **Risk:** Incorrect or duplicated `avatar_change` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Require version/state check; refresh and explain changed data. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `profiles_avatar_change_stale_version`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: avatar_change with stale_version; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1071 — Profiles / avatar_change

- **Trigger:** User double taps or job/webhook retries
- **Risk:** Incorrect or duplicated `avatar_change` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Deduplicate by idempotency/source ID; never duplicate money/credits/records. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `profiles_avatar_change_duplicate_action`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: avatar_change with duplicate_action; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1072 — Profiles / avatar_change

- **Trigger:** External provider/service unavailable
- **Risk:** Incorrect or duplicated `avatar_change` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Show truthful degraded/unavailable state; queue safe retry when appropriate. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `profiles_avatar_change_dependency_outage`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: avatar_change with dependency_outage; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1073 — Profiles / handle_change

- **Trigger:** Network unavailable before request leaves device
- **Risk:** Incorrect or duplicated `handle_change` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** No mutation should be claimed; preserve input/state and offer retry. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `profiles_handle_change_network_unavailable`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: handle_change with network_unavailable; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1074 — Profiles / handle_change

- **Trigger:** Request may have committed but client timed out
- **Risk:** Incorrect or duplicated `handle_change` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reconcile authoritative object before retry; use idempotency. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `profiles_handle_change_timeout_unknown_result`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: handle_change with timeout_unknown_result; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1075 — Profiles / handle_change

- **Trigger:** Actor lost permission/session/membership during action
- **Risk:** Incorrect or duplicated `handle_change` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reject server-side; refresh permissions and route to safe state. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `profiles_handle_change_permission_changed`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: handle_change with permission_changed; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1076 — Profiles / handle_change

- **Trigger:** Object changed after screen loaded
- **Risk:** Incorrect or duplicated `handle_change` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Require version/state check; refresh and explain changed data. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `profiles_handle_change_stale_version`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: handle_change with stale_version; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1077 — Profiles / handle_change

- **Trigger:** User double taps or job/webhook retries
- **Risk:** Incorrect or duplicated `handle_change` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Deduplicate by idempotency/source ID; never duplicate money/credits/records. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `profiles_handle_change_duplicate_action`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: handle_change with duplicate_action; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1078 — Profiles / handle_change

- **Trigger:** External provider/service unavailable
- **Risk:** Incorrect or duplicated `handle_change` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Show truthful degraded/unavailable state; queue safe retry when appropriate. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `profiles_handle_change_dependency_outage`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: handle_change with dependency_outage; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1079 — Profiles / connect_account

- **Trigger:** Network unavailable before request leaves device
- **Risk:** Incorrect or duplicated `connect_account` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** No mutation should be claimed; preserve input/state and offer retry. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `profiles_connect_account_network_unavailable`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: connect_account with network_unavailable; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1080 — Profiles / connect_account

- **Trigger:** Request may have committed but client timed out
- **Risk:** Incorrect or duplicated `connect_account` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reconcile authoritative object before retry; use idempotency. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `profiles_connect_account_timeout_unknown_result`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: connect_account with timeout_unknown_result; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1081 — Profiles / connect_account

- **Trigger:** Actor lost permission/session/membership during action
- **Risk:** Incorrect or duplicated `connect_account` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reject server-side; refresh permissions and route to safe state. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `profiles_connect_account_permission_changed`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: connect_account with permission_changed; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1082 — Profiles / connect_account

- **Trigger:** Object changed after screen loaded
- **Risk:** Incorrect or duplicated `connect_account` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Require version/state check; refresh and explain changed data. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `profiles_connect_account_stale_version`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: connect_account with stale_version; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1083 — Profiles / connect_account

- **Trigger:** User double taps or job/webhook retries
- **Risk:** Incorrect or duplicated `connect_account` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Deduplicate by idempotency/source ID; never duplicate money/credits/records. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `profiles_connect_account_duplicate_action`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: connect_account with duplicate_action; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1084 — Profiles / connect_account

- **Trigger:** External provider/service unavailable
- **Risk:** Incorrect or duplicated `connect_account` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Show truthful degraded/unavailable state; queue safe retry when appropriate. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `profiles_connect_account_dependency_outage`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: connect_account with dependency_outage; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1085 — Profiles / reconnect_account

- **Trigger:** Network unavailable before request leaves device
- **Risk:** Incorrect or duplicated `reconnect_account` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** No mutation should be claimed; preserve input/state and offer retry. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `profiles_reconnect_account_network_unavailable`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: reconnect_account with network_unavailable; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1086 — Profiles / reconnect_account

- **Trigger:** Request may have committed but client timed out
- **Risk:** Incorrect or duplicated `reconnect_account` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reconcile authoritative object before retry; use idempotency. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `profiles_reconnect_account_timeout_unknown_result`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: reconnect_account with timeout_unknown_result; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1087 — Profiles / reconnect_account

- **Trigger:** Actor lost permission/session/membership during action
- **Risk:** Incorrect or duplicated `reconnect_account` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reject server-side; refresh permissions and route to safe state. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `profiles_reconnect_account_permission_changed`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: reconnect_account with permission_changed; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1088 — Profiles / reconnect_account

- **Trigger:** Object changed after screen loaded
- **Risk:** Incorrect or duplicated `reconnect_account` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Require version/state check; refresh and explain changed data. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `profiles_reconnect_account_stale_version`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: reconnect_account with stale_version; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1089 — Profiles / reconnect_account

- **Trigger:** User double taps or job/webhook retries
- **Risk:** Incorrect or duplicated `reconnect_account` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Deduplicate by idempotency/source ID; never duplicate money/credits/records. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `profiles_reconnect_account_duplicate_action`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: reconnect_account with duplicate_action; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1090 — Profiles / reconnect_account

- **Trigger:** External provider/service unavailable
- **Risk:** Incorrect or duplicated `reconnect_account` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Show truthful degraded/unavailable state; queue safe retry when appropriate. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `profiles_reconnect_account_dependency_outage`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: reconnect_account with dependency_outage; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1091 — Profiles / remove_account

- **Trigger:** Network unavailable before request leaves device
- **Risk:** Incorrect or duplicated `remove_account` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** No mutation should be claimed; preserve input/state and offer retry. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `profiles_remove_account_network_unavailable`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: remove_account with network_unavailable; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1092 — Profiles / remove_account

- **Trigger:** Request may have committed but client timed out
- **Risk:** Incorrect or duplicated `remove_account` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reconcile authoritative object before retry; use idempotency. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `profiles_remove_account_timeout_unknown_result`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: remove_account with timeout_unknown_result; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1093 — Profiles / remove_account

- **Trigger:** Actor lost permission/session/membership during action
- **Risk:** Incorrect or duplicated `remove_account` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reject server-side; refresh permissions and route to safe state. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `profiles_remove_account_permission_changed`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: remove_account with permission_changed; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1094 — Profiles / remove_account

- **Trigger:** Object changed after screen loaded
- **Risk:** Incorrect or duplicated `remove_account` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Require version/state check; refresh and explain changed data. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `profiles_remove_account_stale_version`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: remove_account with stale_version; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1095 — Profiles / remove_account

- **Trigger:** User double taps or job/webhook retries
- **Risk:** Incorrect or duplicated `remove_account` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Deduplicate by idempotency/source ID; never duplicate money/credits/records. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `profiles_remove_account_duplicate_action`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: remove_account with duplicate_action; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1096 — Profiles / remove_account

- **Trigger:** External provider/service unavailable
- **Risk:** Incorrect or duplicated `remove_account` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Show truthful degraded/unavailable state; queue safe retry when appropriate. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `profiles_remove_account_dependency_outage`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: remove_account with dependency_outage; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1097 — Profiles / feature_account

- **Trigger:** Network unavailable before request leaves device
- **Risk:** Incorrect or duplicated `feature_account` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** No mutation should be claimed; preserve input/state and offer retry. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `profiles_feature_account_network_unavailable`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: feature_account with network_unavailable; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1098 — Profiles / feature_account

- **Trigger:** Request may have committed but client timed out
- **Risk:** Incorrect or duplicated `feature_account` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reconcile authoritative object before retry; use idempotency. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `profiles_feature_account_timeout_unknown_result`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: feature_account with timeout_unknown_result; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1099 — Profiles / feature_account

- **Trigger:** Actor lost permission/session/membership during action
- **Risk:** Incorrect or duplicated `feature_account` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reject server-side; refresh permissions and route to safe state. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `profiles_feature_account_permission_changed`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: feature_account with permission_changed; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1100 — Profiles / feature_account

- **Trigger:** Object changed after screen loaded
- **Risk:** Incorrect or duplicated `feature_account` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Require version/state check; refresh and explain changed data. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `profiles_feature_account_stale_version`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: feature_account with stale_version; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1101 — Profiles / feature_account

- **Trigger:** User double taps or job/webhook retries
- **Risk:** Incorrect or duplicated `feature_account` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Deduplicate by idempotency/source ID; never duplicate money/credits/records. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `profiles_feature_account_duplicate_action`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: feature_account with duplicate_action; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1102 — Profiles / feature_account

- **Trigger:** External provider/service unavailable
- **Risk:** Incorrect or duplicated `feature_account` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Show truthful degraded/unavailable state; queue safe retry when appropriate. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `profiles_feature_account_dependency_outage`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: feature_account with dependency_outage; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1103 — Profiles / portfolio_link

- **Trigger:** Network unavailable before request leaves device
- **Risk:** Incorrect or duplicated `portfolio_link` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** No mutation should be claimed; preserve input/state and offer retry. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `profiles_portfolio_link_network_unavailable`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: portfolio_link with network_unavailable; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1104 — Profiles / portfolio_link

- **Trigger:** Request may have committed but client timed out
- **Risk:** Incorrect or duplicated `portfolio_link` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reconcile authoritative object before retry; use idempotency. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `profiles_portfolio_link_timeout_unknown_result`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: portfolio_link with timeout_unknown_result; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1105 — Profiles / portfolio_link

- **Trigger:** Actor lost permission/session/membership during action
- **Risk:** Incorrect or duplicated `portfolio_link` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reject server-side; refresh permissions and route to safe state. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `profiles_portfolio_link_permission_changed`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: portfolio_link with permission_changed; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1106 — Profiles / portfolio_link

- **Trigger:** Object changed after screen loaded
- **Risk:** Incorrect or duplicated `portfolio_link` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Require version/state check; refresh and explain changed data. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `profiles_portfolio_link_stale_version`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: portfolio_link with stale_version; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1107 — Profiles / portfolio_link

- **Trigger:** User double taps or job/webhook retries
- **Risk:** Incorrect or duplicated `portfolio_link` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Deduplicate by idempotency/source ID; never duplicate money/credits/records. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `profiles_portfolio_link_duplicate_action`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: portfolio_link with duplicate_action; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1108 — Profiles / portfolio_link

- **Trigger:** External provider/service unavailable
- **Risk:** Incorrect or duplicated `portfolio_link` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Show truthful degraded/unavailable state; queue safe retry when appropriate. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `profiles_portfolio_link_dependency_outage`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: portfolio_link with dependency_outage; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1109 — Campaigns / save_draft

- **Trigger:** Network unavailable before request leaves device
- **Risk:** Incorrect or duplicated `save_draft` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** No mutation should be claimed; preserve input/state and offer retry. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `campaigns_save_draft_network_unavailable`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: save_draft with network_unavailable; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1110 — Campaigns / save_draft

- **Trigger:** Request may have committed but client timed out
- **Risk:** Incorrect or duplicated `save_draft` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reconcile authoritative object before retry; use idempotency. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `campaigns_save_draft_timeout_unknown_result`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: save_draft with timeout_unknown_result; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1111 — Campaigns / save_draft

- **Trigger:** Actor lost permission/session/membership during action
- **Risk:** Incorrect or duplicated `save_draft` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reject server-side; refresh permissions and route to safe state. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `campaigns_save_draft_permission_changed`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: save_draft with permission_changed; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1112 — Campaigns / save_draft

- **Trigger:** Object changed after screen loaded
- **Risk:** Incorrect or duplicated `save_draft` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Require version/state check; refresh and explain changed data. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `campaigns_save_draft_stale_version`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: save_draft with stale_version; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1113 — Campaigns / save_draft

- **Trigger:** User double taps or job/webhook retries
- **Risk:** Incorrect or duplicated `save_draft` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Deduplicate by idempotency/source ID; never duplicate money/credits/records. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `campaigns_save_draft_duplicate_action`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: save_draft with duplicate_action; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1114 — Campaigns / save_draft

- **Trigger:** External provider/service unavailable
- **Risk:** Incorrect or duplicated `save_draft` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Show truthful degraded/unavailable state; queue safe retry when appropriate. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `campaigns_save_draft_dependency_outage`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: save_draft with dependency_outage; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1115 — Campaigns / publish

- **Trigger:** Network unavailable before request leaves device
- **Risk:** Incorrect or duplicated `publish` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** No mutation should be claimed; preserve input/state and offer retry. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `campaigns_publish_network_unavailable`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: publish with network_unavailable; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1116 — Campaigns / publish

- **Trigger:** Request may have committed but client timed out
- **Risk:** Incorrect or duplicated `publish` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reconcile authoritative object before retry; use idempotency. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `campaigns_publish_timeout_unknown_result`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: publish with timeout_unknown_result; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1117 — Campaigns / publish

- **Trigger:** Actor lost permission/session/membership during action
- **Risk:** Incorrect or duplicated `publish` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reject server-side; refresh permissions and route to safe state. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `campaigns_publish_permission_changed`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: publish with permission_changed; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1118 — Campaigns / publish

- **Trigger:** Object changed after screen loaded
- **Risk:** Incorrect or duplicated `publish` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Require version/state check; refresh and explain changed data. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `campaigns_publish_stale_version`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: publish with stale_version; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1119 — Campaigns / publish

- **Trigger:** User double taps or job/webhook retries
- **Risk:** Incorrect or duplicated `publish` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Deduplicate by idempotency/source ID; never duplicate money/credits/records. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `campaigns_publish_duplicate_action`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: publish with duplicate_action; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1120 — Campaigns / publish

- **Trigger:** External provider/service unavailable
- **Risk:** Incorrect or duplicated `publish` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Show truthful degraded/unavailable state; queue safe retry when appropriate. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `campaigns_publish_dependency_outage`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: publish with dependency_outage; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1121 — Campaigns / edit_published

- **Trigger:** Network unavailable before request leaves device
- **Risk:** Incorrect or duplicated `edit_published` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** No mutation should be claimed; preserve input/state and offer retry. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `campaigns_edit_published_network_unavailable`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: edit_published with network_unavailable; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1122 — Campaigns / edit_published

- **Trigger:** Request may have committed but client timed out
- **Risk:** Incorrect or duplicated `edit_published` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reconcile authoritative object before retry; use idempotency. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `campaigns_edit_published_timeout_unknown_result`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: edit_published with timeout_unknown_result; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1123 — Campaigns / edit_published

- **Trigger:** Actor lost permission/session/membership during action
- **Risk:** Incorrect or duplicated `edit_published` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reject server-side; refresh permissions and route to safe state. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `campaigns_edit_published_permission_changed`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: edit_published with permission_changed; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1124 — Campaigns / edit_published

- **Trigger:** Object changed after screen loaded
- **Risk:** Incorrect or duplicated `edit_published` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Require version/state check; refresh and explain changed data. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `campaigns_edit_published_stale_version`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: edit_published with stale_version; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1125 — Campaigns / edit_published

- **Trigger:** User double taps or job/webhook retries
- **Risk:** Incorrect or duplicated `edit_published` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Deduplicate by idempotency/source ID; never duplicate money/credits/records. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `campaigns_edit_published_duplicate_action`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: edit_published with duplicate_action; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1126 — Campaigns / edit_published

- **Trigger:** External provider/service unavailable
- **Risk:** Incorrect or duplicated `edit_published` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Show truthful degraded/unavailable state; queue safe retry when appropriate. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `campaigns_edit_published_dependency_outage`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: edit_published with dependency_outage; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1127 — Campaigns / pause_intake

- **Trigger:** Network unavailable before request leaves device
- **Risk:** Incorrect or duplicated `pause_intake` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** No mutation should be claimed; preserve input/state and offer retry. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `campaigns_pause_intake_network_unavailable`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: pause_intake with network_unavailable; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1128 — Campaigns / pause_intake

- **Trigger:** Request may have committed but client timed out
- **Risk:** Incorrect or duplicated `pause_intake` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reconcile authoritative object before retry; use idempotency. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `campaigns_pause_intake_timeout_unknown_result`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: pause_intake with timeout_unknown_result; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1129 — Campaigns / pause_intake

- **Trigger:** Actor lost permission/session/membership during action
- **Risk:** Incorrect or duplicated `pause_intake` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reject server-side; refresh permissions and route to safe state. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `campaigns_pause_intake_permission_changed`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: pause_intake with permission_changed; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1130 — Campaigns / pause_intake

- **Trigger:** Object changed after screen loaded
- **Risk:** Incorrect or duplicated `pause_intake` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Require version/state check; refresh and explain changed data. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `campaigns_pause_intake_stale_version`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: pause_intake with stale_version; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1131 — Campaigns / pause_intake

- **Trigger:** User double taps or job/webhook retries
- **Risk:** Incorrect or duplicated `pause_intake` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Deduplicate by idempotency/source ID; never duplicate money/credits/records. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `campaigns_pause_intake_duplicate_action`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: pause_intake with duplicate_action; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1132 — Campaigns / pause_intake

- **Trigger:** External provider/service unavailable
- **Risk:** Incorrect or duplicated `pause_intake` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Show truthful degraded/unavailable state; queue safe retry when appropriate. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `campaigns_pause_intake_dependency_outage`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: pause_intake with dependency_outage; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1133 — Campaigns / resume_intake

- **Trigger:** Network unavailable before request leaves device
- **Risk:** Incorrect or duplicated `resume_intake` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** No mutation should be claimed; preserve input/state and offer retry. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `campaigns_resume_intake_network_unavailable`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: resume_intake with network_unavailable; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1134 — Campaigns / resume_intake

- **Trigger:** Request may have committed but client timed out
- **Risk:** Incorrect or duplicated `resume_intake` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reconcile authoritative object before retry; use idempotency. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `campaigns_resume_intake_timeout_unknown_result`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: resume_intake with timeout_unknown_result; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1135 — Campaigns / resume_intake

- **Trigger:** Actor lost permission/session/membership during action
- **Risk:** Incorrect or duplicated `resume_intake` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reject server-side; refresh permissions and route to safe state. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `campaigns_resume_intake_permission_changed`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: resume_intake with permission_changed; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1136 — Campaigns / resume_intake

- **Trigger:** Object changed after screen loaded
- **Risk:** Incorrect or duplicated `resume_intake` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Require version/state check; refresh and explain changed data. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `campaigns_resume_intake_stale_version`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: resume_intake with stale_version; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1137 — Campaigns / resume_intake

- **Trigger:** User double taps or job/webhook retries
- **Risk:** Incorrect or duplicated `resume_intake` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Deduplicate by idempotency/source ID; never duplicate money/credits/records. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `campaigns_resume_intake_duplicate_action`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: resume_intake with duplicate_action; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1138 — Campaigns / resume_intake

- **Trigger:** External provider/service unavailable
- **Risk:** Incorrect or duplicated `resume_intake` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Show truthful degraded/unavailable state; queue safe retry when appropriate. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `campaigns_resume_intake_dependency_outage`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: resume_intake with dependency_outage; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1139 — Campaigns / close

- **Trigger:** Network unavailable before request leaves device
- **Risk:** Incorrect or duplicated `close` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** No mutation should be claimed; preserve input/state and offer retry. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `campaigns_close_network_unavailable`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: close with network_unavailable; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1140 — Campaigns / close

- **Trigger:** Request may have committed but client timed out
- **Risk:** Incorrect or duplicated `close` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reconcile authoritative object before retry; use idempotency. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `campaigns_close_timeout_unknown_result`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: close with timeout_unknown_result; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1141 — Campaigns / close

- **Trigger:** Actor lost permission/session/membership during action
- **Risk:** Incorrect or duplicated `close` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reject server-side; refresh permissions and route to safe state. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `campaigns_close_permission_changed`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: close with permission_changed; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1142 — Campaigns / close

- **Trigger:** Object changed after screen loaded
- **Risk:** Incorrect or duplicated `close` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Require version/state check; refresh and explain changed data. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `campaigns_close_stale_version`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: close with stale_version; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1143 — Campaigns / close

- **Trigger:** User double taps or job/webhook retries
- **Risk:** Incorrect or duplicated `close` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Deduplicate by idempotency/source ID; never duplicate money/credits/records. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `campaigns_close_duplicate_action`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: close with duplicate_action; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1144 — Campaigns / close

- **Trigger:** External provider/service unavailable
- **Risk:** Incorrect or duplicated `close` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Show truthful degraded/unavailable state; queue safe retry when appropriate. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `campaigns_close_dependency_outage`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: close with dependency_outage; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1145 — Campaigns / relist

- **Trigger:** Network unavailable before request leaves device
- **Risk:** Incorrect or duplicated `relist` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** No mutation should be claimed; preserve input/state and offer retry. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `campaigns_relist_network_unavailable`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: relist with network_unavailable; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1146 — Campaigns / relist

- **Trigger:** Request may have committed but client timed out
- **Risk:** Incorrect or duplicated `relist` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reconcile authoritative object before retry; use idempotency. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `campaigns_relist_timeout_unknown_result`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: relist with timeout_unknown_result; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1147 — Campaigns / relist

- **Trigger:** Actor lost permission/session/membership during action
- **Risk:** Incorrect or duplicated `relist` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reject server-side; refresh permissions and route to safe state. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `campaigns_relist_permission_changed`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: relist with permission_changed; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1148 — Campaigns / relist

- **Trigger:** Object changed after screen loaded
- **Risk:** Incorrect or duplicated `relist` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Require version/state check; refresh and explain changed data. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `campaigns_relist_stale_version`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: relist with stale_version; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1149 — Campaigns / relist

- **Trigger:** User double taps or job/webhook retries
- **Risk:** Incorrect or duplicated `relist` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Deduplicate by idempotency/source ID; never duplicate money/credits/records. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `campaigns_relist_duplicate_action`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: relist with duplicate_action; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1150 — Campaigns / relist

- **Trigger:** External provider/service unavailable
- **Risk:** Incorrect or duplicated `relist` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Show truthful degraded/unavailable state; queue safe retry when appropriate. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `campaigns_relist_dependency_outage`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: relist with dependency_outage; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1151 — Campaigns / private_invite

- **Trigger:** Network unavailable before request leaves device
- **Risk:** Incorrect or duplicated `private_invite` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** No mutation should be claimed; preserve input/state and offer retry. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `campaigns_private_invite_network_unavailable`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: private_invite with network_unavailable; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1152 — Campaigns / private_invite

- **Trigger:** Request may have committed but client timed out
- **Risk:** Incorrect or duplicated `private_invite` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reconcile authoritative object before retry; use idempotency. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `campaigns_private_invite_timeout_unknown_result`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: private_invite with timeout_unknown_result; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1153 — Campaigns / private_invite

- **Trigger:** Actor lost permission/session/membership during action
- **Risk:** Incorrect or duplicated `private_invite` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reject server-side; refresh permissions and route to safe state. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `campaigns_private_invite_permission_changed`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: private_invite with permission_changed; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1154 — Campaigns / private_invite

- **Trigger:** Object changed after screen loaded
- **Risk:** Incorrect or duplicated `private_invite` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Require version/state check; refresh and explain changed data. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `campaigns_private_invite_stale_version`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: private_invite with stale_version; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1155 — Campaigns / private_invite

- **Trigger:** User double taps or job/webhook retries
- **Risk:** Incorrect or duplicated `private_invite` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Deduplicate by idempotency/source ID; never duplicate money/credits/records. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `campaigns_private_invite_duplicate_action`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: private_invite with duplicate_action; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1156 — Campaigns / private_invite

- **Trigger:** External provider/service unavailable
- **Risk:** Incorrect or duplicated `private_invite` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Show truthful degraded/unavailable state; queue safe retry when appropriate. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `campaigns_private_invite_dependency_outage`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: private_invite with dependency_outage; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1157 — Campaigns / preview

- **Trigger:** Network unavailable before request leaves device
- **Risk:** Incorrect or duplicated `preview` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** No mutation should be claimed; preserve input/state and offer retry. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `campaigns_preview_network_unavailable`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: preview with network_unavailable; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1158 — Campaigns / preview

- **Trigger:** Request may have committed but client timed out
- **Risk:** Incorrect or duplicated `preview` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reconcile authoritative object before retry; use idempotency. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `campaigns_preview_timeout_unknown_result`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: preview with timeout_unknown_result; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1159 — Campaigns / preview

- **Trigger:** Actor lost permission/session/membership during action
- **Risk:** Incorrect or duplicated `preview` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reject server-side; refresh permissions and route to safe state. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `campaigns_preview_permission_changed`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: preview with permission_changed; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1160 — Campaigns / preview

- **Trigger:** Object changed after screen loaded
- **Risk:** Incorrect or duplicated `preview` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Require version/state check; refresh and explain changed data. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `campaigns_preview_stale_version`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: preview with stale_version; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1161 — Campaigns / preview

- **Trigger:** User double taps or job/webhook retries
- **Risk:** Incorrect or duplicated `preview` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Deduplicate by idempotency/source ID; never duplicate money/credits/records. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `campaigns_preview_duplicate_action`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: preview with duplicate_action; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1162 — Campaigns / preview

- **Trigger:** External provider/service unavailable
- **Risk:** Incorrect or duplicated `preview` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Show truthful degraded/unavailable state; queue safe retry when appropriate. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `campaigns_preview_dependency_outage`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: preview with dependency_outage; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1163 — Applications / load_listing

- **Trigger:** Network unavailable before request leaves device
- **Risk:** Incorrect or duplicated `load_listing` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** No mutation should be claimed; preserve input/state and offer retry. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `applications_load_listing_network_unavailable`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: load_listing with network_unavailable; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1164 — Applications / load_listing

- **Trigger:** Request may have committed but client timed out
- **Risk:** Incorrect or duplicated `load_listing` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reconcile authoritative object before retry; use idempotency. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `applications_load_listing_timeout_unknown_result`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: load_listing with timeout_unknown_result; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1165 — Applications / load_listing

- **Trigger:** Actor lost permission/session/membership during action
- **Risk:** Incorrect or duplicated `load_listing` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reject server-side; refresh permissions and route to safe state. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `applications_load_listing_permission_changed`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: load_listing with permission_changed; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1166 — Applications / load_listing

- **Trigger:** Object changed after screen loaded
- **Risk:** Incorrect or duplicated `load_listing` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Require version/state check; refresh and explain changed data. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `applications_load_listing_stale_version`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: load_listing with stale_version; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1167 — Applications / load_listing

- **Trigger:** User double taps or job/webhook retries
- **Risk:** Incorrect or duplicated `load_listing` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Deduplicate by idempotency/source ID; never duplicate money/credits/records. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `applications_load_listing_duplicate_action`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: load_listing with duplicate_action; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1168 — Applications / load_listing

- **Trigger:** External provider/service unavailable
- **Risk:** Incorrect or duplicated `load_listing` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Show truthful degraded/unavailable state; queue safe retry when appropriate. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `applications_load_listing_dependency_outage`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: load_listing with dependency_outage; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1169 — Applications / select_account

- **Trigger:** Network unavailable before request leaves device
- **Risk:** Incorrect or duplicated `select_account` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** No mutation should be claimed; preserve input/state and offer retry. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `applications_select_account_network_unavailable`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: select_account with network_unavailable; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1170 — Applications / select_account

- **Trigger:** Request may have committed but client timed out
- **Risk:** Incorrect or duplicated `select_account` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reconcile authoritative object before retry; use idempotency. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `applications_select_account_timeout_unknown_result`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: select_account with timeout_unknown_result; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1171 — Applications / select_account

- **Trigger:** Actor lost permission/session/membership during action
- **Risk:** Incorrect or duplicated `select_account` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reject server-side; refresh permissions and route to safe state. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `applications_select_account_permission_changed`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: select_account with permission_changed; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1172 — Applications / select_account

- **Trigger:** Object changed after screen loaded
- **Risk:** Incorrect or duplicated `select_account` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Require version/state check; refresh and explain changed data. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `applications_select_account_stale_version`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: select_account with stale_version; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1173 — Applications / select_account

- **Trigger:** User double taps or job/webhook retries
- **Risk:** Incorrect or duplicated `select_account` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Deduplicate by idempotency/source ID; never duplicate money/credits/records. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `applications_select_account_duplicate_action`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: select_account with duplicate_action; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1174 — Applications / select_account

- **Trigger:** External provider/service unavailable
- **Risk:** Incorrect or duplicated `select_account` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Show truthful degraded/unavailable state; queue safe retry when appropriate. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `applications_select_account_dependency_outage`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: select_account with dependency_outage; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1175 — Applications / submit

- **Trigger:** Network unavailable before request leaves device
- **Risk:** Incorrect or duplicated `submit` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** No mutation should be claimed; preserve input/state and offer retry. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `applications_submit_network_unavailable`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: submit with network_unavailable; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1176 — Applications / submit

- **Trigger:** Request may have committed but client timed out
- **Risk:** Incorrect or duplicated `submit` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reconcile authoritative object before retry; use idempotency. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `applications_submit_timeout_unknown_result`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: submit with timeout_unknown_result; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1177 — Applications / submit

- **Trigger:** Actor lost permission/session/membership during action
- **Risk:** Incorrect or duplicated `submit` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reject server-side; refresh permissions and route to safe state. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `applications_submit_permission_changed`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: submit with permission_changed; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1178 — Applications / submit

- **Trigger:** Object changed after screen loaded
- **Risk:** Incorrect or duplicated `submit` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Require version/state check; refresh and explain changed data. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `applications_submit_stale_version`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: submit with stale_version; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1179 — Applications / submit

- **Trigger:** User double taps or job/webhook retries
- **Risk:** Incorrect or duplicated `submit` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Deduplicate by idempotency/source ID; never duplicate money/credits/records. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `applications_submit_duplicate_action`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: submit with duplicate_action; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1180 — Applications / submit

- **Trigger:** External provider/service unavailable
- **Risk:** Incorrect or duplicated `submit` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Show truthful degraded/unavailable state; queue safe retry when appropriate. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `applications_submit_dependency_outage`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: submit with dependency_outage; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1181 — Applications / duplicate_submit

- **Trigger:** Network unavailable before request leaves device
- **Risk:** Incorrect or duplicated `duplicate_submit` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** No mutation should be claimed; preserve input/state and offer retry. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `applications_duplicate_submit_network_unavailable`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: duplicate_submit with network_unavailable; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1182 — Applications / duplicate_submit

- **Trigger:** Request may have committed but client timed out
- **Risk:** Incorrect or duplicated `duplicate_submit` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reconcile authoritative object before retry; use idempotency. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `applications_duplicate_submit_timeout_unknown_result`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: duplicate_submit with timeout_unknown_result; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1183 — Applications / duplicate_submit

- **Trigger:** Actor lost permission/session/membership during action
- **Risk:** Incorrect or duplicated `duplicate_submit` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reject server-side; refresh permissions and route to safe state. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `applications_duplicate_submit_permission_changed`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: duplicate_submit with permission_changed; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1184 — Applications / duplicate_submit

- **Trigger:** Object changed after screen loaded
- **Risk:** Incorrect or duplicated `duplicate_submit` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Require version/state check; refresh and explain changed data. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `applications_duplicate_submit_stale_version`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: duplicate_submit with stale_version; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1185 — Applications / duplicate_submit

- **Trigger:** User double taps or job/webhook retries
- **Risk:** Incorrect or duplicated `duplicate_submit` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Deduplicate by idempotency/source ID; never duplicate money/credits/records. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `applications_duplicate_submit_duplicate_action`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: duplicate_submit with duplicate_action; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1186 — Applications / duplicate_submit

- **Trigger:** External provider/service unavailable
- **Risk:** Incorrect or duplicated `duplicate_submit` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Show truthful degraded/unavailable state; queue safe retry when appropriate. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `applications_duplicate_submit_dependency_outage`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: duplicate_submit with dependency_outage; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1187 — Applications / brand_review

- **Trigger:** Network unavailable before request leaves device
- **Risk:** Incorrect or duplicated `brand_review` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** No mutation should be claimed; preserve input/state and offer retry. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `applications_brand_review_network_unavailable`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: brand_review with network_unavailable; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1188 — Applications / brand_review

- **Trigger:** Request may have committed but client timed out
- **Risk:** Incorrect or duplicated `brand_review` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reconcile authoritative object before retry; use idempotency. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `applications_brand_review_timeout_unknown_result`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: brand_review with timeout_unknown_result; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1189 — Applications / brand_review

- **Trigger:** Actor lost permission/session/membership during action
- **Risk:** Incorrect or duplicated `brand_review` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reject server-side; refresh permissions and route to safe state. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `applications_brand_review_permission_changed`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: brand_review with permission_changed; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1190 — Applications / brand_review

- **Trigger:** Object changed after screen loaded
- **Risk:** Incorrect or duplicated `brand_review` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Require version/state check; refresh and explain changed data. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `applications_brand_review_stale_version`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: brand_review with stale_version; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1191 — Applications / brand_review

- **Trigger:** User double taps or job/webhook retries
- **Risk:** Incorrect or duplicated `brand_review` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Deduplicate by idempotency/source ID; never duplicate money/credits/records. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `applications_brand_review_duplicate_action`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: brand_review with duplicate_action; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1192 — Applications / brand_review

- **Trigger:** External provider/service unavailable
- **Risk:** Incorrect or duplicated `brand_review` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Show truthful degraded/unavailable state; queue safe retry when appropriate. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `applications_brand_review_dependency_outage`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: brand_review with dependency_outage; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1193 — Applications / accept

- **Trigger:** Network unavailable before request leaves device
- **Risk:** Incorrect or duplicated `accept` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** No mutation should be claimed; preserve input/state and offer retry. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `applications_accept_network_unavailable`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: accept with network_unavailable; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1194 — Applications / accept

- **Trigger:** Request may have committed but client timed out
- **Risk:** Incorrect or duplicated `accept` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reconcile authoritative object before retry; use idempotency. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `applications_accept_timeout_unknown_result`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: accept with timeout_unknown_result; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1195 — Applications / accept

- **Trigger:** Actor lost permission/session/membership during action
- **Risk:** Incorrect or duplicated `accept` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reject server-side; refresh permissions and route to safe state. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `applications_accept_permission_changed`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: accept with permission_changed; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1196 — Applications / accept

- **Trigger:** Object changed after screen loaded
- **Risk:** Incorrect or duplicated `accept` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Require version/state check; refresh and explain changed data. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `applications_accept_stale_version`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: accept with stale_version; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1197 — Applications / accept

- **Trigger:** User double taps or job/webhook retries
- **Risk:** Incorrect or duplicated `accept` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Deduplicate by idempotency/source ID; never duplicate money/credits/records. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `applications_accept_duplicate_action`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: accept with duplicate_action; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1198 — Applications / accept

- **Trigger:** External provider/service unavailable
- **Risk:** Incorrect or duplicated `accept` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Show truthful degraded/unavailable state; queue safe retry when appropriate. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `applications_accept_dependency_outage`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: accept with dependency_outage; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1199 — Applications / pass

- **Trigger:** Network unavailable before request leaves device
- **Risk:** Incorrect or duplicated `pass` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** No mutation should be claimed; preserve input/state and offer retry. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `applications_pass_network_unavailable`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: pass with network_unavailable; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1200 — Applications / pass

- **Trigger:** Request may have committed but client timed out
- **Risk:** Incorrect or duplicated `pass` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reconcile authoritative object before retry; use idempotency. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `applications_pass_timeout_unknown_result`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: pass with timeout_unknown_result; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1201 — Applications / pass

- **Trigger:** Actor lost permission/session/membership during action
- **Risk:** Incorrect or duplicated `pass` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reject server-side; refresh permissions and route to safe state. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `applications_pass_permission_changed`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: pass with permission_changed; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1202 — Applications / pass

- **Trigger:** Object changed after screen loaded
- **Risk:** Incorrect or duplicated `pass` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Require version/state check; refresh and explain changed data. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `applications_pass_stale_version`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: pass with stale_version; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1203 — Applications / pass

- **Trigger:** User double taps or job/webhook retries
- **Risk:** Incorrect or duplicated `pass` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Deduplicate by idempotency/source ID; never duplicate money/credits/records. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `applications_pass_duplicate_action`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: pass with duplicate_action; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1204 — Applications / pass

- **Trigger:** External provider/service unavailable
- **Risk:** Incorrect or duplicated `pass` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Show truthful degraded/unavailable state; queue safe retry when appropriate. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `applications_pass_dependency_outage`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: pass with dependency_outage; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1205 — Applications / outreach

- **Trigger:** Network unavailable before request leaves device
- **Risk:** Incorrect or duplicated `outreach` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** No mutation should be claimed; preserve input/state and offer retry. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `applications_outreach_network_unavailable`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: outreach with network_unavailable; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1206 — Applications / outreach

- **Trigger:** Request may have committed but client timed out
- **Risk:** Incorrect or duplicated `outreach` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reconcile authoritative object before retry; use idempotency. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `applications_outreach_timeout_unknown_result`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: outreach with timeout_unknown_result; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1207 — Applications / outreach

- **Trigger:** Actor lost permission/session/membership during action
- **Risk:** Incorrect or duplicated `outreach` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reject server-side; refresh permissions and route to safe state. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `applications_outreach_permission_changed`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: outreach with permission_changed; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1208 — Applications / outreach

- **Trigger:** Object changed after screen loaded
- **Risk:** Incorrect or duplicated `outreach` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Require version/state check; refresh and explain changed data. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `applications_outreach_stale_version`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: outreach with stale_version; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1209 — Applications / outreach

- **Trigger:** User double taps or job/webhook retries
- **Risk:** Incorrect or duplicated `outreach` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Deduplicate by idempotency/source ID; never duplicate money/credits/records. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `applications_outreach_duplicate_action`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: outreach with duplicate_action; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1210 — Applications / outreach

- **Trigger:** External provider/service unavailable
- **Risk:** Incorrect or duplicated `outreach` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Show truthful degraded/unavailable state; queue safe retry when appropriate. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `applications_outreach_dependency_outage`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: outreach with dependency_outage; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1211 — Applications / resurface

- **Trigger:** Network unavailable before request leaves device
- **Risk:** Incorrect or duplicated `resurface` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** No mutation should be claimed; preserve input/state and offer retry. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `applications_resurface_network_unavailable`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: resurface with network_unavailable; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1212 — Applications / resurface

- **Trigger:** Request may have committed but client timed out
- **Risk:** Incorrect or duplicated `resurface` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reconcile authoritative object before retry; use idempotency. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `applications_resurface_timeout_unknown_result`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: resurface with timeout_unknown_result; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1213 — Applications / resurface

- **Trigger:** Actor lost permission/session/membership during action
- **Risk:** Incorrect or duplicated `resurface` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reject server-side; refresh permissions and route to safe state. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `applications_resurface_permission_changed`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: resurface with permission_changed; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1214 — Applications / resurface

- **Trigger:** Object changed after screen loaded
- **Risk:** Incorrect or duplicated `resurface` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Require version/state check; refresh and explain changed data. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `applications_resurface_stale_version`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: resurface with stale_version; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1215 — Applications / resurface

- **Trigger:** User double taps or job/webhook retries
- **Risk:** Incorrect or duplicated `resurface` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Deduplicate by idempotency/source ID; never duplicate money/credits/records. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `applications_resurface_duplicate_action`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: resurface with duplicate_action; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1216 — Applications / resurface

- **Trigger:** External provider/service unavailable
- **Risk:** Incorrect or duplicated `resurface` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Show truthful degraded/unavailable state; queue safe retry when appropriate. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `applications_resurface_dependency_outage`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: resurface with dependency_outage; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1217 — Contracts / generate

- **Trigger:** Network unavailable before request leaves device
- **Risk:** Incorrect or duplicated `generate` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** No mutation should be claimed; preserve input/state and offer retry. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `contracts_generate_network_unavailable`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: generate with network_unavailable; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1218 — Contracts / generate

- **Trigger:** Request may have committed but client timed out
- **Risk:** Incorrect or duplicated `generate` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reconcile authoritative object before retry; use idempotency. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `contracts_generate_timeout_unknown_result`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: generate with timeout_unknown_result; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1219 — Contracts / generate

- **Trigger:** Actor lost permission/session/membership during action
- **Risk:** Incorrect or duplicated `generate` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reject server-side; refresh permissions and route to safe state. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `contracts_generate_permission_changed`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: generate with permission_changed; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1220 — Contracts / generate

- **Trigger:** Object changed after screen loaded
- **Risk:** Incorrect or duplicated `generate` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Require version/state check; refresh and explain changed data. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `contracts_generate_stale_version`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: generate with stale_version; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1221 — Contracts / generate

- **Trigger:** User double taps or job/webhook retries
- **Risk:** Incorrect or duplicated `generate` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Deduplicate by idempotency/source ID; never duplicate money/credits/records. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `contracts_generate_duplicate_action`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: generate with duplicate_action; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1222 — Contracts / generate

- **Trigger:** External provider/service unavailable
- **Risk:** Incorrect or duplicated `generate` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Show truthful degraded/unavailable state; queue safe retry when appropriate. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `contracts_generate_dependency_outage`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: generate with dependency_outage; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1223 — Contracts / edit_terms

- **Trigger:** Network unavailable before request leaves device
- **Risk:** Incorrect or duplicated `edit_terms` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** No mutation should be claimed; preserve input/state and offer retry. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `contracts_edit_terms_network_unavailable`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: edit_terms with network_unavailable; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1224 — Contracts / edit_terms

- **Trigger:** Request may have committed but client timed out
- **Risk:** Incorrect or duplicated `edit_terms` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reconcile authoritative object before retry; use idempotency. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `contracts_edit_terms_timeout_unknown_result`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: edit_terms with timeout_unknown_result; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1225 — Contracts / edit_terms

- **Trigger:** Actor lost permission/session/membership during action
- **Risk:** Incorrect or duplicated `edit_terms` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reject server-side; refresh permissions and route to safe state. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `contracts_edit_terms_permission_changed`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: edit_terms with permission_changed; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1226 — Contracts / edit_terms

- **Trigger:** Object changed after screen loaded
- **Risk:** Incorrect or duplicated `edit_terms` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Require version/state check; refresh and explain changed data. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `contracts_edit_terms_stale_version`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: edit_terms with stale_version; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1227 — Contracts / edit_terms

- **Trigger:** User double taps or job/webhook retries
- **Risk:** Incorrect or duplicated `edit_terms` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Deduplicate by idempotency/source ID; never duplicate money/credits/records. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `contracts_edit_terms_duplicate_action`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: edit_terms with duplicate_action; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1228 — Contracts / edit_terms

- **Trigger:** External provider/service unavailable
- **Risk:** Incorrect or duplicated `edit_terms` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Show truthful degraded/unavailable state; queue safe retry when appropriate. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `contracts_edit_terms_dependency_outage`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: edit_terms with dependency_outage; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1229 — Contracts / send

- **Trigger:** Network unavailable before request leaves device
- **Risk:** Incorrect or duplicated `send` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** No mutation should be claimed; preserve input/state and offer retry. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `contracts_send_network_unavailable`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: send with network_unavailable; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1230 — Contracts / send

- **Trigger:** Request may have committed but client timed out
- **Risk:** Incorrect or duplicated `send` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reconcile authoritative object before retry; use idempotency. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `contracts_send_timeout_unknown_result`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: send with timeout_unknown_result; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1231 — Contracts / send

- **Trigger:** Actor lost permission/session/membership during action
- **Risk:** Incorrect or duplicated `send` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reject server-side; refresh permissions and route to safe state. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `contracts_send_permission_changed`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: send with permission_changed; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1232 — Contracts / send

- **Trigger:** Object changed after screen loaded
- **Risk:** Incorrect or duplicated `send` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Require version/state check; refresh and explain changed data. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `contracts_send_stale_version`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: send with stale_version; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1233 — Contracts / send

- **Trigger:** User double taps or job/webhook retries
- **Risk:** Incorrect or duplicated `send` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Deduplicate by idempotency/source ID; never duplicate money/credits/records. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `contracts_send_duplicate_action`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: send with duplicate_action; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1234 — Contracts / send

- **Trigger:** External provider/service unavailable
- **Risk:** Incorrect or duplicated `send` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Show truthful degraded/unavailable state; queue safe retry when appropriate. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `contracts_send_dependency_outage`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: send with dependency_outage; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1235 — Contracts / open

- **Trigger:** Network unavailable before request leaves device
- **Risk:** Incorrect or duplicated `open` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** No mutation should be claimed; preserve input/state and offer retry. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `contracts_open_network_unavailable`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: open with network_unavailable; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1236 — Contracts / open

- **Trigger:** Request may have committed but client timed out
- **Risk:** Incorrect or duplicated `open` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reconcile authoritative object before retry; use idempotency. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `contracts_open_timeout_unknown_result`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: open with timeout_unknown_result; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1237 — Contracts / open

- **Trigger:** Actor lost permission/session/membership during action
- **Risk:** Incorrect or duplicated `open` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reject server-side; refresh permissions and route to safe state. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `contracts_open_permission_changed`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: open with permission_changed; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1238 — Contracts / open

- **Trigger:** Object changed after screen loaded
- **Risk:** Incorrect or duplicated `open` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Require version/state check; refresh and explain changed data. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `contracts_open_stale_version`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: open with stale_version; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1239 — Contracts / open

- **Trigger:** User double taps or job/webhook retries
- **Risk:** Incorrect or duplicated `open` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Deduplicate by idempotency/source ID; never duplicate money/credits/records. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `contracts_open_duplicate_action`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: open with duplicate_action; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1240 — Contracts / open

- **Trigger:** External provider/service unavailable
- **Risk:** Incorrect or duplicated `open` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Show truthful degraded/unavailable state; queue safe retry when appropriate. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `contracts_open_dependency_outage`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: open with dependency_outage; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1241 — Contracts / negotiate

- **Trigger:** Network unavailable before request leaves device
- **Risk:** Incorrect or duplicated `negotiate` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** No mutation should be claimed; preserve input/state and offer retry. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `contracts_negotiate_network_unavailable`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: negotiate with network_unavailable; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1242 — Contracts / negotiate

- **Trigger:** Request may have committed but client timed out
- **Risk:** Incorrect or duplicated `negotiate` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reconcile authoritative object before retry; use idempotency. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `contracts_negotiate_timeout_unknown_result`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: negotiate with timeout_unknown_result; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1243 — Contracts / negotiate

- **Trigger:** Actor lost permission/session/membership during action
- **Risk:** Incorrect or duplicated `negotiate` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reject server-side; refresh permissions and route to safe state. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `contracts_negotiate_permission_changed`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: negotiate with permission_changed; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1244 — Contracts / negotiate

- **Trigger:** Object changed after screen loaded
- **Risk:** Incorrect or duplicated `negotiate` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Require version/state check; refresh and explain changed data. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `contracts_negotiate_stale_version`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: negotiate with stale_version; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1245 — Contracts / negotiate

- **Trigger:** User double taps or job/webhook retries
- **Risk:** Incorrect or duplicated `negotiate` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Deduplicate by idempotency/source ID; never duplicate money/credits/records. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `contracts_negotiate_duplicate_action`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: negotiate with duplicate_action; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1246 — Contracts / negotiate

- **Trigger:** External provider/service unavailable
- **Risk:** Incorrect or duplicated `negotiate` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Show truthful degraded/unavailable state; queue safe retry when appropriate. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `contracts_negotiate_dependency_outage`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: negotiate with dependency_outage; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1247 — Contracts / supersede

- **Trigger:** Network unavailable before request leaves device
- **Risk:** Incorrect or duplicated `supersede` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** No mutation should be claimed; preserve input/state and offer retry. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `contracts_supersede_network_unavailable`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: supersede with network_unavailable; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1248 — Contracts / supersede

- **Trigger:** Request may have committed but client timed out
- **Risk:** Incorrect or duplicated `supersede` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reconcile authoritative object before retry; use idempotency. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `contracts_supersede_timeout_unknown_result`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: supersede with timeout_unknown_result; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1249 — Contracts / supersede

- **Trigger:** Actor lost permission/session/membership during action
- **Risk:** Incorrect or duplicated `supersede` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reject server-side; refresh permissions and route to safe state. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `contracts_supersede_permission_changed`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: supersede with permission_changed; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1250 — Contracts / supersede

- **Trigger:** Object changed after screen loaded
- **Risk:** Incorrect or duplicated `supersede` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Require version/state check; refresh and explain changed data. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `contracts_supersede_stale_version`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: supersede with stale_version; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1251 — Contracts / supersede

- **Trigger:** User double taps or job/webhook retries
- **Risk:** Incorrect or duplicated `supersede` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Deduplicate by idempotency/source ID; never duplicate money/credits/records. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `contracts_supersede_duplicate_action`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: supersede with duplicate_action; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1252 — Contracts / supersede

- **Trigger:** External provider/service unavailable
- **Risk:** Incorrect or duplicated `supersede` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Show truthful degraded/unavailable state; queue safe retry when appropriate. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `contracts_supersede_dependency_outage`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: supersede with dependency_outage; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1253 — Contracts / sign

- **Trigger:** Network unavailable before request leaves device
- **Risk:** Incorrect or duplicated `sign` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** No mutation should be claimed; preserve input/state and offer retry. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `contracts_sign_network_unavailable`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: sign with network_unavailable; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1254 — Contracts / sign

- **Trigger:** Request may have committed but client timed out
- **Risk:** Incorrect or duplicated `sign` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reconcile authoritative object before retry; use idempotency. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `contracts_sign_timeout_unknown_result`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: sign with timeout_unknown_result; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1255 — Contracts / sign

- **Trigger:** Actor lost permission/session/membership during action
- **Risk:** Incorrect or duplicated `sign` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reject server-side; refresh permissions and route to safe state. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `contracts_sign_permission_changed`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: sign with permission_changed; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1256 — Contracts / sign

- **Trigger:** Object changed after screen loaded
- **Risk:** Incorrect or duplicated `sign` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Require version/state check; refresh and explain changed data. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `contracts_sign_stale_version`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: sign with stale_version; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1257 — Contracts / sign

- **Trigger:** User double taps or job/webhook retries
- **Risk:** Incorrect or duplicated `sign` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Deduplicate by idempotency/source ID; never duplicate money/credits/records. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `contracts_sign_duplicate_action`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: sign with duplicate_action; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1258 — Contracts / sign

- **Trigger:** External provider/service unavailable
- **Risk:** Incorrect or duplicated `sign` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Show truthful degraded/unavailable state; queue safe retry when appropriate. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `contracts_sign_dependency_outage`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: sign with dependency_outage; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1259 — Contracts / withdraw_prestart

- **Trigger:** Network unavailable before request leaves device
- **Risk:** Incorrect or duplicated `withdraw_prestart` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** No mutation should be claimed; preserve input/state and offer retry. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `contracts_withdraw_prestart_network_unavailable`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: withdraw_prestart with network_unavailable; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1260 — Contracts / withdraw_prestart

- **Trigger:** Request may have committed but client timed out
- **Risk:** Incorrect or duplicated `withdraw_prestart` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reconcile authoritative object before retry; use idempotency. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `contracts_withdraw_prestart_timeout_unknown_result`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: withdraw_prestart with timeout_unknown_result; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1261 — Contracts / withdraw_prestart

- **Trigger:** Actor lost permission/session/membership during action
- **Risk:** Incorrect or duplicated `withdraw_prestart` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reject server-side; refresh permissions and route to safe state. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `contracts_withdraw_prestart_permission_changed`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: withdraw_prestart with permission_changed; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1262 — Contracts / withdraw_prestart

- **Trigger:** Object changed after screen loaded
- **Risk:** Incorrect or duplicated `withdraw_prestart` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Require version/state check; refresh and explain changed data. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `contracts_withdraw_prestart_stale_version`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: withdraw_prestart with stale_version; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1263 — Contracts / withdraw_prestart

- **Trigger:** User double taps or job/webhook retries
- **Risk:** Incorrect or duplicated `withdraw_prestart` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Deduplicate by idempotency/source ID; never duplicate money/credits/records. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `contracts_withdraw_prestart_duplicate_action`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: withdraw_prestart with duplicate_action; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1264 — Contracts / withdraw_prestart

- **Trigger:** External provider/service unavailable
- **Risk:** Incorrect or duplicated `withdraw_prestart` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Show truthful degraded/unavailable state; queue safe retry when appropriate. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `contracts_withdraw_prestart_dependency_outage`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: withdraw_prestart with dependency_outage; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1265 — Contracts / archive

- **Trigger:** Network unavailable before request leaves device
- **Risk:** Incorrect or duplicated `archive` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** No mutation should be claimed; preserve input/state and offer retry. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `contracts_archive_network_unavailable`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: archive with network_unavailable; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1266 — Contracts / archive

- **Trigger:** Request may have committed but client timed out
- **Risk:** Incorrect or duplicated `archive` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reconcile authoritative object before retry; use idempotency. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `contracts_archive_timeout_unknown_result`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: archive with timeout_unknown_result; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1267 — Contracts / archive

- **Trigger:** Actor lost permission/session/membership during action
- **Risk:** Incorrect or duplicated `archive` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reject server-side; refresh permissions and route to safe state. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `contracts_archive_permission_changed`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: archive with permission_changed; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1268 — Contracts / archive

- **Trigger:** Object changed after screen loaded
- **Risk:** Incorrect or duplicated `archive` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Require version/state check; refresh and explain changed data. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `contracts_archive_stale_version`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: archive with stale_version; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1269 — Contracts / archive

- **Trigger:** User double taps or job/webhook retries
- **Risk:** Incorrect or duplicated `archive` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Deduplicate by idempotency/source ID; never duplicate money/credits/records. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `contracts_archive_duplicate_action`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: archive with duplicate_action; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1270 — Contracts / archive

- **Trigger:** External provider/service unavailable
- **Risk:** Incorrect or duplicated `archive` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Show truthful degraded/unavailable state; queue safe retry when appropriate. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `contracts_archive_dependency_outage`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: archive with dependency_outage; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1271 — Deliverables / create

- **Trigger:** Network unavailable before request leaves device
- **Risk:** Incorrect or duplicated `create` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** No mutation should be claimed; preserve input/state and offer retry. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `deliverables_create_network_unavailable`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: create with network_unavailable; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1272 — Deliverables / create

- **Trigger:** Request may have committed but client timed out
- **Risk:** Incorrect or duplicated `create` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reconcile authoritative object before retry; use idempotency. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `deliverables_create_timeout_unknown_result`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: create with timeout_unknown_result; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1273 — Deliverables / create

- **Trigger:** Actor lost permission/session/membership during action
- **Risk:** Incorrect or duplicated `create` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reject server-side; refresh permissions and route to safe state. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `deliverables_create_permission_changed`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: create with permission_changed; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1274 — Deliverables / create

- **Trigger:** Object changed after screen loaded
- **Risk:** Incorrect or duplicated `create` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Require version/state check; refresh and explain changed data. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `deliverables_create_stale_version`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: create with stale_version; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1275 — Deliverables / create

- **Trigger:** User double taps or job/webhook retries
- **Risk:** Incorrect or duplicated `create` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Deduplicate by idempotency/source ID; never duplicate money/credits/records. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `deliverables_create_duplicate_action`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: create with duplicate_action; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1276 — Deliverables / create

- **Trigger:** External provider/service unavailable
- **Risk:** Incorrect or duplicated `create` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Show truthful degraded/unavailable state; queue safe retry when appropriate. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `deliverables_create_dependency_outage`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: create with dependency_outage; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1277 — Deliverables / submit_link

- **Trigger:** Network unavailable before request leaves device
- **Risk:** Incorrect or duplicated `submit_link` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** No mutation should be claimed; preserve input/state and offer retry. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `deliverables_submit_link_network_unavailable`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: submit_link with network_unavailable; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1278 — Deliverables / submit_link

- **Trigger:** Request may have committed but client timed out
- **Risk:** Incorrect or duplicated `submit_link` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reconcile authoritative object before retry; use idempotency. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `deliverables_submit_link_timeout_unknown_result`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: submit_link with timeout_unknown_result; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1279 — Deliverables / submit_link

- **Trigger:** Actor lost permission/session/membership during action
- **Risk:** Incorrect or duplicated `submit_link` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reject server-side; refresh permissions and route to safe state. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `deliverables_submit_link_permission_changed`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: submit_link with permission_changed; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1280 — Deliverables / submit_link

- **Trigger:** Object changed after screen loaded
- **Risk:** Incorrect or duplicated `submit_link` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Require version/state check; refresh and explain changed data. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `deliverables_submit_link_stale_version`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: submit_link with stale_version; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1281 — Deliverables / submit_link

- **Trigger:** User double taps or job/webhook retries
- **Risk:** Incorrect or duplicated `submit_link` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Deduplicate by idempotency/source ID; never duplicate money/credits/records. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `deliverables_submit_link_duplicate_action`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: submit_link with duplicate_action; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1282 — Deliverables / submit_link

- **Trigger:** External provider/service unavailable
- **Risk:** Incorrect or duplicated `submit_link` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Show truthful degraded/unavailable state; queue safe retry when appropriate. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `deliverables_submit_link_dependency_outage`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: submit_link with dependency_outage; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1283 — Deliverables / replace_link

- **Trigger:** Network unavailable before request leaves device
- **Risk:** Incorrect or duplicated `replace_link` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** No mutation should be claimed; preserve input/state and offer retry. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `deliverables_replace_link_network_unavailable`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: replace_link with network_unavailable; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1284 — Deliverables / replace_link

- **Trigger:** Request may have committed but client timed out
- **Risk:** Incorrect or duplicated `replace_link` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reconcile authoritative object before retry; use idempotency. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `deliverables_replace_link_timeout_unknown_result`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: replace_link with timeout_unknown_result; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1285 — Deliverables / replace_link

- **Trigger:** Actor lost permission/session/membership during action
- **Risk:** Incorrect or duplicated `replace_link` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reject server-side; refresh permissions and route to safe state. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `deliverables_replace_link_permission_changed`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: replace_link with permission_changed; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1286 — Deliverables / replace_link

- **Trigger:** Object changed after screen loaded
- **Risk:** Incorrect or duplicated `replace_link` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Require version/state check; refresh and explain changed data. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `deliverables_replace_link_stale_version`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: replace_link with stale_version; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1287 — Deliverables / replace_link

- **Trigger:** User double taps or job/webhook retries
- **Risk:** Incorrect or duplicated `replace_link` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Deduplicate by idempotency/source ID; never duplicate money/credits/records. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `deliverables_replace_link_duplicate_action`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: replace_link with duplicate_action; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1288 — Deliverables / replace_link

- **Trigger:** External provider/service unavailable
- **Risk:** Incorrect or duplicated `replace_link` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Show truthful degraded/unavailable state; queue safe retry when appropriate. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `deliverables_replace_link_dependency_outage`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: replace_link with dependency_outage; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1289 — Deliverables / preview_embed

- **Trigger:** Network unavailable before request leaves device
- **Risk:** Incorrect or duplicated `preview_embed` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** No mutation should be claimed; preserve input/state and offer retry. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `deliverables_preview_embed_network_unavailable`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: preview_embed with network_unavailable; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1290 — Deliverables / preview_embed

- **Trigger:** Request may have committed but client timed out
- **Risk:** Incorrect or duplicated `preview_embed` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reconcile authoritative object before retry; use idempotency. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `deliverables_preview_embed_timeout_unknown_result`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: preview_embed with timeout_unknown_result; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1291 — Deliverables / preview_embed

- **Trigger:** Actor lost permission/session/membership during action
- **Risk:** Incorrect or duplicated `preview_embed` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reject server-side; refresh permissions and route to safe state. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `deliverables_preview_embed_permission_changed`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: preview_embed with permission_changed; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1292 — Deliverables / preview_embed

- **Trigger:** Object changed after screen loaded
- **Risk:** Incorrect or duplicated `preview_embed` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Require version/state check; refresh and explain changed data. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `deliverables_preview_embed_stale_version`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: preview_embed with stale_version; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1293 — Deliverables / preview_embed

- **Trigger:** User double taps or job/webhook retries
- **Risk:** Incorrect or duplicated `preview_embed` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Deduplicate by idempotency/source ID; never duplicate money/credits/records. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `deliverables_preview_embed_duplicate_action`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: preview_embed with duplicate_action; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1294 — Deliverables / preview_embed

- **Trigger:** External provider/service unavailable
- **Risk:** Incorrect or duplicated `preview_embed` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Show truthful degraded/unavailable state; queue safe retry when appropriate. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `deliverables_preview_embed_dependency_outage`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: preview_embed with dependency_outage; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1295 — Deliverables / brand_review

- **Trigger:** Network unavailable before request leaves device
- **Risk:** Incorrect or duplicated `brand_review` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** No mutation should be claimed; preserve input/state and offer retry. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `deliverables_brand_review_network_unavailable`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: brand_review with network_unavailable; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1296 — Deliverables / brand_review

- **Trigger:** Request may have committed but client timed out
- **Risk:** Incorrect or duplicated `brand_review` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reconcile authoritative object before retry; use idempotency. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `deliverables_brand_review_timeout_unknown_result`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: brand_review with timeout_unknown_result; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1297 — Deliverables / brand_review

- **Trigger:** Actor lost permission/session/membership during action
- **Risk:** Incorrect or duplicated `brand_review` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reject server-side; refresh permissions and route to safe state. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `deliverables_brand_review_permission_changed`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: brand_review with permission_changed; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1298 — Deliverables / brand_review

- **Trigger:** Object changed after screen loaded
- **Risk:** Incorrect or duplicated `brand_review` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Require version/state check; refresh and explain changed data. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `deliverables_brand_review_stale_version`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: brand_review with stale_version; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1299 — Deliverables / brand_review

- **Trigger:** User double taps or job/webhook retries
- **Risk:** Incorrect or duplicated `brand_review` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Deduplicate by idempotency/source ID; never duplicate money/credits/records. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `deliverables_brand_review_duplicate_action`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: brand_review with duplicate_action; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1300 — Deliverables / brand_review

- **Trigger:** External provider/service unavailable
- **Risk:** Incorrect or duplicated `brand_review` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Show truthful degraded/unavailable state; queue safe retry when appropriate. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `deliverables_brand_review_dependency_outage`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: brand_review with dependency_outage; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1301 — Deliverables / revision_request

- **Trigger:** Network unavailable before request leaves device
- **Risk:** Incorrect or duplicated `revision_request` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** No mutation should be claimed; preserve input/state and offer retry. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `deliverables_revision_request_network_unavailable`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: revision_request with network_unavailable; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1302 — Deliverables / revision_request

- **Trigger:** Request may have committed but client timed out
- **Risk:** Incorrect or duplicated `revision_request` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reconcile authoritative object before retry; use idempotency. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `deliverables_revision_request_timeout_unknown_result`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: revision_request with timeout_unknown_result; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1303 — Deliverables / revision_request

- **Trigger:** Actor lost permission/session/membership during action
- **Risk:** Incorrect or duplicated `revision_request` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reject server-side; refresh permissions and route to safe state. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `deliverables_revision_request_permission_changed`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: revision_request with permission_changed; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1304 — Deliverables / revision_request

- **Trigger:** Object changed after screen loaded
- **Risk:** Incorrect or duplicated `revision_request` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Require version/state check; refresh and explain changed data. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `deliverables_revision_request_stale_version`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: revision_request with stale_version; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1305 — Deliverables / revision_request

- **Trigger:** User double taps or job/webhook retries
- **Risk:** Incorrect or duplicated `revision_request` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Deduplicate by idempotency/source ID; never duplicate money/credits/records. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `deliverables_revision_request_duplicate_action`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: revision_request with duplicate_action; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1306 — Deliverables / revision_request

- **Trigger:** External provider/service unavailable
- **Risk:** Incorrect or duplicated `revision_request` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Show truthful degraded/unavailable state; queue safe retry when appropriate. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `deliverables_revision_request_dependency_outage`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: revision_request with dependency_outage; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1307 — Deliverables / resubmit

- **Trigger:** Network unavailable before request leaves device
- **Risk:** Incorrect or duplicated `resubmit` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** No mutation should be claimed; preserve input/state and offer retry. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `deliverables_resubmit_network_unavailable`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: resubmit with network_unavailable; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1308 — Deliverables / resubmit

- **Trigger:** Request may have committed but client timed out
- **Risk:** Incorrect or duplicated `resubmit` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reconcile authoritative object before retry; use idempotency. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `deliverables_resubmit_timeout_unknown_result`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: resubmit with timeout_unknown_result; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1309 — Deliverables / resubmit

- **Trigger:** Actor lost permission/session/membership during action
- **Risk:** Incorrect or duplicated `resubmit` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reject server-side; refresh permissions and route to safe state. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `deliverables_resubmit_permission_changed`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: resubmit with permission_changed; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1310 — Deliverables / resubmit

- **Trigger:** Object changed after screen loaded
- **Risk:** Incorrect or duplicated `resubmit` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Require version/state check; refresh and explain changed data. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `deliverables_resubmit_stale_version`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: resubmit with stale_version; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1311 — Deliverables / resubmit

- **Trigger:** User double taps or job/webhook retries
- **Risk:** Incorrect or duplicated `resubmit` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Deduplicate by idempotency/source ID; never duplicate money/credits/records. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `deliverables_resubmit_duplicate_action`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: resubmit with duplicate_action; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1312 — Deliverables / resubmit

- **Trigger:** External provider/service unavailable
- **Risk:** Incorrect or duplicated `resubmit` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Show truthful degraded/unavailable state; queue safe retry when appropriate. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `deliverables_resubmit_dependency_outage`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: resubmit with dependency_outage; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1313 — Deliverables / approve

- **Trigger:** Network unavailable before request leaves device
- **Risk:** Incorrect or duplicated `approve` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** No mutation should be claimed; preserve input/state and offer retry. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `deliverables_approve_network_unavailable`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: approve with network_unavailable; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1314 — Deliverables / approve

- **Trigger:** Request may have committed but client timed out
- **Risk:** Incorrect or duplicated `approve` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reconcile authoritative object before retry; use idempotency. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `deliverables_approve_timeout_unknown_result`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: approve with timeout_unknown_result; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1315 — Deliverables / approve

- **Trigger:** Actor lost permission/session/membership during action
- **Risk:** Incorrect or duplicated `approve` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reject server-side; refresh permissions and route to safe state. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `deliverables_approve_permission_changed`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: approve with permission_changed; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1316 — Deliverables / approve

- **Trigger:** Object changed after screen loaded
- **Risk:** Incorrect or duplicated `approve` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Require version/state check; refresh and explain changed data. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `deliverables_approve_stale_version`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: approve with stale_version; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1317 — Deliverables / approve

- **Trigger:** User double taps or job/webhook retries
- **Risk:** Incorrect or duplicated `approve` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Deduplicate by idempotency/source ID; never duplicate money/credits/records. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `deliverables_approve_duplicate_action`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: approve with duplicate_action; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1318 — Deliverables / approve

- **Trigger:** External provider/service unavailable
- **Risk:** Incorrect or duplicated `approve` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Show truthful degraded/unavailable state; queue safe retry when appropriate. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `deliverables_approve_dependency_outage`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: approve with dependency_outage; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1319 — Deliverables / history

- **Trigger:** Network unavailable before request leaves device
- **Risk:** Incorrect or duplicated `history` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** No mutation should be claimed; preserve input/state and offer retry. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `deliverables_history_network_unavailable`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: history with network_unavailable; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1320 — Deliverables / history

- **Trigger:** Request may have committed but client timed out
- **Risk:** Incorrect or duplicated `history` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reconcile authoritative object before retry; use idempotency. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `deliverables_history_timeout_unknown_result`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: history with timeout_unknown_result; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1321 — Deliverables / history

- **Trigger:** Actor lost permission/session/membership during action
- **Risk:** Incorrect or duplicated `history` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reject server-side; refresh permissions and route to safe state. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `deliverables_history_permission_changed`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: history with permission_changed; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1322 — Deliverables / history

- **Trigger:** Object changed after screen loaded
- **Risk:** Incorrect or duplicated `history` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Require version/state check; refresh and explain changed data. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `deliverables_history_stale_version`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: history with stale_version; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1323 — Deliverables / history

- **Trigger:** User double taps or job/webhook retries
- **Risk:** Incorrect or duplicated `history` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Deduplicate by idempotency/source ID; never duplicate money/credits/records. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `deliverables_history_duplicate_action`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: history with duplicate_action; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1324 — Deliverables / history

- **Trigger:** External provider/service unavailable
- **Risk:** Incorrect or duplicated `history` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Show truthful degraded/unavailable state; queue safe retry when appropriate. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `deliverables_history_dependency_outage`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: history with dependency_outage; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1325 — Deals / start

- **Trigger:** Network unavailable before request leaves device
- **Risk:** Incorrect or duplicated `start` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** No mutation should be claimed; preserve input/state and offer retry. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `deals_start_network_unavailable`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: start with network_unavailable; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1326 — Deals / start

- **Trigger:** Request may have committed but client timed out
- **Risk:** Incorrect or duplicated `start` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reconcile authoritative object before retry; use idempotency. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `deals_start_timeout_unknown_result`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: start with timeout_unknown_result; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1327 — Deals / start

- **Trigger:** Actor lost permission/session/membership during action
- **Risk:** Incorrect or duplicated `start` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reject server-side; refresh permissions and route to safe state. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `deals_start_permission_changed`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: start with permission_changed; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1328 — Deals / start

- **Trigger:** Object changed after screen loaded
- **Risk:** Incorrect or duplicated `start` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Require version/state check; refresh and explain changed data. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `deals_start_stale_version`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: start with stale_version; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1329 — Deals / start

- **Trigger:** User double taps or job/webhook retries
- **Risk:** Incorrect or duplicated `start` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Deduplicate by idempotency/source ID; never duplicate money/credits/records. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `deals_start_duplicate_action`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: start with duplicate_action; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1330 — Deals / start

- **Trigger:** External provider/service unavailable
- **Risk:** Incorrect or duplicated `start` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Show truthful degraded/unavailable state; queue safe retry when appropriate. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `deals_start_dependency_outage`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: start with dependency_outage; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1331 — Deals / load_workspace

- **Trigger:** Network unavailable before request leaves device
- **Risk:** Incorrect or duplicated `load_workspace` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** No mutation should be claimed; preserve input/state and offer retry. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `deals_load_workspace_network_unavailable`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: load_workspace with network_unavailable; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1332 — Deals / load_workspace

- **Trigger:** Request may have committed but client timed out
- **Risk:** Incorrect or duplicated `load_workspace` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reconcile authoritative object before retry; use idempotency. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `deals_load_workspace_timeout_unknown_result`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: load_workspace with timeout_unknown_result; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1333 — Deals / load_workspace

- **Trigger:** Actor lost permission/session/membership during action
- **Risk:** Incorrect or duplicated `load_workspace` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reject server-side; refresh permissions and route to safe state. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `deals_load_workspace_permission_changed`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: load_workspace with permission_changed; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1334 — Deals / load_workspace

- **Trigger:** Object changed after screen loaded
- **Risk:** Incorrect or duplicated `load_workspace` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Require version/state check; refresh and explain changed data. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `deals_load_workspace_stale_version`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: load_workspace with stale_version; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1335 — Deals / load_workspace

- **Trigger:** User double taps or job/webhook retries
- **Risk:** Incorrect or duplicated `load_workspace` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Deduplicate by idempotency/source ID; never duplicate money/credits/records. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `deals_load_workspace_duplicate_action`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: load_workspace with duplicate_action; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1336 — Deals / load_workspace

- **Trigger:** External provider/service unavailable
- **Risk:** Incorrect or duplicated `load_workspace` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Show truthful degraded/unavailable state; queue safe retry when appropriate. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `deals_load_workspace_dependency_outage`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: load_workspace with dependency_outage; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1337 — Deals / mark_complete

- **Trigger:** Network unavailable before request leaves device
- **Risk:** Incorrect or duplicated `mark_complete` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** No mutation should be claimed; preserve input/state and offer retry. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `deals_mark_complete_network_unavailable`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: mark_complete with network_unavailable; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1338 — Deals / mark_complete

- **Trigger:** Request may have committed but client timed out
- **Risk:** Incorrect or duplicated `mark_complete` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reconcile authoritative object before retry; use idempotency. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `deals_mark_complete_timeout_unknown_result`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: mark_complete with timeout_unknown_result; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1339 — Deals / mark_complete

- **Trigger:** Actor lost permission/session/membership during action
- **Risk:** Incorrect or duplicated `mark_complete` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reject server-side; refresh permissions and route to safe state. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `deals_mark_complete_permission_changed`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: mark_complete with permission_changed; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1340 — Deals / mark_complete

- **Trigger:** Object changed after screen loaded
- **Risk:** Incorrect or duplicated `mark_complete` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Require version/state check; refresh and explain changed data. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `deals_mark_complete_stale_version`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: mark_complete with stale_version; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1341 — Deals / mark_complete

- **Trigger:** User double taps or job/webhook retries
- **Risk:** Incorrect or duplicated `mark_complete` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Deduplicate by idempotency/source ID; never duplicate money/credits/records. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `deals_mark_complete_duplicate_action`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: mark_complete with duplicate_action; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1342 — Deals / mark_complete

- **Trigger:** External provider/service unavailable
- **Risk:** Incorrect or duplicated `mark_complete` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Show truthful degraded/unavailable state; queue safe retry when appropriate. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `deals_mark_complete_dependency_outage`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: mark_complete with dependency_outage; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1343 — Deals / dispute

- **Trigger:** Network unavailable before request leaves device
- **Risk:** Incorrect or duplicated `dispute` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** No mutation should be claimed; preserve input/state and offer retry. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `deals_dispute_network_unavailable`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: dispute with network_unavailable; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1344 — Deals / dispute

- **Trigger:** Request may have committed but client timed out
- **Risk:** Incorrect or duplicated `dispute` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reconcile authoritative object before retry; use idempotency. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `deals_dispute_timeout_unknown_result`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: dispute with timeout_unknown_result; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1345 — Deals / dispute

- **Trigger:** Actor lost permission/session/membership during action
- **Risk:** Incorrect or duplicated `dispute` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reject server-side; refresh permissions and route to safe state. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `deals_dispute_permission_changed`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: dispute with permission_changed; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1346 — Deals / dispute

- **Trigger:** Object changed after screen loaded
- **Risk:** Incorrect or duplicated `dispute` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Require version/state check; refresh and explain changed data. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `deals_dispute_stale_version`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: dispute with stale_version; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1347 — Deals / dispute

- **Trigger:** User double taps or job/webhook retries
- **Risk:** Incorrect or duplicated `dispute` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Deduplicate by idempotency/source ID; never duplicate money/credits/records. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `deals_dispute_duplicate_action`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: dispute with duplicate_action; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1348 — Deals / dispute

- **Trigger:** External provider/service unavailable
- **Risk:** Incorrect or duplicated `dispute` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Show truthful degraded/unavailable state; queue safe retry when appropriate. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `deals_dispute_dependency_outage`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: dispute with dependency_outage; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1349 — Deals / approve_completion

- **Trigger:** Network unavailable before request leaves device
- **Risk:** Incorrect or duplicated `approve_completion` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** No mutation should be claimed; preserve input/state and offer retry. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `deals_approve_completion_network_unavailable`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: approve_completion with network_unavailable; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1350 — Deals / approve_completion

- **Trigger:** Request may have committed but client timed out
- **Risk:** Incorrect or duplicated `approve_completion` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reconcile authoritative object before retry; use idempotency. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `deals_approve_completion_timeout_unknown_result`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: approve_completion with timeout_unknown_result; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1351 — Deals / approve_completion

- **Trigger:** Actor lost permission/session/membership during action
- **Risk:** Incorrect or duplicated `approve_completion` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reject server-side; refresh permissions and route to safe state. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `deals_approve_completion_permission_changed`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: approve_completion with permission_changed; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1352 — Deals / approve_completion

- **Trigger:** Object changed after screen loaded
- **Risk:** Incorrect or duplicated `approve_completion` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Require version/state check; refresh and explain changed data. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `deals_approve_completion_stale_version`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: approve_completion with stale_version; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1353 — Deals / approve_completion

- **Trigger:** User double taps or job/webhook retries
- **Risk:** Incorrect or duplicated `approve_completion` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Deduplicate by idempotency/source ID; never duplicate money/credits/records. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `deals_approve_completion_duplicate_action`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: approve_completion with duplicate_action; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1354 — Deals / approve_completion

- **Trigger:** External provider/service unavailable
- **Risk:** Incorrect or duplicated `approve_completion` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Show truthful degraded/unavailable state; queue safe retry when appropriate. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `deals_approve_completion_dependency_outage`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: approve_completion with dependency_outage; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1355 — Deals / archive

- **Trigger:** Network unavailable before request leaves device
- **Risk:** Incorrect or duplicated `archive` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** No mutation should be claimed; preserve input/state and offer retry. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `deals_archive_network_unavailable`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: archive with network_unavailable; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1356 — Deals / archive

- **Trigger:** Request may have committed but client timed out
- **Risk:** Incorrect or duplicated `archive` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reconcile authoritative object before retry; use idempotency. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `deals_archive_timeout_unknown_result`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: archive with timeout_unknown_result; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1357 — Deals / archive

- **Trigger:** Actor lost permission/session/membership during action
- **Risk:** Incorrect or duplicated `archive` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reject server-side; refresh permissions and route to safe state. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `deals_archive_permission_changed`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: archive with permission_changed; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1358 — Deals / archive

- **Trigger:** Object changed after screen loaded
- **Risk:** Incorrect or duplicated `archive` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Require version/state check; refresh and explain changed data. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `deals_archive_stale_version`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: archive with stale_version; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1359 — Deals / archive

- **Trigger:** User double taps or job/webhook retries
- **Risk:** Incorrect or duplicated `archive` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Deduplicate by idempotency/source ID; never duplicate money/credits/records. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `deals_archive_duplicate_action`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: archive with duplicate_action; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1360 — Deals / archive

- **Trigger:** External provider/service unavailable
- **Risk:** Incorrect or duplicated `archive` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Show truthful degraded/unavailable state; queue safe retry when appropriate. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `deals_archive_dependency_outage`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: archive with dependency_outage; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1361 — Deals / reopen_read_only_attempt

- **Trigger:** Network unavailable before request leaves device
- **Risk:** Incorrect or duplicated `reopen_read_only_attempt` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** No mutation should be claimed; preserve input/state and offer retry. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `deals_reopen_read_only_attempt_network_unavailable`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: reopen_read_only_attempt with network_unavailable; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1362 — Deals / reopen_read_only_attempt

- **Trigger:** Request may have committed but client timed out
- **Risk:** Incorrect or duplicated `reopen_read_only_attempt` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reconcile authoritative object before retry; use idempotency. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `deals_reopen_read_only_attempt_timeout_unknown_result`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: reopen_read_only_attempt with timeout_unknown_result; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1363 — Deals / reopen_read_only_attempt

- **Trigger:** Actor lost permission/session/membership during action
- **Risk:** Incorrect or duplicated `reopen_read_only_attempt` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reject server-side; refresh permissions and route to safe state. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `deals_reopen_read_only_attempt_permission_changed`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: reopen_read_only_attempt with permission_changed; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1364 — Deals / reopen_read_only_attempt

- **Trigger:** Object changed after screen loaded
- **Risk:** Incorrect or duplicated `reopen_read_only_attempt` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Require version/state check; refresh and explain changed data. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `deals_reopen_read_only_attempt_stale_version`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: reopen_read_only_attempt with stale_version; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1365 — Deals / reopen_read_only_attempt

- **Trigger:** User double taps or job/webhook retries
- **Risk:** Incorrect or duplicated `reopen_read_only_attempt` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Deduplicate by idempotency/source ID; never duplicate money/credits/records. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `deals_reopen_read_only_attempt_duplicate_action`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: reopen_read_only_attempt with duplicate_action; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1366 — Deals / reopen_read_only_attempt

- **Trigger:** External provider/service unavailable
- **Risk:** Incorrect or duplicated `reopen_read_only_attempt` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Show truthful degraded/unavailable state; queue safe retry when appropriate. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `deals_reopen_read_only_attempt_dependency_outage`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: reopen_read_only_attempt with dependency_outage; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1367 — Payments / derive_obligation

- **Trigger:** Network unavailable before request leaves device
- **Risk:** Incorrect or duplicated `derive_obligation` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** No mutation should be claimed; preserve input/state and offer retry. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `payments_derive_obligation_network_unavailable`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: derive_obligation with network_unavailable; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1368 — Payments / derive_obligation

- **Trigger:** Request may have committed but client timed out
- **Risk:** Incorrect or duplicated `derive_obligation` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reconcile authoritative object before retry; use idempotency. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `payments_derive_obligation_timeout_unknown_result`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: derive_obligation with timeout_unknown_result; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1369 — Payments / derive_obligation

- **Trigger:** Actor lost permission/session/membership during action
- **Risk:** Incorrect or duplicated `derive_obligation` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reject server-side; refresh permissions and route to safe state. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `payments_derive_obligation_permission_changed`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: derive_obligation with permission_changed; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1370 — Payments / derive_obligation

- **Trigger:** Object changed after screen loaded
- **Risk:** Incorrect or duplicated `derive_obligation` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Require version/state check; refresh and explain changed data. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `payments_derive_obligation_stale_version`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: derive_obligation with stale_version; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1371 — Payments / derive_obligation

- **Trigger:** User double taps or job/webhook retries
- **Risk:** Incorrect or duplicated `derive_obligation` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Deduplicate by idempotency/source ID; never duplicate money/credits/records. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `payments_derive_obligation_duplicate_action`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: derive_obligation with duplicate_action; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1372 — Payments / derive_obligation

- **Trigger:** External provider/service unavailable
- **Risk:** Incorrect or duplicated `derive_obligation` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Show truthful degraded/unavailable state; queue safe retry when appropriate. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `payments_derive_obligation_dependency_outage`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: derive_obligation with dependency_outage; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1373 — Payments / submit

- **Trigger:** Network unavailable before request leaves device
- **Risk:** Incorrect or duplicated `submit` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** No mutation should be claimed; preserve input/state and offer retry. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `payments_submit_network_unavailable`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: submit with network_unavailable; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1374 — Payments / submit

- **Trigger:** Request may have committed but client timed out
- **Risk:** Incorrect or duplicated `submit` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reconcile authoritative object before retry; use idempotency. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `payments_submit_timeout_unknown_result`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: submit with timeout_unknown_result; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1375 — Payments / submit

- **Trigger:** Actor lost permission/session/membership during action
- **Risk:** Incorrect or duplicated `submit` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reject server-side; refresh permissions and route to safe state. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `payments_submit_permission_changed`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: submit with permission_changed; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1376 — Payments / submit

- **Trigger:** Object changed after screen loaded
- **Risk:** Incorrect or duplicated `submit` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Require version/state check; refresh and explain changed data. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `payments_submit_stale_version`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: submit with stale_version; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1377 — Payments / submit

- **Trigger:** User double taps or job/webhook retries
- **Risk:** Incorrect or duplicated `submit` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Deduplicate by idempotency/source ID; never duplicate money/credits/records. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `payments_submit_duplicate_action`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: submit with duplicate_action; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1378 — Payments / submit

- **Trigger:** External provider/service unavailable
- **Risk:** Incorrect or duplicated `submit` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Show truthful degraded/unavailable state; queue safe retry when appropriate. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `payments_submit_dependency_outage`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: submit with dependency_outage; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1379 — Payments / fund

- **Trigger:** Network unavailable before request leaves device
- **Risk:** Incorrect or duplicated `fund` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** No mutation should be claimed; preserve input/state and offer retry. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `payments_fund_network_unavailable`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: fund with network_unavailable; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1380 — Payments / fund

- **Trigger:** Request may have committed but client timed out
- **Risk:** Incorrect or duplicated `fund` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reconcile authoritative object before retry; use idempotency. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `payments_fund_timeout_unknown_result`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: fund with timeout_unknown_result; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1381 — Payments / fund

- **Trigger:** Actor lost permission/session/membership during action
- **Risk:** Incorrect or duplicated `fund` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reject server-side; refresh permissions and route to safe state. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `payments_fund_permission_changed`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: fund with permission_changed; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1382 — Payments / fund

- **Trigger:** Object changed after screen loaded
- **Risk:** Incorrect or duplicated `fund` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Require version/state check; refresh and explain changed data. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `payments_fund_stale_version`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: fund with stale_version; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1383 — Payments / fund

- **Trigger:** User double taps or job/webhook retries
- **Risk:** Incorrect or duplicated `fund` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Deduplicate by idempotency/source ID; never duplicate money/credits/records. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `payments_fund_duplicate_action`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: fund with duplicate_action; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1384 — Payments / fund

- **Trigger:** External provider/service unavailable
- **Risk:** Incorrect or duplicated `fund` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Show truthful degraded/unavailable state; queue safe retry when appropriate. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `payments_fund_dependency_outage`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: fund with dependency_outage; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1385 — Payments / clear_pending

- **Trigger:** Network unavailable before request leaves device
- **Risk:** Incorrect or duplicated `clear_pending` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** No mutation should be claimed; preserve input/state and offer retry. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `payments_clear_pending_network_unavailable`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: clear_pending with network_unavailable; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1386 — Payments / clear_pending

- **Trigger:** Request may have committed but client timed out
- **Risk:** Incorrect or duplicated `clear_pending` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reconcile authoritative object before retry; use idempotency. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `payments_clear_pending_timeout_unknown_result`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: clear_pending with timeout_unknown_result; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1387 — Payments / clear_pending

- **Trigger:** Actor lost permission/session/membership during action
- **Risk:** Incorrect or duplicated `clear_pending` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reject server-side; refresh permissions and route to safe state. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `payments_clear_pending_permission_changed`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: clear_pending with permission_changed; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1388 — Payments / clear_pending

- **Trigger:** Object changed after screen loaded
- **Risk:** Incorrect or duplicated `clear_pending` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Require version/state check; refresh and explain changed data. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `payments_clear_pending_stale_version`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: clear_pending with stale_version; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1389 — Payments / clear_pending

- **Trigger:** User double taps or job/webhook retries
- **Risk:** Incorrect or duplicated `clear_pending` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Deduplicate by idempotency/source ID; never duplicate money/credits/records. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `payments_clear_pending_duplicate_action`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: clear_pending with duplicate_action; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1390 — Payments / clear_pending

- **Trigger:** External provider/service unavailable
- **Risk:** Incorrect or duplicated `clear_pending` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Show truthful degraded/unavailable state; queue safe retry when appropriate. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `payments_clear_pending_dependency_outage`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: clear_pending with dependency_outage; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1391 — Payments / make_available

- **Trigger:** Network unavailable before request leaves device
- **Risk:** Incorrect or duplicated `make_available` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** No mutation should be claimed; preserve input/state and offer retry. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `payments_make_available_network_unavailable`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: make_available with network_unavailable; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1392 — Payments / make_available

- **Trigger:** Request may have committed but client timed out
- **Risk:** Incorrect or duplicated `make_available` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reconcile authoritative object before retry; use idempotency. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `payments_make_available_timeout_unknown_result`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: make_available with timeout_unknown_result; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1393 — Payments / make_available

- **Trigger:** Actor lost permission/session/membership during action
- **Risk:** Incorrect or duplicated `make_available` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reject server-side; refresh permissions and route to safe state. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `payments_make_available_permission_changed`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: make_available with permission_changed; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1394 — Payments / make_available

- **Trigger:** Object changed after screen loaded
- **Risk:** Incorrect or duplicated `make_available` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Require version/state check; refresh and explain changed data. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `payments_make_available_stale_version`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: make_available with stale_version; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1395 — Payments / make_available

- **Trigger:** User double taps or job/webhook retries
- **Risk:** Incorrect or duplicated `make_available` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Deduplicate by idempotency/source ID; never duplicate money/credits/records. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `payments_make_available_duplicate_action`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: make_available with duplicate_action; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1396 — Payments / make_available

- **Trigger:** External provider/service unavailable
- **Risk:** Incorrect or duplicated `make_available` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Show truthful degraded/unavailable state; queue safe retry when appropriate. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `payments_make_available_dependency_outage`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: make_available with dependency_outage; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1397 — Payments / cancel

- **Trigger:** Network unavailable before request leaves device
- **Risk:** Incorrect or duplicated `cancel` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** No mutation should be claimed; preserve input/state and offer retry. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `payments_cancel_network_unavailable`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: cancel with network_unavailable; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1398 — Payments / cancel

- **Trigger:** Request may have committed but client timed out
- **Risk:** Incorrect or duplicated `cancel` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reconcile authoritative object before retry; use idempotency. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `payments_cancel_timeout_unknown_result`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: cancel with timeout_unknown_result; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1399 — Payments / cancel

- **Trigger:** Actor lost permission/session/membership during action
- **Risk:** Incorrect or duplicated `cancel` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reject server-side; refresh permissions and route to safe state. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `payments_cancel_permission_changed`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: cancel with permission_changed; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1400 — Payments / cancel

- **Trigger:** Object changed after screen loaded
- **Risk:** Incorrect or duplicated `cancel` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Require version/state check; refresh and explain changed data. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `payments_cancel_stale_version`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: cancel with stale_version; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1401 — Payments / cancel

- **Trigger:** User double taps or job/webhook retries
- **Risk:** Incorrect or duplicated `cancel` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Deduplicate by idempotency/source ID; never duplicate money/credits/records. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `payments_cancel_duplicate_action`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: cancel with duplicate_action; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1402 — Payments / cancel

- **Trigger:** External provider/service unavailable
- **Risk:** Incorrect or duplicated `cancel` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Show truthful degraded/unavailable state; queue safe retry when appropriate. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `payments_cancel_dependency_outage`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: cancel with dependency_outage; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1403 — Payments / adjust

- **Trigger:** Network unavailable before request leaves device
- **Risk:** Incorrect or duplicated `adjust` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** No mutation should be claimed; preserve input/state and offer retry. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `payments_adjust_network_unavailable`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: adjust with network_unavailable; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1404 — Payments / adjust

- **Trigger:** Request may have committed but client timed out
- **Risk:** Incorrect or duplicated `adjust` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reconcile authoritative object before retry; use idempotency. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `payments_adjust_timeout_unknown_result`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: adjust with timeout_unknown_result; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1405 — Payments / adjust

- **Trigger:** Actor lost permission/session/membership during action
- **Risk:** Incorrect or duplicated `adjust` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reject server-side; refresh permissions and route to safe state. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `payments_adjust_permission_changed`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: adjust with permission_changed; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1406 — Payments / adjust

- **Trigger:** Object changed after screen loaded
- **Risk:** Incorrect or duplicated `adjust` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Require version/state check; refresh and explain changed data. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `payments_adjust_stale_version`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: adjust with stale_version; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1407 — Payments / adjust

- **Trigger:** User double taps or job/webhook retries
- **Risk:** Incorrect or duplicated `adjust` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Deduplicate by idempotency/source ID; never duplicate money/credits/records. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `payments_adjust_duplicate_action`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: adjust with duplicate_action; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1408 — Payments / adjust

- **Trigger:** External provider/service unavailable
- **Risk:** Incorrect or duplicated `adjust` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Show truthful degraded/unavailable state; queue safe retry when appropriate. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `payments_adjust_dependency_outage`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: adjust with dependency_outage; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1409 — Payments / mark_overdue

- **Trigger:** Network unavailable before request leaves device
- **Risk:** Incorrect or duplicated `mark_overdue` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** No mutation should be claimed; preserve input/state and offer retry. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `payments_mark_overdue_network_unavailable`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: mark_overdue with network_unavailable; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1410 — Payments / mark_overdue

- **Trigger:** Request may have committed but client timed out
- **Risk:** Incorrect or duplicated `mark_overdue` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reconcile authoritative object before retry; use idempotency. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `payments_mark_overdue_timeout_unknown_result`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: mark_overdue with timeout_unknown_result; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1411 — Payments / mark_overdue

- **Trigger:** Actor lost permission/session/membership during action
- **Risk:** Incorrect or duplicated `mark_overdue` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reject server-side; refresh permissions and route to safe state. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `payments_mark_overdue_permission_changed`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: mark_overdue with permission_changed; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1412 — Payments / mark_overdue

- **Trigger:** Object changed after screen loaded
- **Risk:** Incorrect or duplicated `mark_overdue` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Require version/state check; refresh and explain changed data. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `payments_mark_overdue_stale_version`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: mark_overdue with stale_version; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1413 — Payments / mark_overdue

- **Trigger:** User double taps or job/webhook retries
- **Risk:** Incorrect or duplicated `mark_overdue` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Deduplicate by idempotency/source ID; never duplicate money/credits/records. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `payments_mark_overdue_duplicate_action`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: mark_overdue with duplicate_action; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1414 — Payments / mark_overdue

- **Trigger:** External provider/service unavailable
- **Risk:** Incorrect or duplicated `mark_overdue` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Show truthful degraded/unavailable state; queue safe retry when appropriate. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `payments_mark_overdue_dependency_outage`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: mark_overdue with dependency_outage; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1415 — Payments / refund_or_return

- **Trigger:** Network unavailable before request leaves device
- **Risk:** Incorrect or duplicated `refund_or_return` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** No mutation should be claimed; preserve input/state and offer retry. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `payments_refund_or_return_network_unavailable`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: refund_or_return with network_unavailable; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1416 — Payments / refund_or_return

- **Trigger:** Request may have committed but client timed out
- **Risk:** Incorrect or duplicated `refund_or_return` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reconcile authoritative object before retry; use idempotency. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `payments_refund_or_return_timeout_unknown_result`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: refund_or_return with timeout_unknown_result; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1417 — Payments / refund_or_return

- **Trigger:** Actor lost permission/session/membership during action
- **Risk:** Incorrect or duplicated `refund_or_return` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reject server-side; refresh permissions and route to safe state. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `payments_refund_or_return_permission_changed`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: refund_or_return with permission_changed; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1418 — Payments / refund_or_return

- **Trigger:** Object changed after screen loaded
- **Risk:** Incorrect or duplicated `refund_or_return` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Require version/state check; refresh and explain changed data. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `payments_refund_or_return_stale_version`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: refund_or_return with stale_version; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1419 — Payments / refund_or_return

- **Trigger:** User double taps or job/webhook retries
- **Risk:** Incorrect or duplicated `refund_or_return` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Deduplicate by idempotency/source ID; never duplicate money/credits/records. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `payments_refund_or_return_duplicate_action`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: refund_or_return with duplicate_action; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1420 — Payments / refund_or_return

- **Trigger:** External provider/service unavailable
- **Risk:** Incorrect or duplicated `refund_or_return` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Show truthful degraded/unavailable state; queue safe retry when appropriate. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `payments_refund_or_return_dependency_outage`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: refund_or_return with dependency_outage; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1421 — Withdrawals / setup_destination

- **Trigger:** Network unavailable before request leaves device
- **Risk:** Incorrect or duplicated `setup_destination` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** No mutation should be claimed; preserve input/state and offer retry. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `withdrawals_setup_destination_network_unavailable`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: setup_destination with network_unavailable; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1422 — Withdrawals / setup_destination

- **Trigger:** Request may have committed but client timed out
- **Risk:** Incorrect or duplicated `setup_destination` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reconcile authoritative object before retry; use idempotency. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `withdrawals_setup_destination_timeout_unknown_result`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: setup_destination with timeout_unknown_result; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1423 — Withdrawals / setup_destination

- **Trigger:** Actor lost permission/session/membership during action
- **Risk:** Incorrect or duplicated `setup_destination` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reject server-side; refresh permissions and route to safe state. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `withdrawals_setup_destination_permission_changed`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: setup_destination with permission_changed; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1424 — Withdrawals / setup_destination

- **Trigger:** Object changed after screen loaded
- **Risk:** Incorrect or duplicated `setup_destination` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Require version/state check; refresh and explain changed data. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `withdrawals_setup_destination_stale_version`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: setup_destination with stale_version; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1425 — Withdrawals / setup_destination

- **Trigger:** User double taps or job/webhook retries
- **Risk:** Incorrect or duplicated `setup_destination` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Deduplicate by idempotency/source ID; never duplicate money/credits/records. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `withdrawals_setup_destination_duplicate_action`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: setup_destination with duplicate_action; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1426 — Withdrawals / setup_destination

- **Trigger:** External provider/service unavailable
- **Risk:** Incorrect or duplicated `setup_destination` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Show truthful degraded/unavailable state; queue safe retry when appropriate. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `withdrawals_setup_destination_dependency_outage`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: setup_destination with dependency_outage; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1427 — Withdrawals / request

- **Trigger:** Network unavailable before request leaves device
- **Risk:** Incorrect or duplicated `request` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** No mutation should be claimed; preserve input/state and offer retry. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `withdrawals_request_network_unavailable`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: request with network_unavailable; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1428 — Withdrawals / request

- **Trigger:** Request may have committed but client timed out
- **Risk:** Incorrect or duplicated `request` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reconcile authoritative object before retry; use idempotency. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `withdrawals_request_timeout_unknown_result`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: request with timeout_unknown_result; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1429 — Withdrawals / request

- **Trigger:** Actor lost permission/session/membership during action
- **Risk:** Incorrect or duplicated `request` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reject server-side; refresh permissions and route to safe state. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `withdrawals_request_permission_changed`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: request with permission_changed; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1430 — Withdrawals / request

- **Trigger:** Object changed after screen loaded
- **Risk:** Incorrect or duplicated `request` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Require version/state check; refresh and explain changed data. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `withdrawals_request_stale_version`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: request with stale_version; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1431 — Withdrawals / request

- **Trigger:** User double taps or job/webhook retries
- **Risk:** Incorrect or duplicated `request` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Deduplicate by idempotency/source ID; never duplicate money/credits/records. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `withdrawals_request_duplicate_action`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: request with duplicate_action; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1432 — Withdrawals / request

- **Trigger:** External provider/service unavailable
- **Risk:** Incorrect or duplicated `request` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Show truthful degraded/unavailable state; queue safe retry when appropriate. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `withdrawals_request_dependency_outage`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: request with dependency_outage; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1433 — Withdrawals / process

- **Trigger:** Network unavailable before request leaves device
- **Risk:** Incorrect or duplicated `process` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** No mutation should be claimed; preserve input/state and offer retry. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `withdrawals_process_network_unavailable`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: process with network_unavailable; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1434 — Withdrawals / process

- **Trigger:** Request may have committed but client timed out
- **Risk:** Incorrect or duplicated `process` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reconcile authoritative object before retry; use idempotency. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `withdrawals_process_timeout_unknown_result`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: process with timeout_unknown_result; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1435 — Withdrawals / process

- **Trigger:** Actor lost permission/session/membership during action
- **Risk:** Incorrect or duplicated `process` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reject server-side; refresh permissions and route to safe state. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `withdrawals_process_permission_changed`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: process with permission_changed; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1436 — Withdrawals / process

- **Trigger:** Object changed after screen loaded
- **Risk:** Incorrect or duplicated `process` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Require version/state check; refresh and explain changed data. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `withdrawals_process_stale_version`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: process with stale_version; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1437 — Withdrawals / process

- **Trigger:** User double taps or job/webhook retries
- **Risk:** Incorrect or duplicated `process` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Deduplicate by idempotency/source ID; never duplicate money/credits/records. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `withdrawals_process_duplicate_action`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: process with duplicate_action; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1438 — Withdrawals / process

- **Trigger:** External provider/service unavailable
- **Risk:** Incorrect or duplicated `process` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Show truthful degraded/unavailable state; queue safe retry when appropriate. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `withdrawals_process_dependency_outage`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: process with dependency_outage; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1439 — Withdrawals / complete

- **Trigger:** Network unavailable before request leaves device
- **Risk:** Incorrect or duplicated `complete` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** No mutation should be claimed; preserve input/state and offer retry. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `withdrawals_complete_network_unavailable`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: complete with network_unavailable; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1440 — Withdrawals / complete

- **Trigger:** Request may have committed but client timed out
- **Risk:** Incorrect or duplicated `complete` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reconcile authoritative object before retry; use idempotency. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `withdrawals_complete_timeout_unknown_result`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: complete with timeout_unknown_result; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1441 — Withdrawals / complete

- **Trigger:** Actor lost permission/session/membership during action
- **Risk:** Incorrect or duplicated `complete` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reject server-side; refresh permissions and route to safe state. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `withdrawals_complete_permission_changed`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: complete with permission_changed; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1442 — Withdrawals / complete

- **Trigger:** Object changed after screen loaded
- **Risk:** Incorrect or duplicated `complete` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Require version/state check; refresh and explain changed data. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `withdrawals_complete_stale_version`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: complete with stale_version; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1443 — Withdrawals / complete

- **Trigger:** User double taps or job/webhook retries
- **Risk:** Incorrect or duplicated `complete` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Deduplicate by idempotency/source ID; never duplicate money/credits/records. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `withdrawals_complete_duplicate_action`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: complete with duplicate_action; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1444 — Withdrawals / complete

- **Trigger:** External provider/service unavailable
- **Risk:** Incorrect or duplicated `complete` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Show truthful degraded/unavailable state; queue safe retry when appropriate. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `withdrawals_complete_dependency_outage`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: complete with dependency_outage; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1445 — Withdrawals / fail

- **Trigger:** Network unavailable before request leaves device
- **Risk:** Incorrect or duplicated `fail` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** No mutation should be claimed; preserve input/state and offer retry. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `withdrawals_fail_network_unavailable`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: fail with network_unavailable; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1446 — Withdrawals / fail

- **Trigger:** Request may have committed but client timed out
- **Risk:** Incorrect or duplicated `fail` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reconcile authoritative object before retry; use idempotency. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `withdrawals_fail_timeout_unknown_result`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: fail with timeout_unknown_result; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1447 — Withdrawals / fail

- **Trigger:** Actor lost permission/session/membership during action
- **Risk:** Incorrect or duplicated `fail` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reject server-side; refresh permissions and route to safe state. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `withdrawals_fail_permission_changed`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: fail with permission_changed; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1448 — Withdrawals / fail

- **Trigger:** Object changed after screen loaded
- **Risk:** Incorrect or duplicated `fail` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Require version/state check; refresh and explain changed data. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `withdrawals_fail_stale_version`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: fail with stale_version; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1449 — Withdrawals / fail

- **Trigger:** User double taps or job/webhook retries
- **Risk:** Incorrect or duplicated `fail` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Deduplicate by idempotency/source ID; never duplicate money/credits/records. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `withdrawals_fail_duplicate_action`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: fail with duplicate_action; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1450 — Withdrawals / fail

- **Trigger:** External provider/service unavailable
- **Risk:** Incorrect or duplicated `fail` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Show truthful degraded/unavailable state; queue safe retry when appropriate. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `withdrawals_fail_dependency_outage`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: fail with dependency_outage; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1451 — Withdrawals / retry

- **Trigger:** Network unavailable before request leaves device
- **Risk:** Incorrect or duplicated `retry` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** No mutation should be claimed; preserve input/state and offer retry. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `withdrawals_retry_network_unavailable`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: retry with network_unavailable; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1452 — Withdrawals / retry

- **Trigger:** Request may have committed but client timed out
- **Risk:** Incorrect or duplicated `retry` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reconcile authoritative object before retry; use idempotency. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `withdrawals_retry_timeout_unknown_result`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: retry with timeout_unknown_result; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1453 — Withdrawals / retry

- **Trigger:** Actor lost permission/session/membership during action
- **Risk:** Incorrect or duplicated `retry` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reject server-side; refresh permissions and route to safe state. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `withdrawals_retry_permission_changed`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: retry with permission_changed; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1454 — Withdrawals / retry

- **Trigger:** Object changed after screen loaded
- **Risk:** Incorrect or duplicated `retry` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Require version/state check; refresh and explain changed data. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `withdrawals_retry_stale_version`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: retry with stale_version; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1455 — Withdrawals / retry

- **Trigger:** User double taps or job/webhook retries
- **Risk:** Incorrect or duplicated `retry` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Deduplicate by idempotency/source ID; never duplicate money/credits/records. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `withdrawals_retry_duplicate_action`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: retry with duplicate_action; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1456 — Withdrawals / retry

- **Trigger:** External provider/service unavailable
- **Risk:** Incorrect or duplicated `retry` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Show truthful degraded/unavailable state; queue safe retry when appropriate. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `withdrawals_retry_dependency_outage`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: retry with dependency_outage; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1457 — Withdrawals / history

- **Trigger:** Network unavailable before request leaves device
- **Risk:** Incorrect or duplicated `history` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** No mutation should be claimed; preserve input/state and offer retry. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `withdrawals_history_network_unavailable`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: history with network_unavailable; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1458 — Withdrawals / history

- **Trigger:** Request may have committed but client timed out
- **Risk:** Incorrect or duplicated `history` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reconcile authoritative object before retry; use idempotency. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `withdrawals_history_timeout_unknown_result`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: history with timeout_unknown_result; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1459 — Withdrawals / history

- **Trigger:** Actor lost permission/session/membership during action
- **Risk:** Incorrect or duplicated `history` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reject server-side; refresh permissions and route to safe state. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `withdrawals_history_permission_changed`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: history with permission_changed; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1460 — Withdrawals / history

- **Trigger:** Object changed after screen loaded
- **Risk:** Incorrect or duplicated `history` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Require version/state check; refresh and explain changed data. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `withdrawals_history_stale_version`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: history with stale_version; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1461 — Withdrawals / history

- **Trigger:** User double taps or job/webhook retries
- **Risk:** Incorrect or duplicated `history` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Deduplicate by idempotency/source ID; never duplicate money/credits/records. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `withdrawals_history_duplicate_action`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: history with duplicate_action; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1462 — Withdrawals / history

- **Trigger:** External provider/service unavailable
- **Risk:** Incorrect or duplicated `history` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Show truthful degraded/unavailable state; queue safe retry when appropriate. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `withdrawals_history_dependency_outage`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: history with dependency_outage; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1463 — Analytics / authorize

- **Trigger:** Network unavailable before request leaves device
- **Risk:** Incorrect or duplicated `authorize` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** No mutation should be claimed; preserve input/state and offer retry. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `analytics_authorize_network_unavailable`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: authorize with network_unavailable; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1464 — Analytics / authorize

- **Trigger:** Request may have committed but client timed out
- **Risk:** Incorrect or duplicated `authorize` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reconcile authoritative object before retry; use idempotency. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `analytics_authorize_timeout_unknown_result`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: authorize with timeout_unknown_result; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1465 — Analytics / authorize

- **Trigger:** Actor lost permission/session/membership during action
- **Risk:** Incorrect or duplicated `authorize` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reject server-side; refresh permissions and route to safe state. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `analytics_authorize_permission_changed`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: authorize with permission_changed; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1466 — Analytics / authorize

- **Trigger:** Object changed after screen loaded
- **Risk:** Incorrect or duplicated `authorize` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Require version/state check; refresh and explain changed data. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `analytics_authorize_stale_version`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: authorize with stale_version; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1467 — Analytics / authorize

- **Trigger:** User double taps or job/webhook retries
- **Risk:** Incorrect or duplicated `authorize` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Deduplicate by idempotency/source ID; never duplicate money/credits/records. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `analytics_authorize_duplicate_action`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: authorize with duplicate_action; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1468 — Analytics / authorize

- **Trigger:** External provider/service unavailable
- **Risk:** Incorrect or duplicated `authorize` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Show truthful degraded/unavailable state; queue safe retry when appropriate. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `analytics_authorize_dependency_outage`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: authorize with dependency_outage; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1469 — Analytics / initial_sync

- **Trigger:** Network unavailable before request leaves device
- **Risk:** Incorrect or duplicated `initial_sync` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** No mutation should be claimed; preserve input/state and offer retry. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `analytics_initial_sync_network_unavailable`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: initial_sync with network_unavailable; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1470 — Analytics / initial_sync

- **Trigger:** Request may have committed but client timed out
- **Risk:** Incorrect or duplicated `initial_sync` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reconcile authoritative object before retry; use idempotency. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `analytics_initial_sync_timeout_unknown_result`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: initial_sync with timeout_unknown_result; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1471 — Analytics / initial_sync

- **Trigger:** Actor lost permission/session/membership during action
- **Risk:** Incorrect or duplicated `initial_sync` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reject server-side; refresh permissions and route to safe state. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `analytics_initial_sync_permission_changed`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: initial_sync with permission_changed; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1472 — Analytics / initial_sync

- **Trigger:** Object changed after screen loaded
- **Risk:** Incorrect or duplicated `initial_sync` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Require version/state check; refresh and explain changed data. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `analytics_initial_sync_stale_version`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: initial_sync with stale_version; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1473 — Analytics / initial_sync

- **Trigger:** User double taps or job/webhook retries
- **Risk:** Incorrect or duplicated `initial_sync` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Deduplicate by idempotency/source ID; never duplicate money/credits/records. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `analytics_initial_sync_duplicate_action`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: initial_sync with duplicate_action; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1474 — Analytics / initial_sync

- **Trigger:** External provider/service unavailable
- **Risk:** Incorrect or duplicated `initial_sync` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Show truthful degraded/unavailable state; queue safe retry when appropriate. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `analytics_initial_sync_dependency_outage`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: initial_sync with dependency_outage; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1475 — Analytics / scheduled_sync

- **Trigger:** Network unavailable before request leaves device
- **Risk:** Incorrect or duplicated `scheduled_sync` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** No mutation should be claimed; preserve input/state and offer retry. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `analytics_scheduled_sync_network_unavailable`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: scheduled_sync with network_unavailable; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1476 — Analytics / scheduled_sync

- **Trigger:** Request may have committed but client timed out
- **Risk:** Incorrect or duplicated `scheduled_sync` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reconcile authoritative object before retry; use idempotency. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `analytics_scheduled_sync_timeout_unknown_result`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: scheduled_sync with timeout_unknown_result; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1477 — Analytics / scheduled_sync

- **Trigger:** Actor lost permission/session/membership during action
- **Risk:** Incorrect or duplicated `scheduled_sync` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reject server-side; refresh permissions and route to safe state. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `analytics_scheduled_sync_permission_changed`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: scheduled_sync with permission_changed; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1478 — Analytics / scheduled_sync

- **Trigger:** Object changed after screen loaded
- **Risk:** Incorrect or duplicated `scheduled_sync` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Require version/state check; refresh and explain changed data. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `analytics_scheduled_sync_stale_version`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: scheduled_sync with stale_version; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1479 — Analytics / scheduled_sync

- **Trigger:** User double taps or job/webhook retries
- **Risk:** Incorrect or duplicated `scheduled_sync` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Deduplicate by idempotency/source ID; never duplicate money/credits/records. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `analytics_scheduled_sync_duplicate_action`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: scheduled_sync with duplicate_action; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1480 — Analytics / scheduled_sync

- **Trigger:** External provider/service unavailable
- **Risk:** Incorrect or duplicated `scheduled_sync` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Show truthful degraded/unavailable state; queue safe retry when appropriate. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `analytics_scheduled_sync_dependency_outage`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: scheduled_sync with dependency_outage; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1481 — Analytics / manual_refresh

- **Trigger:** Network unavailable before request leaves device
- **Risk:** Incorrect or duplicated `manual_refresh` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** No mutation should be claimed; preserve input/state and offer retry. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `analytics_manual_refresh_network_unavailable`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: manual_refresh with network_unavailable; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1482 — Analytics / manual_refresh

- **Trigger:** Request may have committed but client timed out
- **Risk:** Incorrect or duplicated `manual_refresh` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reconcile authoritative object before retry; use idempotency. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `analytics_manual_refresh_timeout_unknown_result`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: manual_refresh with timeout_unknown_result; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1483 — Analytics / manual_refresh

- **Trigger:** Actor lost permission/session/membership during action
- **Risk:** Incorrect or duplicated `manual_refresh` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reject server-side; refresh permissions and route to safe state. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `analytics_manual_refresh_permission_changed`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: manual_refresh with permission_changed; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1484 — Analytics / manual_refresh

- **Trigger:** Object changed after screen loaded
- **Risk:** Incorrect or duplicated `manual_refresh` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Require version/state check; refresh and explain changed data. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `analytics_manual_refresh_stale_version`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: manual_refresh with stale_version; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1485 — Analytics / manual_refresh

- **Trigger:** User double taps or job/webhook retries
- **Risk:** Incorrect or duplicated `manual_refresh` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Deduplicate by idempotency/source ID; never duplicate money/credits/records. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `analytics_manual_refresh_duplicate_action`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: manual_refresh with duplicate_action; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1486 — Analytics / manual_refresh

- **Trigger:** External provider/service unavailable
- **Risk:** Incorrect or duplicated `manual_refresh` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Show truthful degraded/unavailable state; queue safe retry when appropriate. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `analytics_manual_refresh_dependency_outage`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: manual_refresh with dependency_outage; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1487 — Analytics / disconnect

- **Trigger:** Network unavailable before request leaves device
- **Risk:** Incorrect or duplicated `disconnect` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** No mutation should be claimed; preserve input/state and offer retry. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `analytics_disconnect_network_unavailable`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: disconnect with network_unavailable; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1488 — Analytics / disconnect

- **Trigger:** Request may have committed but client timed out
- **Risk:** Incorrect or duplicated `disconnect` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reconcile authoritative object before retry; use idempotency. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `analytics_disconnect_timeout_unknown_result`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: disconnect with timeout_unknown_result; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1489 — Analytics / disconnect

- **Trigger:** Actor lost permission/session/membership during action
- **Risk:** Incorrect or duplicated `disconnect` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reject server-side; refresh permissions and route to safe state. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `analytics_disconnect_permission_changed`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: disconnect with permission_changed; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1490 — Analytics / disconnect

- **Trigger:** Object changed after screen loaded
- **Risk:** Incorrect or duplicated `disconnect` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Require version/state check; refresh and explain changed data. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `analytics_disconnect_stale_version`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: disconnect with stale_version; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1491 — Analytics / disconnect

- **Trigger:** User double taps or job/webhook retries
- **Risk:** Incorrect or duplicated `disconnect` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Deduplicate by idempotency/source ID; never duplicate money/credits/records. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `analytics_disconnect_duplicate_action`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: disconnect with duplicate_action; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1492 — Analytics / disconnect

- **Trigger:** External provider/service unavailable
- **Risk:** Incorrect or duplicated `disconnect` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Show truthful degraded/unavailable state; queue safe retry when appropriate. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `analytics_disconnect_dependency_outage`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: disconnect with dependency_outage; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1493 — Analytics / reconnect

- **Trigger:** Network unavailable before request leaves device
- **Risk:** Incorrect or duplicated `reconnect` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** No mutation should be claimed; preserve input/state and offer retry. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `analytics_reconnect_network_unavailable`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: reconnect with network_unavailable; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1494 — Analytics / reconnect

- **Trigger:** Request may have committed but client timed out
- **Risk:** Incorrect or duplicated `reconnect` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reconcile authoritative object before retry; use idempotency. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `analytics_reconnect_timeout_unknown_result`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: reconnect with timeout_unknown_result; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1495 — Analytics / reconnect

- **Trigger:** Actor lost permission/session/membership during action
- **Risk:** Incorrect or duplicated `reconnect` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reject server-side; refresh permissions and route to safe state. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `analytics_reconnect_permission_changed`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: reconnect with permission_changed; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1496 — Analytics / reconnect

- **Trigger:** Object changed after screen loaded
- **Risk:** Incorrect or duplicated `reconnect` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Require version/state check; refresh and explain changed data. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `analytics_reconnect_stale_version`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: reconnect with stale_version; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1497 — Analytics / reconnect

- **Trigger:** User double taps or job/webhook retries
- **Risk:** Incorrect or duplicated `reconnect` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Deduplicate by idempotency/source ID; never duplicate money/credits/records. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `analytics_reconnect_duplicate_action`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: reconnect with duplicate_action; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1498 — Analytics / reconnect

- **Trigger:** External provider/service unavailable
- **Risk:** Incorrect or duplicated `reconnect` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Show truthful degraded/unavailable state; queue safe retry when appropriate. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `analytics_reconnect_dependency_outage`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: reconnect with dependency_outage; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1499 — Analytics / reconcile

- **Trigger:** Network unavailable before request leaves device
- **Risk:** Incorrect or duplicated `reconcile` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** No mutation should be claimed; preserve input/state and offer retry. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `analytics_reconcile_network_unavailable`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: reconcile with network_unavailable; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1500 — Analytics / reconcile

- **Trigger:** Request may have committed but client timed out
- **Risk:** Incorrect or duplicated `reconcile` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reconcile authoritative object before retry; use idempotency. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `analytics_reconcile_timeout_unknown_result`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: reconcile with timeout_unknown_result; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1501 — Analytics / reconcile

- **Trigger:** Actor lost permission/session/membership during action
- **Risk:** Incorrect or duplicated `reconcile` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reject server-side; refresh permissions and route to safe state. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `analytics_reconcile_permission_changed`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: reconcile with permission_changed; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1502 — Analytics / reconcile

- **Trigger:** Object changed after screen loaded
- **Risk:** Incorrect or duplicated `reconcile` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Require version/state check; refresh and explain changed data. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `analytics_reconcile_stale_version`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: reconcile with stale_version; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1503 — Analytics / reconcile

- **Trigger:** User double taps or job/webhook retries
- **Risk:** Incorrect or duplicated `reconcile` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Deduplicate by idempotency/source ID; never duplicate money/credits/records. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `analytics_reconcile_duplicate_action`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: reconcile with duplicate_action; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1504 — Analytics / reconcile

- **Trigger:** External provider/service unavailable
- **Risk:** Incorrect or duplicated `reconcile` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Show truthful degraded/unavailable state; queue safe retry when appropriate. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `analytics_reconcile_dependency_outage`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: reconcile with dependency_outage; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1505 — Analytics / permission_change

- **Trigger:** Network unavailable before request leaves device
- **Risk:** Incorrect or duplicated `permission_change` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** No mutation should be claimed; preserve input/state and offer retry. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `analytics_permission_change_network_unavailable`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: permission_change with network_unavailable; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1506 — Analytics / permission_change

- **Trigger:** Request may have committed but client timed out
- **Risk:** Incorrect or duplicated `permission_change` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reconcile authoritative object before retry; use idempotency. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `analytics_permission_change_timeout_unknown_result`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: permission_change with timeout_unknown_result; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1507 — Analytics / permission_change

- **Trigger:** Actor lost permission/session/membership during action
- **Risk:** Incorrect or duplicated `permission_change` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reject server-side; refresh permissions and route to safe state. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `analytics_permission_change_permission_changed`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: permission_change with permission_changed; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1508 — Analytics / permission_change

- **Trigger:** Object changed after screen loaded
- **Risk:** Incorrect or duplicated `permission_change` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Require version/state check; refresh and explain changed data. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `analytics_permission_change_stale_version`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: permission_change with stale_version; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1509 — Analytics / permission_change

- **Trigger:** User double taps or job/webhook retries
- **Risk:** Incorrect or duplicated `permission_change` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Deduplicate by idempotency/source ID; never duplicate money/credits/records. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `analytics_permission_change_duplicate_action`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: permission_change with duplicate_action; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1510 — Analytics / permission_change

- **Trigger:** External provider/service unavailable
- **Risk:** Incorrect or duplicated `permission_change` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Show truthful degraded/unavailable state; queue safe retry when appropriate. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `analytics_permission_change_dependency_outage`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: permission_change with dependency_outage; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1511 — Analytics / provider_outage

- **Trigger:** Network unavailable before request leaves device
- **Risk:** Incorrect or duplicated `provider_outage` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** No mutation should be claimed; preserve input/state and offer retry. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `analytics_provider_outage_network_unavailable`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: provider_outage with network_unavailable; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1512 — Analytics / provider_outage

- **Trigger:** Request may have committed but client timed out
- **Risk:** Incorrect or duplicated `provider_outage` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reconcile authoritative object before retry; use idempotency. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `analytics_provider_outage_timeout_unknown_result`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: provider_outage with timeout_unknown_result; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1513 — Analytics / provider_outage

- **Trigger:** Actor lost permission/session/membership during action
- **Risk:** Incorrect or duplicated `provider_outage` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reject server-side; refresh permissions and route to safe state. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `analytics_provider_outage_permission_changed`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: provider_outage with permission_changed; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1514 — Analytics / provider_outage

- **Trigger:** Object changed after screen loaded
- **Risk:** Incorrect or duplicated `provider_outage` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Require version/state check; refresh and explain changed data. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `analytics_provider_outage_stale_version`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: provider_outage with stale_version; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1515 — Analytics / provider_outage

- **Trigger:** User double taps or job/webhook retries
- **Risk:** Incorrect or duplicated `provider_outage` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Deduplicate by idempotency/source ID; never duplicate money/credits/records. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `analytics_provider_outage_duplicate_action`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: provider_outage with duplicate_action; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1516 — Analytics / provider_outage

- **Trigger:** External provider/service unavailable
- **Risk:** Incorrect or duplicated `provider_outage` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Show truthful degraded/unavailable state; queue safe retry when appropriate. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `analytics_provider_outage_dependency_outage`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: provider_outage with dependency_outage; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1517 — Messaging / load_thread

- **Trigger:** Network unavailable before request leaves device
- **Risk:** Incorrect or duplicated `load_thread` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** No mutation should be claimed; preserve input/state and offer retry. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `messaging_load_thread_network_unavailable`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: load_thread with network_unavailable; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1518 — Messaging / load_thread

- **Trigger:** Request may have committed but client timed out
- **Risk:** Incorrect or duplicated `load_thread` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reconcile authoritative object before retry; use idempotency. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `messaging_load_thread_timeout_unknown_result`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: load_thread with timeout_unknown_result; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1519 — Messaging / load_thread

- **Trigger:** Actor lost permission/session/membership during action
- **Risk:** Incorrect or duplicated `load_thread` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reject server-side; refresh permissions and route to safe state. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `messaging_load_thread_permission_changed`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: load_thread with permission_changed; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1520 — Messaging / load_thread

- **Trigger:** Object changed after screen loaded
- **Risk:** Incorrect or duplicated `load_thread` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Require version/state check; refresh and explain changed data. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `messaging_load_thread_stale_version`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: load_thread with stale_version; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1521 — Messaging / load_thread

- **Trigger:** User double taps or job/webhook retries
- **Risk:** Incorrect or duplicated `load_thread` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Deduplicate by idempotency/source ID; never duplicate money/credits/records. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `messaging_load_thread_duplicate_action`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: load_thread with duplicate_action; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1522 — Messaging / load_thread

- **Trigger:** External provider/service unavailable
- **Risk:** Incorrect or duplicated `load_thread` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Show truthful degraded/unavailable state; queue safe retry when appropriate. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `messaging_load_thread_dependency_outage`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: load_thread with dependency_outage; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1523 — Messaging / send

- **Trigger:** Network unavailable before request leaves device
- **Risk:** Incorrect or duplicated `send` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** No mutation should be claimed; preserve input/state and offer retry. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `messaging_send_network_unavailable`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: send with network_unavailable; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1524 — Messaging / send

- **Trigger:** Request may have committed but client timed out
- **Risk:** Incorrect or duplicated `send` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reconcile authoritative object before retry; use idempotency. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `messaging_send_timeout_unknown_result`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: send with timeout_unknown_result; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1525 — Messaging / send

- **Trigger:** Actor lost permission/session/membership during action
- **Risk:** Incorrect or duplicated `send` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reject server-side; refresh permissions and route to safe state. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `messaging_send_permission_changed`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: send with permission_changed; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1526 — Messaging / send

- **Trigger:** Object changed after screen loaded
- **Risk:** Incorrect or duplicated `send` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Require version/state check; refresh and explain changed data. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `messaging_send_stale_version`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: send with stale_version; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1527 — Messaging / send

- **Trigger:** User double taps or job/webhook retries
- **Risk:** Incorrect or duplicated `send` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Deduplicate by idempotency/source ID; never duplicate money/credits/records. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `messaging_send_duplicate_action`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: send with duplicate_action; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1528 — Messaging / send

- **Trigger:** External provider/service unavailable
- **Risk:** Incorrect or duplicated `send` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Show truthful degraded/unavailable state; queue safe retry when appropriate. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `messaging_send_dependency_outage`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: send with dependency_outage; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1529 — Messaging / retry_send

- **Trigger:** Network unavailable before request leaves device
- **Risk:** Incorrect or duplicated `retry_send` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** No mutation should be claimed; preserve input/state and offer retry. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `messaging_retry_send_network_unavailable`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: retry_send with network_unavailable; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1530 — Messaging / retry_send

- **Trigger:** Request may have committed but client timed out
- **Risk:** Incorrect or duplicated `retry_send` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reconcile authoritative object before retry; use idempotency. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `messaging_retry_send_timeout_unknown_result`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: retry_send with timeout_unknown_result; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1531 — Messaging / retry_send

- **Trigger:** Actor lost permission/session/membership during action
- **Risk:** Incorrect or duplicated `retry_send` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reject server-side; refresh permissions and route to safe state. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `messaging_retry_send_permission_changed`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: retry_send with permission_changed; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1532 — Messaging / retry_send

- **Trigger:** Object changed after screen loaded
- **Risk:** Incorrect or duplicated `retry_send` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Require version/state check; refresh and explain changed data. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `messaging_retry_send_stale_version`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: retry_send with stale_version; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1533 — Messaging / retry_send

- **Trigger:** User double taps or job/webhook retries
- **Risk:** Incorrect or duplicated `retry_send` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Deduplicate by idempotency/source ID; never duplicate money/credits/records. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `messaging_retry_send_duplicate_action`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: retry_send with duplicate_action; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1534 — Messaging / retry_send

- **Trigger:** External provider/service unavailable
- **Risk:** Incorrect or duplicated `retry_send` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Show truthful degraded/unavailable state; queue safe retry when appropriate. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `messaging_retry_send_dependency_outage`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: retry_send with dependency_outage; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1535 — Messaging / read_receipt

- **Trigger:** Network unavailable before request leaves device
- **Risk:** Incorrect or duplicated `read_receipt` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** No mutation should be claimed; preserve input/state and offer retry. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `messaging_read_receipt_network_unavailable`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: read_receipt with network_unavailable; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1536 — Messaging / read_receipt

- **Trigger:** Request may have committed but client timed out
- **Risk:** Incorrect or duplicated `read_receipt` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reconcile authoritative object before retry; use idempotency. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `messaging_read_receipt_timeout_unknown_result`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: read_receipt with timeout_unknown_result; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1537 — Messaging / read_receipt

- **Trigger:** Actor lost permission/session/membership during action
- **Risk:** Incorrect or duplicated `read_receipt` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reject server-side; refresh permissions and route to safe state. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `messaging_read_receipt_permission_changed`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: read_receipt with permission_changed; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1538 — Messaging / read_receipt

- **Trigger:** Object changed after screen loaded
- **Risk:** Incorrect or duplicated `read_receipt` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Require version/state check; refresh and explain changed data. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `messaging_read_receipt_stale_version`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: read_receipt with stale_version; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1539 — Messaging / read_receipt

- **Trigger:** User double taps or job/webhook retries
- **Risk:** Incorrect or duplicated `read_receipt` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Deduplicate by idempotency/source ID; never duplicate money/credits/records. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `messaging_read_receipt_duplicate_action`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: read_receipt with duplicate_action; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1540 — Messaging / read_receipt

- **Trigger:** External provider/service unavailable
- **Risk:** Incorrect or duplicated `read_receipt` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Show truthful degraded/unavailable state; queue safe retry when appropriate. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `messaging_read_receipt_dependency_outage`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: read_receipt with dependency_outage; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1541 — Messaging / attachment_or_link

- **Trigger:** Network unavailable before request leaves device
- **Risk:** Incorrect or duplicated `attachment_or_link` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** No mutation should be claimed; preserve input/state and offer retry. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `messaging_attachment_or_link_network_unavailable`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: attachment_or_link with network_unavailable; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1542 — Messaging / attachment_or_link

- **Trigger:** Request may have committed but client timed out
- **Risk:** Incorrect or duplicated `attachment_or_link` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reconcile authoritative object before retry; use idempotency. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `messaging_attachment_or_link_timeout_unknown_result`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: attachment_or_link with timeout_unknown_result; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1543 — Messaging / attachment_or_link

- **Trigger:** Actor lost permission/session/membership during action
- **Risk:** Incorrect or duplicated `attachment_or_link` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reject server-side; refresh permissions and route to safe state. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `messaging_attachment_or_link_permission_changed`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: attachment_or_link with permission_changed; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1544 — Messaging / attachment_or_link

- **Trigger:** Object changed after screen loaded
- **Risk:** Incorrect or duplicated `attachment_or_link` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Require version/state check; refresh and explain changed data. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `messaging_attachment_or_link_stale_version`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: attachment_or_link with stale_version; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1545 — Messaging / attachment_or_link

- **Trigger:** User double taps or job/webhook retries
- **Risk:** Incorrect or duplicated `attachment_or_link` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Deduplicate by idempotency/source ID; never duplicate money/credits/records. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `messaging_attachment_or_link_duplicate_action`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: attachment_or_link with duplicate_action; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1546 — Messaging / attachment_or_link

- **Trigger:** External provider/service unavailable
- **Risk:** Incorrect or duplicated `attachment_or_link` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Show truthful degraded/unavailable state; queue safe retry when appropriate. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `messaging_attachment_or_link_dependency_outage`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: attachment_or_link with dependency_outage; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1547 — Messaging / mute

- **Trigger:** Network unavailable before request leaves device
- **Risk:** Incorrect or duplicated `mute` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** No mutation should be claimed; preserve input/state and offer retry. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `messaging_mute_network_unavailable`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: mute with network_unavailable; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1548 — Messaging / mute

- **Trigger:** Request may have committed but client timed out
- **Risk:** Incorrect or duplicated `mute` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reconcile authoritative object before retry; use idempotency. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `messaging_mute_timeout_unknown_result`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: mute with timeout_unknown_result; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1549 — Messaging / mute

- **Trigger:** Actor lost permission/session/membership during action
- **Risk:** Incorrect or duplicated `mute` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reject server-side; refresh permissions and route to safe state. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `messaging_mute_permission_changed`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: mute with permission_changed; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1550 — Messaging / mute

- **Trigger:** Object changed after screen loaded
- **Risk:** Incorrect or duplicated `mute` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Require version/state check; refresh and explain changed data. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `messaging_mute_stale_version`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: mute with stale_version; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1551 — Messaging / mute

- **Trigger:** User double taps or job/webhook retries
- **Risk:** Incorrect or duplicated `mute` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Deduplicate by idempotency/source ID; never duplicate money/credits/records. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `messaging_mute_duplicate_action`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: mute with duplicate_action; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1552 — Messaging / mute

- **Trigger:** External provider/service unavailable
- **Risk:** Incorrect or duplicated `mute` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Show truthful degraded/unavailable state; queue safe retry when appropriate. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `messaging_mute_dependency_outage`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: mute with dependency_outage; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1553 — Messaging / block

- **Trigger:** Network unavailable before request leaves device
- **Risk:** Incorrect or duplicated `block` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** No mutation should be claimed; preserve input/state and offer retry. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `messaging_block_network_unavailable`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: block with network_unavailable; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1554 — Messaging / block

- **Trigger:** Request may have committed but client timed out
- **Risk:** Incorrect or duplicated `block` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reconcile authoritative object before retry; use idempotency. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `messaging_block_timeout_unknown_result`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: block with timeout_unknown_result; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1555 — Messaging / block

- **Trigger:** Actor lost permission/session/membership during action
- **Risk:** Incorrect or duplicated `block` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reject server-side; refresh permissions and route to safe state. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `messaging_block_permission_changed`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: block with permission_changed; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1556 — Messaging / block

- **Trigger:** Object changed after screen loaded
- **Risk:** Incorrect or duplicated `block` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Require version/state check; refresh and explain changed data. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `messaging_block_stale_version`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: block with stale_version; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1557 — Messaging / block

- **Trigger:** User double taps or job/webhook retries
- **Risk:** Incorrect or duplicated `block` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Deduplicate by idempotency/source ID; never duplicate money/credits/records. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `messaging_block_duplicate_action`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: block with duplicate_action; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1558 — Messaging / block

- **Trigger:** External provider/service unavailable
- **Risk:** Incorrect or duplicated `block` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Show truthful degraded/unavailable state; queue safe retry when appropriate. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `messaging_block_dependency_outage`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: block with dependency_outage; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1559 — Messaging / archive_campaign

- **Trigger:** Network unavailable before request leaves device
- **Risk:** Incorrect or duplicated `archive_campaign` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** No mutation should be claimed; preserve input/state and offer retry. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `messaging_archive_campaign_network_unavailable`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: archive_campaign with network_unavailable; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1560 — Messaging / archive_campaign

- **Trigger:** Request may have committed but client timed out
- **Risk:** Incorrect or duplicated `archive_campaign` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reconcile authoritative object before retry; use idempotency. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `messaging_archive_campaign_timeout_unknown_result`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: archive_campaign with timeout_unknown_result; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1561 — Messaging / archive_campaign

- **Trigger:** Actor lost permission/session/membership during action
- **Risk:** Incorrect or duplicated `archive_campaign` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reject server-side; refresh permissions and route to safe state. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `messaging_archive_campaign_permission_changed`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: archive_campaign with permission_changed; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1562 — Messaging / archive_campaign

- **Trigger:** Object changed after screen loaded
- **Risk:** Incorrect or duplicated `archive_campaign` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Require version/state check; refresh and explain changed data. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `messaging_archive_campaign_stale_version`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: archive_campaign with stale_version; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1563 — Messaging / archive_campaign

- **Trigger:** User double taps or job/webhook retries
- **Risk:** Incorrect or duplicated `archive_campaign` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Deduplicate by idempotency/source ID; never duplicate money/credits/records. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `messaging_archive_campaign_duplicate_action`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: archive_campaign with duplicate_action; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1564 — Messaging / archive_campaign

- **Trigger:** External provider/service unavailable
- **Risk:** Incorrect or duplicated `archive_campaign` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Show truthful degraded/unavailable state; queue safe retry when appropriate. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `messaging_archive_campaign_dependency_outage`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: archive_campaign with dependency_outage; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1565 — Notifications / create

- **Trigger:** Network unavailable before request leaves device
- **Risk:** Incorrect or duplicated `create` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** No mutation should be claimed; preserve input/state and offer retry. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `notifications_create_network_unavailable`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: create with network_unavailable; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1566 — Notifications / create

- **Trigger:** Request may have committed but client timed out
- **Risk:** Incorrect or duplicated `create` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reconcile authoritative object before retry; use idempotency. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `notifications_create_timeout_unknown_result`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: create with timeout_unknown_result; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1567 — Notifications / create

- **Trigger:** Actor lost permission/session/membership during action
- **Risk:** Incorrect or duplicated `create` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reject server-side; refresh permissions and route to safe state. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `notifications_create_permission_changed`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: create with permission_changed; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1568 — Notifications / create

- **Trigger:** Object changed after screen loaded
- **Risk:** Incorrect or duplicated `create` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Require version/state check; refresh and explain changed data. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `notifications_create_stale_version`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: create with stale_version; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1569 — Notifications / create

- **Trigger:** User double taps or job/webhook retries
- **Risk:** Incorrect or duplicated `create` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Deduplicate by idempotency/source ID; never duplicate money/credits/records. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `notifications_create_duplicate_action`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: create with duplicate_action; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1570 — Notifications / create

- **Trigger:** External provider/service unavailable
- **Risk:** Incorrect or duplicated `create` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Show truthful degraded/unavailable state; queue safe retry when appropriate. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `notifications_create_dependency_outage`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: create with dependency_outage; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1571 — Notifications / push

- **Trigger:** Network unavailable before request leaves device
- **Risk:** Incorrect or duplicated `push` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** No mutation should be claimed; preserve input/state and offer retry. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `notifications_push_network_unavailable`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: push with network_unavailable; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1572 — Notifications / push

- **Trigger:** Request may have committed but client timed out
- **Risk:** Incorrect or duplicated `push` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reconcile authoritative object before retry; use idempotency. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `notifications_push_timeout_unknown_result`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: push with timeout_unknown_result; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1573 — Notifications / push

- **Trigger:** Actor lost permission/session/membership during action
- **Risk:** Incorrect or duplicated `push` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reject server-side; refresh permissions and route to safe state. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `notifications_push_permission_changed`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: push with permission_changed; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1574 — Notifications / push

- **Trigger:** Object changed after screen loaded
- **Risk:** Incorrect or duplicated `push` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Require version/state check; refresh and explain changed data. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `notifications_push_stale_version`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: push with stale_version; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1575 — Notifications / push

- **Trigger:** User double taps or job/webhook retries
- **Risk:** Incorrect or duplicated `push` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Deduplicate by idempotency/source ID; never duplicate money/credits/records. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `notifications_push_duplicate_action`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: push with duplicate_action; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1576 — Notifications / push

- **Trigger:** External provider/service unavailable
- **Risk:** Incorrect or duplicated `push` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Show truthful degraded/unavailable state; queue safe retry when appropriate. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `notifications_push_dependency_outage`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: push with dependency_outage; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1577 — Notifications / email

- **Trigger:** Network unavailable before request leaves device
- **Risk:** Incorrect or duplicated `email` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** No mutation should be claimed; preserve input/state and offer retry. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `notifications_email_network_unavailable`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: email with network_unavailable; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1578 — Notifications / email

- **Trigger:** Request may have committed but client timed out
- **Risk:** Incorrect or duplicated `email` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reconcile authoritative object before retry; use idempotency. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `notifications_email_timeout_unknown_result`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: email with timeout_unknown_result; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1579 — Notifications / email

- **Trigger:** Actor lost permission/session/membership during action
- **Risk:** Incorrect or duplicated `email` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reject server-side; refresh permissions and route to safe state. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `notifications_email_permission_changed`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: email with permission_changed; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1580 — Notifications / email

- **Trigger:** Object changed after screen loaded
- **Risk:** Incorrect or duplicated `email` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Require version/state check; refresh and explain changed data. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `notifications_email_stale_version`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: email with stale_version; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1581 — Notifications / email

- **Trigger:** User double taps or job/webhook retries
- **Risk:** Incorrect or duplicated `email` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Deduplicate by idempotency/source ID; never duplicate money/credits/records. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `notifications_email_duplicate_action`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: email with duplicate_action; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1582 — Notifications / email

- **Trigger:** External provider/service unavailable
- **Risk:** Incorrect or duplicated `email` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Show truthful degraded/unavailable state; queue safe retry when appropriate. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `notifications_email_dependency_outage`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: email with dependency_outage; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1583 — Notifications / mark_read

- **Trigger:** Network unavailable before request leaves device
- **Risk:** Incorrect or duplicated `mark_read` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** No mutation should be claimed; preserve input/state and offer retry. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `notifications_mark_read_network_unavailable`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: mark_read with network_unavailable; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1584 — Notifications / mark_read

- **Trigger:** Request may have committed but client timed out
- **Risk:** Incorrect or duplicated `mark_read` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reconcile authoritative object before retry; use idempotency. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `notifications_mark_read_timeout_unknown_result`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: mark_read with timeout_unknown_result; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1585 — Notifications / mark_read

- **Trigger:** Actor lost permission/session/membership during action
- **Risk:** Incorrect or duplicated `mark_read` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reject server-side; refresh permissions and route to safe state. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `notifications_mark_read_permission_changed`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: mark_read with permission_changed; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1586 — Notifications / mark_read

- **Trigger:** Object changed after screen loaded
- **Risk:** Incorrect or duplicated `mark_read` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Require version/state check; refresh and explain changed data. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `notifications_mark_read_stale_version`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: mark_read with stale_version; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1587 — Notifications / mark_read

- **Trigger:** User double taps or job/webhook retries
- **Risk:** Incorrect or duplicated `mark_read` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Deduplicate by idempotency/source ID; never duplicate money/credits/records. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `notifications_mark_read_duplicate_action`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: mark_read with duplicate_action; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1588 — Notifications / mark_read

- **Trigger:** External provider/service unavailable
- **Risk:** Incorrect or duplicated `mark_read` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Show truthful degraded/unavailable state; queue safe retry when appropriate. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `notifications_mark_read_dependency_outage`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: mark_read with dependency_outage; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1589 — Notifications / badge_reconcile

- **Trigger:** Network unavailable before request leaves device
- **Risk:** Incorrect or duplicated `badge_reconcile` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** No mutation should be claimed; preserve input/state and offer retry. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `notifications_badge_reconcile_network_unavailable`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: badge_reconcile with network_unavailable; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1590 — Notifications / badge_reconcile

- **Trigger:** Request may have committed but client timed out
- **Risk:** Incorrect or duplicated `badge_reconcile` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reconcile authoritative object before retry; use idempotency. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `notifications_badge_reconcile_timeout_unknown_result`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: badge_reconcile with timeout_unknown_result; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1591 — Notifications / badge_reconcile

- **Trigger:** Actor lost permission/session/membership during action
- **Risk:** Incorrect or duplicated `badge_reconcile` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reject server-side; refresh permissions and route to safe state. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `notifications_badge_reconcile_permission_changed`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: badge_reconcile with permission_changed; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1592 — Notifications / badge_reconcile

- **Trigger:** Object changed after screen loaded
- **Risk:** Incorrect or duplicated `badge_reconcile` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Require version/state check; refresh and explain changed data. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `notifications_badge_reconcile_stale_version`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: badge_reconcile with stale_version; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1593 — Notifications / badge_reconcile

- **Trigger:** User double taps or job/webhook retries
- **Risk:** Incorrect or duplicated `badge_reconcile` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Deduplicate by idempotency/source ID; never duplicate money/credits/records. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `notifications_badge_reconcile_duplicate_action`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: badge_reconcile with duplicate_action; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1594 — Notifications / badge_reconcile

- **Trigger:** External provider/service unavailable
- **Risk:** Incorrect or duplicated `badge_reconcile` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Show truthful degraded/unavailable state; queue safe retry when appropriate. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `notifications_badge_reconcile_dependency_outage`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: badge_reconcile with dependency_outage; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1595 — Notifications / deep_link

- **Trigger:** Network unavailable before request leaves device
- **Risk:** Incorrect or duplicated `deep_link` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** No mutation should be claimed; preserve input/state and offer retry. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `notifications_deep_link_network_unavailable`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: deep_link with network_unavailable; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1596 — Notifications / deep_link

- **Trigger:** Request may have committed but client timed out
- **Risk:** Incorrect or duplicated `deep_link` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reconcile authoritative object before retry; use idempotency. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `notifications_deep_link_timeout_unknown_result`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: deep_link with timeout_unknown_result; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1597 — Notifications / deep_link

- **Trigger:** Actor lost permission/session/membership during action
- **Risk:** Incorrect or duplicated `deep_link` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reject server-side; refresh permissions and route to safe state. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `notifications_deep_link_permission_changed`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: deep_link with permission_changed; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1598 — Notifications / deep_link

- **Trigger:** Object changed after screen loaded
- **Risk:** Incorrect or duplicated `deep_link` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Require version/state check; refresh and explain changed data. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `notifications_deep_link_stale_version`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: deep_link with stale_version; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1599 — Notifications / deep_link

- **Trigger:** User double taps or job/webhook retries
- **Risk:** Incorrect or duplicated `deep_link` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Deduplicate by idempotency/source ID; never duplicate money/credits/records. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `notifications_deep_link_duplicate_action`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: deep_link with duplicate_action; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1600 — Notifications / deep_link

- **Trigger:** External provider/service unavailable
- **Risk:** Incorrect or duplicated `deep_link` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Show truthful degraded/unavailable state; queue safe retry when appropriate. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `notifications_deep_link_dependency_outage`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: deep_link with dependency_outage; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1601 — Notifications / preference_change

- **Trigger:** Network unavailable before request leaves device
- **Risk:** Incorrect or duplicated `preference_change` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** No mutation should be claimed; preserve input/state and offer retry. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `notifications_preference_change_network_unavailable`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: preference_change with network_unavailable; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1602 — Notifications / preference_change

- **Trigger:** Request may have committed but client timed out
- **Risk:** Incorrect or duplicated `preference_change` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reconcile authoritative object before retry; use idempotency. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `notifications_preference_change_timeout_unknown_result`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: preference_change with timeout_unknown_result; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1603 — Notifications / preference_change

- **Trigger:** Actor lost permission/session/membership during action
- **Risk:** Incorrect or duplicated `preference_change` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reject server-side; refresh permissions and route to safe state. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `notifications_preference_change_permission_changed`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: preference_change with permission_changed; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1604 — Notifications / preference_change

- **Trigger:** Object changed after screen loaded
- **Risk:** Incorrect or duplicated `preference_change` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Require version/state check; refresh and explain changed data. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `notifications_preference_change_stale_version`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: preference_change with stale_version; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1605 — Notifications / preference_change

- **Trigger:** User double taps or job/webhook retries
- **Risk:** Incorrect or duplicated `preference_change` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Deduplicate by idempotency/source ID; never duplicate money/credits/records. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `notifications_preference_change_duplicate_action`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: preference_change with duplicate_action; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1606 — Notifications / preference_change

- **Trigger:** External provider/service unavailable
- **Risk:** Incorrect or duplicated `preference_change` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Show truthful degraded/unavailable state; queue safe retry when appropriate. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `notifications_preference_change_dependency_outage`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: preference_change with dependency_outage; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1607 — Friends / search

- **Trigger:** Network unavailable before request leaves device
- **Risk:** Incorrect or duplicated `search` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** No mutation should be claimed; preserve input/state and offer retry. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `friends_search_network_unavailable`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: search with network_unavailable; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1608 — Friends / search

- **Trigger:** Request may have committed but client timed out
- **Risk:** Incorrect or duplicated `search` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reconcile authoritative object before retry; use idempotency. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `friends_search_timeout_unknown_result`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: search with timeout_unknown_result; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1609 — Friends / search

- **Trigger:** Actor lost permission/session/membership during action
- **Risk:** Incorrect or duplicated `search` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reject server-side; refresh permissions and route to safe state. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `friends_search_permission_changed`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: search with permission_changed; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1610 — Friends / search

- **Trigger:** Object changed after screen loaded
- **Risk:** Incorrect or duplicated `search` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Require version/state check; refresh and explain changed data. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `friends_search_stale_version`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: search with stale_version; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1611 — Friends / search

- **Trigger:** User double taps or job/webhook retries
- **Risk:** Incorrect or duplicated `search` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Deduplicate by idempotency/source ID; never duplicate money/credits/records. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `friends_search_duplicate_action`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: search with duplicate_action; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1612 — Friends / search

- **Trigger:** External provider/service unavailable
- **Risk:** Incorrect or duplicated `search` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Show truthful degraded/unavailable state; queue safe retry when appropriate. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `friends_search_dependency_outage`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: search with dependency_outage; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1613 — Friends / request

- **Trigger:** Network unavailable before request leaves device
- **Risk:** Incorrect or duplicated `request` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** No mutation should be claimed; preserve input/state and offer retry. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `friends_request_network_unavailable`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: request with network_unavailable; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1614 — Friends / request

- **Trigger:** Request may have committed but client timed out
- **Risk:** Incorrect or duplicated `request` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reconcile authoritative object before retry; use idempotency. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `friends_request_timeout_unknown_result`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: request with timeout_unknown_result; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1615 — Friends / request

- **Trigger:** Actor lost permission/session/membership during action
- **Risk:** Incorrect or duplicated `request` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reject server-side; refresh permissions and route to safe state. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `friends_request_permission_changed`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: request with permission_changed; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1616 — Friends / request

- **Trigger:** Object changed after screen loaded
- **Risk:** Incorrect or duplicated `request` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Require version/state check; refresh and explain changed data. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `friends_request_stale_version`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: request with stale_version; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1617 — Friends / request

- **Trigger:** User double taps or job/webhook retries
- **Risk:** Incorrect or duplicated `request` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Deduplicate by idempotency/source ID; never duplicate money/credits/records. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `friends_request_duplicate_action`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: request with duplicate_action; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1618 — Friends / request

- **Trigger:** External provider/service unavailable
- **Risk:** Incorrect or duplicated `request` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Show truthful degraded/unavailable state; queue safe retry when appropriate. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `friends_request_dependency_outage`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: request with dependency_outage; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1619 — Friends / accept

- **Trigger:** Network unavailable before request leaves device
- **Risk:** Incorrect or duplicated `accept` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** No mutation should be claimed; preserve input/state and offer retry. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `friends_accept_network_unavailable`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: accept with network_unavailable; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1620 — Friends / accept

- **Trigger:** Request may have committed but client timed out
- **Risk:** Incorrect or duplicated `accept` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reconcile authoritative object before retry; use idempotency. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `friends_accept_timeout_unknown_result`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: accept with timeout_unknown_result; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1621 — Friends / accept

- **Trigger:** Actor lost permission/session/membership during action
- **Risk:** Incorrect or duplicated `accept` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reject server-side; refresh permissions and route to safe state. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `friends_accept_permission_changed`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: accept with permission_changed; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1622 — Friends / accept

- **Trigger:** Object changed after screen loaded
- **Risk:** Incorrect or duplicated `accept` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Require version/state check; refresh and explain changed data. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `friends_accept_stale_version`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: accept with stale_version; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1623 — Friends / accept

- **Trigger:** User double taps or job/webhook retries
- **Risk:** Incorrect or duplicated `accept` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Deduplicate by idempotency/source ID; never duplicate money/credits/records. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `friends_accept_duplicate_action`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: accept with duplicate_action; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1624 — Friends / accept

- **Trigger:** External provider/service unavailable
- **Risk:** Incorrect or duplicated `accept` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Show truthful degraded/unavailable state; queue safe retry when appropriate. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `friends_accept_dependency_outage`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: accept with dependency_outage; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1625 — Friends / decline

- **Trigger:** Network unavailable before request leaves device
- **Risk:** Incorrect or duplicated `decline` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** No mutation should be claimed; preserve input/state and offer retry. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `friends_decline_network_unavailable`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: decline with network_unavailable; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1626 — Friends / decline

- **Trigger:** Request may have committed but client timed out
- **Risk:** Incorrect or duplicated `decline` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reconcile authoritative object before retry; use idempotency. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `friends_decline_timeout_unknown_result`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: decline with timeout_unknown_result; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1627 — Friends / decline

- **Trigger:** Actor lost permission/session/membership during action
- **Risk:** Incorrect or duplicated `decline` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reject server-side; refresh permissions and route to safe state. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `friends_decline_permission_changed`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: decline with permission_changed; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1628 — Friends / decline

- **Trigger:** Object changed after screen loaded
- **Risk:** Incorrect or duplicated `decline` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Require version/state check; refresh and explain changed data. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `friends_decline_stale_version`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: decline with stale_version; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1629 — Friends / decline

- **Trigger:** User double taps or job/webhook retries
- **Risk:** Incorrect or duplicated `decline` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Deduplicate by idempotency/source ID; never duplicate money/credits/records. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `friends_decline_duplicate_action`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: decline with duplicate_action; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1630 — Friends / decline

- **Trigger:** External provider/service unavailable
- **Risk:** Incorrect or duplicated `decline` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Show truthful degraded/unavailable state; queue safe retry when appropriate. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `friends_decline_dependency_outage`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: decline with dependency_outage; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1631 — Friends / cancel

- **Trigger:** Network unavailable before request leaves device
- **Risk:** Incorrect or duplicated `cancel` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** No mutation should be claimed; preserve input/state and offer retry. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `friends_cancel_network_unavailable`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: cancel with network_unavailable; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1632 — Friends / cancel

- **Trigger:** Request may have committed but client timed out
- **Risk:** Incorrect or duplicated `cancel` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reconcile authoritative object before retry; use idempotency. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `friends_cancel_timeout_unknown_result`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: cancel with timeout_unknown_result; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1633 — Friends / cancel

- **Trigger:** Actor lost permission/session/membership during action
- **Risk:** Incorrect or duplicated `cancel` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reject server-side; refresh permissions and route to safe state. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `friends_cancel_permission_changed`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: cancel with permission_changed; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1634 — Friends / cancel

- **Trigger:** Object changed after screen loaded
- **Risk:** Incorrect or duplicated `cancel` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Require version/state check; refresh and explain changed data. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `friends_cancel_stale_version`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: cancel with stale_version; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1635 — Friends / cancel

- **Trigger:** User double taps or job/webhook retries
- **Risk:** Incorrect or duplicated `cancel` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Deduplicate by idempotency/source ID; never duplicate money/credits/records. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `friends_cancel_duplicate_action`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: cancel with duplicate_action; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1636 — Friends / cancel

- **Trigger:** External provider/service unavailable
- **Risk:** Incorrect or duplicated `cancel` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Show truthful degraded/unavailable state; queue safe retry when appropriate. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `friends_cancel_dependency_outage`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: cancel with dependency_outage; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1637 — Friends / remove

- **Trigger:** Network unavailable before request leaves device
- **Risk:** Incorrect or duplicated `remove` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** No mutation should be claimed; preserve input/state and offer retry. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `friends_remove_network_unavailable`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: remove with network_unavailable; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1638 — Friends / remove

- **Trigger:** Request may have committed but client timed out
- **Risk:** Incorrect or duplicated `remove` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reconcile authoritative object before retry; use idempotency. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `friends_remove_timeout_unknown_result`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: remove with timeout_unknown_result; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1639 — Friends / remove

- **Trigger:** Actor lost permission/session/membership during action
- **Risk:** Incorrect or duplicated `remove` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reject server-side; refresh permissions and route to safe state. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `friends_remove_permission_changed`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: remove with permission_changed; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1640 — Friends / remove

- **Trigger:** Object changed after screen loaded
- **Risk:** Incorrect or duplicated `remove` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Require version/state check; refresh and explain changed data. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `friends_remove_stale_version`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: remove with stale_version; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1641 — Friends / remove

- **Trigger:** User double taps or job/webhook retries
- **Risk:** Incorrect or duplicated `remove` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Deduplicate by idempotency/source ID; never duplicate money/credits/records. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `friends_remove_duplicate_action`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: remove with duplicate_action; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1642 — Friends / remove

- **Trigger:** External provider/service unavailable
- **Risk:** Incorrect or duplicated `remove` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Show truthful degraded/unavailable state; queue safe retry when appropriate. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `friends_remove_dependency_outage`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: remove with dependency_outage; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1643 — Friends / block

- **Trigger:** Network unavailable before request leaves device
- **Risk:** Incorrect or duplicated `block` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** No mutation should be claimed; preserve input/state and offer retry. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `friends_block_network_unavailable`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: block with network_unavailable; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1644 — Friends / block

- **Trigger:** Request may have committed but client timed out
- **Risk:** Incorrect or duplicated `block` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reconcile authoritative object before retry; use idempotency. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `friends_block_timeout_unknown_result`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: block with timeout_unknown_result; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1645 — Friends / block

- **Trigger:** Actor lost permission/session/membership during action
- **Risk:** Incorrect or duplicated `block` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reject server-side; refresh permissions and route to safe state. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `friends_block_permission_changed`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: block with permission_changed; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1646 — Friends / block

- **Trigger:** Object changed after screen loaded
- **Risk:** Incorrect or duplicated `block` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Require version/state check; refresh and explain changed data. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `friends_block_stale_version`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: block with stale_version; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1647 — Friends / block

- **Trigger:** User double taps or job/webhook retries
- **Risk:** Incorrect or duplicated `block` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Deduplicate by idempotency/source ID; never duplicate money/credits/records. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `friends_block_duplicate_action`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: block with duplicate_action; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1648 — Friends / block

- **Trigger:** External provider/service unavailable
- **Risk:** Incorrect or duplicated `block` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Show truthful degraded/unavailable state; queue safe retry when appropriate. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `friends_block_dependency_outage`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: block with dependency_outage; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1649 — Friends / share_analytics

- **Trigger:** Network unavailable before request leaves device
- **Risk:** Incorrect or duplicated `share_analytics` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** No mutation should be claimed; preserve input/state and offer retry. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `friends_share_analytics_network_unavailable`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: share_analytics with network_unavailable; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1650 — Friends / share_analytics

- **Trigger:** Request may have committed but client timed out
- **Risk:** Incorrect or duplicated `share_analytics` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reconcile authoritative object before retry; use idempotency. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `friends_share_analytics_timeout_unknown_result`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: share_analytics with timeout_unknown_result; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1651 — Friends / share_analytics

- **Trigger:** Actor lost permission/session/membership during action
- **Risk:** Incorrect or duplicated `share_analytics` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reject server-side; refresh permissions and route to safe state. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `friends_share_analytics_permission_changed`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: share_analytics with permission_changed; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1652 — Friends / share_analytics

- **Trigger:** Object changed after screen loaded
- **Risk:** Incorrect or duplicated `share_analytics` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Require version/state check; refresh and explain changed data. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `friends_share_analytics_stale_version`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: share_analytics with stale_version; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1653 — Friends / share_analytics

- **Trigger:** User double taps or job/webhook retries
- **Risk:** Incorrect or duplicated `share_analytics` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Deduplicate by idempotency/source ID; never duplicate money/credits/records. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `friends_share_analytics_duplicate_action`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: share_analytics with duplicate_action; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1654 — Friends / share_analytics

- **Trigger:** External provider/service unavailable
- **Risk:** Incorrect or duplicated `share_analytics` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Show truthful degraded/unavailable state; queue safe retry when appropriate. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `friends_share_analytics_dependency_outage`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: share_analytics with dependency_outage; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1655 — Circles / directory

- **Trigger:** Network unavailable before request leaves device
- **Risk:** Incorrect or duplicated `directory` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** No mutation should be claimed; preserve input/state and offer retry. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `circles_directory_network_unavailable`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: directory with network_unavailable; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1656 — Circles / directory

- **Trigger:** Request may have committed but client timed out
- **Risk:** Incorrect or duplicated `directory` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reconcile authoritative object before retry; use idempotency. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `circles_directory_timeout_unknown_result`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: directory with timeout_unknown_result; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1657 — Circles / directory

- **Trigger:** Actor lost permission/session/membership during action
- **Risk:** Incorrect or duplicated `directory` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reject server-side; refresh permissions and route to safe state. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `circles_directory_permission_changed`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: directory with permission_changed; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1658 — Circles / directory

- **Trigger:** Object changed after screen loaded
- **Risk:** Incorrect or duplicated `directory` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Require version/state check; refresh and explain changed data. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `circles_directory_stale_version`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: directory with stale_version; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1659 — Circles / directory

- **Trigger:** User double taps or job/webhook retries
- **Risk:** Incorrect or duplicated `directory` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Deduplicate by idempotency/source ID; never duplicate money/credits/records. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `circles_directory_duplicate_action`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: directory with duplicate_action; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1660 — Circles / directory

- **Trigger:** External provider/service unavailable
- **Risk:** Incorrect or duplicated `directory` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Show truthful degraded/unavailable state; queue safe retry when appropriate. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `circles_directory_dependency_outage`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: directory with dependency_outage; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1661 — Circles / create

- **Trigger:** Network unavailable before request leaves device
- **Risk:** Incorrect or duplicated `create` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** No mutation should be claimed; preserve input/state and offer retry. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `circles_create_network_unavailable`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: create with network_unavailable; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1662 — Circles / create

- **Trigger:** Request may have committed but client timed out
- **Risk:** Incorrect or duplicated `create` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reconcile authoritative object before retry; use idempotency. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `circles_create_timeout_unknown_result`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: create with timeout_unknown_result; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1663 — Circles / create

- **Trigger:** Actor lost permission/session/membership during action
- **Risk:** Incorrect or duplicated `create` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reject server-side; refresh permissions and route to safe state. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `circles_create_permission_changed`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: create with permission_changed; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1664 — Circles / create

- **Trigger:** Object changed after screen loaded
- **Risk:** Incorrect or duplicated `create` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Require version/state check; refresh and explain changed data. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `circles_create_stale_version`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: create with stale_version; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1665 — Circles / create

- **Trigger:** User double taps or job/webhook retries
- **Risk:** Incorrect or duplicated `create` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Deduplicate by idempotency/source ID; never duplicate money/credits/records. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `circles_create_duplicate_action`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: create with duplicate_action; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1666 — Circles / create

- **Trigger:** External provider/service unavailable
- **Risk:** Incorrect or duplicated `create` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Show truthful degraded/unavailable state; queue safe retry when appropriate. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `circles_create_dependency_outage`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: create with dependency_outage; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1667 — Circles / invite

- **Trigger:** Network unavailable before request leaves device
- **Risk:** Incorrect or duplicated `invite` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** No mutation should be claimed; preserve input/state and offer retry. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `circles_invite_network_unavailable`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: invite with network_unavailable; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1668 — Circles / invite

- **Trigger:** Request may have committed but client timed out
- **Risk:** Incorrect or duplicated `invite` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reconcile authoritative object before retry; use idempotency. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `circles_invite_timeout_unknown_result`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: invite with timeout_unknown_result; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1669 — Circles / invite

- **Trigger:** Actor lost permission/session/membership during action
- **Risk:** Incorrect or duplicated `invite` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reject server-side; refresh permissions and route to safe state. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `circles_invite_permission_changed`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: invite with permission_changed; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1670 — Circles / invite

- **Trigger:** Object changed after screen loaded
- **Risk:** Incorrect or duplicated `invite` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Require version/state check; refresh and explain changed data. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `circles_invite_stale_version`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: invite with stale_version; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1671 — Circles / invite

- **Trigger:** User double taps or job/webhook retries
- **Risk:** Incorrect or duplicated `invite` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Deduplicate by idempotency/source ID; never duplicate money/credits/records. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `circles_invite_duplicate_action`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: invite with duplicate_action; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1672 — Circles / invite

- **Trigger:** External provider/service unavailable
- **Risk:** Incorrect or duplicated `invite` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Show truthful degraded/unavailable state; queue safe retry when appropriate. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `circles_invite_dependency_outage`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: invite with dependency_outage; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1673 — Circles / join

- **Trigger:** Network unavailable before request leaves device
- **Risk:** Incorrect or duplicated `join` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** No mutation should be claimed; preserve input/state and offer retry. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `circles_join_network_unavailable`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: join with network_unavailable; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1674 — Circles / join

- **Trigger:** Request may have committed but client timed out
- **Risk:** Incorrect or duplicated `join` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reconcile authoritative object before retry; use idempotency. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `circles_join_timeout_unknown_result`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: join with timeout_unknown_result; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1675 — Circles / join

- **Trigger:** Actor lost permission/session/membership during action
- **Risk:** Incorrect or duplicated `join` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reject server-side; refresh permissions and route to safe state. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `circles_join_permission_changed`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: join with permission_changed; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1676 — Circles / join

- **Trigger:** Object changed after screen loaded
- **Risk:** Incorrect or duplicated `join` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Require version/state check; refresh and explain changed data. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `circles_join_stale_version`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: join with stale_version; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1677 — Circles / join

- **Trigger:** User double taps or job/webhook retries
- **Risk:** Incorrect or duplicated `join` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Deduplicate by idempotency/source ID; never duplicate money/credits/records. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `circles_join_duplicate_action`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: join with duplicate_action; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1678 — Circles / join

- **Trigger:** External provider/service unavailable
- **Risk:** Incorrect or duplicated `join` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Show truthful degraded/unavailable state; queue safe retry when appropriate. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `circles_join_dependency_outage`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: join with dependency_outage; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1679 — Circles / leave

- **Trigger:** Network unavailable before request leaves device
- **Risk:** Incorrect or duplicated `leave` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** No mutation should be claimed; preserve input/state and offer retry. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `circles_leave_network_unavailable`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: leave with network_unavailable; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1680 — Circles / leave

- **Trigger:** Request may have committed but client timed out
- **Risk:** Incorrect or duplicated `leave` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reconcile authoritative object before retry; use idempotency. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `circles_leave_timeout_unknown_result`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: leave with timeout_unknown_result; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1681 — Circles / leave

- **Trigger:** Actor lost permission/session/membership during action
- **Risk:** Incorrect or duplicated `leave` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reject server-side; refresh permissions and route to safe state. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `circles_leave_permission_changed`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: leave with permission_changed; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1682 — Circles / leave

- **Trigger:** Object changed after screen loaded
- **Risk:** Incorrect or duplicated `leave` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Require version/state check; refresh and explain changed data. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `circles_leave_stale_version`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: leave with stale_version; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1683 — Circles / leave

- **Trigger:** User double taps or job/webhook retries
- **Risk:** Incorrect or duplicated `leave` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Deduplicate by idempotency/source ID; never duplicate money/credits/records. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `circles_leave_duplicate_action`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: leave with duplicate_action; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1684 — Circles / leave

- **Trigger:** External provider/service unavailable
- **Risk:** Incorrect or duplicated `leave` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Show truthful degraded/unavailable state; queue safe retry when appropriate. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `circles_leave_dependency_outage`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: leave with dependency_outage; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1685 — Circles / post

- **Trigger:** Network unavailable before request leaves device
- **Risk:** Incorrect or duplicated `post` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** No mutation should be claimed; preserve input/state and offer retry. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `circles_post_network_unavailable`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: post with network_unavailable; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1686 — Circles / post

- **Trigger:** Request may have committed but client timed out
- **Risk:** Incorrect or duplicated `post` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reconcile authoritative object before retry; use idempotency. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `circles_post_timeout_unknown_result`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: post with timeout_unknown_result; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1687 — Circles / post

- **Trigger:** Actor lost permission/session/membership during action
- **Risk:** Incorrect or duplicated `post` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reject server-side; refresh permissions and route to safe state. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `circles_post_permission_changed`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: post with permission_changed; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1688 — Circles / post

- **Trigger:** Object changed after screen loaded
- **Risk:** Incorrect or duplicated `post` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Require version/state check; refresh and explain changed data. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `circles_post_stale_version`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: post with stale_version; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1689 — Circles / post

- **Trigger:** User double taps or job/webhook retries
- **Risk:** Incorrect or duplicated `post` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Deduplicate by idempotency/source ID; never duplicate money/credits/records. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `circles_post_duplicate_action`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: post with duplicate_action; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1690 — Circles / post

- **Trigger:** External provider/service unavailable
- **Risk:** Incorrect or duplicated `post` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Show truthful degraded/unavailable state; queue safe retry when appropriate. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `circles_post_dependency_outage`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: post with dependency_outage; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1691 — Circles / announce

- **Trigger:** Network unavailable before request leaves device
- **Risk:** Incorrect or duplicated `announce` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** No mutation should be claimed; preserve input/state and offer retry. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `circles_announce_network_unavailable`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: announce with network_unavailable; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1692 — Circles / announce

- **Trigger:** Request may have committed but client timed out
- **Risk:** Incorrect or duplicated `announce` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reconcile authoritative object before retry; use idempotency. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `circles_announce_timeout_unknown_result`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: announce with timeout_unknown_result; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1693 — Circles / announce

- **Trigger:** Actor lost permission/session/membership during action
- **Risk:** Incorrect or duplicated `announce` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reject server-side; refresh permissions and route to safe state. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `circles_announce_permission_changed`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: announce with permission_changed; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1694 — Circles / announce

- **Trigger:** Object changed after screen loaded
- **Risk:** Incorrect or duplicated `announce` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Require version/state check; refresh and explain changed data. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `circles_announce_stale_version`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: announce with stale_version; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1695 — Circles / announce

- **Trigger:** User double taps or job/webhook retries
- **Risk:** Incorrect or duplicated `announce` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Deduplicate by idempotency/source ID; never duplicate money/credits/records. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `circles_announce_duplicate_action`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: announce with duplicate_action; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1696 — Circles / announce

- **Trigger:** External provider/service unavailable
- **Risk:** Incorrect or duplicated `announce` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Show truthful degraded/unavailable state; queue safe retry when appropriate. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `circles_announce_dependency_outage`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: announce with dependency_outage; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1697 — Circles / channel_change

- **Trigger:** Network unavailable before request leaves device
- **Risk:** Incorrect or duplicated `channel_change` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** No mutation should be claimed; preserve input/state and offer retry. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `circles_channel_change_network_unavailable`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: channel_change with network_unavailable; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1698 — Circles / channel_change

- **Trigger:** Request may have committed but client timed out
- **Risk:** Incorrect or duplicated `channel_change` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reconcile authoritative object before retry; use idempotency. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `circles_channel_change_timeout_unknown_result`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: channel_change with timeout_unknown_result; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1699 — Circles / channel_change

- **Trigger:** Actor lost permission/session/membership during action
- **Risk:** Incorrect or duplicated `channel_change` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reject server-side; refresh permissions and route to safe state. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `circles_channel_change_permission_changed`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: channel_change with permission_changed; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1700 — Circles / channel_change

- **Trigger:** Object changed after screen loaded
- **Risk:** Incorrect or duplicated `channel_change` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Require version/state check; refresh and explain changed data. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `circles_channel_change_stale_version`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: channel_change with stale_version; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1701 — Circles / channel_change

- **Trigger:** User double taps or job/webhook retries
- **Risk:** Incorrect or duplicated `channel_change` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Deduplicate by idempotency/source ID; never duplicate money/credits/records. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `circles_channel_change_duplicate_action`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: channel_change with duplicate_action; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1702 — Circles / channel_change

- **Trigger:** External provider/service unavailable
- **Risk:** Incorrect or duplicated `channel_change` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Show truthful degraded/unavailable state; queue safe retry when appropriate. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `circles_channel_change_dependency_outage`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: channel_change with dependency_outage; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1703 — Circles / moderate

- **Trigger:** Network unavailable before request leaves device
- **Risk:** Incorrect or duplicated `moderate` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** No mutation should be claimed; preserve input/state and offer retry. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `circles_moderate_network_unavailable`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: moderate with network_unavailable; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1704 — Circles / moderate

- **Trigger:** Request may have committed but client timed out
- **Risk:** Incorrect or duplicated `moderate` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reconcile authoritative object before retry; use idempotency. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `circles_moderate_timeout_unknown_result`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: moderate with timeout_unknown_result; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1705 — Circles / moderate

- **Trigger:** Actor lost permission/session/membership during action
- **Risk:** Incorrect or duplicated `moderate` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reject server-side; refresh permissions and route to safe state. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `circles_moderate_permission_changed`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: moderate with permission_changed; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1706 — Circles / moderate

- **Trigger:** Object changed after screen loaded
- **Risk:** Incorrect or duplicated `moderate` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Require version/state check; refresh and explain changed data. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `circles_moderate_stale_version`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: moderate with stale_version; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1707 — Circles / moderate

- **Trigger:** User double taps or job/webhook retries
- **Risk:** Incorrect or duplicated `moderate` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Deduplicate by idempotency/source ID; never duplicate money/credits/records. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `circles_moderate_duplicate_action`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: moderate with duplicate_action; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1708 — Circles / moderate

- **Trigger:** External provider/service unavailable
- **Risk:** Incorrect or duplicated `moderate` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Show truthful degraded/unavailable state; queue safe retry when appropriate. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `circles_moderate_dependency_outage`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: moderate with dependency_outage; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1709 — Quests / assign

- **Trigger:** Network unavailable before request leaves device
- **Risk:** Incorrect or duplicated `assign` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** No mutation should be claimed; preserve input/state and offer retry. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `quests_assign_network_unavailable`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: assign with network_unavailable; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1710 — Quests / assign

- **Trigger:** Request may have committed but client timed out
- **Risk:** Incorrect or duplicated `assign` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reconcile authoritative object before retry; use idempotency. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `quests_assign_timeout_unknown_result`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: assign with timeout_unknown_result; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1711 — Quests / assign

- **Trigger:** Actor lost permission/session/membership during action
- **Risk:** Incorrect or duplicated `assign` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reject server-side; refresh permissions and route to safe state. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `quests_assign_permission_changed`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: assign with permission_changed; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1712 — Quests / assign

- **Trigger:** Object changed after screen loaded
- **Risk:** Incorrect or duplicated `assign` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Require version/state check; refresh and explain changed data. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `quests_assign_stale_version`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: assign with stale_version; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1713 — Quests / assign

- **Trigger:** User double taps or job/webhook retries
- **Risk:** Incorrect or duplicated `assign` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Deduplicate by idempotency/source ID; never duplicate money/credits/records. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `quests_assign_duplicate_action`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: assign with duplicate_action; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1714 — Quests / assign

- **Trigger:** External provider/service unavailable
- **Risk:** Incorrect or duplicated `assign` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Show truthful degraded/unavailable state; queue safe retry when appropriate. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `quests_assign_dependency_outage`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: assign with dependency_outage; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1715 — Quests / load

- **Trigger:** Network unavailable before request leaves device
- **Risk:** Incorrect or duplicated `load` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** No mutation should be claimed; preserve input/state and offer retry. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `quests_load_network_unavailable`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: load with network_unavailable; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1716 — Quests / load

- **Trigger:** Request may have committed but client timed out
- **Risk:** Incorrect or duplicated `load` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reconcile authoritative object before retry; use idempotency. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `quests_load_timeout_unknown_result`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: load with timeout_unknown_result; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1717 — Quests / load

- **Trigger:** Actor lost permission/session/membership during action
- **Risk:** Incorrect or duplicated `load` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reject server-side; refresh permissions and route to safe state. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `quests_load_permission_changed`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: load with permission_changed; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1718 — Quests / load

- **Trigger:** Object changed after screen loaded
- **Risk:** Incorrect or duplicated `load` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Require version/state check; refresh and explain changed data. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `quests_load_stale_version`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: load with stale_version; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1719 — Quests / load

- **Trigger:** User double taps or job/webhook retries
- **Risk:** Incorrect or duplicated `load` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Deduplicate by idempotency/source ID; never duplicate money/credits/records. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `quests_load_duplicate_action`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: load with duplicate_action; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1720 — Quests / load

- **Trigger:** External provider/service unavailable
- **Risk:** Incorrect or duplicated `load` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Show truthful degraded/unavailable state; queue safe retry when appropriate. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `quests_load_dependency_outage`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: load with dependency_outage; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1721 — Quests / record_progress

- **Trigger:** Network unavailable before request leaves device
- **Risk:** Incorrect or duplicated `record_progress` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** No mutation should be claimed; preserve input/state and offer retry. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `quests_record_progress_network_unavailable`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: record_progress with network_unavailable; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1722 — Quests / record_progress

- **Trigger:** Request may have committed but client timed out
- **Risk:** Incorrect or duplicated `record_progress` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reconcile authoritative object before retry; use idempotency. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `quests_record_progress_timeout_unknown_result`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: record_progress with timeout_unknown_result; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1723 — Quests / record_progress

- **Trigger:** Actor lost permission/session/membership during action
- **Risk:** Incorrect or duplicated `record_progress` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reject server-side; refresh permissions and route to safe state. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `quests_record_progress_permission_changed`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: record_progress with permission_changed; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1724 — Quests / record_progress

- **Trigger:** Object changed after screen loaded
- **Risk:** Incorrect or duplicated `record_progress` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Require version/state check; refresh and explain changed data. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `quests_record_progress_stale_version`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: record_progress with stale_version; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1725 — Quests / record_progress

- **Trigger:** User double taps or job/webhook retries
- **Risk:** Incorrect or duplicated `record_progress` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Deduplicate by idempotency/source ID; never duplicate money/credits/records. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `quests_record_progress_duplicate_action`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: record_progress with duplicate_action; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1726 — Quests / record_progress

- **Trigger:** External provider/service unavailable
- **Risk:** Incorrect or duplicated `record_progress` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Show truthful degraded/unavailable state; queue safe retry when appropriate. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `quests_record_progress_dependency_outage`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: record_progress with dependency_outage; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1727 — Quests / complete

- **Trigger:** Network unavailable before request leaves device
- **Risk:** Incorrect or duplicated `complete` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** No mutation should be claimed; preserve input/state and offer retry. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `quests_complete_network_unavailable`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: complete with network_unavailable; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1728 — Quests / complete

- **Trigger:** Request may have committed but client timed out
- **Risk:** Incorrect or duplicated `complete` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reconcile authoritative object before retry; use idempotency. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `quests_complete_timeout_unknown_result`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: complete with timeout_unknown_result; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1729 — Quests / complete

- **Trigger:** Actor lost permission/session/membership during action
- **Risk:** Incorrect or duplicated `complete` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reject server-side; refresh permissions and route to safe state. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `quests_complete_permission_changed`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: complete with permission_changed; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1730 — Quests / complete

- **Trigger:** Object changed after screen loaded
- **Risk:** Incorrect or duplicated `complete` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Require version/state check; refresh and explain changed data. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `quests_complete_stale_version`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: complete with stale_version; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1731 — Quests / complete

- **Trigger:** User double taps or job/webhook retries
- **Risk:** Incorrect or duplicated `complete` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Deduplicate by idempotency/source ID; never duplicate money/credits/records. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `quests_complete_duplicate_action`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: complete with duplicate_action; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1732 — Quests / complete

- **Trigger:** External provider/service unavailable
- **Risk:** Incorrect or duplicated `complete` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Show truthful degraded/unavailable state; queue safe retry when appropriate. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `quests_complete_dependency_outage`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: complete with dependency_outage; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1733 — Quests / award_credit

- **Trigger:** Network unavailable before request leaves device
- **Risk:** Incorrect or duplicated `award_credit` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** No mutation should be claimed; preserve input/state and offer retry. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `quests_award_credit_network_unavailable`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: award_credit with network_unavailable; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1734 — Quests / award_credit

- **Trigger:** Request may have committed but client timed out
- **Risk:** Incorrect or duplicated `award_credit` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reconcile authoritative object before retry; use idempotency. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `quests_award_credit_timeout_unknown_result`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: award_credit with timeout_unknown_result; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1735 — Quests / award_credit

- **Trigger:** Actor lost permission/session/membership during action
- **Risk:** Incorrect or duplicated `award_credit` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reject server-side; refresh permissions and route to safe state. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `quests_award_credit_permission_changed`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: award_credit with permission_changed; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1736 — Quests / award_credit

- **Trigger:** Object changed after screen loaded
- **Risk:** Incorrect or duplicated `award_credit` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Require version/state check; refresh and explain changed data. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `quests_award_credit_stale_version`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: award_credit with stale_version; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1737 — Quests / award_credit

- **Trigger:** User double taps or job/webhook retries
- **Risk:** Incorrect or duplicated `award_credit` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Deduplicate by idempotency/source ID; never duplicate money/credits/records. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `quests_award_credit_duplicate_action`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: award_credit with duplicate_action; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1738 — Quests / award_credit

- **Trigger:** External provider/service unavailable
- **Risk:** Incorrect or duplicated `award_credit` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Show truthful degraded/unavailable state; queue safe retry when appropriate. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `quests_award_credit_dependency_outage`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: award_credit with dependency_outage; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1739 — Quests / midnight_reset

- **Trigger:** Network unavailable before request leaves device
- **Risk:** Incorrect or duplicated `midnight_reset` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** No mutation should be claimed; preserve input/state and offer retry. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `quests_midnight_reset_network_unavailable`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: midnight_reset with network_unavailable; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1740 — Quests / midnight_reset

- **Trigger:** Request may have committed but client timed out
- **Risk:** Incorrect or duplicated `midnight_reset` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reconcile authoritative object before retry; use idempotency. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `quests_midnight_reset_timeout_unknown_result`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: midnight_reset with timeout_unknown_result; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1741 — Quests / midnight_reset

- **Trigger:** Actor lost permission/session/membership during action
- **Risk:** Incorrect or duplicated `midnight_reset` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reject server-side; refresh permissions and route to safe state. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `quests_midnight_reset_permission_changed`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: midnight_reset with permission_changed; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1742 — Quests / midnight_reset

- **Trigger:** Object changed after screen loaded
- **Risk:** Incorrect or duplicated `midnight_reset` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Require version/state check; refresh and explain changed data. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `quests_midnight_reset_stale_version`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: midnight_reset with stale_version; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1743 — Quests / midnight_reset

- **Trigger:** User double taps or job/webhook retries
- **Risk:** Incorrect or duplicated `midnight_reset` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Deduplicate by idempotency/source ID; never duplicate money/credits/records. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `quests_midnight_reset_duplicate_action`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: midnight_reset with duplicate_action; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1744 — Quests / midnight_reset

- **Trigger:** External provider/service unavailable
- **Risk:** Incorrect or duplicated `midnight_reset` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Show truthful degraded/unavailable state; queue safe retry when appropriate. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `quests_midnight_reset_dependency_outage`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: midnight_reset with dependency_outage; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1745 — Quests / timezone_change

- **Trigger:** Network unavailable before request leaves device
- **Risk:** Incorrect or duplicated `timezone_change` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** No mutation should be claimed; preserve input/state and offer retry. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `quests_timezone_change_network_unavailable`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: timezone_change with network_unavailable; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1746 — Quests / timezone_change

- **Trigger:** Request may have committed but client timed out
- **Risk:** Incorrect or duplicated `timezone_change` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reconcile authoritative object before retry; use idempotency. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `quests_timezone_change_timeout_unknown_result`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: timezone_change with timeout_unknown_result; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1747 — Quests / timezone_change

- **Trigger:** Actor lost permission/session/membership during action
- **Risk:** Incorrect or duplicated `timezone_change` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reject server-side; refresh permissions and route to safe state. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `quests_timezone_change_permission_changed`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: timezone_change with permission_changed; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1748 — Quests / timezone_change

- **Trigger:** Object changed after screen loaded
- **Risk:** Incorrect or duplicated `timezone_change` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Require version/state check; refresh and explain changed data. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `quests_timezone_change_stale_version`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: timezone_change with stale_version; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1749 — Quests / timezone_change

- **Trigger:** User double taps or job/webhook retries
- **Risk:** Incorrect or duplicated `timezone_change` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Deduplicate by idempotency/source ID; never duplicate money/credits/records. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `quests_timezone_change_duplicate_action`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: timezone_change with duplicate_action; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1750 — Quests / timezone_change

- **Trigger:** External provider/service unavailable
- **Risk:** Incorrect or duplicated `timezone_change` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Show truthful degraded/unavailable state; queue safe retry when appropriate. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `quests_timezone_change_dependency_outage`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: timezone_change with dependency_outage; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1751 — Support / contact

- **Trigger:** Network unavailable before request leaves device
- **Risk:** Incorrect or duplicated `contact` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** No mutation should be claimed; preserve input/state and offer retry. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `support_contact_network_unavailable`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: contact with network_unavailable; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1752 — Support / contact

- **Trigger:** Request may have committed but client timed out
- **Risk:** Incorrect or duplicated `contact` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reconcile authoritative object before retry; use idempotency. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `support_contact_timeout_unknown_result`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: contact with timeout_unknown_result; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1753 — Support / contact

- **Trigger:** Actor lost permission/session/membership during action
- **Risk:** Incorrect or duplicated `contact` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reject server-side; refresh permissions and route to safe state. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `support_contact_permission_changed`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: contact with permission_changed; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1754 — Support / contact

- **Trigger:** Object changed after screen loaded
- **Risk:** Incorrect or duplicated `contact` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Require version/state check; refresh and explain changed data. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `support_contact_stale_version`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: contact with stale_version; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1755 — Support / contact

- **Trigger:** User double taps or job/webhook retries
- **Risk:** Incorrect or duplicated `contact` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Deduplicate by idempotency/source ID; never duplicate money/credits/records. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `support_contact_duplicate_action`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: contact with duplicate_action; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1756 — Support / contact

- **Trigger:** External provider/service unavailable
- **Risk:** Incorrect or duplicated `contact` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Show truthful degraded/unavailable state; queue safe retry when appropriate. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `support_contact_dependency_outage`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: contact with dependency_outage; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1757 — Support / bug_report

- **Trigger:** Network unavailable before request leaves device
- **Risk:** Incorrect or duplicated `bug_report` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** No mutation should be claimed; preserve input/state and offer retry. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `support_bug_report_network_unavailable`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: bug_report with network_unavailable; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1758 — Support / bug_report

- **Trigger:** Request may have committed but client timed out
- **Risk:** Incorrect or duplicated `bug_report` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reconcile authoritative object before retry; use idempotency. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `support_bug_report_timeout_unknown_result`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: bug_report with timeout_unknown_result; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1759 — Support / bug_report

- **Trigger:** Actor lost permission/session/membership during action
- **Risk:** Incorrect or duplicated `bug_report` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reject server-side; refresh permissions and route to safe state. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `support_bug_report_permission_changed`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: bug_report with permission_changed; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1760 — Support / bug_report

- **Trigger:** Object changed after screen loaded
- **Risk:** Incorrect or duplicated `bug_report` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Require version/state check; refresh and explain changed data. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `support_bug_report_stale_version`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: bug_report with stale_version; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1761 — Support / bug_report

- **Trigger:** User double taps or job/webhook retries
- **Risk:** Incorrect or duplicated `bug_report` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Deduplicate by idempotency/source ID; never duplicate money/credits/records. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `support_bug_report_duplicate_action`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: bug_report with duplicate_action; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1762 — Support / bug_report

- **Trigger:** External provider/service unavailable
- **Risk:** Incorrect or duplicated `bug_report` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Show truthful degraded/unavailable state; queue safe retry when appropriate. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `support_bug_report_dependency_outage`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: bug_report with dependency_outage; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1763 — Support / report_content

- **Trigger:** Network unavailable before request leaves device
- **Risk:** Incorrect or duplicated `report_content` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** No mutation should be claimed; preserve input/state and offer retry. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `support_report_content_network_unavailable`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: report_content with network_unavailable; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1764 — Support / report_content

- **Trigger:** Request may have committed but client timed out
- **Risk:** Incorrect or duplicated `report_content` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reconcile authoritative object before retry; use idempotency. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `support_report_content_timeout_unknown_result`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: report_content with timeout_unknown_result; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1765 — Support / report_content

- **Trigger:** Actor lost permission/session/membership during action
- **Risk:** Incorrect or duplicated `report_content` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reject server-side; refresh permissions and route to safe state. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `support_report_content_permission_changed`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: report_content with permission_changed; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1766 — Support / report_content

- **Trigger:** Object changed after screen loaded
- **Risk:** Incorrect or duplicated `report_content` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Require version/state check; refresh and explain changed data. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `support_report_content_stale_version`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: report_content with stale_version; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1767 — Support / report_content

- **Trigger:** User double taps or job/webhook retries
- **Risk:** Incorrect or duplicated `report_content` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Deduplicate by idempotency/source ID; never duplicate money/credits/records. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `support_report_content_duplicate_action`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: report_content with duplicate_action; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1768 — Support / report_content

- **Trigger:** External provider/service unavailable
- **Risk:** Incorrect or duplicated `report_content` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Show truthful degraded/unavailable state; queue safe retry when appropriate. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `support_report_content_dependency_outage`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: report_content with dependency_outage; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1769 — Support / upload_context

- **Trigger:** Network unavailable before request leaves device
- **Risk:** Incorrect or duplicated `upload_context` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** No mutation should be claimed; preserve input/state and offer retry. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `support_upload_context_network_unavailable`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: upload_context with network_unavailable; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1770 — Support / upload_context

- **Trigger:** Request may have committed but client timed out
- **Risk:** Incorrect or duplicated `upload_context` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reconcile authoritative object before retry; use idempotency. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `support_upload_context_timeout_unknown_result`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: upload_context with timeout_unknown_result; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1771 — Support / upload_context

- **Trigger:** Actor lost permission/session/membership during action
- **Risk:** Incorrect or duplicated `upload_context` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reject server-side; refresh permissions and route to safe state. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `support_upload_context_permission_changed`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: upload_context with permission_changed; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1772 — Support / upload_context

- **Trigger:** Object changed after screen loaded
- **Risk:** Incorrect or duplicated `upload_context` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Require version/state check; refresh and explain changed data. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `support_upload_context_stale_version`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: upload_context with stale_version; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1773 — Support / upload_context

- **Trigger:** User double taps or job/webhook retries
- **Risk:** Incorrect or duplicated `upload_context` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Deduplicate by idempotency/source ID; never duplicate money/credits/records. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `support_upload_context_duplicate_action`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: upload_context with duplicate_action; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1774 — Support / upload_context

- **Trigger:** External provider/service unavailable
- **Risk:** Incorrect or duplicated `upload_context` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Show truthful degraded/unavailable state; queue safe retry when appropriate. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `support_upload_context_dependency_outage`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: upload_context with dependency_outage; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1775 — Support / operator_reply

- **Trigger:** Network unavailable before request leaves device
- **Risk:** Incorrect or duplicated `operator_reply` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** No mutation should be claimed; preserve input/state and offer retry. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `support_operator_reply_network_unavailable`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: operator_reply with network_unavailable; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1776 — Support / operator_reply

- **Trigger:** Request may have committed but client timed out
- **Risk:** Incorrect or duplicated `operator_reply` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reconcile authoritative object before retry; use idempotency. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `support_operator_reply_timeout_unknown_result`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: operator_reply with timeout_unknown_result; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1777 — Support / operator_reply

- **Trigger:** Actor lost permission/session/membership during action
- **Risk:** Incorrect or duplicated `operator_reply` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reject server-side; refresh permissions and route to safe state. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `support_operator_reply_permission_changed`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: operator_reply with permission_changed; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1778 — Support / operator_reply

- **Trigger:** Object changed after screen loaded
- **Risk:** Incorrect or duplicated `operator_reply` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Require version/state check; refresh and explain changed data. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `support_operator_reply_stale_version`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: operator_reply with stale_version; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1779 — Support / operator_reply

- **Trigger:** User double taps or job/webhook retries
- **Risk:** Incorrect or duplicated `operator_reply` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Deduplicate by idempotency/source ID; never duplicate money/credits/records. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `support_operator_reply_duplicate_action`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: operator_reply with duplicate_action; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1780 — Support / operator_reply

- **Trigger:** External provider/service unavailable
- **Risk:** Incorrect or duplicated `operator_reply` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Show truthful degraded/unavailable state; queue safe retry when appropriate. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `support_operator_reply_dependency_outage`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: operator_reply with dependency_outage; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1781 — Support / resolve

- **Trigger:** Network unavailable before request leaves device
- **Risk:** Incorrect or duplicated `resolve` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** No mutation should be claimed; preserve input/state and offer retry. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `support_resolve_network_unavailable`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: resolve with network_unavailable; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1782 — Support / resolve

- **Trigger:** Request may have committed but client timed out
- **Risk:** Incorrect or duplicated `resolve` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reconcile authoritative object before retry; use idempotency. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `support_resolve_timeout_unknown_result`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: resolve with timeout_unknown_result; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1783 — Support / resolve

- **Trigger:** Actor lost permission/session/membership during action
- **Risk:** Incorrect or duplicated `resolve` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reject server-side; refresh permissions and route to safe state. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `support_resolve_permission_changed`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: resolve with permission_changed; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1784 — Support / resolve

- **Trigger:** Object changed after screen loaded
- **Risk:** Incorrect or duplicated `resolve` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Require version/state check; refresh and explain changed data. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `support_resolve_stale_version`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: resolve with stale_version; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1785 — Support / resolve

- **Trigger:** User double taps or job/webhook retries
- **Risk:** Incorrect or duplicated `resolve` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Deduplicate by idempotency/source ID; never duplicate money/credits/records. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `support_resolve_duplicate_action`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: resolve with duplicate_action; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1786 — Support / resolve

- **Trigger:** External provider/service unavailable
- **Risk:** Incorrect or duplicated `resolve` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Show truthful degraded/unavailable state; queue safe retry when appropriate. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `support_resolve_dependency_outage`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: resolve with dependency_outage; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1787 — Web / public_route

- **Trigger:** Network unavailable before request leaves device
- **Risk:** Incorrect or duplicated `public_route` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** No mutation should be claimed; preserve input/state and offer retry. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `web_public_route_network_unavailable`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: public_route with network_unavailable; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1788 — Web / public_route

- **Trigger:** Request may have committed but client timed out
- **Risk:** Incorrect or duplicated `public_route` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reconcile authoritative object before retry; use idempotency. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `web_public_route_timeout_unknown_result`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: public_route with timeout_unknown_result; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1789 — Web / public_route

- **Trigger:** Actor lost permission/session/membership during action
- **Risk:** Incorrect or duplicated `public_route` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reject server-side; refresh permissions and route to safe state. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `web_public_route_permission_changed`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: public_route with permission_changed; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1790 — Web / public_route

- **Trigger:** Object changed after screen loaded
- **Risk:** Incorrect or duplicated `public_route` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Require version/state check; refresh and explain changed data. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `web_public_route_stale_version`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: public_route with stale_version; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1791 — Web / public_route

- **Trigger:** User double taps or job/webhook retries
- **Risk:** Incorrect or duplicated `public_route` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Deduplicate by idempotency/source ID; never duplicate money/credits/records. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `web_public_route_duplicate_action`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: public_route with duplicate_action; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1792 — Web / public_route

- **Trigger:** External provider/service unavailable
- **Risk:** Incorrect or duplicated `public_route` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Show truthful degraded/unavailable state; queue safe retry when appropriate. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `web_public_route_dependency_outage`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: public_route with dependency_outage; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1793 — Web / auth_route

- **Trigger:** Network unavailable before request leaves device
- **Risk:** Incorrect or duplicated `auth_route` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** No mutation should be claimed; preserve input/state and offer retry. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `web_auth_route_network_unavailable`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: auth_route with network_unavailable; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1794 — Web / auth_route

- **Trigger:** Request may have committed but client timed out
- **Risk:** Incorrect or duplicated `auth_route` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reconcile authoritative object before retry; use idempotency. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `web_auth_route_timeout_unknown_result`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: auth_route with timeout_unknown_result; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1795 — Web / auth_route

- **Trigger:** Actor lost permission/session/membership during action
- **Risk:** Incorrect or duplicated `auth_route` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reject server-side; refresh permissions and route to safe state. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `web_auth_route_permission_changed`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: auth_route with permission_changed; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1796 — Web / auth_route

- **Trigger:** Object changed after screen loaded
- **Risk:** Incorrect or duplicated `auth_route` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Require version/state check; refresh and explain changed data. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `web_auth_route_stale_version`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: auth_route with stale_version; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1797 — Web / auth_route

- **Trigger:** User double taps or job/webhook retries
- **Risk:** Incorrect or duplicated `auth_route` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Deduplicate by idempotency/source ID; never duplicate money/credits/records. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `web_auth_route_duplicate_action`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: auth_route with duplicate_action; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1798 — Web / auth_route

- **Trigger:** External provider/service unavailable
- **Risk:** Incorrect or duplicated `auth_route` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Show truthful degraded/unavailable state; queue safe retry when appropriate. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `web_auth_route_dependency_outage`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: auth_route with dependency_outage; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1799 — Web / creator_workspace

- **Trigger:** Network unavailable before request leaves device
- **Risk:** Incorrect or duplicated `creator_workspace` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** No mutation should be claimed; preserve input/state and offer retry. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `web_creator_workspace_network_unavailable`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: creator_workspace with network_unavailable; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1800 — Web / creator_workspace

- **Trigger:** Request may have committed but client timed out
- **Risk:** Incorrect or duplicated `creator_workspace` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reconcile authoritative object before retry; use idempotency. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `web_creator_workspace_timeout_unknown_result`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: creator_workspace with timeout_unknown_result; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1801 — Web / creator_workspace

- **Trigger:** Actor lost permission/session/membership during action
- **Risk:** Incorrect or duplicated `creator_workspace` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reject server-side; refresh permissions and route to safe state. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `web_creator_workspace_permission_changed`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: creator_workspace with permission_changed; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1802 — Web / creator_workspace

- **Trigger:** Object changed after screen loaded
- **Risk:** Incorrect or duplicated `creator_workspace` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Require version/state check; refresh and explain changed data. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `web_creator_workspace_stale_version`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: creator_workspace with stale_version; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1803 — Web / creator_workspace

- **Trigger:** User double taps or job/webhook retries
- **Risk:** Incorrect or duplicated `creator_workspace` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Deduplicate by idempotency/source ID; never duplicate money/credits/records. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `web_creator_workspace_duplicate_action`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: creator_workspace with duplicate_action; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1804 — Web / creator_workspace

- **Trigger:** External provider/service unavailable
- **Risk:** Incorrect or duplicated `creator_workspace` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Show truthful degraded/unavailable state; queue safe retry when appropriate. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `web_creator_workspace_dependency_outage`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: creator_workspace with dependency_outage; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1805 — Web / brand_workspace

- **Trigger:** Network unavailable before request leaves device
- **Risk:** Incorrect or duplicated `brand_workspace` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** No mutation should be claimed; preserve input/state and offer retry. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `web_brand_workspace_network_unavailable`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: brand_workspace with network_unavailable; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1806 — Web / brand_workspace

- **Trigger:** Request may have committed but client timed out
- **Risk:** Incorrect or duplicated `brand_workspace` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reconcile authoritative object before retry; use idempotency. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `web_brand_workspace_timeout_unknown_result`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: brand_workspace with timeout_unknown_result; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1807 — Web / brand_workspace

- **Trigger:** Actor lost permission/session/membership during action
- **Risk:** Incorrect or duplicated `brand_workspace` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reject server-side; refresh permissions and route to safe state. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `web_brand_workspace_permission_changed`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: brand_workspace with permission_changed; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1808 — Web / brand_workspace

- **Trigger:** Object changed after screen loaded
- **Risk:** Incorrect or duplicated `brand_workspace` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Require version/state check; refresh and explain changed data. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `web_brand_workspace_stale_version`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: brand_workspace with stale_version; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1809 — Web / brand_workspace

- **Trigger:** User double taps or job/webhook retries
- **Risk:** Incorrect or duplicated `brand_workspace` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Deduplicate by idempotency/source ID; never duplicate money/credits/records. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `web_brand_workspace_duplicate_action`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: brand_workspace with duplicate_action; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1810 — Web / brand_workspace

- **Trigger:** External provider/service unavailable
- **Risk:** Incorrect or duplicated `brand_workspace` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Show truthful degraded/unavailable state; queue safe retry when appropriate. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `web_brand_workspace_dependency_outage`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: brand_workspace with dependency_outage; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1811 — Web / operator_route

- **Trigger:** Network unavailable before request leaves device
- **Risk:** Incorrect or duplicated `operator_route` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** No mutation should be claimed; preserve input/state and offer retry. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `web_operator_route_network_unavailable`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: operator_route with network_unavailable; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1812 — Web / operator_route

- **Trigger:** Request may have committed but client timed out
- **Risk:** Incorrect or duplicated `operator_route` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reconcile authoritative object before retry; use idempotency. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `web_operator_route_timeout_unknown_result`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: operator_route with timeout_unknown_result; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1813 — Web / operator_route

- **Trigger:** Actor lost permission/session/membership during action
- **Risk:** Incorrect or duplicated `operator_route` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reject server-side; refresh permissions and route to safe state. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `web_operator_route_permission_changed`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: operator_route with permission_changed; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1814 — Web / operator_route

- **Trigger:** Object changed after screen loaded
- **Risk:** Incorrect or duplicated `operator_route` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Require version/state check; refresh and explain changed data. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `web_operator_route_stale_version`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: operator_route with stale_version; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1815 — Web / operator_route

- **Trigger:** User double taps or job/webhook retries
- **Risk:** Incorrect or duplicated `operator_route` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Deduplicate by idempotency/source ID; never duplicate money/credits/records. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `web_operator_route_duplicate_action`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: operator_route with duplicate_action; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1816 — Web / operator_route

- **Trigger:** External provider/service unavailable
- **Risk:** Incorrect or duplicated `operator_route` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Show truthful degraded/unavailable state; queue safe retry when appropriate. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `web_operator_route_dependency_outage`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: operator_route with dependency_outage; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1817 — Web / universal_link

- **Trigger:** Network unavailable before request leaves device
- **Risk:** Incorrect or duplicated `universal_link` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** No mutation should be claimed; preserve input/state and offer retry. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `web_universal_link_network_unavailable`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: universal_link with network_unavailable; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1818 — Web / universal_link

- **Trigger:** Request may have committed but client timed out
- **Risk:** Incorrect or duplicated `universal_link` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reconcile authoritative object before retry; use idempotency. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `web_universal_link_timeout_unknown_result`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: universal_link with timeout_unknown_result; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1819 — Web / universal_link

- **Trigger:** Actor lost permission/session/membership during action
- **Risk:** Incorrect or duplicated `universal_link` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Reject server-side; refresh permissions and route to safe state. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `web_universal_link_permission_changed`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: universal_link with permission_changed; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1820 — Web / universal_link

- **Trigger:** Object changed after screen loaded
- **Risk:** Incorrect or duplicated `universal_link` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Require version/state check; refresh and explain changed data. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `web_universal_link_stale_version`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: universal_link with stale_version; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1821 — Web / universal_link

- **Trigger:** User double taps or job/webhook retries
- **Risk:** Incorrect or duplicated `universal_link` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Deduplicate by idempotency/source ID; never duplicate money/credits/records. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `web_universal_link_duplicate_action`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: universal_link with duplicate_action; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.

## GEN-1822 — Web / universal_link

- **Trigger:** External provider/service unavailable
- **Risk:** Incorrect or duplicated `universal_link` state can desynchronize iOS, web, server, or counterpart view.
- **Required behavior:** Show truthful degraded/unavailable state; queue safe retry when appropriate. Preserve auditability and never fabricate success.
- **User-facing direction:** Show a concise state-specific message; keep the user’s work whenever retry is safe.
- **Telemetry/event:** `web_universal_link_dependency_outage`
- **Privacy/security:** Verify no cross-user/private data appears in the error path.
- **Test:** Automated test: universal_link with dependency_outage; assert server state, UI recovery, no duplicate side effect.
- **Retry rule:** Retry only when safe/idempotent; reconcile authoritative state after unknown result.
- **Audit rule:** Consequential state changes remain reconstructable from immutable/versioned records or audit events.
- **Cross-client rule:** iOS and web must converge on the same server state after recovery.
