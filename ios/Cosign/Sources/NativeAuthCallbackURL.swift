import Foundation
import Security

enum NativeYouTubeConnectionPolicy {
    enum StartFailure: Equatable {
        case signInRequired
        case providerSetupRequired
        case failed
    }

    static let requiredScopes = [
        "https://www.googleapis.com/auth/youtube.readonly",
        "https://www.googleapis.com/auth/yt-analytics.readonly",
    ]

    static let statePattern = try! NSRegularExpression(pattern: "^[A-Za-z0-9_-]{43}$")
    static let challengePattern = try! NSRegularExpression(pattern: "^[A-Za-z0-9_-]{43}$")

    static func startFailure(errorCode: String?) -> StartFailure {
        switch errorCode {
        case "auth_required": .signInRequired
        case "provider_not_configured": .providerSetupRequired
        default: .failed
        }
    }

    static func acceptsConnectionReceipt(
        ok: Bool, platform: String, state: String, verifiedAt: String?, now: Date = Date()
    ) -> Bool {
        guard ok, platform == "youtube",
              ["connected", "sync_pending", "healthy", "permission_limited"].contains(state),
              let verifiedAt, let timestamp = parseDate(verifiedAt) else { return false }
        return timestamp <= now
    }

    static func linkingEnabled(info: [String: Any], bundleIdentifier: String?) -> Bool {
        info["COSIGN_YOUTUBE_CONNECTION_ENABLED"] as? String == "YES"
            && bundleIdentifier == "com.join-cosign.ios"
            && backendRedirectURI(info: info) != nil
    }

    static func performanceEnabled(info: [String: Any], bundleIdentifier: String?) -> Bool {
        info["COSIGN_YOUTUBE_PERFORMANCE_ENABLED"] as? String == "YES"
            && linkingEnabled(info: info, bundleIdentifier: bundleIdentifier)
    }

    static func campaignPostSyncEnabled(info: [String: Any], bundleIdentifier: String?) -> Bool {
        info["COSIGN_YOUTUBE_CAMPAIGN_POST_SYNC_ENABLED"] as? String == "YES"
            && linkingEnabled(info: info, bundleIdentifier: bundleIdentifier)
    }

