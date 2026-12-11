# Creator withdrawal worker

This Edge Function is a Staging-only Stripe Test adapter. It verifies the
Supabase bearer token itself, derives the Creator identity from Supabase Auth,
and accepts only an owner-bound withdrawal request. It fails closed unless all
of these settings are explicit:

- `COSIGN_STRIPE_TEST_WITHDRAWAL_ENABLED=true`
- `COSIGN_STRIPE_WITHDRAWAL_MODE=test`
- `COSIGN_BACKEND_ENV=staging`
- `SUPABASE_URL=https://uezrfdruqotvwzlzglqi.supabase.co`
- the Staging Supabase publishable and service keys
- `STRIPE_TEST_WITHDRAWAL_SECRET_KEY` containing a dedicated `rk_test_` restricted key

The Stripe Test key needs the minimum permissions to update connected-account
balance settings, read connected balances, create platform transfers, and
create connected-account payouts. The webhook worker also needs that same Test
key to read connected balances and create payouts after a signed
`balance.available` event. The webhook endpoint must subscribe to connected
account `balance.available`, `payout.paid`, and `payout.failed` events in
addition to the already configured payment events.

Execution sets the Creator Express account payout schedule to manual, transfers
only the server-quoted net amount, waits for the connected balance to become
available, then creates a standard payout. A signed final `payout.paid` event
is the only action that debits the Creator's internal gross balance. Stripe
Test mode does not send real funds. The gross amount remains reserved while a
payout is processing or pending; failure remains visible and can be retried.

Keep this key separate from `STRIPE_TEST_SECRET_KEY`, which serves payment
collection and Connect onboarding. Do not reuse a broad secret key. The
withdrawal worker and payout webhook accept only the dedicated restricted
Test key, so one Staging secret cannot accidentally widen the permissions of
the payment collection functions.

Do not enable this function or create a payout in Production. The dedicated
restricted Test key has been created and stored only in Staging with platform
Transfers: Write, Balance: Connect Read, Balance Settings: Connect Write, and
Payouts: Connect Write. The withdrawal migration is applied and read back.
On 2026-11-04, the function was deployed to Staging through the authenticated
Supabase Dashboard after the CLI returned HTTP 403 for missing Functions deploy
privilege. The handler verifies bearer tokens through Supabase Auth, so the
Dashboard legacy JWT verification toggle is off. Connected payout webhook
events and withdrawal flags remain unset, and no Staging Test payout has been
created. Keep execution disabled until controlled Staging acceptance is ready.
