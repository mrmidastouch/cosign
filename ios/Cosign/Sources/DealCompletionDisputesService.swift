import Foundation
import Security
import Supabase

enum DealCompletionDisputeStatus: String, Codable, CaseIterable, Identifiable, Sendable {
    case open
    case creatorResponded = "creator_responded"
    case creatorUpheld = "creator_upheld"
    case brandUpheld = "brand_upheld"

    var id: String { rawValue }
    var isResolved: Bool { self == .creatorUpheld || self == .brandUpheld }

    var title: String {
        switch self {
        case .open: "Awaiting Creator response"
        case .creatorResponded: "With Cosign for review"
        case .creatorUpheld: "Creator’s completion upheld"
        case .brandUpheld: "Revision requested"
        }
    }
}

enum DealCompletionDisputeReason: String, CaseIterable, Identifiable, Codable, Sendable {
    case scopeMismatch = "scope_mismatch"
    case missingWork = "missing_work"
    case qualityConcern = "quality_concern"
    case other

    var id: String { rawValue }
    var title: String {
        switch self {
        case .scopeMismatch: "Doesn’t match the agreed scope"
        case .missingWork: "A deliverable is missing"
        case .qualityConcern: "Quality concern"
        case .other: "Other"
        }
    }
}

struct DealCompletionDispute: Decodable, Identifiable, Equatable, Sendable {
    let dispute_id: UUID
    let deal_id: UUID
    let status: DealCompletionDisputeStatus
    let version: Int
    let reason_code: DealCompletionDisputeReason
    let brand_statement: String
    let deliverable_id: UUID
    let deliverable_title: String
    let deliverable_version: Int
    let creator_response: String?
    let outcome: DealCompletionDisputeStatus?
    let resolution_summary: String?
    let filed_at: String
    let responded_at: String?
    let resolved_at: String?
    let creator_response_deadline_at: String
    let creator_can_respond: Bool

    var id: UUID { dispute_id }
    var creatorResponseDeadline: Date? { Self.parseTimestamp(creator_response_deadline_at) }

    var isValid: Bool {
        guard let filedAt = Self.parseTimestamp(filed_at),
              let responseDeadline = creatorResponseDeadline,
              abs(responseDeadline.timeIntervalSince(filedAt) - 604_800.0) < 0.01 else {
            return false
        }
        return version > 0 && deliverable_version > 0 &&
            (20...4_000).contains(brand_statement.unicodeScalars.count) &&
            !deliverable_title.isEmpty && deliverable_title.unicodeScalars.count <= 120 &&
            validTimestamp(filed_at) &&
            (!creator_can_respond || (status == .open && creator_response == nil)) &&
            (creator_response.map { (20...4_000).contains($0.unicodeScalars.count) } ?? true) &&
            ((creator_response == nil) == (responded_at == nil)) &&
            (status != .creatorResponded || (creator_response != nil && version == 2)) &&
            (status != .open || (creator_response == nil && version == 1)) &&
            (!status.isResolved || version == (creator_response == nil ? 2 : 3)) &&
            (responded_at.map(validTimestamp) ?? true) &&
            (resolved_at.map(validTimestamp) ?? true) &&
            (status.isResolved
                ? outcome == status && resolution_summary.map { (20...2_000).contains($0.unicodeScalars.count) } == true && resolved_at != nil
                : outcome == nil && resolution_summary == nil && resolved_at == nil)
    }

    private func validTimestamp(_ value: String) -> Bool {
        Self.parseTimestamp(value) != nil
    }

    private static func parseTimestamp(_ value: String) -> Date? {
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return fractional.date(from: value) ?? ISO8601DateFormatter().date(from: value)
    }
}

struct DealCompletionDisputeCursor: Equatable, Sendable {
    let filedAt: String
    let disputeID: UUID
}

struct StaffDealCompletionDispute: Decodable, Identifiable, Equatable, Sendable {
    let dispute_id: UUID
    let deal_id: UUID
    let campaign_id: UUID
    let brand_workspace_id: UUID
    let brand_name: String
    let creator_handle: String?
    let campaign_title: String
    let status: DealCompletionDisputeStatus
    let version: Int
    let reason_code: DealCompletionDisputeReason
    let brand_statement: String
    let deliverable_title: String
    let deliverable_version: Int
    let creator_response: String?
    let outcome: DealCompletionDisputeStatus?
    let resolution_summary: String?
    let filed_at: String
    let responded_at: String?
    let resolved_at: String?

