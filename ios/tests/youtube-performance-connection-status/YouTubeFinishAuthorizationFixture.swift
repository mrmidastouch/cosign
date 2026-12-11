import Foundation

private struct FixtureError: Error {}

private struct FixtureUser {
    let id: UUID
}

private struct Session {
    let user: FixtureUser
    let accessToken: String
    let sessionID: UUID
}

private enum EmailRecoverySessionPolicy {
    struct Identity: Equatable {
        let ownerID: UUID
        let sessionID: UUID?
    }
}

private typealias FixtureIdentity = EmailRecoverySessionPolicy.Identity

private enum EmailAuthService {
    static var activeRecoveryIdentity: FixtureIdentity?
    static func recoveryIdentity(_ session: Session) -> FixtureIdentity {
        FixtureIdentity(ownerID: session.user.id, sessionID: session.sessionID)
    }
}

private enum FunctionsError: Error {
    case httpError(Int, Data)
}

private struct InvokeOptions {
    let body: Any
}

private enum FixtureInvocation: Equatable {
    case complete
    case listChannels
    case selectionReceipt
    case cancel
    case other
}

private final class FixtureNetwork {
    static let shared = FixtureNetwork()
    var calls: [(FixtureInvocation, String)] = []
    var choices: [String] = []
    var rpcCalls: [(String, String, UUID)] = []
    var session: Session?
    var completionData: Data?
    var channelData: Data?
    var selectionData: Data?
    var selectionError: FunctionsError?
    var swapsIdentityBeforeCompletionResponse: FixtureIdentity?
    var beforeRPCResponse: (() throws -> Void)?
}

private final class FunctionsClient {
    func invoke<T: Decodable>(_ name: String, options: InvokeOptions) async throws -> T {
        precondition(name == "youtube-connection")
        let fields = Dictionary(uniqueKeysWithValues: Mirror(reflecting: options.body).children.compactMap {
            child -> (String, String)? in
            guard let label = child.label else { return nil }
            return (label, String(describing: child.value))
        })
        let action = fields["action"] ?? ""
        let state = fields["state"] ?? ""
        let invocation: FixtureInvocation
        switch action {
        case "complete": invocation = .complete
        case "list_channels": invocation = .listChannels
        case "selection_receipt": invocation = .selectionReceipt
        case "cancel": invocation = .cancel
        default: invocation = .other
        }
        FixtureNetwork.shared.calls.append((invocation, state))
        let data: Data
        switch invocation {
        case .complete:
            if let identity = FixtureNetwork.shared.swapsIdentityBeforeCompletionResponse {
                EmailAuthService.activeRecoveryIdentity = identity
            }
            guard let response = FixtureNetwork.shared.completionData else { throw FixtureError() }
            data = response
        case .listChannels:
            guard let response = FixtureNetwork.shared.channelData else { throw FixtureError() }
            data = response
        case .selectionReceipt:
            FixtureNetwork.shared.choices.append(fields["channel_id"] ?? "")
            if let error = FixtureNetwork.shared.selectionError { throw error }
            guard let response = FixtureNetwork.shared.selectionData else { throw FixtureError() }
            data = response
        case .cancel:
            data = Data("{\"ok\":true}".utf8)
        case .other:
            throw FixtureError()
        }
        return try JSONDecoder().decode(T.self, from: data)
    }
}

@MainActor
private struct RPCRequest {
    let name: String
    let hash: String
    let ownerID: UUID

    struct Response<Value> { let value: Value }

    func execute<Value: Decodable>() async throws -> Response<Value> {
        let network = FixtureNetwork.shared
        network.rpcCalls.append((name, hash, ownerID))
        let data: Data?
        switch name {
        case "get_youtube_oauth_completion": data = network.completionData
        case "get_youtube_oauth_channel_options": data = network.channelData
        default: throw FixtureError()
        }
        try network.beforeRPCResponse?()
        return try .init(value: JSONDecoder().decode(Value.self, from: data ?? Data("null".utf8)))
    }
}

private struct AuthClient {
    var session: Session {
        get async throws {
            guard let session = FixtureNetwork.shared.session else { throw FixtureError() }
            return session
        }
    }
}

