import Foundation
import Security

enum CampaignRoomAttemptStoreError: Error {
    case unavailable(OSStatus)
    case invalidSavedAttempt
}

// A lost response keeps the exact channel, body, and UUID in per-user,
// per-campaign Keychain storage. A different account cannot resume it.
enum CampaignRoomAttemptStore {
    private static let service = "com.cosign.campaign-room-attempt"

    private static func baseQuery(
        userID: UUID, campaignID: UUID
    ) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String:
                "\(userID.uuidString.lowercased()):\(campaignID.uuidString.lowercased())"
        ]
    }

    static func load(
        userID: UUID, campaignID: UUID
    ) throws -> CampaignRoomAttempt? {
        var query = baseQuery(userID: userID, campaignID: campaignID)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else {
            throw CampaignRoomAttemptStoreError.unavailable(status)
        }
        guard let data = item as? Data,
              let attempt = try? JSONDecoder().decode(
                CampaignRoomAttempt.self, from: data
              ),
              attempt.campaignID == campaignID,
              !attempt.body.isEmpty,
              attempt.body == attempt.body.trimmingCharacters(
                in: .whitespacesAndNewlines
              ),
              attempt.body.unicodeScalars.count <= 4000 else {
            throw CampaignRoomAttemptStoreError.invalidSavedAttempt
        }
        return attempt
    }

    static func save(_ attempt: CampaignRoomAttempt, userID: UUID) throws {
        if let saved = try load(userID: userID, campaignID: attempt.campaignID),
           saved.messageID != attempt.messageID ||
            saved.channel != attempt.channel || saved.body != attempt.body {
            throw CampaignRoomAttemptStoreError.invalidSavedAttempt
        }
        let data = try JSONEncoder().encode(attempt)
        let base = baseQuery(userID: userID, campaignID: attempt.campaignID)
        let update = [kSecValueData as String: data]
        let updateStatus = SecItemUpdate(base as CFDictionary, update as CFDictionary)
        if updateStatus == errSecSuccess { return }
        guard updateStatus == errSecItemNotFound else {
            throw CampaignRoomAttemptStoreError.unavailable(updateStatus)
        }
        var add = base
        add[kSecValueData as String] = data
        add[kSecAttrAccessible as String] =
            kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let addStatus = SecItemAdd(add as CFDictionary, nil)
        guard addStatus == errSecSuccess else {
            throw CampaignRoomAttemptStoreError.unavailable(addStatus)
        }
    }

    static func clear(userID: UUID, campaignID: UUID) throws {
        let status = SecItemDelete(baseQuery(
            userID: userID, campaignID: campaignID
        ) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw CampaignRoomAttemptStoreError.unavailable(status)
        }
    }
}
