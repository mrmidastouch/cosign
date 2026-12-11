import CryptoKit
import Foundation
import Security
import Supabase
import TikTokOpenAuthSDK

private struct NativeTikTokStartRequest: Encodable, Sendable {
    let action: String
    let surface = "ios"
    let targetConnectionID: UUID?

    private enum CodingKeys: String, CodingKey {
        case action
        case surface
        case targetConnectionID = "target_connection_id"
    }

    init(action: String = "start", targetConnectionID: UUID? = nil) {
        self.action = action
        self.targetConnectionID = targetConnectionID
    }
}

private struct NativeTikTokStartResponse: Decodable {
    let ok: Bool
    let state: String
    let expires_at: String
    let client_key: String
    let redirect_uri: String
    let scopes: [String]
    let target_connection_id: UUID?
}

private struct NativeTikTokCompleteRequest: Encodable, Sendable {
    let action = "complete"
    let surface = "ios"
    let state: String
    let code: String
    let code_verifier: String
}

private struct NativeTikTokCancelRequest: Encodable, Sendable {
    let action = "cancel"
    let state: String
}

private struct NativeTikTokDisconnectRequest: Encodable, Sendable {
    let action = "disconnect"
    let connection_id: UUID
}

private struct NativeTikTokConnectionReceipt: Decodable {
    let id: UUID
    let platform: String
    let display_handle: String?
    let provider_display_name: String?
    let state: String
    let ownership_verified_at: String?
}

private struct NativeTikTokCompleteResponse: Decodable {
    let ok: Bool
    let connection: NativeTikTokConnectionReceipt
}

private struct NativeTikTokCompletionReceiptParameters: Encodable {
    let p_state_hash: String
    let p_expected_scopes: [String]
    let p_expected_target_connection_id: UUID?
}

private struct NativeTikTokCompletionReceipt: Decodable {
    let status: String
    let connection_id: UUID?
}

private struct NativeTikTokFunctionError: Decodable {
    let error: String?
}

private struct NativeTikTokCallbackValues: Sendable {
    let errorCode: Int
    let state: String?
    let requestID: String?
    let code: String?
    let codeVerifier: String
}

/// Bridges TikTok's callback API to async code while making task cancellation
/// and a late provider callback race safe. The first terminal result wins.
private final class NativeTikTokCallbackContinuation: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<NativeTikTokCallbackValues, Never>?
    private var pendingResult: NativeTikTokCallbackValues?
    private var isFinished = false

    func install(_ continuation: CheckedContinuation<NativeTikTokCallbackValues, Never>) {
        lock.lock()
        if isFinished {
            let result = pendingResult ?? NativeTikTokCallbackValues(
                errorCode: Int.min,
                state: nil,
                requestID: nil,
                code: nil,
                codeVerifier: ""
            )
            pendingResult = nil
            lock.unlock()
            continuation.resume(returning: result)
        } else {
            self.continuation = continuation
            lock.unlock()
        }
    }

    func finish(with result: NativeTikTokCallbackValues) {
        lock.lock()
        guard !isFinished else {
            lock.unlock()
            return
        }
        isFinished = true
        let continuation = self.continuation
        self.continuation = nil
        if continuation == nil { pendingResult = result }
        lock.unlock()
        continuation?.resume(returning: result)
    }
}

enum NativeTikTokConnectionOutcome: Equatable {
    case connected(connectionID: UUID)
    case recoveredConnection(connectionID: UUID)
    case cancelled
    case signInRequired
    case unavailable
    case accountMismatch
    case completionUnconfirmed
    case failed
}

@MainActor
private struct NativeTikTokSetupKeychain {
    let ownerID: UUID
    let backendURL: URL
    let scope: NativeTikTokSetupScope

    private enum StorageError: Error { case unavailable }

