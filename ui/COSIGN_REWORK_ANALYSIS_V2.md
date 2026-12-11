# COSIGN UI REWORK ANALYSIS V2

Date: 2026-10-16
Basis: direct review of the uploaded repository, product docs, the Codex COSIGN_RECON output, and the full supplied screenshot set.

## 1) What this document is

This is the updated UI/UX rework brief for Cosign after reviewing the actual screenshots, not just the reconnaissance summaries.

It replaces the earlier lightweight rescue brief as the main redesign planning document.

## 2) Non-negotiables

These constraints came from prior product goals, the uploaded docs, and Louae's live notes:

1. Cosign remains a website + native iOS app + shared Supabase backend.
2. The redesign is allowed to be substantial visually and UX-wise.
3. We should preserve product scope, roles, workflows, and useful implementation work wherever practical.
4. We should NOT remove content by convenience just because a screen feels crowded.
5. Creator navigation must keep the six current destinations directly represented:
   - Desk
   - Board
   - Community
   - Deals
   - Training
   - Office
6. Brand navigation must keep its workspace destinations directly represented:
   - Desk
   - Campaigns
   - Creators
   - Contracts
   - Inbox
7. Onboarding is a high-priority redesign area. It is currently one of the weakest visual experiences.
8. The new visual system should introduce a premium Apple-adjacent Liquid Glass feel, with sensible fallbacks where true system materials are unavailable.
9. Text wrapping, compression, and content crowding must be actively solved.
10. We are redesigning, not merely polishing.

## 3) Source basis actually reviewed

### Supplied screenshots reviewed

#### Web screenshots reviewed
- home-desktop.png
- home-phone.png
- creators-desktop.png
- creators-phone.png
- brands-desktop.png
- brands-phone.png
- how-it-works-desktop.png
- how-it-works-phone.png
- auth-desktop.png
- auth-phone.png
- demo-creator-desktop.png
- demo-creator-phone.png
- demo-creator-phone-viewport.png
- demo-brand-desktop.png
- demo-brand-phone.png
- demo-brand-phone-viewport.png
- privacy-desktop.png
- privacy-phone.png
- terms-desktop.png
- terms-phone.png
- support-desktop.png
- support-phone.png
- community-guidelines-desktop.png
- community-guidelines-phone.png
- account-deletion-desktop.png
- account-deletion-phone.png
- contact-redirect-desktop.png
- contact-redirect-phone.png

#### Mobile screenshots reviewed
- ios-onboarding-intro-page-1.png
- ios-onboarding-intro-page-2.png
- ios-email-auth-gate.png
- ios-email-signup-unavailable.png
- ios-demo-product-preview-creator.png
- ios-demo-creator-board.png
- ios-demo-creator-community.png
- ios-demo-creator-deals.png
- ios-demo-creator-training.png
- ios-demo-creator-office.png
- ios-demo-brand-overview.png
- ios-demo-brand-campaigns.png
- ios-demo-brand-creators.png
- ios-demo-brand-contracts.png
- ios-demo-brand-inbox.png

### Docs reviewed for design/product constraints
- docs/00_GOAL.md
- docs/05_DESIGN_PARITY.md
- docs/06_IOS_APP_SPEC.md
- docs/07_WEBSITE_SPEC.md
- docs/08_ONBOARDING_AUTH_ROLES.md
- docs/09_CAMPAIGNS_APPLICATIONS_DEALS.md
- docs/10_PAYMENTS_WALLET_CONTRACTS.md
- docs/24_ROUTE_SCREEN_REGISTER.md
- docs/29_WEB_IA_ROUTE_MAP.md
- docs/32_OPEN_DECISIONS.md
- COSIGN_RECON/07_UI_DESIGN_ANALYSIS.md
- COSIGN_RECON/01_WEB_PAGE_INVENTORY.md
- COSIGN_RECON/02_MOBILE_SCREEN_INVENTORY.md
- COSIGN_RECON/03_PAGE_CONTENT_TRANSCRIPTS.md
- COSIGN_RECON/11_PAGE_COVERAGE_MATRIX.md

## 4) What the current UI gets right

1. The product structure is real. This is not just a landing page mock.
2. Roles are clear: Creator vs Brand.
3. The product already has a useful information architecture baseline.
4. The feature set has depth: onboarding, workspace views, campaigns, creators, contracts, inbox, community, deals, training, and office.
5. The palette direction is coherent enough to preserve: lilac / lavender / soft neutral identity.
6. The copy generally understands the product and sounds specific.
7. The six-tab Creator nav and five-tab Brand nav create a meaningful product map; they should be refined, not simplified away.

