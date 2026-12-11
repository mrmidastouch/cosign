import AuthenticationServices
import CryptoKit
import Foundation
import Supabase
import UIKit

private struct NativeYouTubeStartRequest: Encodable, Sendable {
    enum Action: String {
        case standard = "start"
        case campaignPost = "start_campaign_post"
        case reconnect = "start_reconnect"
    }

    let action: Action
    let dealID: UUID?
    let connectionID: UUID?

    private enum CodingKeys: String, CodingKey {
        case action
        case dealID = "deal_id"
        case connectionID = "connection_id"
    }

    static let standard = NativeYouTubeStartRequest(action: .standard, dealID: nil, connectionID: nil)

    static func campaignPost(dealID: UUID) -> NativeYouTubeStartRequest {
        NativeYouTubeStartRequest(action: .campaignPost, dealID: dealID, connectionID: nil)
    }

    static func reconnect(connectionID: UUID) -> NativeYouTubeStartRequest {
        NativeYouTubeStartRequest(action: .reconnect, dealID: nil, connectionID: connectionID)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(action.rawValue, forKey: .action)
        if let dealID { try container.encode(dealID, forKey: .dealID) }
        if let connectionID { try container.encode(connectionID, forKey: .connectionID) }
    }
}

private struct NativeYouTubeStartResponse: Decodable {
    let ok: Bool
    let state: String
    let expires_at: String
    let authorization_url: String
    let callback_scheme: String
    let scopes: [String]
}

private struct NativeYouTubeStateRequest: Encodable, Sendable {
    let action: String
    let state: String
}

private struct NativeYouTubeSelectionRequest: Encodable, Sendable {
    let action: String
    let state: String
    let channel_id: String
}

private struct NativeYouTubeChannelListRequest: Encodable, Sendable {
    let action = "list_channels"
    let state: String
}

struct NativeYouTubeChannelCandidate: Codable, Equatable, Identifiable, Sendable {
    let channel_id: String
    let display_name: String

    var id: String { channel_id }

    var isValid: Bool {
        let channelRange = NSRange(channel_id.startIndex..<channel_id.endIndex, in: channel_id)
        let display = display_name.trimmingCharacters(in: .whitespacesAndNewlines)
        return channelRange.length > 0 && channelRange.length <= 64
            && channel_id.range(of: "^[A-Za-z0-9_-]+$", options: .regularExpression) != nil
            && !display.isEmpty && display.count <= 120
    }
}

struct NativeYouTubePendingChannelSelection: Equatable, Identifiable, Sendable {
    let state: String
    let ownerID: UUID
    let channels: [NativeYouTubeChannelCandidate]
    var savedAuthorization: NativeYouTubeSavedAuthorization? = nil

    var id: String { state }
}

private struct NativeYouTubeRecoveryParameters: Encodable {
    let p_state_hash: String
    let p_creator_user_id: UUID
}

private struct NativeYouTubeRecoveryOptions: Decodable {
    let status: String
    let channels: [NativeYouTubeChannelCandidate]?
}

private struct NativeYouTubeChannelListResponse: Decodable {
    let ok: Bool
    let channels: [NativeYouTubeChannelCandidate]
}

private struct NativeYouTubeDisconnectRequest: Encodable, Sendable {
    let action = "disconnect"
    let connection_id: UUID
}

private struct NativeYouTubeConnectionReceipt: Decodable {
    let id: UUID
    let platform: String
    let display_handle: String?
    let state: String
    let ownership_verified_at: String?
}

private struct NativeYouTubeCompleteResponse: Decodable {
    let ok: Bool
    let connection: NativeYouTubeConnectionReceipt

    var isVerified: Bool {
        NativeYouTubeConnectionPolicy.acceptsConnectionReceipt(
            ok: ok, platform: connection.platform, state: connection.state,
            verifiedAt: connection.ownership_verified_at
        )
    }
}

