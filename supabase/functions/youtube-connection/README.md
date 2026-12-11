# YouTube channel connection

This Edge Function owns the separate YouTube Analytics OAuth grant used by
Creator performance. It never reuses Cosign's Google sign-in token or scopes.
The native UI clearly requests read-only channel identity and YouTube Analytics
access. Refresh/access tokens are AES-GCM encrypted in `cosign_private`; only
owner-fenced metadata and provider metrics reach the app.

## Required deployment setup

Keep this source disabled until all of the following are set for the intended
non-production project:

- `COSIGN_YOUTUBE_ENABLED=true`
- `COSIGN_YOUTUBE_CLIENT_ID` and `COSIGN_YOUTUBE_CLIENT_SECRET` from a distinct
  Google OAuth **Web application** client for YouTube data access
- `COSIGN_YOUTUBE_REDIRECT_URI` set to the exact HTTPS
  `https://<project-ref>.supabase.co/functions/v1/youtube-connection/callback`
  callback registered in Google Cloud
- `COSIGN_YOUTUBE_ALLOWED_WEB_ORIGINS` set to a comma-separated list of exact
  trusted HTTPS web origins (for example, the Staging web origin). Use loopback
  origins only for local development; do not use wildcards or include paths.
- `COSIGN_YOUTUBE_TOKEN_ENCRYPTION_KEY` set to base64 for 32 random bytes
- `COSIGN_YOUTUBE_IOS_CALLBACK_SCHEME=com.join-cosign.ios`
- Supabase URL, publishable key, and service-role key already available to the
  Edge Function runtime

### Cosign Staging status (2026-11-12)

The dedicated `Cosign YouTube Staging` Google OAuth Web client is configured in
the `Cosign Auth` Cloud project, with this exact callback registered:

`https://uezrfdruqotvwzlzglqi.supabase.co/functions/v1/youtube-connection/callback`

**YouTube Data API v3** and **YouTube Analytics API** are enabled in that Google
Cloud project. Consent remains External / Testing, and
`officialrazibusiness@gmail.com` is listed as a test user. That account still
must own or manage the QA YouTube channel used for acceptance; test-user status
alone does not grant channel access. Keep this client separate from the Google
client used for Cosign sign-in. Cosign requests only `youtube.readonly` and
`yt-analytics.readonly` here.

The Web client ID, client secret, newly generated 32-byte token-encryption
key, redirect URI, and iOS callback scheme are stored in the Staging Supabase
Edge Function secret manager under the `COSIGN_YOUTUBE_*` names listed above.
No secret value belongs in this repository or chat. `COSIGN_YOUTUBE_ENABLED`
and the iOS connection flag remain off. Remaining setup: deploy the local
channel-selection and campaign-post migrations plus the `youtube-connection`,
`youtube-performance`, and `youtube-campaign-post-sync` functions to Staging.
Then enable only the Staging QA switches long enough to accept
connect/channel-selection, refresh, disconnect, revoked access, verified
metrics, and eligible-deal post matching. Production remains out of scope.

Native iOS acceptance does not require a public web origin. Web acceptance
also needs the exact trusted HTTPS Staging web origin in
`COSIGN_YOUTUBE_ALLOWED_WEB_ORIGINS`; do not use loopback as a public origin.

Do not add these scopes to Cosign sign-in. Production consent/publication and
app verification remain separate launch gates.

When Google returns more than one channel, iOS and the updated website display only the IDs and names
returned for the authorized account and requires an explicit choice. The
server keeps the OAuth bundle encrypted and owner/attempt-bound for five
minutes while the Creator chooses. Cancel and expiry clear that bundle and
revoke its refresh token when possible. No channel is selected by order. The
website retains an uncertain selection for an exact retry. Its picker and the
updated callback still need acceptance on an authorized hosted Staging build.
A channel already claimed by a different Creator cannot be attached to the
new Creator; use a different controlled channel rather than transferring it.

Campaign-calendar post access uses a separate start action with the deal ID.
The service-role RPC verifies that the Creator's deal is eligible and derives
its selected YouTube channel from the accepted application account selection.
The callback commits only that channel, even when Google returns several
channels, and revokes the grant if Google does not return it. The client never
supplies the expected provider channel ID.

The `youtube-connection` function uses `verify_jwt = false` because Google's
OAuth callback has no Supabase JWT; all native actions verify the current
Supabase user inside the handler, and the callback consumes a short-lived,
one-use, owner-bound state. Web starts require an exact allowlisted `Origin`;
the server stores that origin with the OAuth attempt and checks it again before
redirecting to the Creator Performance route. The browser then confirms the
connection through the owner-bound completion RPC. Apply the YouTube analytics
migrations and `20261030000400_youtube_web_oauth_return.sql` before enabling
the function for web.

Disconnect deletes the encrypted credentials and saved YouTube snapshots from
Cosign, then asks Google to revoke the refresh token. If provider revocation is
unavailable, local data is still removed and the app tells the Creator to
revoke remaining access in Google Account settings.
