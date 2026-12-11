# TikTok Login Kit Sandbox setup

Prepared 2026-11-08 and updated 2026-11-12 for the existing **Cosign Staging
QA** app. This sheet contains non-secret setup details for the Staging sandbox.
It does not approve Production review, posting, or TikTok Shop access.

## App details

- **Display name:** Cosign Staging QA
- **Description entered in the Sandbox draft:** Cosign helps Creators and Brands
  manage campaigns. Creators can connect TikTok to confirm their basic profile
  identity.
- **Product:** Login Kit
- **Approved Staging scopes:** `user.info.basic` and read-only `video.list`
  (Owner approval recorded 2026-11-12).
- **Scope purposes:** `user.info.basic` lets a Creator connect their TikTok
  account and show the provider-returned display name. `video.list` is for the
  separate, consent-based Creator Performance and campaign-post matching paths.
  It permits reading the Creator's own video list; it does not permit publishing
  or modifying videos.
- **Not approved:** Production review/access, posting, TikTok Shop, or any
  additional scope.
- **App icon:** `ios/Cosign/Assets.xcassets/AppIcon.appiconset/CosignPreviewIcon.png`
  (1024 × 1024)
- **Category entered in the Sandbox draft:** Business.

## Callback values

- **Staging web redirect URI:**
  `https://uezrfdruqotvwzlzglqi.supabase.co/functions/v1/tiktok-connection`
- **iOS Universal Link:** `https://join-cosign.com/auth/tiktok/callback`
- **AASA route:**
  `https://join-cosign.com/.well-known/apple-app-site-association`
- **App ID in AASA:** `DFJXDBVT57.com.join-cosign.ios`

The function is deployed only in Supabase Staging. The website's AASA endpoint
still needs deployment before the iOS callback can work. Keep the TikTok
connection flag off until public credentials, encryption key, redirects, and
controlled account acceptance are complete. The separate
`COSIGN_TIKTOK_VIDEO_LIST_ENABLED` gate remains off.

## Public website and policy URLs

- **Official website:** `https://join-cosign.com`
- **Terms:** `https://join-cosign.com/terms`
- **Privacy:** `https://join-cosign.com/privacy`

The domain and website are live. As checked on 2026-11-08, `/terms` and
`/privacy` both return HTTP 200 but explicitly identify themselves as pre-launch
notices, not final policies. Review draft Terms and Privacy copy in
`docs/policies/`; it is not approved for publication. Do not submit these
candidate URLs as official legal links until the owner/counsel approve the copy.
The public AASA URL currently returns 404, so the iOS Universal Link is not
active on the domain.
TikTok's review requirements also call for a complete public website with
active Terms and Privacy links visible from the website page.

## App Store timing

The Sandbox editor showed App Store URL and Bundle ID as required when the iOS
platform was selected. The current draft is Web-only because there is no public
App Store listing yet. Configure iOS after a listing exists and the AASA
endpoint is deployed; do not invent an App Store URL.

## Portal draft status (latest recorded 2026-11-12)

The owner signed into the Developer Portal. In the existing `Cosign Staging QA`
sandbox, Login Kit is selected and `user.info.basic` plus the newly approved
read-only `video.list` are selected. The latest Apply attempt was rejected with
required-field errors for the app icon, category, description, Terms URL, and
Privacy URL; the Sandbox form remains unsaved. The public legal routes are
pre-launch notices, so they cannot be submitted as official policy URLs. Web is
selected; iOS is not. Production settings were not opened or changed; no
credentials were copied or revealed.

## Security boundary

Never enter provider secrets in this document. Keep the client secret and
32-byte token-encryption key in the Supabase Staging secrets manager. The
Owner-approved `video.list` Staging scope is not yet saved in TikTok or
available to users: keep its runtime gate off until the Sandbox draft is saved,
Staging credentials and callbacks are configured, and controlled account
acceptance passes. Do not enable Production, posting, or Shop access as part of
this setup.
