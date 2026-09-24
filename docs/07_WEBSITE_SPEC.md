# WEBSITE_SPEC

## Scope

The website launches as part of the same Cosign product system. It uses the shared Supabase backend and the same canonical creator/brand/campaign/deal records. It is not a disconnected marketing microsite plus a second database.

## Recommended implementation

A modern TypeScript web application (for example Next.js) is recommended, but framework selection is an engineering recommendation rather than a founder-locked product decision. Prioritize secure server/client boundaries, responsive design, SEO for public pages, and shared design tokens.

## Public routes

- `/` — Cosign marketing home
- `/creators` — creator value proposition
- `/brands` — brand value proposition
- `/how-it-works`
- `/support`
- `/contact`
- `/privacy`
- `/terms`
- `/community-guidelines`
- `/account-deletion`
- `/status` later if operationally useful

Public marketing may explain the core problem/benefit and Shop/UGC/Meta support. Keep unreleased/private mechanics such as detailed community/ranking algorithms out of prelaunch marketing unless founder chooses to reveal them. Never claim integrations/payments/verification are live before they are.

## Authenticated creator web

Provide a useful companion for creator accounts with shared records. Mobile can remain the primary creator experience, but web should not create contradictory campaign/chat/payment state. Prioritize profile, Board, Deals, contracts, messages, wallet/history, and settings as launch parity allows.

## Authenticated brand web

Desktop is especially valuable for brands. Support Campaigns, Creators/Applicants, Contracts, Inbox, analytics, payment obligations/history, company/team settings, and campaign builders on the same backend. Layout can become more spacious/table-capable while preserving Cosign identity and product behavior.

## Staff/operator web

Private authenticated operator surface. Capabilities should be authorization-based and audited. Expected areas: support tickets, reports, users/brands, campaign moderation, integration failures, payment states, disputes, audit trail, feature/config state. Regular creators/brands cannot discover or enter it merely by guessing a route.

## Shared legal/support layer

Privacy Policy, Terms, Community Guidelines, support/contact, and account deletion instructions are canonical website pages linked from both iOS and web. Final legal copy requires review before publication.

## Universal/deep links

Campaign/profile/support links should resolve to web when app is unavailable and deep-link into iOS when installed, subject to auth/permissions. Never expose private objects through public predictable URLs without authorization.

## Responsive/parity principle

Web may use desktop-native information density, sidebars, split panes, and tables where appropriate. That is a layout adaptation, not permission to change locked campaign/application/payment behavior.
