import Foundation
import Supabase

enum DealPaymentFundingStatus: String, Decodable {
    case notReceived = "not_received"
    case received
    case cleared
    case returned
}

enum DealPaymentSubmissionStatus: String, Decodable {
    case notReported = "not_reported"
    case brandReportedSent = "brand_reported_sent"
    case brandReportedCancelled = "brand_reported_cancelled"
}

enum DealPaymentHistoryEventType: String, Decodable, CaseIterable {
    case obligationCreated = "obligation_created"
    case brandSubmissionReported = "brand_submission_reported"
    case brandSubmissionCancellationReported = "brand_submission_cancellation_reported"
    case fundsReceived = "funds_received"
    case stripeTestFundsReceived = "stripe_test_funds_received"
    case fundsCleared = "funds_cleared"
    case fundingReturnedToBrand = "funding_returned_to_brand"
    case fundingRefundRecorded = "funding_refund_recorded"
    case fundingChargebackRecorded = "funding_chargeback_recorded"

    var title: String {
        switch self {
        case .obligationCreated: "Payment obligation recorded"
        case .brandSubmissionReported: "Brand reported transfer sent"
        case .brandSubmissionCancellationReported: "Brand withdrew transfer report"
        case .fundsReceived: "Provider confirmed funds received"
        case .stripeTestFundsReceived: "Stripe Test payment received"
        case .fundsCleared: "Provider confirmed funds cleared"
        case .fundingReturnedToBrand: "Provider reported funds returned"
        case .fundingRefundRecorded: "Provider confirmed a Brand refund"
        case .fundingChargebackRecorded: "Provider confirmed a lost chargeback"
        }
    }
}

struct DealPaymentHistoryEvent: Decodable, Identifiable, Equatable {
    let event_id: Int64
    let deal_id: UUID
    let event_type: DealPaymentHistoryEventType
    let occurred_at: String
    let recorded_at: String
    let has_more: Bool

    var id: Int64 { event_id }

    func isValid(for dealID: UUID) -> Bool {
        event_id > 0 && deal_id == dealID &&
            DealPaymentTimestamp.date(from: occurred_at) != nil &&
            DealPaymentTimestamp.date(from: recorded_at) != nil
    }
}

struct DealPaymentPreflight: Decodable, Equatable {
    let deal_id: UUID
    let contract_version: Int?
    let amount_minor: Int64?
    let currency_code: String?
    let obligation_id: UUID?
    let funding_status: DealPaymentFundingStatus?
    let submission_status: DealPaymentSubmissionStatus?
    let payment_version: Int?
    let status_at: String?
    let can_create_obligation: Bool
    let reason_code: String?
    var test_receipt_verified: Bool? = nil
    var test_adjustment: DealPaymentTestAdjustment? = nil

    var testReceiptStatusTitle: String? {
        guard test_receipt_verified == true else { return nil }
        return test_adjustment?.title ?? "Stripe Test payment received"
    }

    var isValid: Bool {
        let hasAmountAndCurrency = amount_minor != nil && currency_code != nil
        let contractVersionIsValid = contract_version.map { $0 > 0 } ?? true
        let amountIsValid = amount_minor.map {
            $0 > 0 && $0 <= PaymentLifecycle.maximumSafeMinorUnits
        } ?? true
        let currencyIsValid = currency_code.map {
            $0.range(of: "^[A-Z]{3}$", options: .regularExpression) != nil
        } ?? true
        let reasonIsValid = reason_code.map(Self.isKnownReason) ?? true
        let statusTimestampIsValid = status_at.map {
            DealPaymentTimestamp.date(from: $0) != nil
        } ?? true
        guard contractVersionIsValid, amountIsValid, currencyIsValid,
              (amount_minor == nil) == (currency_code == nil),
              amount_minor == nil || contract_version != nil,
              reasonIsValid, statusTimestampIsValid else {
            return false
        }
        if test_receipt_verified == true, obligation_id == nil || funding_status != .received {
            return false
        }
        if let test_adjustment {
            guard test_receipt_verified == true, let amount_minor,
                  test_adjustment.isValid(principal: amount_minor) else { return false }
        }

        if obligation_id != nil {
            guard hasAmountAndCurrency, let funding_status, submission_status != nil,
                  let payment_version, payment_version > 0,
                  contract_version != nil, !can_create_obligation else {
                return false
            }
            return reason_code == (funding_status == .notReceived ? "obligation_exists" : nil)
        }

        guard funding_status == nil, submission_status == nil, payment_version == nil else {
            return false
        }
        if can_create_obligation {
            return contract_version != nil && hasAmountAndCurrency && reason_code == nil
        }
        return reason_code != nil
    }

    private static func isKnownReason(_ value: String) -> Bool {
        [
            "signed_contract_required",
            "unsupported_contract_payment_terms",
            "deal_not_payment_due",
            "brand_action_required",
            "brand_payment_permission_required",
            "obligation_exists",
        ].contains(value)
    }
}

enum DealPaymentCycleState: String, Decodable {
    case scheduled
    case workInProgress = "work_in_progress"
    case awaitingApproval = "awaiting_approval"
    case paymentSetup = "payment_setup"
    case paymentDue = "payment_due"
    case processing
    case paid
    case returned
    case disputed

    var title: String {
        switch self {
        case .scheduled: "Scheduled"
        case .workInProgress: "Work in progress"
        case .awaitingApproval: "Awaiting Brand approval"
        case .paymentSetup: "Payment setup needed"
        case .paymentDue: "Payment due"
        case .processing: "Processing"
        case .paid: "Paid"
        case .returned: "Returned"
        case .disputed: "Paused during review"
        }
    }
}

enum DealPaymentLiveReversalState: String, Decodable {
    case heldForReconciliation = "held_for_reconciliation"
    case adjusted
    case reversed

    var title: String {
        switch self {
        case .heldForReconciliation: "Payment adjustment pending"
        case .adjusted: "Payment adjusted"
        case .reversed: "Payment reversed"
        }
    }
}

struct DealPaymentCycleWork: Decodable {
    let deal_id: UUID
    let contract_version: Int
    let installment_sequence: Int
    let amount_minor: Int64
    let currency_code: String
    let due_on: String
    let work_titles: [String]

    static func titlesBySequence(
        _ work: [Self], matching cycles: [DealPaymentCycle]
    ) -> [Int: [String]]? {
        guard let first = cycles.first, cycles.count > 1, work.count == cycles.count,
              DealPaymentCycle.validateSchedule(cycles, dealID: first.deal_id) else { return nil }
        let cycleBySequence = Dictionary(uniqueKeysWithValues: cycles.map { ($0.installment_sequence, $0) })
        var titles: [Int: [String]] = [:]
        for row in work {
            guard let cycle = cycleBySequence[row.installment_sequence],
                  titles[row.installment_sequence] == nil,
                  row.deal_id == cycle.deal_id, row.contract_version == cycle.contract_version,
                  row.amount_minor == cycle.amount_minor, row.currency_code == cycle.currency_code,
                  row.due_on == cycle.due_on,
                  row.work_titles.count == cycle.deliverable_count,
                  row.work_titles.allSatisfy({ title in
                      !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                          && title.unicodeScalars.count <= 120
                  }) else { return nil }
            titles[row.installment_sequence] = row.work_titles
        }
        return titles
    }
}

struct DealPaymentTestAdjustment: Decodable, Equatable {
    enum State: String, Decodable {
        case adjusted
        case reversed
    }

    let state: State
    let amount_minor: Int64
    let occurred_at: String

    var title: String {
        switch state {
        case .adjusted: "Stripe Test payment adjusted"
        case .reversed: "Stripe Test payment reversed"
        }
    }

    func isValid(principal: Int64) -> Bool {
        guard amount_minor > 0, DealPaymentTimestamp.date(from: occurred_at) != nil else { return false }
        switch state {
        case .adjusted: return amount_minor < principal
        case .reversed: return amount_minor == principal
        }
    }
}

struct DealPaymentCycle: Decodable, Equatable, Identifiable {
    let deal_id: UUID
    let contract_version: Int
    let installment_sequence: Int
    let installment_count: Int
    let payment_schedule: String
    let due_on: String?
    let amount_minor: Int64
    let currency_code: String
    let contract_total_amount_minor: Int64
    let obligation_id: UUID?
    let funding_status: DealPaymentFundingStatus?
    let submission_status: DealPaymentSubmissionStatus?
    let payment_version: Int?
    let deliverable_count: Int
    let approved_deliverable_count: Int
    let cycle_state: DealPaymentCycleState
    var test_receipt_verified: Bool? = nil
    var live_reversal_state: DealPaymentLiveReversalState? = nil
    var test_adjustment: DealPaymentTestAdjustment? = nil

