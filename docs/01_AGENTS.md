# AGENTS — Operating rules for Codex and other coding agents

This repository is founder-directed. Read `docs/00_GOAL.md`, `docs/02_BUILD_DECISIONS.md`, `docs/COSIGN_MASTER_BIBLE.md`, `docs/05_DESIGN_PARITY.md`, and `docs/03_CURRENT_STATE.md` before modifying product behavior.

## Source priority

1. Latest explicit founder decision in `02_BUILD_DECISIONS.md`.
2. Locked requirements in `COSIGN_MASTER_BIBLE.md`.
3. `Cosign-product-handoff.md` source material if copied into the repository for reference.
4. `Cosign-Prototype-Walkthrough.md` and screenshots for visual/behavioral reference.
5. `docs/05_DESIGN_PARITY.md` native adaptation rules.
6. Recommendations in topical docs.
7. Prototype behavior only when it does not conflict with a newer decision.

## Never do these silently

- Change creator/brand product behavior because another implementation is easier.
- Replace server-enforced authorization with hidden UI controls.
- Treat browser/local device state as the source of truth for consequential actions.
- Invent a backend, payment result, signed contract, verified metric, payout, review, or API success.
- Mark a manually typed handle as verified.
- Expose the Supabase service-role key in iOS or browser code.
- Put production secrets in Git.
- Disable RLS to make development easier.
- Create a second database for the website.
- Duplicate a campaign/chat/payment record independently on creator and brand sides.
- Remove a hard feature because it is inconvenient to implement.
- Rewrite rank, quest, payment, or application rules without a founder decision.
- Add Android, widgets, paid subscriptions, or paid revision flows unless added by decision.
- Use fictional production data to make empty accounts look populated.
- Create staff backdoors that bypass audit/authorization.
- Perform destructive Git history rewriting without explicit human approval.

## Required stop gates

### STOP GATE: Apple/Xcode account
If signing, capabilities, Sign in with Apple, APNs, TestFlight, App Store Connect, or bundle registration requires Razi’s Apple account action, stop and give exact clicks/values needed.

### STOP GATE: Supabase
If Supabase project credentials, MCP connection, database project selection, OAuth callback settings, secret configuration, or production migration approval is missing, stop. Ask Razi to connect/install the Supabase MCP when relevant, select the correct Cosign project, and confirm before applying production-impacting actions.

### STOP GATE: GitHub
If repository auth, branch protection, organization access, deploy key, Actions secret, or collaborator invitation is required, stop and ask for the exact human action.

### STOP GATE: Social provider
If TikTok, TikTok Shop, Meta/Instagram, YouTube, Facebook, Apple, or Google provider approval/credentials are required, implement only the adapter/interface and truthful unavailable state. Stop before pretending the provider works.

### STOP GATE: Payments
The payment processor is open. Do not install a processor SDK or build production fund-holding semantics until the provider is selected and the legal/operational model is approved. UI/state models may be built against the abstract payment contract and test fixtures.

### STOP GATE: Domain/DNS
When website hosting, auth callbacks, email authentication, universal links, or legal/support email require DNS changes, stop with exact record/action instructions.

### STOP GATE: Legal
Do not invent final Terms, Privacy Policy, contract clauses, escrow claims, tax treatment, dispute rules, or legal guarantees. Draft placeholders/spec requirements are allowed; publication requires founder/counsel approval.

## Working discipline

- Make small, descriptive commits.
- Keep `CURRENT_STATE.md` accurate after meaningful milestones.
- Add migrations instead of manually mutating production schema.
- Pair each consequential server mutation with idempotency, authorization, validation, audit/event logging, and retry behavior.
- Update tests when behavior changes.
- Update `02_BUILD_DECISIONS.md` only from a recorded founder decision.
- If two docs conflict, stop and report the conflict with file/section names.
- Preserve design parity unless a documented reason justifies deviation.

## Definition of real

A feature is real only when its persistent server behavior, permissions, failure handling, cross-device state, and user-visible status are implemented. A button that toggles a local Boolean is not a real payment, signature, social connection, campaign publication, application, message, notification, review, or support ticket.
