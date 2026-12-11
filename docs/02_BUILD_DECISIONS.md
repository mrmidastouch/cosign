# Cosign — Build Decisions

> Canonical founder-decision ledger. These entries override earlier recommendations or prototype behavior when there is a conflict.

**Status vocabulary:** `LOCKED` = founder-approved product behavior. `LOCKED FOR SOURCE/STAGING` = approved for implementation and non-production validation only, without enabling Production. `OPEN` = unresolved. `OPEN-PROCESSOR` = unresolved because processor/provider decision controls implementation. `RECOMMENDED` = engineering/product recommendation, not founder lock.

## PAY-001 — LOCKED

**Decision:** Creator marks work complete; brand may dispute.

**Implementation meaning:** Brands cannot sit on approvals indefinitely. Completion is creator-initiated, with a dispute path rather than an indefinite approval hold.

**Agent rule:** Do not silently reinterpret this entry. If implementation constraints conflict with it, stop and ask for a decision rather than changing behavior.

## PAY-002 — LOCKED

**Decision:** Brand does not manually type the payout amount every time.

**Implementation meaning:** The payment amount is derived from the signed contract and its schedule.

**Agent rule:** Do not silently reinterpret this entry. If implementation constraints conflict with it, stop and ask for a decision rather than changing behavior.

## PAY-003 — LOCKED

**Decision:** Contract amount is prefilled and locked for payout.

**Implementation meaning:** The default payable amount comes from the signed contract. The UI does not invite arbitrary re-entry.

**Agent rule:** Do not silently reinterpret this entry. If implementation constraints conflict with it, stop and ask for a decision rather than changing behavior.

## PAY-004 — LOCKED

**Decision:** Brand may increase a payout. A reduction requires the creator’s explicit approval.

**Implementation meaning:** If contracted work was delivered, a brand cannot retroactively decide the work is worth less. Concerns must be raised during the campaign.

**Agent rule:** Do not silently reinterpret this entry. If implementation constraints conflict with it, stop and ask for a decision rather than changing behavior.

## PAY-005 — LOCKED

**Decision:** Payment schedule is defined at contract time.

**Implementation meaning:** Supported schedules may include weekly, bi-weekly, monthly, or on completion. Early campaign termination does not erase payment owed for work already delivered.

**Agent rule:** Do not silently reinterpret this entry. If implementation constraints conflict with it, stop and ask for a decision rather than changing behavior.

## PAY-006 — LOCKED

**Decision:** A deal may have multiple payouts.

**Implementation meaning:** Multiple payouts implement the contract schedule.

**Agent rule:** Do not silently reinterpret this entry. If implementation constraints conflict with it, stop and ask for a decision rather than changing behavior.

## PAY-007 — LOCKED

**Decision:** Commission is manually entered by the brand at launch.

**Implementation meaning:** Architecture must allow later automatic commission/Shop analytics when access becomes available.

**Agent rule:** Do not silently reinterpret this entry. If implementation constraints conflict with it, stop and ask for a decision rather than changing behavior.

## PAY-008 — LOCKED

**Decision:** A submitted payment becomes visible to the creator immediately.

**Implementation meaning:** The transaction appears immediately, but wording/state must distinguish Awaiting funding from Pending.

**Agent rule:** Do not silently reinterpret this entry. If implementation constraints conflict with it, stop and ask for a decision rather than changing behavior.

## PAY-009 — LOCKED

**Decision:** Payment state distinguishes Awaiting funding from Pending.

**Implementation meaning:** Awaiting funding means brand submitted but Cosign has not captured funds. Pending means Cosign has the funds and they are clearing toward creator availability.

**Agent rule:** Do not silently reinterpret this entry. If implementation constraints conflict with it, stop and ask for a decision rather than changing behavior.

## PAY-010 — LOCKED

**Decision:** Creator earnings roll into one Cosign wallet balance.

**Implementation meaning:** Creator does not withdraw each campaign payment as a separate isolated object.

