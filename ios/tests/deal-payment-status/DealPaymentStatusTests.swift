import Foundation

@main
enum DealPaymentStatusTests {
    private static func verifyWalletPaymentReceipt(dealID: UUID, obligationID: UUID) {
        let original: [String: Any] = [
            "deal_id": dealID.uuidString, "contract_version": 2,
            "amount_minor": 5_000, "currency_code": "USD", "obligation_id": obligationID.uuidString,
            "funding_status": "received", "submission_status": "not_reported", "payment_version": 2,
            "status_at": "2026-12-11T01:00:00Z", "can_create_obligation": false,
        ]
        func decode(_ fields: [String: Any]) -> DealPaymentPreflight {
            let data = try! JSONSerialization.data(withJSONObject: fields)
            return try! JSONDecoder().decode(DealPaymentPreflight.self, from: data)
        }
        let older = decode(original)
        precondition(older.isValid && older.testReceiptStatusTitle == nil)

        var receipt = original
        receipt["test_receipt_verified"] = true
        let received = decode(receipt)
        precondition(received.isValid && received.testReceiptStatusTitle == "Stripe Test payment received")
        receipt["test_adjustment"] = ["state": "adjusted", "amount_minor": 1_000, "occurred_at": "2026-12-11T02:00:00Z"]
        let adjusted = decode(receipt)
        precondition(adjusted.isValid && adjusted.testReceiptStatusTitle == "Stripe Test payment adjusted")
        receipt["test_adjustment"] = ["state": "reversed", "amount_minor": 5_000, "occurred_at": "2026-12-11T02:00:00Z"]
        let reversed = decode(receipt)
        precondition(reversed.isValid && reversed.testReceiptStatusTitle == "Stripe Test payment reversed")

        receipt["funding_status"] = "cleared"
        precondition(!decode(receipt).isValid, "A real cleared obligation cannot be marked as a Test receipt")
        receipt["funding_status"] = "received"
        receipt["test_receipt_verified"] = false
        precondition(!decode(receipt).isValid, "An adjustment requires verified evidence for this obligation")
        receipt["test_receipt_verified"] = true
        receipt["test_adjustment"] = ["state": "reversed", "amount_minor": 1_000, "occurred_at": "2026-12-11T02:00:00Z"]
        precondition(!decode(receipt).isValid, "A full adjustment must match the signed principal")
    }

