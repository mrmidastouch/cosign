# API_CONTRACTS

These are logical service contracts, not mandatory URL names. Keep iOS and web behavior on the same domain operations rather than reimplementing business rules independently.

## Auth.beginCreatorSignup

**Purpose:** Start creator auth/onboarding session.

**Required properties:**
- Authenticated/authorized actor where applicable.
- Input validation against current locked business rules.
- Idempotency key for retry-sensitive create/transition operations.
- Current-state/version check for state-machine mutations.
- Structured error code plus user-safe message mapping.
- Audit/domain event for consequential changes.
- Notification side effects after commit, not before.
- No success response until authoritative server state is committed.
- RLS/server authorization remains effective even if client calls operation manually.

**Client behavior:**
- Disable accidental duplicate taps while request is in flight.
- Preserve draft/input on recoverable failure.
- On timeout/unknown result, query authoritative object state before retrying mutation.
- Never infer success from optimistic UI alone for money, signatures, publication, or application submission.

## Auth.beginBrandSignup

**Purpose:** Start brand auth/onboarding session.

**Current RPC identity result:** `begin_brand_signup` returns a brand workspace UUID. Onboarding drafts use the related `brand_workspaces.profile_id`; clients must resolve that owner-readable profile UUID before loading or saving a brand draft.

**Required properties:**
- Authenticated/authorized actor where applicable.
- Input validation against current locked business rules.
- Idempotency key for retry-sensitive create/transition operations.
- Current-state/version check for state-machine mutations.
- Structured error code plus user-safe message mapping.
- Audit/domain event for consequential changes.
- Notification side effects after commit, not before.
- No success response until authoritative server state is committed.
- RLS/server authorization remains effective even if client calls operation manually.

**Client behavior:**
- Disable accidental duplicate taps while request is in flight.
- Preserve draft/input on recoverable failure.
- On timeout/unknown result, query authoritative object state before retrying mutation.
- Never infer success from optimistic UI alone for money, signatures, publication, or application submission.

## Auth.passwordRecovery

**Prepared web preview:** `resetPasswordForEmail(email, redirectTo)` uses the configured Supabase Auth email flow and a fixed `/auth/callback?flow=recovery` destination. The request UI gives the same account-neutral response regardless of whether the email exists. After PKCE code exchange, the callback routes only to `/auth/recovery/new-password`; that page and its `updateUser({password})` call require a current server-confirmed user session. A returned updated user ID must match that session before success is shown.

**Prepared native preview:** iOS email signup sends a confirmation link to `<PRODUCT_BUNDLE_IDENTIFIER>://auth/signup-confirmation`; the app accepts only its bundle-matched scheme, the `auth` host, the exact confirmation path, and a valid PKCE callback. The confirmed Supabase session continues into role-specific Creator or Brand setup. The flag `COSIGN_ENABLE_EMAIL_SIGNUP_PREVIEW` defaults off until the final redirect URL, confirmation template, and controlled signup round trip pass. Native recovery separately redirects to `<PRODUCT_BUNDLE_IDENTIFIER>://auth/recovery`; the same strict route and PKCE exchange apply, and the new-password form appears only after exchange succeeds. Password update requires a current server-confirmed user, and the returned user ID must match it. `COSIGN_ENABLE_EMAIL_RECOVERY_PREVIEW` also defaults off until its reset template, redirect allowlist, and controlled live round trip pass. The final iOS URL scheme depends on the founder's final bundle identifier.

## Auth.reserveHandle

**Purpose:** Atomically validate/reserve Cosign handle.

**Required properties:**
- Authenticated/authorized actor where applicable.
- Input validation against current locked business rules.
- Idempotency key for retry-sensitive create/transition operations.
- Current-state/version check for state-machine mutations.
- Structured error code plus user-safe message mapping.
- Audit/domain event for consequential changes.
- Notification side effects after commit, not before.
- No success response until authoritative server state is committed.
- RLS/server authorization remains effective even if client calls operation manually.

**Client behavior:**
- Disable accidental duplicate taps while request is in flight.
- Preserve draft/input on recoverable failure.
- On timeout/unknown result, query authoritative object state before retrying mutation.
- Never infer success from optimistic UI alone for money, signatures, publication, or application submission.

## Auth.completeOnboarding

**Purpose:** Finalize role-specific onboarding.

**Prepared operations:** `complete_creator_onboarding(profile_id, expected_revision, request_id)` and `complete_brand_onboarding(profile_id, expected_revision, request_id)` are owner-only transitions in the eleventh migration, now applied to the connected project. They validate the latest role-specific draft, require its review screen, copy final fields into RLS-protected profile-detail records, publish the profile, and write one audit event. A retry with the same request ID returns the profile ID without another side effect; stale edits and a different completion request fail. Creator completion requires at least one provider-verified initial social connection, with at most two active connections per platform at completion. Brand completion requires a registered media record for its logo; optional creator avatars require one too. The base work-email format check does not verify the email or business. A later migration also requires trusted server-recorded proof of the Brand work email before profile publication. Its challenge delivery and verification callback are not deployed, so Brand completion remains gated until that round trip is configured and tested. Creator provider linking, hosted media upload acceptance, and live user-facing completion flows are also pending.

**Profile media preparation:** The twelfth migration, now applied to the connected project, creates private `public-profile-media` and `brand-public-media` buckets. Authenticated owners upload a new JPEG/PNG/WebP object of at most 5 MB under their profile UUID; overwrites and client deletes have no policy. `register_profile_media(profile_id, bucket_id, object_name, request_id)` confirms the object's Storage owner and returns the canonical bucket-prefixed path with one audit event. An exact retry returns the same path. Drafts should store the returned path, not an unverified typed value. Web and iOS services can request short-lived signed URLs for owner previews and published avatar/logo reads. Local SQL policy tests pass; hosted Storage API behavior is unverified.

**Required properties:**
- Authenticated/authorized actor where applicable.
- Input validation against current locked business rules.
- Idempotency key for retry-sensitive create/transition operations.
- Current-state/version check for state-machine mutations.
- Structured error code plus user-safe message mapping.
- Audit/domain event for consequential changes.
- Notification side effects after commit, not before.
- No success response until authoritative server state is committed.
- RLS/server authorization remains effective even if client calls operation manually.

**Client behavior:**
- Disable accidental duplicate taps while request is in flight.
- Preserve draft/input on recoverable failure.
- On timeout/unknown result, query authoritative object state before retrying mutation.
- Never infer success from optimistic UI alone for money, signatures, publication, or application submission.

## Profiles.updateCreatorProfile

**Purpose:** Update creator-owned profile fields.

**Required properties:**
- Authenticated/authorized actor where applicable.
- Input validation against current locked business rules.
- Idempotency key for retry-sensitive create/transition operations.
- Current-state/version check for state-machine mutations.
- Structured error code plus user-safe message mapping.
- Audit/domain event for consequential changes.
- Notification side effects after commit, not before.
- No success response until authoritative server state is committed.
- RLS/server authorization remains effective even if client calls operation manually.

**Client behavior:**
- Disable accidental duplicate taps while request is in flight.
- Preserve draft/input on recoverable failure.
- On timeout/unknown result, query authoritative object state before retrying mutation.
- Never infer success from optimistic UI alone for money, signatures, publication, or application submission.

## Profiles.updateBrandProfile

**Purpose:** Update brand workspace profile.

**Required properties:**
- Authenticated/authorized actor where applicable.
- Input validation against current locked business rules.
- Idempotency key for retry-sensitive create/transition operations.
- Current-state/version check for state-machine mutations.
- Structured error code plus user-safe message mapping.
- Audit/domain event for consequential changes.
- Notification side effects after commit, not before.
- No success response until authoritative server state is committed.
- RLS/server authorization remains effective even if client calls operation manually.

**Client behavior:**
- Disable accidental duplicate taps while request is in flight.
- Preserve draft/input on recoverable failure.
- On timeout/unknown result, query authoritative object state before retrying mutation.
- Never infer success from optimistic UI alone for money, signatures, publication, or application submission.

## Profiles.connectSocial

**Purpose:** Begin provider authorization.

**Required properties:**
- Authenticated/authorized actor where applicable.
- Input validation against current locked business rules.
- Idempotency key for retry-sensitive create/transition operations.
- Current-state/version check for state-machine mutations.
- Structured error code plus user-safe message mapping.
- Audit/domain event for consequential changes.
- Notification side effects after commit, not before.
- No success response until authoritative server state is committed.
- RLS/server authorization remains effective even if client calls operation manually.

**Client behavior:**
- Disable accidental duplicate taps while request is in flight.
- Preserve draft/input on recoverable failure.
- On timeout/unknown result, query authoritative object state before retrying mutation.
- Never infer success from optimistic UI alone for money, signatures, publication, or application submission.

## Profiles.setFeaturedAccounts

**Purpose:** Set creator-chosen featured accounts.

