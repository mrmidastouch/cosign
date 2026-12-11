import Foundation

@main
enum NativeAuthCallbackURLTests {
    static func main() throws {
        precondition(
            NativeOAuthIdentityScopes.google == "openid",
            "Google sign-in should request only OpenID beyond Supabase's default email and profile scopes."
        )
        testSupabaseBackendHostPolicy()
        testPublicContentReportingAvailability()
        testYouTubeConnectionPolicy()
        testInstagramConnectionPolicy()
        try testInstagramSavedSetup()
        let bundleID = "com.join-cosign.ios"
        let referralSignupURL = URL(
            string: "https://join-cosign.com/auth?mode=signup&ref=ab12cd34ef"
        )!
        precondition(
            NativeReferralSignupIntent.code(from: referralSignupURL) == "AB12CD34EF",
            "A valid public referral signup link should normalize its code."
        )
        for invalidReferralURL in [
            "http://join-cosign.com/auth?mode=signup&ref=AB12CD34EF",
            "https://join-cosign.com:443/auth?mode=signup&ref=AB12CD34EF",
            "https://join-cosign.com.evil.example/auth?mode=signup&ref=AB12CD34EF",
            "https://join-cosign.com/auth/recovery?mode=signup&ref=AB12CD34EF",
            "https://join-cosign.com/auth?mode=signin&ref=AB12CD34EF",
            "https://join-cosign.com/auth?mode=signup&ref=AB12CD34EF&extra=1",
            "https://join-cosign.com/auth?mode=signup&ref=short",
            "https://join-cosign.com/auth?mode=signup&mode=signup&ref=AB12CD34EF",
            "https://join-cosign.com/auth?mode=signup&ref=AB12CD34EF#fragment",
            "https://user@join-cosign.com/auth?mode=signup&ref=AB12CD34EF"
        ] {
            precondition(
                NativeReferralSignupIntent.code(from: URL(string: invalidReferralURL)!) == nil,
                "Referral attribution must reject malformed or unexpected signup URLs: \(invalidReferralURL)"
            )
        }
        let referralNow = Date(timeIntervalSince1970: 1_800_000_000)
        let storedReferral = NativeReferralSignupIntent.storedValue(
            for: " ab12cd34ef ", now: referralNow
        )!
        precondition(
            NativeReferralSignupIntent.pendingCode(from: storedReferral, now: referralNow) == "AB12CD34EF"
        )
        precondition(
            NativeReferralSignupIntent.pendingCode(
                from: storedReferral,
                now: referralNow.addingTimeInterval(NativeReferralSignupIntent.lifetime)
            ) == "AB12CD34EF",
            "A referral signup intent remains valid at its expiry boundary."
        )
        precondition(
            NativeReferralSignupIntent.pendingCode(
                from: storedReferral,
                now: referralNow.addingTimeInterval(NativeReferralSignupIntent.lifetime + 1)
            ) == nil,
            "An expired referral signup intent must not be attributed."
        )
        precondition(
            NativeReferralSignupIntent.pendingCode(
                from: storedReferral,
                now: referralNow.addingTimeInterval(-1)
            ) == nil,
            "A referral signup intent captured in the future must be rejected."
        )
        precondition(NativeReferralSignupIntent.storedValue(for: "short", now: referralNow) == nil)
        precondition(
            NativeAuthCallbackURL.make(bundleIdentifier: bundleID, path: "/recovery")?.absoluteString
                == "com.join-cosign.ios://auth/recovery"
        )
        precondition(
            NativeAuthCallbackURL.make(bundleIdentifier: bundleID, path: "/signup-confirmation")?.absoluteString
                == "com.join-cosign.ios://auth/signup-confirmation"
        )
        precondition(
            NativeAuthCallbackURL.make(bundleIdentifier: bundleID, path: "/oauth")?.absoluteString
                == "com.join-cosign.ios://auth/oauth"
        )
        precondition(
            NativeAuthCallbackURL.make(bundleIdentifier: bundleID, path: "/brand-work-email-verification")?.absoluteString
                == "com.join-cosign.ios://auth/brand-work-email-verification"
        )
        let oauthCallback = URL(string: "com.join-cosign.ios://auth/oauth")!
        precondition(NativeAuthCallbackURL.schemeIsRegistered(
            oauthCallback, registeredSchemes: ["com.join-cosign.ios"]
        ))
        precondition(NativeAuthCallbackURL.schemeIsRegistered(
            oauthCallback, registeredSchemes: ["COM.JOIN-COSIGN.IOS"]
        ))
        precondition(!NativeAuthCallbackURL.schemeIsRegistered(
            oauthCallback, registeredSchemes: ["com.other.cosign"]
        ))
        precondition(NativeAuthCallbackURL.make(bundleIdentifier: bundleID, path: "/unknown") == nil)
        precondition(NativeAuthCallbackURL.make(bundleIdentifier: "invalid", path: "/recovery") == nil)
        precondition(NativeEmailAuthCallbackKind.recovery.failureTitle == "Reset link unavailable")
        precondition(NativeEmailAuthCallbackKind.recovery.failureMessage.contains("request a new reset link"))
        precondition(NativeEmailAuthCallbackKind.signupConfirmation.failureTitle == "Confirmation link unavailable")
        precondition(NativeEmailAuthCallbackKind.signupConfirmation.failureMessage.contains("request a new confirmation email"))
        precondition(NativeEmailAuthCallbackKind.recovery.disabledTitle == "Password reset unavailable")
        precondition(NativeEmailAuthCallbackKind.signupConfirmation.disabledMessage.contains("Contact support"))
        precondition(NativeEmailAuthCallbackDisposition.resolve(
            .recovery,
            recoveryEnabled: false,
            signupEnabled: false
        ) == .disabled(.recovery))
        precondition(NativeEmailAuthCallbackDisposition.resolve(
            .recovery,
            recoveryEnabled: true,
            signupEnabled: false
        ) == .enabled(.recovery))
        precondition(NativeEmailAuthCallbackDisposition.resolve(
            .signupConfirmation,
            recoveryEnabled: false,
            signupEnabled: false
        ) == .disabled(.signupConfirmation))
        precondition(NativeEmailAuthCallbackDisposition.resolve(
            .signupConfirmation,
            recoveryEnabled: false,
            signupEnabled: true
        ) == .enabled(.signupConfirmation))
        precondition(NativeAuthCallbackFailureDisposition.resolve(
            localSessionAvailable: false,
            accountCheckSucceeded: false
        ) == .signedOut)
        precondition(NativeAuthCallbackFailureDisposition.resolve(
            localSessionAvailable: true,
            accountCheckSucceeded: true
        ) == .authenticated,
        "A failed or expired link must not discard a separately validated existing session.")
        precondition(NativeAuthCallbackFailureDisposition.resolve(
            localSessionAvailable: true,
            accountCheckSucceeded: false
        ) == .retryAccountCheck,
        "An existing session whose validity could not be checked must stay recoverable.")
        var callbackEpoch = NativeAuthCallbackEpoch()
        let restoredSessionCheck = callbackEpoch.value
        precondition(callbackEpoch.mayApplyAccountCheck(
            startedAt: restoredSessionCheck,
            callbackInProgress: false
        ))
        callbackEpoch.beginCallback()
        let confirmationCallback = callbackEpoch.value
        precondition(!callbackEpoch.mayApplyAccountCheck(
            startedAt: restoredSessionCheck,
            callbackInProgress: true
        ), "A stale restored-session check must not overwrite a confirmation callback.")
        precondition(callbackEpoch.isCurrent(confirmationCallback))
        callbackEpoch.beginCallback()
        precondition(!callbackEpoch.isCurrent(confirmationCallback),
                     "A newer callback supersedes an older callback exchange.")
        precondition(NativeAuthCallbackURL.emailCallbackKind(
            for: URL(string: "com.join-cosign.ios://auth/recovery?code=one-time-code")!,
            bundleIdentifier: bundleID
        ) == .recovery)
        precondition(NativeAuthCallbackURL.emailCallbackKind(
            for: URL(string: "com.join-cosign.ios://auth/signup-confirmation?code=one-time-code")!,
            bundleIdentifier: bundleID
        ) == .signupConfirmation)
        let tiktokUniversalCallback = URL(
            string: "https://join-cosign.com/auth/tiktok/callback?code=tiktok-code&state=tiktok-state"
        )!
        precondition(NativeAuthCallbackURL.emailCallbackKind(
            for: tiktokUniversalCallback,
            bundleIdentifier: bundleID
        ) == nil, "TikTok universal links must not enter the email-auth callback handler.")
        precondition(NativeAuthCallbackURL.emailCallbackPayloadDisposition(
            for: tiktokUniversalCallback,
            bundleIdentifier: bundleID
        ) == .invalid, "TikTok authorization codes are not Cosign email-auth credentials.")
        precondition(!NativeAuthCallbackURL.matchesAuthorizationCallback(
            tiktokUniversalCallback,
            bundleIdentifier: bundleID,
            path: "/oauth"
        ), "TikTok responses must not be accepted as Apple/Google sign-in callbacks.")
        precondition(NativeAuthCallbackURL.emailCallbackKind(
            for: URL(string: "com.join-cosign.ios://auth/recovery?error=access_denied")!,
            bundleIdentifier: bundleID
        ) == .recovery)
        precondition(NativeAuthCallbackURL.emailCallbackPayloadDisposition(
            for: URL(string: "com.join-cosign.ios://auth/recovery?code=one-time-code")!,
            bundleIdentifier: bundleID
        ) == .authorizationCode,
        "A single non-empty code is the only email callback payload exchanged for a session.")
        precondition(NativeAuthCallbackURL.emailCallbackPayloadDisposition(
            for: URL(string: "com.join-cosign.ios://auth/recovery?error=access_denied&error_description=expired")!,
            bundleIdentifier: bundleID
        ) == .providerError,
        "Provider error callbacks must be routed to recovery feedback without exchanging a code.")
        precondition(NativeAuthCallbackURL.emailCallbackPayloadDisposition(
            for: URL(string: "com.join-cosign.ios://auth/recovery?code=one-time-code&error=access_denied")!,
            bundleIdentifier: bundleID
        ) == .providerError,
        "A mixed code/error callback must fail closed instead of exchanging the code.")
        precondition(NativeAuthCallbackURL.emailCallbackKind(
            for: URL(string: "com.join-cosign.ios://auth/recovery?code=first&code=second")!,
            bundleIdentifier: bundleID
        ) == nil,
        "Ambiguous duplicate one-time codes must not enter the auth callback handler.")
        precondition(NativeAuthCallbackURL.emailCallbackPayloadDisposition(
            for: URL(string: "com.join-cosign.ios://auth/recovery?code=%20%20")!,
            bundleIdentifier: bundleID
        ) == .invalid,
        "Whitespace-only codes must not be treated as credentials.")
        precondition(NativeAuthCallbackURL.emailCallbackKind(
            for: URL(string: "com.join-cosign.ios://auth/recovery?code=")!,
            bundleIdentifier: bundleID
        ) == nil)
        precondition(NativeAuthCallbackURL.emailCallbackKind(
            for: URL(string: "com.join-cosign.ios://auth/recovery?error=")!,
            bundleIdentifier: bundleID
        ) == nil)
        let workEmailToken = String(repeating: "A", count: 43)
        let workEmailCallback = URL(
            string: "com.join-cosign.ios://auth/brand-work-email-verification#token=\(workEmailToken)"
        )!
        precondition(
            NativeAuthCallbackURL.brandWorkEmailVerificationToken(
                for: workEmailCallback,
                bundleIdentifier: bundleID
            ) == workEmailToken,
            "A one-time Brand verification token should be accepted only from the native callback URL."
        )
        for invalidWorkEmailCallback in [
            "com.join-cosign.ios://auth/brand-work-email-verification?token=\(workEmailToken)",
            "com.join-cosign.ios://auth:443/brand-work-email-verification#token=\(workEmailToken)",
            "com.other.cosign://auth/brand-work-email-verification#token=\(workEmailToken)",
            "com.join-cosign.ios://attacker/brand-work-email-verification#token=\(workEmailToken)",
            "com.join-cosign.ios://auth/recovery#token=\(workEmailToken)",
            "com.join-cosign.ios://auth/brand-work-email-verification#token=\(workEmailToken)&extra=value",
            "com.join-cosign.ios://auth/brand-work-email-verification#token=short"
        ] {
            precondition(
                NativeAuthCallbackURL.brandWorkEmailVerificationToken(
                    for: URL(string: invalidWorkEmailCallback)!,
                    bundleIdentifier: bundleID
                ) == nil,
                "Malformed or foreign Brand verification callbacks must be ignored."
            )
        }
        precondition(NativeAuthCallbackURL.emailCallbackKind(
            for: URL(string: "com.join-cosign.ios://auth:443/recovery?code=one-time-code")!,
            bundleIdentifier: bundleID
        ) == nil)
        precondition(NativeAuthCallbackURL.emailCallbackKind(
            for: URL(string: "com.join-cosign.ios://auth/recovery?code=one-time-code#fragment")!,
            bundleIdentifier: bundleID
        ) == nil)
        precondition(NativeAuthCallbackURL.emailCallbackKind(
            for: URL(string: "com.join-cosign.ios://auth/recovery?code=one-time-code")!,
            bundleIdentifier: "com.attacker.cosign"
        ) == nil)
        precondition(NativeAuthCallbackURL.matchesAuthorizationCallback(
            URL(string: "com.join-cosign.ios://auth/oauth?code=one-time-code")!,
            bundleIdentifier: bundleID,
            path: "/oauth"
        ))
        precondition(NativeOAuthCallbackPayloadDisposition.resolve(queryItems: [
            URLQueryItem(name: "code", value: "one-time-code")
        ]) == .authorizationCode)
        precondition(NativeOAuthCallbackPayloadDisposition.resolve(queryItems: [
            URLQueryItem(name: "code", value: "first"),
            URLQueryItem(name: "code", value: "second")
        ]) == .invalid,
        "Ambiguous Google OAuth codes must not be handed to the SDK for exchange.")
        precondition(NativeOAuthCallbackPayloadDisposition.resolve(queryItems: [
            URLQueryItem(name: "code", value: "  ")
        ]) == .invalid,
        "Whitespace-only Google OAuth codes must not be treated as credentials.")
        precondition(NativeOAuthCallbackPayloadDisposition.resolve(queryItems: [
            URLQueryItem(name: "code", value: "one-time-code"),
            URLQueryItem(name: "error", value: "access_denied")
        ]) == .invalid,
        "Mixed Google OAuth success and error payloads must be rejected.")
        precondition(NativeOAuthCallbackPayloadDisposition.resolve(queryItems: [
            URLQueryItem(name: "error", value: "access_denied")
        ]) == .providerError)
        precondition(!NativeAuthCallbackURL.matchesAuthorizationCallback(
            URL(string: "com.join-cosign.ios://auth/oauth?code=first&code=second")!,
            bundleIdentifier: bundleID,
            path: "/oauth"
        ), "The OAuth URL matcher must reject duplicate codes before SDK exchange.")
        precondition(!NativeAuthCallbackURL.matchesAuthorizationCallback(
            URL(string: "com.join-cosign.ios://auth/oauth?code=%20%20")!,
            bundleIdentifier: bundleID,
            path: "/oauth"
        ), "The OAuth URL matcher must reject whitespace-only codes before SDK exchange.")
        precondition(!NativeAuthCallbackURL.matchesAuthorizationCallback(
            URL(string: "com.join-cosign.ios://auth/oauth?code=one-time-code&error=access_denied")!,
            bundleIdentifier: bundleID,
            path: "/oauth"
        ), "The OAuth URL matcher must reject mixed code/error payloads before SDK exchange.")
        precondition(NativeOAuthCallbackErrorDisposition.resolve(queryItems: [
            URLQueryItem(name: "error_code", value: " Provider_Disabled ")
        ]) == .providerUnavailable,
        "Known provider configuration errors should produce an actionable unavailable message.")
        precondition(NativeOAuthCallbackErrorDisposition.resolve(queryItems: [
            URLQueryItem(name: "error", value: "access_denied"),
            URLQueryItem(name: "error_description", value: "User cancelled")
        ]) == .rejected,
        "Provider rejection/cancellation callbacks should not be treated as successful sign-in.")
        precondition(NativeOAuthCallbackErrorDisposition.resolve(queryItems: [
            URLQueryItem(name: "error_code", value: "  ")
        ]) == .noError,
        "Empty error query parameters must not be mistaken for an OAuth callback failure.")
        precondition(NativeTikTokConnectionPolicy.linkingEnabled(
            info: ["COSIGN_TIKTOK_CONNECTION_ENABLED": "YES", "TikTokClientKey": "client-key-123"],
            bundleIdentifier: "com.join-cosign.ios"
        ), "A fully provisioned app may expose its official TikTok connection action.")
        precondition(!NativeTikTokConnectionPolicy.linkingEnabled(
            info: ["COSIGN_TIKTOK_CONNECTION_ENABLED": "NO", "TikTokClientKey": "client-key-123"],
            bundleIdentifier: "com.join-cosign.ios"
        ), "TikTok stays unavailable until the app/provider setup gate is enabled.")
        precondition(!NativeTikTokConnectionPolicy.linkingEnabled(
            info: ["COSIGN_TIKTOK_CONNECTION_ENABLED": "YES", "TikTokClientKey": "UNCONFIGURED-CLIENT-KEY"],
            bundleIdentifier: "com.join-cosign.ios"
        ))
        precondition(!NativeTikTokConnectionPolicy.linkingEnabled(
            info: ["COSIGN_TIKTOK_CONNECTION_ENABLED": "YES", "TikTokClientKey": "client-key-123"],
            bundleIdentifier: "com.example.cosign"
        ), "Example bundle identifiers must not activate provider authentication.")
        let tiktokBasicLinkInfo: [String: Any] = [
            "COSIGN_TIKTOK_CONNECTION_ENABLED": "YES",
            "TikTokClientKey": "client-key-123"
        ]
        precondition(!NativeTikTokConnectionPolicy.performanceLinkingEnabled(
            info: tiktokBasicLinkInfo, bundleIdentifier: "com.join-cosign.ios"
        ), "TikTok performance access must stay off unless the separate video.list gate is enabled.")
        precondition(NativeTikTokConnectionPolicy.performanceLinkingEnabled(
            info: tiktokBasicLinkInfo.merging(
                ["COSIGN_TIKTOK_VIDEO_LIST_ENABLED": "YES"], uniquingKeysWith: { _, new in new }
            ),
            bundleIdentifier: "com.join-cosign.ios"
        ), "An approved Staging build may expose read-only TikTok video access behind its own flag.")
        precondition(!NativeTikTokConnectionPolicy.performanceLinkingEnabled(
            info: [
                "COSIGN_TIKTOK_CONNECTION_ENABLED": "NO",
                "COSIGN_TIKTOK_VIDEO_LIST_ENABLED": "YES",
                "TikTokClientKey": "client-key-123"
            ],
            bundleIdentifier: "com.join-cosign.ios"
        ), "video.list cannot bypass the master provider connection gate.")

        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let expiryFormatter = ISO8601DateFormatter()
        expiryFormatter.formatOptions = [.withInternetDateTime]
        let attempt = NativeTikTokConnectionPolicy.validatedAttempt(
            ok: true,
            state: "state_abcdefghijklmnopqrstuvwxABC1234567890",
            expiresAt: expiryFormatter.string(from: now.addingTimeInterval(600)),
            clientKey: "client-key-123",
            configuredClientKey: "client-key-123",
            redirectURI: NativeTikTokConnectionPolicy.iosRedirectURI,
            scopes: ["user.info.basic"],
            now: now
        )
        precondition(attempt != nil, "A valid server-created TikTok attempt should be accepted.")
        precondition(NativeTikTokConnectionPolicy.validatedAttempt(
            ok: true,
            state: "state_abcdefghijklmnopqrstuvwxABC1234567890",
            expiresAt: expiryFormatter.string(from: now.addingTimeInterval(600)),
            clientKey: "unexpected-client-key",
            configuredClientKey: "client-key-123",
            redirectURI: NativeTikTokConnectionPolicy.iosRedirectURI,
            scopes: ["user.info.basic"],
            now: now
        ) == nil, "A server key mismatch must not launch provider authorization.")
        precondition(NativeTikTokConnectionPolicy.validatedAttempt(
            ok: true,
            state: "state_abcdefghijklmnopqrstuvwxABC1234567890",
            expiresAt: expiryFormatter.string(from: now.addingTimeInterval(600)),
            clientKey: "client-key-123",
            configuredClientKey: "client-key-123",
            redirectURI: "http://join-cosign.com/auth/tiktok/callback",
            scopes: ["user.info.basic"],
            now: now
        ) == nil, "Only a valid HTTPS Universal Link can be used as a redirect.")
        precondition(NativeTikTokConnectionPolicy.validatedAttempt(
            ok: true,
            state: "state_abcdefghijklmnopqrstuvwxABC1234567890",
            expiresAt: expiryFormatter.string(from: now.addingTimeInterval(600)),
            clientKey: "client-key-123",
            configuredClientKey: "client-key-123",
            redirectURI: NativeTikTokConnectionPolicy.iosRedirectURI,
            scopes: ["user.info.basic", "user.info.profile"],
            now: now
        ) == nil, "TikTok must not receive unapproved profile scopes.")
        precondition(NativeTikTokConnectionPolicy.authorizationDisposition(
            errorCode: 0,
            expectedState: "state_abcdefghijklmnopqrstuvwxABC1234567890",
            actualState: "state_abcdefghijklmnopqrstuvwxABC1234567890",
            expectedRequestID: "request-123",
            actualRequestID: "request-123",
            code: "one-time-code",
            codeVerifier: "a-code-verifier"
        ) == .authorized(code: "one-time-code", codeVerifier: "a-code-verifier"))
        precondition(NativeTikTokConnectionPolicy.authorizationDisposition(
            errorCode: -2,
            expectedState: "state_abcdefghijklmnopqrstuvwxABC1234567890",
            actualState: nil,
            expectedRequestID: "request-123",
            actualRequestID: nil,
            code: nil,
            codeVerifier: nil
        ) == .cancelled, "The SDK's local cancellation response must expire the attempt.")
        precondition(NativeTikTokConnectionPolicy.authorizationDisposition(
            errorCode: 0,
            expectedState: "state_abcdefghijklmnopqrstuvwxABC1234567890",
            actualState: "different-state-abcdefghijklmnop",
            expectedRequestID: "request-123",
            actualRequestID: "request-123",
            code: "one-time-code",
            codeVerifier: "a-code-verifier"
        ) == .invalid, "Mismatched state must not reach the token exchange.")
        precondition(NativeTikTokConnectionPolicy.authorizationDisposition(
            errorCode: -3,
            expectedState: "state_abcdefghijklmnopqrstuvwxABC1234567890",
            actualState: nil,
            expectedRequestID: "request-123",
            actualRequestID: nil,
            code: nil,
            codeVerifier: nil
        ) == .rejected)
        precondition(NativeTikTokConnectionPolicy.isVerifiedTikTokConnection(
            platform: "tiktok",
            state: "connected",
            ownershipVerifiedAt: "2026-10-23T18:00:00Z"
        ), "A successful flow needs a server-verified connection receipt.")
        let verificationNow = ISO8601DateFormatter().date(from: "2026-10-24T10:00:00Z")!
        precondition(NativeTikTokConnectionPolicy.isVerifiedTimestamp(
            "2026-10-24T10:00:00Z", now: verificationNow
        ), "A provider verification timestamp at the current time is valid.")
        precondition(!NativeTikTokConnectionPolicy.isVerifiedTimestamp(
            "2026-10-24T10:00:01Z", now: verificationNow
        ), "A provider verification timestamp in the future is invalid.")
        precondition(!NativeTikTokConnectionPolicy.isVerifiedTikTokConnection(
            platform: "tiktok",
            state: "connected",
            ownershipVerifiedAt: "2999-10-17T10:15:30Z"
        ), "A future timestamp cannot produce a successful connection result.")
        precondition(!NativeTikTokConnectionPolicy.isVerifiedTikTokConnection(
            platform: "instagram",
            state: "connected",
            ownershipVerifiedAt: "2026-10-23T18:00:00Z"
        ))
        precondition(!NativeTikTokConnectionPolicy.isVerifiedTikTokConnection(
            platform: "tiktok",
            state: "authorization_pending",
            ownershipVerifiedAt: nil
        ), "Pending or unverified records must not be reported as connected.")
        precondition(NativeTikTokConnectionPolicy.displayIdentity(
            handle: "@creator",
            providerDisplayName: "Creator Name"
        ) == "@creator")
        precondition(NativeTikTokConnectionPolicy.displayIdentity(
            handle: "  ",
            providerDisplayName: "Creator Name"
        ) == "Display name · Creator Name", "A provider display name must not be shown as an @handle.")
        precondition(NativeTikTokConnectionPolicy.displayIdentity(
            handle: nil,
            providerDisplayName: "  "
        ) == nil)
        precondition(!NativeAuthCallbackURL.matchesAuthorizationCallback(
            URL(string: "com.join-cosign.ios://auth/oauth?error=")!,
            bundleIdentifier: bundleID,
            path: "/oauth"
        ), "Empty OAuth error query values are not valid callbacks.")
        precondition(NativeAuthCallbackURL.matchesAuthorizationCallback(
            URL(string: "com.join-cosign.ios://auth/oauth?error_code=provider_disabled")!,
            bundleIdentifier: bundleID,
            path: "/oauth"
        ))
        precondition(NativeAuthCallbackURL.matchesAuthorizationCallback(
            URL(string: "COM.JOIN-COSIGN.IOS://AUTH/oauth?code=one-time-code")!,
            bundleIdentifier: bundleID,
            path: "/oauth"
        ), "Custom URL schemes and hosts are case-insensitive during callback matching.")
        precondition(!NativeAuthCallbackURL.matchesAuthorizationCallback(
            URL(string: "com.join-cosign.ios://auth:443/oauth?code=one-time-code")!,
            bundleIdentifier: bundleID,
            path: "/oauth"
        ), "A custom-scheme callback with an unexpected port is not the registered redirect URI.")
        precondition(!NativeAuthCallbackURL.matchesAuthorizationCallback(
            URL(string: "com.join-cosign.ios://evil/oauth?code=one-time-code")!,
            bundleIdentifier: bundleID,
            path: "/oauth"
        ))
        precondition(!NativeAuthCallbackURL.matchesAuthorizationCallback(
            URL(string: "https://cosign.example/auth/oauth?code=one-time-code")!,
            bundleIdentifier: bundleID,
            path: "/oauth"
        ))
        precondition(!NativeAuthCallbackURL.matchesAuthorizationCallback(
            URL(string: "com.join-cosign.ios://auth/oauth")!,
            bundleIdentifier: bundleID,
            path: "/oauth"
        ))
        print("Native Auth callback URL tests passed.")
    }

