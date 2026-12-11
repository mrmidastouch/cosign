import Foundation
import Security
import Supabase

enum BrandContractState: String, Decodable {
    case draftGenerated = "draft_generated"
    case brandReview = "brand_review"
    case sent
    case creatorReview = "creator_review"
    case negotiating
    case superseded
    case signed
    case withdrawnPreStart = "withdrawn_pre_start"
    case voided
    case completedArchive = "completed_archive"

    var title: String {
        switch self {
        case .draftGenerated: "Unsent draft"
        case .brandReview: "Brand review"
        case .sent: "Sent to Creator"
        case .creatorReview: "Creator review"
        case .negotiating: "In discussion"
        case .superseded: "Superseded"
        case .signed: "Signed"
        case .withdrawnPreStart: "Withdrawn"
        case .voided: "Voided"
        case .completedArchive: "Archived"
        }
    }
}

enum BrandContractDealStage: String, Decodable {
    case acceptedOrOutreach = "accepted_or_outreach"
    case contractPending = "contract_pending"
    case signedPreStart = "signed_pre_start"
    case inProgress = "in_progress"
    case creatorMarkedComplete = "creator_marked_complete"
    case brandDispute = "brand_dispute"
    case approved
    case paymentDue = "payment_due"
    case paymentInProgress = "payment_in_progress"
    case completed
    case readOnlyArchive = "read_only_archive"

    var isEditableDraft: Bool {
        self == .acceptedOrOutreach || self == .contractPending
    }

    var paymentDisclosure: BrandContractPaymentDisclosure? {
        switch self {
        case .approved:
            BrandContractPaymentDisclosure(
                title: "Work approved",
                detail: "The Brand can record the signed payment obligation next. Payment status shows whether checkout is available; keep payment in Cosign."
            )
        case .paymentDue:
            BrandContractPaymentDisclosure(
                title: "Payment due",
                detail: "Review the signed obligation in the deal’s Payment section. Checkout is available only when that exact obligation is eligible; keep payment in Cosign."
            )
        case .paymentInProgress:
            BrandContractPaymentDisclosure(
                title: "Payment marked in progress",
                detail: "This older payment status isn’t verified by Cosign. New payments must use Cosign checkout."
            )
        case .completed:
            BrandContractPaymentDisclosure(
                title: "Deal completed",
                detail: "Cosign does not verify whether the campaign payment was transferred."
            )
        case .acceptedOrOutreach, .contractPending, .signedPreStart, .inProgress,
             .creatorMarkedComplete, .brandDispute, .readOnlyArchive:
            nil
        }
    }
}

struct BrandContractPaymentDisclosure: Equatable {
    let title: String
    let detail: String
}

enum BrandContractPaymentSchedule: String, CaseIterable, Codable, Identifiable, Sendable {
    case weekly
    case biweekly
    case monthly
    case onCompletion = "on_completion"

    var id: String { rawValue }
    var title: String {
        switch self {
        case .weekly: "Weekly"
        case .biweekly: "Bi-weekly"
        case .monthly: "Monthly"
        case .onCompletion: "On completion"
        }
    }
}

/// An exact allocation included in the signed contract terms. Dates are
/// calendar dates, not timestamps, so the same due date is shown to both
/// parties regardless of their local time zone.
struct BrandContractInstallmentTerm: Codable, Equatable, Identifiable, Sendable {
    let sequence: Int
    let amount_minor: Int64
    let due_on: String
    /// Pinned work items that must be Brand-approved before this payment
    /// cycle can become payable. Multiple cycles may cover the same item when
    /// a contract splits payment for a single deliverable across dates.
    let deliverable_ids: [UUID]

    var id: Int { sequence }

    init(
        sequence: Int,
        amount_minor: Int64,
        due_on: String,
        deliverable_ids: [UUID] = []
    ) {
        self.sequence = sequence
        self.amount_minor = amount_minor
        self.due_on = due_on
        self.deliverable_ids = deliverable_ids
    }

    private enum CodingKeys: String, CodingKey {
        case sequence
        case amount_minor
        case due_on
        case deliverable_ids
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        sequence = try values.decode(Int.self, forKey: .sequence)
        amount_minor = try values.decode(Int64.self, forKey: .amount_minor)
        due_on = try values.decode(String.self, forKey: .due_on)
        deliverable_ids = try values.decodeIfPresent([UUID].self, forKey: .deliverable_ids) ?? []
    }
}

enum BrandContractInstallmentPlanRules {
    static let maximumInstallments = PaymentLifecycle.maximumInstallments

    /// The server compares calendar dates in UTC. Keep the picker at least at
    /// that UTC date while also respecting the device's local current date.
    static func firstDueDateMinimum(
        now: Date = .now,
        timeZone: TimeZone = .current
    ) -> Date {
        var localCalendar = Calendar(identifier: .gregorian)
        localCalendar.timeZone = timeZone
        let localToday = localCalendar.startOfDay(for: now)

        var utcCalendar = Calendar(identifier: .gregorian)
        utcCalendar.timeZone = TimeZone(secondsFromGMT: 0) ?? timeZone
        let utcComponents = utcCalendar.dateComponents([.year, .month, .day], from: now)
        guard let utcDateInLocalCalendar = localCalendar.date(from: utcComponents) else {
            return localToday
        }
        return max(localToday, localCalendar.startOfDay(for: utcDateInLocalCalendar))
    }

