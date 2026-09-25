import Foundation
import Security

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
              attempt.expectedVersion >= 0,
              DealDeliverablesService.normalizedHTTPSLink(attempt.url) == attempt.url else {
            throw DealDeliverableAttemptStoreError.invalidSavedAttempt
        }
        return attempt
    }

    static func save(
        _ attempt: DealDeliverableSubmissionAttempt, userID: UUID
    ) throws {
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

    static func clear(userID: UUID, dealID: UUID) throws {
        let status = SecItemDelete(baseQuery(userID: userID, dealID: dealID) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw DealDeliverableAttemptStoreError.unavailable(status)
        }
    }
}