    static func main() {
        let dealID = UUID()
        let obligationID = UUID()
        let ownerID = UUID()
        let otherOwnerID = UUID()
        verifyVersionBoundCompletion(dealID: dealID)
        verifyScopedCompletionStatus(dealID: dealID)
        verifyExactObligationReceipt(dealID: dealID)
        verifyLiveReversalCycles(dealID: dealID, obligationID: obligationID)
        verifyWalletPaymentReceipt(dealID: dealID, obligationID: obligationID)
        verifyBusinessVerificationHandoff(dealID: dealID, obligationID: obligationID, ownerID: ownerID)
        verifyLiveCheckout(dealID: dealID, obligationID: obligationID, ownerID: ownerID)

        let quoteID = UUID()
        func checkout(
            obligation: UUID? = nil, quote: UUID? = nil,
            intent: String = "pi_reviewed", status: String = "requires_payment_method",
            cosignFee: Int64 = 500, processingFee: Int64 = 400,
            secret: String = "pi_reviewed_secret_qa", key: String = "pk_test_qa"
        ) -> StripeTestPaymentCollectionSession {
            StripeTestPaymentCollectionSession(
                ok: true, mode: "test", obligation_id: obligation ?? obligationID, payment_intent_id: intent,
                quote_id: quote ?? quoteID, status: status, amount_minor: 12_500,
                cosign_fee_minor: cosignFee, stripe_processing_fee_minor: processingFee,
                brand_total_minor: 13_400, fee_schedule_reference: "qa-usd-2026-11",
                currency_code: "USD", client_secret: secret, publishable_key: key
            )
        }
        let reviewed = StripeTestPaymentIntentReceipt(
            ok: true, mode: "test", obligation_id: obligationID, payment_intent_id: "pi_reviewed",
            quote_id: quoteID, status: "requires_payment_method", amount_minor: 12_500,
            cosign_fee_minor: 500, stripe_processing_fee_minor: 400, brand_total_minor: 13_400,
            fee_schedule_reference: "qa-usd-2026-11", currency_code: "USD"
        )
        precondition(reviewed.isValid(obligationID: obligationID, amountMinor: 12_500, currencyCode: "USD"))
        precondition(checkout(status: "requires_action").matchesReviewedQuote(reviewed))
        precondition(!checkout(obligation: UUID()).matchesReviewedQuote(reviewed))
        precondition(!checkout(quote: UUID()).matchesReviewedQuote(reviewed))
        precondition(!checkout(intent: "pi_other").matchesReviewedQuote(reviewed))
        precondition(!checkout(cosignFee: 400, processingFee: 500).matchesReviewedQuote(reviewed),
                     "A shifted fee breakdown must invalidate the review even when the total is unchanged")
        let refreshedCredentials = checkout(secret: "pi_reviewed_secret_other", key: "pk_test_rotated")
        precondition(refreshedCredentials.matchesReviewedQuote(reviewed))
        precondition(refreshedCredentials.isValid(obligationID: obligationID, amountMinor: 12_500, currencyCode: "USD"))
        let nonTestCredentials = checkout(key: "pk_live_qa")
        precondition(nonTestCredentials.matchesReviewedQuote(reviewed))
        precondition(!nonTestCredentials.isValid(obligationID: obligationID, amountMinor: 12_500, currencyCode: "USD"))

        let attempt = StripeTestCheckoutAttempt(dealID: dealID, session: checkout())
        precondition(attempt.isValid)
        precondition(attempt != StripeTestCheckoutAttempt(dealID: UUID(), session: checkout()))
        precondition(attempt != StripeTestCheckoutAttempt(dealID: dealID, session: checkout(quote: UUID())))
        precondition(attempt != StripeTestCheckoutAttempt(dealID: dealID, session: checkout(intent: "pi_other")))
        precondition(attempt == StripeTestCheckoutAttempt(
            dealID: dealID, session: checkout(secret: "pi_reviewed_secret_other")
        ))
        precondition(!StripeTestCheckoutAttempt(
            dealID: dealID, session: checkout(intent: "pi_reviewed_secret_qa")
        ).isValid)
        let savedAttempt = try! JSONEncoder().encode(attempt)
        let savedFields = try! JSONSerialization.jsonObject(with: savedAttempt) as! [String: Any]
        precondition(Set(savedFields.keys) == ["dealID", "obligationID", "quoteID", "paymentIntentID"])
        let reopened = try! JSONDecoder().decode(StripeTestCheckoutAttempt.self, from: savedAttempt)
        precondition(reopened == attempt)
        precondition(StripeTestCheckoutStatus.unverified.message.contains("hasn’t verified"))
        let reversed = try! JSONDecoder().decode(StripeTestCheckoutStatus.self, from: Data("\"reversed\"".utf8))
        precondition(reversed == .reversed)
        precondition(reversed.message.contains("Stripe Test") && reversed.message.contains("fully reversed"))
        precondition(StripeTestCheckoutStatus.closed.message.contains("without a verified"))
        let settled = try! JSONDecoder().decode(StripeTestCheckoutStatus.self, from: Data("\"verified\"".utf8))
        precondition(settled == .verified)
        precondition((try? JSONDecoder().decode(
            StripeTestCheckoutStatus.self, from: Data("\"processing\"".utf8)
        )) == nil)

        let dueDateLabel = DealPaymentDueDatePresentation.paymentDueDateLabel("2026-11-06")
        precondition(dueDateLabel.hasPrefix("Due "))
        let displayedDateFormatter = DateFormatter()
        displayedDateFormatter.calendar = Calendar(identifier: .gregorian)
        displayedDateFormatter.locale = .current
        displayedDateFormatter.timeZone = TimeZone(secondsFromGMT: 0)
        displayedDateFormatter.dateStyle = .medium
        displayedDateFormatter.timeStyle = .none
        let displayedDate = displayedDateFormatter.date(
            from: String(dueDateLabel.dropFirst("Due ".count))
        )
        precondition(displayedDate != nil, "The payment due date remains locally readable.")
        var dueDateCalendar = Calendar(identifier: .gregorian)
        dueDateCalendar.timeZone = TimeZone(secondsFromGMT: 0)!
        precondition(
            dueDateCalendar.component(.year, from: displayedDate!) == 2026
                && dueDateCalendar.component(.month, from: displayedDate!) == 11
                && dueDateCalendar.component(.day, from: displayedDate!) == 6,
            "A UTC date-only payment deadline must not shift to the previous day in Pacific time."
        )

        precondition(DealPaymentAuthContextPolicy.shouldReset(
            previousOwnerID: ownerID, nextOwnerID: otherOwnerID
        ))
        precondition(DealPaymentAuthContextPolicy.shouldReset(
            previousOwnerID: ownerID, nextOwnerID: nil
        ))
        precondition(!DealPaymentAuthContextPolicy.shouldReset(
            previousOwnerID: ownerID, nextOwnerID: ownerID
        ))
        precondition(DealPaymentAuthContextPolicy.acceptsOwner(
            expectedOwnerID: ownerID, currentOwnerID: ownerID
        ))
        precondition(!DealPaymentAuthContextPolicy.acceptsOwner(
            expectedOwnerID: ownerID, currentOwnerID: otherOwnerID
        ))
        precondition(DealPaymentAuthContextPolicy.acceptsRefreshResult(
            expectedOwnerID: ownerID,
            currentOwnerID: ownerID,
            loadedOwnerID: ownerID
        ))
        precondition(!DealPaymentAuthContextPolicy.acceptsRefreshResult(
            expectedOwnerID: ownerID,
            currentOwnerID: otherOwnerID,
            loadedOwnerID: ownerID
        ), "Discard payment refreshes after the live session changes owner")
        precondition(!DealPaymentAuthContextPolicy.acceptsRefreshResult(
            expectedOwnerID: ownerID,
            currentOwnerID: nil,
            loadedOwnerID: ownerID
        ), "Do not apply a payment refresh after sign-out")
        precondition(!DealPaymentAuthContextPolicy.acceptsRefreshResult(
            expectedOwnerID: ownerID,
            currentOwnerID: ownerID,
            loadedOwnerID: otherOwnerID
        ), "Discard payment refreshes after the loaded context changes owner")

        precondition(DealPaymentStatusRefreshPolicy.shouldRefreshAfterStageChange(
            previousStage: .inProgress,
            nextStage: .creatorMarkedComplete
        ), "Refresh payment preflight when the deal stage advances")
        precondition(!DealPaymentStatusRefreshPolicy.shouldRefreshAfterStageChange(
            previousStage: .paymentDue,
            nextStage: .paymentDue
        ), "Do not refresh when the stage value is unchanged")
        precondition(DealPaymentStatusRefreshPolicy.canRefresh(
            isActive: true, isLoading: false, isBusy: false
        ), "A ready payment panel can refresh")
        precondition(!DealPaymentStatusRefreshPolicy.canRefresh(
            isActive: true, isLoading: false, isBusy: true
        ), "A stage change must wait until an idempotent payment action finishes")
        precondition(!DealPaymentStatusRefreshPolicy.canRefresh(
            isActive: false, isLoading: false, isBusy: false
        ), "A stage change while backgrounded must wait for foreground")

        precondition(
            DealPaymentStatusCopy.completionFailureMessage(
                code: "55000",
                message: "deal_completion_deliverables_not_approved"
            ) == "Finish and get approval on every required deliverable below, then retry the saved completion request."
        )
        precondition(
            DealPaymentStatusCopy.completionFailureMessage(
                code: "55000",
                message: "deal_completion_signed_contract_required"
            ) == "The current contract must be signed before completion can be submitted. Refresh the deal after it’s signed."
        )
        precondition(
            DealPaymentStatusCopy.completionFailureMessage(
                code: "40001",
                message: "deal_completion_deliverables_not_approved"
            ) == nil,
            "Only the server's explicit prerequisite rejection should use known-blocker copy"
        )
        precondition(
            DealPaymentStatusCopy.completionFailureMessage(
                code: "55000", message: "some_other_rejection"
            ) == nil,
            "Unknown precondition errors should retain the generic recovery path"
        )

        let creatable = DealPaymentPreflight(
            deal_id: dealID, contract_version: 3, amount_minor: 12_500,
            currency_code: "USD", obligation_id: nil, funding_status: nil,
            submission_status: nil, payment_version: nil,
            status_at: nil,
            can_create_obligation: true, reason_code: nil
        )
        precondition(creatable.isValid)

        let unsupportedTerms = DealPaymentPreflight(
            deal_id: dealID, contract_version: 3, amount_minor: nil,
            currency_code: nil, obligation_id: nil, funding_status: nil,
            submission_status: nil, payment_version: nil,
            status_at: nil,
            can_create_obligation: false, reason_code: "unsupported_contract_payment_terms"
        )
        precondition(unsupportedTerms.isValid)

        let savedObligation = DealPaymentPreflight(
            deal_id: dealID, contract_version: 3, amount_minor: 12_500,
            currency_code: "USD", obligation_id: obligationID,
            funding_status: .notReceived, submission_status: .brandReportedSent,
            payment_version: 2, status_at: "2026-10-17T13:00:00.000Z",
            can_create_obligation: false,
            reason_code: "obligation_exists"
        )
        precondition(savedObligation.isValid)

        let cycleObligationID = UUID()
        let cyclePreflight = DealPaymentPreflight(
            deal_id: dealID, contract_version: 3, amount_minor: 6_250,
            currency_code: "USD", obligation_id: cycleObligationID,
            funding_status: .notReceived, submission_status: .notReported,
            payment_version: 2, status_at: "2026-10-17T13:00:00.000Z",
            can_create_obligation: false, reason_code: "obligation_exists"
        )
        let matchingCycle = paymentCycle(
            dealID: dealID, contractVersion: 3, obligationID: cycleObligationID,
            amountMinor: 6_250, paymentVersion: 2
        )
        precondition(DealPaymentCycleObligationPolicy.matches(
            matchingCycle, preflight: cyclePreflight
        ), "A cycle and preflight must agree on signed version and obligation status")
        precondition(!DealPaymentCycleObligationPolicy.matches(
            paymentCycle(
                dealID: dealID, contractVersion: 2, obligationID: cycleObligationID,
                amountMinor: 6_250, paymentVersion: 2
            ),
            preflight: cyclePreflight
        ), "A previous contract version must not authorize this installment")
        precondition(!DealPaymentCycleObligationPolicy.matches(
            paymentCycle(
                dealID: dealID, contractVersion: 3, obligationID: cycleObligationID,
                amountMinor: 12_500, paymentVersion: 2
            ),
            preflight: cyclePreflight
        ), "A mismatched installment amount must fail closed")
        precondition(!DealPaymentCycleObligationPolicy.matches(
            paymentCycle(
                dealID: dealID, contractVersion: 3, obligationID: cycleObligationID,
                amountMinor: 6_250, paymentVersion: 3
            ),
            preflight: cyclePreflight
        ), "A stale payment status version must fail closed")

        precondition(!DealPaymentCycleObligationPolicy.matches(
            paymentCycle(
                dealID: dealID, contractVersion: 3, obligationID: UUID(),
                amountMinor: 6_250, paymentVersion: 2
            ),
            preflight: cyclePreflight
        ), "Another installment must never populate the current payment receipt")

        let secondCycle = paymentCycle(
            dealID: dealID, contractVersion: 3, obligationID: UUID(),
            amountMinor: 6_250, paymentVersion: 1, sequence: 2
        )
        let verifiedCycleTitles = [1: ["Video draft"], 2: ["Final edit"]]
        verifyProjectedWork(first: matchingCycle, second: secondCycle, expected: verifiedCycleTitles)
        let reviewedInstallment = StripeTestPaymentSheetContext(
            dealID: dealID, session: .init(ownerID: ownerID, sessionID: UUID()), generation: 1,
            obligationID: cycleObligationID, cycle: matchingCycle, workTitles: ["Video draft"]
        )
        let originalSchedule = StripeTestInstallmentFixture(
            paymentCycles: [matchingCycle, secondCycle], paymentCycleAssignmentTitles: verifiedCycleTitles
        )
        precondition(originalSchedule.matchesStripeTestInstallment(reviewedInstallment, preflight: cyclePreflight))
        let changedWork = StripeTestInstallmentFixture(
            paymentCycles: [matchingCycle, secondCycle], paymentCycleAssignmentTitles: [1: ["New work"], 2: ["Final edit"]]
        )
        precondition(!changedWork.matchesStripeTestInstallment(reviewedInstallment, preflight: cyclePreflight))
        let movedInstallment = paymentCycle(
            dealID: dealID, contractVersion: 3, obligationID: cycleObligationID,
            amountMinor: 6_250, paymentVersion: 2, sequence: 2
        )
        precondition(DealPaymentCycleObligationPolicy.matches(movedInstallment, preflight: cyclePreflight))
        precondition(!StripeTestInstallmentFixture(
            paymentCycles: [movedInstallment], paymentCycleAssignmentTitles: verifiedCycleTitles
        ).matchesStripeTestInstallment(reviewedInstallment, preflight: cyclePreflight),
                     "Matching obligation and price must not authorize a moved installment")
        precondition(DealPaymentCycleCheckoutVerificationPolicy.hasVerifiedAssignments(
            for: matchingCycle,
            cycles: [matchingCycle, secondCycle],
            titlesBySequence: verifiedCycleTitles
        ), "Every installment must have a signed-term deliverable mapping before checkout is eligible")
        precondition(!DealPaymentCycleCheckoutVerificationPolicy.hasVerifiedAssignments(
            for: matchingCycle,
            cycles: [matchingCycle, secondCycle],
            titlesBySequence: [1: ["Video draft"]]
        ), "A partial installment-to-deliverable read must keep checkout closed")
        precondition(!DealPaymentCycleCheckoutVerificationPolicy.hasVerifiedAssignments(
            for: matchingCycle,
            cycles: [matchingCycle, secondCycle],
            titlesBySequence: [1: [], 2: ["Final edit"]]
        ), "An installment without verified deliverable titles must keep checkout closed")
        precondition(!DealPaymentCycleCheckoutVerificationPolicy.hasVerifiedAssignments(
            for: matchingCycle,
            cycles: [matchingCycle, secondCycle],
            titlesBySequence: [1: ["Video draft"], 3: ["Unrelated deliverable"]]
        ), "Assignment verification must cover the exact schedule sequence set")
        let flatFeeCycle = paymentCycle(
            dealID: dealID, contractVersion: 3, obligationID: UUID(),
            amountMinor: 12_500, paymentVersion: 1, sequence: 1, installmentCount: 1
        )
        precondition(DealPaymentCycleCheckoutVerificationPolicy.hasVerifiedAssignments(
            for: flatFeeCycle, cycles: [flatFeeCycle], titlesBySequence: [:]
        ), "A single on-completion obligation does not require installment assignment lookup")

        precondition(DealPaymentTimestamp.date(from: "2026-10-17T13:00:00.000Z") != nil)
        precondition(DealPaymentTimestamp.date(from: "not-a-time") == nil)
        let paymentHistoryEvent = DealPaymentHistoryEvent(
            event_id: 41,
            deal_id: dealID,
            event_type: .fundsCleared,
            occurred_at: "2026-10-17T13:04:05.000Z",
            recorded_at: "2026-10-17T13:04:06.000Z",
            has_more: true
        )
        precondition(paymentHistoryEvent.isValid(for: dealID))
        precondition(paymentHistoryEvent.id == 41)
        precondition(paymentHistoryEvent.event_type.title == "Provider confirmed funds cleared")
        precondition(!paymentHistoryEvent.isValid(for: UUID()))
        let refundEvent = try! JSONDecoder().decode(
            DealPaymentHistoryEventType.self,
            from: Data("\"funding_refund_recorded\"".utf8)
        )
        precondition(refundEvent.title == "Provider confirmed a Brand refund")
        let chargebackEvent = try! JSONDecoder().decode(
            DealPaymentHistoryEventType.self,
            from: Data("\"funding_chargeback_recorded\"".utf8)
        )
        precondition(chargebackEvent.title == "Provider confirmed a lost chargeback")
        precondition(DealPaymentStatusCopy.statusUpdate("2026-10-17T13:00:00.000Z")?.hasPrefix("Updated ") == true)
        precondition(DealPaymentStatusCopy.statusUpdate(nil) == nil)
        precondition(DealPaymentStatusCopy.statusUpdate("not-a-time") == nil)

        precondition(DealPaymentCurrencyPresentation.fractionDigits(currencyCode: "USD") == 2)
        precondition(DealPaymentCurrencyPresentation.fractionDigits(currencyCode: "JPY") == 0)
        precondition(DealPaymentCurrencyPresentation.fractionDigits(currencyCode: "KWD") == 3)
        precondition(DealPaymentCurrencyPresentation.fractionDigits(currencyCode: "usd") == nil)
        precondition(
            DealPaymentCurrencyPresentation.amount(12_345, currencyCode: "USD").contains("USD"),
            "A formatted payment amount must identify its currency code, not only its symbol."
        )
        precondition(
            DealPaymentCurrencyPresentation.amount(12_345, currencyCode: "JPY").contains("JPY"),
            "A zero-decimal currency must retain its code and scale."
        )
        precondition(
            DealPaymentCurrencyPresentation.amount(12_345, currencyCode: "KWD").contains("KWD"),
            "A three-decimal currency must retain its code and scale."
        )

        let creatorProgress = DealPaymentStatusCopy.phase(
            role: .creator, stage: .inProgress, details: creatable
        )
        precondition(creatorProgress.title == "Work in progress")
        precondition(creatorProgress.detail.contains("Approved installments"))

        let creatorWaitingForApproval = DealPaymentStatusCopy.phase(
            role: .creator, stage: .creatorMarkedComplete, details: unsupportedTerms
        )
        precondition(creatorWaitingForApproval.title == "Awaiting Brand approval")

        let brandReviewingCompletion = DealPaymentStatusCopy.phase(
            role: .brand, stage: .creatorMarkedComplete, details: unsupportedTerms
        )
        precondition(brandReviewingCompletion.title == "Completion submitted")
        precondition(brandReviewingCompletion.detail.contains("Approval"))

        let brandPaymentDue = DealPaymentStatusCopy.phase(
            role: .brand, stage: .paymentDue, details: creatable
        )
        precondition(brandPaymentDue.title == "Payment due")
        precondition(brandPaymentDue.detail.contains("Record the signed contract obligation"))

        let creatorPaymentDue = DealPaymentStatusCopy.phase(
            role: .creator, stage: .paymentDue, details: savedObligation
        )
        precondition(creatorPaymentDue.title == "Payment due")
        precondition(creatorPaymentDue.detail.contains("obligation is recorded"))
        let brandPaymentDueWithObligation = DealPaymentStatusCopy.phase(
            role: .brand, stage: .paymentDue, details: savedObligation
        )
        precondition(brandPaymentDueWithObligation.detail ==
                     "The signed contract obligation is recorded. Cosign checkout isn’t available yet; don’t arrange payment outside Cosign.")
        let brandStagingCheckoutAvailable = DealPaymentStatusCopy.phase(
            role: .brand, stage: .paymentDue, details: savedObligation,
            stagingCheckoutAvailable: true
        )
        precondition(brandStagingCheckoutAvailable.detail ==
                     "The signed obligation is ready for Staging test checkout. Use a Stripe test card; no live funds move.")
        let creatorStagingCheckoutAvailable = DealPaymentStatusCopy.phase(
            role: .creator, stage: .paymentDue, details: savedObligation,
            stagingCheckoutAvailable: true
        )
        precondition(creatorStagingCheckoutAvailable.detail ==
                     "The signed obligation is ready for the Brand’s Staging test checkout. No live funds move.")
        precondition(
            DealPaymentStatusCopy.submissionDetail(
                .notReported, role: .creator, stagingCheckoutAvailable: true
            ) == "No payment receipt is confirmed. The Brand can use Staging test checkout for this signed obligation; no live funds move."
        )

        let disputeWithObligation = DealPaymentStatusCopy.phase(
            role: .creator, stage: .brandDispute, details: savedObligation
        )
        precondition(disputeWithObligation.title == "Deal under review")
        precondition(disputeWithObligation.detail.contains("Payment actions are paused"))
        precondition(disputeWithObligation.detail.contains("Receipt status remains visible"))

        let disputeWithoutObligation = DealPaymentStatusCopy.phase(
            role: .brand, stage: .brandDispute, details: creatable
        )
        precondition(disputeWithoutObligation.title == "Deal under review")
        precondition(disputeWithoutObligation.detail.contains("Cosign doesn’t move or hold funds"))

        precondition(
            CreatorDealsPaymentPresentation.message(
                stage: .creatorMarkedComplete, payment: nil, isLoading: false, failed: false
            ) == "Awaiting Brand review."
        )
        let approvedObligation = CreatorDealsPaymentPresentation.message(
            stage: .approved, payment: creatable, isLoading: false, failed: false
        )
        precondition(approvedObligation == "Waiting for the Brand to record the signed payment obligation.")

        let creatorReportedSent = CreatorDealsPaymentPresentation.message(
            stage: .paymentDue, payment: savedObligation, isLoading: false, failed: false
        )
        precondition(creatorReportedSent == "Historical Brand transfer report; provider hasn’t confirmed receipt.")

        let cancelledReportPreflight = DealPaymentPreflight(
            deal_id: dealID, contract_version: 3, amount_minor: 12_500,
            currency_code: "USD", obligation_id: obligationID,
            funding_status: .notReceived, submission_status: .brandReportedCancelled,
            payment_version: 3, status_at: nil, can_create_obligation: false,
            reason_code: "obligation_exists"
        )
        let creatorWithdrewReport = CreatorDealsPaymentPresentation.message(
            stage: .paymentDue, payment: cancelledReportPreflight, isLoading: false, failed: false
        )
        precondition(creatorWithdrewReport == "Historical transfer report withdrawn; receipt remains unconfirmed.")
        precondition(
            DealPaymentStatusCopy.submissionDetail(.brandReportedCancelled, role: .brand)
                == "Historical transfer report withdrawn. No Cosign payment receipt is verified."
        )
        precondition(
            DealPaymentStatusCopy.submissionDetail(.brandReportedCancelled, role: .creator)
                == "Historical transfer report withdrawn. No Cosign payment receipt is verified."
        )
        precondition(
            DealPaymentStatusCopy.paymentUnavailableMessage(
                code: "55000", message: "cosign_payment_processing_not_live"
            ) == "Cosign payments aren’t available yet. No payment was recorded; don’t arrange payment outside Cosign."
        )
        precondition(DealPaymentStatusCopy.paymentUnavailableMessage(
            code: "55000", message: "another_payment_error"
        ) == nil)

        let noReceiptPreflight = DealPaymentPreflight(
            deal_id: dealID, contract_version: 3, amount_minor: 12_500,
            currency_code: "USD", obligation_id: obligationID,
            funding_status: .notReceived, submission_status: .notReported,
            payment_version: 2, status_at: nil, can_create_obligation: false,
            reason_code: "obligation_exists"
        )
        precondition(
            CreatorDealsPaymentPresentation.message(
                stage: .paymentInProgress, payment: noReceiptPreflight, isLoading: false, failed: false
            ) == "See the deal’s Payment section for status and available checkout. Keep payment in Cosign."
        )

        let receivedPreflight = paymentPreflight(
            dealID: dealID, obligationID: obligationID,
            funding: .received, submission: .brandReportedSent
        )
        precondition(
            CreatorDealsPaymentPresentation.message(
                stage: .paymentInProgress, payment: receivedPreflight, isLoading: false, failed: false
            ) == "Payment received; awaiting clearance."
        )
        let clearedPreflight = paymentPreflight(
            dealID: dealID, obligationID: obligationID,
            funding: .cleared, submission: .brandReportedSent
        )
        precondition(
            CreatorDealsPaymentPresentation.message(
                stage: .paymentInProgress, payment: clearedPreflight, isLoading: false, failed: false
            ) == "Payment cleared."
        )
        let returnedPreflight = paymentPreflight(
            dealID: dealID, obligationID: obligationID,
            funding: .returned, submission: .brandReportedCancelled
        )
        precondition(
            CreatorDealsPaymentPresentation.message(
                stage: .completed, payment: returnedPreflight, isLoading: false, failed: false
            ) == "Payment returned to the Brand."
        )

        let disputeSummary = CreatorDealsPaymentPresentation.message(
            stage: .brandDispute, payment: savedObligation, isLoading: false, failed: false
        )
        precondition(disputeSummary?.contains("Historical Brand transfer report") == true)
        precondition(disputeSummary?.contains("Payment actions are paused") == true)
        precondition(
            CreatorDealsPaymentPresentation.message(
                stage: .paymentDue, payment: nil, isLoading: true, failed: false
            ) == "Checking payment status…"
        )
        precondition(
            CreatorDealsPaymentPresentation.message(
                stage: .paymentDue, payment: nil, isLoading: false, failed: true
            ) == "Payment status unavailable."
        )

        let brandActionRequired = DealPaymentPreflight(
            deal_id: dealID, contract_version: 3, amount_minor: 12_500,
            currency_code: "USD", obligation_id: nil, funding_status: nil,
            submission_status: nil, payment_version: nil,
            status_at: nil,
            can_create_obligation: false, reason_code: "brand_action_required"
        )
        precondition(brandActionRequired.isValid)
        let creatorWaitingForBrandPaymentAction = DealPaymentStatusCopy.phase(
            role: .creator, stage: .paymentDue, details: brandActionRequired
        )
        precondition(creatorWaitingForBrandPaymentAction.detail.contains("Brand needs to record"))

        let completedWithUnconfirmedReceipt = DealPaymentStatusCopy.phase(
            role: .creator, stage: .completed, details: savedObligation
        )
        precondition(completedWithUnconfirmedReceipt.title == "Deal completed")
        precondition(completedWithUnconfirmedReceipt.detail == "Final payment receipt details appear below.")

        let unsupportedPaymentSchedule = DealPaymentStatusCopy.phase(
            role: .brand, stage: .approved, details: unsupportedTerms
        )
        precondition(unsupportedPaymentSchedule.title == "Completion approved")
        precondition(unsupportedPaymentSchedule.detail.contains("checkout doesn’t support"))

        let invalidObligation = DealPaymentPreflight(
            deal_id: dealID, contract_version: 3, amount_minor: 12_500,
            currency_code: "USD", obligation_id: obligationID,
            funding_status: .notReceived, submission_status: .brandReportedSent,
            payment_version: 2, status_at: nil, can_create_obligation: true,
            reason_code: "obligation_exists"
        )
        precondition(!invalidObligation.isValid)

        let retriedReportAfterProviderUpdate = BrandPaymentSubmissionResult(
            obligation_id: obligationID, deal_id: dealID, funding_status: .cleared,
            submission_status: .brandReportedSent, payment_version: 4,
            brand_submitted_at: "2026-10-17T13:00:00.000Z"
        )
        precondition(retriedReportAfterProviderUpdate.isValid)

        let cancelledReport = BrandPaymentSubmissionCancellationResult(
            obligation_id: obligationID, deal_id: dealID, funding_status: .notReceived,
            submission_status: .brandReportedCancelled, payment_version: 3,
            brand_submission_cancelled_at: "2026-10-17T13:05:00Z"
        )
        precondition(cancelledReport.isValid)

        let invalidReportTimestamp = BrandPaymentSubmissionResult(
            obligation_id: obligationID, deal_id: dealID, funding_status: .notReceived,
            submission_status: .brandReportedSent, payment_version: 2,
            brand_submitted_at: "not-a-time"
        )
        precondition(!invalidReportTimestamp.isValid)

        print("Deal payment status model tests passed.")
    }