**Agent rule:** Do not silently reinterpret this entry. If implementation constraints conflict with it, stop and ask for a decision rather than changing behavior.

## PAY-011 — LOCKED

**Decision:** Creator may withdraw any amount above the minimum.

**Implementation meaning:** Partial withdrawals are allowed.

**Agent rule:** Do not silently reinterpret this entry. If implementation constraints conflict with it, stop and ask for a decision rather than changing behavior.

## PAY-012 — LOCKED

**Decision:** Minimum withdrawal is $15.

**Implementation meaning:** Minimum is a product rule and should be remotely configurable rather than scattered as a magic number.

**Agent rule:** Do not silently reinterpret this entry. If implementation constraints conflict with it, stop and ask for a decision rather than changing behavior.

## PAY-013 — LOCKED

**Decision:** Creator withdrawal fee is 0.25% of the requested amount plus Stripe's actual transfer cost, shown separately before confirmation.

**Implementation meaning:** Keep both fee components server-priced and immutable per request. The $15 minimum is separately locked in PAY-012. Production withdrawals remain gated until provider and route acceptance pass and the Owner gives the release call.

**Agent rule:** Do not silently reinterpret this entry. If implementation constraints conflict with it, stop and ask for a decision rather than changing behavior.

## PAY-014 — LOCKED

**Decision:** The Brand pays the Creator's full signed amount plus a 0.5% Cosign transaction fee and verified Stripe processing on top. Creators pay no transaction fee. Creator withdrawals use the PAY-013 fee. Cosign offers no subscription at launch.

**Implementation meaning:** Store fee logic centrally and snapshot amounts server-side; never reduce the Creator's signed rate or calculate authoritative amounts in the client. These founder-approved terms do not enable Production collection, transfer, or payout.

**Agent rule:** Do not silently reinterpret this entry. If implementation constraints conflict with it, stop and ask for a decision rather than changing behavior.

## PAY-015 — LOCKED

**Decision:** Brand may cancel an erroneous payout before withdrawal.

**Implementation meaning:** Cancellation must be logged and must not silently erase history.

**Agent rule:** Do not silently reinterpret this entry. If implementation constraints conflict with it, stop and ask for a decision rather than changing behavior.

## PAY-016 — LOCKED

**Decision:** After withdrawal, corrections use a new adjustment transaction.

**Implementation meaning:** Never claw funds directly back from the creator’s bank as an app-level behavior.

**Agent rule:** Do not silently reinterpret this entry. If implementation constraints conflict with it, stop and ask for a decision rather than changing behavior.

## PAY-017 — LOCKED

**Decision:** Failed payout returns funds to the brand and notifies both sides.

**Implementation meaning:** Failure is explicit and auditable.

**Agent rule:** Do not silently reinterpret this entry. If implementation constraints conflict with it, stop and ask for a decision rather than changing behavior.

## PAY-018 — LOCKED

**Decision:** Payment history is visible to both parties with role-appropriate scope.

**Implementation meaning:** Brands see per-creator/per-campaign history; creators see their full payment and withdrawal history.

**Agent rule:** Do not silently reinterpret this entry. If implementation constraints conflict with it, stop and ask for a decision rather than changing behavior.

## PAY-019 — LOCKED

**Decision:** Creator is notified when a payout is submitted.

**Implementation meaning:** Notification text must describe the actual state and must not imply funds are withdrawable before they are available.

**Agent rule:** Do not silently reinterpret this entry. If implementation constraints conflict with it, stop and ask for a decision rather than changing behavior.

## PAY-020 — LOCKED

**Decision:** Overdue payments are automatically flagged.

**Implementation meaning:** Flag the deal, notify both sides, and count unresolved overdue payment against the brand’s public rating/reputation system.

**Agent rule:** Do not silently reinterpret this entry. If implementation constraints conflict with it, stop and ask for a decision rather than changing behavior.

## DEL-021 — LOCKED

**Decision:** TikTok Shop deliverable submission is link-first at launch.

