# Account lifecycle Edge Function

This function provides an authenticated JSON export and a deletion request
workflow. It is disabled unless `COSIGN_ACCOUNT_LIFECYCLE_ENABLED=true`,
`COSIGN_BACKEND_ENV=staging`, and `COSIGN_SITE_ORIGIN` is a valid HTTPS origin.
For local development, `COSIGN_BACKEND_ENV=development` is allowed only when
both the site and Supabase URLs use loopback hosts. The known Cosign Production
Supabase project is rejected.

Supabase supplies the project URL and publishable/anonymous key to the function.
The function forwards the caller's bearer token to PostgREST so `auth.uid()`
remains the caller. It does not use a service-role key.

## Actions

Send a JSON `POST` with the caller's `Authorization: Bearer <access-token>`:

- `{"action":"export","request_id":"<uuid>"}` returns an attached JSON
  export. Reusing its request ID does not create another audit row or store a
  second export payload; the response is a fresh snapshot.
- `{"action":"deletion-status"}` returns the latest request and pending
  retention checks.
- `{"action":"request-deletion","request_id":"<uuid>"}` opens an
  owner-scoped request.
- `{"action":"confirm-deletion","request_id":"<uuid>","confirmation":"DELETE MY COSIGN ACCOUNT"}` requires a recent server-issued Supabase AMR authentication method timestamp; `auth_time` by itself does not qualify.
- `{"action":"cancel-deletion","request_id":"<uuid>"}` cancels the
  request, including a confirmed request that is still under review.

Deletion confirmation only records `confirmed_pending_review`. It leaves the
account active and stages references to owned Storage objects in a private
manifest. No Auth account, relational record, Storage metadata, or file bytes
are deleted. The API reports deletion execution as disabled even after all
reviews, until a separately reviewed and authorized deletion worker exists.

The migration seeds pending gates for identity/workspace ownership; public
profiles and cache invalidation; shared campaigns/applications; contracts and
disputes; financial/tax records; support/safety cases; audit/security history;
external providers; Storage/public URLs; backups/retention; and request
operations/escalation. Export remains available while those gates are pending.

The Edge Function environment check is pinned to the known Staging Supabase
project (`uezrfdruqotvwzlzglqi.supabase.co`). A different project, Production,
an insecure public origin, or a loopback Staging origin fails closed. The web
client calls the same owner-authorized RPCs directly and uses
`account-lifecycle-preview.mjs` for its separate local/hosted Staging gate.
Request JSON sent to the Edge Function rejects unexpected fields so clients
cannot pass owner IDs or influence the RPC scope.

The web client stores pending export and deletion-request UUIDs in tab-scoped
session storage, scoped by the signed-in user and action. If a response is
lost, retrying sends the same UUID; successful completion clears it. The SQL
functions are also idempotent for the same owner/request ID: exports return a
fresh allowlisted snapshot without a second receipt, and deletion confirmation
or cancellation returns the committed state without a duplicate audit event.

The website requires `COSIGN_ENABLE_ACCOUNT_LIFECYCLE_PREVIEW=true`. Local
development can target either disposable local Supabase or the exact Staging
project through owner-authorized RPCs; hosted Staging still requires a trusted
HTTPS origin. The native app and web client call the owner-authorized RPCs
directly with their signed-in session; neither depends on this Edge Function
being deployed. The Edge Function remains a separately gated compatibility
endpoint. Deletion confirmation now requires a recent server-issued Supabase
AMR authentication method timestamp (password, OAuth, OTP, TOTP, magic link,
SAML, or WebAuthn); a fresh `auth_time` field or `token_refresh` entry alone
does not qualify. The accepted AMR timestamp must be no older than ten minutes
and no more than thirty seconds in the future.

## Apply and verify

Apply the account-lifecycle migrations in filename order after the campaign,
deal, support, notification, and analytics migrations. Run the disposable
migration harness, which includes the lifecycle and fresh-auth regressions:

```sh
COSIGN_TEST_DATABASE_URL=<empty-disposable-postgres-url> bash scripts/test-campaign-migrations.sh
node --test supabase/functions/account-lifecycle/tests/account-lifecycle.test.mjs
```

Do not deploy the migration or function to Production while the policy gates
remain pending.
