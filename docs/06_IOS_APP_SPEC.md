# IOS_APP_SPEC

Native SwiftUI specification for the iOS app. Preserve design parity while replacing prototype-local behavior with real shared services.

## Navigation

Creator: Desk, Board, Community, Deals, Training, Office. Brand: Desk, Campaigns, Creators, Contracts, Inbox. Staff-only preview switch may change which workspace shell is shown. Regular users do not receive that control.

## Screen contracts

### ONB-001 — Intro / logo transition

- Role: Shared
- Entry: First launch
- Primary action: Continue
- Reference: 00-sign-in-welcome.jpg
- Preserve: Opening slides and signature/logo transition; light-first opening; concise product value; no fake metrics.
- Data must come from shared server/service state.
- Every consequential action must have disabled/loading/success/error/retry behavior.
- Do not duplicate creator-side and brand-side records for the same campaign/deal/thread/payment.
- Use typed domain status rather than arbitrary presentation booleans.
- Provide deterministic back/close behavior.
- Support light/dark, Dynamic Type, VoiceOver, Reduce Motion, keyboard, safe area.
- Test fresh/empty accounts and realistic populated accounts separately.

### ONB-002 — Welcome / authentication

- Role: Shared
- Entry: After intro or signed-out launch
- Primary action: Choose sign-in path
- Reference: 00-sign-in-welcome.jpg
- Preserve: Apple, Google, email, existing-account entry; Terms/Privacy links.
- Data must come from shared server/service state.
- Every consequential action must have disabled/loading/success/error/retry behavior.
- Do not duplicate creator-side and brand-side records for the same campaign/deal/thread/payment.
- Use typed domain status rather than arbitrary presentation booleans.
- Provide deterministic back/close behavior.
- Support light/dark, Dynamic Type, VoiceOver, Reduce Motion, keyboard, safe area.
- Test fresh/empty accounts and realistic populated accounts separately.

### ONB-003 — Role route choice

- Role: Shared
- Entry: After auth/signup start
- Primary action: Creator signup or Brand signup
- Reference: 01-onboarding-role-choice.jpg
- Preserve: Routes into two separate role-specific flows; not a single mutable role form.
- Data must come from shared server/service state.
- Every consequential action must have disabled/loading/success/error/retry behavior.
- Do not duplicate creator-side and brand-side records for the same campaign/deal/thread/payment.
- Use typed domain status rather than arbitrary presentation booleans.
- Provide deterministic back/close behavior.
- Support light/dark, Dynamic Type, VoiceOver, Reduce Motion, keyboard, safe area.
- Test fresh/empty accounts and realistic populated accounts separately.

### ONB-004 — Appearance choice

- Role: Shared
- Entry: Early onboarding
- Primary action: Continue
- Reference: 02-onboarding-theme-light.jpg
- Preserve: Light/dark previews; opening remains light until choice; persists to account settings.
- Data must come from shared server/service state.
- Every consequential action must have disabled/loading/success/error/retry behavior.
- Do not duplicate creator-side and brand-side records for the same campaign/deal/thread/payment.
- Use typed domain status rather than arbitrary presentation booleans.
- Provide deterministic back/close behavior.
- Support light/dark, Dynamic Type, VoiceOver, Reduce Motion, keyboard, safe area.
- Test fresh/empty accounts and realistic populated accounts separately.

### CON-ONB-001 — Creator identity and accounts

- Role: Creator
- Entry: Creator signup
- Primary action: Continue
- Reference: 05-creator-setup-step-1-top.jpg
- Preserve: Name, unique handle, profile photo, account connections, another-account flow.
- Data must come from shared server/service state.
- Every consequential action must have disabled/loading/success/error/retry behavior.
- Do not duplicate creator-side and brand-side records for the same campaign/deal/thread/payment.
- Use typed domain status rather than arbitrary presentation booleans.
- Provide deterministic back/close behavior.
- Support light/dark, Dynamic Type, VoiceOver, Reduce Motion, keyboard, safe area.
- Test fresh/empty accounts and realistic populated accounts separately.

### CON-ONB-002 — Creator experience/interests

- Role: Creator
- Entry: Creator onboarding
- Primary action: Continue
- Reference: 04-creator-setup-step-1-lower.jpg
- Preserve: Experience, campaign types wanted, optional intro/about.
- Data must come from shared server/service state.
- Every consequential action must have disabled/loading/success/error/retry behavior.
- Do not duplicate creator-side and brand-side records for the same campaign/deal/thread/payment.
- Use typed domain status rather than arbitrary presentation booleans.
- Provide deterministic back/close behavior.
- Support light/dark, Dynamic Type, VoiceOver, Reduce Motion, keyboard, safe area.
- Test fresh/empty accounts and realistic populated accounts separately.

### CON-ONB-003 — Creator niches/signature

- Role: Creator
- Entry: Creator onboarding
- Primary action: Continue
- Reference: 58-creator-onboarding-niches-signature.jpg
- Preserve: 1–5 niches, 3–5 signature traits, stable checked-card UI.
- Data must come from shared server/service state.
- Every consequential action must have disabled/loading/success/error/retry behavior.
- Do not duplicate creator-side and brand-side records for the same campaign/deal/thread/payment.
- Use typed domain status rather than arbitrary presentation booleans.
- Provide deterministic back/close behavior.
- Support light/dark, Dynamic Type, VoiceOver, Reduce Motion, keyboard, safe area.
- Test fresh/empty accounts and realistic populated accounts separately.