**Implementation meaning:** Build toward automatic post tracking and a content calendar later without requiring a rewrite.

**Agent rule:** Do not silently reinterpret this entry. If implementation constraints conflict with it, stop and ask for a decision rather than changing behavior.

## DEL-022 — LOCKED

**Decision:** Campaign deliverables are not uploaded as files; they are link-based.

**Implementation meaning:** Except approved profile/example media flows, content is provided through links and rendered in-app when possible with the source platform shown. This avoids general campaign file-storage costs.

**Agent rule:** Do not silently reinterpret this entry. If implementation constraints conflict with it, stop and ask for a decision rather than changing behavior.

## DEL-023 — LOCKED

**Decision:** Meta Ads creative is submitted through Cosign before brand launch/use.

**Implementation meaning:** Respect the no-general-upload rule: submission may be a supported link/reference until a specific provider flow is implemented.

**Agent rule:** Do not silently reinterpret this entry. If implementation constraints conflict with it, stop and ask for a decision rather than changing behavior.

## DEL-024 — LOCKED

**Decision:** Each deliverable has its own submit and approval state.

**Implementation meaning:** Per-deliverable feedback/tracking exists even though payment is campaign/schedule scoped.

**Agent rule:** Do not silently reinterpret this entry. If implementation constraints conflict with it, stop and ask for a decision rather than changing behavior.

## DEL-025 — LOCKED

**Decision:** Creator can replace a submitted link before brand review.

**Implementation meaning:** Maintain revision history once review begins.

**Agent rule:** Do not silently reinterpret this entry. If implementation constraints conflict with it, stop and ask for a decision rather than changing behavior.

## DEL-026 — LOCKED

**Decision:** Prior versions remain visible after a revision request.

**Implementation meaning:** Version history is immutable/auditable.

**Agent rule:** Do not silently reinterpret this entry. If implementation constraints conflict with it, stop and ask for a decision rather than changing behavior.

## DEL-027 — LOCKED

**Decision:** There are no paid revision add-ons.

**Implementation meaning:** Revisions and feedback are part of the job. The product must not create an extra-revision price flow.

**Agent rule:** Do not silently reinterpret this entry. If implementation constraints conflict with it, stop and ask for a decision rather than changing behavior.

## DEL-028 — LOCKED

**Decision:** No extra revision pricing field exists anywhere.

**Implementation meaning:** Do not expose unused paid-revision UI or schema fields as active product behavior.

**Agent rule:** Do not silently reinterpret this entry. If implementation constraints conflict with it, stop and ask for a decision rather than changing behavior.

## DEL-029 — LOCKED

**Decision:** Final approval automatically moves the campaign/scheduled obligation to Payment due.

**Implementation meaning:** There is no separate Finish campaign button required to create the payment obligation.

**Agent rule:** Do not silently reinterpret this entry. If implementation constraints conflict with it, stop and ask for a decision rather than changing behavior.

## DEL-030 — LOCKED

**Decision:** Deliverables may be individually approved, but payment is not partially approved per video by default.

**Implementation meaning:** Money follows the campaign or signed schedule.

**Agent rule:** Do not silently reinterpret this entry. If implementation constraints conflict with it, stop and ask for a decision rather than changing behavior.

## FDB-001 — LOCKED

**Decision:** Feedback must be raised during the campaign.

**Implementation meaning:** A brand cannot stay silent, then use end-of-campaign criticism to cut agreed pay.

**Agent rule:** Do not silently reinterpret this entry. If implementation constraints conflict with it, stop and ask for a decision rather than changing behavior.

## FDB-002 — LOCKED

**Decision:** Silence during the campaign is treated as approval for the purpose of retroactive quality disputes.

**Implementation meaning:** Daily feedback is the preferred prompt/suggestion, not a hard daily requirement.

**Agent rule:** Do not silently reinterpret this entry. If implementation constraints conflict with it, stop and ask for a decision rather than changing behavior.

## CON-031 — LOCKED

