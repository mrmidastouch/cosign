# Instagram account connection

This function handles Instagram API with Unified Login (Facebook Login for
Business) for native iOS and the web Creator connected-accounts page. Both
paths use the signed-in Cosign owner to
create a server-side, single-use OAuth attempt with a ten-minute expiry. The
function claims that state once, exchanges the authorization code with Meta,
checks the assigned Instagram account IDs, and stores the token bundle encrypted
in the private schema. Client responses contain verified account metadata only;
the app secret and access token never leave the function.

The server launches a pinned Meta `config_id`, exchanges the authorization
code server-side, and reads the client business ID and Instagram professional
account IDs the user selected in Meta's asset chooser. Each selected account is
linked to the Creator with the same encrypted Business Integration System User
Access Token, bound to that account ID. The configuration must request only
`instagram_basic`; this integration does not publish content, read
messages/comments/ads, or call Insights endpoints. `instagram_manage_insights`
is not requested because the current product only reads profile counters and
media for feed matching. Creators choose separately whether to feature a
verified account on their public profile.

## Native iOS flow

The app posts `{"action":"start","surface":"ios"}` to the function. It
opens the returned Meta authorization URL in an authenticated browser session.
The authorization request does not force a fresh Meta login, so an existing
Meta session can be reused; Meta may still show account, consent, or business
asset selection. The app then receives the fixed app-scheme callback after the server callback
has completed. The app checks the returned state and result before refreshing
the owner's connected accounts. The registered callback scheme is the final
iOS bundle identifier.

## Web flow

The signed-in Creator posts `{"action":"start","surface":"web"}`. The
function returns a validated Meta authorization URL. After Meta returns
to the fixed Supabase function callback, the server processes the code and
redirects to the configured
`/app/creator/profile/accounts?provider=instagram&result=...` route. The
redirect contains no OAuth state, code, provider ID, or token. Browser requests
are accepted only from the exact configured website origins.

## Disconnect

Disconnect immediately removes Cosign's encrypted credential and marks the
owner's Instagram connection disconnected. The response tells the user to
revoke Cosign's authorization in Instagram if they also want Meta's grant
removed. Disconnect is owner-bound and cannot target another Creator's
connection.

## Required configuration

Set secrets only in the intended Supabase environment. Keep the function
disabled until setup and non-production acceptance are complete. Development
mode Standard Access supports only people with an app role. The separate
Staging test gate is only for that restricted role-based acceptance; serving
other clients requires Advanced Access for `instagram_basic` and Live mode.

- `COSIGN_INSTAGRAM_ENABLED=true` only for controlled non-production
  acceptance.
- `COSIGN_INSTAGRAM_STANDARD_ACCESS_TEST_APPROVED=true` only for app-role
  testing in Development mode, or `COSIGN_INSTAGRAM_ADVANCED_ACCESS_APPROVED=true`
  only after Advanced Access for `instagram_basic` is approved and the app is
  in Live mode.
- `COSIGN_INSTAGRAM_APP_ID` and `COSIGN_INSTAGRAM_APP_SECRET` from the Meta
  app (not an Instagram App ID/secret). The secret is server-only.
- `COSIGN_INSTAGRAM_CONFIG_ID` for a Unified Login Facebook Login for Business
  configuration that requests only `instagram_basic`, includes the
  exact redirect URI below, and has no ad account, messages, comments, content
  publishing, or other permissions/assets. The config ID is not a secret.
- `COSIGN_INSTAGRAM_TOKEN_ENCRYPTION_KEY`: base64 of 32 random bytes. Back it
  up securely and plan credential re-encryption before rotating it.
- `COSIGN_INSTAGRAM_REDIRECT_URI`: exactly
  `https://<project-ref>.supabase.co/functions/v1/instagram-connection/callback`.
  Register this exact URI in the Meta app.
- `COSIGN_INSTAGRAM_IOS_CALLBACK_SCHEME`: the final iOS bundle identifier.
- `COSIGN_INSTAGRAM_ALLOWED_WEB_ORIGINS`: comma-separated exact HTTPS origins.
  Loopback origins are accepted only for local development.
- `COSIGN_INSTAGRAM_WEB_COMPLETION_URL`: an exact allowed origin plus
  `/app/creator/profile/accounts`, without query or fragment.
- Supabase `SUPABASE_URL`, publishable/anon key, and service-role key.
- For the local or Staging web preview only,
  `COSIGN_ENABLE_INSTAGRAM_CONNECTION_PREVIEW=true` in the web server
  environment. The gate also requires the exact Staging Supabase project and a
  local loopback or HTTPS non-production site. Production stays disabled.
- For an iOS build preview, set `COSIGN_INSTAGRAM_CONNECTION_ENABLED=YES` and
  provide `COSIGN_INSTAGRAM_APP_ID` plus `COSIGN_INSTAGRAM_CONFIG_ID` in the
  build configuration. Release builds stay off until provider setup and
  acceptance are complete.

The callback, provider app, config ID, keys, and URL allowlists must match in
Meta, the Supabase function secrets, and the web/iOS clients. Never put the app
secret or encryption key in web or iOS build settings. Choose a finite token
expiry in the Meta config so the server can record it from the token exchange.

## Token expiry and refresh

Cosign stores the finite expiry returned during Unified Login and asks the
Creator to reconnect before an expired token is used. The Meta Facebook Login
guide documents exchanging a short-lived Facebook User token for a long-lived
User token, but does not document renewing this flow's Business Integration
System User (BISU) token. The separate Business Management guide's
`fb_exchange_token` refresh applies to expiring System User tokens generated
through Business Manager; it does not say that a BISU token returned by
Facebook Login for Business is eligible. Meta's Facebook Business Extension
guide describes converting a Business Login token into a Business Manager
System User token through its own product flow and the `manage_business_extension`
permission, which Cosign does not request. We therefore do not apply either
refresh flow to this token type, and do not use Instagram Login's
`ig_refresh_token` endpoint. Expired or near-expiry access returns a reconnect
request; the existing `instagram_basic` grant remains unchanged.

Official references:

- [Long-lived access tokens — Facebook Login](https://developers.facebook.com/documentation/facebook-login/guides/access-tokens/get-long-lived)
- [Install Apps, Generate, Refresh, and Revoke Tokens — System Users](https://developers.facebook.com/docs/business-management-apis/system-users/install-apps-and-generate-tokens/)
- [Get Features — Facebook Business Extension](https://developers.facebook.com/docs/facebook-business-extension/fbe/guides/get-features)

## Deployment and acceptance

Migrations `20261024000200_instagram_business_login.sql`,
`20261024000300_instagram_data_deletion_callback.sql`,
`20261024000400_instagram_web_login.sql`, and
`20261118000100_instagram_unified_login.sql` are source-only until applied to a
non-production project. Deploy this function there, then verify native and web
connect, selected/multiple assets, no selected account, user denial,
expired/replayed state, invalid account identity, duplicate ownership,
disconnect, Meta deauthorization, and data-deletion callback/status.
Do not set production enable flags based on source tests alone.

Run the isolated handler regression suite with:

```sh
node --test supabase/functions/instagram-connection/tests/instagram-connection.test.mjs
```

The tests do not call Meta or mutate hosted Supabase data. The disposable SQL
harness applies migrations `20261024000200` through `20261024000400` and runs
`supabase/tests/instagram_business_login.sql` against
`COSIGN_TEST_DATABASE_URL`. The ordered campaign-migration runner applies
`20261118000100_instagram_unified_login.sql` and runs
`supabase/tests/instagram_unified_login.sql`.
