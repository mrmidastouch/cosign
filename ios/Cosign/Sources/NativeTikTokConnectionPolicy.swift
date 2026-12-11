import Foundation

struct NativeTikTokConnectionAttempt: Equatable, Sendable {
    let state: String
    let expiresAt: Date
    let clientKey: String
    let redirectURI: String
    let scopes: [String]
}

enum NativeTikTokAuthorizationDisposition: Equatable {
    case authorized(code: String, codeVerifier: String)
    case cancelled
    case rejected
    case invalid
}

enum NativeTikTokDisconnectionReceipt: Equatable {
    case disconnected
    case revocationPending
    case revoked
    case invalid
}

enum NativeTikTokCompletionDisposition: Equatable {
    case connected(UUID)
    case pending
    case failed
    case unconfirmed
}

enum NativeTikTokSetupScope: Codable, Hashable, Sendable {
    case profile
    case performance
    case campaign(UUID)

    var key: String {
        switch self {
        case .profile: "profile"
        case .performance: "performance"
        case .campaign(let dealID): "campaign:\(dealID.uuidString.lowercased())"
        }
    }

    var scopes: [String] {
        let identity = NativeTikTokConnectionPolicy.requiredScopes
        return self == .profile ? identity : identity + [NativeTikTokConnectionPolicy.performanceScope]
    }

    func permitsTarget(_ target: UUID?) -> Bool {
        switch self {
        case .profile: target == nil
        case .performance: true
        case .campaign: target != nil
        }
    }
}

struct NativeTikTokSavedCompletion: Codable, Equatable, Sendable {
    let stateHash: String
    let scope: NativeTikTokSetupScope
    let targetConnectionID: UUID?
    let sessionID: UUID
    let savedAt: Date

    func canResume(in scope: NativeTikTokSetupScope, sessionID: UUID?, now: Date = Date()) -> Bool {
        // A claim can take three minutes, and the server confirms a completed grant for ten.
        self.scope == scope && self.sessionID == sessionID && scope.permitsTarget(targetConnectionID)
            && (0...(13 * 60)).contains(now.timeIntervalSince(savedAt))
            && stateHash.utf8.count == 64
            && stateHash.range(of: "^[0-9a-f]{64}$", options: .regularExpression) != nil
    }
}

enum NativeTikTokConnectionPolicy {
    static let requiredScopes = ["user.info.basic"]
    static let performanceScope = "video.list"
    static let iosRedirectURI = "https://join-cosign.com/auth/tiktok/callback"
    static let maximumAttemptLifetime: TimeInterval = 12 * 60

    static func displayIdentity(handle: String?, providerDisplayName: String?) -> String? {
        if let handle = normalized(handle) { return handle }
        if let name = normalized(providerDisplayName) { return "Display name · \(name)" }
        return nil
    }

    static func linkingEnabled(info: [String: Any], bundleIdentifier: String?) -> Bool {
        guard info["COSIGN_TIKTOK_CONNECTION_ENABLED"] as? String == "YES",
              let clientKey = normalized(info["TikTokClientKey"] as? String),
              clientKey.count >= 5,
              !clientKey.uppercased().hasPrefix("UNCONFIGURED"),
              let bundleIdentifier,
              bundleIdentifier.range(
                of: #"^[A-Za-z0-9-]+(?:\.[A-Za-z0-9-]+)+$"#,
                options: .regularExpression
              ) != nil,
              !bundleIdentifier.hasPrefix("com.example.") else {
            return false
        }
        return true
    }

    static func performanceLinkingEnabled(info: [String: Any], bundleIdentifier: String?) -> Bool {
        info["COSIGN_TIKTOK_VIDEO_LIST_ENABLED"] as? String == "YES"
            && linkingEnabled(info: info, bundleIdentifier: bundleIdentifier)
    }