**Required properties:**
- Authenticated/authorized actor where applicable.
- Input validation against current locked business rules.
- Idempotency key for retry-sensitive create/transition operations.
- Current-state/version check for state-machine mutations.
- Structured error code plus user-safe message mapping.
- Audit/domain event for consequential changes.
- Notification side effects after commit, not before.
- No success response until authoritative server state is committed.
- RLS/server authorization remains effective even if client calls operation manually.

**Client behavior:**
- Disable accidental duplicate taps while request is in flight.
- Preserve draft/input on recoverable failure.
- On timeout/unknown result, query authoritative object state before retrying mutation.
- Never infer success from optimistic UI alone for money, signatures, publication, or application submission.

## Campaigns.listPublicBoardCards

**Purpose:** Return real discoverable campaign cards without exposing Brand workspace records or unpublished brief versions.

**Prepared operation:** The seventeenth migrations adds `list_public_campaign_cards(kind?, search?, before_at?, before_id?, limit?)`. It caps pages at 50 and returns a cursor-friendly `(published_at, campaign_id)` order. It reads only public campaigns in `published` state under a published Brand profile and joins the fixed `published_version`; a newer draft never changes the card. It includes the public Brand identity and, for Shop only, the first registered image path from the published version. Application intake can be paused while the card remains visible. Ratings and verified metrics are absent until real records exist. Web and iOS readers are prepared; a gated web Board preview calls the reader only when explicitly enabled and a completed Creator is signed in. The matching native view is compiled but unrouted. The hosted RPC still needs a real published-campaign test.

**Prepared detail read:** The eighteenth migrations adds `get_public_campaign_detail(campaign_id)`, returning `null` for any absent, private, non-published, or unpublished-Brand campaign. The JSON result contains the fixed published brief and category-specific fields, examples, and registered Shop gallery paths, with Brand public identity but no Brand workspace or owner identifiers. Gated web and unrouted native iOS detail sheets call it through separate anonymous clients; their Apply actions use the hosted application RPC only when the published intake and deadline allow it. The detail RPC is hosted and still needs a real published-campaign test.

**Intake presentation:** Both client previews treat an `open` intake whose `applications_close_at` is at or before the current time as closed, matching the `submit_campaign_application` server check. The server remains authoritative for submission, including a deadline that passes while a screen is open.

**Direct-read alignment:** The nineteenth migrations changes campaign and version RLS so a direct table read also requires a published Brand for anonymous or unrelated authenticated readers. Active Brand members retain their own workspace reads. This repair is hosted; the anonymous path still needs runtime verification.

## Profiles.listPublicBrandCampaigns (migration 48, hosted 2026-09-29)

**Purpose:** Show a Brand's real, public campaign listings on its published profile without scanning the global Board or exposing workspace data.

**Prepared operation:** `list_public_brand_campaign_cards(brand_handle, before_at?, before_id?, limit?)` requires one exact, canonical Brand handle, caps the returned page at 21 rows, and orders by `(published_at, campaign_id)`. It returns only campaigns that are public, published, and owned by that published Brand profile. Each card joins the fixed `published_version`, public Brand identity, intake state, public compensation and deliverables, and the first registered Shop image path. A newer draft, invite-only campaign, unpublished Brand, workspace ID, owner ID, and work email are excluded. Execution is limited to anonymous and authenticated readers; the function exposes no direct table grants. The web and native iOS readers fetch a one-row pagination lookahead and sign only validated public media paths. Their separate preview flags also require the matching gated Board/detail route to be ready. Empty, error, and unavailable states are explicit, and both Brand trust panels state that verified feedback is not available rather than inventing a rating. Migration 48 is hosted; keep these previews off until a real published campaign and controlled-account reads are verified.

**Brand Campaigns list:** The twentieth migrations prepares `list_brand_campaign_summaries(workspace_id, before_at?, before_id?, limit?)`. It requires a current active Brand membership before reading any rows, caps pages at 50, orders by `(updated_at, campaign_id)`, and returns the display version (published when present, otherwise latest draft), the latest draft title, and applicant counts for the current published version. Web and iOS readers and gated read-only previews are prepared. It is hosted but still needs testing with an authenticated Brand account.

## Campaigns.saveCampaignDraft

**Purpose:** Create/update campaign draft.

**Prepared operations:** `create_campaign_draft(workspace_id, kind, visibility, request_id)` atomically creates an empty version-1 draft for an active brand owner. The type-specific `save_shop_campaign_draft`, `save_ugc_campaign_draft`, and `save_meta_ads_campaign_draft` RPCs accept a complete editor snapshot, the current `expected_version`, and a request UUID. Each successful save writes one new version, its matching category details, and one audit event. An identical retry returns the original version; changed input with the same key or a stale version fails. The caller must preserve the request UUID and payload across an unknown-result retry and use a new key for a changed edit. These RPCs are applied to the connected project. No save publishes a listing; publication still needs category validation and its own operation.

**Web preview:** The default-off Brand Campaigns route offers public draft creation and an owner-only edit route for Shop, UGC, and Meta Ads. Local validation runs before a save attempt is pinned. While a response is uncertain, the UI permits only an exact retry of the original request; it retains newer unsaved edits separately. A confirmed response advances the local version only when it equals the expected next version. Definitive server rejections release the attempt for correction. The Shop editor now prepares private photo upload/registration, signed previews, and gallery reorder/replace/remove against hosted migration sixteen. It keeps the original file and upload plan across uncertain retries. The preview has not been exercised with a real hosted Brand account or Storage API.

**Native preview:** The unrouted Brand Campaigns SwiftUI view also creates public drafts and navigates to an owner-checked editor for all three categories. It pins the converted save content, category fields, expected version, and request UUID as one attempt, so a retry cannot pick up newer local edits. It confirms only the next version and keeps local edits visible after errors. Its Shop picker converts a readable image to JPEG, then uses the same stable upload/registration plan and signed gallery previews, with reorder, replace, and remove controls. The unsigned generic Simulator build passes; no device runtime or hosted account has exercised this path.

**Shop media preparation:** The sixteenth migrations adds `register_shop_campaign_media(campaign_id, object_name, request_id)` and a private `campaign-shop-media` bucket. Active Brand owners upload a new UUID-named JPEG/PNG/WebP image (up to 5 MB) under the campaign UUID. The registration RPC confirms Storage owner and MIME, returns the bucket-prefixed path, and audits only the first successful request. New Shop image rows must reference a registered path for the same campaign; a matching request retry returns the same path. Only referenced images from a currently published public Shop version under a published Brand can be read anonymously. Web and iOS clients prepare a stable upload plan, retry uncertain results through that RPC, and request short-lived signed previews. Both preview Shop editors invoke these services. This migration is applied to the connected project; real authenticated Storage API behavior remains unverified.

**Read contract:** A client first reads the RLS-visible campaign identity, chooses either `latest_version` for draft resume or `published_version` for public reading, then reads that fixed version and its matching type-specific details, examples, and Shop image paths. An empty version-1 placeholder may have no detail row. Later saves do not change which version the current read assembles. The existing table RLS decides whether the caller can see the selected version.

**Required properties:**
- Authenticated/authorized actor where applicable.
- Input validation against current locked business rules.
- Idempotency key for retry-sensitive create/transition operations.
- Current-state/version check for state-machine mutations.
- Structured error code plus user-safe message mapping.
- Audit/domain event for consequential changes.
- Notification side effects after commit, not before.
- No success response until authoritative server state is committed.
- RLS/server authorization remains effective even if client calls operation manually.

**Client behavior:**
- Disable accidental duplicate taps while request is in flight.
- Preserve draft/input on recoverable failure.
- On timeout/unknown result, query authoritative object state before retrying mutation.
- Never infer success from optimistic UI alone for money, signatures, publication, or application submission.

## Campaigns.publishCampaign

**Purpose:** Validate and publish campaign/version.

**Prepared first-publication operation:** Migration twenty-one adds `publish_public_campaign(campaign_id, expected_version, request_id)`. It allows only the first publication of a public draft by an active Brand owner, after checking the Brand's published identity and matching work-email proof, the saved version's common/category-specific brief, nonempty compensation terms, future due/application dates, and 3–10 distinct registered Shop images still backed by owned Storage objects. It sets `published_version`, `published_at`, `state=published`, and `application_intake=open` atomically, records one audit event, and returns the pinned version on an identical request retry. The existing partial unique index enforces one active public listing per Brand/category. Published-brief updates and invite-only campaigns require separate operations because application-version history and rank eligibility are not yet complete. This migration is hosted. The gated web and unrouted native editors offer explicit review/confirm actions for saved versions, read authoritative state before retrying uncertain responses, then reuse the same request key to prove their own publication. Hosted and native runtime behavior remain untested.

