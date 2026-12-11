import Foundation

private func expect(_ condition: @autoclosure () -> Bool, _ message: String) {
    guard condition() else {
        fputs("FAIL: \(message)\n", stderr)
        exit(1)
    }
}

@main
private struct InAppNotificationRequestPolicyTests {
    static func main() {
        let unreadID = UUID(uuidString: "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa")!
        let readID = UUID(uuidString: "bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb")!
        let ownerID = UUID(uuidString: "cccccccc-cccc-4ccc-8ccc-cccccccccccc")!
        let otherOwnerID = UUID(uuidString: "dddddddd-dddd-4ddd-8ddd-dddddddddddd")!

        expect(InAppNotificationRealtimeContract.event == "notifications_changed",
               "Realtime listens for the server's notification invalidation event")
        expect(InAppNotificationRealtimeContract.topic(for: ownerID) ==
               "user:cccccccc-cccc-4ccc-8ccc-cccccccccccc:notifications",
               "Realtime topics must be scoped to the authenticated user's UUID")
        expect(InAppNotificationRealtimeContract.topic(for: ownerID) !=
               InAppNotificationRealtimeContract.topic(for: otherOwnerID),
               "Different accounts must use different private notification topics")

        expect(InAppNotificationBatchReadPolicy.canStart(
            isMarkingVisibleRead: false, isOpeningNotification: false,
            isRetryingRead: false, isLocatingPushNotification: false
        ), "A loaded unread batch should be markable when no competing action is active")
        expect(!InAppNotificationBatchReadPolicy.canStart(
            isMarkingVisibleRead: true, isOpeningNotification: false,
            isRetryingRead: false, isLocatingPushNotification: false
        ), "A second same-tick batch read must be rejected after synchronous reservation")
        expect(!InAppNotificationBatchReadPolicy.canStart(
            isMarkingVisibleRead: false, isOpeningNotification: true,
            isRetryingRead: false, isLocatingPushNotification: false
        ), "Batch read must not compete with opening a notification")
        expect(!InAppNotificationBatchReadPolicy.canStart(
            isMarkingVisibleRead: false, isOpeningNotification: false,
            isRetryingRead: false, isLocatingPushNotification: true
        ), "Batch read must not compete with locating a push notification")

        expect(InAppNotificationRefreshPolicy.shouldRefresh(
            isSceneActive: true, isCancelled: false
        ), "The feed should refresh while its screen is active")
        expect(!InAppNotificationRefreshPolicy.shouldRefresh(
            isSceneActive: false, isCancelled: false
        ), "The feed must stop refreshing when its scene is inactive")
        expect(!InAppNotificationRefreshPolicy.shouldRefresh(
            isSceneActive: true, isCancelled: true
        ), "The feed must stop refreshing when its view task is cancelled")
        expect(InAppNotificationRefreshPolicy.activeRefreshIntervalNanoseconds == 15_000_000_000,
               "Foreground recovery reads should resume within 15 seconds")

        expect(InAppNotificationRequestPolicy.accepts(
            requestGeneration: 12, currentGeneration: 12
        ), "The latest feed request should apply")
        expect(!InAppNotificationRequestPolicy.accepts(
            requestGeneration: 11, currentGeneration: 12
        ), "An older list or count response must not replace the current feed")

        expect(InAppNotificationViewRequestContext.accepts(
            requestGeneration: 12, currentGeneration: 12,
            requestOwnerID: ownerID, currentOwnerID: ownerID, listOwnerID: ownerID
        ), "A current response for the displayed account should apply")
        expect(!InAppNotificationViewRequestContext.accepts(
            requestGeneration: 12, currentGeneration: 12,
            requestOwnerID: ownerID, currentOwnerID: otherOwnerID, listOwnerID: ownerID
        ), "A response from a previous signed-in account must be discarded")
        expect(!InAppNotificationViewRequestContext.accepts(
            requestGeneration: 12, currentGeneration: 12,
            requestOwnerID: ownerID, currentOwnerID: ownerID, listOwnerID: otherOwnerID
        ), "A response must not apply after the displayed account changes")
        expect(!InAppNotificationViewRequestContext.accepts(
            requestGeneration: 12, currentGeneration: 12,
            requestOwnerID: ownerID, currentOwnerID: nil, listOwnerID: ownerID
        ), "A response must not apply after the signed-in account becomes unavailable")
        expect(!InAppNotificationViewRequestContext.accepts(
            requestGeneration: 11, currentGeneration: 12,
            requestOwnerID: ownerID, currentOwnerID: ownerID, listOwnerID: ownerID
        ), "Matching account identity must not let an older request apply")

        expect(InAppNotificationRequestPolicy.mayApplyReadFailure(
            notificationID: unreadID, requestGeneration: 12,
            currentGeneration: 12, currentUnreadIDs: [unreadID]
        ), "A current unread row should show a failed read confirmation")
        expect(!InAppNotificationRequestPolicy.mayApplyReadFailure(
            notificationID: unreadID, requestGeneration: 11,
            currentGeneration: 12, currentUnreadIDs: [unreadID]
        ), "A stale read failure must not change refreshed feed feedback")
        expect(!InAppNotificationRequestPolicy.mayApplyReadFailure(
            notificationID: readID, requestGeneration: 12,
            currentGeneration: 12, currentUnreadIDs: [unreadID]
        ), "A failed read must not mark a removed or already-read row")

        print("In-app notification request policy passed")
    }
}