    var id: Int { installment_sequence }
    var showsPaidStatus: Bool {
        cycle_state == .paid && live_reversal_state == nil && test_receipt_verified != true && test_adjustment == nil
    }
    var statusTitle: String {
        if let live_reversal_state { return live_reversal_state.title }
        if cycle_state == .processing && test_receipt_verified == true {
            return test_adjustment?.title ?? "Stripe Test payment received"
        }
        return cycle_state.title
    }

    var isValid: Bool {
        let fundingStateMatchesCycle = switch cycle_state {
        case .paid: funding_status == .cleared
        case .processing: funding_status == .received
        case .returned: funding_status == .returned
        default: true
        }
        let stateMatchesPaymentEvidence: Bool = switch cycle_state {
        case .scheduled:
            obligation_id != nil && funding_status == .notReceived
        case .workInProgress:
            approved_deliverable_count < deliverable_count
                && (obligation_id == nil || funding_status == .notReceived)
        case .awaitingApproval:
            obligation_id == nil && approved_deliverable_count == deliverable_count
        case .paymentSetup, .disputed:
            true
        case .paymentDue:
            obligation_id != nil && funding_status == .notReceived
                && approved_deliverable_count == deliverable_count
        case .processing:
            obligation_id != nil && funding_status == .received
        case .paid:
            obligation_id != nil && funding_status == .cleared
        case .returned:
            obligation_id != nil && funding_status == .returned
        }
        let reversalMatchesPayment: Bool = switch live_reversal_state {
        case nil: true
        case .heldForReconciliation: funding_status == .received
        case .adjusted: funding_status == .cleared
        case .reversed: funding_status == .cleared || funding_status == .returned
        }
        let testAdjustmentMatchesPayment = test_adjustment.map {
            obligation_id != nil && test_receipt_verified == true && funding_status == .received
                && live_reversal_state == nil && $0.isValid(principal: amount_minor)
        } ?? true
        return contract_version > 0
            && installment_sequence > 0
            && installment_count > 0
            && installment_count <= PaymentLifecycle.maximumInstallments
            && installment_sequence <= installment_count
            && amount_minor > 0
            && amount_minor <= PaymentLifecycle.maximumSafeMinorUnits
            && contract_total_amount_minor >= amount_minor
            && contract_total_amount_minor <= PaymentLifecycle.maximumSafeMinorUnits
            && currency_code.range(of: "^[A-Z]{3}$", options: .regularExpression) != nil
            && ["on_completion", "weekly", "biweekly", "monthly"].contains(payment_schedule)
            && ((payment_schedule == "on_completion"
                    && installment_count == 1 && due_on == nil)
                || (payment_schedule != "on_completion"
                    && (2...PaymentLifecycle.maximumInstallments).contains(installment_count)
                    && validDate(due_on)))
            && deliverable_count > 0
            && approved_deliverable_count >= 0
            && approved_deliverable_count <= deliverable_count
            && ((obligation_id == nil && funding_status == nil
                    && submission_status == nil && payment_version == nil)
                || (obligation_id != nil && funding_status != nil
                    && submission_status != nil && (payment_version ?? 0) > 0))
            && fundingStateMatchesCycle
            && stateMatchesPaymentEvidence
            && (test_receipt_verified != true || funding_status == .received)
            && reversalMatchesPayment
            && testAdjustmentMatchesPayment
            && (live_reversal_state == nil || (obligation_id != nil && test_receipt_verified != true))
    }

    private func validDate(_ value: String?) -> Bool {
        guard let value,
              value.range(of: "^\\d{4}-\\d{2}-\\d{2}$", options: .regularExpression) != nil,
              let date = ISO8601DateFormatter().date(from: value + "T00:00:00Z") else {
            return false
        }
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: date) == value
    }

    static func validateSchedule(_ cycles: [DealPaymentCycle], dealID: UUID) -> Bool {
        guard let first = cycles.first,
              cycles.count == first.installment_count,
              cycles.allSatisfy({
                  $0.isValid
                      && $0.deal_id == dealID
                      && $0.contract_version == first.contract_version
                      && $0.installment_count == first.installment_count
                      && $0.payment_schedule == first.payment_schedule
                      && $0.currency_code == first.currency_code
                      && $0.contract_total_amount_minor == first.contract_total_amount_minor
              }) else { return cycles.isEmpty }
        let ordered = cycles.sorted { $0.installment_sequence < $1.installment_sequence }
        guard ordered.enumerated().allSatisfy({ $0.offset + 1 == $0.element.installment_sequence }) else {
            return false
        }
        let obligationIDs = ordered.compactMap(\.obligation_id)
        guard Set(obligationIDs).count == obligationIDs.count else { return false }
        let dateFormatter = DateFormatter()
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0) ?? .gmt
        dateFormatter.calendar = calendar
        dateFormatter.locale = Locale(identifier: "en_US_POSIX")
        dateFormatter.timeZone = TimeZone(secondsFromGMT: 0)
        dateFormatter.dateFormat = "yyyy-MM-dd"
        for cycle in ordered {
            let expectedDueOn: String?
            if first.payment_schedule == "on_completion" {
                expectedDueOn = nil
            } else {
                guard let firstDueOn = first.due_on,
                      let firstDate = dateFormatter.date(from: firstDueOn) else { return false }
                let component: Calendar.Component
                let step: Int
                switch first.payment_schedule {
                case "weekly":
                    component = .day
                    step = 7
                case "biweekly":
                    component = .day
                    step = 14
                case "monthly":
                    component = .month
                    step = 1
                default:
                    return false
                }
                let interval = step * (cycle.installment_sequence - 1)
                guard let expectedDate = calendar.date(
                    byAdding: component, value: interval, to: firstDate
                ) else { return false }
                expectedDueOn = dateFormatter.string(from: expectedDate)
            }
            guard cycle.due_on == expectedDueOn else { return false }
        }
        let total = ordered.reduce(Int64(0)) { partial, cycle in
            let (next, overflow) = partial.addingReportingOverflow(cycle.amount_minor)
            return overflow ? Int64.min : next
        }
        return total == first.contract_total_amount_minor
    }
}

func isValidBrandPaymentQuote(
    creatorAmountMinor: Int64,
    cosignFeeMinor: Int64,
    stripeProcessingFeeMinor: Int64,
    brandTotalMinor: Int64,
    feeScheduleReference: String
) -> Bool {
    guard creatorAmountMinor > 0, cosignFeeMinor >= 0,
          stripeProcessingFeeMinor >= 0, brandTotalMinor > 0,
          brandTotalMinor <= 99_999_999 else { return false }
    let (creatorAndCosign, firstOverflow) = creatorAmountMinor.addingReportingOverflow(cosignFeeMinor)
    let (expectedTotal, secondOverflow) = creatorAndCosign.addingReportingOverflow(stripeProcessingFeeMinor)
    let trimmedReference = feeScheduleReference.trimmingCharacters(in: .whitespacesAndNewlines)
    return !firstOverflow && !secondOverflow && expectedTotal == brandTotalMinor
        && trimmedReference == feeScheduleReference
        && (4...200).contains(feeScheduleReference.count)
}

struct StripeTestPaymentIntentReceipt: Decodable, Equatable {
    let ok: Bool
    let mode: String
    let obligation_id: UUID
    let payment_intent_id: String
    let quote_id: UUID
    let status: String
    let amount_minor: Int64
    let cosign_fee_minor: Int64
    let stripe_processing_fee_minor: Int64
    let brand_total_minor: Int64
    let fee_schedule_reference: String
    let currency_code: String

    func isValid(
        obligationID: UUID,
        amountMinor: Int64,
        currencyCode: String
    ) -> Bool {
        ok && mode == "test" && obligation_id == obligationID
            && payment_intent_id.range(
                of: "^pi_[A-Za-z0-9]+$", options: .regularExpression
            ) != nil
            && status == "requires_payment_method"
            && amount_minor == amountMinor
            && isValidBrandPaymentQuote(
                creatorAmountMinor: amount_minor,
                cosignFeeMinor: cosign_fee_minor,
                stripeProcessingFeeMinor: stripe_processing_fee_minor,
                brandTotalMinor: brand_total_minor,
                feeScheduleReference: fee_schedule_reference
            )
            && currency_code == currencyCode
    }
}

/// The identifiers needed to look up a verified webhook receipt after checkout.
/// This value never contains Stripe credentials.
struct StripeTestCheckoutAttempt: Codable, Equatable {
    let dealID: UUID
    let obligationID: UUID
    let quoteID: UUID
    let paymentIntentID: String

    init(dealID: UUID, session: StripeTestPaymentCollectionSession) {
        self.dealID = dealID
        obligationID = session.obligation_id
        quoteID = session.quote_id
        paymentIntentID = session.payment_intent_id
    }