    static func validatedAttempt(
        ok: Bool,
        state: String,
        expiresAt: String,
        authorizationURL: String,
        callbackScheme: String,
        expectedCallbackScheme: String,
        expectedRedirectURI: String,
        scopes: [String],
        now: Date = Date()
    ) -> (state: String, expiresAt: Date, authorizationURL: URL)? {
        guard let url = URL(string: authorizationURL),
              var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            return nil
        }
        // The Edge Function builds this query with JavaScript URLSearchParams,
        // which form-encodes spaces as `+`. URLComponents treats `+` as a
        // literal plus, so normalize form spaces before validating scope and
        // prompt values. A literal plus encoded as `%2B` remains untouched.
        components.percentEncodedQuery = components.percentEncodedQuery?.replacingOccurrences(
            of: "+", with: "%20"
        )
        guard ok,
              matches(state, pattern: statePattern),
              callbackScheme == expectedCallbackScheme,
              scopes.sorted() == requiredScopes.sorted(),
              let expiry = parseDate(expiresAt),
              expiry > now, expiry.timeIntervalSince(now) <= 12 * 60,
              components.scheme == "https", components.host == "accounts.google.com",
              components.path == "/o/oauth2/v2/auth", components.user == nil,
              components.password == nil, components.port == nil, components.fragment == nil,
              let items = components.queryItems, items.count == 10,
              Set(items.map(\.name)).count == items.count,
              components.queryItems?.first(where: { $0.name == "redirect_uri" })?.value == expectedRedirectURI,
              components.queryItems?.first(where: { $0.name == "response_type" })?.value == "code",
              components.queryItems?.first(where: { $0.name == "state" })?.value == state,
              components.queryItems?.first(where: { $0.name == "scope" })?.value == requiredScopes.joined(separator: " "),
              components.queryItems?.first(where: { $0.name == "code_challenge_method" })?.value == "S256",
              components.queryItems?.first(where: { $0.name == "code_challenge" })?.value.map({ matches($0, pattern: challengePattern) }) == true,
              components.queryItems?.first(where: { $0.name == "access_type" })?.value == "offline",
              ["consent", "consent select_account"].contains(
                components.queryItems?.first(where: { $0.name == "prompt" })?.value ?? ""
              ),
              ["true", "false"].contains(
                components.queryItems?.first(where: { $0.name == "include_granted_scopes" })?.value ?? ""
              ),
              components.queryItems?.first(where: { $0.name == "client_id" })?.value?.hasSuffix(".apps.googleusercontent.com") == true else {
            return nil
        }
        // Normalize older server responses to the same isolated, read-only
        // authorization used by the current Edge Function.
        var selectedAccountComponents = components
        var selectedAccountItems = items
        guard let promptIndex = selectedAccountItems.firstIndex(where: { $0.name == "prompt" }),
              let grantsIndex = selectedAccountItems.firstIndex(where: { $0.name == "include_granted_scopes" }) else {
            return nil
        }
        selectedAccountItems[promptIndex] = URLQueryItem(
            name: "prompt", value: "consent select_account"
        )
        selectedAccountItems[grantsIndex] = URLQueryItem(name: "include_granted_scopes", value: "false")
        selectedAccountComponents.queryItems = selectedAccountItems
        guard let selectedAccountURL = selectedAccountComponents.url else { return nil }
        return (state, expiry, selectedAccountURL)
    }

    static func callbackResult(
        _ callbackURL: URL,
        expectedState: String,
        expectedScheme: String
    ) -> String? {
        guard let components = URLComponents(url: callbackURL, resolvingAgainstBaseURL: false),
              components.scheme == expectedScheme,
              components.host == "youtube-connection", components.path.isEmpty,
              components.user == nil, components.password == nil, components.port == nil,
              components.fragment == nil,
              let items = components.queryItems, items.count == 2,
              Set(items.map(\.name)) == Set(["state", "result"]),
              Set(items.map(\.name)).count == items.count,
              items.first(where: { $0.name == "state" })?.value == expectedState,
              ["connected", "cancelled", "failed", "multiple_channels", "channel_required", "selected_channel_unavailable"]
                .contains(items.first(where: { $0.name == "result" })?.value ?? "") else {
            return nil
        }
        return items.first(where: { $0.name == "result" })?.value
    }

    static func backendRedirectURI(info: [String: Any]) -> String? {
        guard let value = info["COSIGN_SUPABASE_URL"] as? String,
              let backend = URL(string: value), backend.scheme == "https",
              let host = backend.host, !host.isEmpty,
              backend.user == nil, backend.password == nil,
              backend.path.isEmpty || backend.path == "/",
              backend.query == nil, backend.fragment == nil else { return nil }
        return "https://\(host)/functions/v1/youtube-connection/callback"
    }

    private static func matches(_ value: String, pattern: NSRegularExpression) -> Bool {
        let range = NSRange(value.startIndex..<value.endIndex, in: value)
        return pattern.firstMatch(in: value, range: range)?.range == range
    }

    private static func parseDate(_ value: String) -> Date? {
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = fractional.date(from: value) { return date }
        let standard = ISO8601DateFormatter()
        return standard.date(from: value)
    }
}

/// The only provider permissions requested by Cosign social sign-in are
/// identity claims used to establish a Cosign session.
enum NativeOAuthIdentityScopes {
    // Supabase Auth adds Google's default `email profile` scopes. Request only
    // OpenID here so its merged Google authorization request does not repeat
    // those identity scopes. Staging resolves this to `email profile openid`.
    // No additional Google API permissions are requested.
    static let google = "openid"
    static let apple = "email name"
}

enum NativeEmailAuthCallbackKind: Equatable, Sendable {
    case recovery
    case signupConfirmation

    var failureTitle: String {
        switch self {
        case .recovery: "Reset link unavailable"
        case .signupConfirmation: "Confirmation link unavailable"
        }
    }

    var failureMessage: String {
        switch self {
        case .recovery:
            "We couldn’t verify this link. It may have expired or already been used. Return to sign in and request a new reset link."
        case .signupConfirmation:
            "We couldn’t verify this link. It may have expired or already been used. Return to create an account and request a new confirmation email."
        }
    }

    var disabledTitle: String {
        switch self {
        case .recovery: "Password reset unavailable"
        case .signupConfirmation: "Account confirmation unavailable"
        }
    }

