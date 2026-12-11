# PAYMENTS_WALLET_CONTRACTS

## Money flow

Brand pays the contracted Creator amount plus Cosign’s transaction fee and Stripe processing → Cosign records the obligation → work remains held until the Brand approves it → approval releases the Creator’s contracted amount to their Cosign balance → the Creator manually requests a withdrawal of at least $15 to their Stripe Express payout destination.

Stripe is selected. The Founder approved Creator-only Express connected accounts, Brand card payments, Cosign as merchant of record, and separate charges and transfers. Keep provider-specific code behind the adapter boundary and do not encode Stripe behavior in product screens or core domain models. The source includes a Staging-pinned Test-mode PaymentIntent creator and signed-obligation object binding, separately gated iOS PaymentSheet and web Payment Element paths, and a matching webhook receiver. Migration `20261104000100_brand_payment_fee_quote_snapshot.sql` was applied and ledger/readback verified in Staging on 2026-11-04. The updated `stripe-test-payment-intent` and `stripe-test-webhook` functions are deployed there. The replacement Staging `STRIPE_TEST_SECRET_KEY` is a restricted Test key with Payment Intents: Write and no Connect permissions; the previously created unused key was expired. The platform Test destination subscribes to `payment_intent.succeeded`. A separate connected-accounts Test destination (`we_1UXywwBVIwTjqbnzJ5Ysx8Qg`) is configured for `balance.available`, `payout.paid`, and `payout.failed`, with its own signing secret stored in Staging as `STRIPE_TEST_CONNECT_WEBHOOK_SECRET`. A harmless invalid-signature preflight confirmed the handler rejects unsigned requests before any reducer runs; no payout acceptance was run.

The migration adds an immutable server-side snapshot for the Creator principal, the founder-approved 0.5% Cosign fee, a verified card-processing schedule, and the Brand's gross total. The migration intentionally does not seed an account-specific fee schedule. On 2026-11-04, the Staging USD Test schedule was entered from the signed-in Stripe account’s Plans and fees page: Standard domestic-card pricing of 2.9% + $0.30 (290 basis points plus 30 minor units), with a 30-day validity window. This Staging-only row is not a Production fee schedule and does not establish rates for non-domestic cards. Staging Test intent and collection configuration is present behind explicit gates, but there is no signed payment-due obligation, quote, PaymentIntent, or accepted checkout. The native deal screen delegates Stripe SDK presentation and short-lived credential handling to a dedicated adapter, exposing only a provider-neutral checkout outcome to the screen. A short-lived client secret is returned only for the exact bound Test-mode intent and passed directly to Stripe SDKs without persistent storage or logging. If Stripe redirects back to the deal, the web client immediately removes its return credentials from the URL and checks only the current deal status; it reports success only after the signed webhook updates that status. The prepare-only action never returns a client secret. No genuine signed-obligation checkout has been accepted. Keep Production charges, transfers, and payouts disabled until counsel reviews the holding model, the accountant confirms 1099 filing, Stripe Live setup is complete, and controlled acceptance passes.

### Staging Test-mode PaymentIntent boundary

