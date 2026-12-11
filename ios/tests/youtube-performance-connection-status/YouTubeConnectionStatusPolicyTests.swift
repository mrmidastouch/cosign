import Foundation

@main
private struct YouTubeConnectionStatusPolicyTests {
    static func main() {
        youtubeBrowserReturnAcceptance()

        for state in ["connected", "sync_pending", "healthy", "permission_limited"] {
            precondition(
                CreatorYouTubeConnectionStatusPolicy.isConnected(
                    platform: "youtube", state: state
                ),
                "A linked YouTube channel remains connected independently of report rows."
            )
        }

        for state in ["authorization_pending", "disconnected", "revoked", "provider_unavailable"] {
            precondition(!CreatorYouTubeConnectionStatusPolicy.isConnected(
                platform: "youtube", state: state
            ))
        }
        precondition(!CreatorYouTubeConnectionStatusPolicy.isConnected(
            platform: "tiktok", state: "connected"
        ))

        let owner = UUID()
        let anotherOwner = UUID()
        precondition(CreatorYouTubeConnectionStatusRetentionPolicy.shouldPreserveAfterFailure(
            loadedOwnerID: owner,
            expectedOwnerID: owner,
            activeOwnerID: owner,
            isAccountChange: false
        ), "Keep linked-account status when report loading fails for the same owner.")
        precondition(!CreatorYouTubeConnectionStatusRetentionPolicy.shouldPreserveAfterFailure(
            loadedOwnerID: nil,
            expectedOwnerID: owner,
            activeOwnerID: owner,
            isAccountChange: false
        ), "A failed connection-list request must clear the linked-account status.")
        precondition(!CreatorYouTubeConnectionStatusRetentionPolicy.shouldPreserveAfterFailure(
            loadedOwnerID: owner,
            expectedOwnerID: owner,
            activeOwnerID: anotherOwner,
            isAccountChange: false
        ), "Do not retain linked-account status after the signed-in owner changes.")
        precondition(!CreatorYouTubeConnectionStatusRetentionPolicy.shouldPreserveAfterFailure(
            loadedOwnerID: owner,
            expectedOwnerID: owner,
            activeOwnerID: owner,
            isAccountChange: true
        ), "Do not retain linked-account status for an account-change failure.")

        print("YouTube connection status retention passed.")
    }
}
