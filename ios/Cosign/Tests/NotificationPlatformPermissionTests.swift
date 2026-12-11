import Foundation
import UserNotifications

@main
enum NotificationPlatformPermissionTests {
    static func main() {
        precondition(
            NotificationPlatformPermission(UNAuthorizationStatus.notDetermined) == .notRequested
        )
        precondition(
            NotificationPlatformPermission(UNAuthorizationStatus.denied) == .denied
        )
        precondition(
            NotificationPlatformPermission(UNAuthorizationStatus.authorized) == .allowed
        )
        precondition(
            NotificationPlatformPermission(UNAuthorizationStatus.provisional) == .provisional
        )
        precondition(NotificationPlatformPermission.denied.title == "Off in iOS Settings")
        precondition(NotificationPlatformPermission.allowed.title == "Allowed by iOS")
        precondition(NotificationPlatformPermission.temporary.title == "Temporary access")
        precondition(NotificationPlatformPermission.checking.title == "Checking device access")

        print("Notification platform permission tests passed.")
    }
}
