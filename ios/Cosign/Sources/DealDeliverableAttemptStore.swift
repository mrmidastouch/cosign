import Foundation
import Security

enum DealDeliverableReviewAction: String, Codable, Sendable {
    case begin
    case revision
    case approve

    var receiptOperation: String {
        switch self {
        case .begin: "begin_review"
        case .revision: "request_revision"
        case .approve: "approve"
        }
    }
}

struct DealDeliverableReviewAttempt: Codable, Equatable, Sendable {
    let dealID: UUID
    let deliverableID: UUID
    let expectedVersion: Int
    let requestID: UUID
    let action: DealDeliverableReviewAction
    let feedback: String?

    var buttonTitle: String {
        switch action {
        case .begin: "Start review"
        case .revision: "Request revision"
        case .approve: "Approve"
        }
    }
}

enum DealDeliverableReviewAttemptStoreError: Error {
    case unavailable(OSStatus)
    case invalidSavedAttempt
}

enum DealDeliverableAttemptClearPolicy {
    static func mayDelete<Attempt: Equatable>(
        saved: Attempt?, matching expected: Attempt
    ) -> Bool {
        saved == expected
    }
}

// A Brand review keeps its exact id, version, action, and feedback until the
// server confirms the idempotent operation.
enum DealDeliverableReviewAttemptStore {
    private static let service = "com.cosign.deal-deliverable-review-attempt"

    private static func baseQuery(userID: UUID, dealID: UUID) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String:
                "\(userID.uuidString.lowercased()):\(dealID.uuidString.lowercased())"
        ]
    }

    static func load(
        userID: UUID, dealID: UUID
    ) throws -> DealDeliverableReviewAttempt? {
        var query = baseQuery(userID: userID, dealID: dealID)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else {
            throw DealDeliverableReviewAttemptStoreError.unavailable(status)
        }
        guard let data = item as? Data,
              let attempt = try? JSONDecoder().decode(
                DealDeliverableReviewAttempt.self, from: data
              ),
              attempt.dealID == dealID,
              DealDeliverableWorkflowPolicy.isValidReviewAttempt(attempt) else {
            throw DealDeliverableReviewAttemptStoreError.invalidSavedAttempt
        }
        return attempt
    }

    static func save(
        _ attempt: DealDeliverableReviewAttempt, userID: UUID
    ) throws {
        guard DealDeliverableWorkflowPolicy.isValidReviewAttempt(attempt) else {
            throw DealDeliverableReviewAttemptStoreError.invalidSavedAttempt
        }
        if let saved = try load(userID: userID, dealID: attempt.dealID),
           saved != attempt {
            throw DealDeliverableReviewAttemptStoreError.invalidSavedAttempt
        }
        let data = try JSONEncoder().encode(attempt)
        let base = baseQuery(userID: userID, dealID: attempt.dealID)
        let updateStatus = SecItemUpdate(base as CFDictionary, [
            kSecValueData as String: data
        ] as CFDictionary)
        if updateStatus == errSecSuccess { return }
        guard updateStatus == errSecItemNotFound else {
            throw DealDeliverableReviewAttemptStoreError.unavailable(updateStatus)
        }
        var add = base
        add[kSecValueData as String] = data
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let addStatus = SecItemAdd(add as CFDictionary, nil)
        guard addStatus == errSecSuccess else {
            throw DealDeliverableReviewAttemptStoreError.unavailable(addStatus)
        }
    }

    static func clear(
        _ attempt: DealDeliverableReviewAttempt, userID: UUID
    ) throws {
        guard let saved = try load(userID: userID, dealID: attempt.dealID) else { return }
        guard DealDeliverableAttemptClearPolicy.mayDelete(saved: saved, matching: attempt) else {
            throw DealDeliverableReviewAttemptStoreError.invalidSavedAttempt
        }
        let status = SecItemDelete(baseQuery(
            userID: userID, dealID: attempt.dealID
        ) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw DealDeliverableReviewAttemptStoreError.unavailable(status)
        }
    }

    static func discardUnrecoverable(userID: UUID, dealID: UUID) throws {
        let saved: DealDeliverableReviewAttempt?
        do {
            saved = try load(userID: userID, dealID: dealID)
        } catch let error as DealDeliverableReviewAttemptStoreError {
            switch error {
            case .invalidSavedAttempt: saved = nil
            case .unavailable: throw error
            }
        }
        guard saved == nil else {
            throw DealDeliverableReviewAttemptStoreError.invalidSavedAttempt
        }
        let status = SecItemDelete(baseQuery(userID: userID, dealID: dealID) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw DealDeliverableReviewAttemptStoreError.unavailable(status)
        }
    }

}

enum DealDeliverableAttemptStoreError: Error {
    case unavailable(OSStatus)
    case invalidSavedAttempt
}

// A user's uncertain link submission keeps its exact request key in this
// device-only Keychain item so a retry cannot change the submitted version.
enum DealDeliverableAttemptStore {
    private static let service = "com.cosign.deal-deliverable-attempt"