    private static func testPublicContentReportingAvailability() {
        var info: [String: Any] = [
            "COSIGN_BACKEND_ENVIRONMENT": "staging",
            NativePublicContentReporting.releaseFlag: "YES",
        ]
        precondition(!NativePublicContentReporting.isEnabled(info: info, backendConfigured: true))
        info[NativePublicContentReporting.previewFlag] = "YES"
        precondition(NativePublicContentReporting.isEnabled(info: info, backendConfigured: true))
        precondition(!NativePublicContentReporting.isEnabled(info: info, backendConfigured: false))

        info["COSIGN_BACKEND_ENVIRONMENT"] = "production"
        info[NativeWorkspaceAvailability.releaseFlag] = "YES"
        info["COSIGN_SUPABASE_URL"] = "https://auth-staging.join-cosign.com"
        precondition(!NativePublicContentReporting.isEnabled(info: info, backendConfigured: true))
        info["COSIGN_SUPABASE_URL"] = "https://auth.join-cosign.com"
        precondition(NativePublicContentReporting.isEnabled(info: info, backendConfigured: true))
        info[NativePublicContentReporting.releaseFlag] = "NO"
        precondition(!NativePublicContentReporting.isEnabled(info: info, backendConfigured: true))
    }

    private static func testSupabaseBackendHostPolicy() {
        precondition(SupabaseBackendHostPolicy.environmentMatches(
            host: "hecmarjdbxnconcipnxp.supabase.co", environment: "production"
        ))
        precondition(SupabaseBackendHostPolicy.environmentMatches(
            host: "AUTH.JOIN-COSIGN.COM", environment: "production"
        ), "The branded Production host must remain tied to Production.")
        precondition(SupabaseBackendHostPolicy.environmentMatches(
            host: "uezrfdruqotvwzlzglqi.supabase.co", environment: "staging"
        ))
        precondition(SupabaseBackendHostPolicy.environmentMatches(
            host: "auth-staging.join-cosign.com", environment: "staging"
        ), "The branded Staging host must remain tied to Staging.")
        precondition(SupabaseBackendHostPolicy.environmentMatches(
            host: "uezrfdruqotvwzlzglqi.supabase.co", environment: "development"
        ), "Existing explicit development-to-Staging QA remains supported.")
        for (host, environment) in [
            ("auth.join-cosign.com", "staging"),
            ("auth.join-cosign.com", "development"),
            ("auth-staging.join-cosign.com", "production"),
            ("auth-staging.join-cosign.com", "development"),
            ("uezrfdruqotvwzlzglqi.supabase.co", "production"),
            ("hecmarjdbxnconcipnxp.supabase.co", "staging"),
            ("other-project.supabase.co", "production"),
        ] {
            precondition(!SupabaseBackendHostPolicy.environmentMatches(
                host: host, environment: environment
            ), "Unexpected Supabase host/environment pairing: \(host) / \(environment)")
        }
        precondition(SupabaseBackendHostPolicy.isStagingHost("AUTH-STAGING.JOIN-COSIGN.COM"))
        precondition(!SupabaseBackendHostPolicy.isStagingHost("auth.join-cosign.com"))
    }