    static func datePickerMinimum(
        savedFirstDueDate: Date?, now: Date = .now, timeZone: TimeZone = .current
    ) -> Date {
        let currentMinimum = firstDueDateMinimum(now: now, timeZone: timeZone)
        guard let savedFirstDueDate else { return currentMinimum }
        return min(savedFirstDueDate, currentMinimum)
    }

    static func canSaveFirstDueDate(
        _ date: Date, now: Date = .now, timeZone: TimeZone = .current
    ) -> Bool {
        date >= firstDueDateMinimum(now: now, timeZone: timeZone)
    }

    static func makeDueDates(
        schedule: BrandContractPaymentSchedule?,
        count: Int,
        firstDueDate: Date
    ) -> [String] {
        guard let schedule, schedule != .onCompletion,
              (2...maximumInstallments).contains(count) else { return [] }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        let firstDate = calendar.startOfDay(for: firstDueDate)
        return (0..<count).compactMap { index -> String? in
            let dueDate: Date?
            switch schedule {
            case .weekly:
                dueDate = calendar.date(byAdding: .day, value: index * 7, to: firstDate)
            case .biweekly:
                dueDate = calendar.date(byAdding: .day, value: index * 14, to: firstDate)
            case .monthly:
                dueDate = calendar.date(byAdding: .month, value: index, to: firstDate)
            case .onCompletion:
                dueDate = nil
            }
            guard let dueDate else { return nil }
            return formattedDate(dueDate)
        }
    }

    static func amountMinor(from input: String, currencyCode: String?) -> Int64? {
        guard let currencyCode,
              let fractionDigits = CosignCurrencyRules.fractionDigits(for: currencyCode) else {
            return nil
        }
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let localeSeparator = Locale.current.decimalSeparator ?? "."
        let normalized = localeSeparator == "."
            ? trimmed
            : trimmed.replacingOccurrences(of: localeSeparator, with: ".")
        let fractionPattern = fractionDigits == 0
            ? ""
            : "(?:\\.[0-9]{1,\(fractionDigits)})?"
        guard normalized.range(
            of: "^(?:0|[1-9][0-9]{0,15})\(fractionPattern)$",
            options: .regularExpression
        ) != nil,
        var major = Decimal(string: normalized, locale: Locale(identifier: "en_US_POSIX")) else {
            return nil
        }
        var scale = Decimal(1)
        for _ in 0..<fractionDigits { scale *= 10 }
        var minor = Decimal()
        guard NSDecimalMultiply(&minor, &major, &scale, .plain) == .noError else { return nil }
        var rounded = Decimal()
        NSDecimalRound(&rounded, &minor, 0, .plain)
        guard rounded == minor,
              rounded > 0,
              rounded <= Decimal(PaymentLifecycle.maximumSafeMinorUnits) else { return nil }
        return NSDecimalNumber(decimal: rounded).int64Value
    }

    static func amountInput(from minor: Int64, currencyCode: String?) -> String {
        guard let currencyCode,
              let fractionDigits = CosignCurrencyRules.fractionDigits(for: currencyCode) else {
            return ""
        }
        let value = NSDecimalNumber(value: minor)
            .multiplying(byPowerOf10: Int16(-fractionDigits))
        return value.stringValue
    }

    static func isValid(
        _ plan: [BrandContractInstallmentTerm],
        schedule: BrandContractPaymentSchedule?,
        totalMinor: Int64?,
        availableDeliverableIDs: Set<UUID>? = nil
    ) -> Bool {
        guard let schedule, schedule != .onCompletion,
              let totalMinor, totalMinor > 0,
              totalMinor <= PaymentLifecycle.maximumSafeMinorUnits,
              (2...maximumInstallments).contains(plan.count),
              plan.enumerated().allSatisfy({ pair in
                  let (offset, item) = pair
                  return item.sequence == offset + 1
                      && item.amount_minor > 0
                      && item.amount_minor <= PaymentLifecycle.maximumSafeMinorUnits
                      && !item.deliverable_ids.isEmpty
                      && Set(item.deliverable_ids).count == item.deliverable_ids.count
                      && (availableDeliverableIDs.map {
                          Set(item.deliverable_ids).isSubset(of: $0)
                      } ?? true)
                      && parseDate(item.due_on) != nil
              }) else { return false }
        var total: Int64 = 0
        for item in plan {
            let (next, overflow) = total.addingReportingOverflow(item.amount_minor)
            guard !overflow else { return false }
            total = next
        }
        let assignedDeliverableIDs = Set(plan.flatMap(\.deliverable_ids))
        guard total == totalMinor,
              availableDeliverableIDs.map({ $0.isSubset(of: assignedDeliverableIDs) }) ?? true,
              let firstDueDate = plan.first.flatMap({ parseDate($0.due_on) }) else { return false }
        return makeDueDates(
            schedule: schedule,
            count: plan.count,
            firstDueDate: firstDueDate
        ) == plan.map(\.due_on)
    }

    static func parseDate(_ value: String, timeZone: TimeZone = .current) -> Date? {
        guard value.range(of: "^\\d{4}-\\d{2}-\\d{2}$", options: .regularExpression) != nil else {
            return nil
        }
        let formatter = dateFormatter()
        formatter.timeZone = timeZone
        guard let parsed = formatter.date(from: value), formatter.string(from: parsed) == value else {
            return nil
        }
        return parsed
    }