    var isValid: Bool {
        paymentIntentID.range(of: "^pi_[A-Za-z0-9]+$", options: .regularExpression) != nil
    }
}

enum StripeTestCheckoutStatus: String, Decodable {
    case unverified
    case verified
    case reversed
    case closed

    var message: String {
        switch self {
        case .unverified: "Cosign hasn’t verified this test checkout yet. Refresh payment status to check again."
        case .verified: "Stripe confirmed the test payment for this obligation."
        case .reversed: "Stripe Test confirmed the Creator amount was fully reversed."
        case .closed: "Test checkout is closed for this obligation without a verified Stripe receipt."
        }
    }
}

/// Short-lived credentials for a single, exact Staging Test-mode checkout.
/// Callers must pass the secret directly to Stripe's native SDK and discard
/// this value when the sheet closes; it must never be persisted or logged.
struct StripeTestPaymentCollectionSession: Decodable {
    let ok: Bool
    let mode: String
    let obligation_id: UUID
    let payment_intent_id: String
    let quote_id: UUID
    let status: String
    let amount_minor: Int64
    let cosign_fee_minor: Int64
    let stripe_processing_fee_minor: Int64
    let brand_total_minor: Int64
    let fee_schedule_reference: String
    let currency_code: String
    let client_secret: String
    let publishable_key: String

    func matchesReviewedQuote(_ reviewed: StripeTestPaymentIntentReceipt) -> Bool {
        mode == reviewed.mode && obligation_id == reviewed.obligation_id
            && payment_intent_id == reviewed.payment_intent_id
            && quote_id == reviewed.quote_id && amount_minor == reviewed.amount_minor
            && cosign_fee_minor == reviewed.cosign_fee_minor
            && stripe_processing_fee_minor == reviewed.stripe_processing_fee_minor
            && brand_total_minor == reviewed.brand_total_minor
            && fee_schedule_reference == reviewed.fee_schedule_reference
            && currency_code == reviewed.currency_code
    }

    func isValid(
        obligationID: UUID,
        amountMinor: Int64,
        currencyCode: String
    ) -> Bool {
        ok && mode == "test" && obligation_id == obligationID
            && payment_intent_id.range(
                of: "^pi_[A-Za-z0-9]+$", options: .regularExpression
            ) != nil
            && ["requires_payment_method", "requires_action"].contains(status)
            && amount_minor == amountMinor
            && isValidBrandPaymentQuote(
                creatorAmountMinor: amount_minor,
                cosignFeeMinor: cosign_fee_minor,
                stripeProcessingFeeMinor: stripe_processing_fee_minor,
                brandTotalMinor: brand_total_minor,
                feeScheduleReference: fee_schedule_reference
            )
            && currency_code == currencyCode
            && hasValidClientSecret
            && publishable_key.range(
                of: "^pk_test_[A-Za-z0-9]+$", options: .regularExpression
            ) != nil
    }

    private var hasValidClientSecret: Bool {
        let prefix = "\(payment_intent_id)_secret_"
        guard client_secret.hasPrefix(prefix) else { return false }
        return String(client_secret.dropFirst(prefix.count)).range(
            of: "^[A-Za-z0-9_]+$", options: .regularExpression
        ) != nil
    }
}

enum DealPaymentTimestamp {
    static func date(from value: String) -> Date? {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = formatter.date(from: value) { return date }
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.date(from: value)
    }
}

enum DealPaymentCurrencyPresentation {
    static func fractionDigits(currencyCode: String) -> Int? {
        guard currencyCode.range(of: "^[A-Z]{3}$", options: .regularExpression) != nil else {
            return nil
        }
        let formatter = NumberFormatter()
        formatter.numberStyle = .currencyISOCode
        formatter.currencyCode = currencyCode
        return formatter.maximumFractionDigits
    }

    static func amount(_ minorUnits: Int64, currencyCode: String) -> String {
        guard minorUnits >= 0,
              currencyCode.range(of: "^[A-Z]{3}$", options: .regularExpression) != nil else {
            return "Amount unavailable"
        }
        let formatter = NumberFormatter()
        formatter.numberStyle = .currencyISOCode
        formatter.currencyCode = currencyCode
        let exponent = Int16(-formatter.maximumFractionDigits)
        let majorUnits = NSDecimalNumber(value: minorUnits).multiplying(byPowerOf10: exponent)
        return formatter.string(from: majorUnits) ?? "Amount unavailable"
    }
}

struct DealObligationReceipt: Decodable {
    let request_id: UUID
    let obligation_id: UUID
    let deal_id: UUID
    let contract_version: Int

    func matches(dealID: UUID, contractVersion: Int, requestID: UUID) -> Bool {
        deal_id == dealID && contract_version == contractVersion && contractVersion > 0
            && request_id == requestID
    }
}

struct DealPaymentObligation: Decodable, Identifiable {
    let obligation_id: UUID
    let deal_id: UUID
    let contract_version: Int
    let amount_minor: Int64
    let currency_code: String
    let funding_status: DealPaymentFundingStatus
    let submission_status: DealPaymentSubmissionStatus
    let payment_version: Int

    var id: UUID { obligation_id }

    var isValid: Bool {
        contract_version > 0 &&
            amount_minor > 0 && amount_minor <= PaymentLifecycle.maximumSafeMinorUnits &&
            currency_code.range(of: "^[A-Z]{3}$", options: .regularExpression) != nil &&
            payment_version > 0
    }
}

struct BrandPaymentObligationSummary: Decodable, Identifiable, Equatable {
    let currency_code: String
    let awaiting_receipt_count: Int
    let awaiting_receipt_amount_minor: String
    let returned_count: Int
    let returned_amount_minor: String

    var id: String { currency_code }

    var isValid: Bool {
        currency_code.range(of: "^[A-Z]{3}$", options: .regularExpression) != nil &&
            awaiting_receipt_count >= 0 && returned_count >= 0 &&
            awaiting_receipt_amount_minor.range(of: "^(0|[1-9][0-9]*)$", options: .regularExpression) != nil &&
            returned_amount_minor.range(of: "^(0|[1-9][0-9]*)$", options: .regularExpression) != nil
    }
}

struct BrandBusinessVerificationStatus: Decodable, Equatable {
    let status: String
    let provider_code: String?
    let updated_at: String?
    let can_start: Bool?

    var isValid: Bool {
        if status == "not_started" {
            return provider_code == nil && updated_at == nil
        }
        return ["pending", "action_required", "under_review", "verified", "rejected"]
            .contains(status) &&
            provider_code?.range(of: "^[a-z][a-z0-9_-]{1,39}$", options: .regularExpression) != nil &&
            updated_at.flatMap(DealPaymentTimestamp.date(from:)) != nil
    }
}

struct BrandBusinessVerificationStartReceipt: Decodable, Equatable {
    let ok: Bool
    let status: String
    let hosted_url: String?

    var hostedURL: URL? {
        guard let hosted_url, hosted_url.utf16.count <= 2048,
              hosted_url.prefix(8).lowercased() == "https://" else { return nil }
        let authority = hosted_url.dropFirst(8).prefix { !"/?#".contains($0) }.lowercased()
        guard ["withpersona.com", "inquiry.withpersona.com"].contains(authority),
              let components = URLComponents(string: hosted_url),
              components.scheme?.lowercased() == "https",
              components.host?.lowercased() == authority,
              components.percentEncodedPath == "/verify",
              let query = components.percentEncodedQuery, !query.isEmpty,
              components.user == nil, components.password == nil,
              components.port == nil, components.fragment == nil,
              let url = components.url else {
            return nil
        }
        return url
    }

    var isValid: Bool {
        guard ok else { return false }
        switch status {
        case "pending", "resumed": return hostedURL != nil
        case "verified", "under_review": return hosted_url == nil
        default: return false
        }
    }
}

enum DealCompletionOperation: String, Codable {
    case markComplete = "mark_complete"
    case approveCompletion = "approve_completion"

    var expectedStage: CosignDealStage {
        switch self {
        case .markComplete: .inProgress
        case .approveCompletion: .creatorMarkedComplete
        }
    }
}

struct DealCompletionResult: Decodable {
    let request_id: UUID?
    let operation: DealCompletionOperation?
    let deal_id: UUID
    let resulting_stage: CosignDealStage
    let current_stage: CosignDealStage
    let contract_version: Int
    let obligation_id: UUID?
    let payment_blocker: String?