### CON-ONB-004 — Creator work samples

- Role: Creator
- Entry: Creator onboarding
- Primary action: Continue
- Reference: 59-creator-onboarding-work-samples.jpg
- Preserve: 3–6 representative examples/links; do not use raw view count as the primary brand quality signal.
- Data must come from shared server/service state.
- Every consequential action must have disabled/loading/success/error/retry behavior.
- Do not duplicate creator-side and brand-side records for the same campaign/deal/thread/payment.
- Use typed domain status rather than arbitrary presentation booleans.
- Provide deterministic back/close behavior.
- Support light/dark, Dynamic Type, VoiceOver, Reduce Motion, keyboard, safe area.
- Test fresh/empty accounts and realistic populated accounts separately.

### CON-ONB-005 — Creator setup review/complete

- Role: Creator
- Entry: Creator onboarding
- Primary action: Open Desk
- Reference: 60-creator-setup-complete.jpg
- Preserve: Review persisted data then enter Creator Desk.
- Data must come from shared server/service state.
- Every consequential action must have disabled/loading/success/error/retry behavior.
- Do not duplicate creator-side and brand-side records for the same campaign/deal/thread/payment.
- Use typed domain status rather than arbitrary presentation booleans.
- Provide deterministic back/close behavior.
- Support light/dark, Dynamic Type, VoiceOver, Reduce Motion, keyboard, safe area.
- Test fresh/empty accounts and realistic populated accounts separately.

### BR-ONB-001 — Brand identity/company setup

- Role: Brand
- Entry: Brand signup
- Primary action: Continue
- Reference: 45-brand-setup-step-1-top.jpg
- Preserve: Brand name, unique handle, logo, work email, website, years, industry, about.
- Data must come from shared server/service state.
- Every consequential action must have disabled/loading/success/error/retry behavior.
- Do not duplicate creator-side and brand-side records for the same campaign/deal/thread/payment.
- Use typed domain status rather than arbitrary presentation booleans.
- Provide deterministic back/close behavior.
- Support light/dark, Dynamic Type, VoiceOver, Reduce Motion, keyboard, safe area.
- Test fresh/empty accounts and realistic populated accounts separately.

### BR-ONB-002 — Brand campaign intent

- Role: Brand
- Entry: Brand onboarding
- Primary action: Continue
- Reference: 47-brand-setup-step-2-campaign-types.jpg
- Preserve: Shop/UGC/Meta interests and partnership/success goal.
- Data must come from shared server/service state.
- Every consequential action must have disabled/loading/success/error/retry behavior.
- Do not duplicate creator-side and brand-side records for the same campaign/deal/thread/payment.
- Use typed domain status rather than arbitrary presentation booleans.
- Provide deterministic back/close behavior.
- Support light/dark, Dynamic Type, VoiceOver, Reduce Motion, keyboard, safe area.
- Test fresh/empty accounts and realistic populated accounts separately.

### BR-ONB-003 — Brand setup review/complete

- Role: Brand
- Entry: Brand onboarding
- Primary action: Open Desk
- Reference: 48-brand-setup-complete.jpg
- Preserve: Create clean brand workspace and enter Brand Desk.
- Data must come from shared server/service state.
- Every consequential action must have disabled/loading/success/error/retry behavior.
- Do not duplicate creator-side and brand-side records for the same campaign/deal/thread/payment.
- Use typed domain status rather than arbitrary presentation booleans.
- Provide deterministic back/close behavior.
- Support light/dark, Dynamic Type, VoiceOver, Reduce Motion, keyboard, safe area.
- Test fresh/empty accounts and realistic populated accounts separately.

### CR-001 — Desk

- Role: Creator
- Entry: Creator bottom navigation
- Primary action: Open next action
- Reference: 01-creator-desk.jpg
- Preserve: Time-aware greeting, next small win, wallet/earnings summary, open work and relevant campaigns.
- Data must come from shared server/service state.
- Every consequential action must have disabled/loading/success/error/retry behavior.
- Do not duplicate creator-side and brand-side records for the same campaign/deal/thread/payment.
- Use typed domain status rather than arbitrary presentation booleans.
- Provide deterministic back/close behavior.
- Support light/dark, Dynamic Type, VoiceOver, Reduce Motion, keyboard, safe area.
- Test fresh/empty accounts and realistic populated accounts separately.

### CR-002 — Board

- Role: Creator
- Entry: Creator bottom navigation
- Primary action: Open campaign
- Reference: 02-creator-campaign-board.jpg
- Preserve: Search/filter Shop/UGC/Meta listings.
- Data must come from shared server/service state.
- Every consequential action must have disabled/loading/success/error/retry behavior.
- Do not duplicate creator-side and brand-side records for the same campaign/deal/thread/payment.
- Use typed domain status rather than arbitrary presentation booleans.
- Provide deterministic back/close behavior.
- Support light/dark, Dynamic Type, VoiceOver, Reduce Motion, keyboard, safe area.
- Test fresh/empty accounts and realistic populated accounts separately.

### CR-003 — Campaign detail

- Role: Creator
- Entry: Board listing
- Primary action: Apply
- Reference: 03-tiktok-shop-campaign-detail.jpg
- Preserve: Brand identity, deal type, pay, brief, deliverables, examples; Shop product media.
- Data must come from shared server/service state.
- Every consequential action must have disabled/loading/success/error/retry behavior.
- Do not duplicate creator-side and brand-side records for the same campaign/deal/thread/payment.
- Use typed domain status rather than arbitrary presentation booleans.
- Provide deterministic back/close behavior.
- Support light/dark, Dynamic Type, VoiceOver, Reduce Motion, keyboard, safe area.
- Test fresh/empty accounts and realistic populated accounts separately.

