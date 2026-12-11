import Foundation

@main
enum BrandContractPageRulesTests {
    static func main() {
        let formatter = ISO8601DateFormatter()
        let newest = formatter.date(from: "2026-10-21T10:00:00Z")!
        let older = formatter.date(from: "2026-10-20T10:00:00Z")!
        let firstID = UUID(uuidString: "00000000-0000-0000-0000-000000000001")!
        let secondID = UUID(uuidString: "00000000-0000-0000-0000-000000000002")!

        precondition(BrandContractPageRules.timestamp("2026-10-21T10:00:00.123Z") != nil)
        precondition(BrandContractPageRules.timestamp("not-a-date") == nil)
        precondition(BrandContractPageRules.isStrictlyDescending(
            previousAcceptedAt: newest,
            previousDealID: secondID,
            nextAcceptedAt: older,
            nextDealID: firstID
        ))
        precondition(BrandContractPageRules.isStrictlyDescending(
            previousAcceptedAt: newest,
            previousDealID: secondID,
            nextAcceptedAt: newest,
            nextDealID: firstID
        ))
        precondition(!BrandContractPageRules.isStrictlyDescending(
            previousAcceptedAt: newest,
            previousDealID: firstID,
            nextAcceptedAt: newest,
            nextDealID: secondID
        ), "Tied timestamps must follow descending deal ID order.")
        precondition(!BrandContractPageRules.isStrictlyDescending(
            previousAcceptedAt: newest,
            previousDealID: firstID,
            nextAcceptedAt: newest,
            nextDealID: firstID
        ), "A repeated deal cannot be accepted as the next row.")

        precondition(BrandContractPageRules.precedesCursor(
            acceptedAt: older,
            dealID: secondID,
            cursorAcceptedAt: newest,
            cursorDealID: firstID
        ))
        precondition(BrandContractPageRules.precedesCursor(
            acceptedAt: newest,
            dealID: firstID,
            cursorAcceptedAt: newest,
            cursorDealID: secondID
        ))
        precondition(!BrandContractPageRules.precedesCursor(
            acceptedAt: newest,
            dealID: secondID,
            cursorAcceptedAt: newest,
            cursorDealID: secondID
        ), "Rows must strictly advance past a pagination cursor.")

        let requestedDealID = UUID(uuidString: "00000000-0000-0000-0000-000000000010")!
        let anotherDealID = UUID(uuidString: "00000000-0000-0000-0000-000000000011")!
        precondition(BrandContractCardLookupRules.accepts(
            requestedDealID: requestedDealID,
            returnedDealIDs: [requestedDealID]
        ))
        precondition(BrandContractCardLookupRules.accepts(
            requestedDealID: requestedDealID,
            returnedDealIDs: []
        ), "A membership-authorized missing deal is represented by an empty exact lookup.")
        precondition(!BrandContractCardLookupRules.accepts(
            requestedDealID: requestedDealID,
            returnedDealIDs: [anotherDealID]
        ), "An exact lookup must not hand the editor a different deal.")
        precondition(!BrandContractCardLookupRules.accepts(
            requestedDealID: requestedDealID,
            returnedDealIDs: [requestedDealID, requestedDealID]
        ), "The exact lookup must return at most one contract card.")

        precondition(BrandContractRealtimeRefreshPolicy.canRefresh(
            isSceneActive: true,
            isCancelled: false,
            isLoading: false,
            isLoadingMore: false,
            hasOpenDraftEditor: false
        ), "An active idle Brand workspace can refresh contract stages.")
        precondition(!BrandContractRealtimeRefreshPolicy.canRefresh(
            isSceneActive: false,
            isCancelled: false,
            isLoading: false,
            isLoadingMore: false,
            hasOpenDraftEditor: false
        ), "Do not refresh contracts while the app is backgrounded.")
        precondition(!BrandContractRealtimeRefreshPolicy.canRefresh(
            isSceneActive: true,
            isCancelled: false,
            isLoading: true,
            isLoadingMore: false,
            hasOpenDraftEditor: false
        ), "A refresh must not cancel an in-flight contracts read.")
        precondition(!BrandContractRealtimeRefreshPolicy.canRefresh(
            isSceneActive: true,
            isCancelled: false,
            isLoading: false,
            isLoadingMore: true,
            hasOpenDraftEditor: false
        ), "A refresh must not discard an in-flight next page.")
        precondition(!BrandContractRealtimeRefreshPolicy.canRefresh(
            isSceneActive: true,
            isCancelled: false,
            isLoading: false,
            isLoadingMore: false,
            hasOpenDraftEditor: true
        ), "Realtime must not disturb unsent Brand draft terms.")
        precondition(BrandContractRealtimeRefreshPolicy.shouldReplaceUnsubscribedChannel(
            hasSubscribed: true,
            isStillUnsubscribed: true,
            isSceneActive: true,
            isCancelled: false
        ), "Replace a stale Brand contract channel only after it previously connected.")
        precondition(!BrandContractRealtimeRefreshPolicy.shouldReplaceUnsubscribedChannel(
            hasSubscribed: false,
            isStillUnsubscribed: true,
            isSceneActive: true,
            isCancelled: false
        ), "Initial subscription failures must not trigger stale-channel recovery.")
        precondition(!BrandContractRealtimeRefreshPolicy.shouldReplaceUnsubscribedChannel(
            hasSubscribed: true,
            isStillUnsubscribed: true,
            isSceneActive: false,
            isCancelled: false
        ), "Background Brand contract screens must not reconnect.")
        precondition(!BrandContractRealtimeRefreshPolicy.shouldReplaceUnsubscribedChannel(
            hasSubscribed: true,
            isStillUnsubscribed: true,
            isSceneActive: true,
            isCancelled: true
        ), "Cancelled Brand contract listeners must not reconnect.")

        print("Brand contract page and cursor rules tests passed.")
    }
}
