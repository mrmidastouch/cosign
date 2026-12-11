# SECURITY_PRIVACY_STORAGE_BUCKETS

## Backend boundary

Supabase is the shared source of truth for iOS and web. No business-critical state lives only on-device/browser. RLS and server-side checks enforce private data boundaries.

## Suggested storage buckets

Names are recommended and can be adjusted before migration creation:

### `public-profile-media`
Creator avatars and explicitly public portfolio/profile media. Public-read only where intended; owner/staff-controlled writes.

### `brand-public-media`
Brand logos and other intentionally public brand assets.

### `campaign-public-media`
Public campaign/listing media such as TikTok Shop product images and public example media where policy allows.

### `private-contract-documents`
Generated/signed contract artifacts. Private signed URL/access only to authorized parties/staff. Never public bucket.

### `private-support-attachments`
Bug/support/report screenshots/attachments. Private to reporter and authorized operators.

### `private-verification-evidence`
If business/account verification evidence must be stored. Strongly restricted; prefer provider references where possible.

### General campaign deliverables
Do not create a general deliverable upload bucket for launch because founder direction is link-based deliverables. Profile/example media and specifically approved media flows are separate.

## Prepared profile-media implementation

The twelfth local migration makes `public-profile-media` and `brand-public-media` private Storage buckets. Owners may upload new, UUID-named JPEG/PNG/WebP objects in their profile folder (5 MB maximum). A server RPC checks the Storage object's owner before recording its canonical path. Draft media remains private; only the avatar/logo referenced by a published profile becomes readable through Storage authorization or a short-lived signed URL. Client overwrites and deletes have no policy. The default-off orphan-upload migration and worker are limited to unregistered, unreferenced image objects older than 90 days and exact Staging/local Supabase. Migration `20261028000500` is applied in Staging; the worker and trusted schedule remain disabled, and no cleanup has run. Real-device Storage acceptance and approval of the retention window remain open.

## Prepared Shop product-media implementation

The sixteenth migration selects `campaign-shop-media` for TikTok Shop product images. It is a private 5 MB JPEG/PNG/WebP bucket with immutable UUID-named objects under the campaign ID. An active Brand owner can upload and preview. A server RPC confirms Storage ownership and image MIME before recording a retry-safe path. New Shop draft image rows require that record. Anonymous signing requires a registered image on the current published version of a public Shop campaign and a published Brand profile. Client overwrites and deletes have no policy.

Migration `20261125002450` lets the signed-in Creator request URLs for registered images from the exact version pinned to their own deal. This keeps the product gallery available after a later public revision or listing closure. Anonymous visitors and other Creators need independent permission to sign a URL. Previously issued URLs can remain usable until their expiry. The website passed local upload and signing through the Supabase Storage API. Hosted byte acceptance, controlled cleanup, and reconciliation of older unregistered images remain open.

## Sensitive data rules

- Never store passwords, OAuth secrets, service-role keys, raw bank credentials, tax IDs, or private contract contents in logs.
- Bank/payout onboarding should be provider-hosted/tokenized where possible.
- Ordinary app screens store/show tax/payment status, not raw sensitive values.
- Provider refresh tokens/secrets are server-managed with least privilege.
- Use signed URLs for private objects.
- Audit access to contracts/payment/support/moderation-sensitive records.

## RLS principles

- Creator can read/update own profile/private records according to policy.
- Brand workspace members can read only their brand’s private campaigns/applicants/deals according to membership capabilities.
- The hosted Brand applicant read checks active membership before returning any row. It exposes only published Creator profile fields and the social connection evidence explicitly selected for that application. Migration 23 removes authenticated direct-table read access to `provider_account_id`; the 2026-09-29 hosted check confirmed neither `authenticated` nor `anon` can select that column. Controlled Brand-account acceptance of the applicant reader remains outstanding.
- Public campaign table/version reads require a published public campaign under a published Brand profile; migration 19 aligns direct RLS with Board and detail RPC visibility. Active Brand members retain their own workspace reads. The 2026-09-29 hosted catalog check confirmed both anonymous and authenticated campaign policies use the published-Brand guard; real-row behavior still needs a controlled published campaign.
- Deal parties can read the shared deal record; unrelated users cannot.
- Migration twenty-five implements that shared deal read with active Brand membership or the accepted Creator's user ID. The unsent commercial contract draft is readable only by active Brand members; no client has direct write access to either table. Its private notification outbox is server-only. This access model is hosted; authenticated account verification remains outstanding.
- Migration twenty-six adds an owner-only Creator Deals card RPC. It reads accepted deals and pinned public-facing campaign/Brand fields without returning the Brand-only commercial draft or unrelated applicants. This read is hosted; authenticated account verification remains outstanding.
- Migration twenty-seven creates private accepted-deal threads. Only the deal's Creator and active members of its Brand workspace can invoke the message read/send RPCs; clients have no direct grants on thread, message, or notification-outbox tables. The server audits message IDs and deal IDs without body text. A revoked Brand member loses thread access immediately, and any later notification worker must check membership again before delivery. Archive keeps authorized history readable. For unknown sends, the gated web preview keeps the original message and UUID in user/deal-scoped tab session storage; the unrouted iOS preview stores that attempt in the device Keychain with device-only, after-first-unlock access. Both clear it after confirmation or definitive rejection. This schema is hosted; authenticated account verification remains outstanding.
- Migration twenty-eight adds a Brand Inbox read for accepted private threads. The definer checks the requested workspace's active membership before returning any campaign or Creator context, and returns only a truncated latest-message preview with no staff actor or Creator user ID. Revoked members lose Inbox access. The read is hosted; authenticated account verification remains outstanding.
- Migration twenty-nine adds shared campaign rooms with distinct Main chat and Announcement channels. Only active Brand members or Creators with an accepted deal for that campaign can read. Creators may post only to Main chat while their deal is active; Brand announcements are checked server-side. Message bodies are absent from audit details, notification intents are private, and neither channel has direct client table grants. Archived campaigns preserve readable history and reject new posts. This schema is hosted; authenticated account verification remains outstanding.
- Migration thirty-one projects private-message and campaign-room outbox intents into a private in-app feed. It stores only event IDs, party context, and exact target paths, with no message body. Reads, badge counts, and mark-read recheck current party access; a revoked Brand member cannot access old rows. No direct client table grant or push/email success is implied. This schema is hosted; authenticated account verification remains outstanding.
- Private circle content requires membership.
- Friend analytics requires explicit share relationship/scope.
- Staff access requires capability and audit; no blanket client-side staff flag.
- Every private Staff operation requires an active separately provisioned Staff account, an AAL2 session, and that operation's specific capability. Revoking the Staff account immediately denies those operations even if an old capability row remains.
- Credit ledger/payment ledger cannot be arbitrarily mutated by client roles.

## Privacy classes

`PUBLIC`: intentionally public profile/listing data.
`ROLE_SCOPED`: visible to a creator, brand workspace, or staff role.
`DEAL_SCOPED`: visible to parties/authorized staff for one campaign/deal.
`RELATIONSHIP_SCOPED`: friend/circle membership sharing.
`SENSITIVE`: contracts, payment/tax/verification/support evidence.
`INTERNAL`: moderation, risk, audit, integration operations.

## Website legal/support pages

The shared website hosts canonical Privacy Policy, Terms of Service, Community Guidelines, support/contact, and account-deletion instructions. App links should open these canonical routes. Draft/spec text is not final legal advice; publish only after review.