    private static func verifyVersionBoundCompletion(dealID: UUID) {
        let requestID = UUID()
        let replacementRequestID = UUID()
        let otherDealID = UUID()
        let obligationID = UUID()
        let contractVersion = 7

        precondition(DealCompletionOperation.markComplete.rawValue == "mark_complete")
        precondition(DealCompletionOperation.approveCompletion.rawValue == "approve_completion")
        precondition(DealCompletionOperation.markComplete.expectedStage == .inProgress)
        precondition(DealCompletionOperation.approveCompletion.expectedStage == .creatorMarkedComplete)

        let creatorResult = completionResult(
            requestID: requestID,
            operation: .markComplete,
            dealID: dealID,
            resultingStage: .creatorMarkedComplete,
            currentStage: .creatorMarkedComplete,
            contractVersion: contractVersion
        )
        precondition(creatorResult.matches(
            dealID: dealID, operation: .markComplete,
            contractVersion: contractVersion, requestID: requestID
        ), "Creator completion requires the exact saved request, deal, operation, version, and resulting stage.")
        precondition(!creatorResult.matches(
            dealID: dealID, operation: .markComplete,
            contractVersion: contractVersion + 1, requestID: requestID
        ), "A contract version change cannot inherit completion approval.")
        precondition(!creatorResult.matches(
            dealID: dealID, operation: .markComplete,
            contractVersion: contractVersion, requestID: replacementRequestID
        ), "A receipt for another request cannot confirm this completion attempt.")
        precondition(!creatorResult.matches(
            dealID: otherDealID, operation: .markComplete,
            contractVersion: contractVersion, requestID: requestID
        ), "A receipt for another deal cannot confirm this completion attempt.")
        precondition(!creatorResult.matches(
            dealID: dealID, operation: .approveCompletion,
            contractVersion: contractVersion, requestID: requestID
        ), "The saved operation must match the requested completion action.")

        let brandSupportedResult = completionResult(
            requestID: requestID,
            operation: .approveCompletion,
            dealID: dealID,
            resultingStage: .paymentDue,
            currentStage: .paymentDue,
            contractVersion: contractVersion,
            obligationID: obligationID
        )
        precondition(brandSupportedResult.matches(
            dealID: dealID, operation: .approveCompletion,
            contractVersion: contractVersion, requestID: requestID
        ), "Supported Brand approval requires the resulting payment-due stage and exact obligation.")

        let brandUnsupportedResult = completionResult(
            requestID: requestID,
            operation: .approveCompletion,
            dealID: dealID,
            resultingStage: .approved,
            currentStage: .approved,
            contractVersion: contractVersion,
            paymentBlocker: "unsupported_contract_payment_terms"
        )
        precondition(brandUnsupportedResult.matches(
            dealID: dealID, operation: .approveCompletion,
            contractVersion: contractVersion, requestID: requestID
        ), "Unsupported signed payment terms may acknowledge approval without creating an obligation.")

        let mismatchedShapes = [
            completionResult(
                requestID: requestID, operation: .markComplete, dealID: dealID,
                resultingStage: .inProgress, currentStage: .creatorMarkedComplete,
                contractVersion: contractVersion
            ),
            completionResult(
                requestID: requestID, operation: .markComplete, dealID: dealID,
                resultingStage: .creatorMarkedComplete, currentStage: .creatorMarkedComplete,
                contractVersion: contractVersion, obligationID: obligationID
            ),
            completionResult(
                requestID: requestID, operation: .markComplete, dealID: dealID,
                resultingStage: .creatorMarkedComplete, currentStage: .creatorMarkedComplete,
                contractVersion: contractVersion, paymentBlocker: "unexpected"
            ),
            completionResult(
                requestID: requestID, operation: .approveCompletion, dealID: dealID,
                resultingStage: .paymentDue, currentStage: .paymentDue,
                contractVersion: contractVersion
            ),
            completionResult(
                requestID: requestID, operation: .approveCompletion, dealID: dealID,
                resultingStage: .approved, currentStage: .approved,
                contractVersion: contractVersion, obligationID: obligationID,
                paymentBlocker: "unsupported_contract_payment_terms"
            ),
            completionResult(
                requestID: requestID, operation: .approveCompletion, dealID: dealID,
                resultingStage: .approved, currentStage: .approved,
                contractVersion: contractVersion, paymentBlocker: "other_blocker"
            ),
            completionResult(
                requestID: requestID, operation: .approveCompletion, dealID: dealID,
                resultingStage: .completed, currentStage: .completed,
                contractVersion: contractVersion
            ),
            completionResult(
                requestID: requestID, operation: .approveCompletion, dealID: dealID,
                resultingStage: .paymentDue, currentStage: .paymentDue,
                contractVersion: 0, obligationID: obligationID
            ),
        ]
        precondition(mismatchedShapes.allSatisfy {
            !$0.matches(
                dealID: dealID, operation: $0.operation ?? .markComplete,
                contractVersion: contractVersion, requestID: requestID
            )
        }, "A current stage alone or an incomplete payment result cannot confirm completion.")

        let missingModernIdentity = completionResult(
            requestID: nil,
            operation: nil,
            dealID: dealID,
            resultingStage: .creatorMarkedComplete,
            currentStage: .creatorMarkedComplete,
            contractVersion: contractVersion
        )
        precondition(missingModernIdentity.matches(
            dealID: dealID, operation: .markComplete
        ), "Older result payloads remain decodable for the explicit legacy path.")
        precondition(!missingModernIdentity.matches(
            dealID: dealID, operation: .markComplete,
            contractVersion: contractVersion, requestID: requestID
        ), "Legacy-shaped results cannot satisfy the version-bound request contract.")

        let encodedParameters = try! JSONEncoder().encode(DealCompletionRequestParameters(
            p_deal_id: dealID,
            p_operation: .approveCompletion,
            p_request_id: requestID,
            p_expected_contract_version: contractVersion
        ))
        let parameters = try! JSONSerialization.jsonObject(with: encodedParameters) as! [String: Any]
        precondition(Set(parameters.keys) == [
            "p_deal_id", "p_operation", "p_request_id", "p_expected_contract_version"
        ])
        precondition(UUID(uuidString: parameters["p_deal_id"] as! String) == dealID)
        precondition(parameters["p_operation"] as? String == "approve_completion")
        precondition(UUID(uuidString: parameters["p_request_id"] as! String) == requestID)
        precondition(parameters["p_expected_contract_version"] as? Int == contractVersion)

        let versionedAttempt = DealPaymentActionAttempt(
            dealID: dealID,
            action: .markComplete,
            expectedVersion: contractVersion,
            requestID: requestID,
            completionContractVersion: contractVersion
        )
        precondition(versionedAttempt.isValid)
        let encodedAttempt = try! JSONEncoder().encode(versionedAttempt)
        let encodedAttemptFields = try! JSONSerialization.jsonObject(with: encodedAttempt) as! [String: Any]
        precondition(Set(encodedAttemptFields.keys) == [
            "dealID", "action", "expectedVersion", "requestID", "completionContractVersion"
        ])
        precondition(encodedAttemptFields["completionContractVersion"] as? Int == contractVersion)
        precondition(encodedAttemptFields["expectedVersion"] as? Int == contractVersion)
        precondition(encodedAttemptFields["action"] as? String == "markComplete")
        precondition(!encodedAttemptFields.keys.contains("ownerID"),
                     "The device attempt stores no owner data; Keychain scoping supplies owner isolation.")
        let reopenedAttempt = try! JSONDecoder().decode(DealPaymentActionAttempt.self, from: encodedAttempt)
        precondition(reopenedAttempt == versionedAttempt)

        let legacyAttemptJSON = """
        {"dealID":"\(dealID.uuidString)","action":"markComplete","expectedVersion":1,"requestID":"\(requestID.uuidString)"}
        """
        let legacyAttempt = try! JSONDecoder().decode(
            DealPaymentActionAttempt.self, from: Data(legacyAttemptJSON.utf8)
        )
        precondition(legacyAttempt.completionContractVersion == nil && legacyAttempt.isValid,
                     "Existing saved completion attempts remain identifiable as explicitly legacy.")
        precondition(legacyAttempt.expectedVersion == 1 && legacyAttempt.dealID == dealID)
        precondition(!DealPaymentActionAttempt(
            dealID: dealID, action: .markComplete, expectedVersion: contractVersion,
            requestID: requestID, completionContractVersion: contractVersion - 1
        ).isValid, "A saved completion version cannot disagree with its expected version.")
        precondition(!DealPaymentActionAttempt(
            dealID: dealID, action: .createObligation, expectedVersion: contractVersion,
            requestID: requestID, completionContractVersion: contractVersion
        ).isValid, "Only completion operations may carry a completion contract version.")
    }

