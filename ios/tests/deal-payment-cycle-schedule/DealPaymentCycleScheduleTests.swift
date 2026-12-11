import Foundation

@main
private struct DealPaymentCycleScheduleTests {
    static func main() throws {
        let dealID = UUID(uuidString: "10000000-0000-0000-0000-000000000001")!

        let maximumSchedule = cycles(count: PaymentLifecycle.maximumInstallments, dealID: dealID)
        precondition(DealPaymentCycle.validateSchedule(maximumSchedule, dealID: dealID),
                     "The maximum supported 52-cycle schedule must remain readable")

        let oversizedSchedule = cycles(count: PaymentLifecycle.maximumInstallments + 1, dealID: dealID)
        precondition(!DealPaymentCycle.validateSchedule(oversizedSchedule, dealID: dealID),
                     "A server response above the signed schedule limit must fail closed")

        let onCompletion = cycles(count: 1, dealID: dealID, schedule: "on_completion")
        precondition(DealPaymentCycle.validateSchedule(onCompletion, dealID: dealID),
                     "A valid on-completion schedule has exactly one undated cycle")

        let multipleOnCompletion = cycles(count: 2, dealID: dealID, schedule: "on_completion")
        precondition(!DealPaymentCycle.validateSchedule(multipleOnCompletion, dealID: dealID),
                     "On-completion terms must not be misrepresented as multiple cycles")

        let singleWeeklyCycle = cycles(count: 1, dealID: dealID, schedule: "weekly")
        precondition(!DealPaymentCycle.validateSchedule(singleWeeklyCycle, dealID: dealID),
                     "Recurring schedules require at least two cycles")

        let twoCycleSchedule = cycles(count: 2, dealID: dealID)
        precondition(DealPaymentCycle.validateSchedule(twoCycleSchedule, dealID: dealID),
                     "The minimum supported recurring schedule has two cycles")

        let verifiedPaidCycle = cycles(
            count: 2, dealID: dealID, cycleState: .paid,
            obligationSequence: 1, fundingStatus: .cleared
        )
        precondition(DealPaymentCycle.validateSchedule(verifiedPaidCycle, dealID: dealID),
                     "A paid cycle must agree with its verified cleared funding status")
        let contradictoryPaidCycle = cycles(
            count: 2, dealID: dealID, cycleState: .paid,
            obligationSequence: 1, fundingStatus: .notReceived
        )
        precondition(!DealPaymentCycle.validateSchedule(contradictoryPaidCycle, dealID: dealID),
                     "A cycle cannot display paid before funds are cleared")
        let verifiedPaymentDueCycle = cycles(
            count: 2, dealID: dealID, cycleState: .paymentDue,
            obligationSequence: 1, fundingStatus: .notReceived,
            approvedDeliverableCount: 1
        )
        precondition(DealPaymentCycle.validateSchedule(
            verifiedPaymentDueCycle, dealID: dealID
        ), "Payment due requires a recorded obligation, not-received funding, and approved work")
        let beforeFinalReview = [verifiedPaymentDueCycle[0], twoCycleSchedule[1]]
        let approvedWork = cycles(count: 2, dealID: dealID, approvedDeliverableCount: 1)
        let afterFinalReview = [verifiedPaymentDueCycle[0], approvedWork[1]]
        precondition(DealPaymentCycle.validateSchedule(beforeFinalReview, dealID: dealID))
        precondition(DealPaymentCycle.validateSchedule(afterFinalReview, dealID: dealID))
        precondition(beforeFinalReview[0] == afterFinalReview[0] && beforeFinalReview != afterFinalReview,
                     "Changes to final work must invalidate the displayed schedule even if the first installment is unchanged")
        let contradictoryPaymentDueCycle = cycles(
            count: 2, dealID: dealID, cycleState: .paymentDue,
            obligationSequence: 1, fundingStatus: .cleared,
            approvedDeliverableCount: 1
        )
        precondition(!DealPaymentCycle.validateSchedule(
            contradictoryPaymentDueCycle, dealID: dealID
        ), "Cleared funding must not be shown as payment due")
        let contradictoryProcessingCycle = cycles(
            count: 2, dealID: dealID, cycleState: .processing,
            obligationSequence: 1, fundingStatus: .cleared
        )
        precondition(!DealPaymentCycle.validateSchedule(
            contradictoryProcessingCycle, dealID: dealID
        ), "A processing cycle must not claim already-cleared funds")
        try verifyTestReceiptProjection(dealID: dealID)
        let contradictoryReturnedCycle = cycles(
            count: 2, dealID: dealID, cycleState: .returned,
            obligationSequence: 1, fundingStatus: .received
        )
        precondition(!DealPaymentCycle.validateSchedule(
            contradictoryReturnedCycle, dealID: dealID
        ), "A returned cycle must agree with the verified returned funding status")
        let contradictoryScheduledCycle = cycles(
            count: 2, dealID: dealID, cycleState: .scheduled,
            obligationSequence: 1, fundingStatus: .cleared
        )
        precondition(!DealPaymentCycle.validateSchedule(
            contradictoryScheduledCycle, dealID: dealID
        ), "A scheduled obligation must not report already-cleared funding")
        let scheduledWithoutObligation = cycles(
            count: 2, dealID: dealID, unobligatedCycleState: .scheduled
        )
        precondition(!DealPaymentCycle.validateSchedule(
            scheduledWithoutObligation, dealID: dealID
        ), "The reducer cannot schedule a cycle before its obligation exists")
        let paymentDueWithoutObligation = cycles(
            count: 2, dealID: dealID, unobligatedCycleState: .paymentDue
        )
        precondition(!DealPaymentCycle.validateSchedule(
            paymentDueWithoutObligation, dealID: dealID
        ), "The reducer cannot mark payment due without an obligation")

        print("Native payment-cycle bounds, shape, and UTC date checks passed.")
    }