**Required properties:**
- Authenticated/authorized actor where applicable.
- Input validation against current locked business rules.
- Idempotency key for retry-sensitive create/transition operations.
- Current-state/version check for state-machine mutations.
- Structured error code plus user-safe message mapping.
- Audit/domain event for consequential changes.
- Notification side effects after commit, not before.
- No success response until authoritative server state is committed.
- RLS/server authorization remains effective even if client calls operation manually.

**Client behavior:**
- Disable accidental duplicate taps while request is in flight.
- Preserve draft/input on recoverable failure.
- On timeout/unknown result, query authoritative object state before retrying mutation.
- Never infer success from optimistic UI alone for money, signatures, publication, or application submission.

## Campaigns.pauseApplications

**Purpose:** Pause/resume new applications independent of deals.

**Prepared operation:** `set_campaign_application_intake(campaign_id, expected_published_version, expected_intake, next_intake, request_id)` accepts only `open → paused` and `paused → open` for a published campaign. It checks active brand-owner membership, serializes concurrent changes, returns the prior result for an identical retry, and audits one successful transition. The campaign state and published version remain unchanged, so a paused-intake listing stays visible while active work continues. `closed` and campaign publication are separate transitions. The eighth migration is applied to the connected project. The gated web and unrouted native Brand campaign editors read authoritative intake and offer pause/resume with version and state checks; an uncertain response reads current state then retries the original request key. No hosted Brand account has exercised these controls yet.

**Required properties:**
- Authenticated/authorized actor where applicable.
- Input validation against current locked business rules.
- Idempotency key for retry-sensitive create/transition operations.
- Current-state/version check for state-machine mutations.
- Structured error code plus user-safe message mapping.
- Audit/domain event for consequential changes.
- Notification side effects after commit, not before.
- No success response until authoritative server state is committed.
- RLS/server authorization remains effective even if client calls operation manually.

**Client behavior:**
- Disable accidental duplicate taps while request is in flight.
- Preserve draft/input on recoverable failure.
- On timeout/unknown result, query authoritative object state before retrying mutation.
- Never infer success from optimistic UI alone for money, signatures, publication, or application submission.

## Campaigns.archiveCampaign

**Purpose:** Close/archive listing without rewriting deals.

**Required properties:**
- Authenticated/authorized actor where applicable.
- Input validation against current locked business rules.
- Idempotency key for retry-sensitive create/transition operations.
- Current-state/version check for state-machine mutations.
- Structured error code plus user-safe message mapping.
- Audit/domain event for consequential changes.
- Notification side effects after commit, not before.
- No success response until authoritative server state is committed.
- RLS/server authorization remains effective even if client calls operation manually.

**Client behavior:**
- Disable accidental duplicate taps while request is in flight.
- Preserve draft/input on recoverable failure.
- On timeout/unknown result, query authoritative object state before retrying mutation.
- Never infer success from optimistic UI alone for money, signatures, publication, or application submission.

## Applications.submitApplication

**Purpose:** Create one creator/campaign application idempotently.

**Prepared operation:** `submit_campaign_application(campaign_id, expected_published_version, selected_connection_ids, pitch, request_id)` creates one application for a completed creator on an open, public, published campaign and pins it to the published brief version. Shop requires a verified Shop connection; Meta Ads requires a verified Instagram/Facebook connection; UGC may be content-only or require a matching known platform. The default is one verified account per platform. A campaign version can explicitly require exactly two accounts on selected platforms through the structured `required_two_account_platforms` field; free text cannot authorize a second account. Shop briefs can name only TikTok Shop, Meta Ads can name Instagram or Facebook, and UGC can name supported platforms (or its single required platform). The server rejects unverified, disconnected, other-owner, wrong-platform, stale-version, paused-intake, expired, private-campaign, extra same-platform, or incomplete required-pair selections. Web and iOS display the version-pinned rule and enforce the same selection limits; the database checks the pair at submission and caps any other platform at one. An identical request retry or same-content duplicate returns the existing application ID without a second audit event. A new submission writes one private brand-notification outbox row for delivery after commit; no notification delivery worker exists yet. `get_application_receipt(campaign_id, version)` exposes only the caller's own application ID for reconciliation; it does not expose brand review status or a persistent Creator Deals list. Brand members can read their campaign's applicant queue and only the connection records selected for those applications. Migrations nine and ten are hosted. Migrations `20260930091307` and `20260930093702` are local and require explicit approval before production application. The gated web and unrouted native campaign detail now have application forms with verified account selection, optional pitch, own receipt lookup, and exact-key retry after an uncertain response. They are not live-testable until a published campaign, completed Creator, and where required a provider-verified account exist.

**Required properties:**
- Authenticated/authorized actor where applicable.
- Input validation against current locked business rules.
- Idempotency key for retry-sensitive create/transition operations.
- Current-state/version check for state-machine mutations.
- Structured error code plus user-safe message mapping.
- Audit/domain event for consequential changes.
- Notification side effects after commit, not before.
- No success response until authoritative server state is committed.
- RLS/server authorization remains effective even if client calls operation manually.

**Client behavior:**
- Disable accidental duplicate taps while request is in flight.
- Preserve draft/input on recoverable failure.
- On timeout/unknown result, query authoritative object state before retrying mutation.
- Never infer success from optimistic UI alone for money, signatures, publication, or application submission.

## Applications.listBrandApplicants

**Purpose:** Read one campaign's applicant queue for an active Brand member.

**Prepared operation:** Migration twenty-two adds `list_brand_applicants(campaign_id, campaign_version, filter, search, before_at, before_id, limit)`. The server checks current workspace membership before reading, caps a page at 50 rows, and orders applications by submission time and ID for stable cursor pagination. It returns the application state/pitch, the Creator's published profile and work examples when available, and only accounts selected for that application. It omits provider account IDs and unselected connections. Search matches published Creator name/handle; filters include `to_review` (submitted plus under review) and the canonical application states. The gated web Brand Campaigns preview and unrouted native Brand Campaigns view open a campaign-scoped applicant page and profile sheet with this read. The RPC is hosted but has not been tested with a real Brand account. Selected reels and verified performance data remain unavailable; Accept/Pass are separate operations.

**Exact applicant destination:** Migration thirty-four adds `get_brand_applicant(application_id, campaign_id)` for an active member of that campaign's Brand workspace. It returns one application with the same profile and selected-account privacy rules as the queue. A separately gated web route and an unrouted native view open that exact application's detail sheet using its pinned campaign version, including after it falls outside the first queue page. The RPC and destinations are hosted but have not been live-account tested.

**Direct-table privacy:** Migration twenty-three revokes authenticated `SELECT` on the whole social connection table and regrants only client-safe columns, excluding `provider_account_id`. This keeps the Creator's own and Brand-selected connection reads working under their existing RLS policies. The hosted project now uses this column-specific grant; real Creator/Brand account behavior still needs verification.

## Applications.acceptApplication

**Purpose:** Brand accepts application and creates next-stage offer/deal relation.

**Prepared operation:** Migration twenty-five adds `accept_campaign_application(application_id, expected_state, request_id)` for an active Brand member. It accepts a submitted or under-review application for a published or paused campaign, but rejects an explicitly closed campaign. The transaction locks the campaign before the application, checks any configured capacity against existing deals, and creates one Creator-visible deal with a versioned, unsent commercial terms draft pinned to the application’s campaign version. It records one audit event and private notification-outbox item. An identical retry returns the same deal ID; changed input or a conflicting decision fails. The disposable database suite and a two-session capacity race pass. The default-off web applicant preview and unrouted native applicant sheet confirm Accept, retain the exact original request after an uncertain response, and present the terms as an unsent draft. The operation is hosted; no real account or native runtime test exists, and the Creator Deals reader remains separately gated. The commercial draft is not a legal contract, and there is no send/sign operation until the final legal template is approved.

**Required properties:**
- Authenticated/authorized actor where applicable.
- Input validation against current locked business rules.
- Idempotency key for retry-sensitive create/transition operations.
- Current-state/version check for state-machine mutations.
- Structured error code plus user-safe message mapping.
- Audit/domain event for consequential changes.
- Notification side effects after commit, not before.
- No success response until authoritative server state is committed.
- RLS/server authorization remains effective even if client calls operation manually.

**Client behavior:**
- Disable accidental duplicate taps while request is in flight.
- Preserve draft/input on recoverable failure.
- On timeout/unknown result, query authoritative object state before retrying mutation.
- Never infer success from optimistic UI alone for money, signatures, publication, or application submission.

## Applications.passApplication

**Purpose:** Brand records private pass.

**Prepared operation:** Migration twenty-four adds `pass_campaign_application(application_id, expected_state, request_id)` for an active Brand member. It accepts only `submitted` or `under_review`, locks the row, checks the exact expected state, and records one audit event plus a private request-key receipt. An identical retry returns `passed`; another decision or changed input conflicts. There is no Creator-facing Passed item or notification. The default-off web and unrouted native applicant profile sheets confirm the decision and keep the original request key after an uncertain response; retry reads authoritative state, then calls the same mutation to prove the result. The operation is hosted but has not been live-tested with a Brand account.