    static func validatedAttempt(
        ok: Bool,
        state: String,
        expiresAt: String,
        clientKey: String,
        configuredClientKey: String,
        redirectURI: String,
        scopes: [String],
        expectedScopes: [String]? = nil,
        now: Date = Date()
    ) -> NativeTikTokConnectionAttempt? {
        let requiredScopes = expectedScopes ?? self.requiredScopes
        guard ok,
              isValidState(state),
              clientKey == configuredClientKey,
              clientKey == normalized(clientKey),
              scopes == requiredScopes,
              let expiry = parseDate(expiresAt),
              expiry > now,
              expiry.timeIntervalSince(now) <= maximumAttemptLifetime,
              isValidRedirectURI(redirectURI) else {
            return nil
        }
        return NativeTikTokConnectionAttempt(
            state: state,
            expiresAt: expiry,
            clientKey: clientKey,
            redirectURI: redirectURI,
            scopes: scopes
        )
    }

    static func authorizationDisposition(
        errorCode: Int,
        expectedState: String,
        actualState: String?,
        expectedRequestID: String,
        actualRequestID: String?,
        code: String?,
        codeVerifier: String?
    ) -> NativeTikTokAuthorizationDisposition {
        // TikTok's SDK cancellation callback is generated locally and omits
        // state/request_id. It is delivered to the completion closure for this
        // in-flight request, so it may safely release that server attempt.
        if errorCode == -2 { return .cancelled }
        guard errorCode == 0 else { return .rejected }
        guard actualState == expectedState,
              actualRequestID == expectedRequestID,
              let code = normalized(code),
              let verifier = normalized(codeVerifier),
              verifier.count <= 128 else {
            return .invalid
        }
        return .authorized(code: code, codeVerifier: verifier)
    }

    static func isVerifiedTimestamp(_ value: String?, now: Date = Date()) -> Bool {
        guard let value, let verifiedAt = parseDate(value) else { return false }
        return verifiedAt <= now
    }

    static func isVerifiedTikTokConnection(
        platform: String,
        state: String,
        ownershipVerifiedAt: String?
    ) -> Bool {
        platform == "tiktok"
            && state == "connected"
            && isVerifiedTimestamp(ownershipVerifiedAt)
    }

    static func completionDisposition(
        status: String, connectionID: UUID?, expectedTargetID: UUID?
    ) -> NativeTikTokCompletionDisposition {
        switch (status, connectionID) {
        case ("completed", let id?) where expectedTargetID == nil || expectedTargetID == id:
            return .connected(id)
        case ("pending", nil), ("processing", nil):
            return .pending
        case ("failed", nil), ("cancelled", nil):
            return .failed
        default:
            return .unconfirmed
        }
    }

    static func canDisconnect(platform: String, state: String) -> Bool {
        platform == "tiktok"
            && ["connected", "sync_pending", "healthy", "permission_limited",
                "disconnected", "revoked"].contains(state)
    }

    static func disconnectionReceipt(
        expectedConnectionID: UUID,
        returnedConnectionID: UUID,
        state: String,
        providerRevocation: String
    ) -> NativeTikTokDisconnectionReceipt {
        guard expectedConnectionID == returnedConnectionID else { return .invalid }
        switch (state, providerRevocation) {
        case ("disconnected", "pending"):
            return .revocationPending
        case ("disconnected", "not_required"):
            return .disconnected
        case ("revoked", "complete"):
            return .revoked
        default:
            return .invalid
        }
    }

    static func isValidState(_ value: String) -> Bool {
        value.count == 43 && value.unicodeScalars.allSatisfy {
            CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_")
                .contains($0)
        }
    }

    private static func isValidRedirectURI(_ value: String) -> Bool {
        guard let components = URLComponents(string: value),
              components.scheme?.lowercased() == "https",
              components.host?.lowercased() == "join-cosign.com",
              components.user == nil,
              components.password == nil,
              components.port == nil,
              components.query == nil,
              components.fragment == nil,
              components.path == "/auth/tiktok/callback",
              value == iosRedirectURI else {
            return false
        }
        return true
    }

    private static func parseDate(_ value: String) -> Date? {
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = fractional.date(from: value) { return date }
        let standard = ISO8601DateFormatter()
        return standard.date(from: value)
    }

    private static func normalized(_ value: String?) -> String? {
        guard let value else { return nil }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}
