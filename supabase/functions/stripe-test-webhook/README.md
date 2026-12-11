# Stripe Test-mode webhook adapter

This endpoint is a Staging-only receiver for Stripe **Test mode** events. It is
default-off. Payment/refund events update only the matching Staging ledger.
Connected-account `balance.available` can resume a pending Test withdrawal only
when the separate Staging withdrawal flag and mode are enabled and its
dedicated restricted Test key is configured. It cannot enable production
payments or create live transfers or payouts.

The handler reads at most 256 KiB of the request body (including when
`Content-Length` is absent), verifies Stripe's `Stripe-Signature` HMAC over the
exact raw body, and enforces a five-minute timestamp tolerance. It accepts only
signed events with `livemode: false`. Supported payment events are
`payment_intent.succeeded` for a quote-bound PaymentIntent, plus connected-account
`balance.available`, `payout.paid`, and `payout.failed` for the Test withdrawal
lifecycle. A captured intent must match its immutable fee quote, gross amount,
currency, obligation, and provider ID; its receipt stores the Brand's gross
charge and fee split while the deal ledger records only the contracted Creator
principal. Pre-quote Test intents are acknowledged as ignored.

Succeeded Test-mode refunds and final lost disputes reconcile the separate
Test Wallet for a matching captured charge. The Test adapter handles
`refund.created`, `refund.updated`, and `charge.dispute.closed`. Live payment
and referral records stay unchanged. Open, won, pending, failed, and canceled
events are acknowledged as ignored.
The endpoint does not initiate refunds, infer balance settlement from a payment
event, or allow live transfers/payouts. Live-mode events and invalid mapped facts
are rejected. If a supported reducer response is ambiguous or unavailable, the
endpoint returns 503 so Stripe can retry.

## Required Staging secrets and flags

Set the following only in the non-production Staging Supabase project after
the matching endpoint is created in Stripe Test mode:

- `COSIGN_BACKEND_ENV=staging`
- `COSIGN_STRIPE_WEBHOOK_MODE=test`
- `COSIGN_STRIPE_TEST_WEBHOOK_ENABLED=true` (otherwise disabled)
- `STRIPE_TEST_WEBHOOK_SECRET`: the `whsec_...` signing secret for the Test-mode
  **platform-account** endpoint subscribed to `payment_intent.succeeded`; never
  use a Live-mode endpoint secret
- `STRIPE_TEST_CONNECT_WEBHOOK_SECRET`: the distinct signing secret for the
  connected-accounts Test destination subscribed to `balance.available`,
  `payout.paid`, and `payout.failed`. It is configured in the current Staging
  project. Do not replace the platform endpoint secret, since the platform
  endpoint still receives PaymentIntent events. This secret may be omitted in
  local setups that do not receive Connect events.
- `STRIPE_TEST_WITHDRAWAL_SECRET_KEY`: a dedicated Test-mode restricted key
  with only connected-balance read and connected-payout create permissions.
  This key is used only by `balance.available` payout resumption; keep it
  separate from `STRIPE_TEST_SECRET_KEY`, which serves payment collection and
  Connect onboarding. The webhook’s payment/refund reducers do not need this
  withdrawal key.
- `COSIGN_STRIPE_TEST_WITHDRAWAL_ENABLED=true` and
  `COSIGN_STRIPE_WITHDRAWAL_MODE=test` only during controlled Staging payout
  acceptance. Without both, signed `balance.available` events are acknowledged
  and ignored even when the payment webhook is enabled.
- `SUPABASE_URL` for Staging and the service-role key, supplied by Supabase

The handler is additionally pinned in source to Staging project
`uezrfdruqotvwzlzglqi`. It refuses Production, any other project, `live` mode,
or a missing explicit enable flag. Keep the database adapter row for
`stripe_test` disabled by default; enable it only for controlled Staging
acceptance using an authorized service-role operation. Do not insert an enabled
row into Production.

The platform and connected-accounts Stripe Test destinations and their separate
Staging secrets are configured. The connected destination can deliver events,
but withdrawal execution remains off: do not enable the withdrawal flags or
Staging payout adapter until controlled acceptance is ready. Payment-intent
preparation additionally requires a currently valid, verified Staging
card-rate row and the quote-aware intent function. The latest completion record
says a Staging-only USD schedule using the Standard domestic card rate
(2.9% + $0.30) was set on 2026-11-04 for 30 days. Confirm that row is still
current before a controlled quote; never guess or extend the rate. A valid
signed obligation and verified Brand workspace are also required, and
collection remains behind its separate Test-only gate. Do not place either
webhook secret in the repository, browser bundle, or app build settings.

## Local verification and acceptance

Run unit tests without Stripe, Supabase, cards, or money movement:

```sh
node --test supabase/functions/stripe-test-webhook/tests/*.test.mjs
```

For a controlled Staging acceptance, create one Stripe webhook endpoint in
**Test mode** at
`https://uezrfdruqotvwzlzglqi.supabase.co/functions/v1/stripe-test-webhook`
for **your platform account**, subscribed to `payment_intent.succeeded`. Keep
its signing secret in `STRIPE_TEST_WEBHOOK_SECRET`. Create a second endpoint to
the same URL for **connected accounts** only, subscribed to
`balance.available`, `payout.paid`, and `payout.failed`; keep its distinct
signing secret in `STRIPE_TEST_CONNECT_WEBHOOK_SECRET`. Do not convert the
platform endpoint to connected-account events, because that would stop it from
receiving platform PaymentIntent events. The withdrawal handler will ignore
connected balance events until both withdrawal flags and the dedicated
restricted Test key are set. For Test adjustment acceptance, subscribe the
platform endpoint to `refund.created`, `refund.updated`, and
`charge.dispute.closed`. Create or use a signed payment obligation in the
Staging fixtures and a Test-mode PaymentIntent whose server-controlled
`cosign_obligation_id` metadata, amount, and currency match that obligation.
Use Stripe's test payment method only. Verify a captured, quote-bound event
records the gross charge/fee split and advances the existing obligation to
`received` with only the Creator principal; a replay is reported as duplicate
without another state transition. Verify a stale signature and any
`livemode: true` event are rejected, amount/currency/quote mismatch leaves the
obligation unchanged, and pre-quote intents are ignored. Verify a succeeded
refund or lost dispute for the matching captured Test charge updates only its
Test receipt and Wallet, repeated events do not repeat the adjustment, and
Live payment and referral records stay unchanged. Do not use a real payment
method or configure a Live-mode endpoint.

The adapter is Test-mode/Staging-only. Payment-intent binding, refund
reconciliation, and connected-payout execution each have separate Staging
secrets and switches. Verify the genuine signed-obligation acceptance before
controlled payment collection; keep payout execution disabled until a
dedicated connected-account withdrawal acceptance is ready.