private struct NativeYouTubeDisconnectResponse: Decodable {
    struct Connection: Decodable {
        let id: UUID
        let state: String
    }

    let ok: Bool
    let connection: Connection
    let provider_revocation: String
}

private struct NativeYouTubeFunctionError: Decodable {
    let error: String?
}

enum NativeYouTubeConnectionOutcome: Equatable {
    case connected(UUID)
    case cancelled
    case chooseChannel(NativeYouTubePendingChannelSelection)
    case channelRequired
    case selectedChannelUnavailable
    case completionUnconfirmed
    case selectionMismatch
    case selectionUnconfirmed
    case signInRequired
    case providerSetupRequired
    case unavailable
    case failed

    var confirmedConnectionID: UUID? {
        if case .connected(let id) = self { return id }
        return nil
    }

    var selectionRecoveryMessage: String? {
        switch self {
        case .selectionMismatch:
            "This authorization connected a different YouTube channel. Review your connected accounts."
        case .selectionUnconfirmed:
            "Cosign couldn’t confirm the connection. Check your connected accounts before trying again."
        default:
            nil
        }
    }
}

enum NativeYouTubeDisconnectionOutcome: Equatable {
    case revoked
    case manualRevocation
    case signInRequired
    case unavailable
    case failed
}

@MainActor
enum NativeYouTubeConnectionService {
    private static var standardAuthorizationInProgress = false

    @MainActor
    private struct StandardSession {
        let session: Session
        let identity: EmailRecoverySessionPolicy.Identity
        let backendURL: URL

        var ownerID: UUID { identity.ownerID }
        var isCurrent: Bool {
            !Task.isCancelled && EmailAuthService.activeRecoveryIdentity == identity
                && CosignBackend.authBackendURL == backendURL
        }
    }

    static var isConfigured: Bool {
        NativeYouTubeConnectionPolicy.linkingEnabled(
            info: Bundle.main.infoDictionary ?? [:],
            bundleIdentifier: Bundle.main.bundleIdentifier
        )
    }

    static var isPerformanceConfigured: Bool {
        NativeYouTubeConnectionPolicy.performanceEnabled(
            info: Bundle.main.infoDictionary ?? [:],
            bundleIdentifier: Bundle.main.bundleIdentifier
        )
    }

    static var isCampaignPostSyncConfigured: Bool {
        NativeYouTubeConnectionPolicy.campaignPostSyncEnabled(
            info: Bundle.main.infoDictionary ?? [:],
            bundleIdentifier: Bundle.main.bundleIdentifier
        )
    }

    static func connect(expectedOwnerID: UUID? = nil) async -> NativeYouTubeConnectionOutcome {
        await connect(startRequest: .standard, expectedOwnerID: expectedOwnerID)
    }

    static func connect(forCampaignDealID dealID: UUID, expectedOwnerID: UUID) async -> NativeYouTubeConnectionOutcome {
        await connect(startRequest: .campaignPost(dealID: dealID), expectedOwnerID: expectedOwnerID)
    }

    static func reconnect(
        connectionID: UUID, expectedSession: EmailRecoverySessionPolicy.Identity
    ) async -> NativeYouTubeConnectionOutcome {
        await connect(startRequest: .reconnect(connectionID: connectionID),
                      expectedOwnerID: expectedSession.ownerID, expectedSession: expectedSession)
    }