    var id: UUID { dispute_id }

    var isValid: Bool {
        version > 0 && deliverable_version > 0 &&
            (20...4_000).contains(brand_statement.unicodeScalars.count) &&
            !campaign_title.isEmpty && !deliverable_title.isEmpty &&
            campaign_title.unicodeScalars.count <= 160 && deliverable_title.unicodeScalars.count <= 120 &&
            brand_name.unicodeScalars.count <= 160 && (creator_handle?.unicodeScalars.count ?? 0) <= 80 &&
            validTimestamp(filed_at) && (responded_at.map(validTimestamp) ?? true) &&
            (resolved_at.map(validTimestamp) ?? true) &&
            (creator_response.map { (20...4_000).contains($0.unicodeScalars.count) } ?? true) &&
            ((creator_response == nil) == (responded_at == nil)) &&
            (status != .creatorResponded || (creator_response != nil && version == 2)) &&
            (status != .open || (creator_response == nil && version == 1)) &&
            (!status.isResolved || version == (creator_response == nil ? 2 : 3)) &&
            (status.isResolved
                ? outcome == status && resolution_summary.map { (20...2_000).contains($0.unicodeScalars.count) } == true && resolved_at != nil
                : outcome == nil && resolution_summary == nil && resolved_at == nil)
    }

    private func validTimestamp(_ value: String) -> Bool {
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return fractional.date(from: value) != nil || ISO8601DateFormatter().date(from: value) != nil
    }
}

struct StaffDealCompletionDisputePage: Sendable {
    let disputes: [StaffDealCompletionDispute]
    let hasMore: Bool
    let nextCursor: DealCompletionDisputeCursor?
}

enum StaffDealCompletionDisputeFilter: String, CaseIterable, Identifiable, Sendable {
    case open
    case creatorResponded = "creator_responded"
    case resolved
    case all

    var id: String { rawValue }
    var title: String {
        switch self {
        case .open: "Open"
        case .creatorResponded: "Creator responded"
        case .resolved: "Resolved"
        case .all: "All cases"
        }
    }
}

enum DealCompletionDisputeAvailability {
    static var previewReady: Bool {
        !CosignBackend.isProduction &&
            Bundle.main.object(forInfoDictionaryKey: "COSIGN_ENABLE_DEAL_COMPLETION_DISPUTES_PREVIEW") as? String == "YES"
    }

    static var participantReady: Bool {
        CosignBackend.isProduction ? CosignBackend.dealCompletionEnabled : previewReady
    }

    static var staffReleaseReady: Bool {
        CosignBackend.staffWorkspaceSwitchEnabled && CosignBackend.dealCompletionEnabled
    }

    static var staffReady: Bool { staffReleaseReady || previewReady }
}

struct DealCompletionDisputeFileAttempt: Codable, Equatable, Sendable {
    let dealID: UUID
    let expectedStage: String
    let deliverableID: UUID
    let expectedDeliverableVersion: Int
    let reason: DealCompletionDisputeReason
    let statement: String
    let requestID: UUID

    var isValid: Bool {
        expectedStage == CosignDealStage.creatorMarkedComplete.rawValue &&
            expectedDeliverableVersion > 0 && expectedDeliverableVersion < Int(Int32.max) &&
            !statement.isEmpty && statement == statement.trimmingCharacters(in: .whitespacesAndNewlines) &&
            (20...4_000).contains(statement.unicodeScalars.count)
    }
}

struct DealCompletionDisputeResponseAttempt: Codable, Equatable, Sendable {
    let dealID: UUID
    let disputeID: UUID
    let expectedVersion: Int
    let response: String
    let requestID: UUID

    var isValid: Bool {
        expectedVersion > 0 && expectedVersion < Int(Int32.max) &&
            !response.isEmpty && response == response.trimmingCharacters(in: .whitespacesAndNewlines) &&
            (20...4_000).contains(response.unicodeScalars.count)
    }
}

enum DealCompletionDisputeResponseResultPolicy {
    static func accepts(
        disputeID: UUID,
        status: DealCompletionDisputeStatus,
        version: Int,
        for attempt: DealCompletionDisputeResponseAttempt
    ) -> Bool {
        guard disputeID == attempt.disputeID,
              attempt.expectedVersion == 1 else { return false }
        switch status {
        case .creatorResponded:
            return version == 2
        case .creatorUpheld, .brandUpheld:
            // An idempotent retry may arrive after Cosign already resolved the
            // responded case. The response increments version 1 to 2, then
            // resolution advances that same case to version 3.
            return version == 3
        case .open:
            return false
        }
    }
}