    var disabledMessage: String {
        switch self {
        case .recovery:
            "Password reset isn’t available in this version of Cosign. Return to sign in and contact support if you still need help."
        case .signupConfirmation:
            "Account confirmation isn’t available in this version of Cosign. Contact support for help continuing."
        }
    }
}

enum NativeEmailAuthCallbackDisposition: Equatable {
    case enabled(NativeEmailAuthCallbackKind)
    case disabled(NativeEmailAuthCallbackKind)

    static func resolve(
        _ kind: NativeEmailAuthCallbackKind,
        recoveryEnabled: Bool,
        signupEnabled: Bool
    ) -> Self {
        let enabled = switch kind {
        case .recovery: recoveryEnabled
        case .signupConfirmation: signupEnabled
        }
        return enabled ? .enabled(kind) : .disabled(kind)
    }
}

enum NativeEmailAuthCallbackPayloadDisposition: Equatable {
    case authorizationCode
    case providerError
    case invalid

    static func resolve(queryItems: [URLQueryItem]) -> Self {
        let errorKeys = Set(["error", "error_code", "error_description"])
        let hasError = queryItems.contains { item in
            errorKeys.contains(item.name)
                && !(item.value?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
        }
        if hasError { return .providerError }

        let codes = queryItems.filter { $0.name == "code" }
        guard codes.count == 1,
              !(codes[0].value?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true) else {
            return .invalid
        }
        return .authorizationCode
    }
}

enum NativeEmailAuthCallbackError: Error, Equatable {
    case providerRejected
    case verifierMissing
    case requestInProgress
}

enum NativeAuthCallbackFailureDisposition: Equatable {
    case signedOut
    case authenticated
    case retryAccountCheck

    static func resolve(localSessionAvailable: Bool, accountCheckSucceeded: Bool) -> Self {
        guard localSessionAvailable else { return .signedOut }
        return accountCheckSucceeded ? .authenticated : .retryAccountCheck
    }
}

enum NativeOAuthCallbackErrorDisposition: Equatable {
    case noError
    case providerUnavailable
    case rejected

    static func resolve(queryItems: [URLQueryItem]) -> Self {
        let errorKeys = Set(["error", "error_code", "error_description"])
        let errorValues = queryItems.compactMap { item -> String? in
            guard errorKeys.contains(item.name), let value = item.value else { return nil }
            let normalized = value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            return normalized.isEmpty ? nil : normalized
        }

        guard !errorValues.isEmpty else { return .noError }
        if errorValues.contains(where: {
            ["provider_disabled", "oauth_provider_not_supported"].contains($0)
        }) {
            return .providerUnavailable
        }
        return .rejected
    }
}

enum NativeOAuthCallbackPayloadDisposition: Equatable {
    case authorizationCode
    case providerError
    case invalid

    static func resolve(queryItems: [URLQueryItem]) -> Self {
        let codes = queryItems.filter { $0.name == "code" }
        let hasError = queryItems.contains { item in
            ["error", "error_code", "error_description"].contains(item.name)
                && !(item.value?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
        }

        if hasError { return codes.isEmpty ? .providerError : .invalid }
        guard codes.count == 1,
              !(codes[0].value?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true) else {
            return .invalid
        }
        return .authorizationCode
    }
}

/// Invalidates an in-flight restored-session check as soon as a magic-link
/// callback begins exchanging credentials. That callback is authoritative for
/// the account-entry state until a later callback supersedes it.
struct NativeAuthCallbackEpoch: Equatable {
    private(set) var value = 0

    mutating func beginCallback() {
        value &+= 1
    }

    func isCurrent(_ expected: Int) -> Bool {
        value == expected
    }

    func mayApplyAccountCheck(startedAt expected: Int, callbackInProgress: Bool) -> Bool {
        !callbackInProgress && isCurrent(expected)
    }
}

enum NativeAuthCallbackURL {
    static func make(bundleIdentifier: String?, path: String) -> URL? {
        guard let bundleIdentifier,
              bundleIdentifier.range(
                of: #"^[A-Za-z0-9-]+(?:\.[A-Za-z0-9-]+)+$"#,
                options: .regularExpression
              ) != nil,
              ["/recovery", "/signup-confirmation", "/oauth", "/brand-work-email-verification"].contains(path) else { return nil }

        var components = URLComponents()
        components.scheme = bundleIdentifier
        components.host = "auth"
        components.path = path
        return components.url
    }