- `stripe-test-payment-intent` is pinned to the Staging Supabase project and returns 404 unless `COSIGN_STRIPE_TEST_PAYMENT_INTENT_ENABLED=true`, `COSIGN_STRIPE_TEST_PAYMENT_INTENT_MODE=test`, and `COSIGN_BACKEND_ENV=staging` are all present.
- The web and iOS deal panels expose preparation and collection only behind separate Preview flags and an exact Staging-project check. The web flags are `NEXT_PUBLIC_COSIGN_ENABLE_STRIPE_TEST_PAYMENT_INTENT_PREVIEW` and `NEXT_PUBLIC_COSIGN_ENABLE_STRIPE_TEST_PAYMENT_COLLECTION_PREVIEW`; both default to `false` and cannot enable Production. The iOS collection flag is `COSIGN_ENABLE_STRIPE_TEST_PAYMENT_COLLECTION_PREVIEW`; it defaults to `NO` in every checked-in build configuration. The non-charging PaymentIntent preparation flag does not reveal or enable the collection action.
- Stripe credentials are server-side and separated by capability. PaymentIntent creation uses `STRIPE_TEST_SECRET_KEY`; Connect onboarding uses the dedicated `STRIPE_TEST_CONNECT_ONBOARDING_SECRET_KEY`, an `rk_test_` restricted key with Connect > Accounts: Read, Connect Accounts: Write, and Account Links: Write. On 2026-11-09, Stripe Test readback confirmed those permissions; the read scope is needed by the onboarding status lookup after account creation. Creator withdrawals use the dedicated `STRIPE_TEST_WITHDRAWAL_SECRET_KEY`, which is restricted to the required connected-account balance, payout-settings, transfer, and payout operations. Each worker fails closed if its dedicated key is missing or is not restricted. No credential is stored in source or configuration files.
- Test-mode collection additionally requires `COSIGN_STRIPE_TEST_PAYMENT_COLLECTION_ENABLED=true` and `STRIPE_TEST_PUBLISHABLE_KEY=pk_test_...` in Staging. On 2026-11-04, the Test-mode publishable key and a restricted Test-mode PaymentIntent key were stored as Staging Edge Function secrets; no live key was used. The publishable key is returned only to the authenticated Staging client; live keys are rejected by the prefix check. The Staging domestic-card fee schedule was verified and entered on 2026-11-04. The Staging collection flag is configured; no checkout is accepted without a valid signed obligation and controlled acceptance. Production remains disabled.
- An authenticated active Brand member can request a PaymentIntent only for an existing signed payment obligation. The database derives the Creator principal, currency, contract version, fee quote, and durable idempotency key; caller-priced inputs are rejected. The card processing fee is estimated from an account-verified, time-bounded schedule and charged on top; no public or guessed fee fallback is used.
- The prepare action sends no confirmation or payment method. The separately gated collection action permits only Stripe Test mode and returns the client secret only for the exact bound intent, amount, currency, and contract metadata. It does not select a Connect destination, application fee, transfer, or live funds flow.
- An unbound request is retried with the same Stripe idempotency key. If its reference cannot be reconciled within the conservative 20-hour retry window, the handler fails closed instead of risking a second object after Stripe may prune keys.
- The webhook reducer accepts only a signed Test-mode `payment_intent.succeeded` for the exact bound PaymentIntent, amount, currency, and obligation. Test-mode events cannot assert clearing or refunds. Enabling settlement events requires explicit Staging webhook configuration and an operator-enabled adapter row; neither is created by migrations.
- Staging deployment and the Test webhook endpoint are configured. The account’s Standard domestic-card rate is verified and stored in Staging for 30 days. Remaining payment acceptance requires a controlled checkout using a valid, genuinely signed Staging obligation. Do not fabricate an obligation, apply the domestic rate to other card categories, or enable Production.

### Live capture and clearance source

The signed platform webhook stores the exact charge and marks the obligation as processing. The clearance worker checks the current Charge and its expanded Balance Transaction and Radar Review. A payment clears after Stripe reports the charge's balance transaction as available, its same-currency net covers the signed Creator amount, and any linked Radar review is approved. The database records the verified balance transaction and credits the signed principal through the existing approval and Wallet rules. [Stripe balance transactions](https://docs.stripe.com/api/balance_transactions/object) · [Stripe Radar reviews](https://docs.stripe.com/api/radar/reviews/object)

`stripe-live-payment-clearance` uses a dedicated restricted `STRIPE_LIVE_CLEARANCE_SECRET_KEY` for Charge and expanded evidence reads, a separate `STRIPE_LIVE_CLEARANCE_WORKER_SECRET` for scheduled requests, and its own default-off flags. It checks at most five captured charges per call and retries unfinished work on the next eligible check. A release requires setting up and accepting the authorized scheduler and live-only credentials. Capture, clearance, and internal Wallet credit make no transfer or payout request.