    func matches(
        dealID: UUID, operation: DealCompletionOperation, contractVersion: Int? = nil,
        requestID: UUID? = nil
    ) -> Bool {
        guard deal_id == dealID, contract_version > 0,
              contractVersion.map({ contract_version == $0 }) ?? true,
              requestID.map({ request_id == $0 && self.operation == operation }) ?? true else { return false }
        switch (operation, resulting_stage) {
        case (.markComplete, .creatorMarkedComplete):
            return obligation_id == nil && payment_blocker == nil
        case (.approveCompletion, .paymentDue):
            return obligation_id != nil && payment_blocker == nil
        case (.approveCompletion, .approved):
            return obligation_id == nil && payment_blocker == "unsupported_contract_payment_terms"
        default:
            return false
        }
    }
}

struct DealCompletionStatus: Decodable {
    let deal_id: UUID
    let workspace_id: UUID?
    let deal_stage: CosignDealStage
    let contract_version: Int?
    let deliverables_approved: Bool
    let can_submit: Bool

    var operation: DealCompletionOperation { workspace_id == nil ? .markComplete : .approveCompletion }

    func matches(dealID: UUID, workspaceID: UUID?) -> Bool {
        guard deal_id == dealID, workspace_id == workspaceID,
              contract_version.map({ $0 > 0 }) ?? true else { return false }
        return !can_submit || (contract_version != nil && deliverables_approved && deal_stage == operation.expectedStage)
    }
}

private struct DealCompletionStatusParameters: Encodable {
    let p_deal_id: UUID
    let p_workspace_id: UUID?
}

struct BrandPaymentSubmissionResult: Decodable {
    let obligation_id: UUID
    let deal_id: UUID
    let funding_status: DealPaymentFundingStatus
    let submission_status: DealPaymentSubmissionStatus
    let payment_version: Int
    let brand_submitted_at: String

    var isValid: Bool {
        submission_status == .brandReportedSent &&
            payment_version > 1 && Self.isTimestamp(brand_submitted_at)
    }

    private static func isTimestamp(_ value: String) -> Bool {
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return fractional.date(from: value) != nil ||
            ISO8601DateFormatter().date(from: value) != nil
    }
}

struct BrandPaymentSubmissionCancellationResult: Decodable {
    let obligation_id: UUID
    let deal_id: UUID
    let funding_status: DealPaymentFundingStatus
    let submission_status: DealPaymentSubmissionStatus
    let payment_version: Int
    let brand_submission_cancelled_at: String

    var isValid: Bool {
        submission_status == .brandReportedCancelled &&
            payment_version > 1 && Self.isTimestamp(brand_submission_cancelled_at)
    }

    private static func isTimestamp(_ value: String) -> Bool {
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return fractional.date(from: value) != nil ||
            ISO8601DateFormatter().date(from: value) != nil
    }
}

enum DealPaymentsServiceError: Error {
    case invalidRequest
    case mismatchedResult
    case ownerChanged
    case testPaymentUnavailable
    case testPaymentQuoteUnavailable
    case brandBusinessVerificationRequired
    case brandWorkspaceOwnerRequired
    case businessVerificationUnavailable
    case businessVerificationNotConfigured
    case businessVerificationLinkUnavailable
    case businessVerificationAttemptSuperseded
    case businessVerificationRestartRequired
    case businessVerificationRejected
    case brandPaymentPermissionRequired
    case testPaymentNotEligible
    case testPaymentReviewChanged
    case testPaymentNeedsReconciliation
}

private struct DealPaymentPreflightParameters: Encodable {
    let p_deal_id: UUID
}

private struct DealPaymentCyclesParameters: Encodable {
    let p_deal_id: UUID
}

private struct DealPaymentCycleWorkParameters: Encodable {
    let p_deal_id: UUID
    let p_contract_version: Int
}

private struct StripeCheckoutStatusParameters: Encodable {
    let p_deal_id: UUID
    let p_obligation_id: UUID
    let p_quote_id: UUID
    let p_payment_intent_id: String
}

private struct DealPaymentHistoryParameters: Encodable {
    let p_deal_id: UUID
    let p_before_event_id: Int64?
    let p_limit: Int
}

private struct BrandPaymentObligationSummaryParameters: Encodable {
    let p_workspace_id: UUID
}

private struct BrandBusinessVerificationStatusParameters: Encodable {
    let p_workspace_id: UUID
}

private struct BrandBusinessVerificationStartRequest: Encodable {
    let workspace_id: UUID
    let request_id: UUID
}

private struct CreateDealPaymentObligationParameters: Encodable {
    let p_deal_id: UUID
    let p_expected_contract_version: Int
    let p_request_id: UUID
}

private struct MutateDealPaymentParameters: Encodable {
    let p_deal_id: UUID
    let p_expected_version: Int
    let p_request_id: UUID
}

private struct DealCompletionParameters: Encodable {
    let p_deal_id: UUID
    let p_expected_stage: String
    let p_request_id: UUID
}

private struct DealCompletionRequestParameters: Encodable {
    let p_deal_id: UUID
    let p_operation: DealCompletionOperation
    let p_request_id: UUID
    let p_expected_contract_version: Int?
}

private struct StripeTestPaymentIntentParameters: Encodable {
    let obligation_id: String
    let expected_quote_id: String?
    let expected_payment_intent_id: String?
}

private struct StripeTestPaymentCollectionParameters: Encodable {
    let obligation_id: String
    let expected_quote_id: String
    let expected_payment_intent_id: String
    let action = "collect"
}

private struct StripeTestPaymentIntentErrorResponse: Decodable {
    let error: String
}

private struct StripeLiveCheckoutRequest: Encodable {
    let obligation_id: UUID
    let action: String
    var expected_quote_id: UUID?
    var expected_payment_intent_id: String?
}

// This API records the contract obligation and Brand statements separately
// from provider evidence. Only a server adapter may apply settlement events.
enum DealPaymentsService {
    private struct OwnerRequestContext {
        let authClient: SupabaseClient
        let requestClient: SupabaseClient
        let ownerID: UUID
        let sessionID: UUID?
        let expectedSession: EmailRecoverySessionPolicy.Identity?
    }

    static var stripeTestPaymentIntentPreviewEnabled: Bool {
        let info = Bundle.main.infoDictionary ?? [:]
        let isEnabled = (info["COSIGN_ENABLE_STRIPE_TEST_PAYMENT_INTENT_PREVIEW"] as? String)
            .map { ["YES", "TRUE", "1"].contains($0.uppercased()) }
            ?? (info["COSIGN_ENABLE_STRIPE_TEST_PAYMENT_INTENT_PREVIEW"] as? Bool ?? false)
        guard isEnabled,
              info["COSIGN_BACKEND_ENVIRONMENT"] as? String != "production",
              let rawURL = info["COSIGN_SUPABASE_URL"] as? String,
              let components = URLComponents(string: rawURL),
              components.scheme?.lowercased() == "https",
              let host = components.host,
              SupabaseBackendHostPolicy.isStagingHost(host),
              components.user == nil, components.password == nil,
              components.port == nil, components.path.isEmpty || components.path == "/",
              components.query == nil, components.fragment == nil else {
            return false
        }
        return true
    }

    /// Keeps provider identity collection behind an explicit Staging-only
    /// switch. The provider key and Sandbox mode remain server-side only.
    static var brandBusinessVerificationPreviewEnabled: Bool {
        let info = Bundle.main.infoDictionary ?? [:]
        let isEnabled = (info["COSIGN_ENABLE_BRAND_BUSINESS_VERIFICATION_PREVIEW"] as? String)
            .map { ["YES", "TRUE", "1"].contains($0.uppercased()) }
            ?? (info["COSIGN_ENABLE_BRAND_BUSINESS_VERIFICATION_PREVIEW"] as? Bool ?? false)
        guard isEnabled,
              info["COSIGN_BACKEND_ENVIRONMENT"] as? String != "production",
              let rawURL = info["COSIGN_SUPABASE_URL"] as? String,
              let components = URLComponents(string: rawURL),
              components.scheme?.lowercased() == "https",
              let host = components.host,
              SupabaseBackendHostPolicy.isStagingHost(host),
              components.user == nil, components.password == nil,
              components.port == nil, components.path.isEmpty || components.path == "/",
              components.query == nil, components.fragment == nil else {
            return false
        }
        return true
    }

    static var brandBusinessVerificationLiveEnabled: Bool {
        BrandBusinessVerificationMode.liveStartEnabled(info: Bundle.main.infoDictionary ?? [:])
    }