**Decision:** Cosign generates the contract automatically from a built-in template and brand-entered terms.

**Implementation meaning:** Creator signs in-app using typed signature or initials plus date. Target flow should take under a minute.

**Agent rule:** Do not silently reinterpret this entry. If implementation constraints conflict with it, stop and ask for a decision rather than changing behavior.

## CON-032 — LOCKED

**Decision:** Brands can save reusable contract templates.

**Implementation meaning:** Templates do not override deal-specific terms or versioning.

**Agent rule:** Do not silently reinterpret this entry. If implementation constraints conflict with it, stop and ask for a decision rather than changing behavior.

## CON-033 — LOCKED

**Decision:** Creator may negotiate before signing.

**Implementation meaning:** Negotiation occurs through campaign chat.

**Agent rule:** Do not silently reinterpret this entry. If implementation constraints conflict with it, stop and ask for a decision rather than changing behavior.

## CON-034 — LOCKED

**Decision:** Any negotiated change must be reflected in formal contract terms.

**Implementation meaning:** Chat alone never changes the binding in-product terms.

**Agent rule:** Do not silently reinterpret this entry. If implementation constraints conflict with it, stop and ask for a decision rather than changing behavior.

## CON-035 — LOCKED

**Decision:** Declined contracts disappear from the creator’s active view; brands retain history.

**Implementation meaning:** A campaign not selected/declined can resurface on Board after about three weeks or when the brand reposts it.

**Agent rule:** Do not silently reinterpret this entry. If implementation constraints conflict with it, stop and ask for a decision rather than changing behavior.

## CON-036 — LOCKED

**Decision:** Brand can withdraw an offer, even signed, before the campaign has started.

**Implementation meaning:** Withdrawal must notify the creator and preserve brand-side audit history.

**Agent rule:** Do not silently reinterpret this entry. If implementation constraints conflict with it, stop and ask for a decision rather than changing behavior.

## CON-037 — LOCKED

**Decision:** Extending due dates after signing requires creator approval.

**Implementation meaning:** Any material change requires approval/version update.

**Agent rule:** Do not silently reinterpret this entry. If implementation constraints conflict with it, stop and ask for a decision rather than changing behavior.

## CON-038 — LOCKED

**Decision:** Formal terms, not chat text, are the source of truth.

**Implementation meaning:** Agreed changes must update the formal terms.

**Agent rule:** Do not silently reinterpret this entry. If implementation constraints conflict with it, stop and ask for a decision rather than changing behavior.

## CAP-039 — LOCKED

**Decision:** Campaign capacity is controlled by the brand and can be effectively unlimited.

**Implementation meaning:** The app must not auto-close merely because an arbitrary initial capacity was reached unless the brand configured a limit.

**Agent rule:** Do not silently reinterpret this entry. If implementation constraints conflict with it, stop and ask for a decision rather than changing behavior.

## CAP-040 — LOCKED

**Decision:** Brand can increase capacity at any time and may relist.

**Implementation meaning:** Capacity changes do not rewrite already signed terms.

**Agent rule:** Do not silently reinterpret this entry. If implementation constraints conflict with it, stop and ask for a decision rather than changing behavior.

## CAP-041 — LOCKED

**Decision:** Direct outreach becomes a committed slot after signing; capacity remains brand-controlled.

**Implementation meaning:** Do not reserve scarce capacity unless the campaign explicitly has a cap.

**Agent rule:** Do not silently reinterpret this entry. If implementation constraints conflict with it, stop and ask for a decision rather than changing behavior.

## CAP-042 — LOCKED

**Decision:** Private invite-only campaigns exist and are restricted to the top two creator ranks.

**Implementation meaning:** Private campaigns never appear on the public Board. Exact rank names/thresholds for the top two ranks remain open.

**Agent rule:** Do not silently reinterpret this entry. If implementation constraints conflict with it, stop and ask for a decision rather than changing behavior.

## CAP-043 — LOCKED