    private static func connect(
        startRequest: NativeYouTubeStartRequest,
        expectedOwnerID: UUID? = nil,
        expectedSession: EmailRecoverySessionPolicy.Identity? = nil
    ) async -> NativeYouTubeConnectionOutcome {
        guard isConfigured,
              let callbackScheme = Bundle.main.bundleIdentifier,
              let redirectURI = NativeYouTubeConnectionPolicy.backendRedirectURI(
                info: Bundle.main.infoDictionary ?? [:]
              ) else { return .unavailable }
        let authClient: SupabaseClient
        do { authClient = try CosignBackend.client } catch { return .unavailable }
        guard let session = try? await authClient.auth.session else {
            return authClient.auth.currentSession == nil ? .signInRequired : .failed
        }
        let ownerID = session.user.id
        if let expectedOwnerID {
            guard ownerID == expectedOwnerID,
                  authClient.auth.currentSession?.user.id == expectedOwnerID else { return .signInRequired }
        }
        if let expectedSession {
            guard EmailAuthService.recoveryIdentity(session) == expectedSession,
                  EmailAuthService.activeRecoveryIdentity == expectedSession else { return .signInRequired }
        }
        let standard: StandardSession?
        if startRequest.action != .campaignPost {
            guard !standardAuthorizationInProgress else { return .completionUnconfirmed }
            guard let context = standardSession(for: session) else { return .signInRequired }
            standard = context
            standardAuthorizationInProgress = true
        } else {
            standard = nil
        }
        defer {
            if standard != nil { standardAuthorizationInProgress = false }
        }
        if let standard, let recovered = await resumeAuthorization(in: standard) {
            if let expected = startRequest.connectionID {
                if case .chooseChannel = recovered { return .completionUnconfirmed }
                if let resolved = recovered.confirmedConnectionID, resolved != expected { return .selectionMismatch }
            }
            return recovered
        }
        if let standard, !standard.isCurrent { return .signInRequired }
        let requestClient: SupabaseClient
        do { requestClient = try CosignBackend.client(accessToken: session.accessToken) }
        catch { return .failed }

        do {
            let start: NativeYouTubeStartResponse = try await requestClient.functions.invoke(
                "youtube-connection", options: .init(body: startRequest)
            )
            guard let attempt = NativeYouTubeConnectionPolicy.validatedAttempt(
                ok: start.ok,
                state: start.state,
                expiresAt: start.expires_at,
                authorizationURL: start.authorization_url,
                callbackScheme: start.callback_scheme,
                expectedCallbackScheme: callbackScheme,
                expectedRedirectURI: redirectURI,
                scopes: start.scopes
            ) else {
                if isValidState(start.state) { await cancel(client: requestClient, state: start.state) }
                return .unavailable
            }
            let identity = EmailAuthService.recoveryIdentity(session)
            guard EmailAuthService.activeRecoveryIdentity == identity else {
                await cancel(client: requestClient, state: attempt.state)
                return .signInRequired
            }
            let saved: NativeYouTubeSavedAuthorization?
            if let standard, let sessionID = standard.identity.sessionID, standard.isCurrent {
                let authorization = NativeYouTubeSavedAuthorization(
                    state: attempt.state, expiresAt: attempt.expiresAt, sessionID: sessionID,
                    expectedConnectionID: startRequest.connectionID
                )
                do {
                    try NativeYouTubeSavedAuthorizationStore.save(
                        authorization, ownerID: standard.ownerID, backendURL: standard.backendURL
                    )
                } catch {
                    await cancel(client: requestClient, state: attempt.state)
                    return .completionUnconfirmed
                }
                saved = authorization
            } else if standard != nil {
                await cancel(client: requestClient, state: attempt.state)
                return .signInRequired
            } else {
                saved = nil
            }
            let result = await finishAuthorization(
                state: attempt.state, authorizationURL: attempt.authorizationURL,
                callbackScheme: callbackScheme, session: session, client: requestClient,
                canRecoverChannelOptions: startRequest.action == .standard,
                expectedConnectionID: startRequest.connectionID
            )
            guard let saved, let standard else { return result }
            guard standard.isCurrent else { return Task.isCancelled ? .cancelled : .signInRequired }
            if result == .failed { return await resumeAuthorization(in: standard) ?? result }
            return settle(result, authorization: saved, in: standard)
        } catch is CancellationError {
            return .cancelled
        } catch let FunctionsError.httpError(_, data) {
            guard authClient.auth.currentSession?.user.id == ownerID else { return .signInRequired }
            if let standard, !standard.isCurrent { return .signInRequired }
            let error = try? JSONDecoder().decode(NativeYouTubeFunctionError.self, from: data)
            switch NativeYouTubeConnectionPolicy.startFailure(errorCode: error?.error) {
            case .signInRequired: return .signInRequired
            case .providerSetupRequired: return .providerSetupRequired
            case .failed: return .failed
            }
        } catch {
            guard authClient.auth.currentSession?.user.id == ownerID else { return .signInRequired }
            if let standard, !standard.isCurrent { return .signInRequired }
            return .failed
        }
    }

