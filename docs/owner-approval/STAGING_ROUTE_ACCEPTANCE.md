# Staging route acceptance plan

For controlled, non-production acceptance of Cosign iOS and web. This is a route walkthrough, not a visual redesign review and not Production approval.

## Acceptance record

- Environment / Supabase project:
- Build / commit:
- Test date:
- Tester(s):
- Device / browser:
- Creator QA account label:
- Brand QA account label:
- Overall result: ☐ Pass  ☐ Pass with issues  ☐ Blocked
- Evidence folder / issue references:

Do not put passwords, tokens, private messages, or full email addresses in the record. Use QA account labels.

## Safety boundaries

- Use the exact non-production Staging project and controlled QA accounts. No Production data or accounts.
- Never bypass work-email, provider, role, rank, permission, MFA, or feature gates to make a route pass.
- Use provider-returned social data only. Do not create fake profiles, metrics, posts, or provider connections.
- Stripe Test Connect onboarding is configured and the Creator Wallet route has passed Staging UI acceptance. Payment acceptance still requires a genuinely signed Staging agreement and obligation plus webhook-backed Test-mode checkout. No Live charge, transfer, or payout.
- Test deletion request, hold, confirmation, and cancellation only. Do not execute account erasure or the worker.
- Do not send an email or push notification to a real person as part of this plan. Any test that would deliver one must use a controlled test recipient and have the exact delivery action approved first.
- Keep training locked. Do not create referral claims or enable the referral program in production.

## Readiness gates

- ☐ Staging project and current migration ledger verified before the run.
- ☐ Creator and Brand test accounts are controlled by the tester and in the expected profile/workspace state.
- ☐ Brand work-email verification is complete through the supported test process. The existing Brand QA account is currently held at profile review because its work email is unverified; do not bypass this gate.
- ☐ Exact iOS build, web revision, feature flags, provider settings, and Test/live payment mode recorded.
- ☐ A reviewer is available for any action that changes shared Staging QA data.

If a prerequisite fails, record **Blocked** with the missing prerequisite and stop that test group. Do not manufacture data or broaden permissions to continue.

## Route groups and expected results

| Route group | Acceptance steps | Pass criteria | Status / issue |
|---|---|---|---|
| Sign-in and recovery | Creator and Brand sign-in; safe return routes; OAuth callbacks; recovery and account confirmation with controlled recipients | Correct account/session, safe internal return path, clear retry/error state, no role/session leakage | ☐ Pass ☐ Issue ☐ Blocked — notes: |
| Onboarding and account switch | Resume Creator and Brand setup; complete each supported profile gate; switch roles/accounts | Saved progress resumes; each account sees only its own profile and workspace; verification gates remain enforced | ☐ Pass ☐ Issue ☐ Blocked — notes: |
| Creator campaign path | Browse a published brief; open details; verify UGC new/existing account requirements; apply/withdraw using a QA campaign | Brief terms match the pinned version; application and withdrawal are idempotent and owner-bound | ☐ Pass ☐ Issue ☐ Blocked — notes: |
| Brand campaign and applicant path | Draft, save, publish, review applicants, use permitted invite/outreach actions | Workspace and member permissions hold; unauthorized members cannot edit, approve, spend, or invite | ☐ Pass ☐ Issue ☐ Blocked — notes: |
| Contracts and installments | Send and countersign a Staging agreement; inspect terms/PDF; exercise each supported cycle only after installment migrations are applied | Exact signed version and amount/date sequence stay pinned; work/payment gates follow the agreement; no unsigned work starts | ☐ Pass ☐ Issue ☐ Blocked — notes: |
| Deliverables and reviews | Submit Creator work; review/approve or request revision as each role; exercise optional double-blind review with a disposable deal if enabled | Only authorized parties can view or change submissions; review stays hidden until its configured reveal condition | ☐ Pass ☐ Issue ☐ Blocked — notes: |
| Payments and wallet | Complete Stripe Test Connect onboarding, then accept a valid signed Staging obligation with Test keys; confirm webhook-backed status and wallet history | Connect onboarding opens and refreshes provider status; checkout waits for provider confirmation; fees and cycle are exact; retries do not duplicate; no Live movement | Partial: Creator Test Connect route passed 2026-11-12; checkout, webhook payment, and ledger acceptance remain open |
| Chat and notifications | Send an approved QA message between the two controlled accounts; test Realtime, refresh fallback, unread state, preferences, and deep link | Message arrives once and only to authorized parties; no cross-account data; no sensitive message content in notification payloads | ☐ Pass ☐ Issue ☐ Blocked — notes: |
| Community and Circles | Test discovery, join request, approval/denial, invitation-only Circles, channel limit, reports and account switching | Public/private visibility and rank/moderator rules are enforced by the server | ☐ Pass ☐ Issue ☐ Blocked — notes: |
| Referrals and ranks | Inspect pending-launch state; verify access/rank gates; accept attribution/reward mechanics only with disposable Staging data and required migrations | No live link, reward, or claim while launch/release-window gates are closed; no fabricated payment qualifies | ☐ Pass ☐ Issue ☐ Blocked — notes: |
| Account data and support | Prepare Creator and Brand exports; exercise deletion preflight, safe holds, request/cancel; inspect staff queue with authorized and denied accounts | Export allowlist and ownership holds are correct; cancellation restores account; staff view excludes identity/message content; no erasure runs | ☐ Pass ☐ Issue ☐ Blocked — notes: |
| Social connections and metrics | After owner signs into Meta/TikTok and provider setup is ready, connect/disconnect controlled accounts and inspect returned data | Consent, owner binding, revoke/disconnect, stale-token states, and provider provenance are correct; no invented data | ☐ Pass ☐ Issue ☐ Blocked — notes: |
| Push, widgets, and device | On a signed iPhone, verify opt-in, token registration/removal on account switch, push deep links, widget refresh/privacy | Permission is explicit; account data never crosses owners; push and widget states reflect server truth | ☐ Pass ☐ Issue ☐ Blocked — notes: |