    private var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "com.cosign.tiktok-completion-recovery",
         kSecAttrAccount as String: "\(backendURL.absoluteString):\(ownerID.uuidString.lowercased()):\(scope.key)"]
    }

    func load() throws -> NativeTikTokSavedCompletion? {
        var request = query
        request[kSecMatchLimit as String] = kSecMatchLimitOne
        request[kSecReturnData as String] = true
        var item: CFTypeRef?
        let result = SecItemCopyMatching(request as CFDictionary, &item)
        if result == errSecItemNotFound { return nil }
        guard result == errSecSuccess, let data = item as? Data else { throw StorageError.unavailable }
        return try JSONDecoder().decode(NativeTikTokSavedCompletion.self, from: data)
    }

    func save(_ attempt: NativeTikTokSavedCompletion) throws {
        var request = query
        request[kSecValueData as String] = try JSONEncoder().encode(attempt)
        request[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        guard SecItemAdd(request as CFDictionary, nil) == errSecSuccess else { throw StorageError.unavailable }
    }

    func clear(_ attempt: NativeTikTokSavedCompletion) throws {
        guard try load() == attempt else { return }
        try discard()
    }

    func discard() throws {
        let result = SecItemDelete(query as CFDictionary)
        guard result == errSecSuccess || result == errSecItemNotFound else { throw StorageError.unavailable }
    }
}

@MainActor
enum NativeTikTokConnectionService {
    private static var operationInProgress = false
    static var isConfigured: Bool {
        NativeTikTokConnectionPolicy.linkingEnabled(
            info: Bundle.main.infoDictionary ?? [:],
            bundleIdentifier: Bundle.main.bundleIdentifier
        )
    }

    static var isPerformanceConfigured: Bool {
        NativeTikTokConnectionPolicy.performanceLinkingEnabled(
            info: Bundle.main.infoDictionary ?? [:],
            bundleIdentifier: Bundle.main.bundleIdentifier
        )
    }

    static func connect(expectedOwnerID: UUID? = nil) async -> NativeTikTokConnectionOutcome {
        await connect(scope: .profile, expectedOwnerID: expectedOwnerID)
    }

    static func connectForPerformance(
        targetConnectionID: UUID? = nil, campaignDealID: UUID? = nil, expectedOwnerID: UUID? = nil
    ) async -> NativeTikTokConnectionOutcome {
        await connect(
            scope: campaignDealID.map(NativeTikTokSetupScope.campaign) ?? .performance,
            targetConnectionID: targetConnectionID,
            expectedOwnerID: expectedOwnerID
        )
    }

