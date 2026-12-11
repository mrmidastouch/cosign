import AuthenticationServices
import CryptoKit
import Supabase
import UIKit

enum NativeSocialAuthProvider: String, CaseIterable, Equatable {
    case apple
    case google

    var supabaseProvider: Provider {
        switch self {
        case .apple: .apple
        case .google: .google
        }
    }

    var displayName: String {
        switch self {
        case .apple: "Apple"
        case .google: "Google"
        }
    }

    var authorizationScopes: String {
        switch self {
        case .apple: NativeOAuthIdentityScopes.apple
        case .google: NativeOAuthIdentityScopes.google
        }
    }

    var previewConfigurationKey: String {
        switch self {
        case .apple: "COSIGN_ENABLE_APPLE_AUTH_PREVIEW"
        case .google: "COSIGN_ENABLE_GOOGLE_AUTH_PREVIEW"
        }
    }

    var productionConfigurationKey: String {
        switch self {
        case .apple: "COSIGN_ENABLE_APPLE_AUTH"
        case .google: "COSIGN_ENABLE_GOOGLE_AUTH"
        }
    }
}

enum NativeSocialAuthConfiguration {
    static var callbackURL: URL? {
        NativeAuthCallbackURL.make(
            bundleIdentifier: Bundle.main.bundleIdentifier,
            path: "/oauth"
        )
    }

    private static var callbackSchemeIsRegistered: Bool {
        guard let callbackURL,
              let urlTypes = Bundle.main.object(forInfoDictionaryKey: "CFBundleURLTypes") as? [[String: Any]] else {
            return false
        }
        let schemes = urlTypes.flatMap { $0["CFBundleURLSchemes"] as? [String] ?? [] }
        return NativeAuthCallbackURL.schemeIsRegistered(callbackURL, registeredSchemes: schemes)
    }

    static func isEnabled(_ provider: NativeSocialAuthProvider) -> Bool {
        guard providerIsEnabledForResolvedBackend(provider) else { return false }
        // Apple returns a signed identity token directly to the app. Only
        // Google uses the registered custom URL scheme to complete OAuth.
        if provider == .google, !callbackSchemeIsRegistered { return false }
        return (try? CosignBackend.client) != nil
    }

    private static func providerIsEnabledForResolvedBackend(_ provider: NativeSocialAuthProvider) -> Bool {
        let info = Bundle.main.infoDictionary ?? [:]
        let isProductionBackend = info["COSIGN_BACKEND_ENVIRONMENT"] as? String == "production"
        let configurationKey = isProductionBackend
            ? provider.productionConfigurationKey
            : provider.previewConfigurationKey

        guard info[configurationKey] as? String == "YES" else { return false }
        if isProductionBackend {
            return CosignBackend.productionAuthAvailable
        }
        // Social-provider flags are independent of the email provider flag.
        // The onboarding preview remains the shared gate for non-production auth.
        return info["COSIGN_ENABLE_ONBOARDING_PREVIEW"] as? String == "YES"
    }
}

enum NativeSocialAuthError: Error {
    case unavailable
    case callbackRejected
    case providerUnavailable
    case couldNotStartSession
}

enum NativeReauthenticationError: Error {
    case identityMismatch
    case activeSessionChanged
}

enum NativeAuthErrorMessages {
    static func emailSignIn(_ error: Error) -> String {
        if let reauthenticationError = error as? NativeReauthenticationError {
            switch reauthenticationError {
            case .identityMismatch:
                return "Use the same account that’s currently signed in to continue."
            case .activeSessionChanged:
                return "Your signed-in account changed. Reload account details before continuing."
            }
        }
        if let authError = error as? AuthError {
            switch authError.errorCode {
            case .invalidCredentials:
                return "Email or password doesn’t match. Try again or reset your password."
            case .emailNotConfirmed:
                return "Confirm your email before signing in. Open the link from your confirmation email."
            case .overRequestRateLimit:
                return "Too many attempts. Wait a few minutes, then try again."
            case .emailProviderDisabled:
                return "Email sign-in isn’t available right now."
            default:
                break
            }
        }
        if isNetworkError(error) {
            return "Can’t reach Cosign. Check your connection and try again."
        }
        return "Check your email and password, then try again or reset your password."
    }

