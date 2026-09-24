# DESIGN_PARITY — Native iOS and Web Visual Contract

## Governing rule

The approved prototype/walkthrough is the visual and information-hierarchy baseline. Preserve approximately 99% of the concept. Native adaptation is allowed for safe areas, accessibility, keyboard behavior, standard navigation, platform controls, responsive web layout, security states, and newer founder decisions. Do not use the rebuild as permission to redesign Cosign into a generic SaaS dashboard.

## Core visual language

- Lilac/purple remains the signature action family.
- Light mode uses warm off-white/white surfaces with lavender accents and near-black text.
- Dark mode is intentionally designed, not a color inversion.
- Type mood from the prototype is preserved unless licensing/system rendering requires a compatible substitute.
- Use modern selective tactile depth: important CTA, feature moment, rank/reward art, or hero card. Do not turn every control into a raised bubble.
- Person imagery is circular. Brand logo is a real brand mark/placeholder, never the words TikTok Shop/UGC/Meta acting as a fake logo.
- Shop/UGC/Meta are clearly distinguishable through a consistent type badge/accent and wording, not tiny gray text alone.
- Bottom navigation must remain readable and safe-area correct. If six creator destinations cannot fit accessibly, preserve every destination while adapting the presentation rather than deleting features.
- No overlapping sticky headers, cards, bottom bars, keyboards, or sheets.
- Validation is calm and local. Never shake/reload/reset an entire form.

## Asset pack

The supplied `Cosign-Logo-Pack.zip` contains Cosign wordmarks, signature symbols, light/dark app-icon masters, portable UI icons, rank/quest/training artwork, and the fictional Lumen Skin demo logo. Use SVG/master assets where appropriate. Do not redistribute font files; the pack contains vectorized wordmark paths rather than fonts.

## Screen parity register

### ONB-001 — Intro / logo transition

- **Role/surface:** Shared
- **Entry:** First launch
- **Primary action:** Continue
- **Prototype reference:** 00-sign-in-welcome.jpg
- **Concept to preserve:** Opening slides and signature/logo transition; light-first opening; concise product value; no fake metrics.
- **May adapt:** native safe-area spacing, system sheets/navigation, accessibility scaling, loading/error surfaces, platform-auth controls, responsive web composition.
- **Must not adapt away:** the screen’s purpose, role visibility, core information hierarchy, locked founder behavior, category distinction, or approved terminology without a decision.
- **Review requirement:** compare implementation side-by-side against the closest walkthrough screenshot before marking visually complete.

### ONB-002 — Welcome / authentication

- **Role/surface:** Shared
- **Entry:** After intro or signed-out launch
- **Primary action:** Choose sign-in path
- **Prototype reference:** 00-sign-in-welcome.jpg
- **Concept to preserve:** Apple, Google, email, existing-account entry; Terms/Privacy links.
- **May adapt:** native safe-area spacing, system sheets/navigation, accessibility scaling, loading/error surfaces, platform-auth controls, responsive web composition.
- **Must not adapt away:** the screen’s purpose, role visibility, core information hierarchy, locked founder behavior, category distinction, or approved terminology without a decision.
- **Review requirement:** compare implementation side-by-side against the closest walkthrough screenshot before marking visually complete.

### ONB-003 — Role route choice

- **Role/surface:** Shared
- **Entry:** After auth/signup start
- **Primary action:** Creator signup or Brand signup
- **Prototype reference:** 01-onboarding-role-choice.jpg
- **Concept to preserve:** Routes into two separate role-specific flows; not a single mutable role form.
- **May adapt:** native safe-area spacing, system sheets/navigation, accessibility scaling, loading/error surfaces, platform-auth controls, responsive web composition.
- **Must not adapt away:** the screen’s purpose, role visibility, core information hierarchy, locked founder behavior, category distinction, or approved terminology without a decision.
- **Review requirement:** compare implementation side-by-side against the closest walkthrough screenshot before marking visually complete.

### ONB-004 — Appearance choice

- **Role/surface:** Shared
- **Entry:** Early onboarding
- **Primary action:** Continue
- **Prototype reference:** 02-onboarding-theme-light.jpg
- **Concept to preserve:** Light/dark previews; opening remains light until choice; persists to account settings.
- **May adapt:** native safe-area spacing, system sheets/navigation, accessibility scaling, loading/error surfaces, platform-auth controls, responsive web composition.
- **Must not adapt away:** the screen’s purpose, role visibility, core information hierarchy, locked founder behavior, category distinction, or approved terminology without a decision.
- **Review requirement:** compare implementation side-by-side against the closest walkthrough screenshot before marking visually complete.

### CON-ONB-001 — Creator identity and accounts

- **Role/surface:** Creator
- **Entry:** Creator signup
- **Primary action:** Continue
- **Prototype reference:** 05-creator-setup-step-1-top.jpg
- **Concept to preserve:** Name, unique handle, profile photo, account connections, another-account flow.
- **May adapt:** native safe-area spacing, system sheets/navigation, accessibility scaling, loading/error surfaces, platform-auth controls, responsive web composition.
- **Must not adapt away:** the screen’s purpose, role visibility, core information hierarchy, locked founder behavior, category distinction, or approved terminology without a decision.
- **Review requirement:** compare implementation side-by-side against the closest walkthrough screenshot before marking visually complete.

### CON-ONB-002 — Creator experience/interests

- **Role/surface:** Creator
- **Entry:** Creator onboarding
- **Primary action:** Continue
- **Prototype reference:** 04-creator-setup-step-1-lower.jpg
- **Concept to preserve:** Experience, campaign types wanted, optional intro/about.
- **May adapt:** native safe-area spacing, system sheets/navigation, accessibility scaling, loading/error surfaces, platform-auth controls, responsive web composition.
- **Must not adapt away:** the screen’s purpose, role visibility, core information hierarchy, locked founder behavior, category distinction, or approved terminology without a decision.
- **Review requirement:** compare implementation side-by-side against the closest walkthrough screenshot before marking visually complete.

### CON-ONB-003 — Creator niches/signature