enum DealCompletionDisputeMutationContextPolicy {
    static func responseBelongsToCurrentContext(
        operationGeneration: Int,
        currentGeneration: Int,
        operationDealID: UUID,
        currentDealID: UUID,
        operationUserID: UUID,
        currentUserID: UUID?,
        currentSessionUserID: UUID?
    ) -> Bool {
        operationGeneration == currentGeneration &&
            operationDealID == currentDealID &&
            currentUserID == operationUserID &&
            currentSessionUserID == operationUserID
    }
}

enum DealCompletionDisputeAttempt: Codable, Equatable, Sendable {
    case file(DealCompletionDisputeFileAttempt)
    case respond(DealCompletionDisputeResponseAttempt)

    var dealID: UUID {
        switch self {
        case .file(let attempt): attempt.dealID
        case .respond(let attempt): attempt.dealID
        }
    }

    var isValid: Bool {
        switch self {
        case .file(let attempt): attempt.isValid
        case .respond(let attempt): attempt.isValid
        }
    }

    var operation: String {
        switch self {
        case .file: "file"
        case .respond: "respond"
        }
    }

    var requestID: UUID {
        switch self {
        case .file(let value): value.requestID
        case .respond(let value): value.requestID
        }
    }
}

struct DealCompletionDisputeReceipt: Decodable, Equatable, Sendable {
    let dispute_id: UUID
    let resulting_status: DealCompletionDisputeStatus
    let resulting_stage: String

    func matches(_ attempt: DealCompletionDisputeAttempt) -> Bool {
        guard resulting_stage == CosignDealStage.brandDispute.rawValue else { return false }
        switch attempt {
        case .file: return resulting_status == .open
        case .respond(let value): return dispute_id == value.disputeID && resulting_status == .creatorResponded
        }
    }
}

enum DealCompletionDisputeReceiptLookup: Equatable, Sendable {
    case committed(DealCompletionDisputeReceipt)
    case absent
    case unsupported
}

struct SavedDealCompletionDisputeAttempt: Equatable, Sendable {
    let attempt: DealCompletionDisputeAttempt
    // An earlier app version did not record the originating backend.
    let backendURL: URL?
}

struct StaffDealCompletionDisputeResolutionAttempt: Codable, Equatable, Sendable {
    let disputeID: UUID
    let expectedVersion: Int
    let outcome: DealCompletionDisputeStatus
    let publicSummary: String
    let requestID: UUID

    var isValid: Bool {
        expectedVersion > 0 && expectedVersion < Int(Int32.max) &&
            (outcome == .creatorUpheld || outcome == .brandUpheld) &&
            publicSummary == publicSummary.trimmingCharacters(in: .whitespacesAndNewlines) &&
            (20...2_000).contains(publicSummary.unicodeScalars.count)
    }
}

enum DealCompletionDisputeError: Error, Equatable, Sendable {
    case invalidInput
    case invalidResult
    case conflict
    case unavailable
    case legalPolicyUnavailable
    case creatorResponseWindowOpen
    case creatorResponseWindowClosed
    case previouslyUpheld
    case ownerChanged
    case retryable

    var canDiscardStaffResolutionAttempt: Bool {
        switch self {
        case .invalidInput, .conflict, .legalPolicyUnavailable,
             .creatorResponseWindowOpen, .creatorResponseWindowClosed, .previouslyUpheld:
            true
        case .invalidResult, .unavailable, .ownerChanged, .retryable:
            false
        }
    }

    var userMessage: String {
        switch self {
        case .invalidInput: "Review the required details and try again."
        case .invalidResult, .retryable: "Cosign couldn’t confirm this update. Retry the same action to check its status."
        case .conflict: "This case changed in another session. Refresh before continuing."
        case .unavailable: "This case isn’t available to this account."
        case .legalPolicyUnavailable: "Completion disputes aren’t available for this agreement yet. Contact Cosign support for help."
        case .creatorResponseWindowOpen: "The Creator still has time to respond. You can review this case after the response window closes."
        case .creatorResponseWindowClosed: "The 7-day response window has closed. Cosign will continue reviewing the case."
        case .previouslyUpheld: "Cosign already upheld this exact completion. Refresh the deal before requesting another review."
        case .ownerChanged: "The signed-in account changed. Sign back into the account that started this action."
        }
    }
}