    private static func verifyTestReceiptProjection(dealID: UUID) throws {
        let json = """
        {
          "deal_id": "\(dealID)", "contract_version": 2,
          "installment_sequence": 1, "installment_count": 2,
          "payment_schedule": "weekly", "due_on": "2026-01-05",
          "amount_minor": 100, "currency_code": "USD", "contract_total_amount_minor": 200,
          "obligation_id": "\(UUID())", "funding_status": "received",
          "submission_status": "not_reported", "payment_version": 3,
          "deliverable_count": 1, "approved_deliverable_count": 1,
          "test_receipt_verified": true,
          "cycle_state": "processing"
        }
        """
        func decode(_ payload: String) throws -> DealPaymentCycle {
            try JSONDecoder().decode(DealPaymentCycle.self, from: Data(payload.utf8))
        }
        let verified = try decode(json)
        precondition(verified.isValid && verified.statusTitle == "Stripe Test payment received")
        let legacy = try decode(json.replacingOccurrences(of: "\"test_receipt_verified\": true,", with: ""))
        precondition(legacy.isValid && legacy.statusTitle == DealPaymentCycleState.processing.title)
        let disputed = try decode(json.replacingOccurrences(of: "\"processing\"", with: "\"disputed\""))
        precondition(disputed.isValid && disputed.statusTitle == DealPaymentCycleState.disputed.title)
        func withAdjustment(_ adjustment: String, in payload: String = json) -> String {
            payload.replacingOccurrences(
                of: "\"cycle_state\"", with: "\"test_adjustment\": \(adjustment), \"cycle_state\""
            )
        }
        func adjustment(_ state: String, _ minor: Int64, _ timestamp: String = "2026-01-08T16:37:26.127+00:00") -> String {
            """
            {"state":"\(state)","amount_minor":\(minor),"occurred_at":"\(timestamp)"}
            """
        }
        let explicitlyNull = try decode(withAdjustment("null"))
        precondition(explicitlyNull == verified)
        let partial = try decode(withAdjustment(adjustment("adjusted", 30)))
        precondition(partial.isValid && !partial.showsPaidStatus)
        precondition(partial != verified && partial.test_adjustment?.amount_minor == 30)
        precondition(partial.statusTitle == "Stripe Test payment adjusted")
        let full = try decode(withAdjustment(adjustment("reversed", 100)))
        precondition(full.isValid && !full.showsPaidStatus)
        precondition(full.statusTitle == "Stripe Test payment reversed")
        for invalid in [
            withAdjustment(adjustment("adjusted", 100)),
            withAdjustment(adjustment("adjusted", 101)),
            withAdjustment(adjustment("adjusted", 0)),
            withAdjustment(adjustment("reversed", 99)),
            withAdjustment(adjustment("reversed", 101)),
            withAdjustment(adjustment("adjusted", 1, "2026-01-08")),
            withAdjustment(adjustment("adjusted", 30), in: json.replacingOccurrences(of: ": true", with: ": false")),
            withAdjustment(adjustment("adjusted", 30), in: json.replacingOccurrences(
                of: "\"test_receipt_verified\": true,", with: "\"live_reversal_state\": \"held_for_reconciliation\","
            )),
            withAdjustment(adjustment("adjusted", 30), in: json.replacingOccurrences(
                of: "\"test_receipt_verified\": true,", with: "\"test_receipt_verified\": true, \"live_reversal_state\": \"held_for_reconciliation\","
            )),
        ] {
            let cycle = try decode(invalid)
            precondition(!cycle.isValid, "Reject contradicted, malformed, or unverified Test adjustments")
        }
        do {
            _ = try decode(withAdjustment(adjustment("paid", 30)))
            preconditionFailure("A Test adjustment cannot introduce a paid state")
        } catch is DecodingError {
            // Fail closed on a server state outside the Test adjustment contract.
        }
        let contradictory = try decode(json.replacingOccurrences(of: "\"received\"", with: "\"not_received\"")
            .replacingOccurrences(of: "\"processing\"", with: "\"payment_due\""))
        precondition(!contradictory.isValid, "Payment due cannot also have a verified Test receipt")
    }

