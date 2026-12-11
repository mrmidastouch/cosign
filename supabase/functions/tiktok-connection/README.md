# TikTok account connection

This function owns the TikTok Login Kit authorization-code exchange and verified
account write. It is fail-closed: linking stays unavailable unless the feature
flag, provider credentials, Supabase keys, AES key, and surface-specific redirect
configuration are present. No credentials are returned to a client.

## Native iOS contract

Every request is `POST /functions/v1/tiktok-connection`, sends JSON, and carries
the signed-in Cosign Supabase access token as `Authorization: Bearer ...`.

Start an owner-bound 10-minute attempt:

```json
{"action":"start","surface":"ios"}
```

```json
{
  "ok": true,
  "state": "<43-character-random-state>",
  "expires_at": "<RFC3339 timestamp>",
  "client_key": "<public TikTok client key>",
  "redirect_uri": "<registered HTTPS Universal Link>",
  "scopes": ["user.info.basic"]
}
```

Pass the returned state, client key, redirect URI, and approved scope to the
TikTok OpenAuth SDK. After its callback, send the provider authorization code
and the SDK's PKCE verifier in an authenticated request:

```json
{
  "action": "complete",
  "surface": "ios",
  "state": "<state returned by start>",
  "code": "<TikTok authorization code>",
  "code_verifier": "<SDK PKCE verifier>"
}
```

Success returns safe Cosign metadata only:

```json
{
  "ok": true,
  "connection": {
    "id": "<Cosign connection UUID>",
    "platform": "tiktok",
    "provider_display_name": "<verified TikTok display name or null>",
    "display_handle": null,
    "state": "connected",
    "ownership_verified_at": "<RFC3339 timestamp>"
  }
}
```

The backend exchanges the code with TikTok, verifies the returned `open_id`
against `user.info.basic`, requires the provider's granted `user.info.basic`
scope, and writes only that server-verified identity. The provider returns a
display name under this scope, not a username; Cosign keeps that in
`provider_display_name` and leaves `display_handle` null. It never invents an
`@handle` from a name. Access and refresh tokens are AES-256-GCM encrypted in
the private schema with owner and TikTok identity bound as additional data.
Reconnecting the same TikTok identity as its existing Cosign owner reactivates
the existing connection record; an active identity already linked to another
owner is rejected.

If the user closes or denies authorization, call:

```json
{"action":"cancel","state":"<state returned by start>"}
```

The response is `{ "ok": true, "cancelled": true|false }`. A completion from a
different Creator, wrong surface, expired attempt, already-consumed state, or
invalid code is rejected. Callback errors are sanitized; tokens and TikTok
provider IDs are never included in client responses.

## Web contract

An authenticated web caller posts `{"action":"start","surface":"web"}`.
The response contains a short-lived state and a TikTok `authorization_url`.
The callback URI is the exact static Edge Function URL
`https://<project-ref>.supabase.co/functions/v1/tiktok-connection`; configure
that full URI in TikTok Login Kit. TikTok returns `code` and `state` to this
function. The server claims the state once, exchanges and verifies the code,
stores encrypted credentials, and responds with a 303 to the exact configured
Cosign completion URL using only `provider=tiktok&result=connected|cancelled|failed`.
No token, provider ID, account name, code, or state is added to the completion
redirect. The callback never uses an untrusted return URL supplied by the
browser.

## Disconnect and retry

`{"action":"disconnect","connection_id":"<Cosign UUID>"}` is owner-bound.
Cosign marks the connection disconnected immediately, then attempts TikTok
revocation. Expired access tokens are refreshed server-side first. Encrypted
credentials are erased only after provider revocation succeeds. Provider
outage, expired refresh authorization, or missing server configuration leaves
the local connection disconnected and the encrypted revocation material
retained with an explicit `provider_revocation: "pending"` response (HTTP 202),
so the operation can be retried. The provider's exact revocation route and
refresh endpoint follow TikTok's OAuth docs; support should resolve any pending
revocation before removing the encryption secret.

