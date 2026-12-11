import Foundation

@main
enum NativePushNotificationTapPolicyTests {
    static func main() {
        let notificationID = UUID(uuidString: "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa")!
        let payload: [AnyHashable: Any] = [
            "aps": ["alert": ["title": "New message", "body": "You have a message"]],
            "cosign": [
                "notification_id": notificationID.uuidString.lowercased(),
                "event_type": "private_message",
                "target_path": "/deals/aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa/messages"
            ]
        ]

        precondition(NativePushNotificationTapPolicy.notificationID(from: payload) == notificationID)
        precondition(NativePushNotificationTapPolicy.storedNotificationID(
            from: notificationID.uuidString
        ) == notificationID)
        precondition(NativePushNotificationTapPolicy.notificationID(from: ["aps": [:]]) == nil)
        precondition(NativePushNotificationTapPolicy.notificationID(from: [
            "cosign": ["notification_id": "not-a-uuid"]
        ]) == nil)
        precondition(NativePushNotificationTapPolicy.notificationID(from: [
            "cosign": ["notification_id": "../aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa"]
        ]) == nil)
        precondition(NativePushNotificationTapPolicy.notificationID(from: [
            "cosign": ["notification_id": 42]
        ]) == nil)
        precondition(NativePushNotificationTapPolicy.storedNotificationID(from: "") == nil)
        let ownerID = UUID(uuidString: "11111111-1111-4111-8111-111111111111")!
        let otherOwnerID = UUID(uuidString: "22222222-2222-4222-8222-222222222222")!
        precondition(!NativePushNotificationTapPolicy.shouldClearPendingDestination(
            previousOwnerID: nil, nextOwnerID: ownerID
        ), "A tap made while signed out must survive until the user signs in.")
        precondition(NativePushNotificationTapPolicy.shouldClearPendingDestination(
            previousOwnerID: ownerID, nextOwnerID: otherOwnerID
        ), "A pending external route must be cleared when accounts switch.")
        precondition(NativePushNotificationTapPolicy.shouldClearPendingDestination(
            previousOwnerID: ownerID, nextOwnerID: nil
        ), "A known owner's pending destination must clear when that owner signs out.")
        precondition(!NativePushNotificationTapPolicy.shouldClearPendingDestination(
            previousOwnerID: ownerID, nextOwnerID: ownerID
        ), "A route remains valid for the same signed-in owner.")
        precondition(!NativePushNotificationTapPolicy.shouldClearPendingDestination(
            previousOwnerID: nil, nextOwnerID: nil
        ), "A signed-out refresh without an owner transition must preserve the route.")
        precondition(NativePushNotificationTapPolicy.shouldContinueNotificationLookup(
            fetchedPages: 0, hasMore: true
        ))
        precondition(!NativePushNotificationTapPolicy.shouldContinueNotificationLookup(
            fetchedPages: 8, hasMore: true
        ))
        precondition(!NativePushNotificationTapPolicy.shouldContinueNotificationLookup(
            fetchedPages: 0, hasMore: false
        ))
        precondition(!NativePushNotificationTapPolicy.shouldContinueNotificationLookup(
            fetchedPages: -1, hasMore: true
        ))
        precondition(NativePushNotificationLookupEnd.resolve(
            taskCancelled: true, hasMore: true
        ) == .paused,
        "An interrupted page scan must be resumable, not reported as an older notification.")
        precondition(NativePushNotificationLookupEnd.resolve(
            taskCancelled: true, hasMore: false
        ) == .paused,
        "Cancellation must take precedence over a partial scan reaching its last cursor.")
        precondition(NativePushNotificationLookupEnd.resolve(
            taskCancelled: false, hasMore: true
        ) == .olderNotificationsRemain)
        precondition(NativePushNotificationLookupEnd.olderNotificationsRemain.hasAnotherSearchBatch,
                     "A bounded search with older rows remaining must offer a way to continue.")
        precondition(!NativePushNotificationLookupEnd.notificationNotFound.hasAnotherSearchBatch,
                     "A completed search must not offer a pointless continuation.")
        precondition(!NativePushNotificationLookupEnd.paused.hasAnotherSearchBatch,
                     "A paused search retries its interrupted batch rather than skipping ahead.")
        precondition(NativePushNotificationLookupEnd.resolve(
            taskCancelled: false, hasMore: false
        ) == .notificationNotFound)
    }
}