**Decision:** Brand can pause new applications without pausing active campaign work.

**Implementation meaning:** Application intake state and deal execution state are separate.

**Agent rule:** Do not silently reinterpret this entry. If implementation constraints conflict with it, stop and ask for a decision rather than changing behavior.

## CAP-044 — LOCKED

**Decision:** Application closing date is optional.

**Implementation meaning:** Brand chooses whether to use one.

**Agent rule:** Do not silently reinterpret this entry. If implementation constraints conflict with it, stop and ask for a decision rather than changing behavior.

## ANA-045 — LOCKED

**Decision:** Multiple same-platform accounts on one deal are allowed only when the brief/deal requires it.

**Implementation meaning:** Meta Ads does not use TikTok accounts; UGC may name accounts; TikTok Shop usually uses the Shop account with possible exclusivity period.

**Agent rule:** Do not silently reinterpret this entry. If implementation constraints conflict with it, stop and ask for a decision rather than changing behavior.

## ANA-046 — LOCKED

**Decision:** Disconnected account retains previously synced metrics with Disconnected label and timestamp.

**Implementation meaning:** Prompt reconnect and fall back to submitted links while disconnected.

**Agent rule:** Do not silently reinterpret this entry. If implementation constraints conflict with it, stop and ask for a decision rather than changing behavior.

## ANA-047 — LOCKED

**Decision:** No self-reported performance metrics.

**Implementation meaning:** If provider integration is unavailable, show only what the system can verify from connected sources/links.

**Agent rule:** Do not silently reinterpret this entry. If implementation constraints conflict with it, stop and ask for a decision rather than changing behavior.

## ANA-048 — LOCKED

**Decision:** Platform data is the source of truth when Cosign disagrees.

**Implementation meaning:** Cosign should detect, correct, and annotate its own sync discrepancy rather than overriding provider truth.

**Agent rule:** Do not silently reinterpret this entry. If implementation constraints conflict with it, stop and ask for a decision rather than changing behavior.

## MSG-049 — LOCKED

**Decision:** Campaign-wide announcements coexist with private campaign-scoped 1:1 threads.

**Implementation meaning:** Announcements are broadcast; private creator threads remain separate.

**Agent rule:** Do not silently reinterpret this entry. If implementation constraints conflict with it, stop and ask for a decision rather than changing behavior.

## MSG-050 — LOCKED

**Decision:** Campaign chat and record become a permanent read-only archive after completion.

**Implementation meaning:** Archive includes contract, brief, deliverables, messages, and payment record.

**Agent rule:** Do not silently reinterpret this entry. If implementation constraints conflict with it, stop and ask for a decision rather than changing behavior.

## ROLE-001 — LOCKED

**Decision:** Creator signup and Brand signup are separate screens and flows.

**Implementation meaning:** Do not collapse them into one mutable form with a role toggle.

**Agent rule:** Do not silently reinterpret this entry. If implementation constraints conflict with it, stop and ask for a decision rather than changing behavior.

## ROLE-002 — LOCKED

**Decision:** Staff accounts have a top-right switch between creator and brand views.

**Implementation meaning:** Regular users never see the switch and cannot enter another party’s private workspace.

**Agent rule:** Do not silently reinterpret this entry. If implementation constraints conflict with it, stop and ask for a decision rather than changing behavior.

## ROLE-003 — LOCKED

**Decision:** Cosign has three distinct account types: Staff, Creator, and Brand. Staff accounts can access both the Creator and Brand sections and see the top-level Creator/Brand switch. A person who signs up as a Creator can access only the Creator section and never sees the switch; a person who signs up as a Brand can access only the Brand section and never sees the switch.

**Implementation meaning:** Signup assigns the Creator or Brand account type. Staff status is a separately granted account type, not a client-selectable signup role. The switch selects which section a staff member is viewing; it does not replace server-side authorization or audit requirements. Define and enforce Staff access at the server before enabling the feature.