    static func accountCreation(_ error: Error) -> String {
        if (error as? NativeEmailAuthCallbackError) == .requestInProgress {
            return "Cosign is finishing another email action. Try again in a moment."
        }
        if let authError = error as? AuthError {
            switch authError.errorCode {
            case .signupDisabled:
                return "New accounts aren’t available yet."
            case .weakPassword:
                return "Choose a stronger password and try again."
            case .emailExists, .userAlreadyExists:
                return "This email may already have an account. Try signing in."
            case .overRequestRateLimit, .overEmailSendRateLimit:
                return "Too many requests. Wait a few minutes, then try again."
            default:
                break
            }
        }
        if isNetworkError(error) {
            return "Can’t reach Cosign. Check your connection and try again."
        }
        return "Check your details and try again."
    }

    static func emailDelivery(_ error: Error) -> String {
        if (error as? NativeEmailAuthCallbackError) == .requestInProgress {
            return "Cosign is finishing another email action. Try again in a moment."
        }
        if let authError = error as? AuthError {
            switch authError.errorCode {
            case .overRequestRateLimit, .overEmailSendRateLimit:
                return "Too many email requests. Wait a few minutes, then try again."
            case .emailProviderDisabled:
                return "Email links are unavailable right now. Try again later."
            default:
                break
            }
        }
        if isNetworkError(error) {
            return "Can’t reach Cosign. Check your connection and try again."
        }
        return "We couldn’t send the email. Check the address and try again."
    }

    static func recoveredPasswordUpdate(_ error: Error) -> String {
        if let authError = error as? AuthError,
           case .weakPassword = authError.errorCode {
            return "Choose a stronger password and try again."
        }
        if isNetworkError(error) {
            return "We couldn’t confirm the password change. Try signing in; if it fails, request a new reset link."
        }
        return "This reset link may have expired or been used. Request a new link and try again."
    }

    static func socialSignIn(_ provider: NativeSocialAuthProvider, error: Error) -> String {
        let providerName = provider.displayName
        if let reauthenticationError = error as? NativeReauthenticationError {
            switch reauthenticationError {
            case .identityMismatch:
                return "Use the same \(providerName) account already signed in to Cosign."
            case .activeSessionChanged:
                return "Your signed-in account changed. Reload account details before continuing."
            }
        }
        if let socialError = error as? NativeSocialAuthError {
            switch socialError {
            case .unavailable, .providerUnavailable:
                return "\(providerName) sign-in isn’t available right now."
            case .callbackRejected:
                return "\(providerName) sign-in didn’t finish. Try again."
            case .couldNotStartSession:
                return "\(providerName) sign-in couldn’t open. Close other sign-in prompts and try again."
            }
        }
        if let authError = error as? AuthError {
            switch authError.errorCode {
            case .providerDisabled, .oauthProviderNotSupported:
                return "\(providerName) sign-in isn’t available right now."
            case .overRequestRateLimit:
                return "Too many attempts. Wait a few minutes, then try again."
            default:
                break
            }
        }
        if isNetworkError(error) {
            return "Can’t reach Cosign. Check your connection and try again."
        }
        return "\(providerName) sign-in didn’t finish. Try again."
    }

    private static func isNetworkError(_ error: Error) -> Bool {
        guard let urlError = error as? URLError else { return false }
        switch urlError.code {
        case .notConnectedToInternet, .timedOut, .cannotFindHost, .cannotConnectToHost,
             .networkConnectionLost, .dnsLookupFailed, .resourceUnavailable:
            return true
        default:
            return false
        }
    }
}

