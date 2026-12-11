# Cosign redesign understanding

**Date:** 2026-10-16  
**Purpose:** Record the design direction and guardrails for the user-authorized redesign. It supports implementation while keeping product behavior and release gates governed by the existing decision ledger.

## Direction and precedence

The 2026-10-16 brief in [`COSIGN_REWORK_ANALYSIS_V2.md`](COSIGN_REWORK_ANALYSIS_V2.md) intentionally authorizes a substantial visual and UX redesign. It supersedes the older `docs/05_DESIGN_PARITY.md` rule that approved prototype screenshots are strict pixel/visual baselines and that redesign is out of scope. The old “approximately 99%” fidelity target no longer governs visual presentation.

The override is limited to presentation and experience design. The founder decisions in [`docs/02_BUILD_DECISIONS.md`](../docs/02_BUILD_DECISIONS.md), product scope, role permissions, workflows, truthful status, and backend contracts still govern product behavior. Keep useful requirements from `05_DESIGN_PARITY.md` where they do not require copying the old appearance: preserve the product's category distinctions, role separation, usable content, accessible controls, and all required navigation destinations. The screen/state documents describe intended coverage; they are not proof that a route or feature is live.

The generated mockups listed in [`COSIGN_REDESIGN_REFERENCE_INDEX.md`](COSIGN_REDESIGN_REFERENCE_INDEX.md) are directional visual references, not approved pixel-perfect comps or sources of product behavior. Do not copy incidental mockup text, metrics, buttons, or capabilities unless they are supported by the current product requirements and implementation.

The active goal authorizes substantial web and iOS presentation changes. Do not change Supabase data, backend contracts, role permissions, production configuration, or feature gates as part of that visual work.

## What must stay

- **Product and platform:** Cosign remains a shared web product, native iOS app, and Supabase-backed system. Initial mobile scope is iOS; this redesign does not add Android, widgets, or a new backend.
- **Roles and access:** Creator and Brand signup remain separate (`ROLE-001`). They have separate workspaces; only separately provisioned Staff may switch between Creator and Brand sections (`ROLE-003`). A visual role selector must never grant access. Server authorization and audit checks remain authoritative.
- **Navigation concepts:** Keep all six Creator destinations directly represented—Desk, Board, Community, Deals, Training, Office—and all five Brand destinations—Desk, Campaigns, Creators, Contracts, Inbox. Their styling and arrangement can improve; destinations and their meaning cannot be dropped for space.
- **Core workflows and content:** Preserve onboarding's required data and validation/resume behavior, campaigns, applications/outreach, deals, deliverables, messaging, profiles, community, progression, and support concepts from the route/screen specs. Reorganize content to improve hierarchy, but do not remove a product area just because the current layout is crowded.
- **Truth and gates:** Keep empty, locked, unavailable, loading, and error states truthful. The current checkout still gates flows that need unverified setup or acceptance. Do not make Stripe/payment, provider-linked metrics, contract sending/signing, account deletion/export, Staff operations, or other unfinished flows look operational. Do not add fictional production activity or claim integration success.
- **Existing locked refinements:** `APP-052` means public pages, onboarding, and the demo follow device appearance unless a signed-in account has a saved preference; appearance controls stay in signed-in Settings. `AUTH-054` keeps the welcome/sign-in headings and welcome copy centered while form labels and fields stay left aligned. `REL-053` keeps accountless product tours in development/review only and out of beta.
- **Identity and access quality:** Retain the lilac/lavender family, recognizable Cosign identity, distinct Shop/UGC/Meta category cues, readable contrast, Dynamic Type, safe areas, keyboard behavior, and accessible hit targets. Apply platform-native layout differences where useful.

