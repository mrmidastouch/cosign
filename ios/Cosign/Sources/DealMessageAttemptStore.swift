import Foundation
import Security

enum DealMessageAttemptStoreError: Error {
    case unavailable(OSStatus)
    case invalidSavedAttempt
}

// Only an uncertain in-flight message is stored. User/deal-scoped Keychain
// storage preserves the original UUID and body across navigation or restart.
enum DealMessageAttemptStore {
    private static let service = "com.cosign.deal-message-attempt"

    private static func account(userID: UUID, dealID: UUID) -> String {
        "\(userID.uuidString.lowercased()):\(dealID.uuidString.lowercased())"
    }

    private static func baseQuery(
        userID: UUID, dealID: UUID
    ) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account(userID: userID, dealID: dealID)
        ]
    }

    static func load(userID: UUID, dealID: UUID) throws -> DealMessageAttempt? {
        var query = baseQuery(userID: userID, dealID: dealID)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else {
            throw DealMessageAttemptStoreError.unavailable(status)
        }
        guard let data = item as? Data,
              let attempt = try? JSONDecoder().decode(DealMessageAttempt.self, from: data),
              attempt.dealID == dealID,
              !attempt.body.isEmpty,
              attempt.body == attempt.body.trimmingCharacters(in: .whitespacesAndNewlines),
              attempt.body.unicodeScalars.count <= 4000 else {
            throw DealMessageAttemptStoreError.invalidSavedAttempt
        }
        return attempt
    }

    static func save(
        _ attempt: DealMessageAttempt, userID: UUID
    ) throws {
        if let saved = try load(userID: userID, dealID: attempt.dealID),
           saved != attempt {
            throw DealMessageAttemptStoreError.invalidSavedAttempt
        }
        let data = try JSONEncoder().encode(attempt)
        let base = baseQuery(userID: userID, dealID: attempt.dealID)
        let update = [kSecValueData as String: data]
        let updateStatus = SecItemUpdate(base as CFDictionary, update as CFDictionary)
        if updateStatus == errSecSuccess { return }
        guard updateStatus == errSecItemNotFound else {
            throw DealMessageAttemptStoreError.unavailable(updateStatus)
        }
        var add = base
        add[kSecValueData as String] = data
        add[kSecAttrAccessible as String] =
            kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let addStatus = SecItemAdd(add as CFDictionary, nil)
        guard addStatus == errSecSuccess else {
            throw DealMessageAttemptStoreError.unavailable(addStatus)
        }
    }

    static func clear(_ attempt: DealMessageAttempt, userID: UUID) throws {
        guard let saved = try load(userID: userID, dealID: attempt.dealID) else { return }
        guard saved == attempt else { throw DealMessageAttemptStoreError.invalidSavedAttempt }
        let status = SecItemDelete(baseQuery(
            userID: userID, dealID: attempt.dealID
        ) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw DealMessageAttemptStoreError.unavailable(status)
        }
    }
}

enum ConversationDraftStoreError: Error {
    case unavailable(OSStatus)
    case invalidDraft
}

/// Keeps an unfinished message private to its signed-in owner and conversation.
/// Drafts are device-only and never leave Keychain until the user sends them.
enum ConversationDraftStore {
    private static let service = "com.cosign.conversation-draft"

    private static func account(userID: UUID, scope: String) throws -> String {
        let normalized = scope.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalized.isEmpty, normalized.utf8.count <= 180 else {
            throw ConversationDraftStoreError.invalidDraft
        }
        return "\(userID.uuidString.lowercased()):\(normalized)"
    }

    private static func baseQuery(userID: UUID, scope: String) throws -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: try account(userID: userID, scope: scope)
        ]
    }

    static func load(userID: UUID, scope: String) throws -> String? {
        var query = try baseQuery(userID: userID, scope: scope)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else {
            throw ConversationDraftStoreError.unavailable(status)
        }
        guard let data = item as? Data,
              let draft = String(data: data, encoding: .utf8),
              draft.unicodeScalars.count <= 4000 else {
            throw ConversationDraftStoreError.invalidDraft
        }
        return draft
    }

    static func save(_ draft: String, userID: UUID, scope: String) throws {
        guard draft.unicodeScalars.count <= 4000 else {
            throw ConversationDraftStoreError.invalidDraft
        }
        guard !draft.isEmpty else {
            try clear(userID: userID, scope: scope)
            return
        }
        let data = Data(draft.utf8)
        let base = try baseQuery(userID: userID, scope: scope)
        let update = [kSecValueData as String: data]
        let updateStatus = SecItemUpdate(base as CFDictionary, update as CFDictionary)
        if updateStatus == errSecSuccess { return }
        guard updateStatus == errSecItemNotFound else {
            throw ConversationDraftStoreError.unavailable(updateStatus)
        }
        var add = base
        add[kSecValueData as String] = data
        add[kSecAttrAccessible as String] =
            kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let addStatus = SecItemAdd(add as CFDictionary, nil)
        guard addStatus == errSecSuccess else {
            throw ConversationDraftStoreError.unavailable(addStatus)
        }
    }

    static func clear(userID: UUID, scope: String) throws {
        let status = SecItemDelete(try baseQuery(userID: userID, scope: scope) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw ConversationDraftStoreError.unavailable(status)
        }
    }
}
