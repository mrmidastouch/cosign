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

The completion-dispute contract is documented under [Deals.disputeCompletion](#dealsdisputecompletion).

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

The website Creator and Brand editors retain an uncertain save's submitted fields, expected revision and request ID in the originating tab. Recovery is scoped to the same account and profile, and to the same workspace for a Brand. The restored editor reads the authoritative profile before an explicit retry. A confirmed receipt is reconciled with the current profile so a newer saved revision stays current. Confirmation or definitive rejection clears the matching stored request.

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

**Prepared operation:** The seventeenth migrations adds `list_public_campaign_cards(kind?, search?, before_at?, before_id?, limit?)`. It caps pages at 50 and returns a cursor-friendly `(published_at, campaign_id)` order. It reads only public campaigns in `published` state under a published Brand profile and joins the fixed `published_version`; a newer draft never changes the card. It includes the public Brand identity and, for Shop only, the first registered image path from the published version. Application intake can be paused while the card remains visible. Ratings and verified metrics are absent until real records exist. Web and native readers are exposed through the gated Creator Boards; each route calls the reader only when its feature flag is enabled for an authenticated Creator. The native Board opens a version-pinned detail sheet from each result. The hosted RPC still needs a real published-campaign test.

**Prepared detail read:** The eighteenth migrations adds `get_public_campaign_detail(campaign_id)`, returning `null` for any absent, private, non-published, or unpublished-Brand campaign. The JSON result contains the fixed published brief and category-specific fields, examples, and registered Shop gallery paths, with Brand public identity but no Brand workspace or owner identifiers. The gated web detail view and native Board sheet call it through separate anonymous clients; their Apply actions use the hosted application RPC only when the published intake and deadline allow it. The detail RPC is hosted and still needs a real published-campaign test.

**Intake presentation:** Both client previews treat an `open` intake whose `applications_close_at` is at or before the current time as closed, matching the `submit_campaign_application` server check. The server remains authoritative for submission, including a deadline that passes while a screen is open.

**Direct-read alignment:** The nineteenth migrations changes campaign and version RLS so a direct table read also requires a published Brand for anonymous or unrelated authenticated readers. Active Brand members retain their own workspace reads. This repair is hosted; the anonymous path still needs runtime verification.

## Profiles.listPublicBrandCampaigns (migration 48, hosted 2026-09-29)

**Purpose:** Show a Brand's real, public campaign listings on its published profile without scanning the global Board or exposing workspace data.

**Prepared operation:** `list_public_brand_campaign_cards(brand_handle, before_at?, before_id?, limit?)` requires one exact, canonical Brand handle, caps the returned page at 21 rows, and orders by `(published_at, campaign_id)`. It returns only campaigns that are public, published, and owned by that published Brand profile. Each card joins the fixed `published_version`, public Brand identity, intake state, public compensation and deliverables, and the first registered Shop image path. A newer draft, invite-only campaign, unpublished Brand, workspace ID, owner ID, and work email are excluded. Execution is limited to anonymous and authenticated readers; the function exposes no direct table grants. The web and native iOS readers fetch a one-row pagination lookahead and sign only validated public media paths. Their separate preview flags also require the matching gated Board/detail route to be ready. Empty, error, and unavailable states are explicit, and both Brand trust panels state that verified feedback is not available rather than inventing a rating. Migration 48 is hosted; keep these previews off until a real published campaign and controlled-account reads are verified.

**Brand Campaigns list:** `list_brand_campaign_summaries(workspace_id, before_at?, before_id?, limit?)` requires a current active Brand membership and filters every row through the campaign-specific `view_campaigns` permission, caps pages at 50, orders by `(updated_at, campaign_id)`, and returns the display version (published when present, otherwise latest draft) and latest draft title. Applicant counts are returned only to users with campaign-specific `review_applications` permission. Pay, commission, product, and reimbursement terms are returned only with campaign-specific `view_budget` permission; otherwise those fields are null and `budget_visible` is false. Local forward migration `20261111000400` adds these row, count, and budget scopes; it has not been applied in Staging. Web and iOS readers use the RPC and show a role-specific explanation when budget access is unavailable. Staging acceptance must confirm owners see their workspace campaigns and assigned members see only their authorized campaign set, counts, and budget fields.

## Brand workspace ownership transfer

Brand Team shows the primary owner and verified teammates eligible to receive
the workspace. An owner resolving an account-deletion prerequisite can open
the relevant Team page from Account Settings.

- `get_brand_workspace_ownership_options(workspace_id)` is scoped to active
  owners. Only the primary owner receives eligible recipients.
- `transfer_brand_workspace_ownership` requires recent sign-in and the
  selected teammate's current membership version. It moves the workspace
  and Brand profile together with verification and registered media access.
  The previous primary owner becomes a member. Campaign authorship stays
  attached to its original records.
- `get_my_brand_workspace_transfer_receipt` returns a committed transfer only
  to the previous owner who submitted the exact workspace, recipient,
  membership version, and request ID. The browser uses that read to recover
  a lost response after the former owner has lost roster access.
- Migration `20261125001200` also protects the primary owner from ordinary
  role changes or removal. The web transfer preview requires
  `COSIGN_ENABLE_BRAND_OWNERSHIP_TRANSFER_PREVIEW` and the non-production
  account-lifecycle preview.

## Campaigns.saveCampaignDraft

**Purpose:** Create/update campaign draft.

**Prepared operations:** `create_campaign_draft(workspace_id, kind, visibility, request_id)` atomically creates an empty version-1 draft for an active brand owner. The type-specific `save_shop_campaign_draft`, `save_ugc_campaign_draft`, and `save_meta_ads_campaign_draft` RPCs accept a complete editor snapshot, the current `expected_version`, and a request UUID. Each successful save writes one new version, its matching category details, and one audit event. An identical retry returns the original version; changed input with the same key or a stale version fails. The caller must preserve the request UUID and payload across an unknown-result retry and use a new key for a changed edit. These RPCs are applied to the connected project. No save publishes a listing; publication still needs category validation and its own operation.

**Web preview:** Brand owners can create drafts and edit all three formats. Campaign members with view and edit permission can save assigned briefs while the web editor preserves owner-managed compensation and media. UGC assignment also requires `edit_ugc_creator_requirements_visible` in the campaign summary, which migration `20261125000400` adds alongside write support. Earlier backends omit it and keep UGC editing owner-only. Local validation precedes each save. While a response is uncertain, retry sends the original version, request UUID, and payload. Migration `20261125000500` pins the two-account rule in the draft receipt, including an empty rule, and permits an exact retry after a later draft is saved or published. Both new migrations have disposable database coverage. Staging rollout and Storage acceptance remain open.

When a save is stale, the web editor keeps the unsaved form and its base version in the same tab. After loading the latest version, it carries forward edits that do not overlap and asks the editor to choose between overlapping values. Applying the review updates the form. An explicit save against the latest version is still required.

**Native preview:** The unrouted Brand Campaigns SwiftUI view also creates public drafts and navigates to an owner-checked editor for all three categories. It pins the converted save content, category fields, expected version, and request UUID as one attempt, so a retry cannot pick up newer local edits. It confirms only the next version and keeps local edits visible after errors. Its Shop picker converts a readable image to JPEG, then uses the same stable upload/registration plan and signed gallery previews, with reorder, replace, and remove controls. The unsigned generic Simulator build passes; no device runtime or hosted account has exercised this path.

**Shop media preparation:** The sixteenth migrations adds `register_shop_campaign_media(campaign_id, object_name, request_id)` and a private `campaign-shop-media` bucket. Active Brand owners upload a new UUID-named JPEG/PNG/WebP image (up to 5 MB) under the campaign UUID. The registration RPC confirms Storage owner and MIME, returns the bucket-prefixed path, and audits only the first successful request. New Shop image rows must reference a registered path for the same campaign; a matching request retry returns the same path. Only referenced images from a currently published public Shop version under a published Brand can be read anonymously. Web and iOS clients prepare a stable upload plan, retry uncertain results through that RPC, and request short-lived signed previews. Both preview Shop editors invoke these services. This migration is applied to the connected project; real authenticated Storage API behavior remains unverified.

**Read contract:** A client first reads the RLS-visible campaign identity, chooses either `latest_version` for draft resume or `published_version` for public reading, then reads that fixed version and its matching type-specific details, examples, and Shop image paths. An empty version-1 placeholder may have no detail row. Later saves do not change which version the current read assembles. The existing table RLS decides whether the caller can see the selected version’s ordinary fields.

Migration `20261125002550` adds `get_campaign_version_financial_terms(p_campaign_id, p_campaign_version)`. It returns one row with the exact campaign ID and version, Creator fee and currency, commission, product and reimbursement terms, and the Meta Ads budget and currency, or zero rows when the version or permission is unavailable. Private terms require the campaign’s budget grant. The current public published brief remains readable. Accepted Creators retain the terms from their pinned deal reader.

The same migration adds `save_assigned_campaign_draft(p_campaign_id, p_expected_version, p_request_id, p_draft)`. It accepts the editorial fields from the category save payload, inherits the owner-managed financial terms and Shop gallery from the exact base version, and delegates validation and replay to the existing writers. Draft writers require callers without budget access to omit financial terms. The canonical write and receipt retain the base version’s terms. Web compatibility reads and writes use the earlier contract only when the new function is absent and returns `PGRST202`.

After authorization, install and read back `20261125002550` and accept web and native readers on named fixtures. Restrict raw financial columns with `20261125002650` after supported clients use the new contract. Confirm owner, budget-enabled delegate, edit-only delegate, unrelated signed-in and anonymous cases on the same expected revisions.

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

**Prepared publication operation:** Migration twenty-one adds `publish_public_campaign(campaign_id, expected_version, request_id)` for first publication. Migration sixty-one extends it to later public versions. Both operations require the active Brand owner, a published Brand identity, matching work-email proof, complete common/category-specific terms, future due/application dates, and 3–10 distinct registered Shop images backed by owned Storage objects. First publication sets `state=published` and opens application intake. A later publication advances only `published_version` and `published_at`; it leaves intake unchanged. Applications and deals retain their original campaign-version foreign key and snapshots. A row lock serializes save/publication, and actor/request-key retries return the exact published version. The existing partial unique index still enforces one active public listing per Brand/category. Public detail accepts an expected version from a Board card, and stale web links redirect to the current version. The gated web and native editors require explicit confirmation for both first publication and updates. These public operations are hosted; the separate invite-only migration is applied in Staging and must not be deployed to Production without the user's separate deployment authorization.

## Campaigns.publishInviteOnlyCampaign (source migration 20261030000300)

**Purpose:** Publish a versioned private brief that can only start work through Brand outreach to eligible Creators.

**Prepared operation:** `publish_invite_only_campaign(campaign_id, expected_version, request_id)` mirrors the validated, owner-only public publication contract while requiring `visibility=invite_only`. It keeps `application_intake=closed` on both first publication and later versions; a database check constraint prevents reopening it. A retry with the same actor and request key returns the original published version. Only published active rank configuration can enable this path. The web outreach preview and native editors support public or invite-only drafts and call the matching publication RPC. Public intake controls are available for public campaigns. Migration `20261030000300` is applied in Staging; hosted Creator/Brand acceptance remains open. It has not been applied to Production.

**Private eligibility:** `get_brand_creator_invite_eligibility(workspace_id, creator_profile_id)` is an authenticated, active-Brand-member read returning only current rank name and private-campaign access. `send_campaign_outreach_offer(...)` accepts public campaigns as before and also accepts invite-only campaigns only when the recipient's current, posted server ledger balance meets an active rank with `private_campaign_access`. The rank is rechecked inside the send transaction. Invite-only campaigns remain absent from `list_public_campaign_cards` and `get_public_campaign_detail`; `submit_campaign_application` rejects them. Successful outreach uses the existing immutable deal snapshot, contract draft, private thread, notification intent, and audit path.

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

## Campaigns.getBrandCampaignActivityReport

`get_brand_campaign_activity_report(workspace_id, campaign_id)` returns one current snapshot for the exact campaign across all brief versions. It runs as a read-only authenticated RPC. An active Brand owner or teammate with `view_campaigns` on the assigned campaign can read its format and published title, or the draft title before first publication. A missing campaign, wrong workspace, missing assignment, or revoked membership returns `42501`.

Application aggregates require `review_applications`. They count application records by current decision state, including applications pinned to older versions. `applicants_available` is true only for an authorized, published public listing. Deliverable state counts require `approve_deliverables`. UGC post links require the same grant and come from the selected account of the exact accepted deal, its pinned posting model, and a persisted provider-verified link. A late link is one whose provider publication timestamp exceeds the pinned deadline. Historic links remain part of the snapshot when a connection is disconnected. Each link counts once per attributed deal. A restricted or inapplicable section returns null. A readable empty section returns known zero counts.

The response includes an `as_of` snapshot timestamp. The RPC returns aggregate counts and no participant identities, pitches, deal terms, spend, provider IDs, or post URLs. Shop and Meta provider metrics and UGC audience measures require their own verified source, attribution period, and authorized access. The default-off website route reads this RPC after migration `20261125003450`.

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

**Purpose:** Close a published listing without rewriting its brief, applications, contracts, or deals.

**Prepared operation:** `close_campaign_listing(campaign_id, expected_published_version, expected_state, request_id)` is available to an active Brand workspace owner. It changes a `published` or `paused` campaign to `filled_or_closed` and sets application intake to `closed`. It rejects a stale published version/state and refuses to close while any application from any brief version remains `submitted` or `under_review`. The Brand applicant queue can show every pinned version so those applications remain actionable. It does not delete or rewrite published versions, accepted applications, contracts, or deals. Closed public listings leave discovery and release the one-active-public-listing slot. Each confirmed close writes one audit event; its private request ledger supports an exact retry. Email and push are not sent.

On the website, the Brand owner confirms closure from the campaign overview. An interrupted request retains its request key with the owner, workspace, campaign, version, and state for the current browser tab. A retry checks the listing first and reuses the same key if the expected state and version still match.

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
- Only the Brand workspace owner may close; existing applications must be reviewed or passed first.
- Close means `filled_or_closed` with intake `closed`; it never deletes campaign or deal history.

**Client behavior:**
- Disable accidental duplicate taps while request is in flight.
- Preserve draft/input on recoverable failure.
- On timeout/unknown result, query authoritative object state before retrying mutation.
- Never infer success from optimistic UI alone for money, signatures, publication, or application submission.

## Applications.submitApplication

**Purpose:** Create one creator/campaign application idempotently.

**Prepared operation:** `submit_campaign_application(campaign_id, expected_published_version, selected_connection_ids, pitch, request_id)` creates one application for a completed creator on an open, public, published campaign and pins it to the published brief version. Shop requires a verified Shop connection; Meta Ads requires a verified Instagram/Facebook connection; UGC may be content-only or require a matching known platform. The default is one verified account per platform. A campaign version can explicitly require exactly two accounts on selected platforms through the structured `required_two_account_platforms` field; free text cannot authorize a second account. Shop briefs can name only TikTok Shop, Meta Ads can name Instagram or Facebook, and UGC can name supported platforms (or its single required platform). The server rejects unverified, disconnected, other-owner, wrong-platform, stale-version, paused-intake, expired, private-campaign, extra same-platform, or incomplete required-pair selections. Web and iOS display the version-pinned rule and enforce the same selection limits; the database checks the pair at submission and caps any other platform at one. An identical request retry or same-content duplicate returns the existing application ID without a second audit event. A new submission writes one private brand-notification outbox row for delivery after commit; no notification delivery worker exists yet. `get_application_receipt(campaign_id, version)` exposes only the caller's own application ID for reconciliation. The owner-scoped `get_creator_application_status(campaign_id, version)` returns that same caller's application ID and state for the exact published brief version, without exposing another Creator's application. The web and native campaign details display the returned state; the web keeps the ID-only receipt as a neutral compatibility fallback on hosted environments that have not applied the status migration. Migration `20261021000300` passed the disposable PostgreSQL migration/security suite and is applied to the isolated Staging project. It has not been applied to Production. Brand members can read their campaign's applicant queue and only the connection records selected for those applications. Migrations nine and ten are hosted. Migrations `20260930091307` and `20260930093702` are local and require explicit approval before production application. Campaign details have application forms with verified account selection, optional pitch, own receipt lookup, and exact-key retry after an uncertain response. Live acceptance still requires a completed Creator and, where required, a provider-verified account.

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

If the published version changes before a website submission reaches the server, the Creator can open the updated brief directly. The current tab carries the pitch to the newer version for the same Creator and campaign. The Creator selects any required verified accounts again and submits a new request after reviewing the brief. An uncertain submission keeps its original version, request ID, account selection, and pitch until resolved.

**Creator withdrawal:** `withdraw_campaign_application(application_id, campaign_version, expected_state, request_id)` requires the exact Creator and a matching `submitted` or `under_review` application. It records `withdrawn_by_creator`, stores the original request result, and writes an in-app Brand notice with the exact applicant link. A stale Brand acceptance fails against the withdrawn state. Each Creator can have one application per campaign version. After an interrupted response, the website can use the owner-scoped status of the exact receipt to confirm withdrawal. If that read fails, the same withdrawal request remains available for retry. A definite state conflict requires a confirmed status before the user can withdraw again. The web keeps the public brief visible when the browser account changes and unloads the earlier account’s receipt and form.

## Applications.listBrandApplicants

**Purpose:** Read one campaign’s applicant queue as its Brand owner or assigned reviewer.

**Queue:** `list_brand_applicants(campaign_id, campaign_version, filter, search, before_at, before_id, limit)` checks current campaign review access. It caps pages at 50 rows and orders by submission time and ID. It returns the application state, pitch, published Creator profile and work examples, and the selected accounts. Search matches the published name and handle. The `to_review` filter includes submitted and under-review applications. The queue can span earlier published versions while each application remains pinned to the version the Creator saw.

**Exact applicant:** `get_brand_applicant(application_id, campaign_id)` returns one application under the same scope and privacy rules. The website protects both routes while mounted. If budget access is removed, reloading with review access still available opens the pinned brief without compensation. Removing review access clears the view and denies fresh entry. The synthetic Staging Brand has read its own queue and application. The local browser verified scoped teammate reads and revocation. [Applicant permission evidence](../web/QA_CHECKLIST.md#mounted-brand-applicants)

**Direct-table privacy:** Migration twenty-three revokes authenticated `SELECT` on the whole social connection table and regrants only client-safe columns, excluding `provider_account_id`. This keeps the Creator's own and Brand-selected connection reads working under their existing RLS policies. The hosted project now uses this column-specific grant; real Creator/Brand account behavior still needs verification.

## Applications.acceptApplication

**Purpose:** Brand accepts application and creates next-stage offer/deal relation.

**Operation:** `accept_campaign_application(application_id, expected_state, request_id)` accepts a submitted or under-review application on a published or paused campaign. Current source requires the Brand owner or the teammate assigned to review the exact campaign. The transaction locks the campaign before the application, checks capacity, and makes one Creator-visible deal and an unsent terms draft pinned to the applied version. An identical retry returns the original deal ID. Sending and countersigning the agreement are separate legal-policy-gated actions. Disposable browser, SQL, and capacity-race checks passed. Hosted decisions and signing require named fixtures, controlled parties, and the applicable policy approval. [Website QA](../web/QA_CHECKLIST.md#functional-acceptance)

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

**Operation:** `pass_campaign_application(application_id, expected_state, request_id)` records a private decision from submitted or under review. The updated local migration `20261125003050` checks the exact campaign’s review permission before applying the decision or reading an existing receipt. An identical retry returns the confirmed Pass and preserves one audit event. The website keeps the same request ID when a response is uncertain. Hosted permission acceptance needs authorized migration rollout and an assigned reviewer fixture. [Applicant decision evidence](../web/QA_CHECKLIST.md#applicant-decisions-and-current-status)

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

## Applications.markUnderReview

`mark_campaign_application_under_review(application_id, brand_workspace_id, campaign_version, expected_state, request_id)` changes the exact submitted application and records the update in its original request receipt. Migration `20261125003050` applies the same campaign review permission and revocation rules as Pass. The website reads current application status after confirming the original receipt, including if a later Accept or Pass has committed. [Applicant decision evidence](../web/QA_CHECKLIST.md#applicant-decisions-and-current-status)

## Deals.getCreatorDealWorkspace

**Prepared read:** Migration thirty-nine adds `get_creator_deal_workspace(deal_id)` for the Creator who owns the exact canonical deal. It returns the campaign version pinned to that deal, safe Brand identity, shared brief fields, examples, Shop image paths, origin, and current deal stage. It does not return the Brand-only `contract_versions.commercial_terms` draft or any contract/signature data. Cross-Creator and unknown deal IDs return the same unavailable error. The default-off web route and native detail view use the RPC; signed image URLs are created only after checking the expected bucket and owner path. This migration is hosted; live-account verification remains outstanding.

**Pinned snapshot extension:** Migration `20261118000200_creator_deal_workspace_full_snapshot.sql` adds the campaign version's flat fee/currency, commission, product and reimbursement terms, plus Shop product and Meta Ads detail objects. It was applied and ledger-verified in Cosign Staging (`uezrfdruqotvwzlzglqi`) on 2026-11-18. Readback confirmed `SECURITY DEFINER`, an empty `search_path`, no `anon` execution, and `authenticated` execution. Under the authenticated role and synthetic Creator JWT claim, the Staging RPC returned the accepted UGC deal's version 2, $125.00 USD flat fee, and UGC terms; Shop and Meta Ads details were null for that deal. The signed-in `Cosign QA` simulator route passed on 2026-11-18 (2 passed, 0 skipped, 0 failed): the native Creator workroom displayed the flat fee, UGC requirements, and Staging-only usage terms, with payment controls hidden. The Creator workroom renders these read-only terms from the same immutable version as the brief; it never exposes a Brand-only draft contract or signature data. Populated Shop and Meta Ads payloads still lack Staging UI acceptance.

The website renders the returned compensation and format-specific terms in the Creator deal brief and the outreach brief preview. The Meta Ads budget and Creator fee have separate labels. The local browser verified that republishing a Meta Ads campaign leaves the earlier accepted terms intact. The Shop browser check used three registered disposable Storage metadata records to verify the accepted product and compensation terms.

## Campaign.saveDraftWithDeliverables

**Purpose:** Save an explicitly authored, ordered deliverable checklist atomically with the next campaign draft version.

**Prepared operations and reads:** The local fortieth migration adds `save_shop_campaign_draft_with_deliverables`, `save_ugc_campaign_draft_with_deliverables`, and `save_meta_ads_campaign_draft_with_deliverables`. Each item has a client-generated UUID, required title (1–120 characters), and optional instructions (up to 2,000 characters). At most 50 items are accepted. `get_public_campaign_detail` returns items from the published version, and `get_creator_deal_workspace` returns items from the deal's pinned version. The existing free-text `deliverables_summary` remains unchanged and is never converted into checklist items. Campaign due date and signed payment schedule remain campaign-level values; checklist entries do not create individual payment obligations.

**Authorization and retry:** Only the active Brand owner may save. The checklist and base campaign draft share one database transaction and the same request UUID; exact retries return the original version, while changed items under a reused key conflict. Checklist data is stored on that immutable campaign version. The web/iOS editors and published/deal-pinned brief readers are wired against this hosted migration. Deal-level submission and review transitions are defined by migration 41 below.

## Applications.directOutreach

**Purpose:** Start campaign-scoped outreach.

**Discovery prerequisite:** Migration thirty-six adds `list_brand_discoverable_creators(workspace_id, search?, campaign_type?, before_at?, before_id?, limit?)`. It requires current membership in a published Brand workspace and explicit workspace-level `view_campaigns` permission for non-owners; owners retain full access. It returns only published and completed Creator profile fields, caps each page at 50, and orders by `(published_at, profile_id)` for stable cursor pagination. Search checks name, handle, and niche; category filtering uses saved Creator campaign interests. It does not expose social connection IDs, selected deal-tracking accounts, work-example URLs, or metrics. Web and iOS readers plus default-off Brand Creator lists are prepared. This read is hosted and does not create an outreach offer, deal, or capacity reservation.

**Prepared operation:** Migration thirty-seven adds the outreach RPC; forward migration `20261017000700` replaces its signature with `send_campaign_outreach_offer(expected_actor_id, workspace_id, campaign_id, expected_version, creator_profile_id, request_id, message_id, message)`. The RPC requires `expected_actor_id` to equal the authenticated `auth.uid()` and rejects mismatches with `campaign_outreach_actor_mismatch` before replay lookup or side effects. It also requires an active Brand workspace member, a published campaign at the expected published version, and a published, completed Creator profile. The public path remains unchanged. Migration `20261030000300` extends the same transaction to invite-only campaigns and rechecks the recipient's current private-campaign rank access before any offer or deal side effect. One transaction creates a campaign-version-pinned offer, canonical Creator deal, unsent contract draft, private deal thread, initial message, notification intent, and audit event. The caller's request and message IDs make an uncertain retry exact; a replay by the same actor returns the original deal only when the original input matches, and changed input conflicts. An offer prevents a duplicate application or parallel deal for that Creator and campaign. It reserves campaign capacity only after the contract reaches `signed`; migration thirty-seven updates application acceptance to count application deals and signed outreach deals. `list_creator_deal_cards` returns `deal_origin` as `campaign_application` or `brand_outreach` so the Creator can distinguish how the deal started. Migration `20261030000300` is applied in Staging; invite-only route acceptance remains open and Production is unchanged.

**Creator response:** The Creator response migration extends `list_creator_deal_cards` with `outreach_offer_state`, `creator_response`, and `outreach_expires_at`; application deals return null for these outreach fields. `respond_to_campaign_outreach_offer(deal_id, expected_state, action, request_id)` returns `(deal_id, creator_response)`. The authenticated owner of the canonical Creator deal is the only caller allowed to act; both an unrelated Creator and a Brand receive the same unavailable error. Actions are `accept` or `decline`; the offer must still be pending, its state must be `sent`, `opened`, `negotiating`, or `contract_ready`, the expected state must match, and no contract version may be signed. New offers expire 30 days after creation. The deal reader projects an elapsed deadline as `expired` using database time, even before a response request persists that terminal state. Existing offers retain a null expiry on migration, so history is not retroactively expired. A late response records `expired` and closes the pre-start deal instead of accepting or declining it. Accept records Creator interest and leaves the existing deal stage, contract terms, capacity, credits, and payments unchanged. Decline or expiry moves the offer to the existing terminal pre-start state, archives the canonical deal, and voids only its current unsigned contract version. Each recorded response writes an audit event and in-app notifications for active Brand members. The same actor/request key returns the original outcome; reusing it with different input conflicts. Push/email delivery and contract signing are outside this operation.

Local migration `20261125000700` makes the contract guard recognize the existing decline and expiry transaction. It allows the state-only void of the current unsigned version once the same Creator’s outreach offer is terminal and the deal is archived. Pending offers and signed or completed contracts remain guarded.

The Creator client renders response actions only while `creator_response` is `pending` and the offer state is respondable. It sends the exact expected offer state and preserves the request UUID for retry; after a successful response, it refreshes the deal card and shows the returned response. Web retains uncertain requests in tab session storage; iOS retains them in Keychain, both scoped to the signed-in user. The Creator does not accept binding contract terms here; contract preparation and signing remain separate, and this slice adds no signing transition.

Migration thirty-eight adds the same `deal_origin` to `list_brand_private_inbox` so Brand Inbox can label outreach separately from accepted applications without exposing the private offer ID.

**Campaign messaging scope:** Local migration `20261125003350` adds `list_brand_outreach_campaigns(workspace_id, before_at?, before_id?, limit?)`. It returns only campaign ID, format, visibility, published version, published title, and updated timestamp. The owner sees all published campaign choices. A teammate needs `message_creators` on the assigned campaign. The send RPC keeps its signature and checks that same permission before creating an offer or looking up a previous receipt. The scope check serializes with updates to team access. A restored grant allows the original actor to recover the original receipt using the same inputs.

**Prepared clients:** The default-off web composer reads the scoped picker and checks the selected Creator’s eligibility before showing invite-only campaigns. The fit tool continues to use campaign viewing permissions. The composer preserves the original request and message IDs in tab storage when the result is uncertain, even when a later grant change temporarily blocks retry. A confirmed send opens the canonical private conversation. The website uses an active-owner fallback for backends that lack the scoped picker. The native composer also persists uncertain requests with their IDs and message. Completed Creators use My deals to open the pinned brief and respond. Creator Deals and Brand Inbox distinguish outreach from application acceptance. Offer accept and decline record interest or close an unsigned offer. Contract signing remains a separate transition. Hosted acceptance requires migration `20261125003350` and scoped Creator and Brand fixtures.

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

The web and native draft editors use `save_brand_contract_draft_payment_plan(deal_id, expected_version, request_id, payment_schedule, payment_installments, additional_terms)` from migration `20261104000800_brand_contract_draft_payment_installments.sql`. For weekly, bi-weekly, or monthly schedules, the server validates 2–52 ordered installment rows, positive integer minor-unit amounts, calendar due-date cadence, a first due date no earlier than the current UTC date, and an exact sum equal to the pinned campaign flat fee. Migration `20261108000100_brand_installment_due_date_utc.sql` makes that comparison independent of the database session timezone. `on_completion` requires an empty installment list. Saves append an immutable private draft version and are idempotent by actor/request ID. The installment migrations were previously applied and read back in Staging. Each installment names at least one pinned deal deliverable, and the plan covers every pinned deliverable. The web editor restores saved dates, amounts, and work assignments before it permits the Brand to send. The send guard rejects incomplete or unsupported schedules. The Creator sees the same terms before signing.

**Website agreement links:** A linked deal opens with its current saved version and draft fields. If it is beyond the loaded page, the website resolves it through `get_brand_contract_card(workspace_id, deal_id)` under the verified Brand account. Sent agreements show the frozen additional terms during Creator review and before signing.

**Scope boundary:** Draft operations are private to authorized Brand members. The separate send and sign lifecycle requires an approved legal policy, and payment state follows its own provider-backed workflow. The web and native Brand Contracts screens remain default-off previews pending hosted acceptance.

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

The active Brand workspace owner can withdraw an invitation or agreement
from the private deal conversation. This includes a signed agreement while
the deal is in `signed_pre_start`. Starting work ends eligibility.

- `get_brand_pre_start_withdrawal` checks the exact workspace and deal.
  It returns the current contract version and state token, or the committed
  withdrawal receipt. Other members and the Creator have no withdrawal control.
- `withdraw_brand_pre_start_agreement` checks that version and token under
  the same deal lock as signing and work start. An exact request replay returns
  the committed result. A changed state returns `40001`.
- The transaction archives the deal and conversation, preserves prior agreement
  evidence, records `contract_withdrawn_prestart`, and creates one Creator-owned
  in-app notice opening the archived conversation. A previously signed copy
  keeps both signatures and shows the withdrawal status.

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

**Prepared read:** Migration `20261102000900` adds `list_my_creator_campaign_deadlines(before_due_at?, before_deal_id?, limit?)`. It returns only the authenticated Creator's active accepted deals with a non-null deadline on the exact campaign version pinned to each deal. The `(due_at, deal_id)` cursor is stable and capped at 50; the result includes only safe Brand display identity, the pinned title/version, and current deal stage. It does not accept client-supplied dates, fabricate events, return social metrics, or expose another Creator's deals. CR-030 uses this read in Creator Office; the migration was applied and read back in Staging on 2026-11-08. Controlled deadline-boundary route acceptance remains open.

The website Calendar reads TikTok, Instagram and YouTube tracking metadata, preserves loaded pages on refresh, and displays deadlines in the device time zone. The saved Creator time zone applies to daily check-ins. The Calendar opens the exact deal’s matching section. YouTube candidates and links use the existing deal-scoped RPCs and validated video IDs. YouTube and Instagram feed refresh send the selected connection and the exact deal to their respective sync handlers. The Brand conversation reads verified links through its existing deal review permissions. Local browser checks cover Calendar paging and failure recovery, YouTube link retry and Brand readback. Hosted provider sync still requires the configured Staging handler, authorized web origin, and controlled account and deal.

**Prepared mutations:** Local migration `20261111000300` adds `materialize_my_creator_deadline_notifications()` and `materialize_my_brand_campaign_deadline_notifications(workspace_id)`. Creator Desk creates at most one in-app `campaign_due_soon` row per active deal when its pinned brief deadline is within 24 hours. Brand Desk creates at most one `campaign_deadline` row per open, published campaign when its application cutoff is within 24 hours, only for active owners and assigned members with both campaign-view and application-review access. Each RPC derives recipients from the authenticated user or verified workspace and stores an exact deal/applicant-queue route. Desk calls happen after the main screen refresh and do not delay it. Brand deadline notices remain readable after the cutoff while the recipient retains campaign access, so pending applications can still be reviewed. No RPC accepts a caller-supplied recipient/date, and neither schedules background, push, or email delivery. The migration is not yet applied in Staging; neither deadline reminder route has been accepted there.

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

## Deals.linkCreatorCampaignPost

Migration `20261125002950` adds `get_my_creator_campaign_post_link_receipt(deal_id, connection_id, provider_content_id, request_id, provider)`. The signed-in Creator must own the deal, original request and persisted link. Matching does not depend on the current provider feed, account permissions, or an active deal stage. The receipt returns the exact linked URL, provider, publication and link timestamps, and whether the post missed the pinned deadline, or an empty result for a mismatched request.

The website restores the original per-tab request after reload and checks it by read. While the deal supports new links, an explicit retry can use the same request on backends that return `PGRST202`. A closed deal offers read-only confirmation for a saved pending request. A failed feed read leaves an acknowledged link confirmed. Local browser and PostgreSQL acceptance passed using disposable YouTube provider data. The Staging receipt currently returns `PGRST202`.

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
- Submission and review history include each mutation's `request_id`, allowing
  clients to confirm the exact pending attempt after a dropped response.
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

Migration `20261112000100_deal_completion_dispute_mediation.sql` provides the party and Staff workflow. An authorized Brand reviewer files against one approved deliverable after the Creator marks the deal complete. `file_deal_completion_dispute` requires the expected deal stage, exact deliverable version, reason, statement, and request ID. The Creator can submit one version-checked response through `respond_to_deal_completion_dispute` within seven days. `get_my_deal_completion_dispute` returns the latest case, the server's deadline, and whether the Creator can respond. The Staff list and `resolve_deal_completion_dispute` require an active Staff account, AAL2, and `staff_access:manage`. Staff must wait for a response or expiry. A Creator-upheld decision returns the deal to Brand completion review. A Brand-upheld decision reopens only the disputed deliverable for revision. The backend binds these operations to current signed policy evidence, records audit events, and sends in-app notices. Funds do not move through this workflow.

The website's default-off `COSIGN_ENABLE_DEAL_COMPLETION_DISPUTES_PREVIEW` exposes filing in the Brand conversation, response in the Creator deal, and decisions at `/staff/deal-disputes`. Migration `20261125001300_web_completion_dispute_workflow.sql` gives the Brand a list of eligible approved versions in the exact workspace. The browser checks an exact actor, deal, operation, and request receipt before replaying an unconfirmed write with the original input. The receipt rechecks current access and carries no case narrative. The migration restores Brand response and decision alerts for active owners and assigned deliverable reviewers. The website links each notice to its exact case, including older notices on deals with multiple disputes. `get_my_notified_deal_completion_dispute` verifies the notice recipient, deal, case event, and current access again on the server.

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

## Payments.dealObligation (migration 20261017000400, local)

**Prepared reads and writes:** `get_deal_payment_preflight(deal_id)` checks the exact Creator or current active Brand member and returns only the signed current contract’s flat fee and currency. `mark_deal_completion(deal_id, expected_stage, request_id)` lets the Creator move an `in_progress` deal to `creator_marked_complete` after checking the current signed contract and every pinned deliverable approval. `approve_deal_completion(deal_id, expected_stage, request_id)` requires that Creator request, a Brand workspace member, the same current signed contract and approved deliverables, then records the Brand’s explicit approval. For a positive flat fee with an `on_completion` schedule and no commission, it atomically moves the deal to `payment_due` and creates one canonical obligation. Established installment plans use the per-cycle flow below. Unsupported payment terms retain the explicit `unsupported_contract_payment_terms` blocker and create no obligation. The amount and currency are read from the immutable signed contract snapshot; callers cannot supply either. Row locks, expected stages/contract version, actor/request idempotency, party checks, audit events, a one-per-deal constraint, RLS, and denied direct writes protect these operations. New transitions require the exact expected stage, so disputed and archived deals cannot be approved; exact retries return the original result along with the deal’s current stage.

`record_brand_payment_submission(deal_id, expected_payment_version, request_id)` records that an active Brand member says a transfer was submitted. It changes only the submission-report state and version; funding remains `not_received`, and neither deal stage nor money changes. `record_brand_payment_submission_cancellation(deal_id, expected_payment_version, request_id)` records that the Brand withdrew its report before provider receipt. This does not cancel a bank transfer or release funds; a later verified provider event remains authoritative. Both operations are actor-scoped, idempotent, version-checked, audited, serialized on the deal row, and backed by an immutable event ledger.

The web RPC client is in `web/src/lib/supabase/deal-payments.ts`, and the native client is in `ios/Cosign/Sources/DealPaymentsService.swift`. Both validate server responses and pass no caller-supplied amount. The Creator deal workspace and Brand Inbox expose the completion actions and payment status. The native deal workspace and conversation expose the same actions through a retry-safe Keychain request store. Each completion/review and Brand report update is idempotent and reads server state after an uncertain response. No client action represents provider funding or moves money.

The original on-completion flow stores one signed flat fee. The installment migrations add one obligation per approved cycle, deriving its amount, currency, due date, and deliverables from the immutable signed agreement. Earlier cycles are recorded when their assigned deliverables are approved. The final cycle requires explicit Brand completion approval. Future obligations remain scheduled until their UTC due date. `list_deal_payment_cycles(deal_id)` returns the signed schedule and current cycle states to the exact Creator or an authorized Brand budget viewer. Event and retry ledgers stay private.

`list_brand_billing_deals(workspace_id, before_at?, before_id?, limit?)` requires active Brand workspace membership and `view_budget` for each returned deal’s campaign. It returns the deal ID, pinned campaign title, Creator display name and handle, and acceptance timestamp. The descending `(accepted_at, deal_id)` cursor is exclusive. The web page rereads its loaded pages on refresh, calls `get_deal_payment_preflight` for the exact records, and reads budget-scoped totals with `get_brand_payment_obligation_summary`. Brand Inbox access separately requires `message_creators`. Migration `20261125000800_brand_billing_deals.sql` was verified locally. The web client uses the legacy list on an older deployment that reports the new function missing; delegated budget-only listing needs the migration.

`list_deal_payment_event_history(deal_id, before_event_id?, limit?)` is a read-only newest-first cursor reader for the Creator on that deal or an active Brand owner for its workspace. It requires an existing payment obligation, returns at most 50 rows, and reports `has_more` so clients can request the next page with the oldest returned `event_id`. A uniform unavailable error covers unknown deals, missing obligations, and non-participants. The response contains only `event_id`, `deal_id`, `event_type`, `occurred_at`, `recorded_at`, and `has_more`; actor, request, provider, amount, currency, and payload evidence stays private. Direct event-table reads remain revoked, and the immutable ledger has no client mutation path.

## Partners.assignedWorkspace and access management

The default-off website `COSIGN_ENABLE_PARTNER_WORKSPACE` opens `/app/partner` from the ordinary sign-in router for the confirmed, provisioned Partner role. `has_current_partner_account` resolves the authenticated identity. `get_my_partner_summary` returns the current assignment’s Brand labels and campaign title, format, state, visibility and dates. The browser checks `get_my_partner_assignment_scope` before showing data, on focus or visibility changes, and every five seconds while visible. A change triggers a fresh scoped summary before the UI shows that data. A role denial clears the mounted view. Scope-only reads do not write summary audit events.

`/staff/partners` requires the Staff workspace switch, the Partner flag, AAL2 and `staff_access:manage`. The confirmed-account lookup and existing Partner access and assignment RPCs remain authoritative. `check_my_partner_management_access` validates that capability for the management page. After an uncertain grant, revocation or assignment change, `get_my_partner_management_receipt(operation, request_id)` reads only the exact action by the same authenticated manager. The UI retains an unconfirmed request in the originating Staff browser session and checks its receipt before a replay. Migration `20261125001800` adds the scope, management permission and receipt readers, with no new provider flow.

## Payments.creatorWalletOverview and activity (migration 20261125001500, local)

`get_my_creator_wallet_overview()` derives one row per currency for the signed-in, completed Creator. The full ledger supplies recorded balance and lifetime gross campaign credits. Active withdrawal reservations reduce available balance. Current signed-contract obligations in `not_received` and `received` contribute separately to awaiting funding and clearing.

`list_my_creator_wallet_activity(history, before_at?, before_id?, limit?)` pages either immutable transactions or withdrawal history on a descending timestamp and ID cursor. A transaction can include the pinned campaign title and deal ID only when the deal belongs to the wallet owner. Withdrawal rows carry recorded gross, net and fees, current payout state, coarse failure code and the latest status date when available. The Wallet reads coarse payout destination state from `get_my_creator_stripe_test_connect_status`. These reads accept no owner parameter and produce no financial or provider mutations.

## Payments.creatorWalletWithdrawalPreview (migration 20261125001700, local)

The website preview requires `COSIGN_ENABLE_CREATOR_WALLET_WITHDRAWAL_PREVIEW`, the Creator Desk preview, and loopback development site and Supabase origins. `get_my_creator_wallet_withdrawal_preview()` returns only an owner-scoped readiness reason or eligible fee-schedule currencies and their minimum. The existing Test-only policy, payout-destination freshness, verified TikTok and Instagram ownership, account-deletion hold, fee schedule, quote expiry, and wallet revision remain authoritative in `quote_my_creator_wallet_withdrawal` and `request_my_creator_wallet_withdrawal`.

The quote displays the immutable gross, Cosign fee, provider fee, net and expiry before explicit confirmation. The reservation sends its quote and one request UUID. `get_my_creator_wallet_withdrawal_receipt` accepts exactly one request or withdrawal UUID and returns the owning Creator’s exact record, including payout state. An uncertain write reads that receipt before any repeat dispatch, including after a same-tab reload. Cancellation uses the owning request UUID through `cancel_my_creator_wallet_withdrawal`. Only a request whose payout has yet to start can be cancelled. A confirmed cancellation releases the gross reservation. A null owner on retained evidence denies the original reservation retry as well as the exact receipt read. The web preview uses no provider execution API.

## Payments.applyVerifiedProviderEvent (service-role only, adapter disabled)

`apply_verified_deal_payment_provider_event(obligation_id, provider_code, provider_event_id, event_type, occurred_at, amount_minor, currency_code, payload_sha256)` accepts normalized `funds_received`, `funds_cleared`, or `funding_returned_to_brand` events only from the service role. The verified event amount and currency must exactly match the immutable contract-derived obligation. It verifies event ordering, enforces monotonic funding states (`not_received → received → cleared`, or a pre-clear return), deduplicates provider event IDs and payload digests, serializes state updates under the obligation row lock, and writes the private event ledger and audit event. Amount/currency mismatches are rejected before state changes. Exact replays of previously applied events remain acknowledgeable after an adapter is disabled; disabling still rejects every new event. Authenticated and anonymous clients cannot execute it or write event rows.

`apply_verified_deal_payment_adjustment_provider_event(obligation_id, provider_code, provider_event_id, event_type, occurred_at, amount_minor, currency_code, payload_sha256, provider_object_id, provider_adjustment_id)` is a service-role-only reducer for **incremental** verified refunds and finalized chargebacks after `funding_status='cleared'`. For Stripe Test mode, the Staging webhook adapter resolves the obligation from the previously bound PaymentIntent and deduplicates each `re_...` refund or `dp_...` dispute independently of delivery event IDs. Chargeback events represent final `lost` disputes, not dispute-open or `won` events. The reducer verifies the provider adapter, Staging Test PaymentIntent binding, currency, event ordering, and that cumulative adjustments do not exceed the signed obligation. Exact event replays are idempotent and conflicting reuses fail. The transaction reconciles referral commissions and one-time milestones against net cleared payments. Unclaimed rewards are reduced; claimed rewards append a negative referral ledger entry only up to the current positive Cosign wallet balance, with any remainder recorded as Cosign-absorbed. It never calls a processor or moves funds. Migration `20261102000600_referral_payment_reversals.sql` is applied and read back in Staging, and the updated Test webhook was deployed on 2026-11-04. This is not evidence of a genuine signed-obligation payment or a Production adapter.

The migration deliberately enables no provider adapter by itself. The Staging Test webhook verifies the Stripe signature and event semantics before calling this reducer; the SQL function itself is not a substitute for signature verification. Test-mode refunds and final disputes without a bound Cosign PaymentIntent are ignored. The local-only fake provider enables disposable SQL regressions and is never configured in a deployed environment.

## Contracts.dealLifecycle (migrations 20261017000600 and 20261102000800, local and approval-gated)

`get_deal_contract_lifecycle_status(deal_id)` returns the current version to the Creator or an active Brand member; Brand-only unsent terms remain private. The Brand calls `send_and_sign_deal_contract_for_creator_review(deal_id, expected_contract_version, expected_policy_version, expected_terms_sha256, signature_kind, signature_value, consent_accepted, request_id)` to sign and send the exact current draft. The old unsigned `send_deal_contract_for_creator_review` RPC is revoked. The Creator then calls `mark_creator_deal_contract_reviewed(deal_id, expected_contract_version, expected_policy_version, request_id)`, followed by `sign_current_deal_contract(deal_id, expected_contract_version, expected_policy_version, expected_terms_sha256, expected_template_sha256, signature_kind, signature_value, consent_accepted, request_id)`. Both parties’ immutable signature evidence is bound to the exact approved policy and terms; the Creator signature moves the deal to `signed_pre_start`. Either deal participant can call `start_signed_deal(deal_id, expected_contract_version, expected_policy_version, expected_stage, request_id)` to move the signed current version to `in_progress`.

Each transition locks the deal and current contract, checks party authorization, current version/hash and stage, and stores an exact-retry request, immutable lifecycle event, and audit event. Contract text, commercial terms, and signature evidence are version-bound and immutable after send/sign. New sends use the active approved policy; an already-sent contract remains bound to its immutable approved policy version if the active version changes. The global lifecycle gate must remain enabled to review, sign, or start it. Database triggers reject direct stage/signature fabrication. These transitions never create a payment obligation, report a processor result, or move funds.

`get_my_deal_contract_lifecycle_receipt` (migration `20261127000200`) returns a boolean for the authenticated actor’s exact original operation, deal, contract version, policy version, request ID, and payload. Send and sign include the submitted signature, consent, and terms hash. Creator sign also includes the template hash. After an interrupted response, the website uses this receipt to confirm its submission, then reads the current deal status. When confirmation is unavailable, the website keeps the same retry while the original action is allowed. If another action advances the deal, the website shows the latest status and that the original request is unconfirmed.

**Legal gate:** The migration deliberately installs no legal policy or lifecycle config. `send`, `review`, `sign`, and `start` stay unavailable until counsel-approved template text and version, consent wording, permitted signature kind, retention policy version and enforcement, legal review reference, named approver, and approval timestamp are recorded in the private policy table, then a privileged operator enables the singleton config with that exact policy version. The `signed` state is not a claim of legal sufficiency until that review and configuration are complete. No production or hosted database has been changed by this migration.

**Payment status:** Stripe is selected for implementation. Staging source can create and bind a server-priced Test-mode PaymentIntent for a signed obligation; iOS has a separate default-off PaymentSheet collection path that returns only the exact bound Test-mode client secret when the collection flag and Test-mode publishable key are configured. The webhook verifies bounded raw-body Test-mode signatures and can map only an eligible `payment_intent.succeeded` event into the Staging reducer. The SQL adapter remains disabled until controlled acceptance. No live money is moved, held, reserved, released, or represented as received by this test flow. Connect onboarding, live funds flow, refunds/chargebacks, tax reporting, and withdrawal/adjustment policy remain incomplete pending approved legal and operational decisions.

## Messaging.sendMessage

**Purpose:** Send scoped message idempotently.

Migration `20261125002750` adds `get_my_deal_private_send_receipt(p_deal_id, p_message_id)`. It checks current deal read access and returns the authenticated sender's exact committed `message_id` and `body`, or an empty result when the sender has no matching message. Unavailable deals return `42501`. The read works after archival and across history pages, and creates no message, audit event, or notification. The website uses it after an interrupted send and when restoring a pending attempt. If the RPC returns `PGRST202`, the website can still check the newest page and offer an explicit exact retry. Local browser acceptance passed for both roles. The synthetic Staging Creator can read conversation history, and the receipt RPC still returns `PGRST202`.

Migration `20261125002850` adds `get_my_deal_message_notice(notification_id, deal_id, campaign_id, message_id, role, workspace_id?)`. This recipient-scoped reader rechecks the exact notice, message, conversation, and current campaign access. It returns the authorized message ID, body, timestamp, and pinned campaign title. The website opens and focuses the message through that reader, including after archival or pagination. An empty result leaves the requested message unavailable, and `PGRST202` allows the ordinary conversation to open with manual paging. Local browser acceptance passed for Creator and assigned Brand recipients. The synthetic Staging feed can list a private-message notification, and the exact reader returns `PGRST202`.

**Prepared Brand Inbox read:** Migration twenty-eight adds `list_brand_private_inbox(workspace_id, before_at?, before_id?, limit?)`. It requires current active membership, caps pages at 50, orders by last message time or deal acceptance with a deal-ID tie break, and returns campaign/version identity, Creator public identity, stage, and a 160-character latest-message preview. It returns no Creator user ID, Brand staff actor ID, or workspace ID in rows. Campaign rooms and announcements are separate objects; this list covers accepted private deals only. The disposable suite covers scope, revocation, preview, pagination, and inputs. A separate default-off Brand web Inbox groups these rows by category and campaign, resolves active workspaces through existing RLS, and opens the shared conversation after verifying deal-to-workspace context. The native Brand Inbox is wired to the Brand `.inbox` destination in `RoleDeskViews`, including the Inbox navigation item and entry links from Brand campaigns, Creator discovery, and Contracts while `COSIGN_ENABLE_BRAND_INBOX_PREVIEW` is enabled. It groups the same rows and opens the shared deal conversation. The RPC is hosted, but controlled Brand-account and native runtime acceptance remain open.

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

**Website campaign-room access:** The Brand route verifies permission on the exact room before returning its context. The mounted room binds history, pagination, sends, and retries to the signed-in route owner. Sign-out, switching accounts, or a confirmed room read denial closes the private room and discards outstanding results. An announcement permission denial applies to posting in that channel. Authorized clients use the existing private topic to refresh through the same read RPC after rejoining.

## Messaging.markRead

**Purpose:** Update read receipt/state.

The website uses the server’s authorized notification pages when it refreshes. After loading additional pages, foreground or Realtime refresh preserves the loaded depth and derives the next cursor from the refreshed tail. An explicit pagination request supersedes an overlapping refresh. A confirmed read timestamp survives an older response for the same notification.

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

## Community Circle discovery and management

The website uses `search_creator_circles(query, limit)` for a bounded case-insensitive public name search across the directory. The default directory and invitations preserve existing access to owned or invited private Circles. The create dialog uses `private_create_unlocked` from `get_my_creator_circle_access` for the top-rank private option, and `create_creator_circle` enforces the gate on writes.

`list_my_joined_creator_circle_page(before_at?, before_id?, limit?)`, introduced by `20261125001600`, powers Your Circles. It returns only memberships currently in the `member` state for the signed-in, completed Creator, including older private Circles and closed rooms that remain readable. Pages use descending join time and Circle ID, with the Circle creation time supplying a cursor for older records without a join time. Pending invitations continue to use the existing invitation reader.

Migration `20261125001500` adds `get_creator_circle_management_state(circle_id)` and `list_creator_circle_join_request_page(circle_id, before_at?, before_profile_id?, limit?)`. The queue is available only to current owners and moderators of an active public Circle. It pages oldest first using the timestamp and profile ID. Each row carries the applicant’s profile, membership version, rank and unblocked mutual-friend count. The website commits the decision with the expected membership version. Only the active owner can change invite policy through `update_creator_circle_invite_policy_version`, which checks both the displayed policy and version. `get_my_creator_circle_management_receipt` returns an exact actor- and Circle-bound version to reconcile uncertain decisions or invite settings before retry. It rechecks current permissions.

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

## Community private conversation access

The web client rechecks friend-thread and Circle history on foreground and network recovery. A definitive denial from the authorized read closes the open view, clears its private content, and discards late results from earlier requests. A transient connection failure preserves the open transcript so the same Creator can recover it on reconnect. A Circle member can return to a refreshed Circle list after losing room access.

`get_my_creator_friend_message_receipt(profile_id, thread_id, message_id, body)` (migration `20261127000300`) returns a boolean for the current authorized sender’s exact message. It checks the friend profile and thread, sender, ID, and submitted body independently of history pagination. The website uses it after an interrupted send and before dispatching an explicit retry. Older backends can confirm an exact match in the latest history page. An unconfirmed retry preserves the original message ID and body.

Circle refreshes replace displayed messages with authorized results through the oldest page the Creator loaded. This applies updated redactions and sender blocks to the loaded history, while channels with no older pages loaded refresh with a single history request.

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

**Realtime invalidation:** Migration `20261021000200_in_app_notification_realtime_broadcast.sql` emits a private `notifications_changed` Broadcast with an empty payload on notification insert and read-state change. The migration and security checks are applied in Staging; Production status is separate. Native and web clients use the owner-scoped channel `user:<uuid>:notifications` only to trigger fresh reads through existing access-checked RPCs. Event metadata and message content are never broadcast. Channel reads are authorized by exact `auth.uid()` topic matching and a restrictive RLS guard. This is an in-app refresh signal, not push/email delivery.

**Accepted application:** Migration thirty-three converts the existing accepted-deal outbox into a Creator `application_accepted` in-app event. Its source UUID is the accepted deal ID, and its exact target is that deal's campaign room. Existing intents are backfilled and future acceptance inserts are deduplicated. The acceptance outbox stays pending for later push/email delivery; this migration is hosted.

**New Brand applicant:** Migration thirty-five converts the existing application submission outbox into one `new_application` in-app event per active Brand workspace member, excluding the applicant if they also hold Brand membership. Its source UUID is the application ID, and its target opens that exact applicant detail. Backfill and future outbox inserts deduplicate per recipient. Revoked members lose feed access. The submission outbox stays pending for later push/email delivery; this migration is hosted.

**Private deal message destination:** `get_my_deal_message_notice(notification_id, deal_id, campaign_id, message_id, role, workspace_id?)` reads the exact message only while the recipient retains current deal access. The website focuses it in the transcript or presents its own focusable item when it is outside the loaded page. Migration `20261125002850` is applied in Staging. Both synthetic accounts opened an already-read notice in an optimized loopback website connected to Staging. [Deal notification evidence](../web/QA_CHECKLIST.md#deal-message-notification-evidence)

**Website destinations:** The browser validates all 36 event types registered by the current schema against their role and path contracts. Events without a campaign retain their own shape, including friend, Circle, Support, and Wallet alerts. Migration `20261125001400_web_notification_destinations.sql` adds recipient-checked reads for the exact Circle message or join request, friend connection, Wallet ledger credit or payout, and linked Brand post. The destination verifies the originating notice and current access before it displays the object. Older valid notices can open their target beyond the first page of messages or connections. The Brand's post destination focuses the matching provider row within the authorized deal. Feed, unread count, mark-read, and post or dispute lookups recheck current campaign-scoped deliverable-review permission for the Brand recipient. Wallet payout notices show the historical event and the current payout state from the corresponding owned withdrawal.

Public Circle requests use the existing directory and join RPC. A manager can approve or decline a notified request against its saved membership version. `respond_to_creator_circle_join_request_version` checks current manager access, serializes the decision with Circle membership changes, and supports the original request ID after an unknown result. The request alert opens the exact pending applicant. Approval opens the member's Circle, while decline opens the Circle directory. Migration `20261125001400` also restores join audit events alongside invite-policy changes and permits the mention trigger to resolve a Creator's hyphenated username.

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

The website uses `get_my_notification_settings` to read email, push and category preferences with their shared version. Migration `20261125002250` adds the owner-bound `save_my_notification_settings_for_owner` RPC. It commits all three settings and the receipt in one transaction. Replaying the same request returns its original receipt, and the website keeps a newer saved version visible. The original browser tab retains an unconfirmed request for its account and role. Older schemas support independent email or push/category saves through their existing RPCs.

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

The website uses `submit_content_safety_report` for published profiles,
current public campaign versions, and messages in authorized deal, campaign,
or friend conversations. The server resolves the author from the exact
content and its conversation. A stale campaign version returns `40001`.
A reporter can submit five contextual reports in a rolling day. An exact
retry returns the original report reference.

The report dialog saves its request ID in the browser tab. It reads
`get_my_content_report_receipt` under the reporter's account before
retrying. The existing Circle report flow also accepts reports about the
whole Circle from a member.

Reports enter the private safety queue. `list_safety_report_content` provides
the exact content ID and conversation or brief version to an MFA-verified
reviewer with `creator_safety_reports:review`. Reviewers receive the user's
description and target reference. The report and audit retain no copies of
the referenced message text. Account erasure clears the target reference
when the existing safety-report redaction runs.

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
- `get_my_support_ticket(ticket_id)`, added in local migration `20261125000600`, returns the same owner-scoped case summary by exact ID. An unavailable case returns zero rows. The web uses it to open older cases from notification links and refresh the selected case independently of pagination.
- `list_support_tickets(status, before_at, before_id, limit)` requires `support_tickets:review` and `aal2`, returns a bounded staff queue including the requester handle and client version, and audits each case and queue page read.
- `list_support_ticket_messages(ticket_id, before_at, before_id, limit)` returns only the ticket owner's conversation or an authorized staff conversation. It audits each returned message and the page read. Message bodies never enter audit details.
- `reply_to_support_ticket(ticket_id, expected_version, message, request_id)` allows a requester to reply to their own case or an authorized staff reply. Replies advance the ticket version; requester replies move it to `awaiting_support`, staff replies move it to `awaiting_user`, and a requester reply reopens a resolved case. Exact retries return the recorded result; stale versions return a conflict.
- `transition_support_ticket(ticket_id, expected_version, next_status, request_id)` is staff-only and allows `awaiting_user` or `resolved` when valid for the current status. It uses a locked version check, exact retry records, and a content-free audit event.
- `list_support_ticket_owner_review_states(ticket_ids)` reads the requested cases’ review flags and versions. `transition_support_ticket_owner_review(ticket_id, expected_version, next_state, request_id)` lets the requester flag their own case for senior review. Authorized staff can complete the review with the existing MFA and case access rules. The review flag is separate from case status. The web stores just the account-scoped ticket ID, expected version, action and retry ID in the browser session until the server confirms the result. A later case version takes precedence over a historical receipt.

The web and native clients validate response rows, page history, and display the server case reference. On the web, an unconfirmed case creation, reply, or Staff status update is saved with its exact payload and request ID in the original browser tab. The storage is scoped to the signed-in account, creation form or exact case, and requester or Staff role. Confirmation or a definitive error clears the stored attempt. The case view retains newer status when an older receipt is replayed. Web and native Report a Bug entry points use one text area and save the client version with the ticket. An AAL2 `staff_access:manage` operator can assign cases through an audited action. Assigned support reviewers can open or answer their assigned cases. Support review is in-app. The private screenshot APIs require an approved retention policy, configured cleanup, case ownership or assigned staff access, and explicit upload consent.

Web Staff Support, safety reports, and account-deletion review check the authenticated browser account and the current MFA level while each queue is mounted. A replacement session removes the earlier queue contents until the appropriate authenticated access is confirmed. The RPC checks the current Staff capability on each request.

The audit trail, account lookup, campaign and deal investigations, delivery and integration health, workspace usage, access management, and referral settings bind rendered results to the verified MFA session that loaded them. A replacement session requires a fresh page authorization. Access management and referral actions use a bearer token from that same session and check the session again before presenting the result.

## Deal reviews

- `get_my_deal_review_state(deal_id)` is authenticated and party-scoped. It returns the caller's own rating immediately. It reveals the counterpart's rating once both parties submit or the review window closes. The window is anchored to the first positive Creator wallet payment credit on a completed deal.
- `submit_my_deal_review(deal_id, rating, request_id)` accepts one immutable optional 1–5 rating per side. A Brand reviewer needs the current `approve_deliverables` permission on that campaign. Exact retries recheck access and return the same result. The audit records the reviewer side and omits the score. The server rejects new ratings after window closure.
- `get_published_creator_review_summary(creator_profile_id)` is callable by anon/authenticated only for a published Creator profile and returns the count and average of revealed Brand ratings. It never returns a deal-level rating.
- `set_deal_review_submission_window(seconds)` is service-role-only. Migration `20261113001000` leaves the duration unset pending the Owner's decision and preserves any windows already opened.

The website's default-off `COSIGN_ENABLE_DEAL_REVIEWS_PREVIEW` exposes the Creator deal and Brand conversation forms and the aggregate on published Creator profiles in development or Staging. A retry reads authoritative status first and uses the saved request ID only while the review is still available. Migration `20261125001000` applies the current campaign permission and same-request serialization to both clients. Hosted acceptance requires the duration decision, the applicable migrations and a named disposable completed deal with valid wallet evidence.

## Signed deal document (migration `20261102001100`, local source only)

`get_signed_deal_contract_record(deal_id)` requires authentication and an active Creator or Brand workspace membership on the deal. It returns only the current, fully signed or archived agreement version, and verifies the pinned legal artifact, terms hash, accepted consent, and both signature-evidence rows before returning exact legal text, terms, signature values, hashes, and signing timestamps. Drafts, unsigned agreements, unrelated accounts, and redacted signer evidence are unavailable. The native client independently checks the legal-text, consent, and exact JSON-terms SHA-256 values before creating a PDF that either party can save/share. Migration `20261102001100_signed_contract_copy_read.sql` and PDF export are local source only; there has been no migration deployment, acceptance, or signed contract activity. The PDF is rendered on demand on the device and is not stored as a server artifact.