    static func schemeIsRegistered(_ callbackURL: URL, registeredSchemes: [String]) -> Bool {
        guard let callbackScheme = callbackURL.scheme, !callbackScheme.isEmpty else { return false }
        return registeredSchemes.contains {
            $0.caseInsensitiveCompare(callbackScheme) == .orderedSame
        }
    }

    static func matchesAuthorizationCallback(
        _ incomingURL: URL,
        bundleIdentifier: String?,
        path: String
    ) -> Bool {
        guard let expectedURL = make(bundleIdentifier: bundleIdentifier, path: path),
              let expected = URLComponents(url: expectedURL, resolvingAgainstBaseURL: false),
              let incoming = URLComponents(url: incomingURL, resolvingAgainstBaseURL: false),
              incoming.scheme?.lowercased() == expected.scheme?.lowercased(),
              incoming.host?.caseInsensitiveCompare(expected.host ?? "") == .orderedSame,
              incoming.port == nil,
              incoming.path == expected.path,
              incoming.user == nil,
              incoming.password == nil,
              incoming.fragment == nil else { return false }

        let payload = NativeOAuthCallbackPayloadDisposition.resolve(
            queryItems: incoming.queryItems ?? []
        )
        return payload != .invalid
    }

    static func emailCallbackKind(
        for incomingURL: URL,
        bundleIdentifier: String?
    ) -> NativeEmailAuthCallbackKind? {
        guard let expectedURL = make(bundleIdentifier: bundleIdentifier, path: "/recovery"),
              let expected = URLComponents(url: expectedURL, resolvingAgainstBaseURL: false),
              let incoming = URLComponents(url: incomingURL, resolvingAgainstBaseURL: false),
              incoming.scheme?.caseInsensitiveCompare(expected.scheme ?? "") == .orderedSame,
              incoming.host?.caseInsensitiveCompare(expected.host ?? "") == .orderedSame,
              incoming.user == nil,
              incoming.password == nil,
              incoming.port == nil,
              incoming.fragment == nil else { return nil }

        let kind: NativeEmailAuthCallbackKind
        switch incoming.path {
        case "/recovery": kind = .recovery
        case "/signup-confirmation": kind = .signupConfirmation
        default: return nil
        }

        let payload = NativeEmailAuthCallbackPayloadDisposition.resolve(
            queryItems: incoming.queryItems ?? []
        )
        return payload == .invalid ? nil : kind
    }

    /// Extracts the one-time Brand verification credential only from Cosign's
    /// registered app scheme and exact callback path. The token stays in the
    /// URL fragment so it is not sent to a web server or referrer.
    static func brandWorkEmailVerificationToken(
        for incomingURL: URL,
        bundleIdentifier: String?
    ) -> String? {
        guard let bundleIdentifier,
              let expectedURL = make(
                bundleIdentifier: bundleIdentifier,
                path: "/brand-work-email-verification"
              ),
              let expected = URLComponents(url: expectedURL, resolvingAgainstBaseURL: false),
              let incoming = URLComponents(url: incomingURL, resolvingAgainstBaseURL: false),
              incoming.scheme?.caseInsensitiveCompare(expected.scheme ?? "") == .orderedSame,
              incoming.host?.caseInsensitiveCompare(expected.host ?? "") == .orderedSame,
              incoming.path == expected.path,
              incoming.user == nil,
              incoming.password == nil,
              incoming.port == nil,
              incoming.query == nil,
              let fragment = incoming.percentEncodedFragment,
              fragment.hasPrefix("token=") else {
            return nil
        }
        let token = String(fragment.dropFirst("token=".count))
        guard token.count == 43,
              token.utf8.allSatisfy({
                (65...90).contains($0) || (97...122).contains($0)
                    || (48...57).contains($0) || $0 == 95 || $0 == 45
              }) else { return nil }
        return token
    }

    static func emailCallbackPayloadDisposition(
        for incomingURL: URL,
        bundleIdentifier: String?
    ) -> NativeEmailAuthCallbackPayloadDisposition {
        guard emailCallbackKind(for: incomingURL, bundleIdentifier: bundleIdentifier) != nil,
              let components = URLComponents(url: incomingURL, resolvingAgainstBaseURL: false) else {
            return .invalid
        }
        return NativeEmailAuthCallbackPayloadDisposition.resolve(
            queryItems: components.queryItems ?? []
        )
    }
}

enum NativeWorkspaceLink: Equatable {
    case campaign(id: UUID, version: Int?)
    case support
    case supportCase(UUID)

