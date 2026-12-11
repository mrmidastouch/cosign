import Foundation

@main
enum CreatorDealsPaginationAccessibilityTests {
    static func main() {
        let firstOwner = UUID(uuidString: "00000000-0000-0000-0000-000000000001")!
        let secondOwner = UUID(uuidString: "00000000-0000-0000-0000-000000000002")!
        precondition(
            CreatorDealsRequestContext.accepts(
                ownerID: firstOwner,
                currentOwnerID: firstOwner,
                listOwnerID: firstOwner
            )
        )
        precondition(
            !CreatorDealsRequestContext.accepts(
                ownerID: firstOwner,
                currentOwnerID: secondOwner,
                listOwnerID: firstOwner
            )
        )
        precondition(
            !CreatorDealsRequestContext.accepts(
                ownerID: firstOwner,
                currentOwnerID: firstOwner,
                listOwnerID: secondOwner
            )
        )
        precondition(
            !CreatorDealsRequestContext.accepts(
                ownerID: firstOwner,
                currentOwnerID: nil,
                listOwnerID: firstOwner
            )
        )
        let responseDealID = UUID(uuidString: "00000000-0000-0000-0000-000000000003")!
        precondition(CreatorDealsRequestContext.acceptsOutreachResponse(
            ownerID: firstOwner,
            currentOwnerID: firstOwner,
            listOwnerID: firstOwner,
            dealID: responseDealID,
            visibleDealIDs: [responseDealID]
        ))
        precondition(!CreatorDealsRequestContext.acceptsOutreachResponse(
            ownerID: firstOwner,
            currentOwnerID: secondOwner,
            listOwnerID: firstOwner,
            dealID: responseDealID,
            visibleDealIDs: [responseDealID]
        ), "A late response from the previous Creator must not update the new account's list.")
        precondition(!CreatorDealsRequestContext.acceptsOutreachResponse(
            ownerID: firstOwner,
            currentOwnerID: firstOwner,
            listOwnerID: secondOwner,
            dealID: responseDealID,
            visibleDealIDs: [responseDealID]
        ))
        precondition(!CreatorDealsRequestContext.acceptsOutreachResponse(
            ownerID: firstOwner,
            currentOwnerID: firstOwner,
            listOwnerID: firstOwner,
            dealID: responseDealID,
            visibleDealIDs: []
        ), "An action may update only a deal still present in the current Creator list.")

        precondition(
            CreatorDealsRealtimeRefreshPolicy.shouldListen(
                isSceneActive: true,
                isCancelled: false
            )
        )
        precondition(
            !CreatorDealsRealtimeRefreshPolicy.shouldListen(
                isSceneActive: false,
                isCancelled: false
            )
        )
        precondition(
            !CreatorDealsRealtimeRefreshPolicy.shouldListen(
                isSceneActive: true,
                isCancelled: true
            )
        )
        precondition(
            CreatorDealsRealtimeRefreshPolicy.canRefresh(
                isLoading: false,
                isLoadingMore: false,
                hasPendingResponse: false
            )
        )
        precondition(
            !CreatorDealsRealtimeRefreshPolicy.canRefresh(
                isLoading: true,
                isLoadingMore: false,
                hasPendingResponse: false
            )
        )
        precondition(
            !CreatorDealsRealtimeRefreshPolicy.canRefresh(
                isLoading: false,
                isLoadingMore: true,
                hasPendingResponse: false
            )
        )
        precondition(
            !CreatorDealsRealtimeRefreshPolicy.canRefresh(
                isLoading: false,
                isLoadingMore: false,
                hasPendingResponse: true
            )
        )

        precondition(
            CreatorDealsPaginationAccessibility.label(isLoading: false, failed: false) == "Load more deals"
        )
        precondition(
            CreatorDealsPaginationAccessibility.hint(isLoading: false, failed: false) ==
                "Loads the next page of deals."
        )

        precondition(
            CreatorDealsPaginationAccessibility.label(isLoading: true, failed: false) == "Loading more deals"
        )
        precondition(
            CreatorDealsPaginationAccessibility.hint(isLoading: true, failed: false) ==
                "The next page of deals is loading."
        )

        precondition(
            CreatorDealsPaginationAccessibility.label(isLoading: false, failed: true) ==
                "Retry loading more deals"
        )
        precondition(
            CreatorDealsPaginationAccessibility.hint(isLoading: false, failed: true) ==
                "Retries the next page of deals."
        )

        print("Creator Deals pagination, request-context, and Realtime refresh policy tests passed.")
    }
}
