import Foundation

@main
@MainActor
struct ParticipantCompletionDisputeRecoveryTests {
    static func main() throws {
        try receiptsMatchOnlyTheirOriginalOperation()
        try attemptStoreKeepsItsExactOwnerDealAndBackend()
        try legacyAttemptsRemainUnboundUntilCleared()
        print("Participant dispute receipt and scoped Keychain recovery checks passed.")
    }

    private static func receiptsMatchOnlyTheirOriginalOperation() throws {
        let dealID = UUID()
        let disputeID = UUID()
        let file = DealCompletionDisputeAttempt.file(.init(
            dealID: dealID, expectedStage: "creator_marked_complete", deliverableID: UUID(),
            expectedDeliverableVersion: 2, reason: .qualityConcern,
            statement: "The work does not meet the approved brief.", requestID: UUID()
        ))
        let response = responseAttempt(dealID: dealID, disputeID: disputeID)
        let filed = try receipt(disputeID: disputeID, status: "open")
        let responded = try receipt(disputeID: disputeID, status: "creator_responded")
        precondition(filed.matches(file) && !filed.matches(response))
        precondition(responded.matches(response) && !responded.matches(file))
        try expect(try !receipt(disputeID: UUID(), status: "creator_responded").matches(response),
                     "A receipt for a different Creator case cannot clear the saved response")
        try expect(try !receipt(disputeID: disputeID, status: "open", stage: "creator_marked_complete").matches(file))
        try expect(try !receipt(disputeID: disputeID, status: "creator_responded", stage: "in_progress").matches(response))
        for resolved in ["creator_upheld", "brand_upheld"] {
            let snapshot = try receipt(disputeID: disputeID, status: resolved)
            precondition(!snapshot.matches(file) && !snapshot.matches(response),
                         "A current resolution is not substituted for a receipt of the original operation")
        }
    }

    private static func attemptStoreKeepsItsExactOwnerDealAndBackend() throws {
        typealias Store = DealCompletionDisputeAttemptStore
        let owner = UUID()
        let otherOwner = UUID()
        let dealID = UUID()
        let otherDeal = UUID()
        let staging = URL(string: "https://staging.example.test")!
        let production = URL(string: "https://production.example.test")!
        let saved = responseAttempt(dealID: dealID)
        let otherBackendAttempt = responseAttempt(dealID: dealID)
        let changed = responseAttempt(dealID: dealID, requestID: saved.requestID)
        let sibling = responseAttempt(dealID: otherDeal)

        try Store.save(saved, userID: owner, backendURL: staging)
        try Store.save(saved, userID: owner, backendURL: staging)
        try Store.save(otherBackendAttempt, userID: owner, backendURL: production)
        try Store.save(sibling, userID: owner, backendURL: staging)
        try expectInvalid { try Store.save(changed, userID: owner, backendURL: staging) }
        try expectInvalid { try Store.clear(.init(attempt: changed, backendURL: staging), userID: owner) }
        let loaded = try Store.load(userID: owner, dealID: dealID, backendURL: staging)
        precondition(loaded == .init(attempt: saved, backendURL: staging))
        try expect(try Store.load(userID: otherOwner, dealID: dealID, backendURL: staging) == nil)
        try Store.clear(loaded!, userID: otherOwner)
        try expect(try Store.load(userID: owner, dealID: dealID, backendURL: staging) == loaded)
        try Store.clear(loaded!, userID: owner)
        try Store.clear(loaded!, userID: owner)
        try expect(try Store.load(userID: owner, dealID: dealID, backendURL: staging) == nil)
        try expect(try Store.load(userID: owner, dealID: dealID, backendURL: production) ==
                     .init(attempt: otherBackendAttempt, backendURL: production))
        try expect(try Store.load(userID: owner, dealID: otherDeal, backendURL: staging) ==
                     .init(attempt: sibling, backendURL: staging))
    }

    private static func legacyAttemptsRemainUnboundUntilCleared() throws {
        typealias Store = DealCompletionDisputeAttemptStore
        let owner = UUID()
        let dealID = UUID()
        let staging = URL(string: "https://staging.example.test")!
        let production = URL(string: "https://production.example.test")!
        let original = responseAttempt(dealID: dealID)
        let legacyAccount = "\(owner.uuidString.lowercased()):\(dealID.uuidString.lowercased())"
        let legacyKey = "com.cosign.deal-completion-dispute-attempt/" + legacyAccount
        Keychain.items[legacyKey] = try JSONEncoder().encode(original)
        let before = Keychain.items
        let legacy = try Store.load(userID: owner, dealID: dealID, backendURL: staging)
        precondition(legacy == .init(attempt: original, backendURL: nil))
        try expect(try Store.load(userID: owner, dealID: dealID, backendURL: production) == legacy)
        precondition(Keychain.items == before, "Reading an unscoped attempt cannot adopt it for the active backend")
        try Store.clear(.init(attempt: original, backendURL: staging), userID: owner)
        precondition(Keychain.items == before, "Clearing a scoped result cannot clear an unscoped saved request")

        let current = responseAttempt(dealID: dealID)
        try Store.save(current, userID: owner, backendURL: staging)
        try expect(try Store.load(userID: owner, dealID: dealID, backendURL: staging) ==
                     .init(attempt: current, backendURL: staging))
        try Store.clear(legacy!, userID: owner)
        try expect(try Store.load(userID: owner, dealID: dealID, backendURL: production) == nil)
        try expect(try Store.load(userID: owner, dealID: dealID, backendURL: staging)?.attempt == current)
    }

    private static func responseAttempt(
        dealID: UUID, disputeID: UUID = UUID(), requestID: UUID = UUID()
    ) -> DealCompletionDisputeAttempt {
        .respond(.init(dealID: dealID, disputeID: disputeID, expectedVersion: 1,
                       response: "The submitted work matches the agreed deliverable.", requestID: requestID))
    }

    private static func receipt(
        disputeID: UUID, status: String, stage: String = "brand_dispute"
    ) throws -> DealCompletionDisputeReceipt {
        let payload = try JSONEncoder().encode([
            "dispute_id": disputeID.uuidString, "resulting_status": status, "resulting_stage": stage,
        ])
        return try JSONDecoder().decode(DealCompletionDisputeReceipt.self, from: payload)
    }

    private static func expectInvalid(_ action: () throws -> Void) throws {
        do {
            try action()
            preconditionFailure("An incompatible request must not replace or clear the saved attempt")
        } catch DealCompletionDisputeAttemptStoreError.invalidSavedAttempt {}
    }

    private static func expect(
        _ condition: @autoclosure () throws -> Bool, _ message: String = "Unexpected recovery result"
    ) rethrows {
        let passed = try condition()
        precondition(passed, message)
    }
}