- **Role/surface:** Creator
- **Entry:** Creator onboarding
- **Primary action:** Continue
- **Prototype reference:** 58-creator-onboarding-niches-signature.jpg
- **Concept to preserve:** 1–5 niches, 3–5 signature traits, stable checked-card UI.
- **May adapt:** native safe-area spacing, system sheets/navigation, accessibility scaling, loading/error surfaces, platform-auth controls, responsive web composition.
- **Must not adapt away:** the screen’s purpose, role visibility, core information hierarchy, locked founder behavior, category distinction, or approved terminology without a decision.
- **Review requirement:** compare implementation side-by-side against the closest walkthrough screenshot before marking visually complete.

### CON-ONB-004 — Creator work samples

- **Role/surface:** Creator
- **Entry:** Creator onboarding
- **Primary action:** Continue
- **Prototype reference:** 59-creator-onboarding-work-samples.jpg
- **Concept to preserve:** 3–6 representative examples/links; do not use raw view count as the primary brand quality signal.
- **May adapt:** native safe-area spacing, system sheets/navigation, accessibility scaling, loading/error surfaces, platform-auth controls, responsive web composition.
- **Must not adapt away:** the screen’s purpose, role visibility, core information hierarchy, locked founder behavior, category distinction, or approved terminology without a decision.
- **Review requirement:** compare implementation side-by-side against the closest walkthrough screenshot before marking visually complete.

### CON-ONB-005 — Creator setup review/complete

- **Role/surface:** Creator
- **Entry:** Creator onboarding
- **Primary action:** Open Desk
- **Prototype reference:** 60-creator-setup-complete.jpg
- **Concept to preserve:** Review persisted data then enter Creator Desk.
- **May adapt:** native safe-area spacing, system sheets/navigation, accessibility scaling, loading/error surfaces, platform-auth controls, responsive web composition.
- **Must not adapt away:** the screen’s purpose, role visibility, core information hierarchy, locked founder behavior, category distinction, or approved terminology without a decision.
- **Review requirement:** compare implementation side-by-side against the closest walkthrough screenshot before marking visually complete.

### BR-ONB-001 — Brand identity/company setup

- **Role/surface:** Brand
- **Entry:** Brand signup
- **Primary action:** Continue
- **Prototype reference:** 45-brand-setup-step-1-top.jpg
- **Concept to preserve:** Brand name, unique handle, logo, work email, website, years, industry, about.
- **May adapt:** native safe-area spacing, system sheets/navigation, accessibility scaling, loading/error surfaces, platform-auth controls, responsive web composition.
- **Must not adapt away:** the screen’s purpose, role visibility, core information hierarchy, locked founder behavior, category distinction, or approved terminology without a decision.
- **Review requirement:** compare implementation side-by-side against the closest walkthrough screenshot before marking visually complete.

### BR-ONB-002 — Brand campaign intent

- **Role/surface:** Brand
- **Entry:** Brand onboarding
- **Primary action:** Continue
- **Prototype reference:** 47-brand-setup-step-2-campaign-types.jpg
- **Concept to preserve:** Shop/UGC/Meta interests and partnership/success goal.
- **May adapt:** native safe-area spacing, system sheets/navigation, accessibility scaling, loading/error surfaces, platform-auth controls, responsive web composition.
- **Must not adapt away:** the screen’s purpose, role visibility, core information hierarchy, locked founder behavior, category distinction, or approved terminology without a decision.
- **Review requirement:** compare implementation side-by-side against the closest walkthrough screenshot before marking visually complete.

### BR-ONB-003 — Brand setup review/complete

- **Role/surface:** Brand
- **Entry:** Brand onboarding
- **Primary action:** Open Desk
- **Prototype reference:** 48-brand-setup-complete.jpg
- **Concept to preserve:** Create clean brand workspace and enter Brand Desk.
- **May adapt:** native safe-area spacing, system sheets/navigation, accessibility scaling, loading/error surfaces, platform-auth controls, responsive web composition.
- **Must not adapt away:** the screen’s purpose, role visibility, core information hierarchy, locked founder behavior, category distinction, or approved terminology without a decision.
- **Review requirement:** compare implementation side-by-side against the closest walkthrough screenshot before marking visually complete.

### CR-001 — Desk

- **Role/surface:** Creator
- **Entry:** Creator bottom navigation
- **Primary action:** Open next action
- **Prototype reference:** 01-creator-desk.jpg
- **Concept to preserve:** Time-aware greeting, next small win, wallet/earnings summary, open work and relevant campaigns.
- **May adapt:** native safe-area spacing, system sheets/navigation, accessibility scaling, loading/error surfaces, platform-auth controls, responsive web composition.
- **Must not adapt away:** the screen’s purpose, role visibility, core information hierarchy, locked founder behavior, category distinction, or approved terminology without a decision.
- **Review requirement:** compare implementation side-by-side against the closest walkthrough screenshot before marking visually complete.

### CR-002 — Board

- **Role/surface:** Creator
- **Entry:** Creator bottom navigation
- **Primary action:** Open campaign
- **Prototype reference:** 02-creator-campaign-board.jpg
- **Concept to preserve:** Search/filter Shop/UGC/Meta listings.
- **May adapt:** native safe-area spacing, system sheets/navigation, accessibility scaling, loading/error surfaces, platform-auth controls, responsive web composition.
- **Must not adapt away:** the screen’s purpose, role visibility, core information hierarchy, locked founder behavior, category distinction, or approved terminology without a decision.
- **Review requirement:** compare implementation side-by-side against the closest walkthrough screenshot before marking visually complete.

### CR-003 — Campaign detail

- **Role/surface:** Creator
- **Entry:** Board listing
- **Primary action:** Apply
- **Prototype reference:** 03-tiktok-shop-campaign-detail.jpg
- **Concept to preserve:** Brand identity, deal type, pay, brief, deliverables, examples; Shop product media.
- **May adapt:** native safe-area spacing, system sheets/navigation, accessibility scaling, loading/error surfaces, platform-auth controls, responsive web composition.
- **Must not adapt away:** the screen’s purpose, role visibility, core information hierarchy, locked founder behavior, category distinction, or approved terminology without a decision.
- **Review requirement:** compare implementation side-by-side against the closest walkthrough screenshot before marking visually complete.

### CR-004 — Application

- **Role/surface:** Creator
- **Entry:** Campaign detail
- **Primary action:** Submit application
- **Prototype reference:** 04-tiktok-shop-application-view.jpg
- **Concept to preserve:** Eligible account choice, optional pitch, one-time acknowledgment; no ongoing pending/passed creator tracker.
- **May adapt:** native safe-area spacing, system sheets/navigation, accessibility scaling, loading/error surfaces, platform-auth controls, responsive web composition.
- **Must not adapt away:** the screen’s purpose, role visibility, core information hierarchy, locked founder behavior, category distinction, or approved terminology without a decision.
- **Review requirement:** compare implementation side-by-side against the closest walkthrough screenshot before marking visually complete.