private final class SupabaseClient {
    let functions = FunctionsClient()
    let auth = AuthClient()

    @MainActor func rpc(_ name: String, params: NativeYouTubeRecoveryParameters) -> RPCRequest {
        .init(name: name, hash: params.p_state_hash, ownerID: params.p_creator_user_id)
    }
}

private enum CosignBackend {
    static var authBackendURL: URL?
    static var client: SupabaseClient { SupabaseClient() }

    static func client(accessToken: String, session: URLSession) throws -> SupabaseClient {
        precondition(!accessToken.isEmpty)
        _ = session
        return SupabaseClient()
    }
}

private final class YouTubeOAuthSessionPresenter {
    static let shared = YouTubeOAuthSessionPresenter()
    var nextResult: Result<URL, Error> = .failure(FixtureError())

    func authenticate(_ authorizationURL: URL, callbackURLScheme: String) async throws -> URL {
        _ = authorizationURL
        _ = callbackURLScheme
        return try nextResult.get()
    }
}

private typealias CFDictionary = [String: Any]
private typealias CFTypeRef = Any
private let kSecClass = "class"
private let kSecClassGenericPassword = "generic-password"
private let kSecAttrService = "service"
private let kSecAttrAccount = "account"
private let kSecValueData = "data"
private let kSecAttrAccessible = "accessibility"
private let kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly = "device-only"
private let kSecReturnData = "return-data"
private let kSecMatchLimit = "match-limit"
private let kSecMatchLimitOne = "one"
private let errSecSuccess = 0
private let errSecItemNotFound = -25_300
private let errSecDuplicateItem = -25_299

private enum Keychain {
    static var items: [String: Data] = [:]

    static func key(_ query: CFDictionary) -> String {
        (query[kSecAttrService] as! String) + "/" + (query[kSecAttrAccount] as! String)
    }
}

private func SecItemCopyMatching(_ query: CFDictionary, _ result: inout CFTypeRef?) -> Int {
    result = Keychain.items[Keychain.key(query)]
    return result == nil ? errSecItemNotFound : errSecSuccess
}

private func SecItemUpdate(_ query: CFDictionary, _ changes: CFDictionary) -> Int {
    let key = Keychain.key(query)
    guard Keychain.items[key] != nil else { return errSecItemNotFound }
    Keychain.items[key] = changes[kSecValueData] as? Data
    return errSecSuccess
}

private func SecItemAdd(_ item: CFDictionary, _ result: CFTypeRef?) -> Int {
    let key = Keychain.key(item)
    guard Keychain.items[key] == nil else { return errSecDuplicateItem }
    precondition(item[kSecAttrAccessible] as? String == kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly)
    Keychain.items[key] = item[kSecValueData] as? Data
    return errSecSuccess
}

private func SecItemDelete(_ query: CFDictionary) -> Int {
    Keychain.items.removeValue(forKey: Keychain.key(query)) == nil ? errSecItemNotFound : errSecSuccess
}

@MainActor
private enum FinishAuthorizationFixture {
    static var isConfigured = true
    private static var standardAuthorizationInProgress = false

    static func run(
        state: String,
        session: Session,
        canRecoverChannelOptions: Bool,
        expectedConnectionID: UUID? = nil
    ) async -> NativeYouTubeConnectionOutcome {
        await finishAuthorization(
            state: state,
            authorizationURL: URL(string: "https://accounts.google.com/o/oauth2/v2/auth")!,
            callbackScheme: "com.join-cosign.ios",
            session: session,
            client: SupabaseClient(),
            canRecoverChannelOptions: canRecoverChannelOptions,
            expectedConnectionID: expectedConnectionID
        )
    }

    <EXTRACTED_FINISH_AUTHORIZATION>

    <EXTRACTED_AUTHORIZATION_RECOVERY>
}

