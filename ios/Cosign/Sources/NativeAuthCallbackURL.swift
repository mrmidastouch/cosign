import Foundation

enum NativeEmailAuthCallbackKind: Equatable {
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
}

enum NativeAuthCallbackURL {
    static func make(bundleIdentifier: String?, path: String) -> URL? {
        guard let bundleIdentifier,
              bundleIdentifier.range(
                of: #"^[A-Za-z0-9-]+(?:\.[A-Za-z0-9-]+)+$"#,
                options: .regularExpression
              ) != nil,
              ["/recovery", "/signup-confirmation", "/oauth"].contains(path) else { return nil }

        var components = URLComponents()
        components.scheme = bundleIdentifier
        components.host = "auth"
        components.path = path
        return components.url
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
              incoming.host == expected.host,
              incoming.path == expected.path,
              incoming.user == nil,
              incoming.password == nil,
              incoming.fragment == nil else { return false }

        let queryItems = incoming.queryItems ?? []
        return queryItems.contains(where: { $0.name == "code" && !($0.value ?? "").isEmpty })
            || queryItems.contains(where: {
                ["error", "error_code", "error_description"].contains($0.name)
            })
    }
}