    private static func testYouTubeConnectionPolicy() {
        precondition(
            NativeYouTubeConnectionPolicy.startFailure(errorCode: "provider_not_configured") == .providerSetupRequired,
            "A backend-disabled YouTube provider should produce an actionable setup state."
        )
        precondition(
            NativeYouTubeConnectionPolicy.startFailure(errorCode: "auth_required") == .signInRequired,
            "An expired Cosign session should continue to request sign-in."
        )
        precondition(
            NativeYouTubeConnectionPolicy.startFailure(errorCode: "unknown") == .failed
                && NativeYouTubeConnectionPolicy.startFailure(errorCode: nil) == .failed,
            "Unknown provider errors must remain generic failures."
        )

        let bundleID = "com.join-cosign.ios"
        let state = String(repeating: "A", count: 43)
        let challenge = String(repeating: "B", count: 43)
        let redirectURI = "https://project.supabase.co/functions/v1/youtube-connection/callback"
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]

        let verifiedAt = formatter.string(from: now.addingTimeInterval(-60))
        for state in ["connected", "sync_pending", "healthy", "permission_limited"] {
            precondition(NativeYouTubeConnectionPolicy.acceptsConnectionReceipt(
                ok: true, platform: "youtube", state: state, verifiedAt: verifiedAt, now: now
            ))
        }
        for state in ["disconnected", "revoked", "authorization_pending", "unexpected"] {
            precondition(!NativeYouTubeConnectionPolicy.acceptsConnectionReceipt(
                ok: true, platform: "youtube", state: state, verifiedAt: verifiedAt, now: now
            ))
        }
        for invalidTimestamp in [nil, "invalid", formatter.string(from: now.addingTimeInterval(60))] {
            precondition(!NativeYouTubeConnectionPolicy.acceptsConnectionReceipt(
                ok: true, platform: "youtube", state: "connected", verifiedAt: invalidTimestamp, now: now
            ))
        }
        precondition(!NativeYouTubeConnectionPolicy.acceptsConnectionReceipt(
            ok: false, platform: "youtube", state: "connected", verifiedAt: verifiedAt, now: now
        ))
        precondition(!NativeYouTubeConnectionPolicy.acceptsConnectionReceipt(
            ok: true, platform: "instagram", state: "connected", verifiedAt: verifiedAt, now: now
        ))