private struct DealCompletionDisputeDealParameters: Encodable, Sendable { let p_deal_id: UUID }
private struct DealCompletionDisputeReceiptParameters: Encodable, Sendable {
    let p_deal_id: UUID
    let p_operation: String
    let p_request_id: UUID
}
private struct DealCompletionDisputeNoticeParameters: Encodable, Sendable {
    let p_deal_id: UUID
    let p_notification_id: UUID
}
private struct DealCompletionDisputeFileParameters: Encodable, Sendable {
    let p_deal_id: UUID
    let p_expected_stage: String
    let p_deliverable_id: UUID
    let p_expected_deliverable_version: Int
    let p_reason_code: String
    let p_statement: String
    let p_request_id: UUID
}
private struct DealCompletionDisputeResponseParameters: Encodable, Sendable {
    let p_dispute_id: UUID
    let p_expected_version: Int
    let p_response: String
    let p_request_id: UUID
}
private struct StaffDealCompletionDisputePageParameters: Encodable, Sendable {
    let p_status: String
    let p_before_at: String?
    let p_before_id: UUID?
    let p_limit: Int
}
private struct StaffDealCompletionDisputeResolutionParameters: Encodable, Sendable {
    let p_dispute_id: UUID
    let p_expected_version: Int
    let p_outcome: String
    let p_public_summary: String
    let p_request_id: UUID
}

struct DealCompletionDisputeMutationResult: Decodable, Sendable {
    let dispute_id: UUID
    let status: DealCompletionDisputeStatus
    let version: Int
    let deal_stage: String
    let occurred_at: String?
}

private struct DealCompletionDisputeFileResult: Decodable, Sendable {
    let dispute_id: UUID
    let status: DealCompletionDisputeStatus
    let version: Int
    let deal_stage: String
    let filed_at: String
}

private struct DealCompletionDisputeResponseResult: Decodable, Sendable {
    let dispute_id: UUID
    let status: DealCompletionDisputeStatus
    let version: Int
    let responded_at: String
}

private struct StaffDealCompletionDisputeResolutionResult: Decodable, Sendable {
    let dispute_id: UUID
    let status: DealCompletionDisputeStatus
    let version: Int
    let deal_stage: String
    let resolved_at: String
}

enum DealCompletionDisputeAttemptStoreError: Error {
    case unavailable(OSStatus)
    case invalidSavedAttempt
}

// Only uncertain requests are stored in the device-only Keychain. Case text is
// already private, encrypted app data; it is never copied into diagnostics.
@MainActor enum DealCompletionDisputeAttemptStore {
    private static let service = "com.cosign.deal-completion-dispute-attempt"
    private static func query(userID: UUID, dealID: UUID, backendURL: URL?) -> [String: Any] {
        let scope = "\(userID.uuidString.lowercased()):\(dealID.uuidString.lowercased())"
        return [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: backendURL.map { "\($0.absoluteString):\(scope)" } ?? scope]
    }

    static func load(userID: UUID, dealID: UUID, backendURL: URL) throws -> SavedDealCompletionDisputeAttempt? {
        if let attempt = try read(userID: userID, dealID: dealID, backendURL: backendURL) {
            return .init(attempt: attempt, backendURL: backendURL)
        }
        return try read(userID: userID, dealID: dealID, backendURL: nil).map { .init(attempt: $0, backendURL: nil) }
    }

