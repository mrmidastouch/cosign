import AuthenticationServices
import Supabase
import UIKit

enum NativeSocialAuthProvider: String, CaseIterable {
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

    var configurationKey: String {
        switch self {
        case .apple: "COSIGN_ENABLE_APPLE_AUTH_PREVIEW"
        case .google: "COSIGN_ENABLE_GOOGLE_AUTH_PREVIEW"
        }
    }
}

enum NativeSocialAuthConfiguration {
    private static var authPreviewEnabled: Bool {
        let info = Bundle.main.infoDictionary ?? [:]
        return info["COSIGN_ENABLE_ONBOARDING_PREVIEW"] as? String == "YES"
            && info["COSIGN_ENABLE_EMAIL_AUTH_PREVIEW"] as? String == "YES"
    }

    static var callbackURL: URL? {
        NativeAuthCallbackURL.make(
            bundleIdentifier: Bundle.main.bundleIdentifier,
            path: "/oauth"
        )
    }

    static func isEnabled(_ provider: NativeSocialAuthProvider) -> Bool {
        guard authPreviewEnabled,
              Bundle.main.object(forInfoDictionaryKey: provider.configurationKey) as? String == "YES",
              callbackURL != nil else { return false }
        return (try? CosignBackend.client) != nil
    }
}

enum NativeSocialAuthError: Error {
    case unavailable
    case callbackRejected
    case userMismatch
    case couldNotStartSession
}

@MainActor
enum NativeSocialAuthService {
    static func signIn(_ provider: NativeSocialAuthProvider) async throws {
        guard NativeSocialAuthConfiguration.isEnabled(provider),
              let redirectTo = NativeSocialAuthConfiguration.callbackURL,
              let callbackScheme = redirectTo.scheme else {
            throw NativeSocialAuthError.unavailable
        }

        let client = try CosignBackend.client
        let authorizationURL = try client.auth.getOAuthSignInURL(
            provider: provider.supabaseProvider,
            redirectTo: redirectTo
        )
        let callbackURL = try await OAuthSessionPresenter.shared.authenticate(
            authorizationURL,
            callbackURLScheme: callbackScheme
        )

        guard NativeAuthCallbackURL.matchesAuthorizationCallback(
            callbackURL,
            bundleIdentifier: Bundle.main.bundleIdentifier,
            path: "/oauth"
        ) else {
            throw NativeSocialAuthError.callbackRejected
        }
        if URLComponents(url: callbackURL, resolvingAgainstBaseURL: false)?.queryItems?.contains(where: {
            ["error", "error_code", "error_description"].contains($0.name)
        }) == true {
            throw NativeSocialAuthError.callbackRejected
        }

        let session = try await client.auth.session(from: callbackURL)
        let authenticatedUser = try await client.auth.user()
        guard session.user.id == authenticatedUser.id else {
            throw NativeSocialAuthError.userMismatch
        }
    }
}

@MainActor
private final class OAuthSessionPresenter: NSObject, ASWebAuthenticationPresentationContextProviding {
    static let shared = OAuthSessionPresenter()

    private var activeSession: ASWebAuthenticationSession?

    func authenticate(_ authorizationURL: URL, callbackURLScheme: String) async throws -> URL {
        guard activeSession == nil else { throw NativeSocialAuthError.couldNotStartSession }

        return try await withCheckedThrowingContinuation { continuation in
            let authenticationSession = ASWebAuthenticationSession(
                url: authorizationURL,
                callbackURLScheme: callbackURLScheme
            ) { [weak self] callbackURL, error in
                Task { @MainActor in
                    self?.activeSession = nil
                    if let callbackURL {
                        continuation.resume(returning: callbackURL)
                    } else if let error {
                        let cocoaError = error as NSError
                        if cocoaError.domain == ASWebAuthenticationSessionError.errorDomain,
                           cocoaError.code == ASWebAuthenticationSessionError.Code.canceledLogin.rawValue {
                            continuation.resume(throwing: CancellationError())
                        } else {
                            continuation.resume(throwing: error)
                        }
                    } else {
                        continuation.resume(throwing: CancellationError())
                    }
                }
            }
            authenticationSession.presentationContextProvider = self
            authenticationSession.prefersEphemeralWebBrowserSession = false
            activeSession = authenticationSession
            guard authenticationSession.start() else {
                activeSession = nil
                continuation.resume(throwing: NativeSocialAuthError.couldNotStartSession)
                return
            }
        }
    }

    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows)
            .first(where: \.isKeyWindow) ?? UIWindow()
    }
}