    private static func formattedDate(_ value: Date) -> String {
        dateFormatter().string(from: value)
    }

    private static func dateFormatter() -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = .current
        formatter.dateFormat = "yyyy-MM-dd"
        formatter.isLenient = false
        return formatter
    }
}

enum CosignCurrencyRules {
    // Campaign payment terms are persisted and can become signed deal terms.
    // Require a known ISO 4217 code before treating a currency as supported.
    static func fractionDigits(for rawCode: String) -> Int? {
        let code = rawCode.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard code.range(of: "^[A-Z]{3}$", options: .regularExpression) != nil,
              Locale.commonISOCurrencyCodes.contains(code) else { return nil }
        let formatter = NumberFormatter()
        formatter.numberStyle = .currency
        formatter.currencyCode = code
        let digits = formatter.maximumFractionDigits
        guard (0...3).contains(digits) else { return nil }
        return digits
    }
}

/// Local guidance only; the server still checks the signed contract and deal
/// stage before it records a payment obligation.
enum BrandContractPaymentReadiness: Equatable {
    case chooseSchedule
    case commissionUnsupported
    case flatFeeRequired
    case currencyRequired
    case compatible

    var isCompatible: Bool { self == .compatible }

    var message: String {
        switch self {
        case .chooseSchedule:
            "Choose a payment schedule before saving or sending this agreement."
        case .commissionUnsupported:
            "Commission terms aren’t supported by Cosign checkout. Use a supported flat fee before signing."
        case .flatFeeRequired:
            "Cosign checkout requires a positive flat fee. Update the payment terms before signing."
        case .currencyRequired:
            "Choose a supported currency before signing the payment terms."
        case .compatible:
            "The fee and schedule are supported. Payment remains subject to Cosign availability and approval requirements."
        }
    }

    static func evaluate(
        schedule: BrandContractPaymentSchedule?,
        flatPayMinor: Int64?,
        currencyCode: String?,
        commissionTerms: String?
    ) -> Self {
        guard schedule != nil else { return .chooseSchedule }
        // Installment schedules are supported by the contract and payment
        // lifecycle. Their exact amount/date/deliverable plan is validated by
        // BrandContractInstallmentPlanRules before saving or sending.
        if let commissionTerms,
           !commissionTerms.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return .commissionUnsupported
        }
        guard let flatPayMinor, flatPayMinor > 0,
              flatPayMinor <= PaymentLifecycle.maximumSafeMinorUnits else {
            return .flatFeeRequired
        }
        guard let currencyCode,
              CosignCurrencyRules.fractionDigits(for: currencyCode) != nil else {
            return .currencyRequired
        }
        return .compatible
    }
}

struct BrandContractCard: Decodable, Identifiable {
    let deal_id: UUID
    let creator_profile_id: UUID
    let creator_handle: String
    let creator_display_name: String
    let campaign_kind: CosignCampaignType
    let campaign_title: String?
    let flat_pay_minor: Int64?
    let currency_code: String?
    let commission_terms: String?
    let deliverables_summary: String?
    let due_at: String?
    let deal_stage: BrandContractDealStage
    let contract_version: Int
    let contract_state: BrandContractState
    let payment_schedule: BrandContractPaymentSchedule?
    let additional_terms: String?
    let accepted_at: String

    var id: UUID { deal_id }

    var isEditableDraft: Bool {
        contract_state == .draftGenerated && deal_stage.isEditableDraft
    }

    var hasSignedCopy: Bool {
        contract_state == .signed || contract_state == .completedArchive
    }
}

struct BrandContractCampaignIdentity: Decodable, Equatable {
    let deal_id: UUID
    let campaign_id: UUID
    let campaign_version: Int
    let campaign_kind: CosignCampaignType

    var isValid: Bool {
        campaign_version > 0
    }
}

private struct BrandContractCampaignIdentityParameters: Encodable {
    let p_workspace_id: UUID
    let p_deal_id: UUID
}

struct BrandContractCursor {
    let acceptedAt: String
    let dealID: UUID
}

struct BrandContractPage {
    let contracts: [BrandContractCard]
    let nextCursor: BrandContractCursor?
}

enum BrandContractPageRules {
    static func timestamp(_ value: String) -> Date? {
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return fractional.date(from: value) ?? ISO8601DateFormatter().date(from: value)
    }

    static func isStrictlyDescending(
        previousAcceptedAt: Date,
        previousDealID: UUID,
        nextAcceptedAt: Date,
        nextDealID: UUID
    ) -> Bool {
        if previousAcceptedAt != nextAcceptedAt {
            return previousAcceptedAt > nextAcceptedAt
        }
        return previousDealID.uuidString.lowercased() > nextDealID.uuidString.lowercased()
    }

    static func precedesCursor(
        acceptedAt: Date,
        dealID: UUID,
        cursorAcceptedAt: Date,
        cursorDealID: UUID
    ) -> Bool {
        if acceptedAt != cursorAcceptedAt {
            return acceptedAt < cursorAcceptedAt
        }
        return dealID.uuidString.lowercased() < cursorDealID.uuidString.lowercased()
    }
}

enum BrandContractCardLookupRules {
    static func accepts(requestedDealID: UUID, returnedDealIDs: [UUID]) -> Bool {
        returnedDealIDs.count <= 1 && returnedDealIDs.allSatisfy { $0 == requestedDealID }
    }
}