## 5) Main design problems confirmed by the actual visuals

## A. The UI does not feel premium yet

This is the clearest overall problem.

The app and website do not yet feel like a founder-level premium product. They feel like an orderly but unfinished prototype implementation. The components are serviceable but generic. Surfaces are flat. The visual hierarchy is not strong enough. The product identity exists but does not yet feel special.

### Evidence
- The iOS demo screens are mostly white cards on a pale background with minimal depth.
- The web demo screens are functional but visually stiff, with large dark empty areas and a fairly plain card system.
- The brand and creator preview workspaces rely heavily on simple bordered rectangles and basic section stacking.

## B. Liquid Glass is effectively absent

Louae's note is correct.

There is no strong Apple-like glass treatment in the current screenshots. The iOS UI especially looks closer to a conventional soft card app than a premium new-generation native product.

### What is missing
- translucent layered surfaces
- floating or semi-floating nav treatment
- subtle blur and edge highlights
- more polished segmented controls
- premium depth hierarchy
- “alive” chrome around important controls

## C. Content density is too blunt and crowded

The product tries to show everything honestly, but too often everything arrives with similar weight.

### Where this shows up
- Creator and Brand demo dashboards stack multiple informational cards with very similar prominence.
- Repetitive labels such as Preview, Demo, Not connected, No live data, etc. compete with primary content.
- Some sections feel like text blocks placed into cards rather than designed information modules.
- The six-tab creator navigation is correct to keep, but its current implementation needs more elegant handling so the interface feels rich instead of cramped.

## D. Onboarding looks weak and generic

The supplied onboarding intro screens are visually clean enough, but they do not sell the product.

### Problems
- The intro pages feel static and somewhat lifeless.
- The role selection is present but emotionally flat.
- The screens do not communicate why a creator or brand should feel excited to continue.
- The layout uses a lot of empty space without converting that space into premium presence.
- The founder already considers onboarding terrible; the screenshot review supports that concern.

### Important nuance
The onboarding DATA requirements are not the issue. The flows and question sets exist and should be preserved. The main redesign task is to improve pacing, modularization, visual delight, and trust.

## E. Web public marketing is competent but not memorable enough

The marketing pages are clean and coherent but too safe.

### Evidence
- Home page hero is legible but the right side feels underdeveloped.
- Creators and Brands pages communicate value but do not feel especially differentiated or aspirational.
- There is not enough depth, motion implication, or premium feature storytelling.
- The dark theme is decent, but it lacks enough contrast hierarchy and editorial rhythm to feel finished.

## F. The relationship between web and iOS does not yet feel fully systematized

The current web product previews are dark while the iOS previews are light. This is not inherently wrong, but it does create a split identity. The redesign needs stronger shared DNA.

### What should be shared across platforms
- visual identity and accent behavior
- typography mood
- card and chip logic
- navigation language
- role distinction
- status and trust patterns

### What can differ
- platform-native navigation behavior
- density and panel organization
- desktop dashboards vs mobile stacked cards

## G. Typography and text-fit need active attention

Louae specifically called out shortening and line breaks bleeding in the UI.

The screenshot set does not expose every overflow case, but the layouts clearly operate near their limits in several places, especially where large titles, card copy, segmented controls, badges, and tab labels coexist.

### Rework requirement
- design with text resilience in mind
- support longer labels and dynamic type better
- prevent ugly wrapping on segmented controls and small cards
- avoid clipping or “barely fits” text decisions

## 6) Per-surface redesign notes

## 6.1 iOS onboarding

### Current state
- clean but generic
- weak emotional hook
- not enough premium motion/depth feel
- role choice feels like a form decision rather than a product entry point

### Redesign direction
- convert onboarding into a stronger narrative sequence
- use more expressive hero graphics, glass panels, and role cards
- make creator and brand feel equally important but visually distinct
- preserve the actual downstream onboarding questions
- add clearer step framing and more confidence-building microcopy

## 6.2 iOS Creator workspace

### Current state
The Office, Board, Community, Deals, Training, and Desk previews show solid product structure but not enough elegance.

### Redesign direction
- keep all six tabs directly accessible
- redesign the bottom navigation as a premium glass bar that still keeps six destinations readable
- strengthen the “command center” feel of Desk and Office
- use modular cards with clearer hierarchy and smarter status presentation
- reduce the feeling of repeated generic rectangles