@MainActor
enum NativeSocialAuthService {
    static func signIn(
        _ provider: NativeSocialAuthProvider,
        forceReauthentication: Bool = false,
        expectedUserID: UUID? = nil,
        referralCode: String? = nil
    ) async throws -> UUID {
        guard NativeSocialAuthConfiguration.isEnabled(provider) else {
            throw NativeSocialAuthError.unavailable
        }

        let client = try CosignBackend.client
        let reauthenticationOwnerID: UUID?
        let authenticationClient: SupabaseClient
        if forceReauthentication {
            let activeSession = try await client.auth.session
            if let expectedUserID, activeSession.user.id != expectedUserID {
                throw NativeReauthenticationError.activeSessionChanged
            }
            reauthenticationOwnerID = expectedUserID ?? activeSession.user.id
            authenticationClient = try CosignBackend.ephemeralAuthClient()
        } else {
            reauthenticationOwnerID = nil
            authenticationClient = client
        }

        if provider == .apple {
            let appleIdentity = try await AppleIDAuthorizationPresenter.shared.authorize(
                forceReauthentication: forceReauthentication
            )
            try Task.checkCancellation()
            let session = try await authenticationClient.auth.signInWithIdToken(
                credentials: OpenIDConnectCredentials(
                    provider: .apple,
                    idToken: appleIdentity.identityToken,
                    nonce: appleIdentity.rawNonce
                )
            )
            if let reauthenticationOwnerID {
                let ownerID = try await SensitiveReauthenticationSession.install(
                    session,
                    expectedUserID: reauthenticationOwnerID,
                    on: client
                )
                CosignBackend.rememberAppleSession(session, subject: appleIdentity.subject)
                NativeAppleRevocationCapture.schedule(appleIdentity, session: session, authClient: client)
                return ownerID
            }
            CosignBackend.rememberAppleSession(session, subject: appleIdentity.subject)
            NativeAppleRevocationCapture.schedule(appleIdentity, session: session, authClient: client)
            await NativeReferralSignupAttribution.recordIfEligible(
                code: referralCode,
                session: session
            )
            return session.user.id
        }

        guard let redirectTo = NativeSocialAuthConfiguration.callbackURL,
              let callbackScheme = redirectTo.scheme else {
            throw NativeSocialAuthError.unavailable
        }
        var authorizationURL = try authenticationClient.auth.getOAuthSignInURL(
            provider: .google,
            scopes: provider.authorizationScopes,
            redirectTo: redirectTo
        )
        if provider == .google, forceReauthentication,
           var components = URLComponents(url: authorizationURL, resolvingAgainstBaseURL: false) {
            var queryItems = components.queryItems ?? []
            queryItems.removeAll { $0.name == "prompt" }
            queryItems.append(URLQueryItem(name: "prompt", value: "login"))
            components.queryItems = queryItems
            if let forcedURL = components.url {
                authorizationURL = forcedURL
            }
        }
        let callbackURL = try await OAuthSessionPresenter.shared.authenticate(
            authorizationURL,
            callbackURLScheme: callbackScheme
        )

        guard NativeAuthCallbackURL.matchesAuthorizationCallback(
            callbackURL,
            bundleIdentifier: Bundle.main.bundleIdentifier,
            path: "/oauth"
        ),
              URLComponents(url: callbackURL, resolvingAgainstBaseURL: false)?.port == nil else {
            throw NativeSocialAuthError.callbackRejected
        }
        let callbackItems = URLComponents(url: callbackURL, resolvingAgainstBaseURL: false)?
            .queryItems ?? []
        switch NativeOAuthCallbackErrorDisposition.resolve(queryItems: callbackItems) {
        case .providerUnavailable:
            throw NativeSocialAuthError.providerUnavailable
        case .rejected:
            throw NativeSocialAuthError.callbackRejected
        case .noError:
            break
        }

        // This SDK method exchanges the PKCE code and installs the server-issued
        // session. A second /user request can fail on transient connectivity
        // after the session is already saved, incorrectly reporting failure.
        let session = try await authenticationClient.auth.session(from: callbackURL)
        if let reauthenticationOwnerID {
            return try await SensitiveReauthenticationSession.install(
                session,
                expectedUserID: reauthenticationOwnerID,
                on: client
            )
        }
        await NativeReferralSignupAttribution.recordIfEligible(
            code: referralCode,
            session: session
        )
        return session.user.id
    }
}

enum NativeAppleRevocationCapture {
    private static let timeout: TimeInterval = 8

    struct Body: Encodable, Sendable {
        let authorization_code: String
    }

    private struct Acknowledgement: Decodable {
        let ok: Bool
    }

    static var settingsReady: Bool {
        isEnabled(info: Bundle.main.infoDictionary ?? [:]) && NativeSocialAuthConfiguration.isEnabled(.apple)
    }