enum BrandContractAuthContextPolicy {
    static func shouldReset(previousOwnerID: UUID?, nextOwnerID: UUID?) -> Bool {
        previousOwnerID != nextOwnerID
    }
}

enum BrandContractAccessLoss: Equatable {
    case agreement
    case workspace

    static func fromReadDenial(code: String?) -> Self? {
        switch code {
        case "42501", "28000", "PGRST301", "PGRST302", "PGRST303":
            return .workspace
        default:
            return nil
        }
    }
}

enum BrandContractHandoffResponsePolicy {
    static func acceptsResponse(
        expectedOwnerID: UUID,
        currentOwnerID: UUID?,
        expectedDealID: UUID,
        currentDealID: UUID,
        expectedWorkspaceID: UUID,
        currentWorkspaceID: UUID,
        requestGeneration: Int,
        currentGeneration: Int,
        isCancelled: Bool
    ) -> Bool {
        !isCancelled && expectedOwnerID == currentOwnerID &&
            expectedDealID == currentDealID &&
            expectedWorkspaceID == currentWorkspaceID &&
            requestGeneration == currentGeneration
    }
}

enum BrandContractRealtimeRefreshPolicy {
    static let invalidationDebounceNanoseconds: UInt64 = 300_000_000
    static let reconnectGraceNanoseconds: UInt64 = 5_000_000_000

    static func shouldListen(isSceneActive: Bool, isCancelled: Bool) -> Bool {
        isSceneActive && !isCancelled
    }

    static func shouldReplaceUnsubscribedChannel(
        hasSubscribed: Bool,
        isStillUnsubscribed: Bool,
        isSceneActive: Bool,
        isCancelled: Bool
    ) -> Bool {
        hasSubscribed && isStillUnsubscribed && isSceneActive && !isCancelled
    }

    static func canRefresh(
        isSceneActive: Bool,
        isCancelled: Bool,
        isLoading: Bool,
        isLoadingMore: Bool,
        hasOpenDraftEditor: Bool
    ) -> Bool {
        shouldListen(isSceneActive: isSceneActive, isCancelled: isCancelled) &&
            !isLoading && !isLoadingMore && !hasOpenDraftEditor
    }

    static func acceptsResponse(
        expectedOwnerID: UUID,
        currentOwnerID: UUID?,
        listOwnerID: UUID?,
        expectedWorkspaceID: UUID,
        currentWorkspaceID: UUID,
        requestGeneration: Int,
        currentGeneration: Int,
        isCancelled: Bool
    ) -> Bool {
        !isCancelled && expectedOwnerID == currentOwnerID &&
            expectedOwnerID == listOwnerID && expectedWorkspaceID == currentWorkspaceID &&
            requestGeneration == currentGeneration
    }
}

struct BrandContractDraftAttempt: Codable, Equatable, Sendable {
    let actorUserID: UUID
    let dealID: UUID
    let expectedVersion: Int
    let requestID: UUID
    let paymentSchedule: BrandContractPaymentSchedule
    let paymentInstallments: [BrandContractInstallmentTerm]
    let additionalTerms: String

    var isValid: Bool {
        guard expectedVersion > 0, expectedVersion < Int(Int32.max),
              additionalTerms.unicodeScalars.count <= 5000,
              additionalTerms == additionalTerms.trimmingCharacters(in: .whitespacesAndNewlines)
        else { return false }
        if paymentSchedule == .onCompletion { return paymentInstallments.isEmpty }

        var total: Int64 = 0
        for item in paymentInstallments {
            let (next, overflow) = total.addingReportingOverflow(item.amount_minor)
            guard !overflow else { return false }
            total = next
        }
        return BrandContractInstallmentPlanRules.isValid(
            paymentInstallments, schedule: paymentSchedule, totalMinor: total
        )
    }
}

enum BrandContractDraftAttemptStoreError: Error {
    case unavailable(OSStatus)
    case invalidSavedAttempt
}

@MainActor
enum BrandContractDraftAttemptStore {
    private static let service = "com.cosign.brand-contract-draft-attempt"