        func authorizationURL(
            host: String = "accounts.google.com",
            scopes: String = NativeYouTubeConnectionPolicy.requiredScopes.joined(separator: " "),
            prompt: String = "consent",
            includeGrantedScopes: String = "true",
            state: String = state,
            challenge: String = challenge,
            redirectURI: String = redirectURI,
            extraItems: [URLQueryItem] = [],
            fragment: String? = nil
        ) -> String {
            var components = URLComponents()
            components.scheme = "https"
            components.host = host
            components.path = "/o/oauth2/v2/auth"
            components.queryItems = [
                URLQueryItem(name: "client_id", value: "cosign-youtube.apps.googleusercontent.com"),
                URLQueryItem(name: "redirect_uri", value: redirectURI),
                URLQueryItem(name: "response_type", value: "code"),
                URLQueryItem(name: "scope", value: scopes),
                URLQueryItem(name: "state", value: state),
                URLQueryItem(name: "code_challenge_method", value: "S256"),
                URLQueryItem(name: "code_challenge", value: challenge),
                URLQueryItem(name: "access_type", value: "offline"),
                URLQueryItem(name: "prompt", value: prompt),
                URLQueryItem(name: "include_granted_scopes", value: includeGrantedScopes),
            ] + extraItems
            components.fragment = fragment
            return components.string!
        }