### CR-004 — Application

- Role: Creator
- Entry: Campaign detail
- Primary action: Submit application
- Reference: 04-tiktok-shop-application-view.jpg
- Preserve: Eligible account choice, optional pitch, one-time acknowledgment; no ongoing pending/passed creator tracker.
- Data must come from shared server/service state.
- Every consequential action must have disabled/loading/success/error/retry behavior.
- Do not duplicate creator-side and brand-side records for the same campaign/deal/thread/payment.
- Use typed domain status rather than arbitrary presentation booleans.
- Provide deterministic back/close behavior.
- Support light/dark, Dynamic Type, VoiceOver, Reduce Motion, keyboard, safe area.
- Test fresh/empty accounts and realistic populated accounts separately.

### CR-005 — Deals

- Role: Creator
- Entry: Creator bottom navigation
- Primary action: Open accepted work
- Reference: 09-creator-deals-empty.jpg
- Preserve: Accepted/brand-initiated offers, active work, contracts, review/payment, completed; no pending applications.
- Data must come from shared server/service state.
- Every consequential action must have disabled/loading/success/error/retry behavior.
- Do not duplicate creator-side and brand-side records for the same campaign/deal/thread/payment.
- Use typed domain status rather than arbitrary presentation booleans.
- Provide deterministic back/close behavior.
- Support light/dark, Dynamic Type, VoiceOver, Reduce Motion, keyboard, safe area.
- Test fresh/empty accounts and realistic populated accounts separately.

### CR-006 — Deal workspace

- Role: Creator
- Entry: Deals card
- Primary action: Continue work
- Reference: 40-brand-conversation-and-workspace.jpg
- Preserve: Shared brief/terms, deliverables, contract, chat, analytics, payment, closeout.
- Data must come from shared server/service state.
- Every consequential action must have disabled/loading/success/error/retry behavior.
- Do not duplicate creator-side and brand-side records for the same campaign/deal/thread/payment.
- Use typed domain status rather than arbitrary presentation booleans.
- Provide deterministic back/close behavior.
- Support light/dark, Dynamic Type, VoiceOver, Reduce Motion, keyboard, safe area.
- Test fresh/empty accounts and realistic populated accounts separately.

### CR-007 — Deliverable detail

- Role: Creator
- Entry: Deal workspace
- Primary action: Submit/replace link
- Reference: 40-brand-conversation-and-workspace.jpg
- Preserve: Per-deliverable versioned links and approval state.
- Data must come from shared server/service state.
- Every consequential action must have disabled/loading/success/error/retry behavior.
- Do not duplicate creator-side and brand-side records for the same campaign/deal/thread/payment.
- Use typed domain status rather than arbitrary presentation booleans.
- Provide deterministic back/close behavior.
- Support light/dark, Dynamic Type, VoiceOver, Reduce Motion, keyboard, safe area.
- Test fresh/empty accounts and realistic populated accounts separately.

### CR-008 — Contract review/sign

- Role: Creator
- Entry: Deal/notification
- Primary action: Sign
- Reference: 38-brand-contract-template-editor.jpg
- Preserve: Generated contract, typed signature/initials + date, version and audit trail.
- Data must come from shared server/service state.
- Every consequential action must have disabled/loading/success/error/retry behavior.
- Do not duplicate creator-side and brand-side records for the same campaign/deal/thread/payment.
- Use typed domain status rather than arbitrary presentation booleans.
- Provide deterministic back/close behavior.
- Support light/dark, Dynamic Type, VoiceOver, Reduce Motion, keyboard, safe area.
- Test fresh/empty accounts and realistic populated accounts separately.

### CR-009 — Wallet

- Role: Creator
- Entry: Office/Desk
- Primary action: Withdraw
- Reference: 14-creator-wallet.jpg
- Preserve: Available, pending, lifetime, transactions, withdrawal history, $15 minimum.
- Data must come from shared server/service state.
- Every consequential action must have disabled/loading/success/error/retry behavior.
- Do not duplicate creator-side and brand-side records for the same campaign/deal/thread/payment.
- Use typed domain status rather than arbitrary presentation booleans.
- Provide deterministic back/close behavior.
- Support light/dark, Dynamic Type, VoiceOver, Reduce Motion, keyboard, safe area.
- Test fresh/empty accounts and realistic populated accounts separately.

### CR-010 — Training

- Role: Creator
- Entry: Creator bottom navigation
- Primary action: None / coming soon
- Reference: 10-creator-training-locked.jpg
- Preserve: Locked polished page until curriculum exists.
- Data must come from shared server/service state.
- Every consequential action must have disabled/loading/success/error/retry behavior.
- Do not duplicate creator-side and brand-side records for the same campaign/deal/thread/payment.
- Use typed domain status rather than arbitrary presentation booleans.
- Provide deterministic back/close behavior.
- Support light/dark, Dynamic Type, VoiceOver, Reduce Motion, keyboard, safe area.
- Test fresh/empty accounts and realistic populated accounts separately.

### CR-011 — Office

