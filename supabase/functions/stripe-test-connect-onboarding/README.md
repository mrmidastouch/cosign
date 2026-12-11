# Stripe Test-mode Creator Connect onboarding

This function creates and refreshes Stripe Express onboarding links for Creator
accounts in the isolated Supabase Staging project. It stores only the Stripe
account reference and coarse verification status. Stripe collects identity, tax,
and payout details directly.

The function is source-only until the migration is applied and Staging is
configured deliberately. It returns 404 unless all of these server-side
conditions hold:

- `SUPABASE_URL` is exactly `https://uezrfdruqotvwzlzglqi.supabase.co`
- `COSIGN_STRIPE_TEST_CONNECT_ENABLED=true`
- `COSIGN_STRIPE_TEST_CONNECT_MODE=test`
- `COSIGN_BACKEND_ENV=staging`
- `STRIPE_TEST_CONNECT_ONBOARDING_SECRET_KEY` is a dedicated `rk_test_` restricted key with only Connect Accounts read/write and Account Links write access. Keep it separate from the PaymentIntent key and the payout-execution key.
- Supabase publishable and secret/service-role keys are configured
- `COSIGN_STRIPE_CONNECT_LINK_STATE_SECRET` is a private random value of at
  least 32 printable characters

Never set these Connect flags or Test credentials in Production. This function
does not create charges, transfers, withdrawals, or payouts. It does not send
email. Do not enable live money movement until the separate legal, accounting,
provider configuration, and controlled acceptance gates are complete.

The `/refresh` and `/return` routes use short-lived HMAC-signed, purpose-bound
tokens because Stripe redirects to them without the user's Supabase session.
The user-facing `status` and `start` actions require a valid authenticated
Supabase user, and the database verifies that the user owns a Creator profile.
The deployed Staging function must keep Supabase's legacy `Verify JWT with
legacy secret` setting off, matching `supabase/config.toml`. With that gateway
check on, Stripe's browser redirect is rejected before the signed-token handler
can run. Disabling the gateway check does not make the POST actions public:
the handler independently verifies their Supabase bearer tokens, while GET
redirects require the short-lived HMAC token.

Stripe API failures on `start` return `502 payout_setup_failed` and are logged
with only the operation category, HTTP status, Stripe request ID, and safe
structured error/permission codes. Request bodies, account IDs, credentials,
and free-form provider error text are excluded from logs. The client shows a
retryable setup message; repeated starts reuse the server's stable idempotency
key.