    /// Controls the actual Staging checkout separately from preparing an
    /// unconfirmed PaymentIntent. This stays off until the collection key and
    /// server-side collection gate are configured for the exact Staging app.
    static var stripeTestPaymentCollectionPreviewEnabled: Bool {
        let info = Bundle.main.infoDictionary ?? [:]
        let isEnabled = (info["COSIGN_ENABLE_STRIPE_TEST_PAYMENT_COLLECTION_PREVIEW"] as? String)
            .map { ["YES", "TRUE", "1"].contains($0.uppercased()) }
            ?? (info["COSIGN_ENABLE_STRIPE_TEST_PAYMENT_COLLECTION_PREVIEW"] as? Bool ?? false)
        guard isEnabled,
              info["COSIGN_BACKEND_ENVIRONMENT"] as? String != "production",
              let rawURL = info["COSIGN_SUPABASE_URL"] as? String,
              let components = URLComponents(string: rawURL),
              components.scheme?.lowercased() == "https",
              let host = components.host,
              SupabaseBackendHostPolicy.isStagingHost(host),
              components.user == nil, components.password == nil,
              components.port == nil, components.path.isEmpty || components.path == "/",
              components.query == nil, components.fragment == nil else {
            return false
        }
        return true
    }

    static func preflight(
        dealID: UUID, expectedOwnerID: UUID, includingTestReceipt: Bool = false,
        expectedSession: EmailRecoverySessionPolicy.Identity? = nil
    ) async throws -> DealPaymentPreflight {
        let context = try await ownerRequestContext(
            expectedOwnerID: expectedOwnerID, expectedSession: expectedSession
        )
        let parameters = DealPaymentPreflightParameters(p_deal_id: dealID)
        let function = includingTestReceipt ? "get_deal_payment_preflight_record" : "get_deal_payment_preflight"
        let rows: [DealPaymentPreflight]
        do {
            rows = try await context.requestClient.rpc(function, params: parameters).execute().value
        } catch let error as PostgrestError where includingTestReceipt && error.code == "PGRST202" {
            try await verifyOwner(context, expectedOwnerID: expectedOwnerID)
            rows = try await context.requestClient.rpc("get_deal_payment_preflight", params: parameters).execute().value
        }
        try await verifyOwner(context, expectedOwnerID: expectedOwnerID)
        guard rows.count == 1, let result = rows.first,
              result.deal_id == dealID, result.isValid else {
            throw DealPaymentsServiceError.mismatchedResult
        }
        return result
    }

    static func paymentCycles(
        dealID: UUID, expectedOwnerID: UUID, expectedSession: EmailRecoverySessionPolicy.Identity? = nil
    ) async throws -> [DealPaymentCycle] {
        let context = try await ownerRequestContext(
            expectedOwnerID: expectedOwnerID, expectedSession: expectedSession
        )
        let parameters = DealPaymentCyclesParameters(p_deal_id: dealID)
        let rows: [DealPaymentCycle]
        do {
            rows = try await context.requestClient.rpc("list_deal_payment_cycle_records", params: parameters)
                .execute().value
        } catch let error as PostgrestError where error.code == "PGRST202" {
            try await verifyOwner(context, expectedOwnerID: expectedOwnerID)
            rows = try await context.requestClient.rpc("list_deal_payment_cycles", params: parameters)
                .execute().value
        }
        try await verifyOwner(context, expectedOwnerID: expectedOwnerID)
        guard DealPaymentCycle.validateSchedule(rows, dealID: dealID) else {
            throw DealPaymentsServiceError.mismatchedResult
        }
        return rows.sorted { $0.installment_sequence < $1.installment_sequence }
    }

    static func paymentCycleWork(
        dealID: UUID, contractVersion: Int, expectedOwnerID: UUID,
        expectedSession: EmailRecoverySessionPolicy.Identity? = nil
    ) async throws -> [DealPaymentCycleWork]? {
        let context = try await ownerRequestContext(
            expectedOwnerID: expectedOwnerID, expectedSession: expectedSession
        )
        let rows: [DealPaymentCycleWork]
        do {
            rows = try await context.requestClient.rpc(
                "list_my_deal_payment_cycle_work", params: DealPaymentCycleWorkParameters(
                    p_deal_id: dealID, p_contract_version: contractVersion
                )
            ).execute().value
        } catch let error as PostgrestError where error.code == "PGRST202" {
            try await verifyOwner(context, expectedOwnerID: expectedOwnerID)
            return nil
        }
        try await verifyOwner(context, expectedOwnerID: expectedOwnerID)
        return rows
    }

    static func stripeTestCheckoutStatus(
        _ attempt: StripeTestCheckoutAttempt, expectedSession: EmailRecoverySessionPolicy.Identity
    ) async throws -> StripeTestCheckoutStatus {
        guard stripeTestPaymentCollectionPreviewEnabled, attempt.isValid else {
            throw DealPaymentsServiceError.testPaymentUnavailable
        }
        let context = try await ownerRequestContext(expectedOwnerID: expectedSession.ownerID)
        try verifySession(context, expectedSession: expectedSession)
        let status: StripeTestCheckoutStatus = try await context.requestClient
            .rpc("get_my_stripe_test_checkout_status", params: StripeCheckoutStatusParameters(
                p_deal_id: attempt.dealID,
                p_obligation_id: attempt.obligationID,
                p_quote_id: attempt.quoteID,
                p_payment_intent_id: attempt.paymentIntentID
            ))
            .execute()
            .value
        try verifySession(context, expectedSession: expectedSession)
        return status
    }

    static func prepareStripeLiveCheckout(
        scope: StripeLiveCheckoutScope, target: StripeLiveCheckoutTarget
    ) async throws -> StripeLivePaymentQuote {
        let context = try await liveCheckoutContext(scope)
        try await verifyLiveCheckoutTarget(target, scope: scope, context: context)
        let quote: StripeLivePaymentQuote = try await invokeLiveCheckout(
            .init(obligation_id: target.obligationID, action: "prepare"), scope: scope, context: context
        )
        guard quote.matches(target) else { throw StripeLiveCheckoutError.reviewChanged }
        return quote
    }

    static func collectStripeLiveCheckout(
        scope: StripeLiveCheckoutScope, target: StripeLiveCheckoutTarget, reviewed: StripeLivePaymentQuote
    ) async throws -> StripeLivePaymentCollectionSession {
        guard reviewed.matches(target) else { throw StripeLiveCheckoutError.reviewChanged }
        let context = try await liveCheckoutContext(scope)
        try await verifyLiveCheckoutTarget(target, scope: scope, context: context)
        let session: StripeLivePaymentCollectionSession = try await invokeLiveCheckout(
            .init(obligation_id: target.obligationID, action: "collect", expected_quote_id: reviewed.quote_id,
                  expected_payment_intent_id: reviewed.payment_intent_id),
            scope: scope, context: context
        )
        guard session.isValid, session.quote.matchesReviewedQuote(reviewed) else {
            throw StripeLiveCheckoutError.reviewChanged
        }
        return session
    }

    static func stripeLiveCheckoutStatus(
        _ attempt: StripeLiveCheckoutAttempt, scope: StripeLiveCheckoutScope
    ) async throws -> StripeLiveCheckoutStatus {
        guard attempt.isValid, attempt.dealID == scope.dealID else { throw StripeLiveCheckoutError.reviewChanged }
        let context = try await liveCheckoutContext(scope)
        let status: StripeLiveCheckoutStatus = try await context.requestClient
            .rpc("get_my_stripe_live_checkout_status", params: StripeCheckoutStatusParameters(
                p_deal_id: attempt.dealID, p_obligation_id: attempt.obligationID,
                p_quote_id: attempt.quoteID, p_payment_intent_id: attempt.paymentIntentID
            )).execute().value
        try verifyLiveCheckoutScope(scope, context: context)
        return status
    }

    private static func liveCheckoutContext(_ scope: StripeLiveCheckoutScope) async throws -> OwnerRequestContext {
        guard StripeLiveCheckoutAvailability.isEnabled else { throw StripeLiveCheckoutError.unavailable }
        let context = try await ownerRequestContext(expectedOwnerID: scope.ownerID)
        try verifyLiveCheckoutScope(scope, context: context)
        return context
    }

    private static func verifyLiveCheckoutScope(_ scope: StripeLiveCheckoutScope, context: OwnerRequestContext) throws {
        try Task.checkCancellation()
        guard context.ownerID == scope.ownerID, context.sessionID == scope.sessionID,
              scope.matches(EmailAuthService.activeRecoveryIdentity) else { throw DealPaymentsServiceError.ownerChanged }
    }

    private static func verifyLiveCheckoutTarget(
        _ target: StripeLiveCheckoutTarget, scope: StripeLiveCheckoutScope, context: OwnerRequestContext
    ) async throws {
        let rows: [DealPaymentPreflight] = try await context.requestClient
            .rpc("get_deal_payment_preflight", params: DealPaymentPreflightParameters(p_deal_id: scope.dealID))
            .execute().value
        try verifyLiveCheckoutScope(scope, context: context)
        guard rows.count == 1, let current = rows.first, current.isValid, target.matches(current, dealID: scope.dealID) else {
            throw StripeLiveCheckoutError.reviewChanged
        }
    }