- Role: Creator
- Entry: Creator bottom navigation
- Primary action: Open profile/quest/wallet
- Reference: 11-creator-office-quests.jpg
- Preserve: Rank, credits, track record, quests, profile, wallet, settings entry.
- Data must come from shared server/service state.
- Every consequential action must have disabled/loading/success/error/retry behavior.
- Do not duplicate creator-side and brand-side records for the same campaign/deal/thread/payment.
- Use typed domain status rather than arbitrary presentation booleans.
- Provide deterministic back/close behavior.
- Support light/dark, Dynamic Type, VoiceOver, Reduce Motion, keyboard, safe area.
- Test fresh/empty accounts and realistic populated accounts separately.

### CR-012 — Rank path

- Role: Creator
- Entry: Office
- Primary action: Review progress
- Reference: 12-creator-rank-path-top.jpg
- Preserve: Current ladder/progress and unlocks; final top two invite-only-campaign rank names/thresholds remain open.
- Data must come from shared server/service state.
- Every consequential action must have disabled/loading/success/error/retry behavior.
- Do not duplicate creator-side and brand-side records for the same campaign/deal/thread/payment.
- Use typed domain status rather than arbitrary presentation booleans.
- Provide deterministic back/close behavior.
- Support light/dark, Dynamic Type, VoiceOver, Reduce Motion, keyboard, safe area.
- Test fresh/empty accounts and realistic populated accounts separately.

### CR-013 — Full quest list

- Role: Creator
- Entry: Desk/Office
- Primary action: Open quest
- Reference: 11-creator-office-quests.jpg
- Preserve: 3–4 daily quests, exact progress, one award per target.
- Data must come from shared server/service state.
- Every consequential action must have disabled/loading/success/error/retry behavior.
- Do not duplicate creator-side and brand-side records for the same campaign/deal/thread/payment.
- Use typed domain status rather than arbitrary presentation booleans.
- Provide deterministic back/close behavior.
- Support light/dark, Dynamic Type, VoiceOver, Reduce Motion, keyboard, safe area.
- Test fresh/empty accounts and realistic populated accounts separately.

### CR-014 — Community — Friends

- Role: Creator
- Entry: Community tab
- Primary action: Open/request friend
- Reference: 15-creator-community-friends-top.jpg
- Preserve: Search, incoming/sent requests, friends, friend profiles.
- Data must come from shared server/service state.
- Every consequential action must have disabled/loading/success/error/retry behavior.
- Do not duplicate creator-side and brand-side records for the same campaign/deal/thread/payment.
- Use typed domain status rather than arbitrary presentation booleans.
- Provide deterministic back/close behavior.
- Support light/dark, Dynamic Type, VoiceOver, Reduce Motion, keyboard, safe area.
- Test fresh/empty accounts and realistic populated accounts separately.

### CR-015 — Friend profile

- Role: Creator
- Entry: Friend row/request
- Primary action: Message
- Reference: 25-friend-profile-details.jpg
- Preserve: Public details, featured data, friendship state, consented analytics only.
- Data must come from shared server/service state.
- Every consequential action must have disabled/loading/success/error/retry behavior.
- Do not duplicate creator-side and brand-side records for the same campaign/deal/thread/payment.
- Use typed domain status rather than arbitrary presentation booleans.
- Provide deterministic back/close behavior.
- Support light/dark, Dynamic Type, VoiceOver, Reduce Motion, keyboard, safe area.
- Test fresh/empty accounts and realistic populated accounts separately.

### CR-016 — Friend shared analytics

- Role: Creator
- Entry: Friend profile
- Primary action: Back
- Reference: 17-friend-shared-analytics.jpg
- Preserve: Only metrics explicitly shared with that friend.
- Data must come from shared server/service state.
- Every consequential action must have disabled/loading/success/error/retry behavior.
- Do not duplicate creator-side and brand-side records for the same campaign/deal/thread/payment.
- Use typed domain status rather than arbitrary presentation booleans.
- Provide deterministic back/close behavior.
- Support light/dark, Dynamic Type, VoiceOver, Reduce Motion, keyboard, safe area.
- Test fresh/empty accounts and realistic populated accounts separately.

### CR-017 — Friend 1:1 chat

- Role: Creator
- Entry: Friend profile/list
- Primary action: Send
- Reference: 18-friend-one-to-one-chat.jpg
- Preserve: Persistent private creator-to-creator thread.
- Data must come from shared server/service state.
- Every consequential action must have disabled/loading/success/error/retry behavior.
- Do not duplicate creator-side and brand-side records for the same campaign/deal/thread/payment.
- Use typed domain status rather than arbitrary presentation booleans.
- Provide deterministic back/close behavior.
- Support light/dark, Dynamic Type, VoiceOver, Reduce Motion, keyboard, safe area.
- Test fresh/empty accounts and realistic populated accounts separately.

### CR-018 — Community — Circles

- Role: Creator
- Entry: Community tab switch
- Primary action: Open/join/create
- Reference: 19-creator-circles-overview.jpg
- Preserve: Directory, rank gates, membership/invite state.
- Data must come from shared server/service state.
- Every consequential action must have disabled/loading/success/error/retry behavior.
- Do not duplicate creator-side and brand-side records for the same campaign/deal/thread/payment.
- Use typed domain status rather than arbitrary presentation booleans.
- Provide deterministic back/close behavior.
- Support light/dark, Dynamic Type, VoiceOver, Reduce Motion, keyboard, safe area.
- Test fresh/empty accounts and realistic populated accounts separately.

### CR-019 — Create Circle