    init?(url: URL) {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              components.scheme?.lowercased() == "https",
              components.host?.lowercased() == NativePublicProfileLink.host,
              components.port == nil, components.user == nil, components.password == nil,
              components.fragment == nil else { return nil }

        let path = components.percentEncodedPath
        let query = components.queryItems ?? []
        if path.hasPrefix("/campaigns/") {
            guard let id = Self.exactUUID(String(path.dropFirst("/campaigns/".count))) else { return nil }
            if components.query == nil {
                self = .campaign(id: id, version: nil)
            } else {
                guard query.count == 1, query[0].name == "version", let rawVersion = query[0].value,
                      let version = Int32(rawVersion), version > 0, String(version) == rawVersion else { return nil }
                self = .campaign(id: id, version: Int(version))
            }
        } else if path == "/support", components.query == nil {
            self = .support
        } else if path == "/app/support",
                  query.count == 1 || (query.count == 2 && query.contains(URLQueryItem(name: "mode", value: "contact"))),
                  let rawID = query.first(where: { $0.name == "ticket" })?.value,
                  let id = Self.exactUUID(rawID) {
            self = .supportCase(id)
        } else {
            return nil
        }
    }

    private static func exactUUID(_ raw: String) -> UUID? {
        guard raw.utf8.count == 36, let id = UUID(uuidString: raw),
              id.uuidString.lowercased() == raw.lowercased() else { return nil }
        return id
    }
}

struct NativeWorkspaceLinkRequest: Identifiable {
    let id = UUID()
    let link: NativeWorkspaceLink
    let expectedOwnerID: UUID?

    func mayResume(verifiedOwnerID: UUID?, activeOwnerID: UUID?) -> Bool {
        guard let verifiedOwnerID, activeOwnerID == verifiedOwnerID else { return false }
        return expectedOwnerID == nil || expectedOwnerID == verifiedOwnerID
    }
}

protocol NativeWorkspaceLinkDataPersistence {
    func loadData() -> Data?
    @discardableResult func replaceData(_ data: Data?) -> Bool
}

/// Stores only a canonical public destination and its optional account owner.
/// The pending destination is not a credential and has no time-based expiry.
enum NativeWorkspaceLinkStore {
    private static let keychainService = "com.join-cosign.ios.native-workspace-link"
    private static let recordKeys: Set<String> = ["url", "expected_owner_id"]

    static func load() -> NativeWorkspaceLinkRequest? {
        load(using: NativeWorkspaceLinkKeychainPersistence())
    }

    static func replace(_ request: NativeWorkspaceLinkRequest?) {
        replace(request, using: NativeWorkspaceLinkKeychainPersistence())
    }

    static func load(using persistence: NativeWorkspaceLinkDataPersistence) -> NativeWorkspaceLinkRequest? {
        guard let data = persistence.loadData() else { return nil }
        guard let request = decode(data) else {
            _ = persistence.replaceData(nil)
            return nil
        }
        return request
    }

    static func replace(
        _ request: NativeWorkspaceLinkRequest?,
        using persistence: NativeWorkspaceLinkDataPersistence
    ) {
        guard let request else {
            _ = persistence.replaceData(nil)
            return
        }
        guard let data = encode(request), persistence.replaceData(data) else {
            // If a replacement cannot be written, remove the prior destination
            // when storage is available so a stale private route is not restored.
            _ = persistence.replaceData(nil)
            return
        }
    }

    static func encode(_ request: NativeWorkspaceLinkRequest) -> Data? {
        guard let url = canonicalURL(for: request.link) else { return nil }
        let ownerValue: Any = request.expectedOwnerID.map { $0.uuidString.lowercased() as Any }
            ?? NSNull()
        return try? JSONSerialization.data(
            withJSONObject: [
                "url": url.absoluteString,
                "expected_owner_id": ownerValue,
            ],
            options: [.sortedKeys]
        )
    }