    private static func query(actorID: UUID, dealID: UUID) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: "\(actorID.uuidString.lowercased()):\(dealID.uuidString.lowercased())",
        ]
    }

    static func load(actorID: UUID, dealID: UUID) throws -> BrandContractDraftAttempt? {
        var request = query(actorID: actorID, dealID: dealID)
        request[kSecReturnData as String] = true
        request[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(request as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else { throw BrandContractDraftAttemptStoreError.unavailable(status) }
        guard let data = item as? Data,
              let attempt = try? JSONDecoder().decode(BrandContractDraftAttempt.self, from: data),
              attempt.actorUserID == actorID, attempt.dealID == dealID, attempt.isValid else {
            throw BrandContractDraftAttemptStoreError.invalidSavedAttempt
        }
        return attempt
    }

    static func save(_ attempt: BrandContractDraftAttempt) throws {
        guard attempt.isValid else { throw BrandContractDraftAttemptStoreError.invalidSavedAttempt }
        var item = query(actorID: attempt.actorUserID, dealID: attempt.dealID)
        item[kSecValueData as String] = try JSONEncoder().encode(attempt)
        item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        let status = SecItemAdd(item as CFDictionary, nil)
        if status == errSecDuplicateItem {
            guard try load(actorID: attempt.actorUserID, dealID: attempt.dealID) == attempt else {
                throw BrandContractDraftAttemptStoreError.invalidSavedAttempt
            }
            return
        }
        guard status == errSecSuccess else { throw BrandContractDraftAttemptStoreError.unavailable(status) }
    }

    static func clear(_ attempt: BrandContractDraftAttempt) throws {
        guard let saved = try load(actorID: attempt.actorUserID, dealID: attempt.dealID) else { return }
        guard DealContractLifecycleAttemptClearPolicy.mayDelete(saved: saved, matching: attempt) else {
            throw BrandContractDraftAttemptStoreError.invalidSavedAttempt
        }
        let status = SecItemDelete(query(actorID: attempt.actorUserID, dealID: attempt.dealID) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw BrandContractDraftAttemptStoreError.unavailable(status)
        }
    }
}

enum BrandContractDraftOwnerPolicy {
    static func maySave(expectedActorID: UUID, activeActorID: UUID?) -> Bool {
        expectedActorID == activeActorID
    }
}

struct BrandContractDraftSaveResult: Decodable {
    let deal_id: UUID
    let contract_version: Int
    let contract_state: BrandContractState
    let payment_schedule: BrandContractPaymentSchedule
    let payment_installments: [BrandContractInstallmentTerm]
    let additional_terms: String?
}

struct BrandContractTemplate: Decodable, Identifiable, Equatable {
    let template_id: UUID
    let name: String
    let campaign_kind: CosignCampaignType
    let payment_schedule: BrandContractPaymentSchedule
    let additional_terms: String?
    let version: Int
    let created_at: String
    let updated_at: String

    var id: UUID { template_id }
}

struct BrandContractTemplateCursor {
    let updatedAt: String
    let templateID: UUID
}

struct BrandContractTemplatePage {
    let templates: [BrandContractTemplate]
    let nextCursor: BrandContractTemplateCursor?
}

struct BrandContractTemplateSaveAttempt: Equatable {
    let actorUserID: UUID
    let workspaceID: UUID
    let templateID: UUID?
    let expectedVersion: Int
    let requestID: UUID
    let name: String
    let campaignKind: CosignCampaignType
    let paymentSchedule: BrandContractPaymentSchedule
    let additionalTerms: String
}

enum BrandContractTemplateOwnerPolicy {
    static func maySave(expectedActorID: UUID, activeActorID: UUID?) -> Bool {
        expectedActorID == activeActorID
    }
}

enum BrandContractTemplateError: Error, Equatable {
    case invalidPage
    case invalidInput
    case mismatchedResult
    case conflict
    case duplicateName
    case unavailable
    case retryable
    case ownerChanged

    var userMessage: String {
        switch self {
        case .invalidPage: "Saved terms could not be loaded."
        case .invalidInput: "Check the name, payment schedule, and 5,000-character extra-terms limit."
        case .mismatchedResult: "Cosign could not confirm the saved terms."
        case .conflict: "This template changed in another session. Reload it before saving again."
        case .duplicateName: "A template with this name and campaign category already exists."
        case .unavailable: "This Brand workspace or template is no longer available."
        case .retryable: "Cosign couldn't confirm the save. Retry the same save to check its status."
        case .ownerChanged: "Sign in with the Brand account that started this template save, then retry it."
        }
    }

    var shouldDiscardAttempt: Bool {
        switch self {
        case .invalidInput, .conflict, .duplicateName, .unavailable: true
        case .invalidPage, .mismatchedResult, .retryable, .ownerChanged: false
        }
    }

    static func mapped(_ error: Error) -> BrandContractTemplateError {
        if let error = error as? BrandContractTemplateError { return error }
        guard let error = error as? PostgrestError else { return .retryable }
        return switch error.code {
        case "22023": .invalidInput
        case "23505": .duplicateName
        case "40001": .conflict
        case "42501": .unavailable
        default: .retryable
        }
    }
}

enum BrandContractsError: Error, Equatable {
    case invalidPage
    case invalidInput
    case mismatchedResult
    case conflict
    case unavailable
    case spendPermissionRequired
    case notEditable
    case ownerChanged
    case retryable

    var userMessage: String {
        switch self {
        case .invalidPage: "The contract list could not be loaded."
        case .invalidInput: "Check the payment schedule and keep extra terms under 5,000 characters."
        case .mismatchedResult: "Cosign could not confirm the contract draft."
        case .conflict: "This draft changed in another session. The latest version is being loaded."
        case .unavailable: "This Brand workspace or contract is no longer available."
        case .spendPermissionRequired:
            "Ask the workspace owner for spend access on this campaign before saving its agreement terms."
        case .notEditable: "This contract is no longer an editable unsent draft."
        case .ownerChanged: "Sign back in with the Brand account that started this draft before saving it."
        case .retryable: "Cosign couldn't confirm the save. Retry the same save to check its status."
        }
    }

    var shouldDiscardAttempt: Bool {
        switch self {
        case .invalidInput, .conflict, .notEditable: true
        case .invalidPage, .mismatchedResult, .unavailable, .spendPermissionRequired, .retryable: false
        case .ownerChanged: false
        }
    }

    static func mapped(_ error: Error) -> BrandContractsError {
        if let error = error as? BrandContractsError { return error }
        guard let error = error as? PostgrestError else { return .retryable }
        if error.code == "42501", error.message.contains("brand_spend_permission_required") {
            return .spendPermissionRequired
        }
        return switch error.code {
        case "22023": .invalidInput
        case "23505", "40001": .conflict
        case "42501": .unavailable
        case "55000": .notEditable
        default: .retryable
        }
    }
}

private struct BrandContractListParameters: Encodable {
    let p_workspace_id: UUID
    let p_before_at: String?
    let p_before_id: UUID?
    let p_limit: Int
}

private struct BrandContractCardLookupParameters: Encodable {
    let p_workspace_id: UUID
    let p_deal_id: UUID
}

private struct BrandContractDraftPaymentPlanParameters: Encodable {
    let p_deal_id: UUID
    let p_expected_version: Int
    let p_request_id: UUID
    let p_payment_schedule: String
    let p_payment_installments: [BrandContractInstallmentTerm]
    let p_additional_terms: String

    init(_ attempt: BrandContractDraftAttempt) {
        p_deal_id = attempt.dealID
        p_expected_version = attempt.expectedVersion
        p_request_id = attempt.requestID
        p_payment_schedule = attempt.paymentSchedule.rawValue
        p_payment_installments = attempt.paymentInstallments
        p_additional_terms = attempt.additionalTerms
    }
}

private struct BrandContractTemplateListParameters: Encodable {
    let p_workspace_id: UUID
    let p_before_at: String?
    let p_before_id: UUID?
    let p_limit: Int
}

private struct BrandContractTemplateSaveParameters: Encodable {
    let p_workspace_id: UUID
    let p_template_id: UUID?
    let p_expected_version: Int
    let p_request_id: UUID
    let p_name: String
    let p_campaign_kind: String
    let p_payment_schedule: String
    let p_additional_terms: String
}

enum BrandContractsService {
    static func listTemplates(
        workspaceID: UUID,
        expectedActorID: UUID,
        before: BrandContractTemplateCursor? = nil,
        limit: Int = 20
    ) async throws -> BrandContractTemplatePage {
        guard (1...49).contains(limit) else {
            throw BrandContractTemplateError.invalidPage
        }
        if let before, !validTimestamp(before.updatedAt) {
            throw BrandContractTemplateError.invalidPage
        }
        let (authClient, requestClient, sessionOwnerID) = try await templateOwnerPinnedClients(
            expectedActorID: expectedActorID
        )
        let rows: [BrandContractTemplate] = try await requestClient
            .rpc("list_brand_contract_templates", params: BrandContractTemplateListParameters(
                p_workspace_id: workspaceID,
                p_before_at: before?.updatedAt,
                p_before_id: before?.templateID,
                p_limit: limit + 1
            ))
            .execute()
            .value
        try await verifyTemplateOwner(
            expectedActorID: expectedActorID,
            sessionOwnerID: sessionOwnerID,
            authClient: authClient
        )
        guard rows.count <= limit + 1, rows.allSatisfy({ row in
            row.version > 0 && row.name == row.name.trimmingCharacters(in: .whitespacesAndNewlines)
                && (1...80).contains(row.name.unicodeScalars.count)
                && (row.additional_terms.map { $0.unicodeScalars.count <= 5000 } ?? true)
                && validTimestamp(row.created_at) && validTimestamp(row.updated_at)
        }) else { throw BrandContractTemplateError.mismatchedResult }

        let templates = Array(rows.prefix(limit))
        let next = rows.count > limit ? templates.last.map {
            BrandContractTemplateCursor(updatedAt: $0.updated_at, templateID: $0.template_id)
        } : nil
        return BrandContractTemplatePage(templates: templates, nextCursor: next)
    }

    static func saveTemplate(
        _ attempt: BrandContractTemplateSaveAttempt
    ) async throws -> BrandContractTemplate {
        let name = attempt.name.trimmingCharacters(in: .whitespacesAndNewlines)
        let terms = attempt.additionalTerms.trimmingCharacters(in: .whitespacesAndNewlines)
        guard ((attempt.templateID == nil && attempt.expectedVersion == 0)
            || (attempt.templateID != nil && attempt.expectedVersion > 0)),
            (1...80).contains(name.unicodeScalars.count),
            terms.unicodeScalars.count <= 5000 else {
            throw BrandContractTemplateError.invalidInput
        }
        let (authClient, requestClient, sessionOwnerID) = try await templateOwnerPinnedClients(
            expectedActorID: attempt.actorUserID
        )
        let rows: [BrandContractTemplate] = try await requestClient
            .rpc("save_brand_contract_template", params: BrandContractTemplateSaveParameters(
                p_workspace_id: attempt.workspaceID,
                p_template_id: attempt.templateID,
                p_expected_version: attempt.expectedVersion,
                p_request_id: attempt.requestID,
                p_name: name,
                p_campaign_kind: attempt.campaignKind.rawValue,
                p_payment_schedule: attempt.paymentSchedule.rawValue,
                p_additional_terms: terms
            ))
            .execute()
            .value
        try await verifyTemplateOwner(
            expectedActorID: attempt.actorUserID,
            sessionOwnerID: sessionOwnerID,
            authClient: authClient
        )
        guard rows.count == 1, let row = rows.first,
              row.template_id == (attempt.templateID ?? row.template_id),
              row.version == attempt.expectedVersion + 1,
              row.name == name,
              row.campaign_kind == attempt.campaignKind,
              row.payment_schedule == attempt.paymentSchedule,
              row.additional_terms == (terms.isEmpty ? nil : terms),
              validTimestamp(row.created_at), validTimestamp(row.updated_at) else {
            throw BrandContractTemplateError.mismatchedResult
        }
        return row
    }

    private static func templateOwnerPinnedClients(
        expectedActorID: UUID
    ) async throws -> (auth: SupabaseClient, request: SupabaseClient, ownerID: UUID) {
        let authClient = try CosignBackend.client
        let session = try await authClient.auth.session
        guard BrandContractTemplateOwnerPolicy.maySave(
            expectedActorID: expectedActorID, activeActorID: session.user.id
        ) else {
            throw BrandContractTemplateError.ownerChanged
        }
        let requestClient = try CosignBackend.client(accessToken: session.accessToken)
        let activeOwnerID = authClient.auth.currentSession?.user.id
        guard BrandContractTemplateOwnerPolicy.maySave(
            expectedActorID: expectedActorID, activeActorID: activeOwnerID
        ), activeOwnerID == session.user.id else {
            throw BrandContractTemplateError.ownerChanged
        }
        return (authClient, requestClient, session.user.id)
    }

    private static func verifyTemplateOwner(
        expectedActorID: UUID,
        sessionOwnerID: UUID,
        authClient: SupabaseClient
    ) async throws {
        let activeOwnerID = authClient.auth.currentSession?.user.id
        guard BrandContractTemplateOwnerPolicy.maySave(
            expectedActorID: expectedActorID, activeActorID: activeOwnerID
        ), activeOwnerID == sessionOwnerID else {
            throw BrandContractTemplateError.ownerChanged
        }
    }

    static func list(
        workspaceID: UUID,
        expectedActorID: UUID,
        before: BrandContractCursor? = nil,
        limit: Int = 20
    ) async throws -> BrandContractPage {
        guard (1...49).contains(limit) else { throw BrandContractsError.invalidPage }
        let cursorAcceptedAt = before.flatMap {
            BrandContractPageRules.timestamp($0.acceptedAt)
        }
        guard before == nil || cursorAcceptedAt != nil else {
            throw BrandContractsError.invalidPage
        }
        let (authClient, requestClient, sessionOwnerID) = try await ownerPinnedClients(
            expectedActorID: expectedActorID
        )
        let rows: [BrandContractCard] = try await requestClient
            .rpc("list_brand_contract_cards", params: BrandContractListParameters(
                p_workspace_id: workspaceID,
                p_before_at: before?.acceptedAt,
                p_before_id: before?.dealID,
                p_limit: limit + 1
            ))
            .execute()
            .value
        try await verifyOwner(
            expectedActorID: expectedActorID,
            sessionOwnerID: sessionOwnerID,
            authClient: authClient
        )
        let rowsAreOrdered = zip(rows, rows.dropFirst()).allSatisfy { previous, next in
            guard let previousDate = BrandContractPageRules.timestamp(previous.accepted_at),
                  let nextDate = BrandContractPageRules.timestamp(next.accepted_at) else {
                return false
            }
            return BrandContractPageRules.isStrictlyDescending(
                previousAcceptedAt: previousDate,
                previousDealID: previous.deal_id,
                nextAcceptedAt: nextDate,
                nextDealID: next.deal_id
            )
        }
        guard rows.count <= limit + 1,
              Set(rows.map(\.deal_id)).count == rows.count,
              rows.allSatisfy({ row in
            isValidCard(row) && {
                    guard let before, let cursorAcceptedAt,
                          let acceptedAt = BrandContractPageRules.timestamp(row.accepted_at) else {
                        return true
                    }
                    return BrandContractPageRules.precedesCursor(
                        acceptedAt: acceptedAt,
                        dealID: row.deal_id,
                        cursorAcceptedAt: cursorAcceptedAt,
                        cursorDealID: before.dealID
                    )
                }()
        }), rowsAreOrdered else { throw BrandContractsError.mismatchedResult }

        let contracts = Array(rows.prefix(limit))
        let next = rows.count > limit ? contracts.last.map {
            BrandContractCursor(acceptedAt: $0.accepted_at, dealID: $0.deal_id)
        } : nil
        return BrandContractPage(contracts: contracts, nextCursor: next)
    }

    /// Resolves a single accepted deal directly, rather than assuming it is
    /// among the newest page of contracts. The RPC rechecks workspace membership.
    static func get(
        workspaceID: UUID, dealID: UUID, expectedActorID: UUID
    ) async throws -> BrandContractCard? {
        let (authClient, requestClient, sessionOwnerID) = try await ownerPinnedClients(
            expectedActorID: expectedActorID
        )
        let rows: [BrandContractCard] = try await requestClient
            .rpc("get_brand_contract_card", params: BrandContractCardLookupParameters(
                p_workspace_id: workspaceID,
                p_deal_id: dealID
            ))
            .execute()
            .value
        try await verifyOwner(
            expectedActorID: expectedActorID,
            sessionOwnerID: sessionOwnerID,
            authClient: authClient
        )
        guard BrandContractCardLookupRules.accepts(
            requestedDealID: dealID,
            returnedDealIDs: rows.map(\.deal_id)
        ), rows.first.map(isValidCard) ?? true else {
            throw BrandContractsError.mismatchedResult
        }
        return rows.first
    }

    static func campaignIdentity(
        workspaceID: UUID, dealID: UUID, expectedActorID: UUID
    ) async throws -> BrandContractCampaignIdentity {
        let (authClient, requestClient, sessionOwnerID) = try await ownerPinnedClients(
            expectedActorID: expectedActorID
        )
        let rows: [BrandContractCampaignIdentity] = try await requestClient
            .rpc("get_brand_contract_campaign_identity", params:
                BrandContractCampaignIdentityParameters(
                    p_workspace_id: workspaceID,
                    p_deal_id: dealID
                ))
            .execute()
            .value
        try await verifyOwner(
            expectedActorID: expectedActorID,
            sessionOwnerID: sessionOwnerID,
            authClient: authClient
        )
        guard rows.count == 1,
              let identity = rows.first,
              identity.deal_id == dealID,
              identity.isValid else {
            throw BrandContractsError.mismatchedResult
        }
        return identity
    }

    private static func isValidCard(_ row: BrandContractCard) -> Bool {
        row.contract_version > 0 && (row.flat_pay_minor.map {
            $0 >= 0 && $0 <= PaymentLifecycle.maximumSafeMinorUnits
        } ?? true)
            && !row.creator_handle.isEmpty && !row.creator_display_name.isEmpty
            && row.creator_handle.unicodeScalars.count <= 64
            && row.creator_display_name.unicodeScalars.count <= 120
            && BrandContractPageRules.timestamp(row.accepted_at) != nil
            && (row.due_at.map(validTimestamp) ?? true)
            && (row.currency_code.map { $0.range(of: "^[A-Z]{3}$", options: .regularExpression) != nil } ?? true)
            && (row.campaign_title.map { $0.unicodeScalars.count <= 160 } ?? true)
            && (row.commission_terms.map { $0.unicodeScalars.count <= 4000 } ?? true)
            && (row.deliverables_summary.map { $0.unicodeScalars.count <= 4000 } ?? true)
            && (row.additional_terms.map { $0.unicodeScalars.count <= 5000 } ?? true)
    }

    static func saveDraft(
        _ attempt: BrandContractDraftAttempt
    ) async throws -> Int {
        guard attempt.isValid else { throw BrandContractsError.invalidInput }
        let (authClient, requestClient, sessionOwnerID) = try await ownerPinnedClients(
            expectedActorID: attempt.actorUserID
        )
        let rows: [BrandContractDraftSaveResult] = try await requestClient
            .rpc("save_brand_contract_draft_payment_plan", params: BrandContractDraftPaymentPlanParameters(attempt))
            .execute()
            .value
        try await verifyOwner(
            expectedActorID: attempt.actorUserID,
            sessionOwnerID: sessionOwnerID,
            authClient: authClient
        )
        guard rows.count == 1, let row = rows.first,
              row.deal_id == attempt.dealID,
              row.contract_version == attempt.expectedVersion + 1,
              row.contract_state == .draftGenerated,
              row.payment_schedule == attempt.paymentSchedule,
              row.payment_installments == attempt.paymentInstallments,
              row.additional_terms == (attempt.additionalTerms.isEmpty ? nil : attempt.additionalTerms) else {
            throw BrandContractsError.mismatchedResult
        }
        return row.contract_version
    }

    static func savedDraftVersion(for attempt: BrandContractDraftAttempt) async throws -> Int? {
        guard attempt.isValid else { throw BrandContractsError.invalidInput }
        let (authClient, requestClient, sessionOwnerID) = try await ownerPinnedClients(
            expectedActorID: attempt.actorUserID
        )
        let version: Int? = try await requestClient
            .rpc("get_my_brand_contract_draft_payment_plan_receipt",
                 params: BrandContractDraftPaymentPlanParameters(attempt))
            .execute()
            .value
        try await verifyOwner(
            expectedActorID: attempt.actorUserID, sessionOwnerID: sessionOwnerID, authClient: authClient
        )
        guard version == nil || version == attempt.expectedVersion + 1 else {
            throw BrandContractsError.mismatchedResult
        }
        return version
    }

    private static func ownerPinnedClients(
        expectedActorID: UUID
    ) async throws -> (auth: SupabaseClient, request: SupabaseClient, ownerID: UUID) {
        let authClient = try CosignBackend.client
        let session = try await authClient.auth.session
        guard BrandContractDraftOwnerPolicy.maySave(
            expectedActorID: expectedActorID, activeActorID: session.user.id
        ) else {
            throw BrandContractsError.ownerChanged
        }
        let requestClient = try CosignBackend.client(accessToken: session.accessToken)
        let activeOwnerID = authClient.auth.currentSession?.user.id
        guard BrandContractDraftOwnerPolicy.maySave(
            expectedActorID: expectedActorID, activeActorID: activeOwnerID
        ), activeOwnerID == session.user.id else {
            throw BrandContractsError.ownerChanged
        }
        return (authClient, requestClient, session.user.id)
    }

    private static func verifyOwner(
        expectedActorID: UUID,
        sessionOwnerID: UUID,
        authClient: SupabaseClient
    ) async throws {
        let activeOwnerID = authClient.auth.currentSession?.user.id
        guard BrandContractDraftOwnerPolicy.maySave(
            expectedActorID: expectedActorID, activeActorID: activeOwnerID
        ), activeOwnerID == sessionOwnerID else {
            throw BrandContractsError.ownerChanged
        }
    }

    private static func validTimestamp(_ value: String) -> Bool {
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return fractional.date(from: value) != nil ||
            ISO8601DateFormatter().date(from: value) != nil
    }
}
