import Foundation
import Security

enum CampaignOutreachAttemptStoreError: Error {
    case unavailable(OSStatus)
    case invalidSavedAttempt
}

// An uncertain campaign offer remains in Keychain with its original IDs and
// message so an app restart cannot turn a retry into a second deal.
enum CampaignOutreachAttemptStore {
    private static let service = "com.cosign.campaign-outreach-attempt"

    private static func account(
        userID: UUID, workspaceID: UUID, creatorProfileID: UUID
    ) -> String {
        "\(userID.uuidString.lowercased()):\(workspaceID.uuidString.lowercased()):\(creatorProfileID.uuidString.lowercased())"
    }

    private static func baseQuery(
        userID: UUID, workspaceID: UUID, creatorProfileID: UUID
    ) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account(
                userID: userID, workspaceID: workspaceID,
                creatorProfileID: creatorProfileID
            )
        ]
    }

    static func load(
        userID: UUID, workspaceID: UUID, creatorProfileID: UUID
    ) throws -> CampaignOutreachAttempt? {
        var query = baseQuery(
            userID: userID, workspaceID: workspaceID,
            creatorProfileID: creatorProfileID
        )
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else {
            throw CampaignOutreachAttemptStoreError.unavailable(status)
        }
        guard let data = item as? Data,
              let attempt = try? JSONDecoder().decode(CampaignOutreachAttempt.self, from: data),
              attempt.workspaceID == workspaceID,
              attempt.creatorProfileID == creatorProfileID,
              attempt.campaignVersion > 0,
              !attempt.message.isEmpty,
              attempt.message == attempt.message.trimmingCharacters(in: .whitespacesAndNewlines),
              attempt.message.unicodeScalars.count <= 4000 else {
            throw CampaignOutreachAttemptStoreError.invalidSavedAttempt
        }
        return attempt
    }

    static func save(
        _ attempt: CampaignOutreachAttempt, userID: UUID
    ) throws {
        if let saved = try load(
            userID: userID, workspaceID: attempt.workspaceID,
            creatorProfileID: attempt.creatorProfileID
        ), saved.requestID != attempt.requestID {
            throw CampaignOutreachAttemptStoreError.invalidSavedAttempt
        }
        let data = try JSONEncoder().encode(attempt)
        let base = baseQuery(
            userID: userID, workspaceID: attempt.workspaceID,
            creatorProfileID: attempt.creatorProfileID
        )
        let update = [kSecValueData as String: data]
        let updateStatus = SecItemUpdate(base as CFDictionary, update as CFDictionary)
        if updateStatus == errSecSuccess { return }
        guard updateStatus == errSecItemNotFound else {
            throw CampaignOutreachAttemptStoreError.unavailable(updateStatus)
        }
        var add = base
        add[kSecValueData as String] = data
        add[kSecAttrAccessible as String] =
            kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let addStatus = SecItemAdd(add as CFDictionary, nil)
        guard addStatus == errSecSuccess else {
            throw CampaignOutreachAttemptStoreError.unavailable(addStatus)
        }
    }

    static func clear(
        userID: UUID, workspaceID: UUID, creatorProfileID: UUID
    ) throws {
        let status = SecItemDelete(baseQuery(
            userID: userID, workspaceID: workspaceID,
            creatorProfileID: creatorProfileID
        ) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw CampaignOutreachAttemptStoreError.unavailable(status)
        }
    }
}
