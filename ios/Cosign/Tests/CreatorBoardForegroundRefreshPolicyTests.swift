import Foundation

@main
enum CreatorBoardForegroundRefreshPolicyTests {
    static func main() {
        precondition(CreatorBoardApplicationStatusRealtimePolicy.shouldReplaceUnsubscribedChannel(
            hasSubscribed: true,
            isStillUnsubscribed: true,
            isSceneActive: true,
            isCancelled: false,
            isReadOnly: false
        ), "Replace a stale application status channel after it connected once.")
        precondition(!CreatorBoardApplicationStatusRealtimePolicy.shouldReplaceUnsubscribedChannel(
            hasSubscribed: false,
            isStillUnsubscribed: true,
            isSceneActive: true,
            isCancelled: false,
            isReadOnly: false
        ), "Do not loop on the initial application status subscription failure.")
        precondition(!CreatorBoardApplicationStatusRealtimePolicy.shouldReplaceUnsubscribedChannel(
            hasSubscribed: true,
            isStillUnsubscribed: true,
            isSceneActive: false,
            isCancelled: false,
            isReadOnly: false
        ), "Do not reconnect an application status channel while backgrounded.")
        precondition(!CreatorBoardApplicationStatusRealtimePolicy.shouldReplaceUnsubscribedChannel(
            hasSubscribed: true,
            isStillUnsubscribed: true,
            isSceneActive: true,
            isCancelled: false,
            isReadOnly: true
        ), "Read-only campaign lists must not create private status channels.")

        precondition(CreatorBoardForegroundRefreshPolicy.shouldRefresh(
            wasActive: false,
            isActive: true
        ), "Returning from the background should refresh public campaign listings.")

        precondition(!CreatorBoardForegroundRefreshPolicy.shouldRefresh(
            wasActive: true,
            isActive: true
        ), "A continuously active scene should not trigger a foreground refresh.")

        precondition(!CreatorBoardForegroundRefreshPolicy.shouldRefresh(
            wasActive: false,
            isActive: false
        ), "Entering the background should not refresh campaign listings.")

        print("Creator Board foreground refresh policy tests passed.")
    }
}