    private static func read(userID: UUID, dealID: UUID, backendURL: URL?) throws -> DealCompletionDisputeAttempt? {
        var request = query(userID: userID, dealID: dealID, backendURL: backendURL)
        request[kSecReturnData as String] = true
        request[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(request as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else { throw DealCompletionDisputeAttemptStoreError.unavailable(status) }
        guard let data = item as? Data,
              let attempt = try? JSONDecoder().decode(DealCompletionDisputeAttempt.self, from: data),
              attempt.dealID == dealID, attempt.isValid else {
            throw DealCompletionDisputeAttemptStoreError.invalidSavedAttempt
        }
        return attempt
    }

    static func save(_ attempt: DealCompletionDisputeAttempt, userID: UUID, backendURL: URL) throws {
        guard attempt.isValid else { throw DealCompletionDisputeAttemptStoreError.invalidSavedAttempt }
        var add = query(userID: userID, dealID: attempt.dealID, backendURL: backendURL)
        add[kSecValueData as String] = try JSONEncoder().encode(attempt)
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let result = SecItemAdd(add as CFDictionary, nil)
        if result == errSecDuplicateItem {
            guard try read(userID: userID, dealID: attempt.dealID, backendURL: backendURL) == attempt else {
                throw DealCompletionDisputeAttemptStoreError.invalidSavedAttempt
            }
            return
        }
        guard result == errSecSuccess else { throw DealCompletionDisputeAttemptStoreError.unavailable(result) }
    }

    static func clear(_ saved: SavedDealCompletionDisputeAttempt, userID: UUID) throws {
        let dealID = saved.attempt.dealID
        guard let current = try read(userID: userID, dealID: dealID, backendURL: saved.backendURL) else { return }
        guard current == saved.attempt else { throw DealCompletionDisputeAttemptStoreError.invalidSavedAttempt }
        let status = SecItemDelete(query(userID: userID, dealID: dealID, backendURL: saved.backendURL) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw DealCompletionDisputeAttemptStoreError.unavailable(status)
        }
    }
}

enum StaffDealCompletionDisputeAttemptStore {
    private static let service = "com.cosign.staff-deal-completion-dispute-resolution"
    private static let pendingService = "com.cosign.staff-deal-completion-dispute-pending"

    private static func pendingQuery(userID: UUID, backendURL: URL) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: pendingService,
         kSecAttrAccount as String: "\(backendURL.absoluteString):\(userID.uuidString.lowercased())"]
    }