    private static func connect(
        scope: NativeTikTokSetupScope,
        targetConnectionID: UUID? = nil,
        expectedOwnerID: UUID? = nil
    ) async -> NativeTikTokConnectionOutcome {
        guard configured(for: scope), scope.permitsTarget(targetConnectionID),
              let backendURL = CosignBackend.authBackendURL,
              let configuredClientKey = Bundle.main.infoDictionary?["TikTokClientKey"] as? String else {
            return .unavailable
        }
        guard !operationInProgress else { return .completionUnconfirmed }
        operationInProgress = true
        defer { operationInProgress = false }
        let action = scope == .profile ? "start" : "start_performance"
        let expectedScopes = scope.scopes

        let authClient: SupabaseClient
        do {
            authClient = try CosignBackend.client
        } catch {
            return .unavailable
        }
        guard let startingSession = authClient.auth.currentSession else { return .signInRequired }
        let identity = EmailAuthService.recoveryIdentity(startingSession)
        guard let sessionID = identity.sessionID else { return .signInRequired }
        guard let session = try? await authClient.auth.session else {
            return authClient.auth.currentSession == nil ? .signInRequired : .failed
        }
        let ownerID = session.user.id
        guard EmailAuthService.recoveryIdentity(session) == identity else { return .signInRequired }
        if let expectedOwnerID {
            guard ownerID == expectedOwnerID,
                  authClient.auth.currentSession?.user.id == expectedOwnerID else { return .signInRequired }
        }
        guard sessionIsCurrent(identity, on: authClient) else { return .signInRequired }
        let keychain = NativeTikTokSetupKeychain(ownerID: ownerID, backendURL: backendURL, scope: scope)
        do {
            if let previous = try keychain.load() {
                if previous.canResume(in: scope, sessionID: sessionID) {
                    guard previous.targetConnectionID == targetConnectionID else { return .completionUnconfirmed }
                    return await resolveSavedSetup(previous, keychain: keychain, identity: identity, authClient: authClient)
                } else {
                    try keychain.clear(previous)
                }
            }
        } catch { return .completionUnconfirmed }
        guard !Task.isCancelled, sessionIsCurrent(identity, on: authClient) else { return .signInRequired }
        let requestClient: SupabaseClient
        do {
            requestClient = try CosignBackend.client(accessToken: session.accessToken)
        } catch {
            return .failed
        }

        var attempt: NativeTikTokConnectionAttempt?
        do {
            let start: NativeTikTokStartResponse = try await requestClient.functions.invoke(
                "tiktok-connection",
                options: .init(body: NativeTikTokStartRequest(
                    action: action,
                    targetConnectionID: targetConnectionID
                ))
            )
            guard let validated = NativeTikTokConnectionPolicy.validatedAttempt(
                ok: start.ok,
                state: start.state,
                expiresAt: start.expires_at,
                clientKey: start.client_key,
                configuredClientKey: configuredClientKey,
                redirectURI: start.redirect_uri,
                scopes: start.scopes,
                expectedScopes: expectedScopes
            ), start.target_connection_id == targetConnectionID else {
                if NativeTikTokConnectionPolicy.isValidState(start.state) {
                    await cancel(client: requestClient, state: start.state)
                }
                return .unavailable
            }
            attempt = validated
            guard !Task.isCancelled, sessionIsCurrent(identity, on: authClient) else {
                await cancel(client: requestClient, state: validated.state)
                return .signInRequired
            }

            let authRequest = TikTokAuthRequest(
                scopes: Set(validated.scopes),
                redirectURI: validated.redirectURI
            )
            authRequest.state = validated.state
            let expectedRequestID = authRequest.requestID
            let verifier = authRequest.pkce.codeVerifier
            let callbackGate = NativeTikTokCallbackContinuation()
            let callback = await withTaskCancellationHandler {
                await withCheckedContinuation {
                    (continuation: CheckedContinuation<NativeTikTokCallbackValues, Never>) in
                    callbackGate.install(continuation)
                    let started = authRequest.send { response in
                        let values: NativeTikTokCallbackValues
                        if let response = response as? TikTokAuthResponse {
                            values = NativeTikTokCallbackValues(
                                errorCode: response.errorCode.rawValue,
                                state: response.state,
                                requestID: response.requestID,
                                code: response.authCode,
                                codeVerifier: verifier
                            )
                        } else {
                            values = NativeTikTokCallbackValues(
                                errorCode: Int.min,
                                state: nil,
                                requestID: nil,
                                code: nil,
                                codeVerifier: verifier
                            )
                        }
                        callbackGate.finish(with: values)
                    }
                    if !started {
                        callbackGate.finish(with: NativeTikTokCallbackValues(
                            errorCode: Int.min,
                            state: nil,
                            requestID: nil,
                            code: nil,
                            codeVerifier: verifier
                        ))
                    }
                }
            } onCancel: {
                callbackGate.finish(with: NativeTikTokCallbackValues(
                    errorCode: -2,
                    state: nil,
                    requestID: nil,
                    code: nil,
                    codeVerifier: verifier
                ))
            }

            if Task.isCancelled {
                await cancel(client: requestClient, state: validated.state)
                return .cancelled
            }

            let disposition = NativeTikTokConnectionPolicy.authorizationDisposition(
                errorCode: callback.errorCode,
                expectedState: validated.state,
                actualState: callback.state,
                expectedRequestID: expectedRequestID,
                actualRequestID: callback.requestID,
                code: callback.code,
                codeVerifier: callback.codeVerifier
            )
            switch disposition {
            case .cancelled:
                await cancel(client: requestClient, state: validated.state)
                return .cancelled
            case let .authorized(code, codeVerifier):
                guard let active = try? await authClient.auth.session, !Task.isCancelled,
                      EmailAuthService.recoveryIdentity(active) == identity, sessionIsCurrent(identity, on: authClient) else {
                    await cancel(client: requestClient, state: validated.state)
                    return .signInRequired
                }
                let completion = NativeTikTokSavedCompletion(
                    stateHash: SHA256.hash(data: Data(validated.state.utf8)).map { String(format: "%02x", $0) }.joined(),
                    scope: scope, targetConnectionID: targetConnectionID, sessionID: sessionID, savedAt: Date()
                )
                let completionClient: SupabaseClient
                do {
                    completionClient = try CosignBackend.client(accessToken: active.accessToken)
                    try keychain.save(completion)
                } catch {
                    await cancel(client: requestClient, state: validated.state)
                    return .failed
                }
                let result = await completeAuthorization(
                    NativeTikTokCompleteRequest(
                        state: validated.state,
                        code: code,
                        code_verifier: codeVerifier
                    ),
                    saved: completion, identity: identity,
                    authClient: authClient, requestClient: completionClient
                )
                if !Task.isCancelled, sessionIsCurrent(identity, on: authClient),
                   result != .completionUnconfirmed, result != .signInRequired {
                    try? keychain.clear(completion)
                }
                return result
            case .rejected, .invalid:
                await cancel(client: requestClient, state: validated.state)
                return .failed
            }
        } catch is CancellationError {
            if let attempt {
                await cancel(client: requestClient, state: attempt.state)
            }
            return .cancelled
        } catch let FunctionsError.httpError(_, data) {
            guard sessionIsCurrent(identity, on: authClient) else { return .signInRequired }
            if let attempt {
                await cancel(client: requestClient, state: attempt.state)
            }
            let error = try? JSONDecoder().decode(NativeTikTokFunctionError.self, from: data)
            switch error?.error {
            case "auth_required": return .signInRequired
            case "performance_account_mismatch": return .accountMismatch
            case "performance_target_required", "performance_target_unavailable": return .unavailable
            case "authorization_failed": return .failed
            default: return .unavailable
            }
        } catch {
            if let attempt {
                await cancel(client: requestClient, state: attempt.state)
            }
            guard sessionIsCurrent(identity, on: authClient) else { return .signInRequired }
            return .failed
        }
    }