**Required properties:**
- Authenticated/authorized actor where applicable.
- Input validation against current locked business rules.
- Idempotency key for retry-sensitive create/transition operations.
- Current-state/version check for state-machine mutations.
- Structured error code plus user-safe message mapping.
- Audit/domain event for consequential changes.
- Notification side effects after commit, not before.
- No success response until authoritative server state is committed.
- RLS/server authorization remains effective even if client calls operation manually.

**Client behavior:**
- Disable accidental duplicate taps while request is in flight.
- Preserve draft/input on recoverable failure.
- On timeout/unknown result, query authoritative object state before retrying mutation.
- Never infer success from optimistic UI alone for money, signatures, publication, or application submission.

## Deals.getCreatorDealWorkspace

**Prepared read:** Migration thirty-nine adds `get_creator_deal_workspace(deal_id)` for the Creator who owns the exact canonical deal. It returns the campaign version pinned to that deal, safe Brand identity, shared brief fields, examples, Shop image paths, origin, and current deal stage. It does not return the Brand-only `contract_versions.commercial_terms` draft or any contract/signature data. Cross-Creator and unknown deal IDs return the same unavailable error. The default-off web route and native detail view use the RPC; signed image URLs are created only after checking the expected bucket and owner path. This migration is hosted; live-account verification remains outstanding.

## Campaign.saveDraftWithDeliverables

**Purpose:** Save an explicitly authored, ordered deliverable checklist atomically with the next campaign draft version.

**Prepared operations and reads:** The local fortieth migration adds `save_shop_campaign_draft_with_deliverables`, `save_ugc_campaign_draft_with_deliverables`, and `save_meta_ads_campaign_draft_with_deliverables`. Each item has a client-generated UUID, required title (1–120 characters), and optional instructions (up to 2,000 characters). At most 50 items are accepted. `get_public_campaign_detail` returns items from the published version, and `get_creator_deal_workspace` returns items from the deal's pinned version. The existing free-text `deliverables_summary` remains unchanged and is never converted into checklist items. Campaign due date and signed payment schedule remain campaign-level values; checklist entries do not create individual payment obligations.

**Authorization and retry:** Only the active Brand owner may save. The checklist and base campaign draft share one database transaction and the same request UUID; exact retries return the original version, while changed items under a reused key conflict. Checklist data is stored on that immutable campaign version. The web/iOS editors and published/deal-pinned brief readers are wired against this hosted migration. Deal-level submission and review transitions are defined by migration 41 below.

## Applications.directOutreach

**Purpose:** Start campaign-scoped outreach.

**Discovery prerequisite:** Migration thirty-six adds `list_brand_discoverable_creators(workspace_id, search?, campaign_type?, before_at?, before_id?, limit?)`. It requires current membership in a published Brand workspace, returns only published and completed Creator profile fields, caps each page at 50, and orders by `(published_at, profile_id)` for stable cursor pagination. Search checks name, handle, and niche; category filtering uses saved Creator campaign interests. It does not expose social connection IDs, selected deal-tracking accounts, work-example URLs, or metrics. Web and iOS readers plus default-off Brand Creator lists are prepared. This read is hosted and does not create an outreach offer, deal, or capacity reservation.

**Prepared operation:** Migration thirty-seven adds `send_campaign_outreach_offer(workspace_id, campaign_id, expected_version, creator_profile_id, request_id, message_id, message)`. It requires an active Brand workspace member, a published public campaign at the expected published version, and a published, completed Creator profile. One transaction creates a campaign-version-pinned offer, canonical Creator deal, unsent contract draft, private deal thread, initial message, notification intent, and audit event. The caller's request and message IDs make an uncertain retry exact and conflict on changed input. An offer prevents a duplicate application or parallel deal for that Creator and campaign. It reserves campaign capacity only after the contract reaches `signed`; migration thirty-seven updates application acceptance to count application deals and signed outreach deals. `list_creator_deal_cards` returns `deal_origin` as `campaign_application` or `brand_outreach` so the Creator can distinguish how the deal started.

Migration thirty-eight adds the same `deal_origin` to `list_brand_private_inbox` so Brand Inbox can label outreach separately from accepted applications without exposing the private offer ID.

**Prepared client:** Default-off web and native composers in Brand Creator discovery filter to published public campaigns, store uncertain requests with their original IDs and message (tab session storage on web and Keychain on iOS), and open the canonical private deal conversation after confirmation. Creator Deals and Brand Inbox web and native readers distinguish received/sent Brand outreach from an application acceptance. The native switch also requires the Brand Creator, Campaigns, and Inbox preview switches. The migrations are hosted; those clients remain gated and lack real-account/signing tests. There is no signing transition in this slice.

**Required properties:**
- Authenticated/authorized actor where applicable.
- Input validation against current locked business rules.
- Idempotency key for retry-sensitive create/transition operations.
- Current-state/version check for state-machine mutations.
- Structured error code plus user-safe message mapping.
- Audit/domain event for consequential changes.
- Notification side effects after commit, not before.
- No success response until authoritative server state is committed.
- RLS/server authorization remains effective even if client calls operation manually.

**Client behavior:**
- Disable accidental duplicate taps while request is in flight.
- Preserve draft/input on recoverable failure.
- On timeout/unknown result, query authoritative object state before retrying mutation.
- Never infer success from optimistic UI alone for money, signatures, publication, or application submission.

## Contracts.generateContract

**Purpose:** Generate deal contract from template/terms.

**Required properties:**
- Authenticated/authorized actor where applicable.
- Input validation against current locked business rules.
- Idempotency key for retry-sensitive create/transition operations.
- Current-state/version check for state-machine mutations.
- Structured error code plus user-safe message mapping.
- Audit/domain event for consequential changes.
- Notification side effects after commit, not before.
- No success response until authoritative server state is committed.
- RLS/server authorization remains effective even if client calls operation manually.

**Client behavior:**
- Disable accidental duplicate taps while request is in flight.
- Preserve draft/input on recoverable failure.
- On timeout/unknown result, query authoritative object state before retrying mutation.
- Never infer success from optimistic UI alone for money, signatures, publication, or application submission.

## Contracts.listBrandDrafts and Contracts.savePrivateDraft (migration 49, hosted 2026-09-29)

**Purpose:** Let an active Brand workspace review accepted work and prepare private terms on an unsent draft.

**Prepared operations:** `list_brand_contract_cards(workspace_id, before_at?, before_id?, limit?)` checks active membership and returns a capped, cursor-paginated set of safe display fields rather than raw `commercial_terms`. `save_brand_contract_draft_terms(deal_id, expected_version, request_id, payment_schedule, additional_terms)` appends an immutable `draft_generated` version, keeps the accepted campaign's compensation and deliverables pinned, and records a content-free audit event. It requires an active Brand member, an editable deal stage, the current unsent draft version, a supported payment schedule, and at most 5,000 characters of additional terms. An exact retry returns its original version; reuse of the key with changed input and stale versions fail. Direct client writes to the contract or private idempotency tables are denied.

**Scope boundary:** These operations do not create legal-template terms, expose drafts to Creators, send or sign contracts, or change payout/payment state. The web and native Brand Contracts screens remain default-off previews pending controlled Brand-account acceptance. Migration 49 is hosted. Legal review is still required before any send/sign flow is built.

**Client behavior:** Pin the request UUID and payload during uncertain saves; offer only an exact retry until the result is known. Preserve the Brand's form contents after an error, refresh on stale-version conflicts, and identify the saved version as private and unsent.

## Contracts.sendContract

**Purpose:** Send version for creator review.

**Required properties:**
- Authenticated/authorized actor where applicable.
- Input validation against current locked business rules.
- Idempotency key for retry-sensitive create/transition operations.
- Current-state/version check for state-machine mutations.
- Structured error code plus user-safe message mapping.
- Audit/domain event for consequential changes.
- Notification side effects after commit, not before.
- No success response until authoritative server state is committed.
- RLS/server authorization remains effective even if client calls operation manually.

**Client behavior:**
- Disable accidental duplicate taps while request is in flight.
- Preserve draft/input on recoverable failure.
- On timeout/unknown result, query authoritative object state before retrying mutation.
- Never infer success from optimistic UI alone for money, signatures, publication, or application submission.

## Contracts.signContract

**Purpose:** Record typed signature/initial/date/audit.

**Required properties:**
- Authenticated/authorized actor where applicable.
- Input validation against current locked business rules.
- Idempotency key for retry-sensitive create/transition operations.
- Current-state/version check for state-machine mutations.
- Structured error code plus user-safe message mapping.
- Audit/domain event for consequential changes.
- Notification side effects after commit, not before.
- No success response until authoritative server state is committed.
- RLS/server authorization remains effective even if client calls operation manually.

