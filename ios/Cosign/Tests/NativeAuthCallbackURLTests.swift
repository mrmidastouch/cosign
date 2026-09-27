import Foundation

@main
enum NativeAuthCallbackURLTests {
    static func main() {
        let bundleID = "com.example.cosign"
        precondition(
            NativeAuthCallbackURL.make(bundleIdentifier: bundleID, path: "/recovery")?.absoluteString
                == "com.example.cosign://auth/recovery"
        )
        precondition(
            NativeAuthCallbackURL.make(bundleIdentifier: bundleID, path: "/signup-confirmation")?.absoluteString
                == "com.example.cosign://auth/signup-confirmation"
        )
        precondition(
            NativeAuthCallbackURL.make(bundleIdentifier: bundleID, path: "/oauth")?.absoluteString
                == "com.example.cosign://auth/oauth"
        )
        precondition(NativeAuthCallbackURL.make(bundleIdentifier: bundleID, path: "/unknown") == nil)
        precondition(NativeAuthCallbackURL.make(bundleIdentifier: "invalid", path: "/recovery") == nil)
        precondition(NativeEmailAuthCallbackKind.recovery.failureTitle == "Reset link unavailable")
        precondition(NativeEmailAuthCallbackKind.recovery.failureMessage.contains("request a new reset link"))
        precondition(NativeEmailAuthCallbackKind.signupConfirmation.failureTitle == "Confirmation link unavailable")
        precondition(NativeEmailAuthCallbackKind.signupConfirmation.failureMessage.contains("request a new confirmation email"))
        precondition(NativeAuthCallbackURL.matchesAuthorizationCallback(
            URL(string: "com.example.cosign://auth/oauth?code=one-time-code")!,
            bundleIdentifier: bundleID,
            path: "/oauth"
        ))
        precondition(!NativeAuthCallbackURL.matchesAuthorizationCallback(
            URL(string: "com.example.cosign://evil/oauth?code=one-time-code")!,
            bundleIdentifier: bundleID,
            path: "/oauth"
        ))
        precondition(!NativeAuthCallbackURL.matchesAuthorizationCallback(
            URL(string: "https://cosign.example/auth/oauth?code=one-time-code")!,
            bundleIdentifier: bundleID,
            path: "/oauth"
        ))
        precondition(!NativeAuthCallbackURL.matchesAuthorizationCallback(
            URL(string: "com.example.cosign://auth/oauth")!,
            bundleIdentifier: bundleID,
            path: "/oauth"
        ))
        print("Native Auth callback URL tests passed.")
    }
}