**Agent rule:** Preserve this three-way separation on web and iOS. Do not expose the Creator/Brand switch to Creator or Brand accounts, and do not allow regular users to promote themselves to Staff.

## IDENTITY-001 — LOCKED

**Decision:** A Cosign handle is globally unique across accounts. A new account cannot claim a handle that another account already uses, regardless of capitalization or account type.

**Implementation meaning:** Enforce uniqueness in the database as the final authority, including concurrent signup attempts, and show a clear “handle unavailable” message when a requested handle is taken. Keep the same rule across web and iOS signup. The current profile index covers Creator and Brand handles; if Staff or another account type receives a claimable Cosign handle, it must join the same case-insensitive namespace before that flow is enabled.

**Agent rule:** Do not allow duplicate handles through client-side checks, retries, or alternate signup paths. Preserve the shared case-insensitive namespace across every account type that can claim a Cosign handle.

## MONEY-001 — LOCKED

**Decision:** Money flow is Brand submits payment → Cosign holds/clears → creator wallet → creator withdraws to bank.

**Implementation meaning:** Creator should not need to chase the brand directly once the contracted payment flow is in motion.

**Agent rule:** Do not silently reinterpret this entry. If implementation constraints conflict with it, stop and ask for a decision rather than changing behavior.

## OPEN-001 — OPEN

**Decision:** TikTok Shop API/partner access.

**Implementation meaning:** Determines verified GMV and automatic commission tracking capability.

**Agent rule:** Do not silently reinterpret this entry. If implementation constraints conflict with it, stop and ask for a decision rather than changing behavior.

## OPEN-002 — OPEN

**Decision:** Payment processor.

**Implementation meaning:** Stripe versus founder’s alternative remains undecided; escrow/holding model, withdrawal fee, and timing depend on provider/legal structure.

**Agent rule:** Do not silently reinterpret this entry. If implementation constraints conflict with it, stop and ask for a decision rather than changing behavior.

## OPEN-003 — OPEN

**Decision:** Automatic post tracking and content calendar implementation.

**Implementation meaning:** Planned direction; must remain affordable and must not require app rewrite.

**Agent rule:** Do not silently reinterpret this entry. If implementation constraints conflict with it, stop and ask for a decision rather than changing behavior.

## OPEN-004 — OPEN

**Decision:** Final rank names and exact thresholds for the top two ranks that unlock private campaigns.

**Implementation meaning:** Current prototype names are reference only until founder locks them.

**Agent rule:** Do not silently reinterpret this entry. If implementation constraints conflict with it, stop and ask for a decision rather than changing behavior.

## SUP-051 — LOCKED

**Decision:** Cosign support is reached through the founder-provided Discord invite: `https://discord.gg/GXcPAjk84h`.

**Implementation meaning:** Creator and Brand settings and the public support page may link to this Discord. State clearly that Discord is a public channel: users must not post passwords, payment information, or private campaign/account details there. Do not promise staffed coverage or response times unless those operations are confirmed. The separate private support-ticket workflow stays gated until its migration and operator requirements are met.

**Agent rule:** Do not replace the invite with an unapproved email address or claim Discord is a private or staffed support channel.

## APP-052 — LOCKED

**Decision:** Cosign follows the device appearance by default. Light, Dark, and Device controls belong in signed-in account Settings on both web and iOS; neither onboarding nor the product demo shows appearance controls.

**Implementation meaning:** Honor a saved account preference when one exists. Otherwise use the current system appearance on signed-out public pages, onboarding, the demo, and app surfaces. Keep the demo in sync with the device and expose appearance changes from Settings only.

**Agent rule:** Do not add a Light/Dark toggle to onboarding or the demo unless the founder changes this decision.

## APP-053 — LOCKED

**Decision:** Build a dedicated Cosign experience for the founder’s iPhone Duo foldable form factor, with smooth layout behavior across its display states.

**Implementation meaning:** Defer device-specific redesign and simulator experimentation until the core iOS app and website flows are working. At that end-stage pass, confirm the exact target device/simulator available, then test folded, unfolded, and any supported multi-screen layouts without regressing standard iPhone layouts.