## Known current state

- Focused Creator checks have already passed for Board navigation, Wallet landing, calendar, pending referral, Featured Creators, selected account deletion/export flows, and Performance’s truthful unavailable-provider state. These are partial route results, not full two-account acceptance.
- A focused Brand Account & data entry check passed on 2026-11-05 from onboarding review; it showed the server-derived workspace-ownership hold and export entry. It created no export/deletion request and sent no email. Brand campaign/workspace write acceptance is still held at the required work-email verification gate. No email was sent and the gate was not bypassed.
- The iOS focused local regression passed 100/100 and a Preview Simulator-target build passed on 2026-11-05. Website typecheck/build and selected route checks have passed. These checks do not replace authenticated route acceptance.
- The installment migrations `20261104000800`–`20261104001000` are source-only and must be applied/read back in Staging before installment route acceptance.
- The Creator Stripe Test Connect route passed on 2026-11-12 with the synthetic Creator account: Wallet showed the provider-confirmed status and last-checked time, opened Stripe-hosted onboarding, returned, and refreshed status. This is Test-mode onboarding only; checkout and webhook-backed payment still need a genuine signed Staging obligation. Do not fabricate one. No Live charge, transfer, payout, or Production change occurred.
- The owner reports signing into TikTok Developers; the current in-app browser is on the Cosign app's Pending page, but the portal account email could not be independently read. The intended Meta/TikTok login is `cosignteam@yahoo.com`. Social acceptance still depends on provider-app setup/review, approved scopes, callbacks, Staging configuration, and controlled account tests. Meta access remains unverified. TikTok Shop is separate from TikTok Login Kit.
- Push delivery and widget route acceptance require a signed device with the correct App Group/signing profile.

## Exit criteria

- All in-scope route groups are either **Pass** or have a named owner, issue, and explicit decision to defer. No hidden/skipped route is counted as accepted.
- Both Creator and Brand permissions are exercised with separate controlled accounts, including denied paths and account switching.
- No unresolved critical security, privacy, payment-integrity, or cross-account issue remains.
- Every Staging migration/function/feature flag used by the run is read back against the exact Staging project.
- Evidence is minimal and retained only where it supports a pass or issue; do not flood the repository with duplicate screenshots.
- Production deployment, live payments, destructive deletion, and policy publication each require a separate release decision.

## Run notes

| Date | Route group | Result | Issue / evidence | Tester |
|---|---|---|---|---|
| 2026-11-12 | Brand workspace read-only routes | Pass (1 passed, 0 skipped, 0 failed) | Authenticated Brand Desk, campaigns, applicants, creator discovery, inbox, and profile rendered. The applicant queue settled to 1 application; the route fails if it stays loading or errors. All Staging write opt-ins were off. Screenshots were inspected, then removed to keep evidence storage small. This is read-only route coverage, not application-decision acceptance. | Codex |
