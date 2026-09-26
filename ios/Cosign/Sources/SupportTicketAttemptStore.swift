import Foundation
import Security

enum SupportTicketAttemptStoreError: Error {
    case unavailable(OSStatus)
    case invalidSavedAttempt
}

// Ticket text is private support content. Only an uncertain mutation is kept,
// encrypted by the device Keychain and scoped to the signed-in account.
enum SupportTicketAttemptStore {
    private static let createService = "com.cosign.support-ticket-create-attempt"
    private static let replyService = "com.cosign.support-ticket-reply-attempt"

    private static func account(userID: UUID) -> String { userID.uuidString.lowercased() }
    private static func replyAccount(userID: UUID, ticketID: UUID) -> String {
        "\(userID.uuidString.lowercased()):\(ticketID.uuidString.lowercased())"
    }

    private static func query(service: String, account: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: account]
    }

    static func loadCreate(userID: UUID) throws -> SupportTicketCreateAttempt? {
        let attempt: SupportTicketCreateAttempt? = try load(
            service: createService, account: account(userID: userID)
        )
        guard let attempt else { return nil }
        guard attempt.subject == attempt.subject.trimmingCharacters(in: .whitespacesAndNewlines),
              attempt.subject.unicodeScalars.count >= 5,
              attempt.subject.unicodeScalars.count <= 140,
              !attempt.body.isEmpty,
              attempt.body == attempt.body.trimmingCharacters(in: .whitespacesAndNewlines),
              attempt.body.unicodeScalars.count <= 4000,
              !attempt.clientVersion.isEmpty,
              attempt.clientVersion.unicodeScalars.count <= 64 else {
            throw SupportTicketAttemptStoreError.invalidSavedAttempt
        }
        return attempt
    }

    static func saveCreate(_ attempt: SupportTicketCreateAttempt, userID: UUID) throws {
        if let saved = try loadCreate(userID: userID), saved != attempt {
            throw SupportTicketAttemptStoreError.invalidSavedAttempt
        }
        try save(attempt, service: createService, account: account(userID: userID))
    }

    static func clearCreate(userID: UUID) throws {
        try clear(service: createService, account: account(userID: userID))
    }

    static func loadReply(userID: UUID, ticketID: UUID) throws -> SupportTicketReplyAttempt? {
        let attempt: SupportTicketReplyAttempt? = try load(
            service: replyService, account: replyAccount(userID: userID, ticketID: ticketID)
        )
        guard attempt?.ticketID == ticketID else {
            if attempt == nil { return nil }
            throw SupportTicketAttemptStoreError.invalidSavedAttempt
        }
        if let attempt,
           (attempt.expectedVersion < 1 || attempt.body.isEmpty
            || attempt.body != attempt.body.trimmingCharacters(in: .whitespacesAndNewlines)
            || attempt.body.unicodeScalars.count > 4000) {
            throw SupportTicketAttemptStoreError.invalidSavedAttempt
        }
        return attempt
    }

    static func saveReply(_ attempt: SupportTicketReplyAttempt, userID: UUID) throws {
        let account = replyAccount(userID: userID, ticketID: attempt.ticketID)
        if let saved: SupportTicketReplyAttempt = try load(service: replyService, account: account),
           saved != attempt {
            throw SupportTicketAttemptStoreError.invalidSavedAttempt
        }
        try save(attempt, service: replyService, account: account)
    }

    static func clearReply(userID: UUID, ticketID: UUID) throws {
        try clear(service: replyService, account: replyAccount(userID: userID, ticketID: ticketID))
    }

    private static func load<T: Decodable>(service: String, account: String) throws -> T? {
        var request = query(service: service, account: account)
        request[kSecReturnData as String] = true
        request[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(request as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else {
            throw SupportTicketAttemptStoreError.unavailable(status)
        }
        guard let data = item as? Data,
              let attempt = try? JSONDecoder().decode(T.self, from: data) else {
            throw SupportTicketAttemptStoreError.invalidSavedAttempt
        }
        return attempt
    }

    private static func save<T: Encodable>(_ attempt: T, service: String, account: String) throws {
        let data = try JSONEncoder().encode(attempt)
        let base = query(service: service, account: account)
        let status = SecItemUpdate(base as CFDictionary,
                                   [kSecValueData as String: data] as CFDictionary)
        if status == errSecSuccess { return }
        guard status == errSecItemNotFound else {
            throw SupportTicketAttemptStoreError.unavailable(status)
        }
        var add = base
        add[kSecValueData as String] = data
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let result = SecItemAdd(add as CFDictionary, nil)
        guard result == errSecSuccess else { throw SupportTicketAttemptStoreError.unavailable(result) }
    }

    private static func clear(service: String, account: String) throws {
        let status = SecItemDelete(query(service: service, account: account) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw SupportTicketAttemptStoreError.unavailable(status)
        }
    }
}
