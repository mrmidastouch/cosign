import Foundation
import Security

enum CreatorSafetyReportAttemptStoreError: Error {
    case unavailable(OSStatus)
    case invalidSavedAttempt
}

// Stores only the exact transition identity needed to safely retry an uncertain
// request. Report details and other private queue data never enter the Keychain.
enum CreatorSafetyReportAttemptStore {
    private static let service = "com.cosign.creator-safety-report-transition"

    private static func account(userID: UUID, reportID: UUID) -> String {
        "\(userID.uuidString.lowercased()):\(reportID.uuidString.lowercased())"
    }

    private static func query(userID: UUID, reportID: UUID) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: account(userID: userID, reportID: reportID)]
    }

    static func load(userID: UUID, reportID: UUID) throws -> CreatorSafetyReportTransitionAttempt? {
        var request = query(userID: userID, reportID: reportID)
        request[kSecReturnData as String] = true
        request[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(request as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else { throw CreatorSafetyReportAttemptStoreError.unavailable(status) }
        guard let data = item as? Data,
              let attempt = try? JSONDecoder().decode(CreatorSafetyReportTransitionAttempt.self, from: data),
              attempt.reportID == reportID,
              attempt.expectedVersion > 0,
              attempt.nextState == .reviewing || attempt.nextState == .resolved else {
            throw CreatorSafetyReportAttemptStoreError.invalidSavedAttempt
        }
        return attempt
    }

    static func save(
        _ attempt: CreatorSafetyReportTransitionAttempt,
        userID: UUID
    ) throws {
        guard attempt.expectedVersion > 0,
              attempt.nextState == .reviewing || attempt.nextState == .resolved else {
            throw CreatorSafetyReportAttemptStoreError.invalidSavedAttempt
        }
        if let saved = try load(userID: userID, reportID: attempt.reportID), saved != attempt {
            throw CreatorSafetyReportAttemptStoreError.invalidSavedAttempt
        }
        let data = try JSONEncoder().encode(attempt)
        let base = query(userID: userID, reportID: attempt.reportID)
        let status = SecItemUpdate(base as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if status == errSecSuccess { return }
        guard status == errSecItemNotFound else { throw CreatorSafetyReportAttemptStoreError.unavailable(status) }
        var add = base
        add[kSecValueData as String] = data
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let result = SecItemAdd(add as CFDictionary, nil)
        guard result == errSecSuccess else { throw CreatorSafetyReportAttemptStoreError.unavailable(result) }
    }

    static func clear(userID: UUID, reportID: UUID) throws {
        let status = SecItemDelete(query(userID: userID, reportID: reportID) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw CreatorSafetyReportAttemptStoreError.unavailable(status)
        }
    }
}
