# Cosign: Listing, Contract & Payout Template

**For the AI building Cosign. Read this entire document before building the listing and contract screens.**

## Implementation status and source of truth

This file captures proposed listing, contract, and payment flows; it is not itself a source for enabled product behavior. Follow [10_PAYMENTS_WALLET_CONTRACTS.md](10_PAYMENTS_WALLET_CONTRACTS.md) and the current founder-approved decisions in [02_BUILD_DECISIONS.md](02_BUILD_DECISIONS.md). The approved fee model is a 0.5% Brand transaction fee plus verified Stripe processing, no Creator transaction fee, a 0.25% Creator withdrawal fee plus actual Stripe costs, and no subscription. Those approved terms do not open Production payments. Do not claim escrow, custody, settlement timing, refunds, tax treatment, or guaranteed withdrawals. Late charges, liquidated-damages assertions, binding mediation enforcement, automatic card charging, and other unapproved mechanisms below are not active behavior and require legal/operational review before implementation or user-facing claims.

Local source now resolves a signed schedule into immutable payment cycles with exact amounts, due dates, and deliverables pinned to each cycle. Brand approval materializes non-final installment obligations only after their assigned work is approved; the last cycle remains behind explicit completion approval. A cycle’s checkout, provider evidence, and Creator wallet credit are tied to that one obligation, and the deal archives only after every signed cycle clears. Referral transaction rewards and milestone totals now reconcile across the deal’s cycles. The iOS payment screen reads the signed schedule and fails closed if cycle data cannot be verified.

Installment source and migrations `20261104000800_brand_contract_draft_payment_installments.sql`, `20261104000900_deal_payment_installment_cycles.sql`, `20261104001000_installment_referral_reconciliation.sql`, and `20261108000100_brand_installment_due_date_utc.sql` are applied and read back in Staging as of 2026-11-08. No installment agreement or checkout has been accepted. Production sending, checkout, settlement, and wallet release remain gated until controlled acceptance and a separate Owner release call. This does not enable live-money movement or authorize user-facing claims about escrow, custody, settlement timing, refunds, tax treatment, or guaranteed withdrawals. Commission terms outside Cosign’s configured fee/referral model and overdue clocks remain unsupported.

The payment status screens include a read-only event timeline for the Creator on that deal and the active Brand workspace owner. It pages the immutable event ledger newest first and displays event type and timestamps only. Provider identifiers, actor/request metadata, and payment-payload evidence are never returned to clients; this history does not initiate or confirm a transfer.

---

## Core Principle

The app must be super simple on the surface for creators and brands, but super complex in the backend. The brand does the work once. Everything flows downstream automatically.

## Payout Logic

Payout is directly correlated to the contract and the deliverables. When a creator applies for a deal, the brand has complete access to their analytics profile. When the brand accepts, the contract template pulls the rate, the deliverables, and all listing information into the contract. The backend ties payout to contract terms and deliverable completion. The creator and brand never see this complexity. They see simple screens.

## Listing to Contract Data Flow

The listing and contract are not two separate forms. They are one data flow.

When a brand creates a campaign listing, they fill out everything: campaign info, content requirements (talking points, hooks, CTAs, avoid list), pay structure, deliverable specs (videos per day, platforms, video style), warm-up requirements, usage rights, and revision policy.

When the brand accepts a creator, a screen pops up. It has questions with slots for the brand to fill in numbers and selections. All fields from the listing are pre-filled. The brand does not retype them. They are editable in case this specific creator needs tweaks, but the default is always the listing values.

The only fields the brand fills out fresh on the contract screen are creator-specific: start date for this creator, content due date, posting deadline, warm-up verification method, cancellation terms, content ownership terms, and any per-creator adjustments to the migrated fields.

The brand fills out the listing once. The contract inherits it. Simple for the brand, complex in the backend.

## Platform-Specific Logic

Not every question applies to every campaign type. The form must show and hide questions based on the campaign type selected.

- **TikTok Shop:** Creator connects their TikTok Shop account. No new or existing account question. No account age question. No warm-up section.
- **Meta ads:** Same as TikTok Shop. No new or existing account question. No account age question. No warm-up section.
- **UGC:** Ask if the creator makes a new account for this deal or uses their existing account. If new account, skip account age (age is zero). If existing account, show account age minimum dropdown. Warm-up section shows for UGC only.

## Warm-up (UGC Only)

Warm-up must be in the contract with full detail. It must also be an option in the initial listing so creators see it before applying.