        let enabledInfo: [String: Any] = [
            "COSIGN_YOUTUBE_CONNECTION_ENABLED": "YES",
            "COSIGN_SUPABASE_URL": "https://project.supabase.co",
        ]
        precondition(NativeYouTubeConnectionPolicy.linkingEnabled(
            info: enabledInfo,
            bundleIdentifier: bundleID
        ), "YouTube is available only when an explicitly enabled app has a valid backend.")
        precondition(!NativeYouTubeConnectionPolicy.performanceEnabled(
            info: enabledInfo,
            bundleIdentifier: bundleID
        ), "Connecting a channel must not enable analytics requests.")
        precondition(!NativeYouTubeConnectionPolicy.campaignPostSyncEnabled(
            info: enabledInfo,
            bundleIdentifier: bundleID
        ), "Connecting a channel must not enable campaign post sync.")
        precondition(NativeYouTubeConnectionPolicy.performanceEnabled(
            info: enabledInfo.merging(["COSIGN_YOUTUBE_PERFORMANCE_ENABLED": "YES"]) { _, new in new },
            bundleIdentifier: bundleID
        ), "Analytics requires its own explicit flag and the base connection flag.")
        precondition(NativeYouTubeConnectionPolicy.campaignPostSyncEnabled(
            info: enabledInfo.merging(["COSIGN_YOUTUBE_CAMPAIGN_POST_SYNC_ENABLED": "YES"]) { _, new in new },
            bundleIdentifier: bundleID
        ), "Campaign post sync requires its own explicit flag and the base connection flag.")
        precondition(!NativeYouTubeConnectionPolicy.performanceEnabled(
            info: ["COSIGN_YOUTUBE_PERFORMANCE_ENABLED": "YES",
                  "COSIGN_SUPABASE_URL": "https://project.supabase.co"],
            bundleIdentifier: bundleID
        ), "Analytics must remain off unless the base YouTube connection is enabled.")
        precondition(!NativeYouTubeConnectionPolicy.campaignPostSyncEnabled(
            info: ["COSIGN_YOUTUBE_CAMPAIGN_POST_SYNC_ENABLED": "YES",
                  "COSIGN_SUPABASE_URL": "https://project.supabase.co"],
            bundleIdentifier: bundleID
        ), "Campaign post sync must remain off unless the base YouTube connection is enabled.")
        precondition(!NativeYouTubeConnectionPolicy.linkingEnabled(
            info: ["COSIGN_YOUTUBE_CONNECTION_ENABLED": "NO",
                  "COSIGN_SUPABASE_URL": "https://project.supabase.co"],
            bundleIdentifier: bundleID
        ))
        precondition(!NativeYouTubeConnectionPolicy.linkingEnabled(
            info: enabledInfo,
            bundleIdentifier: "com.example.cosign"
        ))
        precondition(!NativeYouTubeConnectionPolicy.linkingEnabled(
            info: ["COSIGN_YOUTUBE_CONNECTION_ENABLED": "YES",
                  "COSIGN_SUPABASE_URL": "http://project.supabase.co"],
            bundleIdentifier: bundleID
        ))
        precondition(NativeYouTubeConnectionPolicy.backendRedirectURI(
            info: enabledInfo
        ) == redirectURI)
        for invalidBackend in [
            "http://project.supabase.co",
            "https://project.supabase.co/functions/v1/other",
            "https://user@project.supabase.co",
            "https://project.supabase.co?redirect=elsewhere",
        ] {
            precondition(NativeYouTubeConnectionPolicy.backendRedirectURI(
                info: ["COSIGN_SUPABASE_URL": invalidBackend]
            ) == nil, "An unexpected Supabase URL must not produce a YouTube callback: \(invalidBackend)")
        }

