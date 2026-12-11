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
              let saved = try? JSONDecoder().decode(CampaignOutreachAttempt.self, from: data),
              saved.actorUserID == nil || saved.actorUserID == userID,
              saved.workspaceID == workspaceID,
              saved.creatorProfileID == creatorProfileID else {
            throw CampaignOutreachAttemptStoreError.invalidSavedAttempt
        }
        let attempt = saved.bindingActor(userID)
        guard attempt.isValid else {
            throw CampaignOutreachAttemptStoreError.invalidSavedAttempt
        }
        return attempt
    }

    static func save(
        _ attempt: CampaignOutreachAttempt, userID: UUID
    ) throws {
        guard attempt.actorUserID == userID, attempt.isValid else {
            throw CampaignOutreachAttemptStoreError.invalidSavedAttempt
        }
        if let saved = try load(
            userID: userID, workspaceID: attempt.workspaceID,
            creatorProfileID: attempt.creatorProfileID
        ) {
            guard saved == attempt else {
                throw CampaignOutreachAttemptStoreError.invalidSavedAttempt
            }
            return
        }
        let data = try JSONEncoder().encode(attempt)
        let base = baseQuery(
            userID: userID, workspaceID: attempt.workspaceID,
            creatorProfileID: attempt.creatorProfileID
        )
        var add = base
        add[kSecValueData as String] = data
        add[kSecAttrAccessible as String] =
            kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let addStatus = SecItemAdd(add as CFDictionary, nil)
        if addStatus == errSecDuplicateItem {
            guard let saved = try load(
                userID: userID,
                workspaceID: attempt.workspaceID,
                creatorProfileID: attempt.creatorProfileID
            ), saved == attempt else {
                throw CampaignOutreachAttemptStoreError.invalidSavedAttempt
            }
            return
        }
        guard addStatus == errSecSuccess else {
            throw CampaignOutreachAttemptStoreError.unavailable(addStatus)
        }
    }

    @MainActor static func clear(_ attempt: CampaignOutreachAttempt, userID: UUID) throws {
        guard let saved = try load(
            userID: userID, workspaceID: attempt.workspaceID,
            creatorProfileID: attempt.creatorProfileID
        ) else { return }
        guard saved == attempt else {
            throw CampaignOutreachAttemptStoreError.invalidSavedAttempt
        }
        let status = SecItemDelete(baseQuery(
            userID: userID, workspaceID: attempt.workspaceID,
            creatorProfileID: attempt.creatorProfileID
        ) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw CampaignOutreachAttemptStoreError.unavailable(status)
        }
    }
}