    static func isEnabled(info: [String: Any]) -> Bool {
        guard info["COSIGN_ENABLE_APPLE_REVOCATION_CAPTURE"] as? String == "YES",
              info["COSIGN_BACKEND_ENVIRONMENT"] as? String == "staging",
              let origin = info["COSIGN_SUPABASE_URL"] as? String,
              SupabaseBackendHostPolicy.isStagingOrigin(origin) else { return false }
        return URLComponents(string: origin)?.host == SupabaseBackendHostPolicy.stagingProjectHost
    }

    static func body(for authorizationCode: Data?) -> Body? {
        guard let authorizationCode, (1...2_048).contains(authorizationCode.count),
              let code = String(data: authorizationCode, encoding: .utf8),
              code.rangeOfCharacter(from: .whitespacesAndNewlines) == nil,
              code.rangeOfCharacter(from: .controlCharacters) == nil else { return nil }
        return Body(authorization_code: code)
    }

    @MainActor
    fileprivate static func schedule(_ credential: AppleIDTokenResult, session: Session, authClient: SupabaseClient) {
        guard !Task.isCancelled, isEnabled(info: Bundle.main.infoDictionary ?? [:]),
              credential.authorizationCode != nil else { return }
        let expected = EmailAuthService.recoveryIdentity(session)
        // The code is single-use. Attempt capture once without delaying sign-in.
        Task { try? await capture(credential, expected: expected, authClient: authClient) }
    }

    @MainActor
    static func readiness(expected: EmailRecoverySessionPolicy.Identity) async throws -> Bool {
        guard settingsReady else { throw NativeSocialAuthError.unavailable }
        let authClient = try CosignBackend.client
        let (session, subject) = try activeAppleSession(authClient, expected: expected)
        let client = try CosignBackend.client(accessToken: session.accessToken)
        let ready: Bool = try await client.rpc("get_my_apple_sign_in_revocation_readiness").execute().value
        _ = try activeAppleSession(authClient, expected: expected, subject: subject)
        return ready
    }

    @MainActor
    static func prepare(expected: EmailRecoverySessionPolicy.Identity) async throws {
        guard settingsReady else { throw NativeSocialAuthError.unavailable }
        let authClient = try CosignBackend.client
        let (_, subject) = try activeAppleSession(authClient, expected: expected)
        let credential = try await AppleIDAuthorizationPresenter.shared.authorize(
            forceReauthentication: true, requestIdentityDetails: false
        )
        _ = try activeAppleSession(authClient, expected: expected, subject: subject)
        guard credential.subject == subject else { throw NativeReauthenticationError.identityMismatch }
        // The Edge Function verifies the Apple exchange against the current Auth owner.
        // There is no Supabase sign-in or session replacement in this path.
        try await capture(credential, expected: expected, authClient: authClient)
    }

    @MainActor
    private static func capture(
        _ credential: AppleIDTokenResult, expected: EmailRecoverySessionPolicy.Identity, authClient: SupabaseClient
    ) async throws {
        guard let body = body(for: credential.authorizationCode) else { throw NativeSocialAuthError.callbackRejected }
        let (active, _) = try activeAppleSession(authClient, expected: expected, subject: credential.subject)
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = timeout
        configuration.timeoutIntervalForResource = timeout
        let transport = URLSession(configuration: configuration, delegate: AppleRevocationNoRedirects(), delegateQueue: nil)
        defer { transport.invalidateAndCancel() }
        let requestClient = try CosignBackend.client(accessToken: active.accessToken, session: transport)
        let acknowledgement: Acknowledgement = try await requestClient.functions.invoke(
            "apple-sign-in-revocation", options: .init(body: body, timeoutInterval: timeout)
        )
        _ = try activeAppleSession(authClient, expected: expected, subject: credential.subject)
        guard acknowledgement.ok else { throw NativeSocialAuthError.callbackRejected }
    }

    @MainActor
    private static func activeAppleSession(
        _ authClient: SupabaseClient, expected: EmailRecoverySessionPolicy.Identity, subject: String? = nil
    ) throws -> (Session, String) {
        try Task.checkCancellation()
        guard expected.sessionID != nil, let active = authClient.auth.currentSession,
              EmailAuthService.recoveryIdentity(active) == expected else {
            throw NativeReauthenticationError.activeSessionChanged
        }
        guard let activeSubject = NativeAppleSessionRevocationPolicy.subject(for: active.user),
              subject == nil || activeSubject == subject else {
            throw NativeReauthenticationError.identityMismatch
        }
        return (active, activeSubject)
    }
}

