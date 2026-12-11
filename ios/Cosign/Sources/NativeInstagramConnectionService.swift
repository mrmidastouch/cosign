import AuthenticationServices
import CryptoKit
import Foundation
import os
import Security
import Supabase
import SwiftUI
import UIKit

private struct NativeInstagramStartRequest: Encodable, Sendable {
    let action = "start"
    let surface = "ios"
}

private struct NativeInstagramStartResponse: Decodable {
    let ok: Bool
    let state: String
    let expires_at: String
    let authorization_url: String
    let callback_scheme: String
}

private struct NativeInstagramCancelRequest: Encodable, Sendable {
    let action = "cancel"
    let state: String
}

private struct NativeInstagramCompletionParameters: Encodable {
    let p_state_hash: String
}

private struct NativeInstagramCompletionReceipt: Decodable {
    enum Status: String, Decodable {
        case pending
        case processing
        case completed
        case unavailable
    }

    let status: Status
}

private struct NativeInstagramDisconnectRequest: Encodable, Sendable {
    let action = "disconnect"
    let connection_id: UUID
}

private struct NativeInstagramDisconnectResponse: Decodable {
    struct Connection: Decodable {
        let id: UUID
        let state: String
    }

    let ok: Bool
    let connection: Connection
    let provider_revocation: String
}

private struct NativeInstagramFunctionError: Decodable {
    let error: String?
}

enum NativeInstagramConnectionOutcome: Equatable {
    case connected
    case recoveredConnection
    case completionUnconfirmed
    case cancelled
    case signInRequired
    case unavailable
    case failed
}

@MainActor
private struct NativeInstagramSetupKeychain {
    let ownerID: UUID
    let backendURL: URL

    private enum StorageError: Error { case unavailable }

    private var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "com.cosign.instagram-authorization-recovery",
         kSecAttrAccount as String: "\(backendURL.absoluteString):\(ownerID.uuidString.lowercased())"]
    }

    func load() throws -> NativeInstagramSavedAuthorization? {
        var request = query
        request[kSecMatchLimit as String] = kSecMatchLimitOne
        request[kSecReturnData as String] = true
        var item: CFTypeRef?
        let status = SecItemCopyMatching(request as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = item as? Data else { throw StorageError.unavailable }
        return try JSONDecoder().decode(NativeInstagramSavedAuthorization.self, from: data)
    }

    func save(_ authorization: NativeInstagramSavedAuthorization) throws {
        var item = query
        item[kSecValueData as String] = try JSONEncoder().encode(authorization)
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        guard SecItemAdd(item as CFDictionary, nil) == errSecSuccess else { throw StorageError.unavailable }
    }

    func clear(_ authorization: NativeInstagramSavedAuthorization) throws {
        guard try load() == authorization else { return }
        try discard()
    }

    func discard() throws {
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw StorageError.unavailable }
    }
}

@MainActor
enum NativeInstagramConnectionService {
    private static var panelOperationInProgress = false

    static var isConfigured: Bool {
        NativeInstagramConnectionPolicy.linkingEnabled(
            info: Bundle.main.infoDictionary ?? [:],
            bundleIdentifier: Bundle.main.bundleIdentifier
        )
    }