## 6.3 iOS Brand workspace

### Current state
The Brand overview, Campaigns, Creators, Contracts, and Inbox previews are structurally sound but visually routine.

### Redesign direction
- keep all five tabs visible and clear
- give Campaigns and Creators stronger decision-making focus
- make workspace views feel more like professional operator tools with premium styling
- improve visibility of priorities, statuses, approvals, and next actions

## 6.4 Web public site

### Current state
A coherent dark marketing system exists, but it does not hit hard enough.

### Redesign direction
- preserve the dark/lilac identity or a dark-led marketing direction
- dramatically improve composition and storytelling
- elevate hero sections, feature storytelling, and demo preview callouts
- create more visual tension between text, cards, and interactive callouts

## 6.5 Web authenticated product views

### Current state
The web Creator and Brand demo dashboards mirror the product structure but feel like utility pages rather than premium workspaces.

### Redesign direction
- maintain core information architecture
- introduce a more powerful dashboard composition system
- improve panel sizing and prominence rules
- create clearer “what needs attention now” hierarchy
- make side navigation and top chrome more refined

## 7) What should be preserved conceptually

Preserve these at the product level unless a strong founder decision changes them:
- Creator / Brand split
- the workspace framing
- the six Creator tabs
- the five Brand tabs
- Board, Community, Deals, Training, Office concepts
- Contracts and Inbox on Brand side
- honest status language when integrations are not available
- the lilac/lavender identity family
- the idea that progress, work, conversations, and deliverables live in one system

## 8) What should change aggressively

1. Onboarding visual design and pacing
2. Card hierarchy and density management
3. Navigation styling
4. Material treatment and depth
5. Overall typography rhythm
6. Component sophistication
7. Product demo polish
8. Public marketing storytelling
9. Spatial system for crowded informational surfaces
10. Cross-platform design consistency

## 9) Recommended redesign visual direction

### Core direction
Premium, modern, founder-quality product design with:
- lilac / lavender / soft white identity
- darker neutral text for light surfaces
- controlled dark mode / dark marketing presence
- Apple-adjacent Liquid Glass treatment
- large confident typography
- generous spacing with denser content modules underneath
- modular cards with stronger information hierarchy
- native-feeling interaction patterns

### Tone adjectives
- premium
- soft-tech
- credible
- calm
- intentional
- elevated
- youthful but not childish
- polished but not overdecorated

## 10) High-priority mockups to design first

1. iOS onboarding welcome / role selection
2. iOS Creator Desk
3. iOS Creator Office
4. iOS Brand Desk
5. Web Creator workspace dashboard
6. Web Brand workspace dashboard
7. Web onboarding / account setup screen
8. Web public home hero

These should become the reference set for the rest of the redesign.

## 11) Practical implementation strategy

### Phase 1 — Design language reset
Establish new tokens, typography, spacing, glass treatment, cards, segmented controls, status chips, CTA rules, nav rules, and section patterns.

### Phase 2 — Onboarding redesign
Redesign intro, role selection, and the core onboarding shell first.

### Phase 3 — Creator workspace system
Desk, Office, Board, Community, Deals, Training.

### Phase 4 — Brand workspace system
Desk, Campaigns, Creators, Contracts, Inbox.

### Phase 5 — Web marketing and authenticated web dashboards
Unify the web product around the new system.


## 11A) Recommended execution model for speed

This project should be run with parallel subagents/workstreams, not as one slow monolithic redesign task.

### Best split
- one workstream for design system and reusable components
- one for onboarding
- one for iOS Creator surfaces
- one for iOS Brand surfaces
- one for authenticated web dashboards
- one for public web marketing surfaces
- one for backend / contract verification
- one for QA / parity review

### Important rule
Parallelization should speed up production, but all workstreams must merge back into one coherent product system. That means shared tokens, shared component logic, and periodic reconciliation.

## 12) Updated conclusion

The current Cosign UI is not a failure of product thinking. It is a partially-realized product with meaningful structure that now needs a much stronger design execution layer.

The right move is not to tear out product scope. The right move is to preserve the substance and rebuild the presentation, prioritization, and emotional quality of the experience.

That means:
- keep the product map
- keep the roles
- keep the nav destinations
- keep the onboarding content requirements
- redesign the experience aggressively
- establish a premium visual system
- use mockups as a control mechanism before implementation