Questions: warm-up required (toggle), number of days (number field), daily engagement time (dropdown: 15 minutes, 30 minutes, 1 hour), videos to watch per day (number), likes per day (number), comments per day (number), reposts per day (number), saves per day (number), follows per day (number, optional), warm-up videos required (toggle), warm-up videos per day (number), warm-up video style (text field), content niche (text field), verification method (dropdown: automatic via linked account, manual check-off by creator, brand verifies manually), must complete before first post (toggle).

The listing captures warm-up at a high level: required (toggle) and number of days (number). This is what creators see before applying. The contract captures the full detail. The brand fills in the detail on the contract screen.

## Cancellation

Cancellation notice period must include "anytime" as an option alongside 24 hours, 48 hours, 7 days, and 14 days. Anytime means no notice required.

## Content Ownership

Content ownership is a major section. The brand must specify: who owns raw files after payment, who owns posted content, whether the creator can reuse for portfolio, whether the creator can repost after the campaign ends and after how long, and whether the creator must provide raw files to the brand.

---

## Listing Questionnaire

### Basic Info (All Platforms)

- Campaign name. Text field.
- Brand name. Auto-filled from brand profile.
- Campaign type. Dropdown: TikTok Shop, UGC, Meta ads.
- Campaign description. Text area.
- Product or service description. Text area.

### Pay Structure (All Platforms)

- Pay model. Dropdown: per video flat rate, monthly retainer, per video plus CPM bonus.
- Base pay amount. Number field, dollar amount.
- CPM bonus. Number field, optional, dollars per 1K views.
- Product gifting. Toggle yes or no. TikTok Shop and UGC only. If yes, text field for product details.

### Creator Requirements

- New or existing account. Dropdown: creator makes a new account, creator uses existing account. UGC only. Hidden for TikTok Shop and Meta ads.
- Follower minimum. Number field, optional. UGC only.
- Niche or content category. Text field. All platforms.
- Location requirements. Dropdown: US only, worldwide, specific region with text field. All platforms.
- Account age minimum. Dropdown: no minimum, 3 months, 6 months, 1 year. UGC only. Only shows if existing account selected. Hidden for TikTok Shop, Meta ads, and new accounts.

### Content Expectations (All Platforms)

- Videos per day or week. Dropdown: 1 per day, 2 per day, 1 per week, custom.
- Platforms. Multi-select checkboxes: TikTok, Instagram, YouTube.
- Video style. Multi-select checkboxes: talking head, unboxing, review, demo, lifestyle, skit.
- Example content links. Text field, optional.

### Content Requirements (All Platforms, Migrates to Contract)

- Key talking points. Text area.
- Required hook or opening line. Text field, optional.
- Call to action. Text field.
- Things to avoid saying or showing. Text area.
- On-screen text requirements. Text field, optional.

### Product Logistics (TikTok Shop and UGC)

- Ship physical product to creator. Toggle yes or no.
- Product variant or details. Text field, shows only if yes above.
- Discount code for the creator. Text field, optional.

### Warm-up (UGC Only)

- Warm-up required. Toggle yes or no.
- Number of warm-up days. Number field.

### Campaign Timeline (All Platforms)

- Application deadline. Date picker.
- Campaign start date. Date picker.
- Campaign end date. Date picker, optional.
- Number of creator spots. Number field.

### Terms Preview (All Platforms)

- Usage rights summary. Dropdown: standard (no whitelisting), whitelisting included with duration selector. Whitelisting matters most for Meta ads.
- Revision policy. Auto-filled from Cosign defaults: no paid revisions, silence as approval. Brand can override with dropdown.

---

## Contract Screen

*Pre-filled from listing, editable:* All content requirements, product logistics, pay structure, deliverable specs, warm-up details, usage rights, and revision policy.

### Contract-Only Fields

- Start date for this creator. Date picker. Defaults to campaign start date.
- First content due date. Date picker.
- Posting deadline. Date picker.
- Warm-up verification method. Dropdown: automatic via linked account, manual check-off by creator, brand verifies manually.
- Must complete warm-up before first campaign post. Toggle yes or no.
- Draft review required before posting. Dropdown: yes or no.
- Review turnaround time. Dropdown: 24 hours, 48 hours, 72 hours. Shows only if yes above.
- Cancellation notice period. Dropdown: anytime, 24 hours, 48 hours, 7 days, 14 days.
- Payment for completed work on cancellation. Dropdown: prorated by videos delivered, full payment if past halfway, no payment for incomplete.
- Content takedown on cancellation. Dropdown: creator keeps posted content up, creator must delete within 7 days, brand decides case by case.
- Kill fee. Number field, optional dollar amount.
- Non-compete during campaign. Toggle yes or no. If yes, text field for competitor names.
- Exclusivity. Dropdown: none, category exclusive during campaign, full exclusive during campaign.
- CPM bonus enabled. Toggle yes or no.
- CPM rate. Number field, dollars per 1K views. Shows only if CPM enabled.
- View count threshold. Number field, optional. Bonus only applies above this count. Shows only if CPM enabled.
- Bonus calculation date. Auto-filled: 7 days after posting deadline. Displayed to both sides, not editable.
- Who owns raw video files after payment. Dropdown: creator retains ownership, brand owns outright, shared ownership.
- Who owns posted content. Dropdown: creator retains ownership, brand owns outright, shared ownership.
- Creator portfolio reuse. Toggle yes or no.
- Creator repost after campaign ends. Dropdown: yes anytime, yes after 30 days, yes after 90 days, no.
- Must creator provide raw files to brand. Toggle yes or no.
- Dispute resolution. Auto-filled: Cosign mediation first, then standard terms. Not editable.
- Minimum withdrawal. Auto-filled: $15. Not editable.