    private static func invokeLiveCheckout<Response: Decodable>(
        _ request: StripeLiveCheckoutRequest, scope: StripeLiveCheckoutScope, context: OwnerRequestContext
    ) async throws -> Response {
        do {
            let response: Response = try await context.requestClient.functions.invoke(
                "stripe-live-payment-intent", options: .init(body: request)
            )
            try verifyLiveCheckoutScope(scope, context: context)
            return response
        } catch let FunctionsError.httpError(_, data) {
            try verifyLiveCheckoutScope(scope, context: context)
            let error = try? JSONDecoder().decode(StripeTestPaymentIntentErrorResponse.self, from: data)
            switch error?.error {
            case "brand_business_verification_required": throw StripeLiveCheckoutError.verificationRequired
            case "brand_payment_permission_required": throw StripeLiveCheckoutError.spendingAccessRequired
            case "payment_intent_needs_reconciliation": throw StripeLiveCheckoutError.reconciliationRequired
            case "live_payment_review_changed", "live_payment_not_collectable", "payment_intent_unavailable",
                 "payment_cycle_not_due", "payment_cycle_work_not_approved": throw StripeLiveCheckoutError.reviewChanged
            default: throw StripeLiveCheckoutError.unavailable
            }
        }
    }

    static func brandPaymentObligationSummary(
        workspaceID: UUID, expectedOwnerID: UUID
    ) async throws -> [BrandPaymentObligationSummary] {
        let context = try await ownerRequestContext(expectedOwnerID: expectedOwnerID)
        let rows: [BrandPaymentObligationSummary] = try await context.requestClient
            .rpc("get_brand_payment_obligation_summary", params:
                BrandPaymentObligationSummaryParameters(p_workspace_id: workspaceID))
            .execute()
            .value
        try await verifyOwner(context, expectedOwnerID: expectedOwnerID)
        guard rows.allSatisfy(\.isValid), Set(rows.map(\.currency_code)).count == rows.count else {
            throw DealPaymentsServiceError.mismatchedResult
        }
        return rows
    }

    static func brandBusinessVerificationStatus(
        workspaceID: UUID, expectedOwnerID: UUID
    ) async throws -> BrandBusinessVerificationStatus {
        guard let mode = BrandBusinessVerificationMode.workspaceMode(info: Bundle.main.infoDictionary ?? [:]) else {
            throw DealPaymentsServiceError.businessVerificationUnavailable
        }
        let verificationSession = EmailAuthService.activeRecoveryIdentity
        try requireLiveVerificationSession(verificationSession, mode: mode, ownerID: expectedOwnerID)
        let context = try await ownerRequestContext(expectedOwnerID: expectedOwnerID)
        try requireLiveVerificationSession(verificationSession, mode: mode, ownerID: expectedOwnerID)
        let rows: [BrandBusinessVerificationStatus] = try await context.requestClient
            .rpc(mode.statusRPC, params:
                BrandBusinessVerificationStatusParameters(p_workspace_id: workspaceID))
            .execute()
            .value
        try await verifyOwner(context, expectedOwnerID: expectedOwnerID)
        try requireLiveVerificationSession(verificationSession, mode: mode, ownerID: expectedOwnerID)
        guard rows.count == 1, let result = rows.first, result.isValid, mode.acceptsProvider(result.provider_code) else {
            throw DealPaymentsServiceError.mismatchedResult
        }
        return result
    }

    /// Opens a provider-hosted verification flow for the authenticated Brand
    /// workspace owner. Cosign sends only the workspace UUID and request ID;
    /// business identity documents remain with the provider.
    static func startBrandBusinessVerification(
        workspaceID: UUID, expectedOwnerID: UUID, requestID: UUID
    ) async throws -> BrandBusinessVerificationStartReceipt {
        guard let mode = BrandBusinessVerificationMode.workspaceMode(info: Bundle.main.infoDictionary ?? [:]),
              mode == .live ? brandBusinessVerificationLiveEnabled : brandBusinessVerificationPreviewEnabled else {
            throw DealPaymentsServiceError.businessVerificationUnavailable
        }
        let verificationSession = EmailAuthService.activeRecoveryIdentity
        try requireLiveVerificationSession(verificationSession, mode: mode, ownerID: expectedOwnerID)
        let context = try await ownerRequestContext(expectedOwnerID: expectedOwnerID)
        try requireLiveVerificationSession(verificationSession, mode: mode, ownerID: expectedOwnerID)
        try Task.checkCancellation()
        do {
            let receipt: BrandBusinessVerificationStartReceipt = try await context.requestClient.functions
                .invoke(
                    mode.startFunction,
                    options: .init(body: BrandBusinessVerificationStartRequest(
                        workspace_id: workspaceID,
                        request_id: requestID
                    ))
                )
            try await verifyOwner(context, expectedOwnerID: expectedOwnerID)
            try requireLiveVerificationSession(verificationSession, mode: mode, ownerID: expectedOwnerID)
            guard receipt.isValid else {
                throw DealPaymentsServiceError.mismatchedResult
            }
            return receipt
        } catch let FunctionsError.httpError(status, data) {
            try await verifyOwner(context, expectedOwnerID: expectedOwnerID)
            try requireLiveVerificationSession(verificationSession, mode: mode, ownerID: expectedOwnerID)
            let error = try? JSONDecoder().decode(
                StripeTestPaymentIntentErrorResponse.self, from: data
            )
            switch error?.error {
            case "brand_workspace_owner_required":
                throw DealPaymentsServiceError.brandWorkspaceOwnerRequired
            case "verification_not_configured":
                throw DealPaymentsServiceError.businessVerificationNotConfigured
            case "verification_link_unavailable":
                throw DealPaymentsServiceError.businessVerificationLinkUnavailable
            case "verification_attempt_rejected" where status == 409:
                throw DealPaymentsServiceError.businessVerificationRejected
            case "verification_attempt_superseded" where status == 409:
                throw DealPaymentsServiceError.businessVerificationAttemptSuperseded
            case "verification_attempt_restart_required" where status == 409:
                throw DealPaymentsServiceError.businessVerificationRestartRequired
            case "not_found":
                throw DealPaymentsServiceError.businessVerificationUnavailable
            default:
                throw DealPaymentsServiceError.mismatchedResult
            }
        }
    }

    private static func requireLiveVerificationSession(
        _ identity: EmailRecoverySessionPolicy.Identity?, mode: BrandBusinessVerificationMode, ownerID: UUID
    ) throws {
        guard mode == .live else { return }
        guard let identity, identity.ownerID == ownerID, let sessionID = identity.sessionID,
              let active = EmailAuthService.activeRecoveryIdentity,
              active.ownerID == ownerID, active.sessionID == sessionID else {
            throw DealPaymentsServiceError.ownerChanged
        }
    }

    /// Creates or returns the idempotently bound Staging Test-mode intent for
    /// an existing obligation. The server derives its amount from signed terms
    /// and never returns a client secret, so this action cannot collect money.
    static func prepareStripeTestPaymentIntent(
        obligationID: UUID,
        expectedOwnerID: UUID,
        expectedAmountMinor: Int64,
        expectedCurrencyCode: String,
        reviewSession: EmailRecoverySessionPolicy.Identity? = nil,
        savedAttempt: StripeTestCheckoutAttempt? = nil
    ) async throws -> StripeTestPaymentIntentReceipt {
        let preparationEnabled = reviewSession == nil
            ? stripeTestPaymentIntentPreviewEnabled : stripeTestPaymentCollectionPreviewEnabled
        guard preparationEnabled else {
            throw DealPaymentsServiceError.testPaymentUnavailable
        }
        guard expectedAmountMinor > 0,
              expectedCurrencyCode.range(of: "^[A-Z]{3}$", options: .regularExpression) != nil else {
            throw DealPaymentsServiceError.invalidRequest
        }
        if let savedAttempt {
            guard reviewSession != nil, savedAttempt.isValid, savedAttempt.obligationID == obligationID else {
                throw DealPaymentsServiceError.invalidRequest
            }
        }

        let context = try await ownerRequestContext(
            expectedOwnerID: expectedOwnerID, expectedSession: reviewSession
        )
        do {
            let receipt: StripeTestPaymentIntentReceipt = try await context.requestClient.functions
                .invoke(
                    "stripe-test-payment-intent",
                    options: .init(body: StripeTestPaymentIntentParameters(
                        obligation_id: obligationID.uuidString.lowercased(),
                        expected_quote_id: savedAttempt?.quoteID.uuidString.lowercased(),
                        expected_payment_intent_id: savedAttempt?.paymentIntentID
                    ))
                )
            try await verifyOwner(context, expectedOwnerID: expectedOwnerID)
            guard receipt.isValid(
                obligationID: obligationID,
                amountMinor: expectedAmountMinor,
                currencyCode: expectedCurrencyCode
            ) else {
                throw DealPaymentsServiceError.mismatchedResult
            }
            if let savedAttempt,
               receipt.quote_id != savedAttempt.quoteID || receipt.payment_intent_id != savedAttempt.paymentIntentID {
                throw DealPaymentsServiceError.testPaymentNeedsReconciliation
            }
            return receipt
        } catch let FunctionsError.httpError(_, data) {
            try await verifyOwner(context, expectedOwnerID: expectedOwnerID)
            let error = try? JSONDecoder().decode(
                StripeTestPaymentIntentErrorResponse.self, from: data
            )
            switch error?.error {
            case "not_found", "test_payments_not_configured":
                throw DealPaymentsServiceError.testPaymentUnavailable
            case "test_payment_quote_unavailable":
                throw DealPaymentsServiceError.testPaymentQuoteUnavailable
            case "brand_business_verification_required":
                throw DealPaymentsServiceError.brandBusinessVerificationRequired
            case "brand_payment_permission_required":
                throw DealPaymentsServiceError.brandPaymentPermissionRequired
            case "payment_intent_needs_reconciliation", "test_payment_review_changed":
                throw DealPaymentsServiceError.testPaymentNeedsReconciliation
            case "payment_intent_unavailable":
                throw DealPaymentsServiceError.testPaymentNotEligible
            default:
                throw DealPaymentsServiceError.mismatchedResult
            }
        }
    }