- Role: Creator
- Entry: Circles
- Primary action: Create
- Reference: 20-create-circle-form.jpg
- Preserve: Name, focus/Other, description, privacy/invitation; friend/invite rules.
- Data must come from shared server/service state.
- Every consequential action must have disabled/loading/success/error/retry behavior.
- Do not duplicate creator-side and brand-side records for the same campaign/deal/thread/payment.
- Use typed domain status rather than arbitrary presentation booleans.
- Provide deterministic back/close behavior.
- Support light/dark, Dynamic Type, VoiceOver, Reduce Motion, keyboard, safe area.
- Test fresh/empty accounts and realistic populated accounts separately.

### CR-020 — Circle room

- Role: Creator
- Entry: Joined circle
- Primary action: Post/read
- Reference: 23-circle-main-chat.jpg
- Preserve: Announcements, main chat, optional channels, member actions.
- Data must come from shared server/service state.
- Every consequential action must have disabled/loading/success/error/retry behavior.
- Do not duplicate creator-side and brand-side records for the same campaign/deal/thread/payment.
- Use typed domain status rather than arbitrary presentation booleans.
- Provide deterministic back/close behavior.
- Support light/dark, Dynamic Type, VoiceOver, Reduce Motion, keyboard, safe area.
- Test fresh/empty accounts and realistic populated accounts separately.

### CR-021 — Creator notifications

- Role: Creator
- Entry: Header bell
- Primary action: Open event
- Reference: 24-creator-notifications.jpg
- Preserve: Role-specific notification center with deep links.
- Data must come from shared server/service state.
- Every consequential action must have disabled/loading/success/error/retry behavior.
- Do not duplicate creator-side and brand-side records for the same campaign/deal/thread/payment.
- Use typed domain status rather than arbitrary presentation booleans.
- Provide deterministic back/close behavior.
- Support light/dark, Dynamic Type, VoiceOver, Reduce Motion, keyboard, safe area.
- Test fresh/empty accounts and realistic populated accounts separately.

### CR-022 — Edit creator profile

- Role: Creator
- Entry: Header avatar
- Primary action: Save
- Reference: 26-creator-profile-settings-top.jpg
- Preserve: Single unified profile/settings area.
- Data must come from shared server/service state.
- Every consequential action must have disabled/loading/success/error/retry behavior.
- Do not duplicate creator-side and brand-side records for the same campaign/deal/thread/payment.
- Use typed domain status rather than arbitrary presentation booleans.
- Provide deterministic back/close behavior.
- Support light/dark, Dynamic Type, VoiceOver, Reduce Motion, keyboard, safe area.
- Test fresh/empty accounts and realistic populated accounts separately.

### CR-023 — Creative Signature editor

- Role: Creator
- Entry: Edit profile
- Primary action: Save
- Reference: 28-creator-profile-signature-settings.jpg
- Preserve: 3–5 traits, stable count, niche/signature visual consistency.
- Data must come from shared server/service state.
- Every consequential action must have disabled/loading/success/error/retry behavior.
- Do not duplicate creator-side and brand-side records for the same campaign/deal/thread/payment.
- Use typed domain status rather than arbitrary presentation booleans.
- Provide deterministic back/close behavior.
- Support light/dark, Dynamic Type, VoiceOver, Reduce Motion, keyboard, safe area.
- Test fresh/empty accounts and realistic populated accounts separately.

### CR-024 — Connected/featured accounts

- Role: Creator
- Entry: Edit profile
- Primary action: Connect/reconnect/remove
- Reference: 29-creator-profile-account-settings.jpg
- Preserve: Connected accounts vs featured accounts vs deal-tracking accounts remain distinct.
- Data must come from shared server/service state.
- Every consequential action must have disabled/loading/success/error/retry behavior.
- Do not duplicate creator-side and brand-side records for the same campaign/deal/thread/payment.
- Use typed domain status rather than arbitrary presentation booleans.
- Provide deterministic back/close behavior.
- Support light/dark, Dynamic Type, VoiceOver, Reduce Motion, keyboard, safe area.
- Test fresh/empty accounts and realistic populated accounts separately.

### CR-025 — Contact support

- Role: Creator
- Entry: Settings
- Primary action: Send/open support
- Reference: 30-contact-support.jpg
- Preserve: Real support route when configured.
- Data must come from shared server/service state.
- Every consequential action must have disabled/loading/success/error/retry behavior.
- Do not duplicate creator-side and brand-side records for the same campaign/deal/thread/payment.
- Use typed domain status rather than arbitrary presentation booleans.
- Provide deterministic back/close behavior.
- Support light/dark, Dynamic Type, VoiceOver, Reduce Motion, keyboard, safe area.
- Test fresh/empty accounts and realistic populated accounts separately.

### CR-026 — Report a bug

- Role: Creator
- Entry: Settings
- Primary action: Submit
- Reference: 31-report-a-bug-form.jpg
- Preserve: Short report, optional context/screenshot, ticket receipt.
- Data must come from shared server/service state.
- Every consequential action must have disabled/loading/success/error/retry behavior.
- Do not duplicate creator-side and brand-side records for the same campaign/deal/thread/payment.
- Use typed domain status rather than arbitrary presentation booleans.
- Provide deterministic back/close behavior.
- Support light/dark, Dynamic Type, VoiceOver, Reduce Motion, keyboard, safe area.
- Test fresh/empty accounts and realistic populated accounts separately.

### BR-001 — Desk

