import Foundation

@main
private struct TikTokPerformanceConnectionStatusTests {
    static func main() {
        let owner = UUID()
        let noPerformanceRows: [String] = []

        let connected = CreatorSocialConnectionStatus.resolve(
            hasSnapshot: true,
            isLoading: false,
            states: [.connected]
        )
        precondition(noPerformanceRows.isEmpty && connected == .connected,
                     "A linked TikTok account remains connected when the performance RPC has no rows.")
        precondition(CreatorTikTokPerformanceConnectionStatusPolicy.shouldPreserveAfterFailure(
            loadedOwnerID: owner,
            expectedOwnerID: owner,
            activeOwnerID: owner,
            isAccountChange: false
        ), "Retain fetched connection status when same-owner metrics loading fails.")

        let disconnected = CreatorSocialConnectionStatus.resolve(
            hasSnapshot: true,
            isLoading: false,
            states: []
        )
        precondition(disconnected == .disconnected && disconnected.isResolved,
                     "Connect is available only after the active connection list confirms empty.")

        let pending = CreatorSocialConnectionStatus.resolve(
            hasSnapshot: true,
            isLoading: false,
            states: [.authorizationPending]
        )
        let providerUnavailable = CreatorSocialConnectionStatus.resolve(
            hasSnapshot: true,
            isLoading: false,
            states: [.providerUnavailable]
        )
        precondition(pending == .checking)
        precondition(providerUnavailable == .unavailable)

        precondition(!CreatorTikTokPerformancePermissionPolicy.shouldOfferPermissionForEmptyReport(
            states: [.syncPending], performanceConfigured: true
        ), "Do not request a new TikTok permission while the saved connection is still syncing.")
        precondition(CreatorTikTokPerformancePermissionPolicy.shouldOfferPermissionForEmptyReport(
            states: [.connected, .syncPending], performanceConfigured: true
        ), "A ready account keeps its targeted permission action while another connection is syncing.")
        precondition(CreatorTikTokPerformancePermissionPolicy.shouldOfferPermissionForEmptyReport(
            states: [.connected], performanceConfigured: true
        ), "A confirmed connected account can request separate read-only performance access.")
        precondition(!CreatorTikTokPerformancePermissionPolicy.shouldOfferPermissionForEmptyReport(
            states: [.connected], performanceConfigured: false
        ), "Do not offer the scope action while TikTok performance is unconfigured.")
        precondition(CreatorTikTokPerformancePermissionPolicy.shouldOfferPermissionForEmptyReport(
            states: [.permissionLimited], performanceConfigured: true
        ), "A permission-limited account can receive a targeted scope re-authorization.")

        let listFailure = CreatorSocialConnectionStatus.resolve(
            hasSnapshot: false,
            isLoading: false,
            states: []
        )
        precondition(listFailure == .unavailable)
        precondition(!CreatorTikTokPerformanceConnectionStatusPolicy.shouldPreserveAfterFailure(
            loadedOwnerID: nil,
            expectedOwnerID: owner,
            activeOwnerID: owner,
            isAccountChange: false
        ), "A failed list lookup cannot confirm disconnection.")
        precondition(!CreatorTikTokPerformanceConnectionStatusPolicy.shouldPreserveAfterFailure(
            loadedOwnerID: owner,
            expectedOwnerID: owner,
            activeOwnerID: UUID(),
            isAccountChange: false
        ), "Clear connection status after the signed-in owner changes.")
        precondition(!CreatorTikTokPerformanceConnectionStatusPolicy.shouldPreserveAfterFailure(
            loadedOwnerID: owner,
            expectedOwnerID: owner,
            activeOwnerID: owner,
            isAccountChange: true
        ))

        print("TikTok performance connection status passed.")
    }
}
