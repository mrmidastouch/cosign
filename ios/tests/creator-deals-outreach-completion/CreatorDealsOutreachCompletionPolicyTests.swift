import Foundation

@main
private enum CreatorDealsOutreachCompletionPolicyTests {
    static func main() throws {
        let creatorID = UUID(uuidString: "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa")!
        let otherCreatorID = UUID(uuidString: "bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb")!
        let dealID = UUID(uuidString: "cccccccc-cccc-4ccc-8ccc-cccccccccccc")!

        precondition(CreatorOutreachResponseOwnerPolicy.mayDispatch(
            expectedOwnerID: creatorID,
            requestOwnerID: creatorID
        ), "An invitation response can dispatch for the Creator who opened the list.")
        precondition(!CreatorOutreachResponseOwnerPolicy.mayDispatch(
            expectedOwnerID: creatorID,
            requestOwnerID: otherCreatorID
        ), "A switched account must not dispatch the prior Creator’s response.")
        precondition(!CreatorOutreachResponseOwnerPolicy.mayDispatch(
            expectedOwnerID: creatorID,
            requestOwnerID: nil
        ), "An unverified session cannot dispatch an invitation response.")
        precondition(CreatorOutreachResponseOwnerPolicy.mayApply(
            expectedOwnerID: creatorID,
            requestOwnerID: creatorID,
            activeOwnerID: creatorID
        ), "A response applies only while the initiating Creator still owns the session.")
        precondition(!CreatorOutreachResponseOwnerPolicy.mayApply(
            expectedOwnerID: creatorID,
            requestOwnerID: creatorID,
            activeOwnerID: otherCreatorID
        ), "A delayed RPC response must be ignored after an account switch.")
        precondition(!CreatorOutreachResponseOwnerPolicy.mayApply(
            expectedOwnerID: creatorID,
            requestOwnerID: creatorID,
            activeOwnerID: nil
        ), "A delayed RPC response must be ignored after sign-out.")

        precondition(CreatorDealsRequestContext.acceptsOutreachResponse(
            ownerID: creatorID,
            currentOwnerID: creatorID,
            listOwnerID: creatorID,
            dealID: dealID,
            visibleDealIDs: [dealID]
        ))
        precondition(!CreatorDealsRequestContext.acceptsOutreachResponse(
            ownerID: creatorID,
            currentOwnerID: creatorID,
            listOwnerID: creatorID,
            dealID: dealID,
            visibleDealIDs: []
        ), "A response must mutate only a deal in the visible list.")

        precondition(CreatorDealsRequestContext.acceptsOutreachCompletionCleanup(
            ownerID: creatorID,
            currentOwnerID: creatorID,
            listOwnerID: creatorID
        ), "A completed response may clear its busy flag after pagination hides the deal.")
        precondition(!CreatorDealsRequestContext.acceptsOutreachCompletionCleanup(
            ownerID: creatorID,
            currentOwnerID: otherCreatorID,
            listOwnerID: creatorID
        ), "A response from the previous account must not clear current-account state.")
        precondition(!CreatorDealsRequestContext.acceptsOutreachCompletionCleanup(
            ownerID: creatorID,
            currentOwnerID: creatorID,
            listOwnerID: otherCreatorID
        ), "A response must not clear state after the list changes owners.")
        precondition(!CreatorDealsRequestContext.acceptsOutreachCompletionCleanup(
            ownerID: creatorID,
            currentOwnerID: nil,
            listOwnerID: creatorID
        ), "Signed-out cleanup must not mutate the saved list context.")

        precondition(CreatorDealsRealtimeRefreshPolicy.shouldReplaceUnsubscribedChannel(
            hasSubscribed: true,
            isStillUnsubscribed: true,
            isSceneActive: true,
            isCancelled: false
        ), "Replace a stale active Creator Deals channel after it had subscribed.")
        precondition(!CreatorDealsRealtimeRefreshPolicy.shouldReplaceUnsubscribedChannel(
            hasSubscribed: false,
            isStillUnsubscribed: true,
            isSceneActive: true,
            isCancelled: false
        ), "Initial subscription failures must not trigger a replacement loop.")
        precondition(!CreatorDealsRealtimeRefreshPolicy.shouldReplaceUnsubscribedChannel(
            hasSubscribed: true,
            isStillUnsubscribed: true,
            isSceneActive: false,
            isCancelled: false
        ), "Inactive Creator Deals screens must not recreate private channels.")
        precondition(!CreatorDealsRealtimeRefreshPolicy.shouldReplaceUnsubscribedChannel(
            hasSubscribed: true,
            isStillUnsubscribed: true,
            isSceneActive: true,
            isCancelled: true
        ), "Cancelled Creator Deals listeners must not reconnect.")

        try verifyExactReceipt(dealID: dealID)
        verifyLegacyTerminalResponse()
        print("Creator Deals outreach completion, exact receipt, and legacy terminal response checks passed.")
    }