### Conditional Logic

All toggles control their dependent fields:
- Whitelisting no hides duration selector.
- Product gifting no hides product details.
- Ship product no hides variant field.
- Warm-up required no hides entire warm-up block.
- Warm-up videos no hides videos per day and style fields.
- New account selected hides account age.
- Draft review no hides turnaround time.
- CPM bonus off hides rate, threshold, and calculation date.
- Non-compete no hides competitor field.

---

## Creator Earnings Dashboard

Two trackers, different placements.

**Per-campaign tracker:** Lives on each campaign's detail screen. Shows earnings climbing in real time as the creator posts, moving toward the cycle target. Cumulative across cycles, does not reset after payout. Cycle 1 goes $0 to $250. After payout, cycle 2 goes $250 to $500. Cycle 3 goes $500 to $750. Includes owed and pending amounts. This screen also shows all campaign metrics and analytics: views, engagement, post count, completion percentage.

**All-time earnings:** Lives on the main dashboard and on the creator's profile. Shows total lifetime earnings across all campaigns. Only counts money that has actually been paid into the Cosign Wallet. Pending and owed amounts do not count here.

---

## Cosign Wallet (In Depth)

Every creator has a Cosign Wallet. Every brand has a Cosign payment account. All money movement happens inside Cosign. Nothing goes directly from brand to creator outside the platform.

When a brand pays for a completed cycle, the brand's payment method is charged: creator payout amount plus 0.5% Cosign platform fee plus Stripe processing fees. The creator's payout amount, in full with no deductions, lands in the creator's Cosign Wallet. The wallet balance increases immediately.

The money sits in the Cosign Wallet until the creator decides to withdraw it. There is no automatic payout. There is no expiration. If the creator does not withdraw, the money stays held in the wallet indefinitely. The creator can let multiple cycle payouts accumulate in the wallet and withdraw them all at once.

When the creator withdraws, they send money from their Cosign Wallet to their connected bank account or payment method. The creator pays a 0.25% Cosign withdrawal fee plus whatever bank or Stripe transfer fees apply. Both fees are shown broken out before the creator confirms. Minimum withdrawal is $15.

The all-time earnings figure on the dashboard and profile reflects the total amount that has ever landed in the Cosign Wallet, regardless of whether the creator has withdrawn it yet. It counts money paid in, not money withdrawn out.

---

## Payout Process (Step by Step)

**Step 1:** Creator completes all deliverables for the cycle. The backend verifies post count matches the contract requirement.

**Step 2:** Creator receives a congratulations message in the app. The per-campaign tracker shows the full cycle amount as earned.

**Step 3:** Brand receives an alert notification. The creator appears in the brand's "to pay" section on the payout dashboard.

**Step 4:** Brand opens the payout dashboard. They see total owed across all creators at the top. Below, each creator is listed with their individual amount. The brand can pay all at once or pay creators individually.

**Step 5:** Brand initiates payment inside Cosign. The brand pays: creator payout amount plus 0.5% Cosign platform fee plus Stripe processing fees. Example: for a $300 creator payout, the brand pays $301.50 plus Stripe fees.

**Step 6:** The full $300 lands in the creator's Cosign Wallet. Cosign does not deduct anything from the creator's amount. The 0.5% fee was already collected from the brand on top.

**Step 7:** The creator's per-campaign tracker updates to reflect the completed cycle. The all-time earnings on the dashboard and profile update to include the $300, since it has now actually been paid into the wallet.

**Step 8:** Creator can withdraw from the Cosign Wallet to their bank account or payment method at any time. The creator pays a 0.25% withdrawal fee plus bank/Stripe transfer fees, shown broken out before confirming. Minimum withdrawal is $15.