    static func decode(_ data: Data) -> NativeWorkspaceLinkRequest? {
        guard let object = try? JSONSerialization.jsonObject(with: data),
              let record = object as? [String: Any],
              Set(record.keys) == recordKeys,
              let rawURL = record["url"] as? String,
              let url = URL(string: rawURL),
              let link = NativeWorkspaceLink(url: url),
              canonicalURL(for: link)?.absoluteString == rawURL else { return nil }

        let ownerID: UUID?
        if record["expected_owner_id"] is NSNull {
            ownerID = nil
        } else {
            guard let rawOwnerID = record["expected_owner_id"] as? String,
                  let parsedOwnerID = UUID(uuidString: rawOwnerID),
                  parsedOwnerID.uuidString.lowercased() == rawOwnerID else { return nil }
            ownerID = parsedOwnerID
        }
        return NativeWorkspaceLinkRequest(link: link, expectedOwnerID: ownerID)
    }

    static func canonicalURL(for link: NativeWorkspaceLink) -> URL? {
        var components = URLComponents()
        components.scheme = "https"
        components.host = NativePublicProfileLink.host
        switch link {
        case let .campaign(id, version):
            components.path = "/campaigns/\(id.uuidString.lowercased())"
            if let version {
                guard version > 0, Int32(exactly: version) != nil else { return nil }
                components.queryItems = [URLQueryItem(name: "version", value: String(version))]
            }
        case .support:
            components.path = "/support"
        case let .supportCase(id):
            components.path = "/app/support"
            components.queryItems = [URLQueryItem(name: "ticket", value: id.uuidString.lowercased())]
        }
        return components.url
    }

    /// Uses a distinct Keychain account for each configured environment and
    /// backend host, because Staging and Production share the app bundle ID.
    static func keychainAccount(info: [String: Any]) -> String? {
        guard let environment = info["COSIGN_BACKEND_ENVIRONMENT"] as? String,
              ["development", "staging", "production"].contains(environment),
              let rawBackendURL = info["COSIGN_SUPABASE_URL"] as? String,
              let backendURL = URL(string: rawBackendURL),
              let scheme = backendURL.scheme?.lowercased(),
              let host = backendURL.host?.lowercased(),
              host.range(of: #"^[a-z0-9.-]+$"#, options: .regularExpression) != nil,
              backendURL.user == nil, backendURL.password == nil,
              backendURL.path.isEmpty || backendURL.path == "/",
              backendURL.query == nil, backendURL.fragment == nil else {
            return nil
        }
        let isLoopback = host == "localhost" || host == "127.0.0.1"
        if isLoopback {
            guard environment == "development", scheme == "http",
                  let port = backendURL.port else {
                return nil
            }
            return "pending-workspace-link.development.http-\(host)-\(port)"
        }
        guard scheme == "https",
              SupabaseBackendHostPolicy.environmentMatches(host: host, environment: environment) else {
            return nil
        }
        let normalizedPort = backendURL.port == 443 ? nil : backendURL.port
        let portScope = normalizedPort.map { "-\($0)" } ?? ""
        return "pending-workspace-link.\(environment).https-\(host)\(portScope)"
    }

    static var keychainServiceName: String { keychainService }
}

private struct NativeWorkspaceLinkKeychainPersistence: NativeWorkspaceLinkDataPersistence {
    private let account: String?

    init(info: [String: Any] = Bundle.main.infoDictionary ?? [:]) {
        account = NativeWorkspaceLinkStore.keychainAccount(info: info)
    }

    func loadData() -> Data? {
        guard var query = baseQuery else { return nil }
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess else { return nil }
        return result as? Data
    }

    @discardableResult
    func replaceData(_ data: Data?) -> Bool {
        guard let query = baseQuery else { return false }
        guard let data else {
            let status = SecItemDelete(query as CFDictionary)
            return status == errSecSuccess || status == errSecItemNotFound
        }

        let update: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
        ]
        let updateStatus = SecItemUpdate(query as CFDictionary, update as CFDictionary)
        if updateStatus == errSecSuccess { return true }
        guard updateStatus == errSecItemNotFound else {
            _ = SecItemDelete(query as CFDictionary)
            return false
        }

        var attributes = query
        attributes[kSecValueData as String] = data
        attributes[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let addStatus = SecItemAdd(attributes as CFDictionary, nil)
        if addStatus == errSecSuccess { return true }
        if addStatus == errSecDuplicateItem,
           SecItemUpdate(query as CFDictionary, update as CFDictionary) == errSecSuccess {
            return true
        }
        _ = SecItemDelete(query as CFDictionary)
        return false
    }