    static func connect(
        expectedOwnerID: UUID? = nil,
        rememberForRecovery: Bool = false
    ) async -> NativeInstagramConnectionOutcome {
        if rememberForRecovery && panelOperationInProgress { return .completionUnconfirmed }
        if rememberForRecovery { panelOperationInProgress = true }
        defer { if rememberForRecovery { panelOperationInProgress = false } }
        guard isConfigured,
              let appID = Bundle.main.infoDictionary?["InstagramAppID"] as? String,
              let configID = Bundle.main.infoDictionary?["InstagramConfigID"] as? String,
              let callbackScheme = Bundle.main.bundleIdentifier,
              let redirectURI = instagramRedirectURI() else {
            return .unavailable
        }

        let authClient: SupabaseClient
        do {
            authClient = try CosignBackend.client
        } catch {
            return .unavailable
        }
        guard let session = try? await authClient.auth.session else {
            return authClient.auth.currentSession == nil ? .signInRequired : .failed
        }
        if let expectedOwnerID {
            guard session.user.id == expectedOwnerID,
                  authClient.auth.currentSession?.user.id == expectedOwnerID else { return .signInRequired }
        }
        let identity = EmailAuthService.recoveryIdentity(session)
        let keychain: NativeInstagramSetupKeychain?
        if rememberForRecovery {
            guard expectedOwnerID == session.user.id, identity.sessionID != nil,
                  EmailAuthService.activeRecoveryIdentity == identity,
                  let backendURL = CosignBackend.authBackendURL else { return .signInRequired }
            let store = NativeInstagramSetupKeychain(ownerID: session.user.id, backendURL: backendURL)
            if let outcome = await resolveSavedSetup(in: store, session: session) {
                return outcome == .connected ? .recoveredConnection : outcome
            }
            guard !Task.isCancelled, EmailAuthService.activeRecoveryIdentity == identity else {
                return .signInRequired
            }
            keychain = store
        } else {
            keychain = nil
        }
        let requestClient: SupabaseClient
        do {
            requestClient = try CosignBackend.client(accessToken: session.accessToken)
        } catch {
            return .failed
        }

        var attempt: NativeInstagramConnectionAttempt?
        var saved: NativeInstagramSavedAuthorization?
        var keepSavedSetup = false
        defer {
            if !Task.isCancelled, EmailAuthService.activeRecoveryIdentity == identity,
               !keepSavedSetup, let keychain, let saved { try? keychain.clear(saved) }
        }
        do {
            let start: NativeInstagramStartResponse = try await requestClient.functions.invoke(
                "instagram-connection",
                options: .init(body: NativeInstagramStartRequest())
            )
            let validationFailure = NativeInstagramConnectionPolicy.attemptValidationFailure(
                ok: start.ok,
                state: start.state,
                expiresAt: start.expires_at,
                authorizationURL: start.authorization_url,
                callbackScheme: start.callback_scheme,
                appID: appID,
                configID: configID,
                expectedCallbackScheme: callbackScheme,
                expectedRedirectURI: redirectURI
            )
            guard let validated = NativeInstagramConnectionPolicy.validatedAttempt(
                ok: start.ok,
                state: start.state,
                expiresAt: start.expires_at,
                authorizationURL: start.authorization_url,
                callbackScheme: start.callback_scheme,
                appID: appID,
                configID: configID,
                expectedCallbackScheme: callbackScheme,
                expectedRedirectURI: redirectURI
            ) else {
                let failureCode = validationFailure?.rawValue ?? "validation_inconsistent"
                Logger(
                    subsystem: Bundle.main.bundleIdentifier ?? "com.join-cosign.ios",
                    category: "InstagramConnection"
                ).error("Start response rejected: \(failureCode, privacy: .public)")
                if NativeInstagramConnectionPolicy.isValidState(start.state) {
                    await cancel(client: requestClient, state: start.state)
                }
                return .unavailable
            }
            attempt = validated
            guard EmailAuthService.activeRecoveryIdentity == identity else {
                await cancel(client: requestClient, state: validated.state)
                return .signInRequired
            }
            if let keychain, let sessionID = identity.sessionID {
                let authorization = NativeInstagramSavedAuthorization(
                    stateHash: hashState(validated.state), expiresAt: validated.expiresAt, sessionID: sessionID
                )
                do { try keychain.save(authorization) } catch {
                    await cancel(client: requestClient, state: validated.state)
                    return .failed
                }
                saved = authorization
            }
            let callbackURL = try await InstagramOAuthSessionPresenter.shared.authenticate(
                validated.authorizationURL,
                callbackURLScheme: callbackScheme
            )
            try Task.checkCancellation()
            guard EmailAuthService.activeRecoveryIdentity == identity else {
                await cancel(client: requestClient, state: validated.state)
                return .signInRequired
            }
            let disposition = NativeInstagramConnectionPolicy.authorizationDisposition(
                callbackURL: callbackURL,
                expectedState: validated.state,
                expectedScheme: callbackScheme
            )
            switch disposition {
            case .connected:
                return .connected
            case .cancelled:
                return .cancelled
            case .failed, .invalid:
                if let result = await recoverCompletion(
                    of: validated, session: session, preservePending: saved != nil
                ) {
                    keepSavedSetup = result == .completionUnconfirmed
                    return result
                }
                if !Task.isCancelled, EmailAuthService.activeRecoveryIdentity == identity,
                   NativeInstagramConnectionPolicy.shouldCancelAttempt(after: disposition) {
                    await cancel(client: requestClient, state: validated.state)
                }
                return .failed
            }
        } catch is CancellationError {
            if Task.isCancelled, saved != nil {
                keepSavedSetup = true
                return .completionUnconfirmed
            }
            if let attempt {
                if let result = await recoverCompletion(of: attempt, session: session) {
                    keepSavedSetup = result == .completionUnconfirmed
                    return result
                }
                if !Task.isCancelled, EmailAuthService.activeRecoveryIdentity == identity {
                    await cancel(client: requestClient, state: attempt.state)
                }
            }
            return .cancelled
        } catch let FunctionsError.httpError(_, data) {
            if let attempt { await cancel(client: requestClient, state: attempt.state) }
            guard EmailAuthService.activeRecoveryIdentity == identity else { return .signInRequired }
            let error = try? JSONDecoder().decode(NativeInstagramFunctionError.self, from: data)
            switch error?.error {
            case "auth_required": return .signInRequired
            case "provider_not_configured": return .unavailable
            default: return .failed
            }
        } catch {
            if let attempt {
                if let result = await recoverCompletion(
                    of: attempt, session: session, preservePending: saved != nil
                ) {
                    keepSavedSetup = result == .completionUnconfirmed
                    return result
                }
                if !Task.isCancelled, EmailAuthService.activeRecoveryIdentity == identity {
                    await cancel(client: requestClient, state: attempt.state)
                }
            }
            guard EmailAuthService.activeRecoveryIdentity == identity else { return .signInRequired }
            return .failed
        }
    }

