import Foundation
import Security

enum CreatorFriendMessageAttemptStoreError: Error {
    case unavailable(OSStatus)
    case invalidSavedAttempt
}

// The message body is held in this device-only Keychain item only while a
// send result is uncertain; it never replaces the server conversation.
enum CreatorFriendMessageAttemptStore {
    private static let service = "com.cosign.creator-friend-message-attempt"

    private static func account(userID: UUID, threadID: UUID) -> String {
        "\(userID.uuidString.lowercased()):\(threadID.uuidString.lowercased())"
    }

    private static func query(userID: UUID, threadID: UUID) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: account(userID: userID, threadID: threadID)]
    }

    static func load(userID: UUID, threadID: UUID) throws -> CreatorFriendMessageAttempt? {
        var request = query(userID: userID, threadID: threadID)
        request[kSecReturnData as String] = true
        request[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(request as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else {
            throw CreatorFriendMessageAttemptStoreError.unavailable(status)
        }
        guard let data = item as? Data,
              let attempt = try? JSONDecoder().decode(CreatorFriendMessageAttempt.self, from: data),
              attempt.threadID == threadID,
              !attempt.body.isEmpty,
              attempt.body == attempt.body.trimmingCharacters(in: .whitespacesAndNewlines),
              attempt.body.unicodeScalars.count <= 4000 else {
            throw CreatorFriendMessageAttemptStoreError.invalidSavedAttempt
        }
        return attempt
    }

    static func save(_ attempt: CreatorFriendMessageAttempt, userID: UUID) throws {
        if let saved = try load(userID: userID, threadID: attempt.threadID),
           saved != attempt {
            throw CreatorFriendMessageAttemptStoreError.invalidSavedAttempt
        }
        let data = try JSONEncoder().encode(attempt)
        let base = query(userID: userID, threadID: attempt.threadID)
        let status = SecItemUpdate(base as CFDictionary,
                                   [kSecValueData as String: data] as CFDictionary)
        if status == errSecSuccess { return }
        guard status == errSecItemNotFound else {
            throw CreatorFriendMessageAttemptStoreError.unavailable(status)
        }
        var add = base
        add[kSecValueData as String] = data
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let result = SecItemAdd(add as CFDictionary, nil)
        guard result == errSecSuccess else {
            throw CreatorFriendMessageAttemptStoreError.unavailable(result)
        }
    }

    static func clear(_ attempt: CreatorFriendMessageAttempt, userID: UUID) throws {
        guard let saved = try load(userID: userID, threadID: attempt.threadID) else { return }
        guard saved == attempt else {
            throw CreatorFriendMessageAttemptStoreError.invalidSavedAttempt
        }
        let status = SecItemDelete(query(userID: userID, threadID: attempt.threadID) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw CreatorFriendMessageAttemptStoreError.unavailable(status)
        }
    }
}