    private var baseQuery: [String: Any]? {
        guard let account else { return nil }
        return [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: NativeWorkspaceLinkStore.keychainServiceName,
            kSecAttrAccount as String: account,
            kSecAttrSynchronizable as String: kCFBooleanFalse as Any,
        ]
    }
}

enum NativePublicProfileLink {
    static let host = "join-cosign.com"
    static let pathPrefix = "/profiles/"

    static func handle(from url: URL) -> String? {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              components.scheme?.caseInsensitiveCompare("https") == .orderedSame,
              components.host?.caseInsensitiveCompare(host) == .orderedSame,
              components.port == nil,
              components.user == nil,
              components.password == nil,
              components.query == nil,
              components.fragment == nil,
              components.percentEncodedPath.hasPrefix(pathPrefix) else {
            return nil
        }

        let encodedHandle = String(components.percentEncodedPath.dropFirst(pathPrefix.count))
        guard !encodedHandle.isEmpty,
              !encodedHandle.contains("/"),
              let handle = encodedHandle.removingPercentEncoding,
              isValidHandle(handle) else {
            return nil
        }
        return handle
    }

    static func url(for handle: String) -> URL? {
        guard isValidHandle(handle) else { return nil }
        var allowedCharacters = CharacterSet.urlPathAllowed
        allowedCharacters.remove(charactersIn: "/?#%")
        guard let encodedHandle = handle.addingPercentEncoding(withAllowedCharacters: allowedCharacters) else {
            return nil
        }
        var components = URLComponents()
        components.scheme = "https"
        components.host = host
        components.percentEncodedPath = pathPrefix + encodedHandle
        return components.url
    }

    static func isValidHandle(_ value: String) -> Bool {
        guard !value.isEmpty,
              value.count <= 80,
              value == value.trimmingCharacters(in: .whitespacesAndNewlines),
              value != ".",
              value != "..",
              !value.contains("/"),
              !value.contains("\\") else {
            return false
        }
        return !value.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains)
    }
}

/// Captures a referral code from the exact public signup URL the iOS referral
/// dashboard shares. The value is short-lived client context only; the server
/// still validates the code, account age, launch gate, and one-time attribution.
enum NativeReferralSignupIntent {
    static let host = "join-cosign.com"
    static let defaultsKey = "cosign.pending-referral-signup.v1"
    static let lifetime: TimeInterval = 7 * 24 * 60 * 60

    static func code(from url: URL) -> String? {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              components.scheme?.caseInsensitiveCompare("https") == .orderedSame,
              components.host?.caseInsensitiveCompare(host) == .orderedSame,
              components.port == nil,
              components.user == nil,
              components.password == nil,
              components.path == "/auth",
              components.fragment == nil,
              let queryItems = components.queryItems,
              queryItems.count == 2 else {
            return nil
        }

        let modes = queryItems.filter { $0.name == "mode" }
        let codes = queryItems.filter { $0.name == "ref" }
        guard modes.count == 1,
              modes[0].value == "signup",
              codes.count == 1,
              let rawCode = codes[0].value?.trimmingCharacters(in: .whitespacesAndNewlines)
                .uppercased(),
              rawCode.range(of: #"^[A-Z0-9]{10}$"#, options: .regularExpression) != nil else {
            return nil
        }
        return rawCode
    }

    static func storedValue(for code: String, now: Date = .now) -> String? {
        guard let normalized = normalizedCode(code) else { return nil }
        return "\(normalized)|\(now.timeIntervalSince1970)"
    }

    static func normalizedCode(_ value: String?) -> String? {
        guard let value else { return nil }
        let normalized = value.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        return normalized.range(of: #"^[A-Z0-9]{10}$"#, options: .regularExpression) == nil
            ? nil : normalized
    }

    static func pendingCode(from storedValue: String, now: Date = .now) -> String? {
        let parts = storedValue.split(separator: "|", omittingEmptySubsequences: false)
        guard parts.count == 2,
              let capturedAt = TimeInterval(String(parts[1])),
              capturedAt.isFinite,
              String(parts[0]).range(
                of: #"^[A-Z0-9]{10}$"#, options: .regularExpression
              ) != nil else {
            return nil
        }
        let age = now.timeIntervalSince1970 - capturedAt
        guard age >= 0, age <= lifetime else { return nil }
        return String(parts[0])
    }
}