## Required Edge Function secrets

- `COSIGN_TIKTOK_ENABLED=true` only after all setup and controlled acceptance.
- `COSIGN_TIKTOK_CLIENT_KEY` and `COSIGN_TIKTOK_CLIENT_SECRET` from the TikTok
  developer app. Never expose the secret to web or iOS.
- `COSIGN_TIKTOK_TOKEN_ENCRYPTION_KEY`: base64 encoding of 32 random bytes.
  Keep it in the Supabase secrets manager and owner handoff; do not commit it.
  Back it up securely and plan a key rotation that decrypts/re-encrypts stored
  bundles before replacing the current key.
- `COSIGN_TIKTOK_IOS_REDIRECT_URI`: the exact HTTPS Universal Link configured
  in Login Kit and associated with the final iOS app's Associated Domains/AASA.
- `COSIGN_TIKTOK_WEB_REDIRECT_URI`: exactly the function URL above, with no
  query string or fragment.
- `COSIGN_TIKTOK_WEB_COMPLETION_URL`: a fixed HTTPS Cosign completion route,
  with no query string or fragment.
- `COSIGN_TIKTOK_ALLOWED_WEB_ORIGINS`: comma-separated exact HTTPS Cosign web
  origins used by the authenticated web start/cancel/disconnect calls. Local
  loopback HTTP is accepted only for local development.
- Supabase-provided `SUPABASE_URL`, publishable/anon key, and service-role key.

Do not enable Shop APIs or claim Shop/GMV verification based on this Login Kit
connection. TikTok Shop Partner access is a separate provider integration.

## Remaining external setup and release gates

The migration/RPCs are applied in the non-production Staging project, and the
`tiktok-connection` handler was deployed through the signed-in Supabase
Dashboard on 2026-11-08 from this shared source. The dashboard's legacy JWT
precheck is off: the handler verifies signed-in user requests itself and must
also receive TikTok's unauthenticated OAuth callback. The provider remains
disabled until its environment and provider app are configured. No TikTok
credentials or enable flags were added, no provider authorization was
initiated, and Production was not changed. In particular,
`COSIGN_TIKTOK_VIDEO_LIST_ENABLED` remains default-off. `user.info.basic`
connections still request only that identity scope. The Owner approved the
separate, read-only `video.list` scope for Staging on 2026-11-12; the app and
handler already support its separately gated performance authorization, but
TikTok has not saved the Sandbox draft and no provider access is enabled.

The TikTok Sandbox still needs its required app icon/category/description
accepted by the portal, both approved scopes saved, and active public Terms and
Privacy URLs.
The candidate website URLs are `https://join-cosign.com/terms` and
`https://join-cosign.com/privacy`, but their current route content is a
pre-launch notice, so do not submit them as final policies. The exact Staging callback is
`https://uezrfdruqotvwzlzglqi.supabase.co/functions/v1/tiktok-connection`;
the iOS callback is `https://join-cosign.com/auth/tiktok/callback`. The latter
is configured in the source AASA route but is not active until the domain is
hosted. On 2026-11-10, the current TikTok Sandbox editor required an App Store
URL when applying iOS Login Kit settings. Cosign is not yet listed, so iOS
Sandbox setup cannot be saved until a valid listing URL exists or TikTok
confirms a Sandbox exception. TikTok's app-review guidance also requires a
published iOS app before Production review. The current basic
scope does not return a verified username; requesting `user.info.profile` to
obtain a username needs separate app configuration/review and is intentionally
not assumed here.

## Local regression checks

Run the Edge handler regressions with:

```sh
node --test supabase/functions/tiktok-connection/tests/tiktok-connection.test.mjs
```

The disposable SQL migration harness appends this migration and
`supabase/tests/tiktok_connection_oauth.sql` to its final migration pass. It
does not contact TikTok or mutate hosted data.