@main
private struct YouTubeFinishAuthorizationFixtureTests {
    @MainActor
    static func main() async throws {
        await droppedBrowserReturnRecoversExactReceipt()
        await reconnectReturnRequiresItsExactChannel()
        await wrongStateRecoversExactReceipt()
        await multipleChannelsReturnsOwnerPinnedOptions()
        await sessionSwapStopsReceiptRecovery()
        await ownerSwapStopsReceiptRecovery()
        await unknownCampaignReturnDoesNotRetryOrCancel()
        await explicitCancellationCancelsOnlyTheAttempt()
        await taskCancellationPreservesStandardAttempt()
        await campaignReturnChecksOnlyItsCompletionReceipt()
        print("YouTube finishAuthorization mocked return-flow acceptance passed.")
        try durableStoreKeepsExactScopeAndChoice()
        try await unchosenResumeUsesOnlyExactReadRPCs()
        try await savedReconnectDoesNotOpenChannelSelection()
        try await receiptWindowOutlivesBrowserAndThenExpires()
        try await exactChoiceResumeUsesOnlyItsReceipt()
        try await sameOwnerReplacementSessionAndBackendCannotRead()
        try await changedContextAndStaleReceiptCannotClearSavedAuthorization()
        print("YouTube durable authorization read-only recovery checks passed.")
    }

    @MainActor
    private static func reset(_ session: Session) {
        EmailAuthService.activeRecoveryIdentity = EmailAuthService.recoveryIdentity(session)
        CosignBackend.authBackendURL = backend
        Keychain.items = [:]
        FixtureNetwork.shared.session = session
        FixtureNetwork.shared.calls = []
        FixtureNetwork.shared.choices = []
        FixtureNetwork.shared.rpcCalls = []
        FixtureNetwork.shared.completionData = nil
        FixtureNetwork.shared.channelData = nil
        FixtureNetwork.shared.selectionData = nil
        FixtureNetwork.shared.selectionError = nil
        FixtureNetwork.shared.swapsIdentityBeforeCompletionResponse = nil
        FixtureNetwork.shared.beforeRPCResponse = nil
        YouTubeOAuthSessionPresenter.shared.nextResult = .failure(FixtureError())
    }

    private static let state = String(repeating: "R", count: 43)
    private static let ownerID = UUID(uuidString: "22222222-2222-4222-8222-222222222222")!
    private static let session = Session(user: FixtureUser(id: ownerID), accessToken: "session-a", sessionID: UUID())
    private static let connectionID = UUID(uuidString: "44444444-4444-4444-8444-444444444444")!
    private static let backend = URL(string: "https://staging.example.test")!
    private static let otherBackend = URL(string: "https://other.example.test")!

    private static func receipt(state: String = "connected") -> Data {
        let timestamp = ISO8601DateFormatter().string(from: Date().addingTimeInterval(-5))
        return Data("""
        {"ok":true,"connection":{"id":"\(connectionID.uuidString)","platform":"youtube","display_handle":"QA","state":"\(state)","ownership_verified_at":"\(timestamp)"}}
        """.utf8)
    }

    @MainActor
    private static func droppedBrowserReturnRecoversExactReceipt() async {
        reset(session)
        FixtureNetwork.shared.completionData = receipt()
        let result = await FinishAuthorizationFixture.run(
            state: state, session: session, canRecoverChannelOptions: true
        )
        precondition(result == .connected(connectionID))
        precondition(FixtureNetwork.shared.calls.map(\.0) == [.complete])
        precondition(FixtureNetwork.shared.calls.allSatisfy { $0.1 == state })
    }

    @MainActor
    private static func reconnectReturnRequiresItsExactChannel() async {
        reset(session)
        FixtureNetwork.shared.completionData = receipt()
        let recovered = await FinishAuthorizationFixture.run(
            state: state, session: session, canRecoverChannelOptions: false, expectedConnectionID: connectionID
        )
        precondition(recovered == .connected(connectionID))
        precondition(FixtureNetwork.shared.calls.map(\.0) == [.complete])

        reset(session)
        FixtureNetwork.shared.completionData = receipt()
        YouTubeOAuthSessionPresenter.shared.nextResult = .success(URL(
            string: "com.join-cosign.ios://youtube-connection?state=\(state)&result=multiple_channels"
        )!)
        let mismatch = await FinishAuthorizationFixture.run(
            state: state, session: session, canRecoverChannelOptions: false, expectedConnectionID: UUID()
        )
        precondition(mismatch == .selectionMismatch)
        precondition(FixtureNetwork.shared.calls.map(\.0) == [.complete])
    }