    static func resumeStandardAuthorization(expectedOwnerID: UUID) async -> NativeYouTubeConnectionOutcome? {
        guard isConfigured, !standardAuthorizationInProgress,
              let session = try? await CosignBackend.client.auth.session,
              !standardAuthorizationInProgress,
              let standard = standardSession(for: session), standard.ownerID == expectedOwnerID else { return nil }
        return await resumeAuthorization(in: standard)
    }

    static func discardStandardAuthorization(expectedOwnerID: UUID) async -> Bool {
        guard !standardAuthorizationInProgress,
              let session = try? await CosignBackend.client.auth.session,
              !standardAuthorizationInProgress,
              let standard = standardSession(for: session), standard.ownerID == expectedOwnerID else { return false }
        do {
            try NativeYouTubeSavedAuthorizationStore.discard(
                ownerID: standard.ownerID, backendURL: standard.backendURL
            )
            return true
        } catch { return false }
    }

    private static func standardSession(for session: Session) -> StandardSession? {
        let identity = EmailAuthService.recoveryIdentity(session)
        guard identity.sessionID != nil, let backendURL = CosignBackend.authBackendURL else { return nil }
        let standard = StandardSession(session: session, identity: identity, backendURL: backendURL)
        return standard.isCurrent ? standard : nil
    }

    private static func loadAuthorization(in standard: StandardSession) throws -> NativeYouTubeSavedAuthorization? {
        guard let saved = try NativeYouTubeSavedAuthorizationStore.load(
            ownerID: standard.ownerID, backendURL: standard.backendURL
        ) else { return nil }
        let now = Date()
        if saved.sessionID != standard.identity.sessionID || saved.recoveryDeadline <= now
            || saved.expiresAt.timeIntervalSince(now) > 12 * 60 {
            try NativeYouTubeSavedAuthorizationStore.clear(
                saved, ownerID: standard.ownerID, backendURL: standard.backendURL
            )
            return nil
        }
        return saved
    }