### CR-005 — Deals

- **Role/surface:** Creator
- **Entry:** Creator bottom navigation
- **Primary action:** Open accepted work
- **Prototype reference:** 09-creator-deals-empty.jpg
- **Concept to preserve:** Accepted/brand-initiated offers, active work, contracts, review/payment, completed; no pending applications.
- **May adapt:** native safe-area spacing, system sheets/navigation, accessibility scaling, loading/error surfaces, platform-auth controls, responsive web composition.
- **Must not adapt away:** the screen’s purpose, role visibility, core information hierarchy, locked founder behavior, category distinction, or approved terminology without a decision.
- **Review requirement:** compare implementation side-by-side against the closest walkthrough screenshot before marking visually complete.

### CR-006 — Deal workspace

- **Role/surface:** Creator
- **Entry:** Deals card
- **Primary action:** Continue work
- **Prototype reference:** 40-brand-conversation-and-workspace.jpg
- **Concept to preserve:** Shared brief/terms, deliverables, contract, chat, analytics, payment, closeout.
- **May adapt:** native safe-area spacing, system sheets/navigation, accessibility scaling, loading/error surfaces, platform-auth controls, responsive web composition.
- **Must not adapt away:** the screen’s purpose, role visibility, core information hierarchy, locked founder behavior, category distinction, or approved terminology without a decision.
- **Review requirement:** compare implementation side-by-side against the closest walkthrough screenshot before marking visually complete.

### CR-007 — Deliverable detail

- **Role/surface:** Creator
- **Entry:** Deal workspace
- **Primary action:** Submit/replace link
- **Prototype reference:** 40-brand-conversation-and-workspace.jpg
- **Concept to preserve:** Per-deliverable versioned links and approval state.
- **May adapt:** native safe-area spacing, system sheets/navigation, accessibility scaling, loading/error surfaces, platform-auth controls, responsive web composition.
- **Must not adapt away:** the screen’s purpose, role visibility, core information hierarchy, locked founder behavior, category distinction, or approved terminology without a decision.
- **Review requirement:** compare implementation side-by-side against the closest walkthrough screenshot before marking visually complete.

### CR-008 — Contract review/sign

- **Role/surface:** Creator
- **Entry:** Deal/notification
- **Primary action:** Sign
- **Prototype reference:** 38-brand-contract-template-editor.jpg
- **Concept to preserve:** Generated contract, typed signature/initials + date, version and audit trail.
- **May adapt:** native safe-area spacing, system sheets/navigation, accessibility scaling, loading/error surfaces, platform-auth controls, responsive web composition.
- **Must not adapt away:** the screen’s purpose, role visibility, core information hierarchy, locked founder behavior, category distinction, or approved terminology without a decision.
- **Review requirement:** compare implementation side-by-side against the closest walkthrough screenshot before marking visually complete.

### CR-009 — Wallet

- **Role/surface:** Creator
- **Entry:** Office/Desk
- **Primary action:** Withdraw
- **Prototype reference:** 14-creator-wallet.jpg
- **Concept to preserve:** Available, pending, lifetime, transactions, withdrawal history, $15 minimum.
- **May adapt:** native safe-area spacing, system sheets/navigation, accessibility scaling, loading/error surfaces, platform-auth controls, responsive web composition.
- **Must not adapt away:** the screen’s purpose, role visibility, core information hierarchy, locked founder behavior, category distinction, or approved terminology without a decision.
- **Review requirement:** compare implementation side-by-side against the closest walkthrough screenshot before marking visually complete.

### CR-010 — Training

- **Role/surface:** Creator
- **Entry:** Creator bottom navigation
- **Primary action:** None / coming soon
- **Prototype reference:** 10-creator-training-locked.jpg
- **Concept to preserve:** Locked polished page until curriculum exists.
- **May adapt:** native safe-area spacing, system sheets/navigation, accessibility scaling, loading/error surfaces, platform-auth controls, responsive web composition.
- **Must not adapt away:** the screen’s purpose, role visibility, core information hierarchy, locked founder behavior, category distinction, or approved terminology without a decision.
- **Review requirement:** compare implementation side-by-side against the closest walkthrough screenshot before marking visually complete.

### CR-011 — Office

- **Role/surface:** Creator
- **Entry:** Creator bottom navigation
- **Primary action:** Open profile/quest/wallet
- **Prototype reference:** 11-creator-office-quests.jpg
- **Concept to preserve:** Rank, credits, track record, quests, profile, wallet, settings entry.
- **May adapt:** native safe-area spacing, system sheets/navigation, accessibility scaling, loading/error surfaces, platform-auth controls, responsive web composition.
- **Must not adapt away:** the screen’s purpose, role visibility, core information hierarchy, locked founder behavior, category distinction, or approved terminology without a decision.
- **Review requirement:** compare implementation side-by-side against the closest walkthrough screenshot before marking visually complete.

### CR-012 — Rank path

- **Role/surface:** Creator
- **Entry:** Office
- **Primary action:** Review progress
- **Prototype reference:** 12-creator-rank-path-top.jpg
- **Concept to preserve:** Current ladder/progress and unlocks; final top two invite-only-campaign rank names/thresholds remain open.
- **May adapt:** native safe-area spacing, system sheets/navigation, accessibility scaling, loading/error surfaces, platform-auth controls, responsive web composition.
- **Must not adapt away:** the screen’s purpose, role visibility, core information hierarchy, locked founder behavior, category distinction, or approved terminology without a decision.
- **Review requirement:** compare implementation side-by-side against the closest walkthrough screenshot before marking visually complete.

### CR-013 — Full quest list

- **Role/surface:** Creator
- **Entry:** Desk/Office
- **Primary action:** Open quest
- **Prototype reference:** 11-creator-office-quests.jpg
- **Concept to preserve:** 3–4 daily quests, exact progress, one award per target.
- **May adapt:** native safe-area spacing, system sheets/navigation, accessibility scaling, loading/error surfaces, platform-auth controls, responsive web composition.
- **Must not adapt away:** the screen’s purpose, role visibility, core information hierarchy, locked founder behavior, category distinction, or approved terminology without a decision.
- **Review requirement:** compare implementation side-by-side against the closest walkthrough screenshot before marking visually complete.