**Agent rule:** Do not start foldable-specific implementation or simulator experiments before the core product flows work; keep this planned for the end of the project.

## REL-053 — LOCKED

**Decision:** The accountless `Explore the app` route is a development and review preview only. Remove it from the beta release; beta users must enter through account creation or sign-in.

**Implementation meaning:** Keep the read-only preview available during development and QA. Before beta, remove the signed-out bypass from native iOS and the website, and verify that protected app access requires a real authenticated account. Do not treat the preview as a usable account or fabricate demo credentials.

**Agent rule:** Do not remove the preview before the beta-readiness pass. At that pass, confirm both clients enforce signup/sign-in before entering the product.

## AUTH-054 — LOCKED

**Decision:** Center the `Get cosigned.` welcome heading and `Welcome back.` sign-in heading within the signed-out auth column on iOS and web. Center the welcome supporting copy with its heading; keep form labels and fields left aligned.

**Implementation meaning:** Keep the auth column centered and preserve the full-width authentication buttons. This is a later founder-approved adjustment to the original prototype's left-aligned welcome heading.

**Agent rule:** Do not restore left alignment for either auth heading to match the older reference screenshot. Keep form labels and entered content left aligned for readability.

## REF-001 — PENDING OWNER DECISION

**Decision:** The referral release period has not been selected. Rewards must remain pending and unclaimable until the deal is complete, the Brand approves the work, and the associated final payment cycle is processor-confirmed; for installment deals, the final approved and cleared cycle is the reference point. Later refunds or chargebacks must reconcile against pending or available rewards. The previously recorded 30-calendar-day value was not approved by the Owner.

**Implementation meaning:** General approval for safe source/Staging work does not choose the release period. Keep referral sharing, accrual, and claims disabled until the Owner selects a duration, controlled acceptance is complete, and the Owner gives a separate release call. This is not legal approval or a Production release.

## INST-001 — LOCKED FOR SOURCE/STAGING

**Decision:** A signed campaign may split its fixed total into installment cycles assigned to deliverables and approval conditions. This is a payment schedule, not a loan or recurring subscription. All cycle amounts must sum exactly to the signed total; cycle obligations and settlement remain tied to their signed deliverables and verified payment events.

**Implementation meaning:** The Owner approved the model for source and safe Staging. This does not authorize checkout, live money movement, wallet release, or Production. Complete Staging migrations and controlled acceptance before any separately approved release.

## DEL-001 — CANCELLATION DURATION UNRESOLVED

**Decision:** The Owner has not selected an account-deletion cancellation duration. Requests remain reversible and unscheduled with no deadline until that decision is recorded.

**Implementation meaning:** The Owner has not approved an account-deletion cancellation duration. The 30-day Staging setting came from an incorrect interpretation and is superseded by correction migration `20261109000100_account_deletion_duration_pending_owner_correction.sql`. Requests must remain reversible and unscheduled until the Owner selects a period. The other privacy/legal/operations gates, Staging deployment/readback, and controlled acceptance remain open. Keep scheduling and destructive execution off until those gates pass and the Owner gives a separate Production release call.

## OPS-001 — LOCKED

**Decision:** At launch, the Founder/Owner is accountable for deletion/export requests and the restricted staff queue; Codex may assist during an active owner-directed session but is not a continuously staffed/on-call operator.

**Implementation meaning:** Keep automated erasure off. The human Owner remains accountable for decisions, monitoring, and escalation.

## OPS-002 — LOCKED

**Decision:** In-app is the first support and notification channel. The Owner monitors support; Codex may assist during active sessions. Outbound email and push remain off until channel consent, provider configuration, and controlled acceptance are complete.

## REL-055 — LOCKED

**Decision:** Keep all Production gates off until acceptance is finished and the Owner gives a separate release call. No live payments, referral rewards, push/email delivery, or destructive deletion before that call.