    static func resumeSavedSetup(
        scope: NativeTikTokSetupScope, expectedOwnerID: UUID, allowedTargetIDs: Set<UUID>? = nil
    ) async -> NativeTikTokConnectionOutcome? {
        guard configured(for: scope), let backendURL = CosignBackend.authBackendURL,
              let authClient = try? CosignBackend.client,
              let session = authClient.auth.currentSession, session.user.id == expectedOwnerID else { return nil }
        let identity = EmailAuthService.recoveryIdentity(session)
        guard identity.sessionID != nil, !Task.isCancelled else { return nil }
        let keychain = NativeTikTokSetupKeychain(ownerID: expectedOwnerID, backendURL: backendURL, scope: scope)
        do {
            guard let saved = try keychain.load() else { return nil }
            guard saved.canResume(in: scope, sessionID: identity.sessionID) else {
                if !operationInProgress { try keychain.clear(saved) }
                return nil
            }
            guard !operationInProgress else { return .completionUnconfirmed }
            if case .campaign = scope {
                guard let allowedTargetIDs, !allowedTargetIDs.isEmpty else { return nil }
                guard let target = saved.targetConnectionID, allowedTargetIDs.contains(target) else {
                    try keychain.clear(saved)
                    return .failed
                }
            }
            operationInProgress = true
            defer { operationInProgress = false }
            return await resolveSavedSetup(saved, keychain: keychain, identity: identity, authClient: authClient)
        } catch {
            return .completionUnconfirmed
        }
    }

    static func discardSavedSetup(scope: NativeTikTokSetupScope, expectedOwnerID: UUID) -> Bool {
        guard configured(for: scope), !operationInProgress, let backendURL = CosignBackend.authBackendURL,
              let identity = EmailAuthService.activeRecoveryIdentity, identity.ownerID == expectedOwnerID,
              identity.sessionID != nil else { return false }
        do {
            try NativeTikTokSetupKeychain(ownerID: expectedOwnerID, backendURL: backendURL, scope: scope).discard()
            return true
        } catch { return false }
    }