    private static func baseQuery(userID: UUID, dealID: UUID) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String:
                "\(userID.uuidString.lowercased()):\(dealID.uuidString.lowercased())"
        ]
    }

    static func load(
        userID: UUID, dealID: UUID
    ) throws -> DealDeliverableSubmissionAttempt? {
        var query = baseQuery(userID: userID, dealID: dealID)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else {
            throw DealDeliverableAttemptStoreError.unavailable(status)
        }
        guard let data = item as? Data,
              let attempt = try? JSONDecoder().decode(
                DealDeliverableSubmissionAttempt.self, from: data
              ),
              attempt.dealID == dealID,
              DealDeliverableWorkflowPolicy.isValidSubmissionAttempt(attempt) else {
            throw DealDeliverableAttemptStoreError.invalidSavedAttempt
        }
        return attempt
    }

    static func save(
        _ attempt: DealDeliverableSubmissionAttempt, userID: UUID
    ) throws {
        guard DealDeliverableWorkflowPolicy.isValidSubmissionAttempt(attempt) else {
            throw DealDeliverableAttemptStoreError.invalidSavedAttempt
        }
        if let saved = try load(userID: userID, dealID: attempt.dealID), saved != attempt {
            throw DealDeliverableAttemptStoreError.invalidSavedAttempt
        }
        let data = try JSONEncoder().encode(attempt)
        let base = baseQuery(userID: userID, dealID: attempt.dealID)
        let updateStatus = SecItemUpdate(base as CFDictionary, [
            kSecValueData as String: data
        ] as CFDictionary)
        if updateStatus == errSecSuccess { return }
        guard updateStatus == errSecItemNotFound else {
            throw DealDeliverableAttemptStoreError.unavailable(updateStatus)
        }
        var add = base
        add[kSecValueData as String] = data
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let addStatus = SecItemAdd(add as CFDictionary, nil)
        guard addStatus == errSecSuccess else {
            throw DealDeliverableAttemptStoreError.unavailable(addStatus)
        }
    }

    static func clear(
        _ attempt: DealDeliverableSubmissionAttempt, userID: UUID
    ) throws {
        guard let saved = try load(userID: userID, dealID: attempt.dealID) else { return }
        guard DealDeliverableAttemptClearPolicy.mayDelete(saved: saved, matching: attempt) else {
            throw DealDeliverableAttemptStoreError.invalidSavedAttempt
        }
        let status = SecItemDelete(baseQuery(
            userID: userID, dealID: attempt.dealID
        ) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw DealDeliverableAttemptStoreError.unavailable(status)
        }
    }

    static func discardUnrecoverable(userID: UUID, dealID: UUID) throws {
        let saved: DealDeliverableSubmissionAttempt?
        do {
            saved = try load(userID: userID, dealID: dealID)
        } catch let error as DealDeliverableAttemptStoreError {
            switch error {
            case .invalidSavedAttempt: saved = nil
            case .unavailable: throw error
            }
        }
        guard saved == nil else {
            throw DealDeliverableAttemptStoreError.invalidSavedAttempt
        }
        let status = SecItemDelete(baseQuery(userID: userID, dealID: dealID) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw DealDeliverableAttemptStoreError.unavailable(status)
        }
    }
}

enum DealDeliverableDraftStoreError: Error {
    case unavailable(OSStatus)
    case invalidDraft
}

/// Keeps an unfinished Creator deliverable link on this device, scoped to its
/// signed-in owner, deal, and deliverable. Draft links are never sent to Supabase.
enum DealDeliverableDraftStore {
    private static let service = "com.cosign.deal-deliverable-draft"

    private static func baseQuery(
        userID: UUID, dealID: UUID, deliverableID: UUID
    ) -> [String: Any] {
        let scope = DealDeliverableDraftPolicy.scope(
            userID: userID, dealID: dealID, deliverableID: deliverableID
        )
        return [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: scope
        ]
    }

    static func load(
        userID: UUID, dealID: UUID, deliverableID: UUID
    ) throws -> String? {
        var query = baseQuery(
            userID: userID, dealID: dealID, deliverableID: deliverableID
        )
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else {
            throw DealDeliverableDraftStoreError.unavailable(status)
        }
        guard let data = item as? Data,
              let draft = String(data: data, encoding: .utf8),
              DealDeliverableDraftPolicy.isValid(draft) else {
            throw DealDeliverableDraftStoreError.invalidDraft
        }
        return draft
    }

    static func save(
        _ draft: String, userID: UUID, dealID: UUID, deliverableID: UUID
    ) throws {
        guard DealDeliverableDraftPolicy.isValid(draft) else {
            throw DealDeliverableDraftStoreError.invalidDraft
        }
        guard !draft.isEmpty else {
            try clear(userID: userID, dealID: dealID, deliverableID: deliverableID)
            return
        }
        let data = Data(draft.utf8)
        let base = baseQuery(
            userID: userID, dealID: dealID, deliverableID: deliverableID
        )
        let updateStatus = SecItemUpdate(base as CFDictionary, [
            kSecValueData as String: data
        ] as CFDictionary)
        if updateStatus == errSecSuccess { return }
        guard updateStatus == errSecItemNotFound else {
            throw DealDeliverableDraftStoreError.unavailable(updateStatus)
        }
        var add = base
        add[kSecValueData as String] = data
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let addStatus = SecItemAdd(add as CFDictionary, nil)
        guard addStatus == errSecSuccess else {
            throw DealDeliverableDraftStoreError.unavailable(addStatus)
        }
    }

    static func clearSubmittedLink(
        _ attempt: DealDeliverableSubmissionAttempt, userID: UUID
    ) throws -> String? {
        let stored = try load(userID: userID, dealID: attempt.dealID, deliverableID: attempt.deliverableID)
        guard DealDeliverableDraftPolicy.matchesSubmittedLink(stored, submittedURL: attempt.url) else {
            return stored
        }
        try clear(userID: userID, dealID: attempt.dealID, deliverableID: attempt.deliverableID)
        return nil
    }

    private static func clear(
        userID: UUID, dealID: UUID, deliverableID: UUID
    ) throws {
        let status = SecItemDelete(baseQuery(
            userID: userID, dealID: dealID, deliverableID: deliverableID
        ) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw DealDeliverableDraftStoreError.unavailable(status)
        }
    }
}