    private static func resumeAuthorization(in standard: StandardSession) async -> NativeYouTubeConnectionOutcome? {
        guard standard.isCurrent else { return .signInRequired }
        let authorization: NativeYouTubeSavedAuthorization?
        do { authorization = try loadAuthorization(in: standard) } catch { return .completionUnconfirmed }
        guard let authorization else { return nil }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 3
        configuration.timeoutIntervalForResource = 3
        let network = URLSession(configuration: configuration)
        defer { network.finishTasksAndInvalidate() }
        guard let client = try? CosignBackend.client(accessToken: standard.session.accessToken, session: network) else {
            return .completionUnconfirmed
        }
        if let choice = authorization.choice {
            let result = await readSelectionReceipt(choice, state: authorization.state, client: client)
            guard standard.isCurrent else { return .signInRequired }
            guard stillSaved(authorization, in: standard) else { return .completionUnconfirmed }
            if let result, result.confirmedConnectionID != nil || result == .selectionMismatch {
                return settle(result, authorization: authorization, in: standard)
            }
            if result == .providerSetupRequired || result == .signInRequired { return .completionUnconfirmed }
            return .chooseChannel(.init(
                state: authorization.state, ownerID: standard.ownerID, channels: [choice],
                savedAuthorization: authorization
            ))
        }

        let hash = SHA256.hash(data: Data(authorization.state.utf8)).map { String(format: "%02x", $0) }.joined()
        let parameters = NativeYouTubeRecoveryParameters(p_state_hash: hash, p_creator_user_id: standard.ownerID)
        let completion: NativeYouTubeConnectionReceipt? = try? await client
            .rpc("get_youtube_oauth_completion", params: parameters).execute().value
        guard standard.isCurrent else { return .signInRequired }
        guard stillSaved(authorization, in: standard) else { return .completionUnconfirmed }
        if let completion, NativeYouTubeConnectionPolicy.acceptsConnectionReceipt(
            ok: true, platform: completion.platform, state: completion.state, verifiedAt: completion.ownership_verified_at
        ) {
            let outcome = reconnectReceipt(completion.id, expectedConnectionID: authorization.expectedConnectionID)
            return settle(outcome, authorization: authorization, in: standard)
        }
        guard authorization.expectedConnectionID == nil else { return .completionUnconfirmed }
        // The Edge list_channels action revokes expired grants. The existing
        // owner-scoped RPC only reads, including when its selection has expired.
        let options: NativeYouTubeRecoveryOptions? = try? await client
            .rpc("get_youtube_oauth_channel_options", params: parameters).execute().value
        guard standard.isCurrent else { return .signInRequired }
        guard stillSaved(authorization, in: standard) else { return .completionUnconfirmed }
        if options?.status == "ready", let channels = options?.channels, (2...200).contains(channels.count),
           Set(channels.map(\.channel_id)).count == channels.count, channels.allSatisfy(\.isValid) {
            return .chooseChannel(.init(
                state: authorization.state, ownerID: standard.ownerID, channels: channels,
                savedAuthorization: authorization
            ))
        }
        return .completionUnconfirmed
    }

    private static func stillSaved(_ authorization: NativeYouTubeSavedAuthorization, in standard: StandardSession) -> Bool {
        (try? loadAuthorization(in: standard)) == authorization
    }

    private static func settle(
        _ result: NativeYouTubeConnectionOutcome, authorization: NativeYouTubeSavedAuthorization,
        in standard: StandardSession
    ) -> NativeYouTubeConnectionOutcome {
        guard standard.isCurrent else { return .signInRequired }
        if case .chooseChannel(var selection) = result {
            selection.savedAuthorization = authorization
            return .chooseChannel(selection)
        }
        switch result {
        case .connected, .cancelled, .channelRequired, .selectedChannelUnavailable, .selectionMismatch, .unavailable:
            try? NativeYouTubeSavedAuthorizationStore.clear(
                authorization, ownerID: standard.ownerID, backendURL: standard.backendURL
            )
        default:
            break
        }
        return result
    }

    private static func readSelectionReceipt(
        _ choice: NativeYouTubeChannelCandidate, state: String, client: SupabaseClient
    ) async -> NativeYouTubeConnectionOutcome? {
        do {
            let receipt: NativeYouTubeCompleteResponse = try await client.functions.invoke(
                "youtube-connection",
                options: .init(body: NativeYouTubeSelectionRequest(
                    action: "selection_receipt", state: state, channel_id: choice.channel_id
                ))
            )
            if receipt.isVerified { return .connected(receipt.connection.id) }
        } catch let FunctionsError.httpError(_, data) {
            let error = try? JSONDecoder().decode(NativeYouTubeFunctionError.self, from: data)
            if error?.error == "selection_mismatch" { return .selectionMismatch }
            if error?.error == "auth_required" { return .signInRequired }
            if error?.error == "provider_not_configured" { return .providerSetupRequired }
        } catch {}
        return nil
    }