**Client behavior:**
- Disable accidental duplicate taps while request is in flight.
- Preserve draft/input on recoverable failure.
- On timeout/unknown result, query authoritative object state before retrying mutation.
- Never infer success from optimistic UI alone for money, signatures, publication, or application submission.

## Contracts.withdrawPreStart

**Purpose:** Withdraw offer before campaign start.

**Required properties:**
- Authenticated/authorized actor where applicable.
- Input validation against current locked business rules.
- Idempotency key for retry-sensitive create/transition operations.
- Current-state/version check for state-machine mutations.
- Structured error code plus user-safe message mapping.
- Audit/domain event for consequential changes.
- Notification side effects after commit, not before.
- No success response until authoritative server state is committed.
- RLS/server authorization remains effective even if client calls operation manually.

**Client behavior:**
- Disable accidental duplicate taps while request is in flight.
- Preserve draft/input on recoverable failure.
- On timeout/unknown result, query authoritative object state before retrying mutation.
- Never infer success from optimistic UI alone for money, signatures, publication, or application submission.

## Deals.listCreatorDeals

**Prepared read:** Migration twenty-six adds `list_creator_deal_cards(before_at?, before_id?, limit?)`, returning accepted work from the canonical `deals` table only to its Creator. The capped `(accepted_at, deal_id)` cursor order is stable, and each card uses the campaign version pinned when the application was accepted. Brand identity and deal stage remain readable after public listing closure. It omits the Brand-only unsent commercial draft, private workspace and actor IDs, and all Pending/Passed applications. The disposable SQL test covers owner privacy, empty states, closed listings, and cursor/input limits. The default-off web `/deals` preview and unrouted native view use this read for a sparse first-use state or accepted-work cards, and label pending terms as unsent. This is hosted, but real authenticated/runtime testing remains outstanding.

## Deals.startDeal

**Purpose:** Transition signed pre-start to active.

**Required properties:**
- Authenticated/authorized actor where applicable.
- Input validation against current locked business rules.
- Idempotency key for retry-sensitive create/transition operations.
- Current-state/version check for state-machine mutations.
- Structured error code plus user-safe message mapping.
- Audit/domain event for consequential changes.
- Notification side effects after commit, not before.
- No success response until authoritative server state is committed.
- RLS/server authorization remains effective even if client calls operation manually.

**Client behavior:**
- Disable accidental duplicate taps while request is in flight.
- Preserve draft/input on recoverable failure.
- On timeout/unknown result, query authoritative object state before retrying mutation.
- Never infer success from optimistic UI alone for money, signatures, publication, or application submission.

## Deals.submitDeliverableLink

**Purpose:** Submit/version deliverable link.

**Required properties:**
- Authenticated/authorized actor where applicable.
- Input validation against current locked business rules.
- Idempotency key for retry-sensitive create/transition operations.
- Current-state/version check for state-machine mutations.
- Structured error code plus user-safe message mapping.
- Audit/domain event for consequential changes.
- Notification side effects after commit, not before.
- No success response until authoritative server state is committed.
- RLS/server authorization remains effective even if client calls operation manually.

**Client behavior:**
- Disable accidental duplicate taps while request is in flight.
- Preserve draft/input on recoverable failure.
- On timeout/unknown result, query authoritative object state before retrying mutation.
- Never infer success from optimistic UI alone for money, signatures, publication, or application submission.

## Deals.requestRevision

**Purpose:** Record feedback/revision request.

**Required properties:**
- Authenticated/authorized actor where applicable.
- Input validation against current locked business rules.
- Idempotency key for retry-sensitive create/transition operations.
- Current-state/version check for state-machine mutations.
- Structured error code plus user-safe message mapping.
- Audit/domain event for consequential changes.
- Notification side effects after commit, not before.
- No success response until authoritative server state is committed.
- RLS/server authorization remains effective even if client calls operation manually.

**Client behavior:**
- Disable accidental duplicate taps while request is in flight.
- Preserve draft/input on recoverable failure.
- On timeout/unknown result, query authoritative object state before retrying mutation.
- Never infer success from optimistic UI alone for money, signatures, publication, or application submission.

## Deals.approveDeliverable

**Purpose:** Approve one deliverable.

**Required properties:**
- Authenticated/authorized actor where applicable.
- Input validation against current locked business rules.
- Idempotency key for retry-sensitive create/transition operations.
- Current-state/version check for state-machine mutations.
- Structured error code plus user-safe message mapping.
- Audit/domain event for consequential changes.
- Notification side effects after commit, not before.
- No success response until authoritative server state is committed.
- RLS/server authorization remains effective even if client calls operation manually.

**Client behavior:**
- Disable accidental duplicate taps while request is in flight.
- Preserve draft/input on recoverable failure.
- On timeout/unknown result, query authoritative object state before retrying mutation.
- Never infer success from optimistic UI alone for money, signatures, publication, or application submission.

**Migration 41 operations:**
- `list_deal_deliverables(p_deal_id)` returns the explicit checklist snapshotted
  from the deal's pinned campaign version, current state, current submission,
  reviewed version, and review history. Submission URLs and revision feedback
  are visible only to the deal's Creator and active Brand workspace members.
- `submit_deal_deliverable_link(p_deal_id, p_deliverable_id,
  p_expected_version, p_request_id, p_url)` lets the deal's Creator submit or
  replace an HTTPS link. Replacements are allowed before review and after a
  revision request; beginning review locks the exact submitted version.
- `begin_deal_deliverable_review(p_deal_id, p_deliverable_id,
  p_expected_version, p_request_id)` starts review for an active Brand member.
- `request_deal_deliverable_revision(p_deal_id, p_deliverable_id,
  p_expected_version, p_request_id, p_feedback)` requests a revision with
  required bounded feedback. The Creator can then submit a new version while
  retaining the reviewed version and feedback in history.
- `approve_deal_deliverable(p_deal_id, p_deliverable_id,
  p_expected_version, p_request_id)` approves the reviewed version. This
  approves that item only; it does not complete the deal or change payment.
- Mutations require an in-progress deal with a signed current contract, an
  authorized deal participant, an expected version, and a request UUID. Exact
  retries return the prior result; reusing a UUID with a different payload
  fails. Concurrent replacement and review are serialized on the deal row.
- Migration 41 snapshots explicit checklist items into each deal at creation
  and backfills existing deals from their pinned version. It never infers
  deliverables from the free-text campaign summary. Client writes to the
  underlying tables are revoked; callers use authenticated RPCs.
- The web Creator deal workspace and Brand inbox panel are behind their
  default-off previews. Native Creator and Brand entry points also require
  `COSIGN_ENABLE_DEAL_DELIVERABLES_PREVIEW=YES` plus the matching deal-workspace
  or Brand Inbox preview. Role-specific notification readers accept only the
  new event's matching role and exact deal/item target, then focus that item.
  Hosted migration and runtime verification remain separate release gates.

## Deals.markComplete

**Purpose:** Creator marks campaign complete.

**Required properties:**
- Authenticated/authorized actor where applicable.
- Input validation against current locked business rules.
- Idempotency key for retry-sensitive create/transition operations.
- Current-state/version check for state-machine mutations.
- Structured error code plus user-safe message mapping.
- Audit/domain event for consequential changes.
- Notification side effects after commit, not before.
- No success response until authoritative server state is committed.
- RLS/server authorization remains effective even if client calls operation manually.

**Client behavior:**
- Disable accidental duplicate taps while request is in flight.
- Preserve draft/input on recoverable failure.
- On timeout/unknown result, query authoritative object state before retrying mutation.
- Never infer success from optimistic UI alone for money, signatures, publication, or application submission.

## Deals.disputeCompletion

**Purpose:** Brand disputes with reason.

**Required properties:**
- Authenticated/authorized actor where applicable.
- Input validation against current locked business rules.
- Idempotency key for retry-sensitive create/transition operations.
- Current-state/version check for state-machine mutations.
- Structured error code plus user-safe message mapping.
- Audit/domain event for consequential changes.
- Notification side effects after commit, not before.
- No success response until authoritative server state is committed.
- RLS/server authorization remains effective even if client calls operation manually.

**Client behavior:**
- Disable accidental duplicate taps while request is in flight.
- Preserve draft/input on recoverable failure.
- On timeout/unknown result, query authoritative object state before retrying mutation.
- Never infer success from optimistic UI alone for money, signatures, publication, or application submission.

## Deals.approveCompletion

**Purpose:** Create payment-due transition.

**Required properties:**
- Authenticated/authorized actor where applicable.
- Input validation against current locked business rules.
- Idempotency key for retry-sensitive create/transition operations.
- Current-state/version check for state-machine mutations.
- Structured error code plus user-safe message mapping.
- Audit/domain event for consequential changes.
- Notification side effects after commit, not before.
- No success response until authoritative server state is committed.
- RLS/server authorization remains effective even if client calls operation manually.

