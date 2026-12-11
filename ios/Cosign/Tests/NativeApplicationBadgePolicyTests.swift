import Foundation

@main
enum NativeApplicationBadgePolicyTests {
    static func main() {
        precondition(
            NativeApplicationBadgePolicy.displayedCount(
                unreadCount: 7, badgePermissionEnabled: true
            ) == 7,
            "The iOS icon badge should reflect the server's unread count when allowed."
        )
        precondition(
            NativeApplicationBadgePolicy.displayedCount(
                unreadCount: 0, badgePermissionEnabled: true
            ) == 0,
            "A zero unread count must clear the icon badge."
        )
        precondition(
            NativeApplicationBadgePolicy.displayedCount(
                unreadCount: 7, badgePermissionEnabled: false
            ) == 0,
            "The app must respect the user's iOS badge permission."
        )
        precondition(
            NativeApplicationBadgePolicy.displayedCount(
                unreadCount: -1, badgePermissionEnabled: true
            ) == nil,
            "Invalid unread counts must not replace the last confirmed badge."
        )
    }
}