These boundaries are grounded in `docs/00_GOAL.md`, `docs/02_BUILD_DECISIONS.md`, `docs/04_PRODUCT_SCOPE.md`, `docs/06_IOS_APP_SPEC.md`, `docs/07_WEBSITE_SPEC.md`, `docs/08_ONBOARDING_AUTH_ROLES.md`, `docs/09_CAMPAIGNS_APPLICATIONS_DEALS.md`, `docs/10_PAYMENTS_WALLET_CONTRACTS.md`, `docs/24_ROUTE_SCREEN_REGISTER.md`, and `docs/25_SCREEN_STATE_CONTRACTS.md`. For whether something is implemented or gated, defer to the dated [`docs/03_CURRENT_STATE.md`](../docs/03_CURRENT_STATE.md) and current code.

## What may change

- Replace the old screenshot-matched visual system with a premium, calm, Apple-adjacent direction: layered/translucent surfaces and restrained Liquid Glass treatment, refined typography, purposeful depth, stronger spacing and card hierarchy, improved segmented controls, and a more considered navigation bar. Use material fallbacks where blur/glass is unavailable or harms legibility.
- Rework onboarding's pacing, visual narrative, role cards, step framing, and shell while preserving the established questions, required validation, account-role routing, save/resume behavior, and authentication gates.
- Recompose dashboards and marketing pages to make priorities and next actions clear. Adjust panel sizes, grouping, responsive layouts, and content order. Keep all required information available and preserve the distinction between Creator and Brand.
- Improve text-fit and density: refine line breaks, sizing, grouping, and responsive behavior. Shorten copy only when meaning, legal/status qualification, and required information remain intact.
- Establish shared design tokens and reusable patterns across iOS and web while retaining platform-specific navigation and desktop density.

“Redesign” does not itself authorize a new role, changed application/deal/payment rules, removed workflow, new integration, changed legal promise, new persistent data, or a bypass around an existing gate. A change to those behaviors must follow the decision process in `docs/31_CHANGE_CONTROL.md`.

## Highest priorities

Use this sequence to reconcile the slightly different priority lists in the analysis and reference index:

1. **Design foundation:** tokens, type scale, spacing, surface/material rules, card hierarchy, status treatments, text-fit rules, and shared navigation patterns, with light/dark and accessibility behavior defined.
2. **Onboarding:** welcome/auth entry, role choice, and the Creator/Brand setup shell. Improve the emotional hook and step clarity without weakening truthful unavailable states or changing the form contract.
3. **Workspace anchors:** Creator Desk and Brand Desk, then refine the six- and five-destination navigation. These establish each role's hierarchy and shared chrome.
4. **Core work surfaces:** Creator Board and Office; Brand Campaigns and Creators. Apply the system to Deals, Community, Training, Contracts, Inbox, and remaining specified screens without changing their availability or behavior.
5. **Web:** authenticated Creator/Brand dashboards and onboarding, followed by public marketing storytelling. Preserve desktop-first layout where it helps and keep responsive mobile layouts coherent.
6. **Review:** check every screen in `docs/24_ROUTE_SCREEN_REGISTER.md` against `docs/25_SCREEN_STATE_CONTRACTS.md`, including large text, empty/error/locked states, reduced motion, keyboard, safe area, and both appearances. Use new screenshots for review; the generated mockups are direction, not gold references.

## Human decision still needed

The reconnaissance mission text says **Stripe is planned**, but `docs/02_BUILD_DECISIONS.md` marks the processor open (`PAY-013`/`OPEN-002`) and says to use a payment stub until the provider and legal/operational model are selected. The current state also says real payment movement is not implemented. This note treats the processor as **unselected**: keep funding and payout designs provider-neutral and visibly unavailable where appropriate. If Stripe is now chosen, a founder should update the decision ledger and approve the associated legal/operational semantics before Stripe-specific workflow design or integration.

The old parity mandate versus the new visual redesign is an intentional, resolved conflict; it does not need another approval. No other product-behavior conflict was found in the reviewed design direction. If a proposed redesign would change step order in a consequential way, role access, navigation destinations, status semantics, or feature availability, record that as a product decision and get founder direction first.