    private static func verifyScopedCompletionStatus(dealID: UUID) {
        let workspaceID = UUID()
        let brand = DealCompletionStatus(
            deal_id: dealID, workspace_id: workspaceID, deal_stage: .creatorMarkedComplete,
            contract_version: 2, deliverables_approved: true, can_submit: true
        )
        precondition(brand.matches(dealID: dealID, workspaceID: workspaceID))
        precondition(brand.operation == .approveCompletion)
        precondition(!brand.matches(dealID: dealID, workspaceID: nil))
        precondition(!brand.matches(dealID: dealID, workspaceID: UUID()))
        precondition(!brand.matches(dealID: UUID(), workspaceID: workspaceID))
        let malformed = DealCompletionStatus(
            deal_id: dealID, workspace_id: workspaceID, deal_stage: .inProgress,
            contract_version: 2, deliverables_approved: true, can_submit: true
        )
        precondition(!malformed.matches(dealID: dealID, workspaceID: workspaceID))
        let unsupported = DealCompletionStatus(
            deal_id: dealID, workspace_id: nil, deal_stage: .inProgress,
            contract_version: nil, deliverables_approved: false, can_submit: true
        )
        precondition(!unsupported.matches(dealID: dealID, workspaceID: nil))
        let unsigned = DealCompletionStatus(
            deal_id: dealID, workspace_id: nil, deal_stage: .contractPending,
            contract_version: nil, deliverables_approved: false, can_submit: false
        )
        precondition(unsigned.operation == .markComplete && unsigned.matches(dealID: dealID, workspaceID: nil))
    }