### CR-014 — Community — Friends

- **Role/surface:** Creator
- **Entry:** Community tab
- **Primary action:** Open/request friend
- **Prototype reference:** 15-creator-community-friends-top.jpg
- **Concept to preserve:** Search, incoming/sent requests, friends, friend profiles.
- **May adapt:** native safe-area spacing, system sheets/navigation, accessibility scaling, loading/error surfaces, platform-auth controls, responsive web composition.
- **Must not adapt away:** the screen’s purpose, role visibility, core information hierarchy, locked founder behavior, category distinction, or approved terminology without a decision.
- **Review requirement:** compare implementation side-by-side against the closest walkthrough screenshot before marking visually complete.

### CR-015 — Friend profile

- **Role/surface:** Creator
- **Entry:** Friend row/request
- **Primary action:** Message
- **Prototype reference:** 25-friend-profile-details.jpg
- **Concept to preserve:** Public details, featured data, friendship state, consented analytics only.
- **May adapt:** native safe-area spacing, system sheets/navigation, accessibility scaling, loading/error surfaces, platform-auth controls, responsive web composition.
- **Must not adapt away:** the screen’s purpose, role visibility, core information hierarchy, locked founder behavior, category distinction, or approved terminology without a decision.
- **Review requirement:** compare implementation side-by-side against the closest walkthrough screenshot before marking visually complete.

### CR-016 — Friend shared analytics

- **Role/surface:** Creator
- **Entry:** Friend profile
- **Primary action:** Back
- **Prototype reference:** 17-friend-shared-analytics.jpg
- **Concept to preserve:** Only metrics explicitly shared with that friend.
- **May adapt:** native safe-area spacing, system sheets/navigation, accessibility scaling, loading/error surfaces, platform-auth controls, responsive web composition.
- **Must not adapt away:** the screen’s purpose, role visibility, core information hierarchy, locked founder behavior, category distinction, or approved terminology without a decision.
- **Review requirement:** compare implementation side-by-side against the closest walkthrough screenshot before marking visually complete.

### CR-017 — Friend 1:1 chat

- **Role/surface:** Creator
- **Entry:** Friend profile/list
- **Primary action:** Send
- **Prototype reference:** 18-friend-one-to-one-chat.jpg
- **Concept to preserve:** Persistent private creator-to-creator thread.
- **May adapt:** native safe-area spacing, system sheets/navigation, accessibility scaling, loading/error surfaces, platform-auth controls, responsive web composition.
- **Must not adapt away:** the screen’s purpose, role visibility, core information hierarchy, locked founder behavior, category distinction, or approved terminology without a decision.
- **Review requirement:** compare implementation side-by-side against the closest walkthrough screenshot before marking visually complete.

### CR-018 — Community — Circles

- **Role/surface:** Creator
- **Entry:** Community tab switch
- **Primary action:** Open/join/create
- **Prototype reference:** 19-creator-circles-overview.jpg
- **Concept to preserve:** Directory, rank gates, membership/invite state.
- **May adapt:** native safe-area spacing, system sheets/navigation, accessibility scaling, loading/error surfaces, platform-auth controls, responsive web composition.
- **Must not adapt away:** the screen’s purpose, role visibility, core information hierarchy, locked founder behavior, category distinction, or approved terminology without a decision.
- **Review requirement:** compare implementation side-by-side against the closest walkthrough screenshot before marking visually complete.

### CR-019 — Create Circle

- **Role/surface:** Creator
- **Entry:** Circles
- **Primary action:** Create
- **Prototype reference:** 20-create-circle-form.jpg
- **Concept to preserve:** Name, focus/Other, description, privacy/invitation; friend/invite rules.
- **May adapt:** native safe-area spacing, system sheets/navigation, accessibility scaling, loading/error surfaces, platform-auth controls, responsive web composition.
- **Must not adapt away:** the screen’s purpose, role visibility, core information hierarchy, locked founder behavior, category distinction, or approved terminology without a decision.
- **Review requirement:** compare implementation side-by-side against the closest walkthrough screenshot before marking visually complete.

### CR-020 — Circle room

- **Role/surface:** Creator
- **Entry:** Joined circle
- **Primary action:** Post/read
- **Prototype reference:** 23-circle-main-chat.jpg
- **Concept to preserve:** Announcements, main chat, optional channels, member actions.
- **May adapt:** native safe-area spacing, system sheets/navigation, accessibility scaling, loading/error surfaces, platform-auth controls, responsive web composition.
- **Must not adapt away:** the screen’s purpose, role visibility, core information hierarchy, locked founder behavior, category distinction, or approved terminology without a decision.
- **Review requirement:** compare implementation side-by-side against the closest walkthrough screenshot before marking visually complete.

### CR-021 — Creator notifications

- **Role/surface:** Creator
- **Entry:** Header bell
- **Primary action:** Open event
- **Prototype reference:** 24-creator-notifications.jpg
- **Concept to preserve:** Role-specific notification center with deep links.
- **May adapt:** native safe-area spacing, system sheets/navigation, accessibility scaling, loading/error surfaces, platform-auth controls, responsive web composition.
- **Must not adapt away:** the screen’s purpose, role visibility, core information hierarchy, locked founder behavior, category distinction, or approved terminology without a decision.
- **Review requirement:** compare implementation side-by-side against the closest walkthrough screenshot before marking visually complete.

### CR-022 — Edit creator profile

- **Role/surface:** Creator
- **Entry:** Header avatar
- **Primary action:** Save
- **Prototype reference:** 26-creator-profile-settings-top.jpg
- **Concept to preserve:** Single unified profile/settings area.
- **May adapt:** native safe-area spacing, system sheets/navigation, accessibility scaling, loading/error surfaces, platform-auth controls, responsive web composition.
- **Must not adapt away:** the screen’s purpose, role visibility, core information hierarchy, locked founder behavior, category distinction, or approved terminology without a decision.
- **Review requirement:** compare implementation side-by-side against the closest walkthrough screenshot before marking visually complete.

### CR-023 — Creative Signature editor