    private static func verifyExactReceipt(dealID: UUID) throws {
        let requestID = UUID()
        let accept = CreatorOutreachResponseAttempt(dealID: dealID, expectedState: .opened, action: .accept, requestID: requestID)
        let decline = CreatorOutreachResponseAttempt(dealID: dealID, expectedState: .opened, action: .decline, requestID: requestID)
        let expectedResults: [(CreatorOutreachResponse, accepts: Bool, declines: Bool)] = [
            (.pending, false, false),
            (.accepted, true, false),
            (.declined, false, true),
            (.expired, true, true)
        ]
        for (response, accepts, declines) in expectedResults {
            precondition(accept.acceptsResult(response) == accepts)
            precondition(decline.acceptsResult(response) == declines)
            precondition(CreatorOutreachResponseReceipt(
                request_id: requestID, deal_id: dealID, expected_state: .opened,
                action: .accept, creator_response: response
            ).matches(accept) == accepts)
            precondition(CreatorOutreachResponseReceipt(
                request_id: requestID, deal_id: dealID, expected_state: .opened,
                action: .decline, creator_response: response
            ).matches(decline) == declines)
        }

        let expiredReceipt = try JSONDecoder().decode(CreatorOutreachResponseReceipt.self, from: Data("""
            {
                "request_id": "\(requestID)", "deal_id": "\(dealID)", "expected_state": "opened",
                "action": "accept", "creator_response": "expired"
            }
            """.utf8))
        precondition(expiredReceipt.matches(accept), "An exact persisted acceptance may have resolved as expired.")
        let mismatched = [
            decline,
            CreatorOutreachResponseAttempt(dealID: UUID(), expectedState: .opened, action: .accept, requestID: requestID),
            CreatorOutreachResponseAttempt(dealID: dealID, expectedState: .contractReady, action: .accept, requestID: requestID),
            CreatorOutreachResponseAttempt(dealID: dealID, expectedState: .opened, action: .accept, requestID: UUID())
        ]
        precondition(mismatched.allSatisfy { !expiredReceipt.matches($0) },
                     "Even an expired receipt cannot clear a different action, deal, expected state or request.")
    }

    private static func verifyLegacyTerminalResponse() {
        let offerStates: [CreatorOutreachOfferState?] = [
            nil, .created, .sent, .opened, .negotiating, .contractReady, .withdrawnPreStart, .acceptedSigned
        ]
        precondition(CreatorOutreachResponse.accepted.isRecordedTerminal(offerState: .contractReady))
        precondition(CreatorOutreachResponse.accepted.isRecordedTerminal(offerState: .acceptedSigned))
        precondition(CreatorOutreachResponse.declined.isRecordedTerminal(offerState: .withdrawnPreStart))
        for state in offerStates {
            precondition(!CreatorOutreachResponse.pending.isRecordedTerminal(offerState: state),
                         "An unanswered invitation must never use closed recovery.")
            precondition(CreatorOutreachResponse.expired.isRecordedTerminal(offerState: state) == (state == .withdrawnPreStart),
                         "Expiration must be recorded as a withdrawn offer before closed recovery can replay it.")
        }
    }
}