    private static func cycles(
        count: Int,
        dealID: UUID,
        schedule: String = "weekly",
        cycleState: DealPaymentCycleState? = nil,
        obligationSequence: Int? = nil,
        fundingStatus: DealPaymentFundingStatus? = nil,
        approvedDeliverableCount: Int = 0,
        unobligatedCycleState: DealPaymentCycleState? = nil
    ) -> [DealPaymentCycle] {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let firstDate = calendar.date(from: DateComponents(year: 2026, month: 1, day: 5))!
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = "yyyy-MM-dd"

        return (1...count).map { sequence in
            let dueDate = calendar.date(byAdding: .day, value: (sequence - 1) * 7, to: firstDate)!
            let hasObligation = sequence == obligationSequence
            return DealPaymentCycle(
                deal_id: dealID,
                contract_version: 1,
                installment_sequence: sequence,
                installment_count: count,
                payment_schedule: schedule,
                due_on: schedule == "on_completion" ? nil : formatter.string(from: dueDate),
                amount_minor: 100,
                currency_code: "USD",
                contract_total_amount_minor: Int64(count * 100),
                obligation_id: hasObligation ? UUID() : nil,
                funding_status: hasObligation ? fundingStatus : nil,
                submission_status: hasObligation ? .notReported : nil,
                payment_version: hasObligation ? 1 : nil,
                deliverable_count: 1,
                approved_deliverable_count: approvedDeliverableCount,
                cycle_state: hasObligation
                    ? (cycleState ?? .paymentDue)
                    : (unobligatedCycleState ?? (
                        approvedDeliverableCount == 1 ? .awaitingApproval : .workInProgress
                    ))
            )
        }
    }
}
