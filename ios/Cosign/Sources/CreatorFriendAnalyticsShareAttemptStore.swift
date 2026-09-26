import Foundation
import Security

enum CreatorFriendAnalyticsShareAttemptStoreError: Error {
    case unavailable(OSStatus)
    case invalidSavedAttempt
}

// A timed-out consent change keeps its original request ID in per-user,
// per-friend Keychain storage so Retry can reconcile the same server action.
enum CreatorFriendAnalyticsShareAttemptStore {
    private static let service = "com.cosign.creator-friend-analytics-share"

    private static func baseQuery(userID: UUID, profileID: UUID) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String:
                "\(userID.uuidString.lowercased()):\(profileID.uuidString.lowercased())"
        ]
    }

    static func load(
        userID: UUID, profileID: UUID
    ) throws -> CreatorFriendAnalyticsShareAttempt? {
        var query = baseQuery(userID: userID, profileID: profileID)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else {
            throw CreatorFriendAnalyticsShareAttemptStoreError.unavailable(status)
        }
        guard let data = item as? Data,
              let attempt = try? JSONDecoder().decode(
                CreatorFriendAnalyticsShareAttempt.self, from: data
              ),
              attempt.profileID == profileID,
              attempt.expectedVersion >= 0 else {
            throw CreatorFriendAnalyticsShareAttemptStoreError.invalidSavedAttempt
        }
        return attempt
    }

    static func save(
        _ attempt: CreatorFriendAnalyticsShareAttempt, userID: UUID
    ) throws {
        if let saved = try load(userID: userID, profileID: attempt.profileID),
           saved != attempt {
            throw CreatorFriendAnalyticsShareAttemptStoreError.invalidSavedAttempt
        }
        let data = try JSONEncoder().encode(attempt)
        let base = baseQuery(userID: userID, profileID: attempt.profileID)
        let updateStatus = SecItemUpdate(
            base as CFDictionary, [kSecValueData as String: data] as CFDictionary
        )
        if updateStatus == errSecSuccess { return }
        guard updateStatus == errSecItemNotFound else {
            throw CreatorFriendAnalyticsShareAttemptStoreError.unavailable(updateStatus)
        }
        var add = base
        add[kSecValueData as String] = data
        add[kSecAttrAccessible as String] =
            kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let addStatus = SecItemAdd(add as CFDictionary, nil)
        guard addStatus == errSecSuccess else {
            throw CreatorFriendAnalyticsShareAttemptStoreError.unavailable(addStatus)
        }
    }

    static func clear(userID: UUID, profileID: UUID) throws {
        let status = SecItemDelete(baseQuery(userID: userID, profileID: profileID) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw CreatorFriendAnalyticsShareAttemptStoreError.unavailable(status)
        }
    }
}
