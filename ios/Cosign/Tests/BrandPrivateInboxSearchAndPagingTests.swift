import Foundation

@main
enum BrandPrivateInboxSearchAndPagingTests {
    static func main() {
        precondition(BrandPrivateInboxRealtimeRefreshPolicy.shouldListen(
            isSceneActive: true, isCancelled: false
        ))
        precondition(!BrandPrivateInboxRealtimeRefreshPolicy.shouldListen(
            isSceneActive: false, isCancelled: false
        ))
        precondition(!BrandPrivateInboxRealtimeRefreshPolicy.shouldListen(
            isSceneActive: true, isCancelled: true
        ))
        precondition(BrandPrivateInboxRealtimeRefreshPolicy.shouldReplaceUnsubscribedChannel(
            hasSubscribed: true, isStillUnsubscribed: true,
            isSceneActive: true, isCancelled: false
        ))
        precondition(!BrandPrivateInboxRealtimeRefreshPolicy.shouldReplaceUnsubscribedChannel(
            hasSubscribed: false, isStillUnsubscribed: true,
            isSceneActive: true, isCancelled: false
        ))
        precondition(!BrandPrivateInboxRealtimeRefreshPolicy.shouldReplaceUnsubscribedChannel(
            hasSubscribed: true, isStillUnsubscribed: false,
            isSceneActive: true, isCancelled: false
        ))
        precondition(!BrandPrivateInboxRealtimeRefreshPolicy.shouldReplaceUnsubscribedChannel(
            hasSubscribed: true, isStillUnsubscribed: true,
            isSceneActive: false, isCancelled: false
        ))
        precondition(!BrandPrivateInboxRealtimeRefreshPolicy.shouldReplaceUnsubscribedChannel(
            hasSubscribed: true, isStillUnsubscribed: true,
            isSceneActive: true, isCancelled: true
        ))
        precondition(BrandPrivateInboxRealtimeRefreshPolicy.canRefresh(
            isSceneActive: true, isCancelled: false,
            isRefreshing: false, isLoading: false, isLoadingRooms: false,
            isLoadingMore: false, isLoadingMoreRooms: false
        ))
        for activeState in [
            (true, false, false, false, false),
            (false, true, false, false, false),
            (false, false, true, false, false),
            (false, false, false, true, false),
            (false, false, false, false, true)
        ] {
            precondition(!BrandPrivateInboxRealtimeRefreshPolicy.canRefresh(
                isSceneActive: true, isCancelled: false,
                isRefreshing: activeState.0, isLoading: activeState.1,
                isLoadingRooms: activeState.2, isLoadingMore: activeState.3,
                isLoadingMoreRooms: activeState.4
            ))
        }
        precondition(BrandPrivateInboxRealtimeRefreshPolicy.invalidationDebounceNanoseconds == 300_000_000)
        precondition(BrandPrivateInboxRealtimeRefreshPolicy.reconnectIntervalNanoseconds == 15_000_000_000)
        precondition(BrandPrivateInboxRealtimeRefreshPolicy.reconnectGraceNanoseconds == 5_000_000_000)

        let ownerID = UUID(uuidString: "AAAAAAAA-AAAA-AAAA-AAAA-AAAAAAAAAAAA")!
        let otherOwnerID = UUID(uuidString: "BBBBBBBB-BBBB-BBBB-BBBB-BBBBBBBBBBBB")!
        let workspaceID = UUID(uuidString: "CCCCCCCC-CCCC-CCCC-CCCC-CCCCCCCCCCCC")!
        let otherWorkspaceID = UUID(uuidString: "DDDDDDDD-DDDD-DDDD-DDDD-DDDDDDDDDDDD")!
        precondition(BrandPrivateInboxRealtimeRefreshPolicy.acceptsResponse(
            expectedOwnerID: ownerID,
            currentOwnerID: ownerID,
            expectedWorkspaceID: workspaceID,
            loadedWorkspaceID: workspaceID,
            requestGeneration: 4,
            currentGeneration: 4,
            isCancelled: false
        ))
        precondition(!BrandPrivateInboxRealtimeRefreshPolicy.acceptsResponse(
            expectedOwnerID: ownerID,
            currentOwnerID: otherOwnerID,
            expectedWorkspaceID: workspaceID,
            loadedWorkspaceID: workspaceID,
            requestGeneration: 4,
            currentGeneration: 4,
            isCancelled: false
        ))
        precondition(!BrandPrivateInboxRealtimeRefreshPolicy.acceptsResponse(
            expectedOwnerID: ownerID,
            currentOwnerID: ownerID,
            expectedWorkspaceID: workspaceID,
            loadedWorkspaceID: otherWorkspaceID,
            requestGeneration: 4,
            currentGeneration: 4,
            isCancelled: false
        ))
        precondition(!BrandPrivateInboxRealtimeRefreshPolicy.acceptsResponse(
            expectedOwnerID: ownerID,
            currentOwnerID: ownerID,
            expectedWorkspaceID: workspaceID,
            loadedWorkspaceID: workspaceID,
            requestGeneration: 4,
            currentGeneration: 5,
            isCancelled: false
        ))
        precondition(!BrandPrivateInboxRealtimeRefreshPolicy.acceptsResponse(
            expectedOwnerID: ownerID,
            currentOwnerID: ownerID,
            expectedWorkspaceID: workspaceID,
            loadedWorkspaceID: workspaceID,
            requestGeneration: 4,
            currentGeneration: 4,
            isCancelled: true
        ))

        precondition(BrandPrivateInboxDisplayRules.matches(search: "  CREATOR ", fields: ["Creator One"]))
        precondition(BrandPrivateInboxDisplayRules.matches(search: "alvaro", fields: ["Álvaro Ruiz"]))
        precondition(!BrandPrivateInboxDisplayRules.matches(search: "unmatched", fields: ["Creator One"]))
        precondition(BrandPrivateInboxDisplayRules.matches(search: " \n", fields: []))

        let formatter = ISO8601DateFormatter()
        let newest = formatter.date(from: "2026-10-17T10:00:00Z")!
        let older = formatter.date(from: "2026-10-17T09:00:00Z")!
        let tied = formatter.date(from: "2026-10-17T10:00:00Z")!
        let id1 = UUID(uuidString: "00000000-0000-0000-0000-000000000001")!
        let id2 = UUID(uuidString: "00000000-0000-0000-0000-000000000002")!

        precondition(BrandPrivateInboxPageRules.isStrictlyDescending(
            previousActivityAt: newest,
            previousDealID: id2,
            nextActivityAt: older,
            nextDealID: id1
        ))
        precondition(BrandPrivateInboxPageRules.isStrictlyDescending(
            previousActivityAt: tied,
            previousDealID: id2,
            nextActivityAt: newest,
            nextDealID: id1
        ))
        precondition(!BrandPrivateInboxPageRules.isStrictlyDescending(
            previousActivityAt: newest,
            previousDealID: id1,
            nextActivityAt: tied,
            nextDealID: id2
        ))
        precondition(BrandPrivateInboxPageRules.precedesCursor(
            activityAt: older,
            dealID: id2,
            cursorActivityAt: newest,
            cursorDealID: id1
        ))
        precondition(BrandPrivateInboxPageRules.precedesCursor(
            activityAt: tied,
            dealID: id1,
            cursorActivityAt: newest,
            cursorDealID: id2
        ))
        precondition(!BrandPrivateInboxPageRules.precedesCursor(
            activityAt: newest,
            dealID: id2,
            cursorActivityAt: tied,
            cursorDealID: id2
        ))

        print("Brand private inbox search and paging tests passed.")
    }
}
