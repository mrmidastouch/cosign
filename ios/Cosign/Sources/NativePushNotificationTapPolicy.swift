import Foundation

enum NativePushNotificationTapPolicy {
    static let pendingNotificationDefaultsKey = "cosign.pendingPushNotificationID.v1"
    static let maximumAdditionalLookupPages = 8

    static func shouldClearPendingDestination(
        previousOwnerID: UUID?,
        nextOwnerID: UUID?
    ) -> Bool {
        guard let previousOwnerID else { return false }
        return previousOwnerID != nextOwnerID
    }

    /// Push payloads are navigation hints only. The app uses this identifier to
    /// fetch the authoritative, owner-scoped notification row before opening it.
    static func notificationID(from userInfo: [AnyHashable: Any]) -> UUID? {
        guard let cosign = userInfo["cosign"] as? [String: Any],
              let rawID = cosign["notification_id"] as? String else { return nil }
        return exactUUID(rawID)
    }

    static func storedNotificationID(from value: String) -> UUID? {
        exactUUID(value)
    }

    static func shouldContinueNotificationLookup(
        fetchedPages: Int,
        hasMore: Bool
    ) -> Bool {
        hasMore && fetchedPages >= 0 && fetchedPages < maximumAdditionalLookupPages
    }

    private static func exactUUID(_ value: String) -> UUID? {
        guard value.count == 36,
              let id = UUID(uuidString: value),
              id.uuidString.lowercased() == value.lowercased() else { return nil }
        return id
    }
}

enum NativePushNotificationLookupEnd: Equatable {
    case paused
    case olderNotificationsRemain
    case notificationNotFound

    var hasAnotherSearchBatch: Bool {
        self == .olderNotificationsRemain
    }

    static func resolve(taskCancelled: Bool, hasMore: Bool) -> Self {
        if taskCancelled { return .paused }
        return hasMore ? .olderNotificationsRemain : .notificationNotFound
    }
}