    private static func query(userID: UUID, disputeID: UUID) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: "\(userID.uuidString.lowercased()):\(disputeID.uuidString.lowercased())"]
    }

    static func load(userID: UUID, disputeID: UUID) throws -> StaffDealCompletionDisputeResolutionAttempt? {
        var request = query(userID: userID, disputeID: disputeID)
        request[kSecReturnData as String] = true
        request[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(request as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else { throw DealCompletionDisputeAttemptStoreError.unavailable(status) }
        guard let data = item as? Data,
              let attempt = try? JSONDecoder().decode(StaffDealCompletionDisputeResolutionAttempt.self, from: data),
              attempt.disputeID == disputeID, attempt.isValid else {
            throw DealCompletionDisputeAttemptStoreError.invalidSavedAttempt
        }
        return attempt
    }

    static func pending(
        userID: UUID, backendURL: URL
    ) throws -> [UUID: StaffDealCompletionDisputeResolutionAttempt] {
        var request = pendingQuery(userID: userID, backendURL: backendURL)
        request[kSecReturnData as String] = true
        request[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(request as CFDictionary, &item)
        if status == errSecItemNotFound { return [:] }
        guard status == errSecSuccess else { throw DealCompletionDisputeAttemptStoreError.unavailable(status) }
        guard let data = item as? Data,
              let records = try? JSONDecoder().decode([UUID: StaffDealCompletionDisputeResolutionAttempt].self, from: data),
              records.allSatisfy({ $0.key == $0.value.disputeID && $0.value.isValid }) else {
            throw DealCompletionDisputeAttemptStoreError.invalidSavedAttempt
        }
        return records
    }

    static func save(
        _ attempt: StaffDealCompletionDisputeResolutionAttempt, userID: UUID, backendURL: URL
    ) throws {
        var records = try pending(userID: userID, backendURL: backendURL)
        guard attempt.isValid,
              (records[attempt.disputeID].map { $0 == attempt } ?? true),
              (try load(userID: userID, disputeID: attempt.disputeID).map { $0 == attempt } ?? true) else {
            throw DealCompletionDisputeAttemptStoreError.invalidSavedAttempt
        }
        if records[attempt.disputeID] == attempt { return }
        records[attempt.disputeID] = attempt
        try write(records, userID: userID, backendURL: backendURL)
    }

    static func clear(
        _ attempt: StaffDealCompletionDisputeResolutionAttempt, userID: UUID, backendURL: URL
    ) throws {
        var records = try pending(userID: userID, backendURL: backendURL)
        guard records[attempt.disputeID] == attempt else {
            throw DealCompletionDisputeAttemptStoreError.invalidSavedAttempt
        }
        if try load(userID: userID, disputeID: attempt.disputeID) == attempt {
            let legacy = query(userID: userID, disputeID: attempt.disputeID)
            let status = SecItemDelete(legacy as CFDictionary)
            guard status == errSecSuccess || status == errSecItemNotFound else {
                throw DealCompletionDisputeAttemptStoreError.unavailable(status)
            }
        }
        records[attempt.disputeID] = nil
        try write(records, userID: userID, backendURL: backendURL)
    }

    private static func write(
        _ records: [UUID: StaffDealCompletionDisputeResolutionAttempt], userID: UUID, backendURL: URL
    ) throws {
        let base = pendingQuery(userID: userID, backendURL: backendURL)
        if records.isEmpty {
            let status = SecItemDelete(base as CFDictionary)
            guard status == errSecSuccess || status == errSecItemNotFound else {
                throw DealCompletionDisputeAttemptStoreError.unavailable(status)
            }
            return
        }
        let data = try JSONEncoder().encode(records)
        let update = SecItemUpdate(base as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if update == errSecSuccess { return }
        guard update == errSecItemNotFound else { throw DealCompletionDisputeAttemptStoreError.unavailable(update) }
        var add = base
        add[kSecValueData as String] = data
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let result = SecItemAdd(add as CFDictionary, nil)
        guard result == errSecSuccess else { throw DealCompletionDisputeAttemptStoreError.unavailable(result) }
    }

}

enum DealCompletionDisputesService {
    private struct Context {
        let authClient: SupabaseClient
        let requestClient: SupabaseClient
        let ownerID: UUID
        let sessionIdentity: EmailRecoverySessionPolicy.Identity
    }

    static func load(
        dealID: UUID, notificationID: UUID? = nil, expectedSession: EmailRecoverySessionPolicy.Identity
    ) async throws -> DealCompletionDispute? {
        let context = try await requestContext(expectedOwnerID: expectedSession.ownerID, expectedSession: expectedSession)
        try verifyOwner(context)
        let rows: [DealCompletionDispute]
        if let notificationID {
            rows = try await context.requestClient
                .rpc("get_my_notified_deal_completion_dispute", params: DealCompletionDisputeNoticeParameters(
                    p_deal_id: dealID, p_notification_id: notificationID
                ))
                .execute().value
        } else {
            rows = try await context.requestClient
                .rpc("get_my_deal_completion_dispute", params: DealCompletionDisputeDealParameters(p_deal_id: dealID))
                .execute().value
        }
        try verifyOwner(context)
        guard rows.count <= 1, rows.allSatisfy({ $0.deal_id == dealID && $0.isValid }) else {
            throw DealCompletionDisputeError.invalidResult
        }
        return rows.first
    }

    static func receipt(
        for attempt: DealCompletionDisputeAttempt, expectedSession: EmailRecoverySessionPolicy.Identity
    ) async throws -> DealCompletionDisputeReceiptLookup {
        guard attempt.isValid else { throw DealCompletionDisputeError.invalidInput }
        let context = try await requestContext(expectedOwnerID: expectedSession.ownerID, expectedSession: expectedSession)
        try verifyOwner(context)
        let rows: [DealCompletionDisputeReceipt]
        do {
            rows = try await context.requestClient
                .rpc("get_my_deal_completion_dispute_receipt", params: DealCompletionDisputeReceiptParameters(
                    p_deal_id: attempt.dealID, p_operation: attempt.operation, p_request_id: attempt.requestID
                ))
                .execute().value
        } catch let error as PostgrestError where error.code == "PGRST202" {
            try verifyOwner(context)
            return .unsupported
        }
        try verifyOwner(context)
        guard !rows.isEmpty else { return .absent }
        guard rows.count == 1, let receipt = rows.first, receipt.matches(attempt) else {
            throw DealCompletionDisputeError.invalidResult
        }
        return .committed(receipt)
    }

    static func file(
        _ attempt: DealCompletionDisputeFileAttempt,
        expectedSession: EmailRecoverySessionPolicy.Identity
    ) async throws -> DealCompletionDisputeMutationResult {
        guard attempt.isValid else { throw DealCompletionDisputeError.invalidInput }
        let context = try await requestContext(expectedOwnerID: expectedSession.ownerID, expectedSession: expectedSession)
        try verifyOwner(context)
        let rows: [DealCompletionDisputeFileResult] = try await context.requestClient
            .rpc("file_deal_completion_dispute", params: DealCompletionDisputeFileParameters(
                p_deal_id: attempt.dealID,
                p_expected_stage: attempt.expectedStage,
                p_deliverable_id: attempt.deliverableID,
                p_expected_deliverable_version: attempt.expectedDeliverableVersion,
                p_reason_code: attempt.reason.rawValue,
                p_statement: attempt.statement,
                p_request_id: attempt.requestID
            ))
            .execute().value
        try verifyOwner(context)
        guard rows.count == 1, let row = rows.first,
              row.version >= 1,
              [.open, .creatorResponded, .creatorUpheld, .brandUpheld].contains(row.status),
              CosignDealStage(rawValue: row.deal_stage) != nil,
              validTimestamp(row.filed_at) else {
            throw DealCompletionDisputeError.invalidResult
        }
        return DealCompletionDisputeMutationResult(
            dispute_id: row.dispute_id, status: row.status, version: row.version,
            deal_stage: row.deal_stage, occurred_at: row.filed_at
        )
    }

    static func respond(
        _ attempt: DealCompletionDisputeResponseAttempt,
        expectedSession: EmailRecoverySessionPolicy.Identity
    ) async throws -> DealCompletionDisputeMutationResult {
        guard attempt.isValid else { throw DealCompletionDisputeError.invalidInput }
        let context = try await requestContext(expectedOwnerID: expectedSession.ownerID, expectedSession: expectedSession)
        try verifyOwner(context)
        let rows: [DealCompletionDisputeResponseResult] = try await context.requestClient
            .rpc("respond_to_deal_completion_dispute", params: DealCompletionDisputeResponseParameters(
                p_dispute_id: attempt.disputeID,
                p_expected_version: attempt.expectedVersion,
                p_response: attempt.response,
                p_request_id: attempt.requestID
            ))
            .execute().value
        try verifyOwner(context)
        guard rows.count == 1, let row = rows.first,
              DealCompletionDisputeResponseResultPolicy.accepts(
                disputeID: row.dispute_id,
                status: row.status,
                version: row.version,
                for: attempt
              ),
              validTimestamp(row.responded_at) else {
            throw DealCompletionDisputeError.invalidResult
        }
        return DealCompletionDisputeMutationResult(
            dispute_id: row.dispute_id, status: row.status, version: row.version,
            deal_stage: CosignDealStage.brandDispute.rawValue, occurred_at: row.responded_at
        )
    }

    static func listStaff(
        filter: StaffDealCompletionDisputeFilter,
        before cursor: DealCompletionDisputeCursor? = nil,
        expectedOwnerID: UUID
    ) async throws -> StaffDealCompletionDisputePage {
        let context = try await requestContext(expectedOwnerID: expectedOwnerID)
        try await verifyStaffSession(context)
        let rows: [StaffDealCompletionDispute]
        do {
            rows = try await context.requestClient
                .rpc("list_staff_deal_completion_disputes", params: StaffDealCompletionDisputePageParameters(
                    p_status: filter.rawValue,
                    p_before_at: cursor?.filedAt,
                    p_before_id: cursor?.disputeID,
                    p_limit: 26
                ))
                .execute().value
        } catch { throw mapped(error) }
        try await verifyStaffSession(context)
        guard rows.count <= 26,
              Set(rows.map(\.dispute_id)).count == rows.count,
              rows.allSatisfy(\.isValid),
              isNewestFirst(rows),
              cursor.map({ boundary in rows.allSatisfy { isOlder($0, than: boundary) } }) ?? true else {
            throw DealCompletionDisputeError.invalidResult
        }
        let visible = Array(rows.prefix(25))
        let next = rows.count > 25 ? visible.last.map {
            DealCompletionDisputeCursor(filedAt: $0.filed_at, disputeID: $0.dispute_id)
        } : nil
        return StaffDealCompletionDisputePage(disputes: visible, hasMore: next != nil, nextCursor: next)
    }

    static func resolve(
        _ attempt: StaffDealCompletionDisputeResolutionAttempt,
        expectedSession: EmailRecoverySessionPolicy.Identity
    ) async throws -> DealCompletionDisputeMutationResult {
        guard attempt.isValid else { throw DealCompletionDisputeError.invalidInput }
        let context = try await requestContext(expectedOwnerID: expectedSession.ownerID)
        guard context.sessionIdentity == expectedSession else { throw DealCompletionDisputeError.ownerChanged }
        try await verifyStaffSession(context)
        let rows: [StaffDealCompletionDisputeResolutionResult]
        do {
            rows = try await context.requestClient
                .rpc("resolve_deal_completion_dispute", params: StaffDealCompletionDisputeResolutionParameters(
                    p_dispute_id: attempt.disputeID,
                    p_expected_version: attempt.expectedVersion,
                    p_outcome: attempt.outcome.rawValue,
                    p_public_summary: attempt.publicSummary,
                    p_request_id: attempt.requestID
                ))
                .execute().value
        } catch { throw mapped(error) }
        try await verifyStaffSession(context)
        guard rows.count == 1, let row = rows.first,
              row.dispute_id == attempt.disputeID,
              row.status == attempt.outcome,
              row.version == attempt.expectedVersion + 1,
              CosignDealStage(rawValue: row.deal_stage) != nil,
              validTimestamp(row.resolved_at) else {
            throw DealCompletionDisputeError.invalidResult
        }
        return DealCompletionDisputeMutationResult(
            dispute_id: row.dispute_id, status: row.status, version: row.version,
            deal_stage: row.deal_stage, occurred_at: row.resolved_at
        )
    }

    private static func requestContext(
        expectedOwnerID: UUID, expectedSession: EmailRecoverySessionPolicy.Identity? = nil
    ) async throws -> Context {
        do {
            let authClient = try CosignBackend.client
            let session = try await authClient.auth.session
            let identity = EmailAuthService.recoveryIdentity(session)
            guard !session.accessToken.isEmpty, session.user.id == expectedOwnerID,
                  expectedSession.map({ $0 == identity }) ?? true else {
                throw DealCompletionDisputeError.ownerChanged
            }
            return Context(
                authClient: authClient,
                requestClient: try CosignBackend.client(accessToken: session.accessToken),
                ownerID: session.user.id,
                sessionIdentity: identity
            )
        } catch let error as DealCompletionDisputeError {
            throw error
        } catch {
            throw mapped(error)
        }
    }

    private static func verifyOwner(_ context: Context) throws {
        try Task.checkCancellation()
        guard context.sessionIdentity.sessionID != nil,
              context.authClient.auth.currentSession.map(EmailAuthService.recoveryIdentity) == context.sessionIdentity else {
            throw DealCompletionDisputeError.ownerChanged
        }
    }

    static func participantError(_ error: Error) -> DealCompletionDisputeError {
        (error as? DealCompletionDisputeError) ?? mapped(error)
    }

    private static func verifyStaffSession(_ context: Context) async throws {
        try Task.checkCancellation()
        guard let session = try? await context.authClient.auth.session,
              context.sessionIdentity.sessionID != nil,
              EmailAuthService.recoveryIdentity(session) == context.sessionIdentity else {
            throw DealCompletionDisputeError.ownerChanged
        }
        guard StaffSupportVerificationPolicy.isElevated(session) else {
            throw DealCompletionDisputeError.unavailable
        }
    }

    private static func mapped(_ error: Error) -> DealCompletionDisputeError {
        guard let postgrest = error as? PostgrestError else { return .retryable }
        if postgrest.message.contains("deal_completion_dispute_legal_policy_unavailable") {
            return .legalPolicyUnavailable
        }
        if postgrest.message.contains("deal_completion_dispute_creator_response_window_open") {
            return .creatorResponseWindowOpen
        }
        if postgrest.message.contains("deal_completion_dispute_creator_response_window_closed") {
            return .creatorResponseWindowClosed
        }
        if postgrest.message.contains("deal_completion_dispute_already_upheld") {
            return .previouslyUpheld
        }
        if postgrest.message.contains("deal_completion_dispute_already_open") ||
            postgrest.message.contains("deal_completion_dispute_deliverables_changed") ||
            postgrest.message.contains("deal_completion_dispute_deliverable_changed") ||
            postgrest.message.contains("deal_completion_dispute_revision_already_requested") {
            return .conflict
        }
        return switch postgrest.code {
        case "22023": .invalidInput
        case "40001", "23505": .conflict
        case "42501", "28000": .unavailable
        case "55000": .legalPolicyUnavailable
        default: .retryable
        }
    }

    private static func isNewestFirst(_ rows: [StaffDealCompletionDispute]) -> Bool {
        zip(rows, rows.dropFirst()).allSatisfy { newer, older in
            guard let a = timestamp(newer.filed_at), let b = timestamp(older.filed_at) else { return false }
            return a > b || (a == b && newer.dispute_id.uuidString > older.dispute_id.uuidString)
        }
    }

    private static func isOlder(_ row: StaffDealCompletionDispute, than cursor: DealCompletionDisputeCursor) -> Bool {
        guard let rowDate = timestamp(row.filed_at), let cursorDate = timestamp(cursor.filedAt) else { return false }
        return rowDate < cursorDate || (rowDate == cursorDate && row.dispute_id.uuidString < cursor.disputeID.uuidString)
    }

    private static func timestamp(_ value: String) -> Date? {
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return fractional.date(from: value) ?? ISO8601DateFormatter().date(from: value)
    }

    private static func validTimestamp(_ value: String) -> Bool { timestamp(value) != nil }
}