    private static func resolveSavedSetup(
        _ saved: NativeTikTokSavedCompletion, keychain: NativeTikTokSetupKeychain,
        identity: EmailRecoverySessionPolicy.Identity, authClient: SupabaseClient
    ) async -> NativeTikTokConnectionOutcome {
        let outcome = await readCompletion(saved, identity: identity, authClient: authClient, delays: [0])
        guard !Task.isCancelled, sessionIsCurrent(identity, on: authClient) else { return .signInRequired }
        switch outcome {
        case .recoveredConnection, .failed:
            do { try keychain.clear(saved) } catch { return .completionUnconfirmed }
        default:
            break
        }
        return outcome
    }

    private static func completeAuthorization(
        _ request: NativeTikTokCompleteRequest, saved: NativeTikTokSavedCompletion,
        identity: EmailRecoverySessionPolicy.Identity, authClient: SupabaseClient, requestClient: SupabaseClient
    ) async -> NativeTikTokConnectionOutcome {
        guard !Task.isCancelled, sessionIsCurrent(identity, on: authClient) else { return .signInRequired }
        do {
            let response: NativeTikTokCompleteResponse = try await requestClient.functions.invoke(
                "tiktok-connection", options: .init(body: request)
            )
            guard !Task.isCancelled else { return .completionUnconfirmed }
            guard sessionIsCurrent(identity, on: authClient) else { return .signInRequired }
            if response.ok, NativeTikTokConnectionPolicy.isVerifiedTikTokConnection(
                platform: response.connection.platform, state: response.connection.state,
                ownershipVerifiedAt: response.connection.ownership_verified_at
            ) {
                if let targetConnectionID = saved.targetConnectionID, response.connection.id != targetConnectionID {
                    return .accountMismatch
                }
                return .connected(connectionID: response.connection.id)
            }
        } catch let FunctionsError.httpError(_, data) {
            guard !Task.isCancelled else { return .completionUnconfirmed }
            guard sessionIsCurrent(identity, on: authClient) else { return .signInRequired }
            let failure = try? JSONDecoder().decode(NativeTikTokFunctionError.self, from: data)
            switch failure?.error {
            case "auth_required": return .signInRequired
            case "performance_account_mismatch": return .accountMismatch
            case "provider_not_configured", "performance_target_required", "performance_target_unavailable":
                return .unavailable
            default: break
            }
        } catch {
            // A missing completion response can follow a successful commit.
        }
        let result = await readCompletion(saved, identity: identity, authClient: authClient, delays: [0, 300, 900, 1_600, 2_400])
        if case .recoveredConnection(let id) = result { return .connected(connectionID: id) }
        return result
    }

    private static func readCompletion(
        _ saved: NativeTikTokSavedCompletion, identity: EmailRecoverySessionPolicy.Identity,
        authClient: SupabaseClient, delays: [Int]
    ) async -> NativeTikTokConnectionOutcome {
        guard !Task.isCancelled, let active = try? await authClient.auth.session,
              EmailAuthService.recoveryIdentity(active) == identity,
              sessionIsCurrent(identity, on: authClient) else { return .signInRequired }
        let parameters = NativeTikTokCompletionReceiptParameters(
            p_state_hash: saved.stateHash, p_expected_scopes: saved.scope.scopes,
            p_expected_target_connection_id: saved.targetConnectionID
        )
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 2.5
        configuration.timeoutIntervalForResource = 2.5
        let receiptSession = URLSession(configuration: configuration)
        defer { receiptSession.finishTasksAndInvalidate() }
        guard let receiptClient = try? CosignBackend.client(accessToken: active.accessToken, session: receiptSession) else {
            return .completionUnconfirmed
        }
        for delay in delays {
            if delay > 0 {
                do { try await Task.sleep(for: .milliseconds(delay)) }
                catch { return .completionUnconfirmed }
            }
            guard !Task.isCancelled else { return .completionUnconfirmed }
            guard sessionIsCurrent(identity, on: authClient) else { return .signInRequired }
            do {
                let receipt: NativeTikTokCompletionReceipt = try await receiptClient
                    .rpc("get_my_tiktok_oauth_completion_receipt", params: parameters)
                    .execute().value
                guard !Task.isCancelled else { return .completionUnconfirmed }
                guard sessionIsCurrent(identity, on: authClient) else { return .signInRequired }
                switch NativeTikTokConnectionPolicy.completionDisposition(
                    status: receipt.status, connectionID: receipt.connection_id,
                    expectedTargetID: saved.targetConnectionID
                ) {
                case .connected(let id): return .recoveredConnection(connectionID: id)
                case .pending: continue
                case .failed: return .failed
                case .unconfirmed:
                    return receipt.status == "unavailable" && receipt.connection_id == nil ? .failed : .completionUnconfirmed
                }
            } catch let error as PostgrestError where error.code == "PGRST202" {
                return sessionIsCurrent(identity, on: authClient) ? .completionUnconfirmed : .signInRequired
            } catch {
                continue
            }
        }
        return .completionUnconfirmed
    }