private final class AppleRevocationNoRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }
}

private struct AppleIDTokenResult: Sendable {
    let identityToken: String
    let rawNonce: String
    let subject: String
    let authorizationCode: Data?
}

/// Presents Apple's native authorization sheet and returns its in-memory credentials.
@MainActor
private final class AppleIDAuthorizationPresenter: NSObject,
    ASAuthorizationControllerDelegate,
    ASAuthorizationControllerPresentationContextProviding
{
    static let shared = AppleIDAuthorizationPresenter()

    private static let nonceCharacters = Array(
        "0123456789ABCDEFGHIJKLMNOPQRSTUVXYZabcdefghijklmnopqrstuvwxyz-._"
    )

    private var activeController: ASAuthorizationController?
    private var activeAttemptID: UUID?
    private var pendingContinuation: CheckedContinuation<AppleIDTokenResult, Error>?
    private var activeRawNonce: String?
    private var presentationWindow: UIWindow?

    func authorize(forceReauthentication: Bool, requestIdentityDetails: Bool = true) async throws -> AppleIDTokenResult {
        guard !Task.isCancelled else { throw CancellationError() }
        guard pendingContinuation == nil,
              let window = foregroundPresentationWindow() else {
            throw NativeSocialAuthError.couldNotStartSession
        }

        let rawNonce = Self.makeRawNonce()
        let request = ASAuthorizationAppleIDProvider().createRequest()
        if requestIdentityDetails { request.requestedScopes = [.email, .fullName] }
        request.nonce = Self.sha256(rawNonce)
        if forceReauthentication {
            request.requestedOperation = .operationLogin
        }
        let attemptID = UUID()

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                guard !Task.isCancelled else {
                    continuation.resume(throwing: CancellationError())
                    return
                }
                activeAttemptID = attemptID
                pendingContinuation = continuation
                activeRawNonce = rawNonce
                presentationWindow = window

                let controller = ASAuthorizationController(authorizationRequests: [request])
                controller.delegate = self
                controller.presentationContextProvider = self
                activeController = controller
                controller.performRequests()
            }
        } onCancel: { [weak self] in
            Task { @MainActor [weak self] in
                self?.cancelPendingAuthorization(attemptID)
            }
        }
    }

    func authorizationController(
        controller: ASAuthorizationController,
        didCompleteWithAuthorization authorization: ASAuthorization
    ) {
        guard controller === activeController, let attemptID = activeAttemptID else { return }
        guard let credential = authorization.credential as? ASAuthorizationAppleIDCredential,
              let identityTokenData = credential.identityToken,
              let identityToken = String(data: identityTokenData, encoding: .utf8),
              !identityToken.isEmpty,
              identityToken.rangeOfCharacter(from: .whitespacesAndNewlines) == nil,
              let rawNonce = activeRawNonce else {
            finish(.failure(NativeSocialAuthError.callbackRejected), attemptID: attemptID)
            return
        }

        finish(.success(AppleIDTokenResult(
            identityToken: identityToken, rawNonce: rawNonce, subject: credential.user,
            authorizationCode: credential.authorizationCode
        )), attemptID: attemptID)
    }

    func authorizationController(
        controller: ASAuthorizationController,
        didCompleteWithError error: Error
    ) {
        guard controller === activeController, let attemptID = activeAttemptID else { return }
        if let authorizationError = error as? ASAuthorizationError,
           authorizationError.code == .canceled {
            finish(.failure(CancellationError()), attemptID: attemptID)
        } else {
            // Do not surface provider diagnostics, identifiers, or token data.
            finish(.failure(NativeSocialAuthError.callbackRejected), attemptID: attemptID)
        }
    }

    func presentationAnchor(for controller: ASAuthorizationController) -> ASPresentationAnchor {
        (controller === activeController ? presentationWindow : nil) ?? UIWindow()
    }

    private func finish(_ result: Result<AppleIDTokenResult, Error>, attemptID: UUID) {
        guard activeAttemptID == attemptID, let continuation = pendingContinuation else { return }
        pendingContinuation = nil
        activeController = nil
        activeAttemptID = nil
        activeRawNonce = nil
        presentationWindow = nil
        continuation.resume(with: result)
    }

    private func cancelPendingAuthorization(_ attemptID: UUID) {
        guard activeAttemptID == attemptID else { return }
        let controller = activeController
        finish(.failure(CancellationError()), attemptID: attemptID)
        controller?.cancel()
    }

    private func foregroundPresentationWindow() -> UIWindow? {
        UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .filter { $0.activationState == .foregroundActive }
            .flatMap(\.windows)
            .first(where: \.isKeyWindow)
    }

    private static func makeRawNonce() -> String {
        var generator = SystemRandomNumberGenerator()
        return String((0..<32).compactMap { _ in
            nonceCharacters.randomElement(using: &generator)
        })
    }

    private static func sha256(_ value: String) -> String {
        SHA256.hash(data: Data(value.utf8))
            .map { String(format: "%02x", $0) }
            .joined()
    }
}