- **Role/surface:** Creator
- **Entry:** Edit profile
- **Primary action:** Save
- **Prototype reference:** 28-creator-profile-signature-settings.jpg
- **Concept to preserve:** 3–5 traits, stable count, niche/signature visual consistency.
- **May adapt:** native safe-area spacing, system sheets/navigation, accessibility scaling, loading/error surfaces, platform-auth controls, responsive web composition.
- **Must not adapt away:** the screen’s purpose, role visibility, core information hierarchy, locked founder behavior, category distinction, or approved terminology without a decision.
- **Review requirement:** compare implementation side-by-side against the closest walkthrough screenshot before marking visually complete.

### CR-024 — Connected/featured accounts

- **Role/surface:** Creator
- **Entry:** Edit profile
- **Primary action:** Connect/reconnect/remove
- **Prototype reference:** 29-creator-profile-account-settings.jpg
- **Concept to preserve:** Connected accounts vs featured accounts vs deal-tracking accounts remain distinct.
- **May adapt:** native safe-area spacing, system sheets/navigation, accessibility scaling, loading/error surfaces, platform-auth controls, responsive web composition.
- **Must not adapt away:** the screen’s purpose, role visibility, core information hierarchy, locked founder behavior, category distinction, or approved terminology without a decision.
- **Review requirement:** compare implementation side-by-side against the closest walkthrough screenshot before marking visually complete.

### CR-025 — Contact support

- **Role/surface:** Creator
- **Entry:** Settings
- **Primary action:** Send/open support
- **Prototype reference:** 30-contact-support.jpg
- **Concept to preserve:** Real support route when configured.
- **May adapt:** native safe-area spacing, system sheets/navigation, accessibility scaling, loading/error surfaces, platform-auth controls, responsive web composition.
- **Must not adapt away:** the screen’s purpose, role visibility, core information hierarchy, locked founder behavior, category distinction, or approved terminology without a decision.
- **Review requirement:** compare implementation side-by-side against the closest walkthrough screenshot before marking visually complete.

### CR-026 — Report a bug

- **Role/surface:** Creator
- **Entry:** Settings
- **Primary action:** Submit
- **Prototype reference:** 31-report-a-bug-form.jpg
- **Concept to preserve:** Short report, optional context/screenshot, ticket receipt.
- **May adapt:** native safe-area spacing, system sheets/navigation, accessibility scaling, loading/error surfaces, platform-auth controls, responsive web composition.
- **Must not adapt away:** the screen’s purpose, role visibility, core information hierarchy, locked founder behavior, category distinction, or approved terminology without a decision.
- **Review requirement:** compare implementation side-by-side against the closest walkthrough screenshot before marking visually complete.

### BR-001 — Desk

- **Role/surface:** Brand
- **Entry:** Brand bottom navigation
- **Primary action:** Open priority
- **Prototype reference:** 32-brand-desk.jpg
- **Concept to preserve:** Campaign summaries by type, current priorities, applicants/contracts/deliverables/payments.
- **May adapt:** native safe-area spacing, system sheets/navigation, accessibility scaling, loading/error surfaces, platform-auth controls, responsive web composition.
- **Must not adapt away:** the screen’s purpose, role visibility, core information hierarchy, locked founder behavior, category distinction, or approved terminology without a decision.
- **Review requirement:** compare implementation side-by-side against the closest walkthrough screenshot before marking visually complete.

### BR-002 — Campaigns

- **Role/surface:** Brand
- **Entry:** Brand bottom navigation
- **Primary action:** Manage/create
- **Prototype reference:** 33-brand-campaigns-list.jpg
- **Concept to preserve:** One active public listing per category at launch; private invite-only campaign capability is separate.
- **May adapt:** native safe-area spacing, system sheets/navigation, accessibility scaling, loading/error surfaces, platform-auth controls, responsive web composition.
- **Must not adapt away:** the screen’s purpose, role visibility, core information hierarchy, locked founder behavior, category distinction, or approved terminology without a decision.
- **Review requirement:** compare implementation side-by-side against the closest walkthrough screenshot before marking visually complete.

### BR-003 — TikTok Shop campaign editor

- **Role/surface:** Brand
- **Entry:** Campaigns
- **Primary action:** Publish/save
- **Prototype reference:** 49-brand-tiktok-shop-product-photos.jpg
- **Concept to preserve:** 3–10 product images, optional product video, common campaign fields, examples.
- **May adapt:** native safe-area spacing, system sheets/navigation, accessibility scaling, loading/error surfaces, platform-auth controls, responsive web composition.
- **Must not adapt away:** the screen’s purpose, role visibility, core information hierarchy, locked founder behavior, category distinction, or approved terminology without a decision.
- **Review requirement:** compare implementation side-by-side against the closest walkthrough screenshot before marking visually complete.

### BR-004 — UGC campaign editor

- **Role/surface:** Brand
- **Entry:** Campaigns
- **Primary action:** Publish/save
- **Prototype reference:** 52-brand-ugc-campaign-editor.jpg
- **Concept to preserve:** UGC scope, account/posting model, rights, examples; no Shop product-image requirement.
- **May adapt:** native safe-area spacing, system sheets/navigation, accessibility scaling, loading/error surfaces, platform-auth controls, responsive web composition.
- **Must not adapt away:** the screen’s purpose, role visibility, core information hierarchy, locked founder behavior, category distinction, or approved terminology without a decision.
- **Review requirement:** compare implementation side-by-side against the closest walkthrough screenshot before marking visually complete.

### BR-005 — Meta Ads campaign editor

- **Role/surface:** Brand
- **Entry:** Campaigns
- **Primary action:** Publish/save
- **Prototype reference:** 55-brand-meta-ads-editor.jpg
- **Concept to preserve:** Creative, ad usage/permission, budget/goal fields, examples; no Shop product-image requirement.
- **May adapt:** native safe-area spacing, system sheets/navigation, accessibility scaling, loading/error surfaces, platform-auth controls, responsive web composition.
- **Must not adapt away:** the screen’s purpose, role visibility, core information hierarchy, locked founder behavior, category distinction, or approved terminology without a decision.
- **Review requirement:** compare implementation side-by-side against the closest walkthrough screenshot before marking visually complete.

### BR-006 — Creators / Applicants