    private static func finishAuthorization(
        state: String, authorizationURL: URL, callbackScheme: String, session: Session,
        client: SupabaseClient, canRecoverChannelOptions: Bool, expectedConnectionID: UUID? = nil
    ) async -> NativeYouTubeConnectionOutcome {
        let identity = EmailAuthService.recoveryIdentity(session)
        let result: String?
        do {
            let callback = try await YouTubeOAuthSessionPresenter.shared.authenticate(
                authorizationURL, callbackURLScheme: callbackScheme
            )
            result = NativeYouTubeConnectionPolicy.callbackResult(
                callback, expectedState: state, expectedScheme: callbackScheme
            )
        } catch {
            result = nil
        }

        guard EmailAuthService.activeRecoveryIdentity == identity else {
            await cancel(client: client, state: state)
            return .signInRequired
        }
        if Task.isCancelled {
            if !canRecoverChannelOptions && expectedConnectionID == nil { await cancel(client: client, state: state) }
            return .cancelled
        }
        if result == "cancelled" {
            await cancel(client: client, state: state)
            return .cancelled
        }
        switch result {
        case "channel_required": return .channelRequired
        case "selected_channel_unavailable": return .selectedChannelUnavailable
        case "failed": return .failed
        default: break
        }

        // The provider can commit an authorization before iOS gets the callback.
        // Read the original attempt before offering another authorization.
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 2.5
        configuration.timeoutIntervalForResource = 2.5
        let receiptSession = URLSession(configuration: configuration)
        defer { receiptSession.finishTasksAndInvalidate() }
        guard let receiptClient = try? CosignBackend.client(accessToken: session.accessToken, session: receiptSession) else {
            return .completionUnconfirmed
        }
        let checkOptions = canRecoverChannelOptions && (result == "multiple_channels" || result == nil)
        for delay in [0, 350] {
            if delay > 0 {
                do { try await Task.sleep(for: .milliseconds(delay)) }
                catch { return .cancelled }
            }
            guard !Task.isCancelled else { return .cancelled }
            guard EmailAuthService.activeRecoveryIdentity == identity else { return .signInRequired }
            let completion: NativeYouTubeCompleteResponse? = try? await receiptClient.functions.invoke(
                "youtube-connection",
                options: .init(body: NativeYouTubeStateRequest(action: "complete", state: state))
            )
            guard !Task.isCancelled else { return .cancelled }
            guard EmailAuthService.activeRecoveryIdentity == identity else { return .signInRequired }
            if let completion, completion.isVerified {
                return reconnectReceipt(completion.connection.id, expectedConnectionID: expectedConnectionID)
            }

            if checkOptions {
                let options: NativeYouTubeChannelListResponse? = try? await receiptClient.functions.invoke(
                    "youtube-connection", options: .init(body: NativeYouTubeChannelListRequest(state: state))
                )
                guard !Task.isCancelled else { return .cancelled }
                guard EmailAuthService.activeRecoveryIdentity == identity else { return .signInRequired }
                if let options, options.ok, (2...200).contains(options.channels.count),
                   Set(options.channels.map(\.channel_id)).count == options.channels.count,
                   options.channels.allSatisfy(\.isValid) {
                    return .chooseChannel(NativeYouTubePendingChannelSelection(
                        state: state, ownerID: identity.ownerID, channels: options.channels
                    ))
                }
            }
        }
        return .completionUnconfirmed
    }

    private static func reconnectReceipt(
        _ actualConnectionID: UUID, expectedConnectionID: UUID?
    ) -> NativeYouTubeConnectionOutcome {
        if let expectedConnectionID, actualConnectionID != expectedConnectionID { return .selectionMismatch }
        return .connected(actualConnectionID)
    }