**Client behavior:**
- Disable accidental duplicate taps while request is in flight.
- Preserve draft/input on recoverable failure.
- On timeout/unknown result, query authoritative object state before retrying mutation.
- Never infer success from optimistic UI alone for money, signatures, publication, or application submission.

## Payments.submitPayment

**Purpose:** Create transaction from signed schedule/obligation.

**Required properties:**
- Authenticated/authorized actor where applicable.
- Input validation against current locked business rules.
- Idempotency key for retry-sensitive create/transition operations.
- Current-state/version check for state-machine mutations.
- Structured error code plus user-safe message mapping.
- Audit/domain event for consequential changes.
- Notification side effects after commit, not before.
- No success response until authoritative server state is committed.
- RLS/server authorization remains effective even if client calls operation manually.

**Client behavior:**
- Disable accidental duplicate taps while request is in flight.
- Preserve draft/input on recoverable failure.
- On timeout/unknown result, query authoritative object state before retrying mutation.
- Never infer success from optimistic UI alone for money, signatures, publication, or application submission.

## Payments.cancelPreWithdrawal

**Purpose:** Cancel erroneous payout before withdrawal.

**Required properties:**
- Authenticated/authorized actor where applicable.
- Input validation against current locked business rules.
- Idempotency key for retry-sensitive create/transition operations.
- Current-state/version check for state-machine mutations.
- Structured error code plus user-safe message mapping.
- Audit/domain event for consequential changes.
- Notification side effects after commit, not before.
- No success response until authoritative server state is committed.
- RLS/server authorization remains effective even if client calls operation manually.

**Client behavior:**
- Disable accidental duplicate taps while request is in flight.
- Preserve draft/input on recoverable failure.
- On timeout/unknown result, query authoritative object state before retrying mutation.
- Never infer success from optimistic UI alone for money, signatures, publication, or application submission.

## Payments.requestWithdrawal

**Purpose:** Creator requests >= minimum from available balance.

**Required properties:**
- Authenticated/authorized actor where applicable.
- Input validation against current locked business rules.
- Idempotency key for retry-sensitive create/transition operations.
- Current-state/version check for state-machine mutations.
- Structured error code plus user-safe message mapping.
- Audit/domain event for consequential changes.
- Notification side effects after commit, not before.
- No success response until authoritative server state is committed.
- RLS/server authorization remains effective even if client calls operation manually.

**Client behavior:**
- Disable accidental duplicate taps while request is in flight.
- Preserve draft/input on recoverable failure.
- On timeout/unknown result, query authoritative object state before retrying mutation.
- Never infer success from optimistic UI alone for money, signatures, publication, or application submission.

## Payments.applyProcessorEvent

**Purpose:** Idempotent provider webhook/state reconciliation.

**Required properties:**
- Authenticated/authorized actor where applicable.
- Input validation against current locked business rules.
- Idempotency key for retry-sensitive create/transition operations.
- Current-state/version check for state-machine mutations.
- Structured error code plus user-safe message mapping.
- Audit/domain event for consequential changes.
- Notification side effects after commit, not before.
- No success response until authoritative server state is committed.
- RLS/server authorization remains effective even if client calls operation manually.

**Client behavior:**
- Disable accidental duplicate taps while request is in flight.
- Preserve draft/input on recoverable failure.
- On timeout/unknown result, query authoritative object state before retrying mutation.
- Never infer success from optimistic UI alone for money, signatures, publication, or application submission.

## Payments.createAdjustment

**Purpose:** Record post-withdrawal correction transaction.

**Required properties:**
- Authenticated/authorized actor where applicable.
- Input validation against current locked business rules.
- Idempotency key for retry-sensitive create/transition operations.
- Current-state/version check for state-machine mutations.
- Structured error code plus user-safe message mapping.
- Audit/domain event for consequential changes.
- Notification side effects after commit, not before.
- No success response until authoritative server state is committed.
- RLS/server authorization remains effective even if client calls operation manually.

**Client behavior:**
- Disable accidental duplicate taps while request is in flight.
- Preserve draft/input on recoverable failure.
- On timeout/unknown result, query authoritative object state before retrying mutation.
- Never infer success from optimistic UI alone for money, signatures, publication, or application submission.

## Messaging.sendMessage

**Purpose:** Send scoped message idempotently.

**Prepared Brand Inbox read:** Migration twenty-eight adds `list_brand_private_inbox(workspace_id, before_at?, before_id?, limit?)`. It requires current active membership, caps pages at 50, orders by last message time or deal acceptance with a deal-ID tie break, and returns campaign/version identity, Creator public identity, stage, and a 160-character latest-message preview. It returns no Creator user ID, Brand staff actor ID, or workspace ID in rows. Campaign rooms and announcements are separate objects; this list covers accepted private deals only. The disposable suite covers scope, revocation, preview, pagination, and inputs. A separate default-off Brand web Inbox groups these rows by category and campaign, resolves active workspaces through existing RLS, and opens the shared conversation after verifying deal-to-workspace context. A default-off, unrouted native Brand Inbox groups the same rows and opens the shared deal conversation; its reader and UI compile for the generic iOS Simulator. The RPC is hosted but has not been live-tested with a Brand account or native runtime.

**Prepared deal-thread operation:** Migration twenty-seven adds one private thread per accepted deal and `send_deal_private_message(deal_id, message_id, body)`. A Creator or current active Brand member may send 1–4000 trimmed characters while the deal is writable. The client creates one UUID before sending and retains that UUID and exact body across an unknown result; an exact retry returns the same ID without another message, audit event, or notification intent. Reusing the ID for a changed body, actor, or deal conflicts. A completed or archived deal remains readable but refuses new messages. The transaction locks the deal row so a future stage transition can serialize with sends. It records metadata in the audit log without body content and creates recipient rows in a private outbox after the message insert. A delivery worker must recheck current membership before notifying Brand recipients; none exists yet.

**Prepared read:** `list_deal_private_messages(deal_id, before_at?, before_id?, limit?)` checks the same current party authorization and returns a capped 50-row descending cursor page with body, timestamp, sender role, and a `sent_by_me` flag. It omits Brand staff user IDs. Direct client table reads and writes are denied. The local disposable suite covers backfill, Accept-created threads, privacy, exact retries, input limits, cursor, archive behavior, and outbox/audit deduplication. A separate default-off Creator web conversation route and an unrouted native view read this history and send with a pinned message UUID; each reads the current page before an exact retry. Web keeps an uncertain attempt scoped by signed-in user and deal in tab session storage; browser tab closure or unavailable storage can still lose the retry key. Native saves the user/deal-scoped attempt to Keychain before sending, restores it on revisit, and refuses to overwrite a different pending ID. The RPCs are hosted; no real-account or native runtime test exists.

**Required properties:**
- Authenticated/authorized actor where applicable.
- Input validation against current locked business rules.
- Idempotency key for retry-sensitive create/transition operations.
- Current-state/version check for state-machine mutations.
- Structured error code plus user-safe message mapping.
- Audit/domain event for consequential changes.
- Notification side effects after commit, not before.
- No success response until authoritative server state is committed.
- RLS/server authorization remains effective even if client calls operation manually.

**Client behavior:**
- Disable accidental duplicate taps while request is in flight.
- Preserve draft/input on recoverable failure.
- On timeout/unknown result, query authoritative object state before retrying mutation.
- Never infer success from optimistic UI alone for money, signatures, publication, or application submission.

## Messaging.markRead

**Purpose:** Update read receipt/state.

**Required properties:**
- Authenticated/authorized actor where applicable.
- Input validation against current locked business rules.
- Idempotency key for retry-sensitive create/transition operations.
- Current-state/version check for state-machine mutations.
- Structured error code plus user-safe message mapping.
- Audit/domain event for consequential changes.
- Notification side effects after commit, not before.
- No success response until authoritative server state is committed.
- RLS/server authorization remains effective even if client calls operation manually.

**Client behavior:**
- Disable accidental duplicate taps while request is in flight.
- Preserve draft/input on recoverable failure.
- On timeout/unknown result, query authoritative object state before retrying mutation.
- Never infer success from optimistic UI alone for money, signatures, publication, or application submission.

## Messaging.postAnnouncement

**Purpose:** Brand posts campaign announcement.

**Prepared campaign room operation:** Migration twenty-nine creates one canonical room per campaign. `send_campaign_room_message(campaign_id, message_id, channel, body)` accepts `main` from an active Brand member or accepted Creator with an active deal, and `announcement` only from an active Brand member. The message UUID and normalized body are pinned for retry; an exact retry returns the same result without duplicate audit or recipient-outbox rows. Creator announcement attempts return `announcement_permission_denied`. Archived/removed campaigns are read-only, and completed Creators cannot start new room messages. `list_campaign_room_messages(campaign_id, channel, before_at?, before_id?, limit?)` gives current Brand members and accepted Creators a capped private cursor page, including sender role but no user ID. Main chat, broadcast announcements, and private deal threads remain distinct records. No client has direct room/message/outbox table grants. The local suite covers membership, revocation, archive, retry, fanout, privacy, and creation/backfill. Separate default-off Brand web and unrouted native room previews load the pinned brief through existing RLS, read the channels independently, and retain the exact message key, body, and channel for retry across navigation. The native attempt uses per-user, per-campaign Keychain storage. Both Brand Inboxes can show room rows independently of private deal rows. Notification delivery is not wired, and the migration is hosted.