    /// Requests an owner-authorized, server-priced Staging Test-mode checkout.
    /// The short-lived client secret is only returned by the explicitly
    /// enabled Staging collection action and is never saved by Cosign.
    static func collectStripeTestPayment(
        obligationID: UUID,
        expectedSession: EmailRecoverySessionPolicy.Identity,
        expectedAmountMinor: Int64,
        expectedCurrencyCode: String,
        reviewedQuote: StripeTestPaymentIntentReceipt
    ) async throws -> StripeTestPaymentCollectionSession {
        guard stripeTestPaymentCollectionPreviewEnabled else {
            throw DealPaymentsServiceError.testPaymentUnavailable
        }
        guard reviewedQuote.isValid(
            obligationID: obligationID, amountMinor: expectedAmountMinor, currencyCode: expectedCurrencyCode
        ) else {
            throw DealPaymentsServiceError.invalidRequest
        }

        let context = try await ownerRequestContext(expectedOwnerID: expectedSession.ownerID)
        try verifySession(context, expectedSession: expectedSession)
        do {
            let session: StripeTestPaymentCollectionSession = try await context.requestClient.functions
                .invoke(
                    "stripe-test-payment-intent",
                    options: .init(body: StripeTestPaymentCollectionParameters(
                        obligation_id: obligationID.uuidString.lowercased(),
                        expected_quote_id: reviewedQuote.quote_id.uuidString.lowercased(),
                        expected_payment_intent_id: reviewedQuote.payment_intent_id
                    ))
                )
            try verifySession(context, expectedSession: expectedSession)
            guard session.isValid(
                obligationID: obligationID,
                amountMinor: expectedAmountMinor,
                currencyCode: expectedCurrencyCode
            ) else {
                throw DealPaymentsServiceError.mismatchedResult
            }
            if !session.matchesReviewedQuote(reviewedQuote) {
                throw DealPaymentsServiceError.testPaymentReviewChanged
            }
            return session
        } catch let FunctionsError.httpError(_, data) {
            try verifySession(context, expectedSession: expectedSession)
            let error = try? JSONDecoder().decode(
                StripeTestPaymentIntentErrorResponse.self, from: data
            )
            switch error?.error {
            case "not_found", "test_payments_not_configured", "test_payment_collection_unavailable":
                throw DealPaymentsServiceError.testPaymentUnavailable
            case "test_payment_quote_unavailable":
                throw DealPaymentsServiceError.testPaymentQuoteUnavailable
            case "brand_business_verification_required":
                throw DealPaymentsServiceError.brandBusinessVerificationRequired
            case "brand_payment_permission_required":
                throw DealPaymentsServiceError.brandPaymentPermissionRequired
            case "payment_intent_needs_reconciliation":
                throw DealPaymentsServiceError.testPaymentNeedsReconciliation
            case "test_payment_review_changed":
                throw DealPaymentsServiceError.testPaymentReviewChanged
            case "payment_intent_unavailable", "test_payment_not_collectable":
                throw DealPaymentsServiceError.testPaymentNotEligible
            default:
                throw DealPaymentsServiceError.mismatchedResult
            }
        }
    }

    static func history(
        dealID: UUID,
        expectedOwnerID: UUID,
        beforeEventID: Int64? = nil,
        limit: Int = 25,
        expectedSession: EmailRecoverySessionPolicy.Identity? = nil
    ) async throws -> [DealPaymentHistoryEvent] {
        guard (1...50).contains(limit), beforeEventID.map({ $0 > 0 }) ?? true else {
            throw DealPaymentsServiceError.invalidRequest
        }
        let context = try await ownerRequestContext(
            expectedOwnerID: expectedOwnerID, expectedSession: expectedSession
        )
        let parameters = DealPaymentHistoryParameters(p_deal_id: dealID, p_before_event_id: beforeEventID, p_limit: limit)
        let rows: [DealPaymentHistoryEvent]
        do {
            rows = try await context.requestClient.rpc("list_deal_payment_event_records", params: parameters)
                .execute().value
        } catch let error as PostgrestError where error.code == "PGRST202" {
            try await verifyOwner(context, expectedOwnerID: expectedOwnerID)
            rows = try await context.requestClient.rpc("list_deal_payment_event_history", params: parameters)
                .execute().value
        }
        try await verifyOwner(context, expectedOwnerID: expectedOwnerID)
        let hasConsistentPaginationFlag = Set(rows.map(\.has_more)).count <= 1
        let isNewestFirst = zip(rows, rows.dropFirst()).allSatisfy {
            $0.event_id > $1.event_id
        }
        let cursorIsExclusive = beforeEventID.map { cursor in
            rows.allSatisfy { $0.event_id < cursor }
        } ?? true
        guard rows.count <= limit,
              rows.allSatisfy({ $0.isValid(for: dealID) }),
              hasConsistentPaginationFlag, isNewestFirst, cursorIsExclusive else {
            throw DealPaymentsServiceError.mismatchedResult
        }
        return rows
    }

    static func obligationReceipt(
        dealID: UUID,
        expectedOwnerID: UUID,
        expectedContractVersion: Int,
        requestID: UUID
    ) async throws -> DealObligationReceipt? {
        guard expectedContractVersion > 0 else { throw DealPaymentsServiceError.invalidRequest }
        let context = try await ownerRequestContext(expectedOwnerID: expectedOwnerID)
        let rows: [DealObligationReceipt] = try await context.requestClient
            .rpc("get_my_deal_obligation_receipt", params: CreateDealPaymentObligationParameters(
                p_deal_id: dealID, p_expected_contract_version: expectedContractVersion, p_request_id: requestID
            ))
            .execute()
            .value
        try await verifyOwner(context, expectedOwnerID: expectedOwnerID)
        if rows.isEmpty { return nil }
        guard rows.count == 1, let receipt = rows.first,
              receipt.matches(dealID: dealID, contractVersion: expectedContractVersion, requestID: requestID) else {
            throw DealPaymentsServiceError.mismatchedResult
        }
        return receipt
    }

    static func createObligation(
        dealID: UUID,
        expectedOwnerID: UUID,
        expectedContractVersion: Int,
        requestID: UUID
    ) async throws -> DealPaymentObligation {
        guard expectedContractVersion > 0 else {
            throw DealPaymentsServiceError.invalidRequest
        }
        let context = try await ownerRequestContext(expectedOwnerID: expectedOwnerID)
        let rows: [DealPaymentObligation] = try await context.requestClient
            .rpc("create_deal_payment_obligation", params:
                CreateDealPaymentObligationParameters(
                    p_deal_id: dealID,
                    p_expected_contract_version: expectedContractVersion,
                    p_request_id: requestID
                ))
            .execute()
            .value
        try await verifyOwner(context, expectedOwnerID: expectedOwnerID)
        guard rows.count == 1, let result = rows.first,
              result.deal_id == dealID,
              result.contract_version == expectedContractVersion,
              result.isValid else {
            throw DealPaymentsServiceError.mismatchedResult
        }
        return result
    }