- Role: Brand
- Entry: Brand bottom navigation
- Primary action: Open priority
- Reference: 32-brand-desk.jpg
- Preserve: Campaign summaries by type, current priorities, applicants/contracts/deliverables/payments.
- Data must come from shared server/service state.
- Every consequential action must have disabled/loading/success/error/retry behavior.
- Do not duplicate creator-side and brand-side records for the same campaign/deal/thread/payment.
- Use typed domain status rather than arbitrary presentation booleans.
- Provide deterministic back/close behavior.
- Support light/dark, Dynamic Type, VoiceOver, Reduce Motion, keyboard, safe area.
- Test fresh/empty accounts and realistic populated accounts separately.

### BR-002 — Campaigns

- Role: Brand
- Entry: Brand bottom navigation
- Primary action: Manage/create
- Reference: 33-brand-campaigns-list.jpg
- Preserve: One active public listing per category at launch; private invite-only campaign capability is separate.
- Data must come from shared server/service state.
- Every consequential action must have disabled/loading/success/error/retry behavior.
- Do not duplicate creator-side and brand-side records for the same campaign/deal/thread/payment.
- Use typed domain status rather than arbitrary presentation booleans.
- Provide deterministic back/close behavior.
- Support light/dark, Dynamic Type, VoiceOver, Reduce Motion, keyboard, safe area.
- Test fresh/empty accounts and realistic populated accounts separately.

### BR-003 — TikTok Shop campaign editor

- Role: Brand
- Entry: Campaigns
- Primary action: Publish/save
- Reference: 49-brand-tiktok-shop-product-photos.jpg
- Preserve: 3–10 product images, optional product video, common campaign fields, examples.
- Data must come from shared server/service state.
- Every consequential action must have disabled/loading/success/error/retry behavior.
- Do not duplicate creator-side and brand-side records for the same campaign/deal/thread/payment.
- Use typed domain status rather than arbitrary presentation booleans.
- Provide deterministic back/close behavior.
- Support light/dark, Dynamic Type, VoiceOver, Reduce Motion, keyboard, safe area.
- Test fresh/empty accounts and realistic populated accounts separately.

### BR-004 — UGC campaign editor

- Role: Brand
- Entry: Campaigns
- Primary action: Publish/save
- Reference: 52-brand-ugc-campaign-editor.jpg
- Preserve: UGC scope, account/posting model, rights, examples; no Shop product-image requirement.
- Data must come from shared server/service state.
- Every consequential action must have disabled/loading/success/error/retry behavior.
- Do not duplicate creator-side and brand-side records for the same campaign/deal/thread/payment.
- Use typed domain status rather than arbitrary presentation booleans.
- Provide deterministic back/close behavior.
- Support light/dark, Dynamic Type, VoiceOver, Reduce Motion, keyboard, safe area.
- Test fresh/empty accounts and realistic populated accounts separately.

### BR-005 — Meta Ads campaign editor

- Role: Brand
- Entry: Campaigns
- Primary action: Publish/save
- Reference: 55-brand-meta-ads-editor.jpg
- Preserve: Creative, ad usage/permission, budget/goal fields, examples; no Shop product-image requirement.
- Data must come from shared server/service state.
- Every consequential action must have disabled/loading/success/error/retry behavior.
- Do not duplicate creator-side and brand-side records for the same campaign/deal/thread/payment.
- Use typed domain status rather than arbitrary presentation booleans.
- Provide deterministic back/close behavior.
- Support light/dark, Dynamic Type, VoiceOver, Reduce Motion, keyboard, safe area.
- Test fresh/empty accounts and realistic populated accounts separately.

### BR-006 — Creators / Applicants

- Role: Brand
- Entry: Brand bottom navigation
- Primary action: Open applicant
- Reference: 35-brand-applicants-review.jpg
- Preserve: Grouped/filterable applicants with relevant creator evidence.
- Data must come from shared server/service state.
- Every consequential action must have disabled/loading/success/error/retry behavior.
- Do not duplicate creator-side and brand-side records for the same campaign/deal/thread/payment.
- Use typed domain status rather than arbitrary presentation booleans.
- Provide deterministic back/close behavior.
- Support light/dark, Dynamic Type, VoiceOver, Reduce Motion, keyboard, safe area.
- Test fresh/empty accounts and realistic populated accounts separately.

### BR-007 — Creator professional profile

- Role: Brand
- Entry: Applicant/discovery
- Primary action: Accept/pass/reach out
- Reference: 36-brand-creator-profile-detail.jpg
- Preserve: Professional creator view distinct from friend profile.
- Data must come from shared server/service state.
- Every consequential action must have disabled/loading/success/error/retry behavior.
- Do not duplicate creator-side and brand-side records for the same campaign/deal/thread/payment.
- Use typed domain status rather than arbitrary presentation booleans.
- Provide deterministic back/close behavior.
- Support light/dark, Dynamic Type, VoiceOver, Reduce Motion, keyboard, safe area.
- Test fresh/empty accounts and realistic populated accounts separately.

### BR-008 — Contracts

- Role: Brand
- Entry: Brand bottom navigation
- Primary action: Open/send contract
- Reference: 37-brand-contracts-and-payouts.jpg
- Preserve: Templates, sent/sign states, archive, payment obligations.
- Data must come from shared server/service state.
- Every consequential action must have disabled/loading/success/error/retry behavior.
- Do not duplicate creator-side and brand-side records for the same campaign/deal/thread/payment.
- Use typed domain status rather than arbitrary presentation booleans.
- Provide deterministic back/close behavior.
- Support light/dark, Dynamic Type, VoiceOver, Reduce Motion, keyboard, safe area.
- Test fresh/empty accounts and realistic populated accounts separately.