**Step 9:** After the money lands in the creator's Cosign Wallet, both the brand and the creator get the option to rate each other. Ratings are optional.

**Step 10 (CPM bonus):** If the contract includes a CPM bonus, the bonus is calculated 7 days after the posting deadline. Views are counted at that point and locked. The bonus amount is added to the creator's payout. The brand pays the base amount plus the bonus in a single transaction. The 7-day window is disclosed in the contract so both sides know when the view count is final.

**Step 11 (Partial completion):** If the contract ends with deliverables partially met, the brand pays a prorated amount. Prorated amount equals base pay divided by total videos required, multiplied by videos completed. Example: $300 for 30 videos, creator completed 20. Payout is $200. The CPM bonus does not apply to partial completions unless the contract specifically states otherwise.

---

## Late Payment Flow

The brand has 3 days from the moment deliverables are verified complete to initiate payment.

If the brand does not pay within 3 days, the late fee rule activates. This rule is disclosed in the app so the brand is aware before it triggers. No manual enforcement needed.

For each day late beyond the 3-day grace period, $5 is added to what the brand owes the creator. A $300 payout that is 2 days late becomes $310. This stacks directly into the creator's row on the payout dashboard. The brand pays the full stacked amount to the creator's Cosign Wallet.

Total late fees are capped at 100% of the original payout amount. A $300 payout accrues maximum $300 in late fees. The brand owes maximum $600 total. After reaching the cap, fees stop accumulating. This keeps the penalty legally enforceable as reasonable liquidated damages.

Separately, a $2 flat late fee owed to Cosign is automatically charged to the brand's card on file. No manual action required from anyone.

---

## Brand Payout Dashboard

The brand has a dedicated payouts section. At the top: total amount owed across all creators as a single number. Below: each creator appears as an interactive row showing creator name, base amount owed, days late if any, late fee accrued ($5 per day, capped at 100% of payout), and the row total including late fees.

The brand can tap into each row to view the campaign details, message the creator, or pay that creator individually. Or they can pay all creators at once from the top-level total.

The late fee rule is disclosed within this dashboard so the brand sees the terms before any late payment occurs.

---

## Dispute Process

If either side disputes deliverable completion, the payout pauses and the 3-day payment clock pauses. No late fees accrue during an active dispute.

Both sides submit evidence in the 1-on-1 chat. Screenshots, links, whatever proves their case. Cosign mediation reviews and issues a decision within 7 days.

Three possible outcomes: pay in full (creator was right), pay prorated for partial delivery (partial completion), or no pay (creator did not deliver).

If the brand was wrongfully withholding payment, the 3-day clock restarts from the decision date. If the creator did not deliver, the partial completion payout applies.

Nobody gets penalized for disputing in good faith. The clock only runs when there is no active dispute.

**Enforcement:** The mediation decision is binding. Both sides agreed to it in Cosign's terms of service when they signed up. If the brand loses and refuses to pay, Cosign charges their card on file for the decided amount. If the card fails, the brand's account is suspended until payment is made. For large amounts, it goes to collections. If the creator loses, they simply do not receive the payout. Note: the terms of service, binding mediation clause, and payment authorization agreements must be drafted by a lawyer to be enforceable.

---

## Contract Renewal Flow

Three days before the contract ends, the brand gets a popup for each creator: do you want to request this creator for another cycle?

If the brand does not respond within 3 days, it defaults to no renewal. The contract ends automatically after the current cycle completes.

If the brand says yes, the creator gets a notification in their notifications tab and in the 1-on-1 chat. The creator picks one of three options: Yes, No, or Request Revisions.

- **Yes:** The new cycle starts automatically right after the current one completes, same terms. No manual setup needed.
- **No:** The contract ends after the current cycle.
- **Request Revisions:** Opens the 1-on-1 chat so creator and brand can negotiate. The brand adjusts the contract terms. Once agreed, the new cycle proceeds.

The per-campaign earnings tracker continues cumulatively. Cycle 2 picks up where cycle 1 left off.

---

## Mutual Ratings

After payout lands in the creator's Cosign Wallet, both the brand and the creator get the option to rate each other. Ratings are optional. They build reputation on the platform over time.

---

## Contract Access and Communication

Every brand-creator relationship has a dedicated 1-on-1 chat inside Cosign. This is where the creator and brand communicate for the duration of the campaign. The contract is accessible from this chat at all times. Either side can open it to review terms, check deadlines, or verify deliverables.

Cosign also has creator communities and group chat rooms, but the contract lives specifically in the 1-on-1 chat between the brand and the creator. That chat is the central hub for the working relationship.