    static func selectChannel(
        _ channel: NativeYouTubeChannelCandidate,
        in selection: NativeYouTubePendingChannelSelection
    ) async -> NativeYouTubeConnectionOutcome {
        guard isConfigured, channel.isValid, selection.channels.contains(channel), isValidState(selection.state) else {
            return .failed
        }
        let authClient: SupabaseClient
        do { authClient = try CosignBackend.client } catch { return .unavailable }
        guard let session = try? await authClient.auth.session else {
            return authClient.auth.currentSession == nil ? .signInRequired : .failed
        }
        let identity = EmailAuthService.recoveryIdentity(session)
        guard session.user.id == selection.ownerID,
              EmailAuthService.activeRecoveryIdentity == identity else { return .signInRequired }
        let tracksStandard = selection.savedAuthorization != nil
        if tracksStandard {
            guard !standardAuthorizationInProgress else { return .selectionUnconfirmed }
            standardAuthorizationInProgress = true
        }
        defer {
            if tracksStandard { standardAuthorizationInProgress = false }
        }
        let requestClient: SupabaseClient
        do { requestClient = try CosignBackend.client(accessToken: session.accessToken) }
        catch { return .failed }
        let tracked: (StandardSession, NativeYouTubeSavedAuthorization)?
        if let original = selection.savedAuthorization {
            guard let standard = standardSession(for: session),
                  standard.identity.sessionID == original.sessionID else { return .signInRequired }
            do {
                guard let current = try loadAuthorization(in: standard),
                      current.state == original.state, current.state == selection.state,
                      let chosen = current.choosing(channel) else { return .selectionUnconfirmed }
                if current.choice != nil {
                    let receipt = await readSelectionReceipt(channel, state: current.state, client: requestClient)
                    guard standard.isCurrent else { return .signInRequired }
                    if let receipt { return settle(receipt, authorization: current, in: standard) }
                } else {
                    try NativeYouTubeSavedAuthorizationStore.save(
                        chosen, replacing: current, ownerID: standard.ownerID, backendURL: standard.backendURL
                    )
                }
                tracked = (standard, chosen)
            } catch { return .selectionUnconfirmed }
        } else {
            tracked = nil
        }
        guard !Task.isCancelled, EmailAuthService.activeRecoveryIdentity == identity else { return .signInRequired }
        let result = await finishChannelSelection(
            channel, state: selection.state, identity: identity, client: requestClient
        )
        if let (standard, chosen) = tracked { return settle(result, authorization: chosen, in: standard) }
        return result
    }

    private static func finishChannelSelection(
        _ channel: NativeYouTubeChannelCandidate, state: String,
        identity: EmailRecoverySessionPolicy.Identity, client: SupabaseClient
    ) async -> NativeYouTubeConnectionOutcome {
        do {
            let completion: NativeYouTubeCompleteResponse = try await client.functions.invoke(
                "youtube-connection",
                options: .init(body: NativeYouTubeSelectionRequest(
                    action: "select_channel", state: state, channel_id: channel.channel_id
                ))
            )
            guard !Task.isCancelled, EmailAuthService.activeRecoveryIdentity == identity else { return .signInRequired }
            if completion.isVerified { return .connected(completion.connection.id) }
        } catch let FunctionsError.httpError(_, data) {
            guard !Task.isCancelled, EmailAuthService.activeRecoveryIdentity == identity else { return .signInRequired }
            let error = try? JSONDecoder().decode(NativeYouTubeFunctionError.self, from: data)
            if error?.error == "provider_not_configured" { return .providerSetupRequired }
            if error?.error == "auth_required" { return .signInRequired }
            if error?.error == "selection_mismatch" { return .selectionMismatch }
            if error?.error == "channel_selection_expired" { return .unavailable }
        } catch {
            // The write can commit before its response reaches the phone.
        }

        guard !Task.isCancelled, EmailAuthService.activeRecoveryIdentity == identity else { return .signInRequired }
        let receipt = await readSelectionReceipt(channel, state: state, client: client)
        guard !Task.isCancelled, EmailAuthService.activeRecoveryIdentity == identity else { return .signInRequired }
        return receipt ?? .selectionUnconfirmed
    }