### BR-009 — Contract editor

- Role: Brand
- Entry: Contracts/accepted creator
- Primary action: Send for signature
- Reference: 38-brand-contract-template-editor.jpg
- Preserve: Built-in generated template, deal terms, versioning, under-one-minute creator signing target.
- Data must come from shared server/service state.
- Every consequential action must have disabled/loading/success/error/retry behavior.
- Do not duplicate creator-side and brand-side records for the same campaign/deal/thread/payment.
- Use typed domain status rather than arbitrary presentation booleans.
- Provide deterministic back/close behavior.
- Support light/dark, Dynamic Type, VoiceOver, Reduce Motion, keyboard, safe area.
- Test fresh/empty accounts and realistic populated accounts separately.

### BR-010 — Inbox

- Role: Brand
- Entry: Brand bottom navigation
- Primary action: Open room/thread
- Reference: 39-brand-campaign-inbox.jpg
- Preserve: Grouped by campaign, shared room vs private creator 1:1.
- Data must come from shared server/service state.
- Every consequential action must have disabled/loading/success/error/retry behavior.
- Do not duplicate creator-side and brand-side records for the same campaign/deal/thread/payment.
- Use typed domain status rather than arbitrary presentation booleans.
- Provide deterministic back/close behavior.
- Support light/dark, Dynamic Type, VoiceOver, Reduce Motion, keyboard, safe area.
- Test fresh/empty accounts and realistic populated accounts separately.

### BR-011 — Campaign room

- Role: Brand
- Entry: Inbox/campaign
- Primary action: Open brief/chat/channel
- Reference: 40-brand-conversation-and-workspace.jpg
- Preserve: Brief → Announcements → Main chat → optional channels; private 1:1 canonical link.
- Data must come from shared server/service state.
- Every consequential action must have disabled/loading/success/error/retry behavior.
- Do not duplicate creator-side and brand-side records for the same campaign/deal/thread/payment.
- Use typed domain status rather than arbitrary presentation booleans.
- Provide deterministic back/close behavior.
- Support light/dark, Dynamic Type, VoiceOver, Reduce Motion, keyboard, safe area.
- Test fresh/empty accounts and realistic populated accounts separately.

### BR-012 — Campaign private creator chat

- Role: Brand
- Entry: Inbox/campaign room
- Primary action: Send
- Reference: 40-brand-conversation-and-workspace.jpg
- Preserve: Campaign-scoped private brand/creator thread; no analytics/payout controls inside chat.
- Data must come from shared server/service state.
- Every consequential action must have disabled/loading/success/error/retry behavior.
- Do not duplicate creator-side and brand-side records for the same campaign/deal/thread/payment.
- Use typed domain status rather than arbitrary presentation booleans.
- Provide deterministic back/close behavior.
- Support light/dark, Dynamic Type, VoiceOver, Reduce Motion, keyboard, safe area.
- Test fresh/empty accounts and realistic populated accounts separately.

### BR-013 — Payout obligation/history

- Role: Brand
- Entry: Contracts/deal
- Primary action: Submit payment
- Reference: 37-brand-contracts-and-payouts.jpg
- Preserve: Contract/schedule-derived amount, payment state/history.
- Data must come from shared server/service state.
- Every consequential action must have disabled/loading/success/error/retry behavior.
- Do not duplicate creator-side and brand-side records for the same campaign/deal/thread/payment.
- Use typed domain status rather than arbitrary presentation booleans.
- Provide deterministic back/close behavior.
- Support light/dark, Dynamic Type, VoiceOver, Reduce Motion, keyboard, safe area.
- Test fresh/empty accounts and realistic populated accounts separately.

### BR-014 — Brand profile/settings

- Role: Brand
- Entry: Header logo
- Primary action: Save
- Reference: 41-brand-profile-settings-top.jpg
- Preserve: Company identity, contact, business details, preferences, theme, notifications, support.
- Data must come from shared server/service state.
- Every consequential action must have disabled/loading/success/error/retry behavior.
- Do not duplicate creator-side and brand-side records for the same campaign/deal/thread/payment.
- Use typed domain status rather than arbitrary presentation booleans.
- Provide deterministic back/close behavior.
- Support light/dark, Dynamic Type, VoiceOver, Reduce Motion, keyboard, safe area.
- Test fresh/empty accounts and realistic populated accounts separately.

### BR-015 — Team members

- Role: Brand
- Entry: Brand settings
- Primary action: Invite/manage
- Reference: 42-brand-settings-business-and-controls.jpg
- Preserve: Workspace membership and future capability-based permissions; exact staff/team powers remain open.
- Data must come from shared server/service state.
- Every consequential action must have disabled/loading/success/error/retry behavior.
- Do not duplicate creator-side and brand-side records for the same campaign/deal/thread/payment.
- Use typed domain status rather than arbitrary presentation booleans.
- Provide deterministic back/close behavior.
- Support light/dark, Dynamic Type, VoiceOver, Reduce Motion, keyboard, safe area.
- Test fresh/empty accounts and realistic populated accounts separately.

### BR-016 — Billing/funding

