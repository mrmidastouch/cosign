# PAYMENTS_WALLET_CONTRACTS

## Money flow

Brand submits payment → Cosign receives/holds or clears it through the selected processor → creator sees transaction state in Cosign Wallet → funds become available → creator withdraws at least $15 to the configured bank/payout destination.

The exact payment processor is OPEN. Do not encode provider-specific behavior into product screens or core domain models.

## Contract-generated amount

The brand does not retype the contracted amount for every payout. The payable amount/schedule is derived from the signed contract. The displayed amount is locked by default. Brand may increase the payment. A decrease requires explicit creator approval and should produce a new/adjusted formal record rather than silently editing history.

## Payment schedules

Supported contract-time schedules include weekly, bi-weekly, monthly, and on-completion. Multiple payouts per deal are therefore supported. Early campaign termination does not eliminate earned obligations for work already delivered.

## Commission

At launch the brand manually enters commission earned for commission-based obligations because provider access may not support automatic computation. The record must be labeled according to its source. Architecture must support later provider-calculated commission without rewriting the wallet/deal model.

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

Combined balance is used. Creator may withdraw any amount at or above $15 and at or below available balance.

## Fees

Launch platform fee = 0 for creators and brands. Deal commission taken by Cosign = 0. Subscription = none at launch. Keep fee configuration centralized/remote-configurable rather than hardcoded throughout the app because later commercial model is free + subscription. Withdrawal processor fee exists conceptually but exact amount is open and must be configurable.

## Errors/corrections

Brand may cancel an erroneous payout before creator withdrawal. After withdrawal, correction is a new adjustment transaction, never an app-level bank clawback. Failed payout returns money to brand and notifies both sides. Every correction remains in immutable/auditable transaction history.

## Overdue

Payment obligations past the signed due date become overdue automatically. Notify both sides. Unresolved overdue status contributes to the brand’s public reputation/rating system as specified by product policy.

## Contracts

Cosign generates a contract from a built-in template and brand-entered deal terms. Brand can save reusable templates. Creator signs in-app with typed signature or initials plus date. Signing target is under one minute, but production e-sign/legal validity must be reviewed and implemented with sufficient audit evidence.

Creator can negotiate through chat before signing. Any negotiated change must update the formal terms/version. A signed offer may be withdrawn by the brand only before the campaign starts. Any material change after signing, including due-date extension, requires creator approval/new formal terms.

Declined contract disappears from creator active view while brand history remains. A campaign can reappear to the creator after about three weeks or when relisted, per product logic.

## STOP gate

Do not claim escrow, custodial holding, settlement timing, processor fees, refund mechanics, tax treatment, or withdrawal guarantees until the selected processor/legal model supports them.