    private static func verifyExactObligationReceipt(dealID: UUID) {
        let requestID = UUID()
        let obligationID = UUID()
        let contractVersion = 9
        let otherDealID = UUID()
        let otherRequestID = UUID()

        let payload: [String: Any] = [
            "request_id": requestID.uuidString,
            "obligation_id": obligationID.uuidString,
            "deal_id": dealID.uuidString,
            "contract_version": contractVersion,
        ]
        let json = try! JSONSerialization.data(withJSONObject: payload)
        let receipt = try! JSONDecoder().decode(DealObligationReceipt.self, from: json)
        precondition(receipt.obligation_id == obligationID)
        precondition(receipt.matches(
            dealID: dealID, contractVersion: contractVersion, requestID: requestID
        ), "Only the saved request for this deal and signed contract version is a successful receipt.")
        precondition(!receipt.matches(
            dealID: otherDealID, contractVersion: contractVersion, requestID: requestID
        ), "A receipt for another deal must not confirm the saved attempt.")
        precondition(!receipt.matches(
            dealID: dealID, contractVersion: contractVersion + 1, requestID: requestID
        ), "A receipt for another contract version must not confirm the saved attempt.")
        precondition(!receipt.matches(
            dealID: dealID, contractVersion: contractVersion, requestID: otherRequestID
        ), "A receipt for another request key must not confirm the saved attempt.")
        precondition(!receipt.matches(
            dealID: dealID, contractVersion: 0, requestID: requestID
        ), "An invalid signed contract version cannot prove success.")

        var incomplete = payload
        incomplete.removeValue(forKey: "obligation_id")
        let incompleteJSON = try! JSONSerialization.data(withJSONObject: incomplete)
        precondition((try? JSONDecoder().decode(DealObligationReceipt.self, from: incompleteJSON)) == nil,
                     "A receipt without its recorded obligation identity is malformed.")
    }

