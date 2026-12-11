# App Store Connect Listing: Join Cosign

App: **Join Cosign** · Bundle ID `com.join-cosign.ios` · Apple ID `6846095105`

> Draft for the owner. Items marked **TODO** need a human decision. Facts come from `README.md`, `docs/04_PRODUCT_SCOPE.md`, and the live privacy and terms pages. Confirm that the shipped build matches every claim before submitting.

## 1. Metadata

| Field | Limit | Value | Length |
|---|---|---|---|
| Name | 30 | Join Cosign | 11 |
| Subtitle | 30 | Creator and brand campaigns | 27 |
| Promotional text | 170 | Find campaigns, sign deals, share deliverables, and message your partner in one workspace built for independent Creators and Brands. | 134 |
| Keywords | 100 | creator,brand,ugc,tiktok shop,campaign,influencer,contract,deliverables,marketing,collab,meta ads | 98 |
| Copyright | | © 2026 Cosign | |

Check lengths in App Store Connect when you paste, because it counts characters itself. Do not repeat the app name or category in the keywords.

### URLs
- Support: https://join-cosign.com/support
- Privacy Policy: https://join-cosign.com/privacy
- Marketing: https://join-cosign.com

### Category
- Primary: **Business**
- Secondary: **Social Networking** (alternative: Productivity)

### Description

```
Join Cosign is a workspace where independent Creators and Brands run marketing campaigns together.

Brands post campaigns for TikTok Shop, UGC, and Meta Ads work. Creators browse open campaigns, apply, and work directly with the Brand from first message to finished deliverable.

FOR CREATORS
• Build a profile and connect your social accounts through each platform's official sign-in flow.
• Browse campaigns and apply.
• Review a generated contract and sign it in the app.
• Submit deliverables as links, receive revision requests, and track deadlines.
• Message the Brand inside the campaign.
• Join a community, add friends, and form Circles.

FOR BRANDS
• Create a Brand profile and post campaigns.
• Review applications and reach out to Creators about a campaign.
• Generate contracts and sign them in the app.
• Review submitted work, request revisions, and approve it.
• Keep campaign messages and records in one place.

PAYMENTS
Cosign charges a $0 platform fee and has no subscription plans at launch. Campaign payments are agreed between the Brand and the Creator in the signed deal and are processed by Stripe. Cosign does not store card or bank details.

PRIVACY
Applications, deals, deliverables, signed terms, and messages are visible only to the people involved. Profiles and campaigns are public only when you publish them. Cosign does not sell personal information.

Cosign is for adults aged 18 and over. Brands and Creators are independent businesses; Cosign is not an employer or talent agency.

Support: https://join-cosign.com/support
Terms and Privacy Policy: https://join-cosign.com
```

**TODO:** the description covers the full product scope. Remove any bullet for a feature that is not enabled in the submitted build (for example Circles, community, contracts, or payments). The README says several flows are still gated. Also confirm the Terms URL; add a Terms link in the description or EULA field if one is hosted at `/terms`.

## 2. Age rating (questionnaire answers)

| Question | Answer |
|---|---|
| Cartoon or fantasy violence; realistic violence | None |
| Sexual content or nudity; profanity or crude humor | None |
| Horror/fear themes; alcohol, tobacco, drugs | None |
| Medical/treatment information | None |
| Gambling / simulated gambling / contests | None |
| Unrestricted web access | No |
| **User-generated content** (messages, community posts, profiles) | **Yes**. Moderation: user reports, support tickets, Community Guidelines, staff review (confirm blocking and report flows ship in the build) |
| Messaging / chat between users | Yes |

Expected rating: 12+ or 17+, depending on App Store Connect's UGC calculation. Set the age floor to **18+ if offered**; the Terms require users to be 18 or older. Not a Kids Category app.

## 3. App Privacy questionnaire

**Tracking: No.** The privacy policy says Cosign does not sell personal information or share it for cross-context behavioral advertising. Do not enable the ATT prompt. Confirm no SDK in the build tracks users.

All data below is **linked to the user** (it ties to an account). Purposes: App Functionality unless noted.