        func validated(
            ok: Bool = true,
            expiresAt: Date = now.addingTimeInterval(600),
            url: String? = nil,
            callbackScheme: String = bundleID,
            scopes: [String] = NativeYouTubeConnectionPolicy.requiredScopes
        ) -> (state: String, expiresAt: Date, authorizationURL: URL)? {
            NativeYouTubeConnectionPolicy.validatedAttempt(
                ok: ok,
                state: state,
                expiresAt: formatter.string(from: expiresAt),
                authorizationURL: url ?? authorizationURL(),
                callbackScheme: callbackScheme,
                expectedCallbackScheme: bundleID,
                expectedRedirectURI: redirectURI,
                scopes: scopes,
                now: now
            )
        }

        precondition(validated() != nil, "A valid, short-lived, PKCE YouTube attempt should be accepted.")
        let javascriptFormEncodedAuthorizationURL = authorizationURL(
            prompt: "consent select_account", includeGrantedScopes: "false"
        )
            .replacingOccurrences(of: "%20", with: "+")
        precondition(
            javascriptFormEncodedAuthorizationURL.contains("+"),
            "The server's URLSearchParams fixture should contain form-encoded spaces."
        )
        precondition(
            validated(url: javascriptFormEncodedAuthorizationURL) != nil,
            "The server's form-encoded scope and prompt spaces must be accepted."
        )
        let literalPlusScopeURL = authorizationURL(
            scopes: NativeYouTubeConnectionPolicy.requiredScopes.joined(separator: "+")
        ).replacingOccurrences(of: "+", with: "%2B")
        precondition(literalPlusScopeURL.contains("%2B"), "A literal plus should remain encoded as %2B.")
        precondition(
            validated(url: literalPlusScopeURL) == nil,
            "A literal plus in the OAuth scope must not be mistaken for a form-encoded space."
        )
        precondition(
            URLComponents(url: validated()!.authorizationURL, resolvingAgainstBaseURL: false)?
                .queryItems?.first(where: { $0.name == "prompt" })?.value == "consent select_account",
            "YouTube linking must prompt the Creator to choose the Google account, including while Staging is being redeployed."
        )
        precondition(
            URLComponents(url: validated()!.authorizationURL, resolvingAgainstBaseURL: false)?
                .queryItems?.first(where: { $0.name == "include_granted_scopes" })?.value == "false",
            "Native linking must isolate the requested YouTube scopes even for the older server response."
        )
        precondition(validated(url: authorizationURL(includeGrantedScopes: "other")) == nil,
                     "An unrecognized granted-scopes setting must be rejected.")
        precondition(validated(url: authorizationURL(prompt: "consent select_account")) != nil,
                      "The updated server prompt must be accepted.")
        precondition(validated(url: authorizationURL(prompt: "none")) == nil,
                      "The server must not suppress account selection or consent.")
        precondition(validated(ok: false) == nil)
        precondition(validated(expiresAt: now) == nil, "Expired OAuth attempts must be rejected.")
        precondition(validated(expiresAt: now.addingTimeInterval(721)) == nil,
                      "OAuth attempts must not outlive the server's twelve-minute reservation.")
        precondition(validated(callbackScheme: "com.attacker.app") == nil)
        precondition(validated(scopes: ["https://www.googleapis.com/auth/youtube.upload"]) == nil,
                      "Write scopes must never be requested for Creator YouTube access.")
        precondition(validated(url: authorizationURL(host: "accounts.google.evil.example")) == nil)
        precondition(validated(url: authorizationURL(scopes: "openid email profile")) == nil)
        precondition(validated(url: authorizationURL(redirectURI: "https://attacker.example/callback")) == nil)
        precondition(validated(url: authorizationURL(challenge: "short")) == nil)
        precondition(validated(url: authorizationURL(extraItems: [
            URLQueryItem(name: "state", value: "duplicate")
        ])) == nil, "Duplicate authorization query parameters must be rejected.")
        precondition(validated(url: authorizationURL(fragment: "provider-data")) == nil)