**Prepared room brief read:** Migrations thirty adds `get_campaign_room_context(campaign_id)`. It returns the room's category, brief text, due date, and archive marker without a workspace or actor ID. Current Brand members receive the current published version or latest draft; accepted Creators receive the campaign version pinned to their latest accepted deal. It remains available to an accepted Creator after public archive. Passed applicants, revoked Brand members, and unrelated users are denied. Separate default-off web and unrouted native Creator room views verify deal ownership before opening the shared room, read this context, show announcements without a Creator composer, and allow Main chat exact-key sends. The native view also reads the current deal stage and treats completed or archived deals as read-only. The migration is hosted; neither client has a hosted account or native runtime test.

**Required properties:**
- Authenticated/authorized actor where applicable.
- Input validation against current locked business rules.
- Idempotency key for retry-sensitive create/transition operations.
- Current-state/version check for state-machine mutations.
- Structured error code plus user-safe message mapping.
- Audit/domain event for consequential changes.
- Notification side effects after commit, not before.
- No success response until authoritative server state is committed.
- RLS/server authorization remains effective even if client calls operation manually.

**Client behavior:**
- Disable accidental duplicate taps while request is in flight.
- Preserve draft/input on recoverable failure.
- On timeout/unknown result, query authoritative object state before retrying mutation.
- Never infer success from optimistic UI alone for money, signatures, publication, or application submission.

## Community.sendFriendRequest

**Purpose:** Create friend request.

**Required properties:**
- Authenticated/authorized actor where applicable.
- Input validation against current locked business rules.
- Idempotency key for retry-sensitive create/transition operations.
- Current-state/version check for state-machine mutations.
- Structured error code plus user-safe message mapping.
- Audit/domain event for consequential changes.
- Notification side effects after commit, not before.
- No success response until authoritative server state is committed.
- RLS/server authorization remains effective even if client calls operation manually.

**Client behavior:**
- Disable accidental duplicate taps while request is in flight.
- Preserve draft/input on recoverable failure.
- On timeout/unknown result, query authoritative object state before retrying mutation.
- Never infer success from optimistic UI alone for money, signatures, publication, or application submission.

## Community.acceptFriendRequest

**Purpose:** Accept once.

**Required properties:**
- Authenticated/authorized actor where applicable.
- Input validation against current locked business rules.
- Idempotency key for retry-sensitive create/transition operations.
- Current-state/version check for state-machine mutations.
- Structured error code plus user-safe message mapping.
- Audit/domain event for consequential changes.
- Notification side effects after commit, not before.
- No success response until authoritative server state is committed.
- RLS/server authorization remains effective even if client calls operation manually.

**Client behavior:**
- Disable accidental duplicate taps while request is in flight.
- Preserve draft/input on recoverable failure.
- On timeout/unknown result, query authoritative object state before retrying mutation.
- Never infer success from optimistic UI alone for money, signatures, publication, or application submission.

## Community.getFriendAnalyticsSharing (migration 55, hosted 2026-09-29)

**Purpose:** Read only the two consent directions for an accepted Creator friendship: whether the signed-in Creator shares with this friend, and whether the friend shares with the signed-in Creator. Returns current versions with the booleans. The RPC returns no metric values and returns no row when the profile is unavailable, the relationship is not accepted, or either person has blocked the other. Consent defaults to off.

**Required properties:**
- Require a completed Creator session and a published, completed Creator target.
- Recheck an accepted friendship and absence of blocks on every call.
- Expose only the current pair's directed consent booleans and versions; never read or return deal, payment, tracking-account, or analytics data.
- Keep the backing state table inaccessible to client roles and protected by RLS.

## Community.setFriendAnalyticsSharing (migration 55, hosted 2026-09-29)

**Purpose:** Enable or revoke the signed-in Creator's analytics consent for one accepted friend.

**Required properties:**
- Require the completed Creator owner, exact friend profile, accepted friendship, and absence of blocks on every call.
- Default off; reject stale versions; increment a version only when the consent state changes.
- Automatically revoke both directions when a friendship ends, preserve the increased versions, and audit each active consent revocation so re-friending does not restore old access.
- Deduplicate retries by actor and request UUID, reject a reused key with changed input, and audit every successful request without storing metric data.
- Return only the confirmed consent boolean and version. The currently unavailable provider-backed metrics must remain absent from the response.

**Client behavior:**
- Keep the saved state until the server confirms a change. On an unknown result, retry the exact request or read the authoritative version before a new action.
- Show that analytics metrics are unavailable until a verified provider data source exists.
- Keep Campaign, Deal, payment, and tracking-account details private regardless of consent.

## Community.createCircle

**Purpose:** Create after rank gate.

**Required properties:**
- Authenticated/authorized actor where applicable.
- Input validation against current locked business rules.
- Idempotency key for retry-sensitive create/transition operations.
- Current-state/version check for state-machine mutations.
- Structured error code plus user-safe message mapping.
- Audit/domain event for consequential changes.
- Notification side effects after commit, not before.
- No success response until authoritative server state is committed.
- RLS/server authorization remains effective even if client calls operation manually.

**Client behavior:**
- Disable accidental duplicate taps while request is in flight.
- Preserve draft/input on recoverable failure.
- On timeout/unknown result, query authoritative object state before retrying mutation.
- Never infer success from optimistic UI alone for money, signatures, publication, or application submission.

## Community.inviteToCircle

**Purpose:** Invite eligible friend.

**Required properties:**
- Authenticated/authorized actor where applicable.
- Input validation against current locked business rules.
- Idempotency key for retry-sensitive create/transition operations.
- Current-state/version check for state-machine mutations.
- Structured error code plus user-safe message mapping.
- Audit/domain event for consequential changes.
- Notification side effects after commit, not before.
- No success response until authoritative server state is committed.
- RLS/server authorization remains effective even if client calls operation manually.

**Client behavior:**
- Disable accidental duplicate taps while request is in flight.
- Preserve draft/input on recoverable failure.
- On timeout/unknown result, query authoritative object state before retrying mutation.
- Never infer success from optimistic UI alone for money, signatures, publication, or application submission.

## Community.postCircleMessage

**Purpose:** Post if membership/channel permission allows.

**Required properties:**
- Authenticated/authorized actor where applicable.
- Input validation against current locked business rules.
- Idempotency key for retry-sensitive create/transition operations.
- Current-state/version check for state-machine mutations.
- Structured error code plus user-safe message mapping.
- Audit/domain event for consequential changes.
- Notification side effects after commit, not before.
- No success response until authoritative server state is committed.
- RLS/server authorization remains effective even if client calls operation manually.

**Client behavior:**
- Disable accidental duplicate taps while request is in flight.
- Preserve draft/input on recoverable failure.
- On timeout/unknown result, query authoritative object state before retrying mutation.
- Never infer success from optimistic UI alone for money, signatures, publication, or application submission.

## Progression.getDailyQuests

**Purpose:** Fetch stable per-day assignments.

**Required properties:**
- Authenticated/authorized actor where applicable.
- Input validation against current locked business rules.
- Idempotency key for retry-sensitive create/transition operations.
- Current-state/version check for state-machine mutations.
- Structured error code plus user-safe message mapping.
- Audit/domain event for consequential changes.
- Notification side effects after commit, not before.
- No success response until authoritative server state is committed.
- RLS/server authorization remains effective even if client calls operation manually.

**Client behavior:**
- Disable accidental duplicate taps while request is in flight.
- Preserve draft/input on recoverable failure.
- On timeout/unknown result, query authoritative object state before retrying mutation.
- Never infer success from optimistic UI alone for money, signatures, publication, or application submission.

## Progression.recordQuestEvent

**Purpose:** Server-validated quest event.

**Required properties:**
- Authenticated/authorized actor where applicable.
- Input validation against current locked business rules.
- Idempotency key for retry-sensitive create/transition operations.
- Current-state/version check for state-machine mutations.
- Structured error code plus user-safe message mapping.
- Audit/domain event for consequential changes.
- Notification side effects after commit, not before.
- No success response until authoritative server state is committed.
- RLS/server authorization remains effective even if client calls operation manually.

**Client behavior:**
- Disable accidental duplicate taps while request is in flight.
- Preserve draft/input on recoverable failure.
- On timeout/unknown result, query authoritative object state before retrying mutation.
- Never infer success from optimistic UI alone for money, signatures, publication, or application submission.