The live webhook reconciles successful refunds and final lost disputes by the original captured charge. A partial reversal before clearance pauses release for reconciliation. A full reversal before clearance closes the obligation as returned. After clearance, the local reducer allocates the reversal pro rata to the signed Creator principal, caps the total reversal at the original payment, preserves reserved withdrawals, and records any shortfall Cosign bears. Review this allocation with counsel and accounting before activation. [Stripe refund events](https://docs.stripe.com/api/events/types#event_types-refund.updated) · [Stripe Dispute object](https://docs.stripe.com/api/disputes/object)

Partial refunds before clearance can release the remaining Creator principal when the exact signed contract policy allows it. The worker matches all successful signed refund events to Stripe’s complete refund list for the captured charge. The original charge and refund balance transactions must be available in the same currency, and the remaining balance must cover the adjusted principal. The Wallet credit and refund deductions commit together. Activation requires `COSIGN_STRIPE_LIVE_PARTIAL_REFUND_CLEARANCE_ENABLED=true`, refund reads on the restricted clearance key, and explicit approval of the allocation in the signed contract policy. The switch defaults off and no policy is seeded. Partial chargebacks remain on hold pending settlement evidence and an approved allocation. [Stripe refunds list](https://docs.stripe.com/api/refunds/list) · [Stripe balance transaction types](https://docs.stripe.com/reports/balance-transaction-types)

An open formal card dispute pauses clearance on the exact captured charge. If Cosign already credited it, new Live quotes, reservations, and unpaid payout steps pause for the affected Creator and currency. The Wallet shows the paused withdrawal and keeps its reserved balance. Pending work can resume when a signed Stripe event confirms that funds were reinstated on a won dispute. A final loss still uses the existing chargeback allocator. If a reserve prevented full recovery, or Stripe later reports a win after a booked loss, the payout hold remains for accounting reconciliation. A payout Stripe already accepted still follows its signed settlement path. [Stripe dispute lifecycle](https://docs.stripe.com/disputes/how-disputes-work) · [Stripe dispute events](https://docs.stripe.com/api/events/types#event_types-charge.dispute.created)

Dispute holds are off by default. Activation requires `COSIGN_STRIPE_LIVE_DISPUTE_HOLDS_ENABLED=true` and the Live platform webhook subscriptions for `charge.dispute.created`, `charge.dispute.updated`, `charge.dispute.funds_withdrawn`, `charge.dispute.funds_reinstated`, and `charge.dispute.closed`. Confirm exact delivery and accounting reconciliation before enabling Live payouts.

### Native Live card checkout

The Brand reviews the due signed installment, Creator principal, platform fee, card fee, and total in the iOS deal. Preparation returns the bound quote and PaymentIntent. The collection request rechecks the exact quote and intent before returning credentials for that card payment. The app uses a per-sheet Stripe client and keeps its retry record scoped to the Brand signer and deal. The saved record contains the reviewed quote and opaque references. Stripe confirms card payment within PaymentSheet and handles the return to the registered app route. [Stripe iOS PaymentSheet](https://docs.stripe.com/payments/accept-a-payment.md?payment-ui=mobile&platform=ios)

The exact recovery read in migration `20261203000900` reports signed capture, clearance, or a full reversal. A partial reversal or incomplete terminal proof requires review. Live checkout is covered by its own app switch, the existing server preparation and collection switches, and the current Production Brand verification and campaign spending checks.

### Creator Test-mode Express onboarding source

The iOS Wallet now has a Creator-only, Staging-pinned Stripe Express setup panel. The Edge Function creates an Express account using the approved platform fee/loss controller settings, issues single-use hosted onboarding links, refreshes expired links, and reads provider status after return. Identity, tax, and bank details remain with Stripe; Cosign stores only an opaque Test account ID and coarse status. The local source now also includes a default-off Test withdrawal executor: it reserves the gross amount, sets the connected account to manual payouts, transfers only the server-quoted net amount, waits for connected balance availability, submits a standard connected payout, and debits the internal ledger only after a signed `payout.paid` event. No production funds can move through this path.

The payment schema migrations `20261102001600_stripe_test_creator_connect_onboarding.sql`, `20261102001700_creator_payment_wallet_release.sql`, `20261103000300_creator_wallet_withdrawal_requests.sql`, and `20261103000600_creator_wallet_payout_execution.sql` are applied and read back in Staging; the default-off payout Edge Function was deployed to Staging on 2026-11-04 through the authenticated Supabase Dashboard; the dedicated restricted Test key is configured in Staging as `STRIPE_TEST_WITHDRAWAL_SECRET_KEY` with only platform Transfers: Write, Balance: Connect Read, Balance Settings: Connect Write, and Payouts: Connect Write. Withdrawal enable/mode flags remain unset. The platform Test webhook handles only `payment_intent.succeeded`; a separate connected-accounts Test destination (`we_1UXywwBVIwTjqbnzJ5Ysx8Qg`) is configured for `balance.available`, `payout.paid`, and `payout.failed`, and its distinct signing secret is stored in Staging as `STRIPE_TEST_CONNECT_WEBHOOK_SECRET`. No Test payout has been made. The Preview UI gate also requires the exact Staging Supabase project and app bundle ID. Do not configure these gates against Production. Migration `20261102001700_creator_payment_wallet_release.sql` validates Brand approval, exact signed terms, the cleared obligation, and an accepted matching `funds_cleared` event from a non-Test provider before it atomically records the internal Creator payable, completes the deal, and archives the signed contract. A failed transition rolls back the ledger credit. The withdrawal executor uses a separate `STRIPE_TEST_WITHDRAWAL_SECRET_KEY` restricted to connected-account payout-settings update, balance read, platform transfer create, and connected payout create. The payout webhook ignores `balance.available` unless its separate Staging/Test withdrawal switches are explicitly on. Withdrawal flags remain unset, and no Test payout has been made. The immutable Brand fee quote, fee-schedule validation, gross Test-mode PaymentIntent binding, receipt split, and web/iOS itemization are now applied/deployed to Staging through migration `20261104000100_brand_payment_fee_quote_snapshot.sql` and the updated Test-mode functions. Staging has a USD-only Standard domestic-card Test fee schedule (2.9% + $0.30) for 30 days; it does not establish rates for other card categories or Production. No signed payment obligation exists in Staging, so no quote or PaymentIntent has been created. Collection remains disabled; no end-to-end payment has been accepted. The Stripe Platform Pricing tool remains unconfigured; do not guess or modify a live Connect pricing schedule. Migration `20261103000700_creator_payment_adjustment_reconciliation.sql` is applied and read back in Staging.

### Creator Live Express onboarding source

The Creator Wallet can open Stripe-hosted Express setup after an authenticated start. Stripe collects identity, tax, and bank details. Cosign stores an opaque account reference and coarse verification status, and checks Stripe again after return. Setup status requires a completed Creator profile and no active deletion request. Verification requires submitted details, active transfers, enabled payouts, and no outstanding requirements or restrictions. [Stripe Express onboarding](https://docs.stripe.com/connect/express-accounts#configure-the-onboarding-experience)

Live setup uses separate account records and a separate restricted Stripe key. Stripe return and refresh states expire after 30 minutes and can be used once. A refresh replaces both callback states while preserving the app handoff. Production requires the server's `COSIGN_STRIPE_LIVE_CONNECT_ENABLED` switch and an iOS build with `COSIGN_ENABLE_STRIPE_LIVE_CONNECT`. Both default off. Live provider configuration and hosted acceptance remain open.

### Creator Live withdrawal quote and reservation

The Creator Wallet can review a live quote with the requested amount, Cosign's 0.25% withdrawal fee, the configured Stripe fee, and the resulting payout amount. A quote requires a verified, current Live Express account, the existing social-account checks, and an enabled currency-specific Stripe fee schedule. The quote expires after at most five minutes and can expire earlier when the Stripe evidence or fee schedule does. The Creator confirms the same destination, fees, and wallet version they reviewed.

Test and Live requests use the same available balance and hold accounting. A confirmed Live request reserves the full gross immediately and can be canceled before payout starts. Live quote records, app recovery, and payout dispatch use separate mode checks. The iOS `COSIGN_ENABLE_CREATOR_WALLET_LIVE_WITHDRAWALS` flag and the Live fee schedule remain off.

### Live payout execution

`stripe-live-creator-payout-worker` requires `COSIGN_STRIPE_LIVE_PAYOUT_ENABLED`, Live mode, an enabled worker policy, the configured settlement endpoint, a dedicated restricted `STRIPE_LIVE_PAYOUT_SECRET_KEY`, and an independent `STRIPE_LIVE_PAYOUT_WORKER_SECRET`. It claims one reserved withdrawal, refreshes Stripe's status for its exact Express account, and checks the manual schedule before transferring the quoted net. Before a standard payout, it verifies the original transfer's unreversed amount, the available connected balance transaction for its exact destination payment, and sufficient available connected balance in the same currency and source. Each money-moving step uses its own durable retry key and expires after 20 hours without a confirmed receipt. [Stripe manual payouts](https://docs.stripe.com/connect/manual-payouts) · [Stripe balance transaction list](https://docs.stripe.com/api/balance_transactions/list)

`stripe-live-creator-payout-webhook` requires `COSIGN_STRIPE_LIVE_PAYOUT_WEBHOOK_ENABLED`, `COSIGN_STRIPE_LIVE_PAYOUT_MODE=live`, and the separate `STRIPE_LIVE_CONNECT_PAYOUT_WEBHOOK_SECRET`. It accepts the original signed connected-account event for the exact bound payout. Paid evidence records a single gross Wallet debit. Failed or canceled evidence leaves the full hold for operator review. Contradictory terminal evidence also pauses further execution against that connected balance and preserves the original accounting. The source and disposable acceptance are recorded in the [iOS completion checklist](IOS_APP_COMPLETION_CHECKLIST.md#creator-live-payout-execution-and-signed-settlement--2026-12-03). [Stripe event types](https://docs.stripe.com/api/events/types)

### Brand payment visibility already implemented

Brand billing has a workspace-authorized read-only summary of signed obligations grouped by currency. It separates amounts awaiting provider-confirmed receipt from amounts returned to the Brand. A Brand's self-reported transfer is not treated as receipt, and this summary cannot create an obligation or initiate a transfer. Its RPC is in `20261101000300_brand_payment_obligation_summary.sql`; the migration was applied to Staging and its function definition and migration-ledger row were verified on 2026-11-02.

## Contract-generated amount

The brand does not retype the contracted amount for every payout. The payable amount/schedule is derived from the signed contract. The displayed amount is locked by default. Brand may increase the payment. A decrease requires explicit creator approval and should produce a new/adjusted formal record rather than silently editing history.

## Verification gates

- A Brand must pass business verification before it can pay for a campaign: legal business name/address, website, work email, business tax ID through Stripe/provider, and an authorized person's name. Request business documents only when the provider flags the account.
- A Creator can browse and apply before completing payout verification, but cannot withdraw until the provider verifies legal name, date of birth, home address, phone, tax information, payout details, and any requested government ID.
- Stripe or the verification provider holds sensitive identity, tax, ID, card, and bank data. Cosign stores provider status/reference only, never raw values or ID scans.
- Verification status must be checked server-side at Brand payment and Creator withdrawal boundaries, not only hidden in the app UI.

### Brand business verification provider path

Migrations `20261104000400_brand_business_verification_gate.sql` and `20261104000500_payment_obligation_spend_permission.sql` are applied and read back in Staging. They store only coarse provider status and an opaque reference, enforce assigned-campaign `manage_spend` permission for obligation creation and historical transfer reports, limit payment reads to authorized budget visibility, and keep completion approval under the separate `approve_deliverables` permission. Migration `20261104000600_persona_business_verification_intake.sql` is also applied in Staging; the owner-checked, idempotent Persona Sandbox inquiry, hosted-link resume, and signed, replay-limited webhook are implemented, but no Persona account, inquiry template, or Sandbox secret is configured. The iOS handoff remains behind a Preview flag. Provider setup and controlled acceptance remain open; do not enable Production payments until they pass and the Owner gives the release call.

Stripe Customer tax-ID collection is not, by itself, business verification. Stripe documents government validation for a limited set of tax IDs (ABN, EU VAT, and GB VAT) and says those results do not establish that the legal name/address matches the customer record. For unavailable tax-ID validation, a real provider or controlled manual-review process must confirm the business before setting Cosign status to `verified`. Store only provider status/reference in Cosign, never the raw tax or identity values.

### Production Brand business verification

Migration `20261203000800` gives Production Persona its own inquiries, signed event history, and eligibility check in Live Stripe preparation and collection. The Brand owner opens Persona from Billing. Cosign uses a unique attempt UUID as the provider reference and pins the workspace, inquiry, and approved Persona template before accepting signed decisions. A later decline closes checkout. The app displays only the workspace status and keeps Production retry records separate from Sandbox. [Persona API keys](https://docs.withpersona.com/api-keys) · [Persona webhook setup](https://docs.withpersona.com/webhooks)

Production intake requires `COSIGN_PERSONA_BUSINESS_VERIFICATION_LIVE_MODE=production`, `COSIGN_PERSONA_BUSINESS_VERIFICATION_LIVE_ENABLED`, the separate `COSIGN_PERSONA_BUSINESS_VERIFICATION_LIVE_WEBHOOK_ENABLED`, and the database intake policy. The start handler uses `PERSONA_PRODUCTION_API_KEY`. Both routes pin `PERSONA_PRODUCTION_BUSINESS_VERIFICATION_TEMPLATE_ID` and use separate Production webhook signing configuration. The webhook can settle existing inquiries with intake paused. Native start requires `COSIGN_ENABLE_BRAND_BUSINESS_VERIFICATION_LIVE` in a Production workspace. The rollout switches default off. [Create Inquiry](https://docs.withpersona.com/api-reference/inquiries/create-an-inquiry)

## Payment schedules

The Owner approved contract-time installment schedules for source and safe Staging on 2026-11-07. A schedule splits one fixed signed campaign fee into weekly, bi-weekly, monthly, or on-completion portions assigned to deliverables and approval conditions; it is not a loan or recurring subscription. The cycle total must equal the signed fee. This product decision does not enable checkout or settlement: Staging migrations and controlled acceptance remain pending, and Production payments remain off until the separate release call. Early campaign termination does not eliminate earned obligations for work already delivered.

**Implementation status:** local source supports immutable per-cycle obligations, exact due dates and deliverable assignments, per-cycle Brand approval gating, per-cycle checkout binding, verified cycle settlement and wallet credits, and deal completion only after every cycle clears. The final cycle remains behind explicit Brand completion approval. Referral commissions and milestone totals aggregate across a deal’s verified cycles and reconcile per-obligation adjustments. iOS and web validate the complete schedule sequence, total, date cadence, and unique obligation mapping; both bind checkout confirmation to the exact installment and wait for its provider-verified update. The native screen polls Staging after a completed checkout, while web also handles the provider redirect without retaining its return identifier in the URL. The iOS editor and database now use the UTC calendar date consistently when checking the first installment date. Migrations `20261104000800_brand_contract_draft_payment_installments.sql`, `20261104000900_deal_payment_installment_cycles.sql`, `20261104001000_installment_referral_reconciliation.sql`, and `20261108000100_brand_installment_due_date_utc.sql` were applied and read back in Staging on 2026-11-08. No installment checkout or settlement has been accepted. The deployed send guard accepts only schedules the settlement model supports; controlled Creator/Brand agreement and Test-payment acceptance remains open. Production payment gates stay off. Do not silently interpret the flat contract total as a recurring installment amount.

In the native Staging checkout, the final confirmation rechecks the current installment and the exact quote and bound Test PaymentIntent from the review. If the current obligation, spending access, reviewed fees, or Stripe status has changed, the Brand returns to payment status before trying again. A quote recheck cannot create a replacement PaymentIntent.

## Commission and launch fees

At launch the Brand pays the Creator's full contracted amount plus a 0.5% Cosign transaction fee and Stripe processing on top. The Creator's rate is never reduced by the platform fee. On withdrawal, show the 0.25% Cosign withdrawal fee and Stripe's actual transfer cost as separate line items before confirmation. Referral rewards come only from Cosign's transaction fee. Fees belong in centralized server configuration and immutable payment records, not client-calculated totals.

If a refund or chargeback arrives after a Creator has withdrawn and their balance is empty, Cosign bears the initial shortfall. Funds must not release to the Creator before Brand approval. Contract and payment records are retained for seven years. The accountant must confirm Cosign's 1099 filing workflow before live payouts.

For commission-based campaign obligations, the Brand enters the Creator commission amount according to the signed contract because provider access may not support automatic computation. Label its source. Architecture must support later provider-calculated commission without rewriting the wallet/deal model.

## States

Recommended domain states, subject to processor semantics:
- scheduled
- payment_due
- awaiting_funding
- pending
- available
- withdrawal_requested
- withdrawal_processing
- withdrawn
- failed_returned_to_brand
- canceled_before_withdrawal
- adjusted
- disputed

A creator should see the payment row immediately after brand submission, but copy/status must say `Awaiting funding` until Cosign has actually received/captured funds. `Pending` means Cosign has the funds and they are clearing toward available balance.

## Wallet

Creator wallet shows:
- Available balance
- Pending/clearing funds
- Awaiting funding obligations where appropriate
- Lifetime earned
- Transaction history
- Withdrawal history
- Campaign/source reference
- Status/date
- Payout destination summary
- Holds/failures with explanation
- Any referral commission/bonus as a separate pending/available ledger line

Combined balance is used. Creator may withdraw any amount at or above $15 and at or below available balance.

## Fees

- Joining is free and there is no subscription or paywall at launch.
- Brand transaction fee: 0.5% of the Creator amount, plus Stripe processing charged on top so the Creator receives the full contracted amount.
- Creator withdrawal fee: 0.25% of the withdrawal, plus Stripe's actual transfer cost. Show both before the Creator confirms.
- Minimum Creator withdrawal: $15.
- Use centrally managed server fee configuration and immutable fee snapshots for each obligation/withdrawal. Do not rely on app-side arithmetic for authoritative amounts.

## Errors/corrections

Brand may cancel an erroneous payout before creator withdrawal. After withdrawal, correction is a new adjustment transaction, never an app-level bank clawback. Failed payout returns money to brand and notifies both sides. Every correction remains in immutable/auditable transaction history.

## Overdue

Payment obligations past the signed due date become overdue automatically. Notify both sides. Unresolved overdue status contributes to the brand’s public reputation/rating system as specified by product policy.

## Contracts

Cosign generates a contract from a built-in template and brand-entered deal terms. Brand can save reusable templates. Creator signs in-app with typed signature or initials plus date. Signing target is under one minute, but production e-sign/legal validity must be reviewed and implemented with sufficient audit evidence.

Creator can negotiate through chat before signing. Any negotiated change must update the formal terms/version. A signed offer may be withdrawn by the brand only before the campaign starts. Any material change after signing, including due-date extension, requires creator approval/new formal terms.

Declined contract disappears from creator active view while brand history remains. A campaign can reappear to the creator after about three weeks or when relisted, per product logic.

## STOP gate

Do not call the flow escrow. Do not enable live movement until counsel confirms the lawful holding/clearing model and final contracts, the accountant confirms 1099 filing, Stripe's live account is configured, and route acceptance passes. Stripe processing costs, refund/chargeback exposure, fee snapshots, and seven-year retention must be reflected accurately in the final policy text. The app and website must not claim guaranteed settlement timing.
