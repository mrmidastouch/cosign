import Foundation

@main
private struct InstagramPerformanceConnectionStatusTests {
    static func main() {
        let disconnected = CreatorSocialConnectionStatus.resolve(
            hasSnapshot: true,
            isLoading: false,
            states: []
        )
        precondition(disconnected == .disconnected && disconnected.isResolved,
                     "Offer connection only after a confirmed empty Instagram connection list.")

        let owner = UUID()
        let linkedWithoutReportRows: [String] = []
        let connected = CreatorSocialConnectionStatus.resolve(
            hasSnapshot: true,
            isLoading: false,
            states: [.connected]
        )
        precondition(linkedWithoutReportRows.isEmpty && connected == .connected,
                     "An empty metrics response must not erase a confirmed linked account.")
        let instagramConnectionID = UUID()
        let refreshable = CreatorInstagramPerformanceConnectionPolicy.refreshableConnection(
            id: instagramConnectionID,
            displayHandle: "  signedbycosign  ",
            platform: "instagram",
            state: "connected"
        )
        precondition(refreshable == CreatorInstagramPerformanceConnection(
            id: instagramConnectionID,
            displayHandle: "signedbycosign"
        ), "A linked Instagram account with no report row remains directly refreshable.")
        let secondConnectionID = UUID()
        let secondRefreshable = CreatorInstagramPerformanceConnectionPolicy.refreshableConnection(
            id: secondConnectionID,
            displayHandle: "secondcreator",
            platform: "instagram",
            state: "healthy"
        )
        let multiAccountConnections = [refreshable, secondRefreshable].compactMap { $0 }
        precondition(multiAccountConnections.count == 2)
        precondition(Set(multiAccountConnections.map(\.id)) == Set([instagramConnectionID, secondConnectionID]),
                     "Each linked Instagram account keeps its own owner-scoped refresh target.")
        for state in ["connected", "healthy"] {
            precondition(CreatorInstagramPerformanceConnectionPolicy.refreshableConnection(
                id: UUID(), displayHandle: "active", platform: "instagram", state: state
            ) != nil, "Refresh only server-accepted active Instagram states.")
        }
        for state in ["authorization_pending", "sync_pending", "permission_limited", "provider_unavailable", "disconnected", "revoked"] {
            precondition(CreatorInstagramPerformanceConnectionPolicy.refreshableConnection(
                id: UUID(), displayHandle: "inactive", platform: "instagram", state: state
            ) == nil, "Do not request metrics until the server accepts the account state.")
        }
        precondition(CreatorInstagramPerformanceConnectionPolicy.refreshableConnection(
            id: UUID(), displayHandle: "other provider", platform: "youtube", state: "connected"
        ) == nil)
        precondition(CreatorInstagramPerformanceConnectionPolicy.refreshableConnection(
            id: UUID(), displayHandle: "  ", platform: "instagram", state: "healthy"
        )?.displayHandle == "Connected Instagram account")
        let refreshFailure = CreatorInstagramPerformanceServiceError.refreshFailure
        precondition(refreshFailure("reconnect_instagram") == .reconnectRequired)
        precondition(refreshFailure("permission_unavailable") == .reconnectRequired)
        precondition(refreshFailure("connection_unavailable") == .connectionUnavailable)
        precondition(refreshFailure("sync_in_progress") == .retrySoon)
        precondition(refreshFailure("try_again_shortly") == .retrySoon)
        precondition(refreshFailure("instagram_metrics_unavailable") == nil)
        precondition(CreatorInstagramPerformanceConnectionStatusPolicy.shouldPreserveAfterFailure(
            loadedOwnerID: owner,
            expectedOwnerID: owner,
            activeOwnerID: owner,
            isAccountChange: false
        ), "Preserve connection state when metrics fail after a same-owner connection read.")

        let unresolvedAfterLookupFailure = CreatorSocialConnectionStatus.resolve(
            hasSnapshot: false,
            isLoading: false,
            states: []
        )
        precondition(unresolvedAfterLookupFailure == .unavailable)
        precondition(!CreatorInstagramPerformanceConnectionStatusPolicy.shouldPreserveAfterFailure(
            loadedOwnerID: nil,
            expectedOwnerID: owner,
            activeOwnerID: owner,
            isAccountChange: false
        ), "A failed connection-list request cannot confirm a disconnected state.")

        let unresolvedDuringLookup = CreatorSocialConnectionStatus.resolve(
            hasSnapshot: false,
            isLoading: true,
            states: []
        )
        precondition(unresolvedDuringLookup == .checking)
        precondition(!CreatorInstagramPerformanceConnectionStatusPolicy.shouldPreserveAfterFailure(
            loadedOwnerID: owner,
            expectedOwnerID: owner,
            activeOwnerID: UUID(),
            isAccountChange: false
        ), "Do not preserve connection state after an owner change.")
        precondition(!CreatorInstagramPerformanceConnectionStatusPolicy.shouldPreserveAfterFailure(
            loadedOwnerID: owner,
            expectedOwnerID: owner,
            activeOwnerID: owner,
            isAccountChange: true
        ))

        print("Instagram performance connection status passed.")
    }
}