    @MainActor
    private static func wrongStateRecoversExactReceipt() async {
        reset(session)
        FixtureNetwork.shared.completionData = receipt()
        YouTubeOAuthSessionPresenter.shared.nextResult = .success(URL(
            string: "com.join-cosign.ios://youtube-connection?state=\(String(repeating: "X", count: 43))&result=connected"
        )!)
        let result = await FinishAuthorizationFixture.run(
            state: state, session: session, canRecoverChannelOptions: true
        )
        precondition(result == .connected(connectionID))
        precondition(FixtureNetwork.shared.calls.map(\.0) == [.complete])
        precondition(FixtureNetwork.shared.calls.first?.1 == state)
    }

    @MainActor
    private static func multipleChannelsReturnsOwnerPinnedOptions() async {
        reset(session)
        FixtureNetwork.shared.completionData = receipt(state: "authorization_pending")
        FixtureNetwork.shared.channelData = Data("""
        {"ok":true,"channels":[{"channel_id":"UC_QA_1","display_name":"QA One"},{"channel_id":"UC_QA_2","display_name":"QA Two"}]}
        """.utf8)
        YouTubeOAuthSessionPresenter.shared.nextResult = .success(URL(
            string: "com.join-cosign.ios://youtube-connection?state=\(state)&result=multiple_channels"
        )!)
        let result = await FinishAuthorizationFixture.run(
            state: state, session: session, canRecoverChannelOptions: true
        )
        guard case .chooseChannel(let pending) = result else {
            preconditionFailure("Multiple channels should return an explicit selection state.")
        }
        precondition(pending.state == state && pending.ownerID == ownerID && pending.channels.count == 2)
        precondition(FixtureNetwork.shared.calls.map(\.0) == [.complete, .listChannels])
        precondition(FixtureNetwork.shared.calls.allSatisfy { $0.1 == state })
    }

    @MainActor
    private static func sessionSwapStopsReceiptRecovery() async {
        reset(session)
        FixtureNetwork.shared.completionData = receipt()
        FixtureNetwork.shared.swapsIdentityBeforeCompletionResponse = FixtureIdentity(
            ownerID: ownerID, sessionID: UUID()
        )
        let result = await FinishAuthorizationFixture.run(
            state: state, session: session, canRecoverChannelOptions: true
        )
        precondition(result == .signInRequired)
        precondition(FixtureNetwork.shared.calls.map(\.0) == [.complete])
        precondition(FixtureNetwork.shared.calls.allSatisfy { $0.1 == state })
    }

    @MainActor
    private static func ownerSwapStopsReceiptRecovery() async {
        reset(session)
        FixtureNetwork.shared.completionData = receipt()
        FixtureNetwork.shared.swapsIdentityBeforeCompletionResponse = FixtureIdentity(
            ownerID: UUID(uuidString: "99999999-9999-4999-8999-999999999999")!,
            sessionID: UUID()
        )
        let result = await FinishAuthorizationFixture.run(
            state: state, session: session, canRecoverChannelOptions: true
        )
        precondition(result == .signInRequired)
        precondition(FixtureNetwork.shared.calls.map(\.0) == [.complete])
        precondition(FixtureNetwork.shared.calls.allSatisfy { $0.1 == state })
    }

    @MainActor
    private static func unknownCampaignReturnDoesNotRetryOrCancel() async {
        reset(session)
        FixtureNetwork.shared.completionData = receipt(state: "authorization_pending")
        let result = await FinishAuthorizationFixture.run(
            state: state, session: session, canRecoverChannelOptions: false
        )
        precondition(result == .completionUnconfirmed)
        precondition(FixtureNetwork.shared.calls.map(\.0) == [.complete, .complete])
        precondition(FixtureNetwork.shared.calls.allSatisfy { $0.1 == state })
    }