| Apple data type | Collected | Linked | Purpose | Source in policy |
|---|---|---|---|---|
| Contact Info: Email Address | Yes | Yes | App Functionality, account security | Account and identity |
| Contact Info: Name | Yes | Yes | App Functionality | Profile display or legal name, typed signer name |
| Contact Info: Other (handle, business details) | Yes | Yes | App Functionality | Profile |
| User Content: Photos (profile image, work samples) | Yes | Yes | App Functionality | Profile |
| User Content: Other User Content (briefs, applications, deliverable links, contracts and signatures, posts) | Yes | Yes | App Functionality | Campaign, contract, and community records |
| User Content: Customer Support | Yes | Yes | App Functionality | Support tickets and reports |
| Messages: Other (in-app messages) | Yes | Yes | App Functionality | Campaign and deal messages |
| Financial Info: Payment Info / Other Financial Info (quoted amounts, payment and payout status, Stripe references) | Yes | Yes | App Functionality | Card and bank details are handled by Stripe and not stored by Cosign. Confirm in the build whether any card entry occurs in a Stripe-hosted view |
| Identifiers: User ID | Yes | Yes | App Functionality, security | Account identifiers |
| Identifiers: Device ID (push token) | Yes, only if notifications enabled | Yes | App Functionality | Push token |
| Usage Data: Product Interaction | Yes, only if user opts in | Yes | Analytics | Opt-in product analytics |
| Diagnostics: Other Diagnostic Data (app version, security and IP logs) | Yes | Yes | App Functionality, security | Usage and device data |
| Other Data: social account metrics (handle, profile and post metrics after authorization) | Yes | Yes | App Functionality | Social connections |

Not collected: precise or coarse location, contacts, health, browsing history, search history, sensitive info, advertising data. Government-ID images and tax IDs are explicitly not to be sent to Cosign. If identity or business verification runs through a provider with in-app capture, **TODO**: re-check this table.

**TODO:** compare against the final SDK list before publishing; the "Privacy Nutrition Label" must match the app's `PrivacyInfo.xcprivacy`.

## 4. App Review notes

```
Cosign is a two-sided marketplace and work platform for adults (18+). Brands post marketing campaigns (TikTok Shop, UGC, Meta Ads). Independent Creators apply, sign a contract in the app, submit deliverables as links, and are paid by the Brand.

Payments and Guideline 3.1.3(e): All payments are Brands paying independent Creators for real-world marketing services (content creation and advertising work) performed outside the app. Payments are processed by Stripe. The app sells no digital goods, content, subscriptions, or features, and nothing is unlocked by payment, so In-App Purchase does not apply. Cosign charges a $0 platform fee and has no subscriptions.

[CONFIRM BEFORE SUBMISSION: pick one and delete the other]
(a) Live payments and payouts are disabled in this build until launch. Payment and payout screens show their status truthfully and no money moves.
(b) Live Stripe payments are enabled; the demo accounts use Stripe test mode.

Sign-in: email and password. Sign in with Apple is offered with any other third-party/social sign-in. [TODO: confirm provider setup in the shipped build]

DEMO ACCOUNTS (TODO, OWNER MUST PROVIDE. Do not submit with these blank):
  Creator account email:    TODO
  Creator account password: TODO
  Brand account email:      TODO
  Brand account password:   TODO
  Notes (2FA, email verification, seeded demo campaign): TODO

User-generated content: users can report content and contact support; the Terms and Community Guidelines prohibit abuse, and staff review reports. [TODO: confirm in-app report and block controls]

Account deletion: [TODO: state where in the app the user can delete the account]

Support: https://join-cosign.com/support
Contact for review questions: [TODO name, phone, email]
```

## 5. Screenshots (6.9-inch iPhone)

Required: 1 to 10 screenshots for the 6.9-inch display (for example 1320×2868 portrait). Apple scales them down for smaller iPhones. Use real build screens with seeded demo data and no fabricated metrics or earnings.

- [ ] 1. Welcome / role choice (Creator or Brand)
- [ ] 2. Creator Desk (home)
- [ ] 3. Campaign Board: browsing open campaigns
- [ ] 4. Campaign detail and apply
- [ ] 5. Contract review and in-app signing
- [ ] 6. Deliverable submission and revision status
- [ ] 7. Campaign messages
- [ ] 8. Brand Desk or Campaigns
- [ ] 9. Brand's applicant review
- [ ] Optional: iPad screenshots (only if iPad is supported). Optional: app preview video.

Rules: no placeholder or debug UI, no status bars with odd carrier text, and no screenshots of unreleased or gated features. The README says approved reference screenshots and logo assets are still pending, so **TODO**: owner sign-off on the screens and the 1024×1024 app icon.

## 6. Other App Store Connect fields

- Price: Free.
- Version "What's New" (first release): `First release of Join Cosign.`
- Content rights: confirms no third-party content; the app connects to TikTok and Google only through their official flows.
- Export compliance: standard HTTPS only, which usually means exempt. Confirm.
- Sign-in required: Yes (provide demo credentials above).