- **Role/surface:** Brand
- **Entry:** Brand bottom navigation
- **Primary action:** Open applicant
- **Prototype reference:** 35-brand-applicants-review.jpg
- **Concept to preserve:** Grouped/filterable applicants with relevant creator evidence.
- **May adapt:** native safe-area spacing, system sheets/navigation, accessibility scaling, loading/error surfaces, platform-auth controls, responsive web composition.
- **Must not adapt away:** the screen’s purpose, role visibility, core information hierarchy, locked founder behavior, category distinction, or approved terminology without a decision.
- **Review requirement:** compare implementation side-by-side against the closest walkthrough screenshot before marking visually complete.

### BR-007 — Creator professional profile

- **Role/surface:** Brand
- **Entry:** Applicant/discovery
- **Primary action:** Accept/pass/reach out
- **Prototype reference:** 36-brand-creator-profile-detail.jpg
- **Concept to preserve:** Professional creator view distinct from friend profile.
- **May adapt:** native safe-area spacing, system sheets/navigation, accessibility scaling, loading/error surfaces, platform-auth controls, responsive web composition.
- **Must not adapt away:** the screen’s purpose, role visibility, core information hierarchy, locked founder behavior, category distinction, or approved terminology without a decision.
- **Review requirement:** compare implementation side-by-side against the closest walkthrough screenshot before marking visually complete.

### BR-008 — Contracts

- **Role/surface:** Brand
- **Entry:** Brand bottom navigation
- **Primary action:** Open/send contract
- **Prototype reference:** 37-brand-contracts-and-payouts.jpg
- **Concept to preserve:** Templates, sent/sign states, archive, payment obligations.
- **May adapt:** native safe-area spacing, system sheets/navigation, accessibility scaling, loading/error surfaces, platform-auth controls, responsive web composition.
- **Must not adapt away:** the screen’s purpose, role visibility, core information hierarchy, locked founder behavior, category distinction, or approved terminology without a decision.
- **Review requirement:** compare implementation side-by-side against the closest walkthrough screenshot before marking visually complete.

### BR-009 — Contract editor

- **Role/surface:** Brand
- **Entry:** Contracts/accepted creator
- **Primary action:** Send for signature
- **Prototype reference:** 38-brand-contract-template-editor.jpg
- **Concept to preserve:** Built-in generated template, deal terms, versioning, under-one-minute creator signing target.
- **May adapt:** native safe-area spacing, system sheets/navigation, accessibility scaling, loading/error surfaces, platform-auth controls, responsive web composition.
- **Must not adapt away:** the screen’s purpose, role visibility, core information hierarchy, locked founder behavior, category distinction, or approved terminology without a decision.
- **Review requirement:** compare implementation side-by-side against the closest walkthrough screenshot before marking visually complete.

### BR-010 — Inbox

- **Role/surface:** Brand
- **Entry:** Brand bottom navigation
- **Primary action:** Open room/thread
- **Prototype reference:** 39-brand-campaign-inbox.jpg
- **Concept to preserve:** Grouped by campaign, shared room vs private creator 1:1.
- **May adapt:** native safe-area spacing, system sheets/navigation, accessibility scaling, loading/error surfaces, platform-auth controls, responsive web composition.
- **Must not adapt away:** the screen’s purpose, role visibility, core information hierarchy, locked founder behavior, category distinction, or approved terminology without a decision.
- **Review requirement:** compare implementation side-by-side against the closest walkthrough screenshot before marking visually complete.

### BR-011 — Campaign room

- **Role/surface:** Brand
- **Entry:** Inbox/campaign
- **Primary action:** Open brief/chat/channel
- **Prototype reference:** 40-brand-conversation-and-workspace.jpg
- **Concept to preserve:** Brief → Announcements → Main chat → optional channels; private 1:1 canonical link.
- **May adapt:** native safe-area spacing, system sheets/navigation, accessibility scaling, loading/error surfaces, platform-auth controls, responsive web composition.
- **Must not adapt away:** the screen’s purpose, role visibility, core information hierarchy, locked founder behavior, category distinction, or approved terminology without a decision.
- **Review requirement:** compare implementation side-by-side against the closest walkthrough screenshot before marking visually complete.

### BR-012 — Campaign private creator chat

- **Role/surface:** Brand
- **Entry:** Inbox/campaign room
- **Primary action:** Send
- **Prototype reference:** 40-brand-conversation-and-workspace.jpg
- **Concept to preserve:** Campaign-scoped private brand/creator thread; no analytics/payout controls inside chat.
- **May adapt:** native safe-area spacing, system sheets/navigation, accessibility scaling, loading/error surfaces, platform-auth controls, responsive web composition.
- **Must not adapt away:** the screen’s purpose, role visibility, core information hierarchy, locked founder behavior, category distinction, or approved terminology without a decision.
- **Review requirement:** compare implementation side-by-side against the closest walkthrough screenshot before marking visually complete.

### BR-013 — Payout obligation/history

- **Role/surface:** Brand
- **Entry:** Contracts/deal
- **Primary action:** Submit payment
- **Prototype reference:** 37-brand-contracts-and-payouts.jpg
- **Concept to preserve:** Contract/schedule-derived amount, payment state/history.
- **May adapt:** native safe-area spacing, system sheets/navigation, accessibility scaling, loading/error surfaces, platform-auth controls, responsive web composition.
- **Must not adapt away:** the screen’s purpose, role visibility, core information hierarchy, locked founder behavior, category distinction, or approved terminology without a decision.
- **Review requirement:** compare implementation side-by-side against the closest walkthrough screenshot before marking visually complete.

### BR-014 — Brand profile/settings

- **Role/surface:** Brand
- **Entry:** Header logo
- **Primary action:** Save
- **Prototype reference:** 41-brand-profile-settings-top.jpg
- **Concept to preserve:** Company identity, contact, business details, preferences, theme, notifications, support.
- **May adapt:** native safe-area spacing, system sheets/navigation, accessibility scaling, loading/error surfaces, platform-auth controls, responsive web composition.
- **Must not adapt away:** the screen’s purpose, role visibility, core information hierarchy, locked founder behavior, category distinction, or approved terminology without a decision.
- **Review requirement:** compare implementation side-by-side against the closest walkthrough screenshot before marking visually complete.

### BR-015 — Team members

- **Role/surface:** Brand
- **Entry:** Brand settings
- **Primary action:** Invite/manage
- **Prototype reference:** 42-brand-settings-business-and-controls.jpg
- **Concept to preserve:** Workspace membership and future capability-based permissions; exact staff/team powers remain open.
- **May adapt:** native safe-area spacing, system sheets/navigation, accessibility scaling, loading/error surfaces, platform-auth controls, responsive web composition.
- **Must not adapt away:** the screen’s purpose, role visibility, core information hierarchy, locked founder behavior, category distinction, or approved terminology without a decision.
- **Review requirement:** compare implementation side-by-side against the closest walkthrough screenshot before marking visually complete.