    @MainActor
    private static func explicitCancellationCancelsOnlyTheAttempt() async {
        reset(session)
        YouTubeOAuthSessionPresenter.shared.nextResult = .success(URL(
            string: "com.join-cosign.ios://youtube-connection?state=\(state)&result=cancelled"
        )!)
        let result = await FinishAuthorizationFixture.run(
            state: state, session: session, canRecoverChannelOptions: true
        )
        precondition(result == .cancelled)
        precondition(FixtureNetwork.shared.calls.map(\.0) == [.cancel])
        precondition(FixtureNetwork.shared.calls.first?.1 == state)
    }

    @MainActor
    private static func campaignReturnChecksOnlyItsCompletionReceipt() async {
        reset(session)
        FixtureNetwork.shared.completionData = receipt()
        let result = await FinishAuthorizationFixture.run(
            state: state, session: session, canRecoverChannelOptions: false
        )
        precondition(result == .connected(connectionID))
        precondition(FixtureNetwork.shared.calls.map(\.0) == [.complete])
        precondition(FixtureNetwork.shared.calls.first?.1 == state)
    }

    @MainActor
    private static func taskCancellationPreservesStandardAttempt() async {
        for standard in [true, false] {
            reset(session)
            let task = Task { @MainActor in
                await FinishAuthorizationFixture.run(state: state, session: session, canRecoverChannelOptions: standard)
            }
            task.cancel()
            let result = await task.value
            precondition(result == .cancelled)
            precondition(FixtureNetwork.shared.calls.map(\.0) == (standard ? [] : [.cancel]))
        }
    }

    private static let firstChannel = NativeYouTubeChannelCandidate(channel_id: "UC_QA_1", display_name: "QA One")
    private static let otherChannel = NativeYouTubeChannelCandidate(channel_id: "UC_QA_2", display_name: "QA Two")
    private static let exactHash = SHA256.hash(data: Data(state.utf8)).map { String(format: "%02x", $0) }.joined()

    private static func attempt(state: String = state, expiresIn: TimeInterval = 60) -> NativeYouTubeSavedAuthorization {
        .init(state: state, expiresAt: Date().addingTimeInterval(expiresIn), sessionID: session.sessionID)
    }

    @MainActor
    private static func durableStoreKeepsExactScopeAndChoice() throws {
        reset(session)
        let original = attempt()
        let different = attempt(state: String(repeating: "S", count: 43))
        let chosen = original.choosing(firstChannel)!
        precondition(chosen.choosing(otherChannel) == nil && chosen.choosing(firstChannel) == chosen)
        precondition(chosen.state == original.state && chosen.expiresAt == original.expiresAt)
        precondition(original.recoveryDeadline == original.expiresAt.addingTimeInterval(23 * 60))
        precondition(!attempt(state: String(repeating: "*", count: 43)).isValid)
        try save(original)
        do {
            try save(different)
            preconditionFailure("A new authorization must not overwrite a saved state.")
        } catch {}
        try NativeYouTubeSavedAuthorizationStore.save(chosen, replacing: original, ownerID: ownerID, backendURL: backend)
        try NativeYouTubeSavedAuthorizationStore.clear(original, ownerID: ownerID, backendURL: backend)
        try expectSaved(chosen)
        let otherOwnerRecord = try NativeYouTubeSavedAuthorizationStore.load(ownerID: UUID(), backendURL: backend)
        let otherBackendRecord = try NativeYouTubeSavedAuthorizationStore.load(ownerID: ownerID, backendURL: otherBackend)
        precondition(otherOwnerRecord == nil && otherBackendRecord == nil)
    }

    @MainActor
    private static func unchosenResumeUsesOnlyExactReadRPCs() async throws {
        reset(session)
        let original = attempt(expiresIn: -20)
        try save(original)
        let network = FixtureNetwork.shared
        network.completionData = try bareReceipt(state: "authorization_pending")
        network.channelData = Data("""
        {"status":"ready","channels":[{"channel_id":"UC_QA_1","display_name":"QA One"},{"channel_id":"UC_QA_2","display_name":"QA Two"}]}
        """.utf8)
        let result = await FinishAuthorizationFixture.resumeStandardAuthorization(expectedOwnerID: ownerID)
        guard case .chooseChannel(let selection) = result else {
            preconditionFailure("A server-ready picker must survive the initial browser expiry.")
        }
        precondition(selection.savedAuthorization == original && selection.channels == [firstChannel, otherChannel])
        precondition(network.calls.isEmpty)
        precondition(network.rpcCalls.map(\.0) == ["get_youtube_oauth_completion", "get_youtube_oauth_channel_options"])
        precondition(network.rpcCalls.allSatisfy { $0.1 == exactHash && $0.2 == ownerID })
        try expectSaved(original)

        network.calls = []
        network.rpcCalls = []
        network.channelData = Data("{\"status\":\"expired\"}".utf8)
        let expired = await FinishAuthorizationFixture.resumeStandardAuthorization(expectedOwnerID: ownerID)
        if case .chooseChannel = expired { preconditionFailure("Expired options cannot reopen the picker.") }
        precondition(network.calls.isEmpty, "Reading expiry must not cancel an attempt or revoke access.")
    }

