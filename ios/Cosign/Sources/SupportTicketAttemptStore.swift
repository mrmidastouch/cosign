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
    private static let transitionService = "com.cosign.support-ticket-transition-attempt"
    private static let ownerReviewService = "com.cosign.support-ticket-owner-review-attempt"
    private static let assignmentService = "com.cosign.support-ticket-assignment-attempt"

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
              attempt.attachmentRequestID == nil || attempt.composeMode == .bugReport,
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
           (!SupportTicketMutationVersionPolicy.canAdvance(expectedVersion: attempt.expectedVersion)
            || attempt.body.isEmpty
            || attempt.body != attempt.body.trimmingCharacters(in: .whitespacesAndNewlines)
            || attempt.body.unicodeScalars.count > 4000) {
            throw SupportTicketAttemptStoreError.invalidSavedAttempt
        }
        return attempt
    }

    static func saveReply(_ attempt: SupportTicketReplyAttempt, userID: UUID) throws {
        guard SupportTicketMutationVersionPolicy.canAdvance(expectedVersion: attempt.expectedVersion),
              !attempt.body.isEmpty,
              attempt.body == attempt.body.trimmingCharacters(in: .whitespacesAndNewlines),
              attempt.body.unicodeScalars.count <= 4000 else {
            throw SupportTicketAttemptStoreError.invalidSavedAttempt
        }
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

    static func loadTransition(
        userID: UUID, ticketID: UUID
    ) throws -> SupportTicketTransitionAttempt? {
        let attempt: SupportTicketTransitionAttempt? = try load(
            service: transitionService,
            account: replyAccount(userID: userID, ticketID: ticketID)
        )
        guard attempt?.ticketID == ticketID else {
            if attempt == nil { return nil }
            throw SupportTicketAttemptStoreError.invalidSavedAttempt
        }
        if let attempt,
           (!SupportTicketMutationVersionPolicy.canAdvance(expectedVersion: attempt.expectedVersion)
            || (attempt.nextStatus != .awaitingUser && attempt.nextStatus != .resolved)) {
            throw SupportTicketAttemptStoreError.invalidSavedAttempt
        }
        return attempt
    }

    static func saveTransition(
        _ attempt: SupportTicketTransitionAttempt, userID: UUID
    ) throws {
        guard SupportTicketMutationVersionPolicy.canAdvance(expectedVersion: attempt.expectedVersion),
              attempt.nextStatus == .awaitingUser || attempt.nextStatus == .resolved else {
            throw SupportTicketAttemptStoreError.invalidSavedAttempt
        }
        let account = replyAccount(userID: userID, ticketID: attempt.ticketID)
        if let saved: SupportTicketTransitionAttempt = try load(
            service: transitionService, account: account
        ), saved != attempt {
            throw SupportTicketAttemptStoreError.invalidSavedAttempt
        }
        try save(attempt, service: transitionService, account: account)
    }

    static func clearTransition(userID: UUID, ticketID: UUID) throws {
        try clear(service: transitionService, account: replyAccount(userID: userID, ticketID: ticketID))
    }

    static func loadOwnerReview(
        userID: UUID, ticketID: UUID
    ) throws -> SupportTicketOwnerReviewAttempt? {
        let attempt: SupportTicketOwnerReviewAttempt? = try load(
            service: ownerReviewService,
            account: replyAccount(userID: userID, ticketID: ticketID)
        )
        guard attempt?.ticketID == ticketID else {
            if attempt == nil { return nil }
            throw SupportTicketAttemptStoreError.invalidSavedAttempt
        }
        if let attempt,
           !SupportTicketOwnerReviewAttemptPolicy.accepts(
                nextState: attempt.nextState,
                expectedVersion: attempt.expectedVersion
           ) {
            throw SupportTicketAttemptStoreError.invalidSavedAttempt
        }
        return attempt
    }

    static func saveOwnerReview(
        _ attempt: SupportTicketOwnerReviewAttempt, userID: UUID
    ) throws {
        guard SupportTicketOwnerReviewAttemptPolicy.accepts(
            nextState: attempt.nextState,
            expectedVersion: attempt.expectedVersion
        ) else {
            throw SupportTicketAttemptStoreError.invalidSavedAttempt
        }
        let account = replyAccount(userID: userID, ticketID: attempt.ticketID)
        if let saved: SupportTicketOwnerReviewAttempt = try load(
            service: ownerReviewService, account: account
        ), saved != attempt {
            throw SupportTicketAttemptStoreError.invalidSavedAttempt
        }
        try save(attempt, service: ownerReviewService, account: account)
    }

    static func clearOwnerReview(userID: UUID, ticketID: UUID) throws {
        try clear(service: ownerReviewService, account: replyAccount(userID: userID, ticketID: ticketID))
    }

    static func loadAssignment(
        userID: UUID, ticketID: UUID, backendURL: URL
    ) throws -> StaffSupportAssignmentAttempt? {
        let account = assignmentAccount(userID: userID, ticketID: ticketID, backendURL: backendURL)
        let attempt: StaffSupportAssignmentAttempt? = try load(service: assignmentService, account: account)
        if let attempt, attempt.ticketID != ticketID {
            throw SupportTicketAttemptStoreError.invalidSavedAttempt
        }
        return attempt
    }

    static func saveAssignment(
        _ attempt: StaffSupportAssignmentAttempt, userID: UUID, backendURL: URL
    ) throws {
        if let saved = try loadAssignment(userID: userID, ticketID: attempt.ticketID, backendURL: backendURL),
           saved != attempt {
            throw SupportTicketAttemptStoreError.invalidSavedAttempt
        }
        try save(
            attempt, service: assignmentService,
            account: assignmentAccount(userID: userID, ticketID: attempt.ticketID, backendURL: backendURL)
        )
    }

    static func clearAssignment(userID: UUID, ticketID: UUID, backendURL: URL) throws {
        try clear(
            service: assignmentService,
            account: assignmentAccount(userID: userID, ticketID: ticketID, backendURL: backendURL)
        )
    }

    private static func assignmentAccount(userID: UUID, ticketID: UUID, backendURL: URL) -> String {
        "\(backendURL.absoluteString):\(replyAccount(userID: userID, ticketID: ticketID))"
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