    static func resumeSavedSetup(expectedOwnerID: UUID) async -> NativeInstagramConnectionOutcome? {
        guard isConfigured, let client = try? CosignBackend.client,
              let identity = EmailAuthService.activeRecoveryIdentity, identity.ownerID == expectedOwnerID,
              let backendURL = CosignBackend.authBackendURL else { return nil }
        let keychain = NativeInstagramSetupKeychain(ownerID: expectedOwnerID, backendURL: backendURL)
        do { guard try keychain.load() != nil else { return nil } } catch { return .completionUnconfirmed }
        guard !panelOperationInProgress else { return .completionUnconfirmed }
        panelOperationInProgress = true
        defer { panelOperationInProgress = false }
        guard let session = try? await client.auth.session else { return .completionUnconfirmed }
        guard !Task.isCancelled, EmailAuthService.recoveryIdentity(session) == identity else { return .signInRequired }
        return await resolveSavedSetup(in: keychain, session: session)
    }

    static func discardSavedSetup(expectedOwnerID: UUID) -> Bool {
        guard isConfigured, !panelOperationInProgress,
              let identity = EmailAuthService.activeRecoveryIdentity, identity.ownerID == expectedOwnerID,
              identity.sessionID != nil, let backendURL = CosignBackend.authBackendURL else { return false }
        do {
            try NativeInstagramSetupKeychain(ownerID: expectedOwnerID, backendURL: backendURL).discard()
            return true
        } catch { return false }
    }

    private static func resolveSavedSetup(
        in keychain: NativeInstagramSetupKeychain, session: Session
    ) async -> NativeInstagramConnectionOutcome? {
        let identity = EmailAuthService.recoveryIdentity(session)
        guard !Task.isCancelled, EmailAuthService.activeRecoveryIdentity == identity else { return .signInRequired }
        do {
            guard let authorization = try keychain.load() else { return nil }
            guard authorization.canRecover(sessionID: identity.sessionID) else {
                try keychain.clear(authorization)
                return nil
            }
            let outcome = await readCompletion(
                stateHash: authorization.stateHash, session: session, preservePending: true
            )
            guard !Task.isCancelled, EmailAuthService.activeRecoveryIdentity == identity else { return .signInRequired }
            if outcome == nil || outcome == .connected { try keychain.clear(authorization) }
            return outcome
        } catch {
            return .completionUnconfirmed
        }
    }