    @MainActor
    private static func savedReconnectDoesNotOpenChannelSelection() async throws {
        reset(session)
        let network = FixtureNetwork.shared
        var original = attempt()
        original.expectedConnectionID = connectionID
        precondition(original.choosing(firstChannel) == nil)
        try save(original)
        network.completionData = try bareReceipt(state: "authorization_pending")
        let pending = await FinishAuthorizationFixture.resumeStandardAuthorization(expectedOwnerID: ownerID)
        precondition(pending == .completionUnconfirmed)
        precondition(network.rpcCalls.map(\.0) == ["get_youtube_oauth_completion"] && network.calls.isEmpty)
        try expectSaved(original)

        network.rpcCalls = []
        network.completionData = try bareReceipt()
        let recovered = await FinishAuthorizationFixture.resumeStandardAuthorization(expectedOwnerID: ownerID)
        precondition(recovered == .connected(connectionID))
        precondition(network.rpcCalls.map(\.0) == ["get_youtube_oauth_completion"] && network.calls.isEmpty)
        try expectSaved(nil)
    }

    @MainActor
    private static func receiptWindowOutlivesBrowserAndThenExpires() async throws {
        reset(session)
        try save(attempt(expiresIn: -22 * 60))
        let network = FixtureNetwork.shared
        network.session = Session(user: session.user, accessToken: "refreshed-token", sessionID: session.sessionID)
        network.completionData = try bareReceipt()
        let recovered = await FinishAuthorizationFixture.resumeStandardAuthorization(expectedOwnerID: ownerID)
        precondition(recovered == .connected(connectionID))
        precondition(network.calls.isEmpty && network.rpcCalls.map(\.0) == ["get_youtube_oauth_completion"])
        precondition(network.rpcCalls.first?.1 == exactHash)
        try expectSaved(nil)

        network.rpcCalls = []
        try save(attempt(expiresIn: -24 * 60))
        let expired = await FinishAuthorizationFixture.resumeStandardAuthorization(expectedOwnerID: ownerID)
        precondition(expired == nil && network.calls.isEmpty && network.rpcCalls.isEmpty)
        try expectSaved(nil)
    }

    @MainActor
    private static func exactChoiceResumeUsesOnlyItsReceipt() async throws {
        reset(session)
        let chosen = attempt().choosing(firstChannel)!
        try save(chosen)
        let network = FixtureNetwork.shared
        network.completionData = try bareReceipt()
        network.selectionData = receipt(state: "revoked")
        let uncertain = await FinishAuthorizationFixture.resumeStandardAuthorization(expectedOwnerID: ownerID)
        guard case .chooseChannel(let picker) = uncertain else {
            preconditionFailure("An unverifiable receipt must keep the original exact picker.")
        }
        precondition(picker.channels == [firstChannel] && picker.savedAuthorization == chosen)
        try expectSaved(chosen)
        network.selectionError = .httpError(409, Data("{\"error\":\"selection_unavailable\"}".utf8))
        let unavailable = await FinishAuthorizationFixture.resumeStandardAuthorization(expectedOwnerID: ownerID)
        guard case .chooseChannel(let restored) = unavailable else {
            preconditionFailure("An unavailable receipt may leave the original choice pending.")
        }
        precondition(restored == picker)
        try expectSaved(chosen)
        network.selectionError = .httpError(409, Data("{\"error\":\"selection_mismatch\"}".utf8))
        let mismatch = await FinishAuthorizationFixture.resumeStandardAuthorization(expectedOwnerID: ownerID)
        precondition(mismatch == .selectionMismatch)
        try expectSaved(nil)
        try save(chosen)
        network.selectionError = nil
        network.selectionData = receipt(state: "permission_limited")
        let verified = await FinishAuthorizationFixture.resumeStandardAuthorization(expectedOwnerID: ownerID)
        precondition(verified == .connected(connectionID))
        try expectSaved(nil)
        precondition(network.rpcCalls.isEmpty && network.calls.map(\.0) == Array(repeating: .selectionReceipt, count: 4))
        precondition(network.calls.allSatisfy { $0.1 == state } && network.choices == Array(repeating: firstChannel.id, count: 4))
    }