### BR-016 — Billing/funding

- **Role/surface:** Brand
- **Entry:** Brand settings/Contracts
- **Primary action:** Configure funding
- **Prototype reference:** 65-brand-billing-no-subscription.jpg
- **Concept to preserve:** No launch subscription; campaign funding/payment provider remains abstract until selected.
- **May adapt:** native safe-area spacing, system sheets/navigation, accessibility scaling, loading/error surfaces, platform-auth controls, responsive web composition.
- **Must not adapt away:** the screen’s purpose, role visibility, core information hierarchy, locked founder behavior, category distinction, or approved terminology without a decision.
- **Review requirement:** compare implementation side-by-side against the closest walkthrough screenshot before marking visually complete.

### SH-001 — Public creator profile

- **Role/surface:** Shared
- **Entry:** Board/discovery/profile link
- **Primary action:** Role-appropriate action
- **Prototype reference:** 36-brand-creator-profile-detail.jpg
- **Concept to preserve:** Creator-selected public identity, portfolio, signature, featured accounts and allowed results.
- **May adapt:** native safe-area spacing, system sheets/navigation, accessibility scaling, loading/error surfaces, platform-auth controls, responsive web composition.
- **Must not adapt away:** the screen’s purpose, role visibility, core information hierarchy, locked founder behavior, category distinction, or approved terminology without a decision.
- **Review requirement:** compare implementation side-by-side against the closest walkthrough screenshot before marking visually complete.

### SH-002 — Public brand profile

- **Role/surface:** Shared
- **Entry:** Campaign/detail
- **Primary action:** View campaigns
- **Prototype reference:** 34-brand-tiktok-shop-campaign-detail.jpg
- **Concept to preserve:** Brand identity, description, public campaigns, real feedback/trust state.
- **May adapt:** native safe-area spacing, system sheets/navigation, accessibility scaling, loading/error surfaces, platform-auth controls, responsive web composition.
- **Must not adapt away:** the screen’s purpose, role visibility, core information hierarchy, locked founder behavior, category distinction, or approved terminology without a decision.
- **Review requirement:** compare implementation side-by-side against the closest walkthrough screenshot before marking visually complete.

### SH-003 — Notification center

- **Role/surface:** Shared
- **Entry:** Header bell
- **Primary action:** Deep link
- **Prototype reference:** 24-creator-notifications.jpg
- **Concept to preserve:** Unread/read, actor/campaign context, exact destination.
- **May adapt:** native safe-area spacing, system sheets/navigation, accessibility scaling, loading/error surfaces, platform-auth controls, responsive web composition.
- **Must not adapt away:** the screen’s purpose, role visibility, core information hierarchy, locked founder behavior, category distinction, or approved terminology without a decision.
- **Review requirement:** compare implementation side-by-side against the closest walkthrough screenshot before marking visually complete.

### SH-004 — Appearance settings

- **Role/surface:** Shared
- **Entry:** Settings
- **Primary action:** Apply theme
- **Prototype reference:** 03-onboarding-theme-dark.jpg
- **Concept to preserve:** Account theme choice; no flash/overlap.
- **May adapt:** native safe-area spacing, system sheets/navigation, accessibility scaling, loading/error surfaces, platform-auth controls, responsive web composition.
- **Must not adapt away:** the screen’s purpose, role visibility, core information hierarchy, locked founder behavior, category distinction, or approved terminology without a decision.
- **Review requirement:** compare implementation side-by-side against the closest walkthrough screenshot before marking visually complete.

### SH-005 — Account/security settings

- **Role/surface:** Shared
- **Entry:** Settings
- **Primary action:** Manage account
- **Prototype reference:** 64-brand-settings-controls.jpg
- **Concept to preserve:** Sign out, recovery, deletion/export, security actions.
- **May adapt:** native safe-area spacing, system sheets/navigation, accessibility scaling, loading/error surfaces, platform-auth controls, responsive web composition.
- **Must not adapt away:** the screen’s purpose, role visibility, core information hierarchy, locked founder behavior, category distinction, or approved terminology without a decision.
- **Review requirement:** compare implementation side-by-side against the closest walkthrough screenshot before marking visually complete.

### ST-001 — Staff preview switch

- **Role/surface:** Staff
- **Entry:** Authorized staff header
- **Primary action:** Switch view
- **Prototype reference:** 43-onboarding-brand-or-creator.jpg
- **Concept to preserve:** Staff-only top-right creator/brand preview switch; regular users never see.
- **May adapt:** native safe-area spacing, system sheets/navigation, accessibility scaling, loading/error surfaces, platform-auth controls, responsive web composition.
- **Must not adapt away:** the screen’s purpose, role visibility, core information hierarchy, locked founder behavior, category distinction, or approved terminology without a decision.
- **Review requirement:** compare implementation side-by-side against the closest walkthrough screenshot before marking visually complete.

### ST-002 — Operator console

- **Role/surface:** Staff
- **Entry:** Private website
- **Primary action:** Investigate/action
- **Prototype reference:** No direct screenshot; derive from approved product language and shared tokens.
- **Concept to preserve:** Support, moderation, reports, integration failures, payment states, audit.
- **May adapt:** native safe-area spacing, system sheets/navigation, accessibility scaling, loading/error surfaces, platform-auth controls, responsive web composition.
- **Must not adapt away:** the screen’s purpose, role visibility, core information hierarchy, locked founder behavior, category distinction, or approved terminology without a decision.
- **Review requirement:** compare implementation side-by-side against the closest walkthrough screenshot before marking visually complete.

### WEB-001 — Marketing home

- **Role/surface:** Public web
- **Entry:** Public URL
- **Primary action:** Choose creator/brand/signup
- **Prototype reference:** No direct screenshot; derive from approved product language and shared tokens.
- **Concept to preserve:** Cosign value proposition and approved public claims.
- **May adapt:** native safe-area spacing, system sheets/navigation, accessibility scaling, loading/error surfaces, platform-auth controls, responsive web composition.
- **Must not adapt away:** the screen’s purpose, role visibility, core information hierarchy, locked founder behavior, category distinction, or approved terminology without a decision.
- **Review requirement:** compare implementation side-by-side against the closest walkthrough screenshot before marking visually complete.