## Progression.recomputeRank

**Purpose:** Derive rank from ledger/config.

**Required properties:**
- Authenticated/authorized actor where applicable.
- Input validation against current locked business rules.
- Idempotency key for retry-sensitive create/transition operations.
- Current-state/version check for state-machine mutations.
- Structured error code plus user-safe message mapping.
- Audit/domain event for consequential changes.
- Notification side effects after commit, not before.
- No success response until authoritative server state is committed.
- RLS/server authorization remains effective even if client calls operation manually.

**Client behavior:**
- Disable accidental duplicate taps while request is in flight.
- Preserve draft/input on recoverable failure.
- On timeout/unknown result, query authoritative object state before retrying mutation.
- Never infer success from optimistic UI alone for money, signatures, publication, or application submission.

## Notifications.listNotifications

**Purpose:** Role-scoped notification feed.

**Prepared in-app message feed:** Migrations thirty-one and thirty-two add role-scoped `list_my_in_app_notifications_for_role(role, before_at?, before_id?, limit?)`, `count_my_unread_in_app_notifications_for_role(role)`, and `mark_my_in_app_notification_read(notification_id)`. A recipient's private deal-message, campaign announcement, and room-message notifications are paged in time/ID order within the requested Creator or Brand role. List, count, and mark-read recheck the accepted Creator deal or active Brand workspace membership; revoked Brand members lose feed and badge access. Mark-read is idempotent across devices. Message and room outboxes insert deduplicated in-app records in the message transaction; prior valid intents are backfilled. Notification records hold event metadata and an exact route path, never message body. No direct client table grant exists. Default-off Creator and Brand web and native feeds read the role-specific records, mark read, open only validated exact-object paths, and show server-sourced unread badges on their entry points. Badge reads refresh when the web tab or native app becomes active. Push/email states remain `not_configured`; no external delivery is wired, and both migrations are hosted.

**Accepted application:** Migration thirty-three converts the existing accepted-deal outbox into a Creator `application_accepted` in-app event. Its source UUID is the accepted deal ID, and its exact target is that deal's campaign room. Existing intents are backfilled and future acceptance inserts are deduplicated. The acceptance outbox stays pending for later push/email delivery; this migration is hosted.

**New Brand applicant:** Migration thirty-five converts the existing application submission outbox into one `new_application` in-app event per active Brand workspace member, excluding the applicant if they also hold Brand membership. Its source UUID is the application ID, and its target opens that exact applicant detail. Backfill and future outbox inserts deduplicate per recipient. Revoked members lose feed access. The submission outbox stays pending for later push/email delivery; this migration is hosted.

**Required properties:**
- Authenticated/authorized actor where applicable.
- Input validation against current locked business rules.
- Idempotency key for retry-sensitive create/transition operations.
- Current-state/version check for state-machine mutations.
- Structured error code plus user-safe message mapping.
- Audit/domain event for consequential changes.
- Notification side effects after commit, not before.
- No success response until authoritative server state is committed.
- RLS/server authorization remains effective even if client calls operation manually.

**Client behavior:**
- Disable accidental duplicate taps while request is in flight.
- Preserve draft/input on recoverable failure.
- On timeout/unknown result, query authoritative object state before retrying mutation.
- Never infer success from optimistic UI alone for money, signatures, publication, or application submission.

## Notifications.setPreferences

**Purpose:** Update notification preferences.

**Required properties:**
- Authenticated/authorized actor where applicable.
- Input validation against current locked business rules.
- Idempotency key for retry-sensitive create/transition operations.
- Current-state/version check for state-machine mutations.
- Structured error code plus user-safe message mapping.
- Audit/domain event for consequential changes.
- Notification side effects after commit, not before.
- No success response until authoritative server state is committed.
- RLS/server authorization remains effective even if client calls operation manually.

**Client behavior:**
- Disable accidental duplicate taps while request is in flight.
- Preserve draft/input on recoverable failure.
- On timeout/unknown result, query authoritative object state before retrying mutation.
- Never infer success from optimistic UI alone for money, signatures, publication, or application submission.

## Support.submitBugReport

**Purpose:** Create support ticket with context.

**Required properties:**
- Authenticated/authorized actor where applicable.
- Input validation against current locked business rules.
- Idempotency key for retry-sensitive create/transition operations.
- Current-state/version check for state-machine mutations.
- Structured error code plus user-safe message mapping.
- Audit/domain event for consequential changes.
- Notification side effects after commit, not before.
- No success response until authoritative server state is committed.
- RLS/server authorization remains effective even if client calls operation manually.

**Client behavior:**
- Disable accidental duplicate taps while request is in flight.
- Preserve draft/input on recoverable failure.
- On timeout/unknown result, query authoritative object state before retrying mutation.
- Never infer success from optimistic UI alone for money, signatures, publication, or application submission.

## Support.submitReport

**Purpose:** Report user/campaign/message/circle content.

**Required properties:**
- Authenticated/authorized actor where applicable.
- Input validation against current locked business rules.
- Idempotency key for retry-sensitive create/transition operations.
- Current-state/version check for state-machine mutations.
- Structured error code plus user-safe message mapping.
- Audit/domain event for consequential changes.
- Notification side effects after commit, not before.
- No success response until authoritative server state is committed.
- RLS/server authorization remains effective even if client calls operation manually.

**Client behavior:**
- Disable accidental duplicate taps while request is in flight.
- Preserve draft/input on recoverable failure.
- On timeout/unknown result, query authoritative object state before retrying mutation.
- Never infer success from optimistic UI alone for money, signatures, publication, or application submission.

## Staff.listCreatorSafetyReports / Staff.transitionCreatorSafetyReport

**Authorization:** Both functions require the private `creator_safety_reports:review` capability checked on the server and an Auth JWT with `aal2` (MFA). The capability table is not readable or writable by anon/authenticated clients. A hidden route or client-side staff flag grants no access.

**Read contract:** `list_creator_safety_reports(state, before_at, before_id, limit)` accepts `open`, `reviewing`, `resolved`, or `all`; validates paired stable cursors; and caps pages at 26 rows. It returns only the report reference, Creator handles, category, submitted details, state, version, and creation time. It omits auth user IDs and unrelated profile/provider data. Each returned report and every queue page read is audited.

**Mutation contract:** `transition_creator_safety_report(report_id, expected_version, next_state, request_id)` allows only `open → reviewing`, `open → resolved`, or `reviewing → resolved`. It uses a row lock, current version check, exact retry key, and an audit event. The operation changes triage status only; it does not take moderation action. A stale version returns a conflict that the client resolves by reloading the queue.

**Policy boundary:** The functions and private route are hosted but remain gated from real staff accounts until a capability is provisioned for a verified MFA-enabled operator and published enforcement and appeal rules exist. Do not treat report resolution as a suspension or removal decision.

## Support tickets (migration 47, hosted 2026-09-29)

All ticket and message tables are private, RLS-enabled, and have no direct client grants. Callers use authenticated RPCs. The support preview flag also requires the email-auth preview. No support capability is provisioned by migration.

- `create_support_ticket(request_id, category, subject, message, client_version)` creates a requester-owned case and its first message in one transaction. It returns `ticket_id`, initial status/version, and creation time. An exact retry by the same actor/key returns the original case; changed content under that key is rejected.
- `list_my_support_tickets(before_at, before_id, limit)` returns only the caller's cases in stable updated-time/ID order. The client requests 26 rows, shows 25, and uses the extra row to signal another page.
- `list_support_tickets(status, before_at, before_id, limit)` requires `support_tickets:review` and `aal2`, returns a bounded staff queue including the requester handle and client version, and audits each case and queue page read.
- `list_support_ticket_messages(ticket_id, before_at, before_id, limit)` returns only the ticket owner's conversation or an authorized staff conversation. It audits each returned message and the page read. Message bodies never enter audit details.
- `reply_to_support_ticket(ticket_id, expected_version, message, request_id)` allows a requester to reply to their own case or an authorized staff reply. Replies advance the ticket version; requester replies move it to `awaiting_support`, staff replies move it to `awaiting_user`, and a requester reply reopens a resolved case. Exact retries return the recorded result; stale versions return a conflict.
- `transition_support_ticket(ticket_id, expected_version, next_status, request_id)` is staff-only and allows `awaiting_user` or `resolved` when valid for the current status. It uses a locked version check, exact retry records, and a content-free audit event.

The web and native clients validate response rows and preserve the same in-memory/Keychain request ID for an uncertain submission or reply. They page history, display the server case reference, and map authorization/conflict errors to safe copy. Web and native Report a Bug entry points keep the reference's one-textarea form and save the client version with the ticket. Email/push delivery, screenshot uploads, staff assignment/escalation, and account-retention controls are not implemented. Keep the feature disabled until the MFA-enabled staff operator is verified/provisioned and a real support process and approved retention language exist.