    @discardableResult
    static func cancelChannelSelection(
        _ selection: NativeYouTubePendingChannelSelection
    ) async -> Bool {
        let authClient: SupabaseClient
        do { authClient = try CosignBackend.client } catch { return false }
        guard let session = try? await authClient.auth.session,
              session.user.id == selection.ownerID else { return false }
        let requestClient: SupabaseClient
        do { requestClient = try CosignBackend.client(accessToken: session.accessToken) }
        catch { return false }
        guard let original = selection.savedAuthorization else {
            await cancel(client: requestClient, state: selection.state)
            return true
        }
        guard !standardAuthorizationInProgress else { return false }
        standardAuthorizationInProgress = true
        defer { standardAuthorizationInProgress = false }
        guard let standard = standardSession(for: session),
              standard.identity.sessionID == original.sessionID,
              let current = try? loadAuthorization(in: standard), current == original,
              current.choice == nil, current.state == selection.state,
              await cancel(client: requestClient, state: current.state), standard.isCurrent else { return false }
        return settle(.cancelled, authorization: current, in: standard) == .cancelled
    }

    static func disconnect(
        _ connection: CreatorAccountSettingsConnection,
        expectedSession: EmailRecoverySessionPolicy.Identity
    ) async -> NativeYouTubeDisconnectionOutcome {
        guard !Task.isCancelled, expectedSession.sessionID != nil else { return .signInRequired }
        guard connection.platform == .youtube,
              connection.state != .disconnected, connection.state != .revoked else { return .unavailable }
        let authClient: SupabaseClient
        do { authClient = try CosignBackend.client } catch { return .unavailable }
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
        do { requestClient = try CosignBackend.client(accessToken: session.accessToken) }
        catch { return sessionIsCurrent() ? .failed : .signInRequired }
        guard sessionIsCurrent() else { return .signInRequired }

        do {
            let result: NativeYouTubeDisconnectResponse = try await requestClient.functions.invoke(
                "youtube-connection",
                options: .init(body: NativeYouTubeDisconnectRequest(connection_id: connection.connection_id))
            )
            guard sessionIsCurrent() else { return .signInRequired }
            guard result.ok, result.connection.id == connection.connection_id,
                  result.connection.state == "disconnected" else { return .failed }
            switch result.provider_revocation {
            case "revoked": return .revoked
            case "manual": return .manualRevocation
            default: return .failed
            }
        } catch let FunctionsError.httpError(_, data) {
            guard sessionIsCurrent() else { return .signInRequired }
            let error = try? JSONDecoder().decode(NativeYouTubeFunctionError.self, from: data)
            if error?.error == "auth_required" { return .signInRequired }
            if error?.error == "provider_not_configured"
                || error?.error == "connection_unavailable"
                || error?.error == "disconnect_unavailable" {
                return .unavailable
            }
            return .failed
        } catch {
            return sessionIsCurrent() ? .failed : .signInRequired
        }
    }

    @discardableResult
    private static func cancel(client: SupabaseClient, state: String) async -> Bool {
        let response: NativeYouTubeCancelAcknowledgement? = try? await client.functions.invoke(
            "youtube-connection",
            options: .init(body: NativeYouTubeStateRequest(action: "cancel", state: state))
        )
        return response?.ok == true
    }

    private static func isValidState(_ value: String) -> Bool {
        let range = NSRange(value.startIndex..<value.endIndex, in: value)
        return NativeYouTubeConnectionPolicy.statePattern.firstMatch(in: value, range: range)?.range == range
    }
}

private struct NativeYouTubeCancelAcknowledgement: Decodable {
    let ok: Bool
}

@MainActor
private final class YouTubeOAuthSessionPresenter: NSObject, ASWebAuthenticationPresentationContextProviding {
    static let shared = YouTubeOAuthSessionPresenter()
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

                let session = ASWebAuthenticationSession(url: authorizationURL, callbackURLScheme: callbackURLScheme) {
                    [weak self] callbackURL, error in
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