    private static func hashState(_ state: String) -> String {
        SHA256.hash(data: Data(state.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    private static func recoverCompletion(
        of attempt: NativeInstagramConnectionAttempt, session: Session, preservePending: Bool = false
    ) async -> NativeInstagramConnectionOutcome? {
        await readCompletion(stateHash: hashState(attempt.state), session: session, preservePending: preservePending)
    }

    private static func readCompletion(
        stateHash: String, session: Session, preservePending: Bool = false
    ) async -> NativeInstagramConnectionOutcome? {
        guard !Task.isCancelled else { return nil }
        let identity = EmailAuthService.recoveryIdentity(session)
        guard identity.sessionID != nil else { return nil }
        guard EmailAuthService.activeRecoveryIdentity == identity else { return .signInRequired }
        let parameters = NativeInstagramCompletionParameters(p_state_hash: stateHash)
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 2.5
        configuration.timeoutIntervalForResource = 2.5
        let receiptSession = URLSession(configuration: configuration)
        defer { receiptSession.finishTasksAndInvalidate() }
        guard let client = try? CosignBackend.client(accessToken: session.accessToken, session: receiptSession) else {
            return .completionUnconfirmed
        }

        var unresolved = false
        for delay in [0, 300, 900] {
            if delay > 0 {
                do { try await Task.sleep(for: .milliseconds(delay)) }
                catch { return nil }
            }
            guard !Task.isCancelled else { return nil }
            guard EmailAuthService.activeRecoveryIdentity == identity else { return .signInRequired }
            do {
                let receipt: NativeInstagramCompletionReceipt = try await client
                    .rpc("get_my_instagram_ios_oauth_completion", params: parameters)
                    .execute().value
                guard !Task.isCancelled else { return nil }
                guard EmailAuthService.activeRecoveryIdentity == identity else { return .signInRequired }
                switch receipt.status {
                case .completed: return .connected
                case .processing: unresolved = true
                case .pending: unresolved = preservePending
                case .unavailable: return nil
                }
            } catch let error as PostgrestError where error.code == "PGRST202" {
                guard !Task.isCancelled else { return nil }
                guard EmailAuthService.activeRecoveryIdentity == identity else { return .signInRequired }
                return preservePending ? .completionUnconfirmed : nil
            } catch {
                unresolved = true
            }
        }
        guard !Task.isCancelled else { return nil }
        guard EmailAuthService.activeRecoveryIdentity == identity else { return .signInRequired }
        return unresolved ? .completionUnconfirmed : nil
    }

    static func disconnect(
        _ connection: CreatorAccountSettingsConnection,
        expectedSession: EmailRecoverySessionPolicy.Identity
    ) async -> NativeInstagramDisconnectionOutcome {
        guard !Task.isCancelled, expectedSession.sessionID != nil else { return .signInRequired }
        guard NativeInstagramConnectionPolicy.canDisconnect(
            platform: connection.platform.rawValue,
            state: connection.state.rawValue
        ) else { return .unavailable }
        let authClient: SupabaseClient
        do {
            authClient = try CosignBackend.client
        } catch {
            return .unavailable
        }
        func sessionIsCurrent() -> Bool {
            !Task.isCancelled && authClient.auth.currentSession.map(EmailAuthService.recoveryIdentity) == expectedSession
        }

        guard sessionIsCurrent() else { return .signInRequired }
        guard let session = try? await authClient.auth.session else {
            return sessionIsCurrent() ? .failed : .signInRequired
        }
        guard EmailAuthService.recoveryIdentity(session) == expectedSession,
              sessionIsCurrent() else { return .signInRequired }
        let requestClient: SupabaseClient
        do {
            requestClient = try CosignBackend.client(accessToken: session.accessToken)
        } catch {
            return sessionIsCurrent() ? .failed : .signInRequired
        }
        guard sessionIsCurrent() else { return .signInRequired }

        do {
            let response: NativeInstagramDisconnectResponse = try await requestClient.functions.invoke(
                "instagram-connection",
                options: .init(body: NativeInstagramDisconnectRequest(
                    connection_id: connection.connection_id
                ))
            )
            guard sessionIsCurrent() else { return .signInRequired }
            guard response.ok else { return .failed }
            return NativeInstagramConnectionPolicy.disconnectionReceipt(
                expectedConnectionID: connection.connection_id,
                returnedConnectionID: response.connection.id,
                state: response.connection.state,
                providerRevocation: response.provider_revocation
            ) ?? .failed
        } catch let FunctionsError.httpError(_, data) {
            guard sessionIsCurrent() else { return .signInRequired }
            let error = try? JSONDecoder().decode(NativeInstagramFunctionError.self, from: data)
            switch error?.error {
            case "auth_required": return .signInRequired
            case "provider_not_configured", "connection_unavailable": return .unavailable
            default: return .failed
            }
        } catch {
            guard sessionIsCurrent() else { return .signInRequired }
            return .failed
        }
    }

    private static func cancel(client: SupabaseClient, state: String) async {
        let _: NativeInstagramCancelAcknowledgement? = try? await client.functions.invoke(
            "instagram-connection",
            options: .init(body: NativeInstagramCancelRequest(state: state))
        )
    }

    private static func instagramRedirectURI() -> String? {
        guard let backendURL = Bundle.main.infoDictionary?["COSIGN_SUPABASE_URL"] as? String,
              let backend = URL(string: backendURL),
              backend.scheme == "https", let host = backend.host,
              !host.isEmpty, backend.user == nil, backend.password == nil,
              backend.path.isEmpty || backend.path == "/",
              backend.query == nil, backend.fragment == nil else {
            return nil
        }
        return "https://\(host)/functions/v1/instagram-connection/callback"
    }
}

private struct NativeInstagramCancelAcknowledgement: Decodable {
    let ok: Bool
}

@MainActor
private final class InstagramOAuthSessionPresenter: NSObject,
    ASWebAuthenticationPresentationContextProviding {
    static let shared = InstagramOAuthSessionPresenter()

    private var activeSession: ASWebAuthenticationSession?
    private var pendingContinuation: CheckedContinuation<URL, Error>?
    private var activeAttemptID: UUID?
    private var presentationWindow: ASPresentationAnchor?

    func authenticate(_ authorizationURL: URL, callbackURLScheme: String) async throws -> URL {
        guard !Task.isCancelled else { throw CancellationError() }
        guard activeAttemptID == nil,
              pendingContinuation == nil,
              activeSession == nil,
              let window = foregroundPresentationWindow() else {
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

                let session = ASWebAuthenticationSession(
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
                session.presentationContextProvider = self
                session.prefersEphemeralWebBrowserSession = false
                activeSession = session
                guard session.start() else {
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

struct CreatorInstagramConnectionPanel: View {
    let appearance: CosignAppearance
    var connectionStatus: CreatorSocialConnectionStatus = .unavailable
    var needsReconnect = false
    let expectedOwnerID: UUID?
    let onConnected: @MainActor (_ allowProviderRefresh: Bool) async -> Void

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.scenePhase) private var scenePhase
    @State private var connecting = false
    @State private var recovering = false
    @State private var displayedSession: EmailRecoverySessionPolicy.Identity?
    @State private var outcome: NativeInstagramConnectionOutcome?

    private var dark: Bool {
        appearance == .dark || (appearance == .system && colorScheme == .dark)
    }
    private var ink: Color { dark ? CosignTheme.darkInk : CosignTheme.ink }
    private var muted: Color { dark ? CosignTheme.darkMuted : CosignTheme.muted }
    private var accent: Color { dark ? CosignTheme.darkAppearanceAccent : CosignTheme.appearanceAccent }
    private var configured: Bool { NativeInstagramConnectionService.isConfigured }
    private var hasConnectedAccount: Bool { connectionStatus.isConnected || outcome == .connected }
    private var statusNeedsConfirmation: Bool {
        !connectionStatus.isResolved && outcome != .connected
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Image(systemName: needsReconnect ? "exclamationmark.circle" : (hasConnectedAccount ? "checkmark.circle.fill" : "camera"))
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(accent)
                    .frame(width: 36, height: 36)
                    .background(accent.opacity(dark ? 0.2 : 0.1), in: RoundedRectangle(cornerRadius: 12))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(headingTitle)
                        .font(.subheadline.weight(.semibold)).foregroundStyle(ink)
                    if connectionStatus == .disconnected && !hasConnectedAccount {
                        Text("Connect to verify ownership and show your Instagram profile and post counts.")
                            .font(.footnote).foregroundStyle(muted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 8)
            }

            if configured && !statusNeedsConfirmation {
                Text(needsReconnect
                    ? "Choose the affected Instagram account during Meta sign-in to restore read access."
                    : "Choose the professional Instagram account(s) during Meta sign-in. Cosign reads profile and media; posting and private messages stay off.")
                    .font(.footnote)
                    .foregroundStyle(muted)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("creator.instagram.account-selection-guidance")
            }

            actionControl
                .disabled(expectedOwnerID == nil)

            if configured && outcome == .completionUnconfirmed {
                Button("Discard saved Instagram setup", action: discardRecovery)
                    .font(.footnote.weight(.semibold))
                    .frame(minHeight: 44)
                    .disabled(connecting || recovering)
            }

            if statusNeedsConfirmation || (outcome != nil && outcome != .connected) {
                Text(statusMessage)
                    .font(.caption)
                    .foregroundStyle(outcome == .failed ? (dark ? CosignTheme.darkErrorInk : CosignTheme.errorInk) : muted)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.updatesFrequently)
            }
        }
        .padding(14)
        .background(
            dark ? CosignTheme.darkSurface : CosignTheme.softSurface,
            in: RoundedRectangle(cornerRadius: 18, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(CosignTheme.contentBorderStyle(isDark: dark), lineWidth: 1)
        }
        .task(id: expectedOwnerID) {
            guard let expectedOwnerID, let client = try? CosignBackend.client else { return }
            for await _ in client.auth.authStateChanges {
                guard !Task.isCancelled else { return }
                let identity = EmailAuthService.activeRecoveryIdentity
                let current = identity?.ownerID == expectedOwnerID ? identity : nil
                guard current != displayedSession else { continue }
                displayedSession = current
                outcome = nil
                await restoreSetup()
            }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { Task { await restoreSetup() } }
        }
        .onChange(of: connectionStatus) { _, status in
            guard status.isResolved, outcome != .completionUnconfirmed else { return }
            outcome = nil
        }
    }

    private var headingTitle: String {
        if needsReconnect { return "Instagram access needs attention" }
        if hasConnectedAccount { return "Instagram connected" }
        switch connectionStatus {
        case .checking: return "Checking Instagram status…"
        case .unavailable: return "Instagram status unavailable"
        case .disconnected: return "Connect Instagram"
        case .connected: return "Instagram connected"
        }
    }

    @ViewBuilder
    private var actionControl: some View {
        if configured && (outcome == .completionUnconfirmed || recovering) {
            Button { Task { await restoreSetup() } } label: {
                Label(recovering ? "Checking Instagram setup…" : "Check Instagram connection",
                      systemImage: "arrow.clockwise")
                    .font(.footnote.weight(.semibold))
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            }
            .buttonStyle(.plain)
            .foregroundStyle(accent)
            .disabled(connecting || recovering)
        } else if statusNeedsConfirmation || outcome == .unavailable {
            actionLabel
                .foregroundStyle(muted)
                .background(dark ? CosignTheme.darkSoftSurface : CosignTheme.softSurface,
                            in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(dark ? CosignTheme.darkSoftBorder : CosignTheme.softBorder, lineWidth: 1)
                }
                .accessibilityElement(children: .combine)
                .accessibilityHint(
                    outcome == .unavailable
                        ? "Instagram sign-in is unavailable until Meta setup and provider access are ready."
                        : connectionStatus == .checking
                            ? "Wait for Cosign to check your saved Instagram connection."
                            : "Refresh account settings before connecting another Instagram account."
                )
        } else if configured {
            Button {
                Task { await connect() }
            } label: {
                actionLabel
            }
            .buttonStyle(.plain)
            .foregroundStyle(.white)
            .background(accent, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .disabled(connecting)
            .accessibilityHint(needsReconnect
                ? "Opens Meta sign-in so you can restore Instagram read access."
                : hasConnectedAccount
                    ? "Opens Meta sign-in so you can choose another Instagram account to connect."
                    : "Opens Meta sign-in so you can choose a professional Instagram account to connect.")
        } else {
            actionLabel
                .foregroundStyle(ink)
                .background(dark ? CosignTheme.darkSoftSurface : CosignTheme.softSurface,
                            in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(dark ? CosignTheme.darkSoftBorder : CosignTheme.softBorder, lineWidth: 1)
                }
                .accessibilityElement(children: .combine)
                .accessibilityHint("Instagram linking is unavailable until Meta Unified Login setup and provider access are ready.")
        }
    }

    private var actionLabel: some View {
        HStack(spacing: 9) {
            if connecting {
                ProgressView().controlSize(.small).tint(.white)
            } else if connectionStatus == .checking {
                ProgressView().controlSize(.small).tint(muted)
            } else if connectionStatus == .unavailable {
                Image(systemName: "exclamationmark.circle").accessibilityHidden(true)
            } else if outcome == .unavailable {
                Image(systemName: "lock.fill").accessibilityHidden(true)
            } else if !configured {
                Image(systemName: hasConnectedAccount ? "checkmark.circle.fill" : "lock.fill")
                    .accessibilityHidden(true)
            } else {
                Image(systemName: "link.badge.plus").accessibilityHidden(true)
            }
            Text(connecting ? "Opening Meta…"
                 : statusNeedsConfirmation
                    ? (connectionStatus == .checking
                        ? "Checking account status…"
                        : "Refresh account status to connect")
                 : !configured ? (hasConnectedAccount && !needsReconnect ? "Adding accounts is off" : "Instagram sign-in is off")
                 : outcome == .unavailable ? "Sign-in unavailable"
                 : outcome == .failed ? "Try again"
                 : needsReconnect ? "Reconnect Instagram"
                 : hasConnectedAccount ? "Add another account"
                 : "Connect Instagram")
                .font(.footnote.weight(.semibold))
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            if configured && !connecting && !statusNeedsConfirmation && outcome != .unavailable {
                Image(systemName: "arrow.up.right")
                    .font(.caption.weight(.bold)).accessibilityHidden(true)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 44)
        .padding(.horizontal, 14)
        .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private var statusMessage: String {
        if statusNeedsConfirmation && outcome != .completionUnconfirmed {
            return connectionStatus == .checking
                ? "Checking Cosign for an existing Instagram account."
                : "Instagram status couldn’t be confirmed. Refresh account settings before connecting."
        }
        if hasConnectedAccount && !configured {
            return "Your verified Instagram connection remains active."
        }
        if let outcome {
            return switch outcome {
            case .connected, .recoveredConnection: "Your Instagram account is connected to Cosign."
            case .completionUnconfirmed: "Cosign couldn’t confirm the saved Instagram setup."
            case .cancelled: "Instagram sign-in was cancelled. Your accounts are unchanged."
            case .signInRequired: "Sign in again before connecting Instagram."
            case .unavailable: "Instagram linking is unavailable until Meta Unified Login setup and provider access are ready."
            case .failed: "Instagram couldn’t be connected. Choose Try again to reopen sign-in."
            }
        }
        if hasConnectedAccount { return "Your Instagram account is connected to Cosign." }
        if configured {
            return "Cosign requests the basic professional-account permission for ownership and current profile counters. It does not publish content or read private messages."
        }
        return "Instagram linking is pending Meta Unified Login setup and provider access."
    }

    @MainActor
    private func connect() async {
        guard !connecting, !recovering, configured, let expectedOwnerID,
              let identity = EmailAuthService.activeRecoveryIdentity, identity.ownerID == expectedOwnerID else { return }
        connecting = true
        outcome = nil
        defer { connecting = false }
        let result = await NativeInstagramConnectionService.connect(
            expectedOwnerID: expectedOwnerID, rememberForRecovery: true
        )
        guard !Task.isCancelled, EmailAuthService.activeRecoveryIdentity == identity else { return }
        outcome = result == .recoveredConnection ? .connected : result
        if outcome == .connected { await onConnected(result == .connected) }
    }

    @MainActor
    private func restoreSetup() async {
        guard !connecting, !recovering, configured, let expectedOwnerID,
              let identity = EmailAuthService.activeRecoveryIdentity, identity.ownerID == expectedOwnerID else { return }
        recovering = true
        defer { recovering = false }
        let result = await NativeInstagramConnectionService.resumeSavedSetup(expectedOwnerID: expectedOwnerID)
        guard !Task.isCancelled, EmailAuthService.activeRecoveryIdentity == identity else { return }
        if let result { outcome = result }
        else if outcome == .completionUnconfirmed { outcome = nil }
        if result == .connected { await onConnected(false) }
    }

    @MainActor
    private func discardRecovery() {
        guard let expectedOwnerID,
              NativeInstagramConnectionService.discardSavedSetup(expectedOwnerID: expectedOwnerID) else { return }
        outcome = nil
    }
}