    static func markCompletion(
        dealID: UUID,
        expectedOwnerID: UUID,
        requestID: UUID
    ) async throws -> DealCompletionResult {
        let context = try await ownerRequestContext(expectedOwnerID: expectedOwnerID)
        let rows: [DealCompletionResult] = try await context.requestClient
            .rpc("mark_deal_completion", params: DealCompletionParameters(
                p_deal_id: dealID,
                p_expected_stage: "in_progress",
                p_request_id: requestID
            ))
            .execute()
            .value
        try await verifyOwner(context, expectedOwnerID: expectedOwnerID)
        guard rows.count == 1, let result = rows.first,
              result.matches(dealID: dealID, operation: .markComplete) else {
            throw DealPaymentsServiceError.mismatchedResult
        }
        return result
    }

    static func approveCompletion(
        dealID: UUID,
        expectedOwnerID: UUID,
        requestID: UUID
    ) async throws -> DealCompletionResult {
        let context = try await ownerRequestContext(expectedOwnerID: expectedOwnerID)
        let rows: [DealCompletionResult] = try await context.requestClient
            .rpc("approve_deal_completion", params: DealCompletionParameters(
                p_deal_id: dealID,
                p_expected_stage: "creator_marked_complete",
                p_request_id: requestID
            ))
            .execute()
            .value
        try await verifyOwner(context, expectedOwnerID: expectedOwnerID)
        guard rows.count == 1, let result = rows.first,
              result.matches(dealID: dealID, operation: .approveCompletion) else {
            throw DealPaymentsServiceError.mismatchedResult
        }
        return result
    }

    static func completionReceipt(
        dealID: UUID, operation: DealCompletionOperation, expectedContractVersion: Int?,
        requestID: UUID, expectedOwnerID: UUID, expectedSession: EmailRecoverySessionPolicy.Identity? = nil
    ) async throws -> DealCompletionResult? {
        try await completionResult(
            "get_my_deal_completion_receipt", dealID: dealID, operation: operation,
            expectedContractVersion: expectedContractVersion, requestID: requestID,
            expectedOwnerID: expectedOwnerID, expectedSession: expectedSession
        )
    }

    static func completionStatus(
        dealID: UUID, workspaceID: UUID?, expectedOwnerID: UUID,
        expectedSession: EmailRecoverySessionPolicy.Identity? = nil
    ) async throws -> DealCompletionStatus {
        let context = try await ownerRequestContext(expectedOwnerID: expectedOwnerID, expectedSession: expectedSession)
        let rows: [DealCompletionStatus]
        do {
            rows = try await context.requestClient
                .rpc("get_my_deal_completion_status", params: DealCompletionStatusParameters(
                    p_deal_id: dealID, p_workspace_id: workspaceID
                )).execute().value
        } catch {
            if let expectedSession { try verifySession(context, expectedSession: expectedSession) }
            throw error
        }
        try await verifyOwner(context, expectedOwnerID: expectedOwnerID)
        guard rows.count == 1, let status = rows.first,
              status.matches(dealID: dealID, workspaceID: workspaceID) else {
            throw DealPaymentsServiceError.mismatchedResult
        }
        return status
    }

    static func submitCompletion(
        dealID: UUID, operation: DealCompletionOperation, expectedContractVersion: Int,
        requestID: UUID, expectedOwnerID: UUID, expectedSession: EmailRecoverySessionPolicy.Identity? = nil
    ) async throws -> DealCompletionResult {
        guard let result = try await completionResult(
            "submit_my_deal_completion_action", dealID: dealID, operation: operation,
            expectedContractVersion: expectedContractVersion, requestID: requestID,
            expectedOwnerID: expectedOwnerID, expectedSession: expectedSession
        ) else {
            throw DealPaymentsServiceError.mismatchedResult
        }
        return result
    }

    private static func completionResult(
        _ rpc: String, dealID: UUID, operation: DealCompletionOperation, expectedContractVersion: Int?,
        requestID: UUID, expectedOwnerID: UUID, expectedSession: EmailRecoverySessionPolicy.Identity?
    ) async throws -> DealCompletionResult? {
        guard expectedContractVersion.map({ $0 > 0 }) ?? true else {
            throw DealPaymentsServiceError.invalidRequest
        }
        let context = try await ownerRequestContext(expectedOwnerID: expectedOwnerID, expectedSession: expectedSession)
        let rows: [DealCompletionResult]
        do {
            rows = try await context.requestClient.rpc(
                rpc, params: DealCompletionRequestParameters(
                    p_deal_id: dealID, p_operation: operation, p_request_id: requestID,
                    p_expected_contract_version: expectedContractVersion
                )
            ).execute().value
        } catch {
            if let expectedSession { try verifySession(context, expectedSession: expectedSession) }
            throw error
        }
        try await verifyOwner(context, expectedOwnerID: expectedOwnerID)
        if rows.isEmpty { return nil }
        guard rows.count == 1, let result = rows.first,
              result.matches(dealID: dealID, operation: operation,
                             contractVersion: expectedContractVersion, requestID: requestID) else {
            throw DealPaymentsServiceError.mismatchedResult
        }
        return result
    }

    static func recordSubmission(
        dealID: UUID,
        expectedOwnerID: UUID,
        expectedVersion: Int,
        requestID: UUID
    ) async throws -> BrandPaymentSubmissionResult {
        guard expectedVersion > 0 else {
            throw DealPaymentsServiceError.invalidRequest
        }
        let context = try await ownerRequestContext(expectedOwnerID: expectedOwnerID)
        let rows: [BrandPaymentSubmissionResult] = try await context.requestClient
            .rpc("record_brand_payment_submission", params: MutateDealPaymentParameters(
                p_deal_id: dealID,
                p_expected_version: expectedVersion,
                p_request_id: requestID
            ))
            .execute()
            .value
        try await verifyOwner(context, expectedOwnerID: expectedOwnerID)
        guard rows.count == 1, let result = rows.first,
              result.deal_id == dealID, result.isValid else {
            throw DealPaymentsServiceError.mismatchedResult
        }
        return result
    }

    /// Withdraws the Brand's submission report only; it does not cancel a bank
    /// transfer or change the provider-confirmed funding state.
    static func recordSubmissionCancellation(
        dealID: UUID,
        expectedOwnerID: UUID,
        expectedVersion: Int,
        requestID: UUID
    ) async throws -> BrandPaymentSubmissionCancellationResult {
        guard expectedVersion > 0 else {
            throw DealPaymentsServiceError.invalidRequest
        }
        let context = try await ownerRequestContext(expectedOwnerID: expectedOwnerID)
        let rows: [BrandPaymentSubmissionCancellationResult] = try await context.requestClient
            .rpc(
                "record_brand_payment_submission_cancellation",
                params: MutateDealPaymentParameters(
                    p_deal_id: dealID,
                    p_expected_version: expectedVersion,
                    p_request_id: requestID
                )
            )
            .execute()
            .value
        try await verifyOwner(context, expectedOwnerID: expectedOwnerID)
        guard rows.count == 1, let result = rows.first,
              result.deal_id == dealID, result.isValid else {
            throw DealPaymentsServiceError.mismatchedResult
        }
        return result
    }

    private static func ownerRequestContext(
        expectedOwnerID: UUID, expectedSession: EmailRecoverySessionPolicy.Identity? = nil
    ) async throws -> OwnerRequestContext {
        let authClient = try CosignBackend.client
        let session = try await authClient.auth.session
        guard session.user.id == expectedOwnerID else {
            throw DealPaymentsServiceError.ownerChanged
        }
        let requestClient = try CosignBackend.client(accessToken: session.accessToken)
        let context = OwnerRequestContext(
            authClient: authClient, requestClient: requestClient, ownerID: session.user.id,
            sessionID: EmailAuthService.recoveryIdentity(session).sessionID, expectedSession: expectedSession
        )
        try await verifyOwner(context, expectedOwnerID: expectedOwnerID)
        return context
    }

    private static func verifySession(
        _ context: OwnerRequestContext, expectedSession: EmailRecoverySessionPolicy.Identity
    ) throws {
        guard !Task.isCancelled, context.ownerID == expectedSession.ownerID,
              let sessionID = expectedSession.sessionID, context.sessionID == sessionID,
              context.authClient.auth.currentSession.map(EmailAuthService.recoveryIdentity) == expectedSession else {
            throw DealPaymentsServiceError.ownerChanged
        }
    }

    private static func verifyOwner(
        _ context: OwnerRequestContext, expectedOwnerID: UUID
    ) async throws {
        let activeOwnerID = try await context.authClient.auth.session.user.id
        guard context.ownerID == expectedOwnerID && activeOwnerID == expectedOwnerID else {
            throw DealPaymentsServiceError.ownerChanged
        }
        if let expectedSession = context.expectedSession {
            try verifySession(context, expectedSession: expectedSession)
        }
    }
}