    private static func configured(for scope: NativeTikTokSetupScope) -> Bool {
        scope == .profile ? isConfigured : isPerformanceConfigured
    }

    private static func sessionIsCurrent(_ expected: EmailRecoverySessionPolicy.Identity, on client: SupabaseClient) -> Bool {
        client.auth.currentSession.map(EmailAuthService.recoveryIdentity) == expected
    }

    private static func cancel(client: SupabaseClient, state: String) async {
        let _: NativeTikTokCancelAcknowledgement? = try? await client.functions.invoke(
            "tiktok-connection",
            options: .init(body: NativeTikTokCancelRequest(state: state))
        )
    }
}

private struct NativeTikTokCancelAcknowledgement: Decodable {
    let ok: Bool
}

private struct NativeTikTokDisconnectResponse: Decodable {
    struct Connection: Decodable {
        let id: UUID
        let state: String
    }

    let ok: Bool
    let connection: Connection
    let provider_revocation: String
}

enum NativeTikTokDisconnectionOutcome: Equatable {
    case disconnected
    case revocationPending
    case revoked
    case signInRequired
    case unavailable
    case failed
}

extension NativeTikTokConnectionService {
    static func disconnect(
        _ connection: CreatorAccountSettingsConnection,
        expectedSession: EmailRecoverySessionPolicy.Identity
    ) async -> NativeTikTokDisconnectionOutcome {
        guard !Task.isCancelled, expectedSession.sessionID != nil else { return .signInRequired }
        guard NativeTikTokConnectionPolicy.canDisconnect(
            platform: connection.platform.rawValue,
            state: connection.state.rawValue
        ) else {
            return .unavailable
        }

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
            let response: NativeTikTokDisconnectResponse = try await requestClient.functions.invoke(
                "tiktok-connection",
                options: .init(body: NativeTikTokDisconnectRequest(
                    connection_id: connection.connection_id
                ))
            )
            guard sessionIsCurrent() else { return .signInRequired }
            guard response.ok else { return .failed }
            switch NativeTikTokConnectionPolicy.disconnectionReceipt(
                expectedConnectionID: connection.connection_id,
                returnedConnectionID: response.connection.id,
                state: response.connection.state,
                providerRevocation: response.provider_revocation
            ) {
            case .disconnected: return .disconnected
            case .revocationPending: return .revocationPending
            case .revoked: return .revoked
            case .invalid: return .failed
            }
        } catch let FunctionsError.httpError(_, data) {
            guard sessionIsCurrent() else { return .signInRequired }
            let error = try? JSONDecoder().decode(NativeTikTokFunctionError.self, from: data)
            if error?.error == "auth_required" { return .signInRequired }
            if error?.error == "provider_not_configured"
                || error?.error == "connection_unavailable" {
                return .unavailable
            }
            return .failed
        } catch {
            guard sessionIsCurrent() else { return .signInRequired }
            return .failed
        }
    }
}
