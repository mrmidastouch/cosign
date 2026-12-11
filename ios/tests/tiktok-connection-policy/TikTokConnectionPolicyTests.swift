import Foundation

@main
enum TikTokConnectionPolicyTests {
    static func main() {
        let connectionID = UUID(uuidString: "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa")!
        let otherConnectionID = UUID(uuidString: "bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb")!

        precondition(NativeTikTokConnectionPolicy.completionDisposition(
            status: "processing", connectionID: nil, expectedTargetID: connectionID
        ) == .pending)
        precondition(NativeTikTokConnectionPolicy.completionDisposition(
            status: "completed", connectionID: connectionID, expectedTargetID: connectionID
        ) == .connected(connectionID))
        precondition(NativeTikTokConnectionPolicy.completionDisposition(
            status: "completed", connectionID: otherConnectionID, expectedTargetID: connectionID
        ) == .unconfirmed)
        precondition(NativeTikTokConnectionPolicy.completionDisposition(
            status: "cancelled", connectionID: nil, expectedTargetID: nil
        ) == .failed)
        precondition(NativeTikTokConnectionPolicy.completionDisposition(
            status: "pending", connectionID: otherConnectionID, expectedTargetID: nil
        ) == .unconfirmed)

        let basicConfiguration: [String: Any] = [
            "COSIGN_TIKTOK_CONNECTION_ENABLED": "YES",
            "TikTokClientKey": "client-key-123",
        ]
        precondition(!NativeTikTokConnectionPolicy.performanceLinkingEnabled(
            info: basicConfiguration,
            bundleIdentifier: "com.join-cosign.ios"
        ), "Performance linking stays off when only the base connection gate is enabled.")
        precondition(NativeTikTokConnectionPolicy.performanceLinkingEnabled(
            info: basicConfiguration.merging(
                ["COSIGN_TIKTOK_VIDEO_LIST_ENABLED": "YES"],
                uniquingKeysWith: { _, new in new }
            ),
            bundleIdentifier: "com.join-cosign.ios"
        ), "The explicit video.list gate may enable performance linking for the configured app.")
        precondition(!NativeTikTokConnectionPolicy.performanceLinkingEnabled(
            info: [
                "COSIGN_TIKTOK_CONNECTION_ENABLED": "NO",
                "COSIGN_TIKTOK_VIDEO_LIST_ENABLED": "YES",
                "TikTokClientKey": "client-key-123",
            ],
            bundleIdentifier: "com.join-cosign.ios"
        ), "The performance gate cannot bypass the base connection gate.")

        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let expiryFormatter = ISO8601DateFormatter()
        expiryFormatter.formatOptions = [.withInternetDateTime]
        let state = "state_abcdefghijklmnopqrstuvwxABC1234567890"
        let performanceScopes = ["user.info.basic", "video.list"]
        func performanceAttempt(scopes: [String]) -> NativeTikTokConnectionAttempt? {
            NativeTikTokConnectionPolicy.validatedAttempt(
                ok: true,
                state: state,
                expiresAt: expiryFormatter.string(from: now.addingTimeInterval(600)),
                clientKey: "client-key-123",
                configuredClientKey: "client-key-123",
                redirectURI: NativeTikTokConnectionPolicy.iosRedirectURI,
                scopes: scopes,
                expectedScopes: performanceScopes,
                now: now
            )
        }
        precondition(performanceAttempt(scopes: performanceScopes) != nil,
                     "Performance consent accepts exactly the ordered read-only scope pair.")
        precondition(performanceAttempt(scopes: ["user.info.basic"]) == nil,
                     "A base-only grant cannot start performance access.")
        precondition(performanceAttempt(
            scopes: ["user.info.basic", "video.list", "video.upload"]
        ) == nil, "A performance grant must reject unapproved posting scopes.")
        precondition(performanceAttempt(
            scopes: ["video.list", "user.info.basic"]
        ) == nil, "The performance grant must match the server's exact scope ordering.")

        for state in ["connected", "sync_pending", "healthy", "permission_limited", "disconnected", "revoked"] {
            precondition(
                NativeTikTokConnectionPolicy.canDisconnect(platform: "tiktok", state: state),
                "TikTok state should support owner-authenticated disconnect: \(state)"
            )
        }
        precondition(!NativeTikTokConnectionPolicy.canDisconnect(
            platform: "instagram", state: "connected"
        ), "The TikTok disconnect handler must not be sent another provider's connection.")
        precondition(!NativeTikTokConnectionPolicy.canDisconnect(
            platform: "tiktok", state: "authorization_pending"
        ), "An incomplete authorization attempt is not a stored connection to disconnect.")
        precondition(!NativeTikTokConnectionPolicy.canDisconnect(
            platform: "tiktok", state: "provider_unavailable"
        ), "Unavailable placeholder records must not be passed to the provider handler.")

        precondition(NativeTikTokConnectionPolicy.disconnectionReceipt(
            expectedConnectionID: connectionID,
            returnedConnectionID: connectionID,
            state: "disconnected",
            providerRevocation: "pending"
        ) == .revocationPending)
        precondition(NativeTikTokConnectionPolicy.disconnectionReceipt(
            expectedConnectionID: connectionID,
            returnedConnectionID: connectionID,
            state: "disconnected",
            providerRevocation: "not_required"
        ) == .disconnected)
        precondition(NativeTikTokConnectionPolicy.disconnectionReceipt(
            expectedConnectionID: connectionID,
            returnedConnectionID: connectionID,
            state: "revoked",
            providerRevocation: "complete"
        ) == .revoked)
        precondition(NativeTikTokConnectionPolicy.disconnectionReceipt(
            expectedConnectionID: connectionID,
            returnedConnectionID: otherConnectionID,
            state: "revoked",
            providerRevocation: "complete"
        ) == .invalid, "A receipt for a different connection must never be accepted.")
        precondition(NativeTikTokConnectionPolicy.disconnectionReceipt(
            expectedConnectionID: connectionID,
            returnedConnectionID: connectionID,
            state: "connected",
            providerRevocation: "complete"
        ) == .invalid, "An active connection must not be reported as disconnected.")
        precondition(NativeTikTokConnectionPolicy.disconnectionReceipt(
            expectedConnectionID: connectionID,
            returnedConnectionID: connectionID,
            state: "disconnected",
            providerRevocation: "unknown"
        ) == .invalid, "Unknown provider revocation states must fail closed.")
    }
}