    private static func completionResult(
        requestID: UUID?,
        operation: DealCompletionOperation?,
        dealID: UUID,
        resultingStage: CosignDealStage,
        currentStage: CosignDealStage,
        contractVersion: Int,
        obligationID: UUID? = nil,
        paymentBlocker: String? = nil
    ) -> DealCompletionResult {
        let requestValue: Any = requestID.map { $0.uuidString as Any } ?? NSNull()
        let operationValue: Any = operation.map { $0.rawValue as Any } ?? NSNull()
        let obligationValue: Any = obligationID.map { $0.uuidString as Any } ?? NSNull()
        let blockerValue: Any = paymentBlocker.map { $0 as Any } ?? NSNull()
        let payload: [String: Any] = [
            "request_id": requestValue,
            "operation": operationValue,
            "deal_id": dealID.uuidString,
            "resulting_stage": resultingStage.rawValue,
            "current_stage": currentStage.rawValue,
            "contract_version": contractVersion,
            "obligation_id": obligationValue,
            "payment_blocker": blockerValue,
        ]
        let data = try! JSONSerialization.data(withJSONObject: payload)
        return try! JSONDecoder().decode(DealCompletionResult.self, from: data)
    }

    private static func verifyBusinessVerificationHandoff(dealID: UUID, obligationID: UUID, ownerID: UUID) {
        let scope = BrandBillingScope(workspaceID: UUID(), ownerID: ownerID)
        let handoff = BrandPaymentVerificationHandoff(
            scope: scope, dealID: dealID, obligationID: obligationID, paymentVersion: 2, generation: 7
        )
        precondition(handoff.matches(paymentPreflight(
            dealID: dealID, obligationID: obligationID, funding: .notReceived, submission: .notReported
        )))
        for unrelated in [
            paymentPreflight(dealID: UUID(), obligationID: obligationID, funding: .notReceived, submission: .notReported),
            paymentPreflight(dealID: dealID, obligationID: UUID(), funding: .notReceived, submission: .notReported),
            paymentPreflight(dealID: dealID, obligationID: obligationID, funding: .notReceived, submission: .notReported, paymentVersion: 3),
            paymentPreflight(dealID: dealID, obligationID: obligationID, funding: .received, submission: .notReported),
            paymentPreflight(dealID: dealID, obligationID: obligationID, funding: .notReceived, submission: .brandReportedSent),
            paymentPreflight(dealID: dealID, obligationID: obligationID, funding: .notReceived, submission: .brandReportedCancelled),
        ] {
            precondition(!handoff.matches(unrelated), "Verification must not open from a substituted or already reported obligation.")
        }
        for otherScope in [BrandBillingScope(workspaceID: UUID(), ownerID: ownerID),
                           BrandBillingScope(workspaceID: scope.workspaceID, ownerID: UUID())] {
            precondition(handoff != BrandPaymentVerificationHandoff(
                scope: otherScope, dealID: dealID, obligationID: obligationID, paymentVersion: 2, generation: 7
            ))
        }
        precondition(handoff != BrandPaymentVerificationHandoff(
            scope: scope, dealID: dealID, obligationID: obligationID, paymentVersion: 2, generation: 8
        ), "Reloaded activity from a newer route generation invalidates the previous sheet.")
        print("Business verification handoff matches only the exact current unpaid Brand obligation.")
    }