- Role: Brand
- Entry: Brand settings/Contracts
- Primary action: Configure funding
- Reference: 65-brand-billing-no-subscription.jpg
- Preserve: No launch subscription; campaign funding/payment provider remains abstract until selected.
- Data must come from shared server/service state.
- Every consequential action must have disabled/loading/success/error/retry behavior.
- Do not duplicate creator-side and brand-side records for the same campaign/deal/thread/payment.
- Use typed domain status rather than arbitrary presentation booleans.
- Provide deterministic back/close behavior.
- Support light/dark, Dynamic Type, VoiceOver, Reduce Motion, keyboard, safe area.
- Test fresh/empty accounts and realistic populated accounts separately.

### SH-001 — Public creator profile

- Role: Shared
- Entry: Board/discovery/profile link
- Primary action: Role-appropriate action
- Reference: 36-brand-creator-profile-detail.jpg
- Preserve: Creator-selected public identity, portfolio, signature, featured accounts and allowed results.
- Data must come from shared server/service state.
- Every consequential action must have disabled/loading/success/error/retry behavior.
- Do not duplicate creator-side and brand-side records for the same campaign/deal/thread/payment.
- Use typed domain status rather than arbitrary presentation booleans.
- Provide deterministic back/close behavior.
- Support light/dark, Dynamic Type, VoiceOver, Reduce Motion, keyboard, safe area.
- Test fresh/empty accounts and realistic populated accounts separately.

### SH-002 — Public brand profile

- Role: Shared
- Entry: Campaign/detail
- Primary action: View campaigns
- Reference: 34-brand-tiktok-shop-campaign-detail.jpg
- Preserve: Brand identity, description, public campaigns, real feedback/trust state.
- Data must come from shared server/service state.
- Every consequential action must have disabled/loading/success/error/retry behavior.
- Do not duplicate creator-side and brand-side records for the same campaign/deal/thread/payment.
- Use typed domain status rather than arbitrary presentation booleans.
- Provide deterministic back/close behavior.
- Support light/dark, Dynamic Type, VoiceOver, Reduce Motion, keyboard, safe area.
- Test fresh/empty accounts and realistic populated accounts separately.

### SH-003 — Notification center

- Role: Shared
- Entry: Header bell
- Primary action: Deep link
- Reference: 24-creator-notifications.jpg
- Preserve: Unread/read, actor/campaign context, exact destination.
- Data must come from shared server/service state.
- Every consequential action must have disabled/loading/success/error/retry behavior.
- Do not duplicate creator-side and brand-side records for the same campaign/deal/thread/payment.
- Use typed domain status rather than arbitrary presentation booleans.
- Provide deterministic back/close behavior.
- Support light/dark, Dynamic Type, VoiceOver, Reduce Motion, keyboard, safe area.
- Test fresh/empty accounts and realistic populated accounts separately.

### SH-004 — Appearance settings

- Role: Shared
- Entry: Settings
- Primary action: Apply theme
- Reference: 03-onboarding-theme-dark.jpg
- Preserve: Account theme choice; no flash/overlap.
- Data must come from shared server/service state.
- Every consequential action must have disabled/loading/success/error/retry behavior.
- Do not duplicate creator-side and brand-side records for the same campaign/deal/thread/payment.
- Use typed domain status rather than arbitrary presentation booleans.
- Provide deterministic back/close behavior.
- Support light/dark, Dynamic Type, VoiceOver, Reduce Motion, keyboard, safe area.
- Test fresh/empty accounts and realistic populated accounts separately.

### SH-005 — Account/security settings

- Role: Shared
- Entry: Settings
- Primary action: Manage account
- Reference: 64-brand-settings-controls.jpg
- Preserve: Sign out, recovery, deletion/export, security actions.
- Data must come from shared server/service state.
- Every consequential action must have disabled/loading/success/error/retry behavior.
- Do not duplicate creator-side and brand-side records for the same campaign/deal/thread/payment.
- Use typed domain status rather than arbitrary presentation booleans.
- Provide deterministic back/close behavior.
- Support light/dark, Dynamic Type, VoiceOver, Reduce Motion, keyboard, safe area.
- Test fresh/empty accounts and realistic populated accounts separately.

### ST-001 — Staff preview switch

- Role: Staff
- Entry: Authorized staff header
- Primary action: Switch view
- Reference: 43-onboarding-brand-or-creator.jpg
- Preserve: Staff-only top-right creator/brand preview switch; regular users never see.
- Data must come from shared server/service state.
- Every consequential action must have disabled/loading/success/error/retry behavior.
- Do not duplicate creator-side and brand-side records for the same campaign/deal/thread/payment.
- Use typed domain status rather than arbitrary presentation booleans.
- Provide deterministic back/close behavior.
- Support light/dark, Dynamic Type, VoiceOver, Reduce Motion, keyboard, safe area.
- Test fresh/empty accounts and realistic populated accounts separately.

### ST-002 — Operator console

- Role: Staff
- Entry: Private website
- Primary action: Investigate/action
- Reference: product spec only
- Preserve: Support, moderation, reports, integration failures, payment states, audit.
- Data must come from shared server/service state.
- Every consequential action must have disabled/loading/success/error/retry behavior.
- Do not duplicate creator-side and brand-side records for the same campaign/deal/thread/payment.
- Use typed domain status rather than arbitrary presentation booleans.
- Provide deterministic back/close behavior.
- Support light/dark, Dynamic Type, VoiceOver, Reduce Motion, keyboard, safe area.
- Test fresh/empty accounts and realistic populated accounts separately.