        let callback = URL(string: "\(bundleID)://youtube-connection?state=\(state)&result=connected")!
        precondition(NativeYouTubeConnectionPolicy.callbackResult(
            callback,
            expectedState: state,
            expectedScheme: bundleID
        ) == "connected")
        let multipleChannelsCallback = URL(string: "\(bundleID)://youtube-connection?state=\(state)&result=multiple_channels")!
        precondition(NativeYouTubeConnectionPolicy.callbackResult(
            multipleChannelsCallback,
            expectedState: state,
            expectedScheme: bundleID
        ) == "multiple_channels", "The app must surface an ambiguous channel selection without treating it as connected.")
        for result in ["channel_required", "selected_channel_unavailable"] {
            let callback = URL(string: "\(bundleID)://youtube-connection?state=\(state)&result=\(result)")!
            precondition(NativeYouTubeConnectionPolicy.callbackResult(
                callback,
                expectedState: state,
                expectedScheme: bundleID
            ) == result, "The app must preserve actionable YouTube channel setup outcomes.")
        }
        for invalidCallback in [
            URL(string: "com.attacker.app://youtube-connection?state=\(state)&result=connected")!,
            URL(string: "\(bundleID)://other?state=\(state)&result=connected")!,
            URL(string: "\(bundleID)://youtube-connection?state=wrong&result=connected")!,
            URL(string: "\(bundleID)://youtube-connection?state=\(state)&result=unexpected")!,
            URL(string: "\(bundleID)://youtube-connection?state=\(state)&result=connected&extra=1")!,
            URL(string: "\(bundleID)://youtube-connection?state=\(state)&result=connected#fragment")!,
        ] {
            precondition(NativeYouTubeConnectionPolicy.callbackResult(
                invalidCallback,
                expectedState: state,
                expectedScheme: bundleID
            ) == nil, "Unexpected YouTube callback data must not complete a connection.")
        }
        print("Native YouTube OAuth policy tests passed.")
    }

    private static func testInstagramSavedSetup() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let sessionID = UUID()
        let authorization = NativeInstagramSavedAuthorization(
            stateHash: String(repeating: "a1", count: 32),
            expiresAt: now.addingTimeInterval(5 * 60),
            sessionID: sessionID
        )
        let restored = try JSONDecoder().decode(
            NativeInstagramSavedAuthorization.self, from: JSONEncoder().encode(authorization)
        )
        precondition(restored == authorization && restored.canRecover(sessionID: sessionID, now: now))
        precondition(!restored.canRecover(sessionID: nil, now: now))
        precondition(!restored.canRecover(sessionID: UUID(), now: now))
        precondition(restored.canRecover(sessionID: sessionID, now: now.addingTimeInterval(18 * 60 - 1)))
        precondition(!restored.canRecover(sessionID: sessionID, now: now.addingTimeInterval(18 * 60)))
        precondition(!restored.canRecover(sessionID: sessionID, now: now.addingTimeInterval(-8 * 60)))
        let invalid = NativeInstagramSavedAuthorization(
            stateHash: String(repeating: "g", count: 64), expiresAt: restored.expiresAt, sessionID: sessionID
        )
        precondition(!invalid.canRecover(sessionID: sessionID, now: now))
    }

    private static func testInstagramConnectionPolicy() {
        let bundleID = "com.join-cosign.ios"
        let appID = "123456789012345"
        let configID = "789012345678901"
        let state = String(repeating: "s", count: 43)
        let redirectURI = "https://project.supabase.co/functions/v1/instagram-connection/callback"
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        let info: [String: Any] = [
            "COSIGN_INSTAGRAM_CONNECTION_ENABLED": "YES",
            "InstagramAppID": appID,
            "InstagramConfigID": configID,
        ]
        precondition(NativeInstagramConnectionPolicy.linkingEnabled(
            info: info, bundleIdentifier: bundleID
        ), "A configured Unified Login app may expose the Instagram connection path.")
        precondition(!NativeInstagramConnectionPolicy.linkingEnabled(
            info: ["COSIGN_INSTAGRAM_CONNECTION_ENABLED": "YES", "InstagramAppID": appID],
            bundleIdentifier: bundleID
        ), "The Instagram flow stays closed unless the assigned least-scope config is present.")
        precondition(!NativeInstagramConnectionPolicy.linkingEnabled(
            info: info.merging(["COSIGN_INSTAGRAM_CONNECTION_ENABLED": "NO"], uniquingKeysWith: { _, new in new }),
            bundleIdentifier: bundleID
        ), "The provider feature flag remains an independent master gate.")
        precondition(!NativeInstagramConnectionPolicy.linkingEnabled(
            info: info, bundleIdentifier: "com.example.preview"
        ), "An example bundle must not enable provider authorization.")

        func authorizationURL(
            host: String = "www.facebook.com",
            items: [URLQueryItem]? = nil,
            fragment: String? = nil
        ) -> String {
            var components = URLComponents()
            components.scheme = "https"
            components.host = host
            components.path = "/dialog/oauth"
            components.queryItems = items ?? [
                URLQueryItem(name: "client_id", value: appID),
                URLQueryItem(name: "config_id", value: configID),
                URLQueryItem(name: "redirect_uri", value: redirectURI),
                URLQueryItem(name: "response_type", value: "code"),
                URLQueryItem(name: "state", value: state),
            ]
            components.fragment = fragment
            return components.url!.absoluteString
        }

        let expiresAt = formatter.string(from: now.addingTimeInterval(600))
        precondition(NativeInstagramConnectionPolicy.validatedAttempt(
            ok: true,
            state: state,
            expiresAt: expiresAt,
            authorizationURL: authorizationURL(),
            callbackScheme: bundleID,
            appID: appID,
            configID: configID,
            expectedCallbackScheme: bundleID,
            expectedRedirectURI: redirectURI,
            now: now
        ) != nil, "Unified Login must use only the configured config ID and exact callback URL.")
        let scopeItems = [
            URLQueryItem(name: "client_id", value: appID),
            URLQueryItem(name: "config_id", value: configID),
            URLQueryItem(name: "redirect_uri", value: redirectURI),
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "state", value: state),
            URLQueryItem(name: "scope", value: "instagram_basic,instagram_manage_messages"),
        ]
        let wrongAppItems = [
            URLQueryItem(name: "client_id", value: "999999999999999"),
            URLQueryItem(name: "config_id", value: configID),
            URLQueryItem(name: "redirect_uri", value: redirectURI),
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "state", value: state),
        ]
        let forcedLoginItems = [
            URLQueryItem(name: "client_id", value: appID),
            URLQueryItem(name: "config_id", value: configID),
            URLQueryItem(name: "redirect_uri", value: redirectURI),
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "state", value: state),
            URLQueryItem(name: "prompt", value: "login"),
        ]
        let wrongConfigItems = [
            URLQueryItem(name: "client_id", value: appID),
            URLQueryItem(name: "config_id", value: "999999999999999"),
            URLQueryItem(name: "redirect_uri", value: redirectURI),
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "state", value: state),
        ]
        for invalidURL in [
            authorizationURL(host: "instagram.com"),
            authorizationURL(fragment: "unexpected"),
            authorizationURL(items: scopeItems),
            authorizationURL(items: forcedLoginItems),
            authorizationURL(items: wrongAppItems),
            authorizationURL(items: wrongConfigItems),
        ] {
            precondition(NativeInstagramConnectionPolicy.validatedAttempt(
                ok: true,
                state: state,
                expiresAt: expiresAt,
                authorizationURL: invalidURL,
                callbackScheme: bundleID,
                appID: appID,
                configID: configID,
                expectedCallbackScheme: bundleID,
                expectedRedirectURI: redirectURI,
                now: now
            ) == nil, "Unexpected provider hosts, URL fragments, and permission scopes must fail closed.")
        }

        let callback = URL(string: "\(bundleID)://instagram-connection?state=\(state)&result=connected")!
        precondition(NativeInstagramConnectionPolicy.authorizationDisposition(
            callbackURL: callback, expectedState: state, expectedScheme: bundleID
        ) == .connected)
        precondition(!NativeInstagramConnectionPolicy.shouldCancelAttempt(after: .connected))
        precondition(!NativeInstagramConnectionPolicy.shouldCancelAttempt(after: .cancelled))
        precondition(!NativeInstagramConnectionPolicy.shouldCancelAttempt(after: .failed))
        precondition(NativeInstagramConnectionPolicy.shouldCancelAttempt(after: .invalid))
        for invalidCallback in [
            URL(string: "com.attacker.app://instagram-connection?state=\(state)&result=connected")!,
            URL(string: "\(bundleID)://instagram-connection?state=wrong&result=connected")!,
            URL(string: "\(bundleID)://instagram-connection?state=\(state)&result=connected&extra=1")!,
            URL(string: "\(bundleID)://instagram-connection?state=\(state)&result=connected#fragment")!,
        ] {
            precondition(NativeInstagramConnectionPolicy.authorizationDisposition(
                callbackURL: invalidCallback, expectedState: state, expectedScheme: bundleID
            ) == .invalid, "Instagram callback state and result parameters must be exact.")
        }
        precondition(NativeInstagramConnectionPolicy.disconnectionReceipt(
            expectedConnectionID: UUID(uuidString: "11111111-1111-4111-8111-111111111111")!,
            returnedConnectionID: UUID(uuidString: "11111111-1111-4111-8111-111111111111")!,
            state: "disconnected",
            providerRevocation: "user_action_required"
        ) == .disconnected)
        precondition(NativeInstagramConnectionPolicy.disconnectionReceipt(
            expectedConnectionID: UUID(uuidString: "11111111-1111-4111-8111-111111111111")!,
            returnedConnectionID: UUID(uuidString: "22222222-2222-4222-8222-222222222222")!,
            state: "disconnected",
            providerRevocation: "user_action_required"
        ) == nil, "Disconnect receipts cannot apply to another connection.")
        print("Native Instagram Unified Login policy tests passed.")
    }
}