    @MainActor
    private static func sameOwnerReplacementSessionAndBackendCannotRead() async throws {
        reset(session)
        let original = attempt()
        try save(original)
        let network = FixtureNetwork.shared
        CosignBackend.authBackendURL = otherBackend
        let differentBackend = await FinishAuthorizationFixture.resumeStandardAuthorization(expectedOwnerID: ownerID)
        precondition(differentBackend == nil)
        try expectSaved(original)
        CosignBackend.authBackendURL = backend
        let replacement = Session(user: session.user, accessToken: "new-session", sessionID: UUID())
        network.session = replacement
        EmailAuthService.activeRecoveryIdentity = EmailAuthService.recoveryIdentity(replacement)
        let differentSession = await FinishAuthorizationFixture.resumeStandardAuthorization(expectedOwnerID: ownerID)
        precondition(differentSession == nil && network.calls.isEmpty && network.rpcCalls.isEmpty)
    }

    @MainActor
    private static func changedContextAndStaleReceiptCannotClearSavedAuthorization() async throws {
        reset(session)
        let original = attempt()
        try save(original)
        let network = FixtureNetwork.shared
        network.completionData = try bareReceipt()
        network.beforeRPCResponse = { CosignBackend.authBackendURL = otherBackend }
        let changedBackend = await FinishAuthorizationFixture.resumeStandardAuthorization(expectedOwnerID: ownerID)
        precondition(changedBackend == .signInRequired, "A late receipt cannot cross a backend change.")
        try expectSaved(original)
        CosignBackend.authBackendURL = backend
        network.beforeRPCResponse = { EmailAuthService.activeRecoveryIdentity = .init(ownerID: ownerID, sessionID: UUID()) }
        let changedSession = await FinishAuthorizationFixture.resumeStandardAuthorization(expectedOwnerID: ownerID)
        precondition(changedSession == .signInRequired)
        try expectSaved(original)

        EmailAuthService.activeRecoveryIdentity = EmailAuthService.recoveryIdentity(session)
        let different = attempt(state: String(repeating: "S", count: 43))
        network.beforeRPCResponse = {
            try NativeYouTubeSavedAuthorizationStore.save(different, replacing: original, ownerID: ownerID, backendURL: backend)
        }
        let superseded = await FinishAuthorizationFixture.resumeStandardAuthorization(expectedOwnerID: ownerID)
        precondition(superseded == .completionUnconfirmed, "A superseded receipt must not confirm a different saved setup.")
        precondition(network.calls.isEmpty && network.rpcCalls.allSatisfy { $0.1 == exactHash })
        try expectSaved(different)
    }

    private static func bareReceipt(state: String = "connected") throws -> Data {
        let wrapped = try JSONSerialization.jsonObject(with: receipt(state: state)) as! [String: Any]
        return try JSONSerialization.data(withJSONObject: wrapped["connection"]!)
    }

    @MainActor
    private static func save(_ authorization: NativeYouTubeSavedAuthorization) throws {
        try NativeYouTubeSavedAuthorizationStore.save(authorization, ownerID: ownerID, backendURL: backend)
    }

    @MainActor
    private static func expectSaved(_ authorization: NativeYouTubeSavedAuthorization?) throws {
        let saved = try NativeYouTubeSavedAuthorizationStore.load(ownerID: ownerID, backendURL: backend)
        precondition(saved == authorization)
    }
}