@MainActor
private final class OAuthSessionPresenter: NSObject, ASWebAuthenticationPresentationContextProviding {
    static let shared = OAuthSessionPresenter()

    private var activeSession: ASWebAuthenticationSession?
    private var pendingContinuation: CheckedContinuation<URL, Error>?
    private var activeAttemptID: UUID?
    private var presentationWindow: ASPresentationAnchor?

    func authenticate(_ authorizationURL: URL, callbackURLScheme: String) async throws -> URL {
        guard !Task.isCancelled else { throw CancellationError() }
        guard activeAttemptID == nil,
              pendingContinuation == nil,
              activeSession == nil else {
            throw NativeSocialAuthError.couldNotStartSession
        }
        guard let window = foregroundPresentationWindow() else {
            throw NativeSocialAuthError.couldNotStartSession
        }
        let attemptID = UUID()

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                guard !Task.isCancelled else {
                    continuation.resume(throwing: CancellationError())
                    return
                }
                activeAttemptID = attemptID
                pendingContinuation = continuation
                presentationWindow = window

                let authenticationSession = ASWebAuthenticationSession(
                    url: authorizationURL,
                    callbackURLScheme: callbackURLScheme
                ) { [weak self] callbackURL, error in
                    Task { @MainActor [weak self] in
                        if let callbackURL {
                            self?.finish(.success(callbackURL), attemptID: attemptID)
                        } else if let error {
                            let cocoaError = error as NSError
                            if cocoaError.domain == ASWebAuthenticationSessionError.errorDomain,
                               cocoaError.code == ASWebAuthenticationSessionError.Code.canceledLogin.rawValue {
                                self?.finish(.failure(CancellationError()), attemptID: attemptID)
                            } else {
                                self?.finish(.failure(error), attemptID: attemptID)
                            }
                        } else {
                            self?.finish(.failure(CancellationError()), attemptID: attemptID)
                        }
                    }
                }
                authenticationSession.presentationContextProvider = self
                authenticationSession.prefersEphemeralWebBrowserSession = false
                activeSession = authenticationSession
                guard authenticationSession.start() else {
                    finish(.failure(NativeSocialAuthError.couldNotStartSession), attemptID: attemptID)
                    return
                }
            }
        } onCancel: { [weak self] in
            Task { @MainActor [weak self] in
                self?.cancelPendingAttempt(attemptID)
            }
        }
    }

    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        presentationWindow ?? UIWindow()
    }

    private func finish(_ result: Result<URL, Error>, attemptID: UUID) {
        guard activeAttemptID == attemptID,
              let continuation = pendingContinuation else { return }
        pendingContinuation = nil
        activeAttemptID = nil
        activeSession = nil
        presentationWindow = nil
        continuation.resume(with: result)
    }

    private func cancelPendingAttempt(_ attemptID: UUID) {
        guard activeAttemptID == attemptID else { return }
        let session = activeSession
        finish(.failure(CancellationError()), attemptID: attemptID)
        session?.cancel()
    }

    private func foregroundPresentationWindow() -> UIWindow? {
        UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .filter { $0.activationState == .foregroundActive }
            .flatMap(\.windows)
            .first(where: \.isKeyWindow)
    }
}
