# GOAL — Cosign

**Date:** 2026-09-23

Build Cosign as a production-quality creator/brand platform with a native iOS app and a shared website launched from the same product system and shared Supabase backend.

## Product objective

Cosign centralizes creator-brand work across TikTok Shop, UGC, and Meta Ads. The product covers discovery, campaign applications/outreach, campaign-scoped communication, contracts, deliverables, verified/available analytics, payment obligations, wallet history, creator progression, community, and a truthful record of work.

## Fidelity objective

Preserve approximately **99% of the approved prototype concept**: information hierarchy, feature placement, terminology, rank/credit presentation, lilac visual identity, light/dark direction, creator/brand separation, and interaction intent. Change only when one of these requires it:

1. A newer founder decision overrides the prototype.
2. Native iOS behavior/safe areas/accessibility require adaptation.
3. Security, privacy, data integrity, or legal/payment correctness requires adaptation.
4. A provider/API cannot support the prototype assumption.
5. The founder explicitly approves a change.

The coding agent is not a product founder. It may improve implementation quality, but it must not redesign product behavior by convenience.

## Platform objective

- Mobile: iOS only for the initial mobile launch.
- Website: shared public website plus authenticated web capability planned to launch with the product.
- Backend: one shared Supabase project/database/auth/storage/realtime/functions layer unless a documented architecture decision changes it.
- Payments: adapter boundary; processor remains open.
- Android: out of scope unless explicitly added later.
- Widgets: out of scope for initial launch.

## Build order

1. Environment and repository foundation.
2. Documentation loaded and acknowledged by agent.
3. Xcode project + website project + Supabase connection.
4. Identity/auth/roles.
5. Shared design tokens and navigation shells.
6. Creator and brand onboarding.
7. Core profile/campaign/application/deal flows.
8. Messaging/contracts/deliverables.
9. Analytics adapters and account linking.
10. Payment/wallet adapters and test-mode flows after processor decision.
11. Community/progression/notifications.
12. Website legal/support/public routes.
13. Staff/operator tooling.
14. Failure hardening, accessibility, security, TestFlight/web staging, launch gates.

## Stop rule

When a task needs an external account, secret, OAuth configuration, Supabase project action, Apple Developer action, domain/DNS action, social-platform partner approval, payment-provider action, production legal copy, or another human-only step, the agent must **STOP**, explain the exact action Razi must perform, and wait for completion. Never fake the dependency and keep going as if it were real.
