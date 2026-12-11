import Foundation
import Security

struct NativeYouTubeSavedAuthorization: Codable, Equatable, Sendable {
    let state: String
    let expiresAt: Date
    let sessionID: UUID
    var choice: NativeYouTubeChannelCandidate?
    var expectedConnectionID: UUID? = nil

    // Allow the backend's processing, picker, and receipt windows after start.
    var recoveryDeadline: Date { expiresAt.addingTimeInterval(23 * 60) }

    var isValid: Bool {
        state.utf8.count == 43 && Self.isIdentifier(state)
            && (choice?.isValid ?? true)
            && (expectedConnectionID == nil || choice == nil)
    }

    func choosing(_ channel: NativeYouTubeChannelCandidate) -> Self? {
        guard expectedConnectionID == nil, channel.isValid, choice == nil || choice == channel else { return nil }
        var result = self
        result.choice = channel
        return result
    }

    private static func isIdentifier(_ value: String) -> Bool {
        value.utf8.allSatisfy { byte in
            (48...57).contains(byte) || (65...90).contains(byte) || (97...122).contains(byte)
                || byte == 45 || byte == 95
        }
    }
}

@MainActor
enum NativeYouTubeSavedAuthorizationStore {
    private enum StoreError: Error { case unavailable, invalid, changed }
    private static let service = "com.cosign.youtube-authorization-recovery"

    private static func query(ownerID: UUID, backendURL: URL) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: "\(backendURL.absoluteString):\(ownerID.uuidString.lowercased())"]
    }

    static func load(ownerID: UUID, backendURL: URL) throws -> NativeYouTubeSavedAuthorization? {
        var key = query(ownerID: ownerID, backendURL: backendURL)
        key[kSecMatchLimit as String] = kSecMatchLimitOne
        key[kSecReturnData as String] = true
        var item: CFTypeRef?
        let result = SecItemCopyMatching(key as CFDictionary, &item)
        if result == errSecItemNotFound { return nil }
        guard result == errSecSuccess else { throw StoreError.unavailable }
        guard let data = item as? Data,
              let attempt = try? JSONDecoder().decode(NativeYouTubeSavedAuthorization.self, from: data),
              attempt.isValid else { throw StoreError.invalid }
        return attempt
    }

    static func save(
        _ attempt: NativeYouTubeSavedAuthorization,
        replacing prior: NativeYouTubeSavedAuthorization? = nil,
        ownerID: UUID, backendURL: URL
    ) throws {
        guard attempt.isValid else { throw StoreError.invalid }
        guard try load(ownerID: ownerID, backendURL: backendURL) == prior else { throw StoreError.changed }
        let key = query(ownerID: ownerID, backendURL: backendURL)
        let data = try JSONEncoder().encode(attempt)
        if prior != nil {
            guard SecItemUpdate(key as CFDictionary, [kSecValueData as String: data] as CFDictionary)
                    == errSecSuccess else { throw StoreError.unavailable }
        } else {
            var item = key
            item[kSecValueData as String] = data
            item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            guard SecItemAdd(item as CFDictionary, nil) == errSecSuccess else { throw StoreError.unavailable }
        }
    }

    static func clear(_ attempt: NativeYouTubeSavedAuthorization, ownerID: UUID, backendURL: URL) throws {
        guard try load(ownerID: ownerID, backendURL: backendURL) == attempt else { return }
        try discard(ownerID: ownerID, backendURL: backendURL)
    }

    static func discard(ownerID: UUID, backendURL: URL) throws {
        let result = SecItemDelete(query(ownerID: ownerID, backendURL: backendURL) as CFDictionary)
        guard result == errSecSuccess || result == errSecItemNotFound else { throw StoreError.unavailable }
    }
}
