import Foundation

struct NativeInstagramConnectionAttempt: Equatable, Sendable {
    let state: String
    let expiresAt: Date
    let authorizationURL: URL
}

struct NativeInstagramSavedAuthorization: Codable, Equatable, Sendable {
    let stateHash: String
    let expiresAt: Date
    let sessionID: UUID

    func canRecover(sessionID: UUID?, now: Date = Date()) -> Bool {
        self.sessionID == sessionID &&
            stateHash.utf8.count == 64 && stateHash.utf8.allSatisfy {
                (48...57).contains($0) || (97...102).contains($0)
            } && expiresAt.timeIntervalSince(now) <= NativeInstagramConnectionPolicy.maximumAttemptLifetime &&
            now < expiresAt.addingTimeInterval(13 * 60)
    }
}

enum NativeInstagramAuthorizationDisposition: Equatable {
    case connected
    case cancelled
    case failed
    case invalid
}

enum NativeInstagramDisconnectionOutcome: Equatable {
    case disconnected
    case revoked
    case signInRequired
    case unavailable
    case failed
}

enum NativeInstagramAttemptValidationFailure: String, Equatable {
    case unsuccessfulResponse = "unsuccessful_response"
    case invalidState = "invalid_state"
    case callbackSchemeMismatch = "callback_scheme_mismatch"
    case invalidExpiry = "invalid_expiry"
    case expiredAttempt = "expired_attempt"
    case expiryOutsideAllowedWindow = "expiry_outside_allowed_window"
    case invalidAuthorizationURL = "invalid_authorization_url"
    case authorizationEndpointMismatch = "authorization_endpoint_mismatch"
    case invalidAuthorizationParameters = "invalid_authorization_parameters"
}

enum NativeInstagramConnectionPolicy {
    static let maximumAttemptLifetime: TimeInterval = 12 * 60

    static func linkingEnabled(info: [String: Any], bundleIdentifier: String?) -> Bool {
        guard info["COSIGN_INSTAGRAM_CONNECTION_ENABLED"] as? String == "YES",
              let appID = normalized(info["InstagramAppID"] as? String),
              appID.range(of: #"^[0-9]{5,32}$"#, options: .regularExpression) != nil,
              let configID = normalized(info["InstagramConfigID"] as? String),
              configID.range(of: #"^[0-9]{5,32}$"#, options: .regularExpression) != nil,
              let bundleIdentifier,
              bundleIdentifier.range(
                of: #"^[A-Za-z0-9-]+(?:\.[A-Za-z0-9-]+)+$"#,
                options: .regularExpression
              ) != nil,
              !bundleIdentifier.lowercased().hasPrefix("com.example.") else {
            return false
        }
        return true
    }

    static func validatedAttempt(
        ok: Bool,
        state: String,
        expiresAt: String,
        authorizationURL: String,
        callbackScheme: String,
        appID: String,
        configID: String,
        expectedCallbackScheme: String,
        expectedRedirectURI: String,
        now: Date = Date()
    ) -> NativeInstagramConnectionAttempt? {
        guard attemptValidationFailure(
            ok: ok,
            state: state,
            expiresAt: expiresAt,
            authorizationURL: authorizationURL,
            callbackScheme: callbackScheme,
            appID: appID,
            configID: configID,
            expectedCallbackScheme: expectedCallbackScheme,
            expectedRedirectURI: expectedRedirectURI,
            now: now
        ) == nil,
              let expiry = parseDate(expiresAt),
              let url = URL(string: authorizationURL) else {
            return nil
        }
        return NativeInstagramConnectionAttempt(state: state, expiresAt: expiry, authorizationURL: url)
    }

    static func attemptValidationFailure(
        ok: Bool,
        state: String,
        expiresAt: String,
        authorizationURL: String,
        callbackScheme: String,
        appID: String,
        configID: String,
        expectedCallbackScheme: String,
        expectedRedirectURI: String,
        now: Date = Date()
    ) -> NativeInstagramAttemptValidationFailure? {
        guard ok else { return .unsuccessfulResponse }
        guard isValidState(state) else { return .invalidState }
        guard callbackScheme == expectedCallbackScheme else { return .callbackSchemeMismatch }
        guard let expiry = parseDate(expiresAt) else { return .invalidExpiry }
        guard expiry > now else { return .expiredAttempt }
        guard expiry.timeIntervalSince(now) <= maximumAttemptLifetime else {
            return .expiryOutsideAllowedWindow
        }
        guard let url = URL(string: authorizationURL),
              let components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            return .invalidAuthorizationURL
        }
        guard components.scheme == "https",
              components.host == "www.facebook.com",
              components.path == "/dialog/oauth",
              components.user == nil,
              components.password == nil,
              components.port == nil,
              components.fragment == nil else {
            return .authorizationEndpointMismatch
        }
        guard let items = components.queryItems,
              items.count == 5,
              Set(items.map(\.name)).count == items.count,
              items.first(where: { $0.name == "client_id" })?.value == appID,
              items.first(where: { $0.name == "config_id" })?.value == configID,
              items.first(where: { $0.name == "redirect_uri" })?.value == expectedRedirectURI,
              items.first(where: { $0.name == "response_type" })?.value == "code",
              items.first(where: { $0.name == "state" })?.value == state,
              !items.contains(where: { $0.name == "scope" }) else {
            return .invalidAuthorizationParameters
        }
        return nil
    }

    static func authorizationDisposition(
        callbackURL: URL,
        expectedState: String,
        expectedScheme: String
    ) -> NativeInstagramAuthorizationDisposition {
        guard let components = URLComponents(url: callbackURL, resolvingAgainstBaseURL: false),
              components.scheme == expectedScheme,
              components.host == "instagram-connection",
              components.path.isEmpty,
              components.user == nil,
              components.password == nil,
              components.port == nil,
              components.fragment == nil,
              let items = components.queryItems,
              items.count == 2,
              Set(items.map(\.name)) == Set(["state", "result"]),
              Set(items.map(\.name)).count == items.count,
              items.first(where: { $0.name == "state" })?.value == expectedState else {
            return .invalid
        }
        switch items.first(where: { $0.name == "result" })?.value {
        case "connected": return .connected
        case "cancelled": return .cancelled
        case "failed": return .failed
        default: return .invalid
        }
    }

    static func shouldCancelAttempt(after disposition: NativeInstagramAuthorizationDisposition) -> Bool {
        disposition == .invalid
    }

    static func isVerifiedInstagramConnection(
        platform: String,
        state: String,
        ownershipVerifiedAt: String?
    ) -> Bool {
        platform == "instagram"
            && state == "connected"
            && NativeTikTokConnectionPolicy.isVerifiedTimestamp(ownershipVerifiedAt)
    }

    static func canDisconnect(platform: String, state: String) -> Bool {
        platform == "instagram"
            && ["connected", "sync_pending", "healthy", "permission_limited",
                "disconnected", "revoked"].contains(state)
    }

    static func disconnectionReceipt(
        expectedConnectionID: UUID,
        returnedConnectionID: UUID,
        state: String,
        providerRevocation: String
    ) -> NativeInstagramDisconnectionOutcome? {
        guard expectedConnectionID == returnedConnectionID,
              providerRevocation == "user_action_required" else { return nil }
        switch state {
        case "disconnected": return NativeInstagramDisconnectionOutcome.disconnected
        case "revoked": return NativeInstagramDisconnectionOutcome.revoked
        default: return nil
        }
    }

    static func isValidState(_ value: String) -> Bool {
        value.count == 43 && value.unicodeScalars.allSatisfy {
            CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_")
                .contains($0)
        }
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