    private static func paymentPreflight(
        dealID: UUID,
        obligationID: UUID,
        funding: DealPaymentFundingStatus,
        submission: DealPaymentSubmissionStatus,
        paymentVersion: Int = 2
    ) -> DealPaymentPreflight {
        DealPaymentPreflight(
            deal_id: dealID, contract_version: 3, amount_minor: 12_500,
            currency_code: "USD", obligation_id: obligationID,
            funding_status: funding, submission_status: submission,
            payment_version: paymentVersion, status_at: nil, can_create_obligation: false,
            reason_code: funding == .notReceived ? "obligation_exists" : nil
        )
    }

    private static func verifyProjectedWork(
        first: DealPaymentCycle, second: DealPaymentCycle, expected: [Int: [String]]
    ) {
        func work(
            _ cycle: DealPaymentCycle, titles: [String],
            dealID: UUID? = nil, version: Int? = nil, dueOn: String? = nil,
            amount: Int64? = nil, currency: String? = nil
        ) -> DealPaymentCycleWork {
            .init(deal_id: dealID ?? cycle.deal_id, contract_version: version ?? cycle.contract_version,
                  installment_sequence: cycle.installment_sequence, amount_minor: amount ?? cycle.amount_minor,
                  currency_code: currency ?? cycle.currency_code, due_on: dueOn ?? cycle.due_on ?? "",
                  work_titles: titles)
        }
        let cycles = [first, second]
        let early = work(first, titles: ["Video draft"])
        let late = work(second, titles: ["Final edit"])
        precondition(DealPaymentCycleWork.titlesBySequence([late, early], matching: cycles) == expected)
        precondition(DealPaymentCycleWork.titlesBySequence([early], matching: cycles) == nil)
        for invalid in [
            early,
            work(second, titles: ["Final edit"], dealID: UUID()),
            work(second, titles: ["Final edit"], version: second.contract_version + 1),
            work(second, titles: ["Final edit"], dueOn: first.due_on),
            work(second, titles: ["Final edit"], amount: second.amount_minor + 1),
            work(second, titles: ["Final edit"], currency: "CAD"),
            work(second, titles: ["Final edit", "Unassigned work"]),
            work(second, titles: ["  "]),
        ] {
            precondition(DealPaymentCycleWork.titlesBySequence([early, invalid], matching: cycles) == nil,
                         "Partial, substituted or malformed work cannot verify the checkout schedule")
        }
    }

    private static func verifyLiveReversalCycles(dealID: UUID, obligationID: UUID) {
        func cycle(
            state: String, funding: String, reversal: String? = nil, testReceipt: Bool = false
        ) -> DealPaymentCycle {
            var fields: [String: Any] = [
                "deal_id": dealID.uuidString, "contract_version": 2,
                "installment_sequence": 1, "installment_count": 1, "payment_schedule": "on_completion",
                "amount_minor": 5_000, "currency_code": "USD", "contract_total_amount_minor": 5_000,
                "obligation_id": obligationID.uuidString, "funding_status": funding,
                "submission_status": "not_reported", "payment_version": 3,
                "deliverable_count": 1, "approved_deliverable_count": 1,
                "cycle_state": state, "test_receipt_verified": testReceipt,
            ]
            if let reversal { fields["live_reversal_state"] = reversal }
            let data = try! JSONSerialization.data(withJSONObject: fields)
            return try! JSONDecoder().decode(DealPaymentCycle.self, from: data)
        }

        let paid = cycle(state: "paid", funding: "cleared")
        precondition(paid.isValid && paid.showsPaidStatus && paid.statusTitle == "Paid")
        let held = cycle(state: "processing", funding: "received", reversal: "held_for_reconciliation")
        precondition(held.isValid && !held.showsPaidStatus && held.statusTitle == "Payment adjustment pending")
        let adjusted = cycle(state: "paid", funding: "cleared", reversal: "adjusted")
        precondition(adjusted.isValid && !adjusted.showsPaidStatus && adjusted.statusTitle == "Payment adjusted")
        precondition(adjusted != paid, "A reversal must refresh a cycle even when its funding version stays the same")
        for reversed in [
            cycle(state: "returned", funding: "returned", reversal: "reversed"),
            cycle(state: "paid", funding: "cleared", reversal: "reversed"),
        ] {
            precondition(reversed.isValid && !reversed.showsPaidStatus && reversed.statusTitle == "Payment reversed")
        }
        precondition(!cycle(state: "paid", funding: "cleared", reversal: "held_for_reconciliation").isValid)
        precondition(!cycle(state: "processing", funding: "received", reversal: "adjusted").isValid)
        precondition(!cycle(
            state: "processing", funding: "received", reversal: "held_for_reconciliation", testReceipt: true
        ).isValid)
    }