### WEB-002 — Creators landing

- **Role/surface:** Public web
- **Entry:** Public URL
- **Primary action:** Join/waitlist/signup
- **Prototype reference:** No direct screenshot; derive from approved product language and shared tokens.
- **Concept to preserve:** Creator value, Shop/UGC/Meta overview, product screenshots.
- **May adapt:** native safe-area spacing, system sheets/navigation, accessibility scaling, loading/error surfaces, platform-auth controls, responsive web composition.
- **Must not adapt away:** the screen’s purpose, role visibility, core information hierarchy, locked founder behavior, category distinction, or approved terminology without a decision.
- **Review requirement:** compare implementation side-by-side against the closest walkthrough screenshot before marking visually complete.

### WEB-003 — Brands landing

- **Role/surface:** Public web
- **Entry:** Public URL
- **Primary action:** Create brand account
- **Prototype reference:** No direct screenshot; derive from approved product language and shared tokens.
- **Concept to preserve:** Brand value and workflow.
- **May adapt:** native safe-area spacing, system sheets/navigation, accessibility scaling, loading/error surfaces, platform-auth controls, responsive web composition.
- **Must not adapt away:** the screen’s purpose, role visibility, core information hierarchy, locked founder behavior, category distinction, or approved terminology without a decision.
- **Review requirement:** compare implementation side-by-side against the closest walkthrough screenshot before marking visually complete.

### WEB-004 — How it works

- **Role/surface:** Public web
- **Entry:** Public URL
- **Primary action:** Explore/signup
- **Prototype reference:** No direct screenshot; derive from approved product language and shared tokens.
- **Concept to preserve:** Plain-language workflow without exposing private mechanics unnecessarily.
- **May adapt:** native safe-area spacing, system sheets/navigation, accessibility scaling, loading/error surfaces, platform-auth controls, responsive web composition.
- **Must not adapt away:** the screen’s purpose, role visibility, core information hierarchy, locked founder behavior, category distinction, or approved terminology without a decision.
- **Review requirement:** compare implementation side-by-side against the closest walkthrough screenshot before marking visually complete.

### WEB-005 — Support center/contact

- **Role/surface:** Public web
- **Entry:** Footer/settings
- **Primary action:** Contact support
- **Prototype reference:** No direct screenshot; derive from approved product language and shared tokens.
- **Concept to preserve:** Support contact, help entry, account deletion guidance.
- **May adapt:** native safe-area spacing, system sheets/navigation, accessibility scaling, loading/error surfaces, platform-auth controls, responsive web composition.
- **Must not adapt away:** the screen’s purpose, role visibility, core information hierarchy, locked founder behavior, category distinction, or approved terminology without a decision.
- **Review requirement:** compare implementation side-by-side against the closest walkthrough screenshot before marking visually complete.

### WEB-006 — Privacy Policy

- **Role/surface:** Public web
- **Entry:** Footer/signup
- **Primary action:** Read
- **Prototype reference:** No direct screenshot; derive from approved product language and shared tokens.
- **Concept to preserve:** Shared canonical privacy route.
- **May adapt:** native safe-area spacing, system sheets/navigation, accessibility scaling, loading/error surfaces, platform-auth controls, responsive web composition.
- **Must not adapt away:** the screen’s purpose, role visibility, core information hierarchy, locked founder behavior, category distinction, or approved terminology without a decision.
- **Review requirement:** compare implementation side-by-side against the closest walkthrough screenshot before marking visually complete.

### WEB-007 — Terms of Service

- **Role/surface:** Public web
- **Entry:** Footer/signup
- **Primary action:** Read
- **Prototype reference:** No direct screenshot; derive from approved product language and shared tokens.
- **Concept to preserve:** Shared canonical terms route.
- **May adapt:** native safe-area spacing, system sheets/navigation, accessibility scaling, loading/error surfaces, platform-auth controls, responsive web composition.
- **Must not adapt away:** the screen’s purpose, role visibility, core information hierarchy, locked founder behavior, category distinction, or approved terminology without a decision.
- **Review requirement:** compare implementation side-by-side against the closest walkthrough screenshot before marking visually complete.

### WEB-008 — Community Guidelines

- **Role/surface:** Public web
- **Entry:** Footer/community
- **Primary action:** Read
- **Prototype reference:** No direct screenshot; derive from approved product language and shared tokens.
- **Concept to preserve:** Conduct, content, reporting expectations.
- **May adapt:** native safe-area spacing, system sheets/navigation, accessibility scaling, loading/error surfaces, platform-auth controls, responsive web composition.
- **Must not adapt away:** the screen’s purpose, role visibility, core information hierarchy, locked founder behavior, category distinction, or approved terminology without a decision.
- **Review requirement:** compare implementation side-by-side against the closest walkthrough screenshot before marking visually complete.

### WEB-009 — Creator web workspace

- **Role/surface:** Authenticated web
- **Entry:** Sign in
- **Primary action:** Use web companion
- **Prototype reference:** No direct screenshot; derive from approved product language and shared tokens.
- **Concept to preserve:** Shared backend; prioritize parity for core workflows while mobile remains creator-first.
- **May adapt:** native safe-area spacing, system sheets/navigation, accessibility scaling, loading/error surfaces, platform-auth controls, responsive web composition.
- **Must not adapt away:** the screen’s purpose, role visibility, core information hierarchy, locked founder behavior, category distinction, or approved terminology without a decision.
- **Review requirement:** compare implementation side-by-side against the closest walkthrough screenshot before marking visually complete.

### WEB-010 — Brand web workspace

- **Role/surface:** Authenticated web
- **Entry:** Sign in
- **Primary action:** Manage campaign
- **Prototype reference:** No direct screenshot; derive from approved product language and shared tokens.
- **Concept to preserve:** Desktop-friendly campaign/applicant/contract/inbox/analytics experience on shared records.
- **May adapt:** native safe-area spacing, system sheets/navigation, accessibility scaling, loading/error surfaces, platform-auth controls, responsive web composition.
- **Must not adapt away:** the screen’s purpose, role visibility, core information hierarchy, locked founder behavior, category distinction, or approved terminology without a decision.
- **Review requirement:** compare implementation side-by-side against the closest walkthrough screenshot before marking visually complete.
