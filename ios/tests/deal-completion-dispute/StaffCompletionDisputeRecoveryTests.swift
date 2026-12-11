import Foundation

// The production store runs unchanged against a private in-memory Keychain.
typealias CFDictionary = [String: Any]
typealias CFTypeRef = Any
typealias OSStatus = Int32
let kSecClass = "class"
let kSecClassGenericPassword = "generic-password"
let kSecAttrService = "service"
let kSecAttrAccount = "account"
let kSecValueData = "data"
let kSecAttrAccessible = "accessibility"
let kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly = "device-only"
let kSecReturnData = "return-data"
let kSecMatchLimit = "match-limit"
let kSecMatchLimitOne = "one"
let errSecSuccess: OSStatus = 0
let errSecItemNotFound: OSStatus = -25_300
let errSecDuplicateItem: OSStatus = -25_299

private enum Keychain {
    nonisolated(unsafe) static var items: [String: Data] = [:]

    static func key(_ query: CFDictionary) -> String {
        (query[kSecAttrService] as! String) + "/" + (query[kSecAttrAccount] as! String)
    }
}

func SecItemCopyMatching(_ query: CFDictionary, _ result: inout CFTypeRef?) -> OSStatus {
    result = Keychain.items[Keychain.key(query)]
    return result == nil ? errSecItemNotFound : errSecSuccess
}

func SecItemUpdate(_ query: CFDictionary, _ changes: CFDictionary) -> OSStatus {
    let key = Keychain.key(query)
    guard Keychain.items[key] != nil else { return errSecItemNotFound }
    Keychain.items[key] = changes[kSecValueData] as? Data
    return errSecSuccess
}

func SecItemAdd(_ item: CFDictionary, _ result: CFTypeRef?) -> OSStatus {
    let key = Keychain.key(item)
    guard Keychain.items[key] == nil else { return errSecDuplicateItem }
    precondition(item[kSecAttrAccessible] as? String == kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly)
    Keychain.items[key] = item[kSecValueData] as? Data
    return errSecSuccess
}

func SecItemDelete(_ query: CFDictionary) -> OSStatus {
    Keychain.items.removeValue(forKey: Keychain.key(query)) == nil ? errSecItemNotFound : errSecSuccess
}

struct PostgrestError: Error {
    let message: String
    let code: String
}

@main
struct StaffCompletionDisputeRecoveryTests {
    static func main() throws {
        typealias Store = StaffDealCompletionDisputeAttemptStore
        let owner = UUID()
        let otherOwner = UUID()
        let backend = URL(string: "https://staging.example.test")!
        let otherBackend = URL(string: "https://production.example.test")!
        let first = attempt()
        let second = attempt()
        let changed = attempt(disputeID: first.disputeID, requestID: first.requestID, outcome: .brandUpheld)

        try Store.save(first, userID: owner, backendURL: backend)
        try Store.save(second, userID: owner, backendURL: backend)
        try Store.save(first, userID: owner, backendURL: backend)
        let original = try Store.pending(userID: owner, backendURL: backend)
        precondition(original == [first.disputeID: first, second.disputeID: second])
        try expectInvalid { try Store.save(changed, userID: owner, backendURL: backend) }
        try expectInvalid { try Store.clear(changed, userID: owner, backendURL: backend) }
        try expectInvalid { try Store.clear(first, userID: otherOwner, backendURL: backend) }
        try expectInvalid { try Store.clear(first, userID: owner, backendURL: otherBackend) }

        let otherOwnerPending = try Store.pending(userID: otherOwner, backendURL: backend)
        let otherBackendPending = try Store.pending(userID: owner, backendURL: otherBackend)
        precondition(otherOwnerPending.isEmpty && otherBackendPending.isEmpty)
        try Store.clear(first, userID: owner, backendURL: backend)
        let remaining = try Store.pending(userID: owner, backendURL: backend)
        precondition(remaining == [second.disputeID: second], "Confirmation must clear only the confirmed decision")
        try Store.clear(second, userID: owner, backendURL: backend)
        let empty = try Store.pending(userID: owner, backendURL: backend)
        precondition(empty.isEmpty && Keychain.items.isEmpty)

        let legacy = attempt()
        let legacyAccount = owner.uuidString.lowercased() + ":" + legacy.disputeID.uuidString.lowercased()
        Keychain.items["com.cosign.staff-deal-completion-dispute-resolution/" + legacyAccount] =
            try JSONEncoder().encode(legacy)
        let beforePromotion = try Store.pending(userID: owner, backendURL: backend)
        let legacyRead = try Store.load(userID: owner, disputeID: legacy.disputeID)
        let unrelatedLegacy = try Store.load(userID: otherOwner, disputeID: legacy.disputeID)
        precondition(beforePromotion.isEmpty && legacyRead == legacy && unrelatedLegacy == nil)
        try expectInvalid {
            try Store.save(attempt(disputeID: legacy.disputeID), userID: owner, backendURL: backend)
        }
        try Store.save(legacy, userID: owner, backendURL: backend)
        let promoted = try Store.pending(userID: owner, backendURL: backend)
        precondition(promoted == [legacy.disputeID: legacy])
        try Store.clear(legacy, userID: owner, backendURL: backend)
        let clearedLegacy = try Store.load(userID: owner, disputeID: legacy.disputeID)
        let clearedPending = try Store.pending(userID: owner, backendURL: backend)
        precondition(clearedLegacy == nil && clearedPending.isEmpty)

        let databaseErrors: [(String, String, DealCompletionDisputeError, Bool)] = [
            ("22023", "invalid_deal_completion_dispute_resolution", .invalidInput, true),
            ("40001", "deal_completion_dispute_changed", .conflict, true),
            ("23505", "deal_completion_dispute_request_conflict", .conflict, true),
            ("55000", "deal_completion_dispute_creator_response_window_open", .creatorResponseWindowOpen, true),
            ("55000", "deal_completion_dispute_legal_policy_unavailable", .legalPolicyUnavailable, true),
            ("42501", "deal_completion_dispute_unavailable", .unavailable, false),
            ("28000", "current session missing", .unavailable, false),
            ("PGRST000", "connection interrupted", .retryable, false),
        ]
        for (code, message, expected, shouldDiscard) in databaseErrors {
            let mapped = StaffDisputeErrorMapping.classify(PostgrestError(message: message, code: code))
            precondition(mapped == expected && mapped.canDiscardStaffResolutionAttempt == shouldDiscard, message)
        }
        for uncertainty in [DealCompletionDisputeError.invalidResult, .ownerChanged, .retryable] {
            precondition(!uncertainty.canDiscardStaffResolutionAttempt)
        }
        let timeout = StaffDisputeErrorMapping.classify(URLError(.timedOut))
        precondition(timeout == .retryable && !timeout.canDiscardStaffResolutionAttempt)
        print("Staff dispute exact saved recovery, scope isolation, and failure disposition checks passed.")
    }

    private static func attempt(
        disputeID: UUID = UUID(), requestID: UUID = UUID(), outcome: DealCompletionDisputeStatus = .creatorUpheld
    ) -> StaffDealCompletionDisputeResolutionAttempt {
        StaffDealCompletionDisputeResolutionAttempt(
            disputeID: disputeID, expectedVersion: 2, outcome: outcome,
            publicSummary: "Reviewed the submitted material under the agreed brief.", requestID: requestID
        )
    }

    private static func expectInvalid(_ operation: () throws -> Void) throws {
        do {
            try operation()
            preconditionFailure("A previously saved resolution must remain exact and within its original scope")
        } catch DealCompletionDisputeAttemptStoreError.invalidSavedAttempt {}
    }
}