    private static func verifyLiveCheckout(dealID: UUID, obligationID: UUID, ownerID: UUID) {
        let quoteID = UUID()
        let preflight = DealPaymentPreflight(
            deal_id: dealID, contract_version: 2, amount_minor: 6_250, currency_code: "USD", obligation_id: obligationID,
            funding_status: .notReceived, submission_status: .notReported, payment_version: 3, status_at: nil,
            can_create_obligation: false, reason_code: "obligation_exists"
        )
        let cycle = paymentCycle(dealID: dealID, contractVersion: 2, obligationID: obligationID,
                                 amountMinor: 6_250, paymentVersion: 3)
        let target = StripeLiveCheckoutTarget(preflight: preflight, cycle: cycle)!
        precondition(target.matches(preflight, dealID: dealID) && !target.matches(preflight, dealID: UUID()))
        let changedCycle = paymentCycle(dealID: dealID, contractVersion: 2, obligationID: obligationID,
                                        amountMinor: 6_250, paymentVersion: 4)
        precondition(StripeLiveCheckoutTarget(preflight: preflight, cycle: changedCycle) == nil)

        func makeQuote(
            mode: String = "live", status: String = "requires_payment_method", quoteID: UUID = quoteID,
            intent: String = "pi_livefixture", cosignFee: Int64 = 32, processingFee: Int64 = 212
        ) -> StripeLivePaymentQuote {
            .init(ok: true, mode: mode, obligation_id: obligationID, payment_intent_id: intent,
                  quote_id: quoteID, status: status, amount_minor: 6_250, cosign_fee_minor: cosignFee,
                  stripe_processing_fee_minor: processingFee, brand_total_minor: 6_494,
                  fee_schedule_reference: "local-verified-usd", currency_code: "USD")
        }
        let quote = makeQuote()
        precondition(quote.matches(target))
        precondition(makeQuote(status: "requires_action").matchesReviewedQuote(quote))
        precondition(!makeQuote(status: "processing").matchesReviewedQuote(quote))
        precondition(!makeQuote(mode: "test").matchesReviewedQuote(quote))
        precondition(!makeQuote(quoteID: UUID()).matchesReviewedQuote(quote))
        precondition(!makeQuote(intent: "pi_changed").matchesReviewedQuote(quote))
        precondition(!makeQuote(cosignFee: 33, processingFee: 211).matchesReviewedQuote(quote))
        precondition(!makeQuote(cosignFee: Int64.max).isValid)

        func session(publishableKey: String, secret: String) -> StripeLivePaymentCollectionSession {
            let quoteData = try! JSONEncoder().encode(quote)
            var wire = try! JSONSerialization.jsonObject(with: quoteData) as! [String: Any]
            wire["publishable_key"] = publishableKey
            wire["client_secret"] = secret
            let data = try! JSONSerialization.data(withJSONObject: wire)
            return try! JSONDecoder().decode(StripeLivePaymentCollectionSession.self, from: data)
        }
        precondition(session(publishableKey: "pk_live_fixture", secret: "pi_livefixture_secret_fixture").isValid)
        precondition(!session(publishableKey: "pk_test_fixture", secret: "pi_livefixture_secret_fixture").isValid)
        precondition(!session(publishableKey: "pk_live_fixture", secret: "pi_other_secret_fixture").isValid)

        let attempt = StripeLiveCheckoutAttempt(dealID: dealID, contractVersion: 2, quote: quote)
        let saved = try! JSONEncoder().encode(attempt)
        let fields = try! JSONSerialization.jsonObject(with: saved) as! [String: Any]
        precondition(Set(fields.keys) == ["dealID", "contractVersion", "quote"])
        let restored = try! JSONDecoder().decode(StripeLiveCheckoutAttempt.self, from: saved)
        precondition(restored == attempt && restored.matches(target, dealID: dealID))
        precondition(!restored.matches(target, dealID: UUID()))
        let encoded = try! JSONEncoder().encode(StripeLiveCheckoutRequest(
            obligation_id: obligationID, action: "collect", expected_quote_id: quoteID,
            expected_payment_intent_id: quote.payment_intent_id
        ))
        let request = try! JSONSerialization.jsonObject(with: encoded) as! [String: Any]
        precondition(Set(request.keys) == ["obligation_id", "action", "expected_quote_id", "expected_payment_intent_id"])

        let sessionID = UUID()
        let scope = StripeLiveCheckoutScope(dealID: dealID, ownerID: ownerID, sessionID: sessionID)
        precondition(scope.matches(.init(ownerID: ownerID, sessionID: sessionID)))
        precondition(!scope.matches(.init(ownerID: ownerID, sessionID: UUID())))
        precondition(!scope.matches(.init(ownerID: UUID(), sessionID: sessionID)))
        var info: [String: Any] = [
            "CFBundleIdentifier": "com.join-cosign.ios",
            "COSIGN_BACKEND_ENVIRONMENT": "production",
            "COSIGN_SUPABASE_URL": "https://hecmarjdbxnconcipnxp.supabase.co",
            NativeWorkspaceAvailability.releaseFlag: "YES",
        ]
        precondition(!StripeLiveCheckoutAvailability.isEnabled(info: info))
        info["COSIGN_ENABLE_STRIPE_LIVE_CHECKOUT"] = "YES"
        precondition(StripeLiveCheckoutAvailability.isEnabled(info: info))
        info["COSIGN_SUPABASE_URL"] = "https://uezrfdruqotvwzlzglqi.supabase.co"
        precondition(!StripeLiveCheckoutAvailability.isEnabled(info: info))
        precondition(StripeLiveCheckoutStatus.captured.message.contains("clearing"))
        precondition(DealPaymentStatusCopy.submissionDetail(
            .notReported, role: .brand, liveCheckoutAvailable: true
        ).contains("card fees"))
        print("Native Live checkout binds reviewed fees, intent, mode, signed installment, and Auth session.")
    }

    private static func paymentCycle(
        dealID: UUID,
        contractVersion: Int,
        obligationID: UUID,
        amountMinor: Int64,
        paymentVersion: Int,
        sequence: Int = 1,
        installmentCount: Int = 2
    ) -> DealPaymentCycle {
        DealPaymentCycle(
            deal_id: dealID,
            contract_version: contractVersion,
            installment_sequence: sequence,
            installment_count: installmentCount,
            payment_schedule: installmentCount == 1 ? "on_completion" : "weekly",
            due_on: installmentCount == 1 ? nil : (sequence == 1 ? "2026-11-22" : "2026-11-29"),
            amount_minor: amountMinor,
            currency_code: "USD",
            contract_total_amount_minor: 12_500,
            obligation_id: obligationID,
            funding_status: .notReceived,
            submission_status: .notReported,
            payment_version: paymentVersion,
            deliverable_count: 1,
            approved_deliverable_count: 1,
            cycle_state: .paymentDue
        )
    }
}
