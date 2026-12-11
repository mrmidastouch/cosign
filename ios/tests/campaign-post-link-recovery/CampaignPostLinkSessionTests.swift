import Foundation

private struct PostgrestError: Error {
    let code: String
    let message: String
}

private enum AuthError: Error { case sessionMissing }
private enum FunctionsError: Error { case httpError(code: Int, data: Data) }

private struct Session {
    struct User { let id: UUID }

    let user: User
    let accessToken: String
}

@MainActor private enum EmailAuthService {
    static var activeRecoveryIdentity: EmailRecoverySessionPolicy.Identity? {
        PostLinkTransport.active?.session.map(recoveryIdentity)
    }

    // Insert production session identity.
}

private enum NativeYouTubeConnectionPolicy {
    static func campaignPostSyncEnabled(info: [String: Any], bundleIdentifier: String?) -> Bool { true }
}

@MainActor private enum CosignBackend {
    static var client: SupabaseClient { get throws { SupabaseClient(token: nil) } }

    static func client(accessToken: String) throws -> SupabaseClient {
        PostLinkTransport.active?.afterClientCreation?()
        return SupabaseClient(token: accessToken)
    }
}

@MainActor private struct SupabaseClient {
    struct Auth {
        @MainActor var currentSession: Session? { PostLinkTransport.active?.session }

        var session: Session {
            @MainActor get async throws {
                let transport = PostLinkTransport.active!
                guard let session = transport.session else { throw AuthError.sessionMissing }
                transport.afterAuthRead?()
                return session
            }
        }
    }

    struct RPC {
        struct Response<Row> { let value: Row }

        let request: PostLinkTransport.Request

        @MainActor func execute<Row: Decodable>() async throws -> Response<Row> {
            let transport = PostLinkTransport.active!
            transport.requests.append(request)
            transport.afterDispatch?()
            let response = try transport.response(for: request.name)
            return Response(value: try JSONDecoder().decode(Row.self, from: response))
        }
    }

    struct Functions {
        struct Options {
            let fields: [String: String]

            init<Body: Encodable>(body: Body) {
                fields = try! JSONDecoder().decode([String: String].self, from: JSONEncoder().encode(body))
            }
        }

        let token: String?

        @MainActor func invoke<Receipt: Decodable>(_ name: String, options: Options) async throws -> Receipt {
            let transport = PostLinkTransport.active!
            transport.requests.append(.init(name: name, token: token, fields: options.fields))
            await Task.yield()
            transport.afterDispatch?()
            guard let reply = transport.functionReplies[name] else { preconditionFailure("Unexpected Edge call \(name)") }
            return try JSONDecoder().decode(Receipt.self, from: reply.get())
        }
    }

    let token: String?
    var auth: Auth { Auth() }
    var functions: Functions { Functions(token: token) }

    func rpc<Parameters: Encodable>(_ name: String, params: Parameters) -> RPC {
        let fields = try! JSONDecoder().decode([String: String].self, from: JSONEncoder().encode(params))
        return RPC(request: .init(name: name, token: token, fields: fields))
    }
}

@MainActor private final class PostLinkTransport {
    struct Request: Equatable {
        let name: String
        let token: String?
        let fields: [String: String]
    }

    static var active: PostLinkTransport?
    nonisolated static let receiptRoute = "get_my_creator_campaign_post_link_receipt"
    let ownerID = UUID()
    let sessionID = UUID()
    let dealID = UUID()
    let connectionID = UUID()
    let requestID = UUID()
    var session: Session?
    var afterAuthRead: (() -> Void)?
    var afterClientCreation: (() -> Void)?
    var afterDispatch: (() -> Void)?
    var requests: [Request] = []
    var replies: [String: Result<Data, PostgrestError>] = [:]
    var functionReplies: [String: Result<Data, FunctionsError>] = [:]
    var savedAttempt: CreatorCampaignPostLinkAttempt?
    var clearedAttempts: [CreatorCampaignPostLinkAttempt] = []

    init() {
        session = makeSession()
        Self.active = self
    }

    var identity: EmailRecoverySessionPolicy.Identity { .init(ownerID: ownerID, sessionID: sessionID) }
    var originalToken: String { makeSession().accessToken }

    func makeSession(owner: UUID? = nil, id: UUID? = nil, tokenSuffix: String = "original") -> Session {
        let claims = try! JSONEncoder().encode(["session_id": (id ?? sessionID).uuidString])
        let encoded = claims.base64EncodedString().replacingOccurrences(of: "=", with: "")
        return Session(user: .init(id: owner ?? ownerID), accessToken: "header.\(encoded).\(tokenSuffix)")
    }

    func attempt(_ platform: String) -> CreatorCampaignPostLinkAttempt {
        .init(dealID: dealID, connectionID: connectionID, contentID: platform == "youtube" ? "AbCdEf12345" : "12345",
              platform: platform, requestID: requestID)
    }

    func url(for attempt: CreatorCampaignPostLinkAttempt) -> String {
        switch attempt.platform {
        case "youtube": "https://www.youtube.com/watch?v=\(attempt.contentID)"
        case "instagram": "https://www.instagram.com/reel/example/"
        default: "https://www.tiktok.com/@creator/video/\(attempt.contentID)"
        }
    }

    func receipt(
        _ attempt: CreatorCampaignPostLinkAttempt, dealID: UUID? = nil, connectionID: UUID? = nil,
        contentID: String? = nil, platform: String? = nil, url: String? = nil
    ) -> [String: Any] {
        [
            "deal_id": (dealID ?? attempt.dealID).uuidString,
            "connection_id": (connectionID ?? attempt.connectionID).uuidString,
            "provider_content_id": contentID ?? attempt.contentID,
            "provider_content_url": url ?? self.url(for: attempt),
            "published_at": "2025-06-01T00:00:00Z",
            "linked_at": "2025-06-02T00:00:00Z",
            "is_late": false,
            "provider": platform ?? attempt.platform,
        ]
    }

    func candidate(_ attempt: CreatorCampaignPostLinkAttempt, linked: Bool = false) -> [String: Any] {
        var row = receipt(attempt)
        row["account_display_name"] = "Fixture account"
        row["connection_state"] = "healthy"
        row["has_video_list_scope"] = true
        row["sync_state"] = "ready"
        row["is_in_latest_sync"] = true
        if !linked { row.removeValue(forKey: "linked_at") }
        return row
    }

    func rows(_ rows: [[String: Any]], for route: String) {
        replies[route] = .success(try! JSONSerialization.data(withJSONObject: rows))
    }

    func response(for route: String) throws -> Data {
        guard let reply = replies[route] else { preconditionFailure("Unexpected RPC \(route)") }
        return try reply.get()
    }

    func edgeResponse(_ fields: [String: Any], for route: String) {
        functionReplies[route] = .success(try! JSONSerialization.data(withJSONObject: fields))
    }

    func edgeError(_ code: String, for route: String) {
        let data = try! JSONEncoder().encode(["error": code])
        functionReplies[route] = .failure(.httpError(code: 403, data: data))
    }
}

@MainActor private enum CreatorCampaignPostLinkAttemptStore {
    static func load(dealID: UUID, platform: String, ownerID: UUID) throws -> CreatorCampaignPostLinkAttempt? {
        let transport = PostLinkTransport.active!
        precondition(dealID == transport.dealID && ownerID == transport.ownerID)
        guard let saved = transport.savedAttempt, saved.platform == platform else { return nil }
        return saved
    }

    static func clear(_ attempt: CreatorCampaignPostLinkAttempt, ownerID: UUID) throws {
        let transport = PostLinkTransport.active!
        precondition(ownerID == transport.ownerID && attempt == transport.savedAttempt)
        transport.clearedAttempts.append(attempt)
        transport.savedAttempt = nil
    }
}

@MainActor private enum CreatorCampaignPostTrackingService {
    // Insert production post link service methods.
}

@MainActor private enum CreatorPerformanceService {
    // Insert production TikTok refresh methods.
}

@MainActor private final class SavedLinkViewFixture {
    struct Route {
        let dealID: UUID
        let session: EmailRecoverySessionPolicy.Identity
        var ownerID: UUID { session.ownerID }
    }

    enum ScenePhase { case active, background }

    let route: Route
    let platform: String
    var expectedOwnerID: UUID { route.ownerID }
    var scenePhase = ScenePhase.active
    var ownerID: UUID?
    var rows: [CreatorCampaignPostCandidate] = []
    var operationID = UUID()
    var reloadRequestID = UUID()
    var busyContentID: String?
    var busyConnectionID: UUID?
    var pendingLink: CreatorCampaignPostLinkAttempt?
    var loading = false
    var connecting = false
    var signedOut = false
    var failed = false
    var accessDenied = false
    var needsFreshAccess = false
    var linkStoreFailed = false
    var canCreatePostLinks = true
    var message: String?
    var messageIsError = false
    let permissionMessage = "Post linking unavailable."

    init(_ transport: PostLinkTransport, attempt: CreatorCampaignPostLinkAttempt) {
        route = Route(dealID: transport.dealID, session: transport.identity)
        platform = attempt.platform
        ownerID = transport.ownerID
        pendingLink = attempt
        transport.savedAttempt = attempt
    }

    private func closeForAuthChange() {
        ownerID = nil
        pendingLink = nil
        rows = []
    }

    // Insert production saved-link view methods.

    func check(_ attempt: CreatorCampaignPostLinkAttempt) async {
        await checkSavedLink(attempt, ownerID: route.ownerID)
    }

    func refreshCandidates() async { await reload() }

    func retry(_ attempt: CreatorCampaignPostLinkAttempt) async {
        await performLink(attempt, ownerID: route.ownerID, retry: true)
    }
}

@main @MainActor private enum CampaignPostLinkSessionTests {
    private enum RefreshProvider: String, CaseIterable {
        case instagram, youtube

        var route: String {
            self == .instagram ? "instagram-post-sync" : "youtube-campaign-post-sync"
        }

        var permissionFailure: (code: String, expected: CreatorCampaignCalendarError) {
            self == .instagram ? ("permission_unavailable", .instagramPermissionRequired)
                : ("permission_required", .permissionRequired)
        }

        @MainActor func useSuccessReply(_ transport: PostLinkTransport) {
            transport.edgeResponse([
                "ok": true, "platform": rawValue, "post_count": 12,
                "coverage": "ready", "refreshed_at": "2025-06-01T00:00:00Z",
            ], for: route)
        }

        func refresh(_ transport: PostLinkTransport) async throws -> Int {
            try await CreatorCampaignPostTrackingService.refresh(
                dealID: transport.dealID, connectionID: transport.connectionID,
                platform: rawValue, expectedSession: transport.identity
            )
        }

        func request(_ transport: PostLinkTransport, token: String) -> PostLinkTransport.Request {
            .init(name: route, token: token, fields: [
                "action": "refresh", "deal_id": transport.dealID.uuidString,
                "connection_id": transport.connectionID.uuidString,
            ])
        }
    }

    private enum Operation: CaseIterable {
        case list, link, receipt

        func route(platform: String) -> String {
            let providerPath = platform == "tiktok" ? "" : "\(platform)_"
            return switch self {
            case .list: "list_my_creator_\(providerPath)campaign_post_candidates"
            case .link: "link_my_creator_\(providerPath)campaign_post"
            case .receipt: PostLinkTransport.receiptRoute
            }
        }

        func execute(
            _ attempt: CreatorCampaignPostLinkAttempt, expectedSession: EmailRecoverySessionPolicy.Identity
        ) async throws -> Bool {
            switch self {
            case .list:
                let rows = try await CreatorCampaignPostTrackingService.list(
                    dealID: attempt.dealID, platform: attempt.platform, expectedSession: expectedSession
                )
                return rows.count == 1 && attempt.matches(rows[0])
            case .link:
                let receipt = try await CreatorCampaignPostTrackingService.link(attempt: attempt, expectedSession: expectedSession)
                return receipt.provider_content_id == attempt.contentID
            case .receipt:
                let receipt = try await CreatorCampaignPostTrackingService.receipt(for: attempt, expectedSession: expectedSession)
                return receipt?.provider_content_id == attempt.contentID
            }
        }
    }

    static func main() async throws {
        try await checkExactDispatch()
        try await checkSessionBindings()
        try await checkRefreshSessionBindings()
        try await checkCurrentProviderErrors()
        try await checkTikTokRefreshDelegation()
        try await checkMismatchedRows()
        try await checkReceiptEndpointCompatibility()
        await checkSavedLinkView()
        try await checkCandidateFailureRecovery()
        try await checkConfirmedLinkRemovesStaleCandidate()
        try await checkExplicitRetry()
        print("Campaign post-link service passed exact request, receipt, and active-session checks.")
        print("Campaign post refresh passed exact deal/account payload, session replacement, token rotation, and provider error checks.")
    }

    private static func checkExactDispatch() async throws {
        for platform in ["tiktok", "instagram", "youtube"] {
            for operation in Operation.allCases {
                let transport = PostLinkTransport()
                let attempt = transport.attempt(platform)
                let route = operation.route(platform: platform)
                transport.rows([operation == .list ? transport.candidate(attempt) : transport.receipt(attempt)], for: route)
                let confirmed = try await operation.execute(attempt, expectedSession: transport.identity)
                precondition(confirmed)
                var fields = ["p_deal_id": attempt.dealID.uuidString]
                if operation != .list {
                    fields["p_connection_id"] = attempt.connectionID.uuidString
                    fields["p_request_id"] = attempt.requestID.uuidString
                    fields[operation == .link && platform == "youtube" ? "p_video_id" : "p_provider_content_id"] = attempt.contentID
                }
                if operation == .receipt { fields["p_provider"] = platform }
                precondition(transport.requests == [.init(name: route, token: transport.originalToken, fields: fields)])
            }
        }
    }

    private static func checkSessionBindings() async throws {
        for operation in Operation.allCases {
            let transport = PostLinkTransport()
            let attempt = transport.attempt("youtube")
            let route = operation.route(platform: attempt.platform)
            transport.rows([operation == .list ? transport.candidate(attempt) : transport.receipt(attempt)], for: route)
            let replaced = transport.makeSession(id: UUID(), tokenSuffix: "new-session")
            let original = transport.makeSession()
            transport.session = replaced
            try await expectAccountChanged(operation, attempt: attempt, identity: transport.identity)
            precondition(transport.requests.isEmpty)

            transport.session = original
            transport.afterAuthRead = { [weak transport] in transport?.session = replaced }
            try await expectAccountChanged(operation, attempt: attempt, identity: transport.identity)
            precondition(transport.requests.isEmpty, "A stale SDK session snapshot must never dispatch an RPC")
            transport.afterAuthRead = nil

            transport.session = original
            transport.afterDispatch = { [weak transport] in transport?.session = replaced }
            try await expectAccountChanged(operation, attempt: attempt, identity: transport.identity)
            precondition(transport.requests.count == 1 && transport.requests[0].token == original.accessToken)

            transport.session = original
            transport.replies[route] = .failure(.init(code: "PGRST001", message: "temporary database interruption"))
            try await expectAccountChanged(operation, attempt: attempt, identity: transport.identity)
            precondition(transport.requests.count == 2 && transport.requests[1].token == original.accessToken)

            transport.requests = []
            transport.session = original
            transport.rows([operation == .list ? transport.candidate(attempt) : transport.receipt(attempt)], for: route)
            let rotated = transport.makeSession(tokenSuffix: "fresh-token")
            transport.afterDispatch = { [weak transport] in transport?.session = rotated }
            let confirmed = try await operation.execute(attempt, expectedSession: transport.identity)
            precondition(confirmed && transport.requests.count == 1 && transport.requests[0].token == original.accessToken)
            transport.afterDispatch = nil
            _ = try await operation.execute(attempt, expectedSession: transport.identity)
            precondition(transport.requests.last?.token == rotated.accessToken)
        }
    }

    private static func checkRefreshSessionBindings() async throws {
        for provider in RefreshProvider.allCases {
            let transport = PostLinkTransport()
            let original = transport.makeSession()
            let replacement = transport.makeSession(id: UUID(), tokenSuffix: "other-session")
            let otherOwner = transport.makeSession(owner: UUID(), id: UUID(), tokenSuffix: "other-owner")
            let originalRequest = provider.request(transport, token: original.accessToken)
            provider.useSuccessReply(transport)

            for active in [replacement, otherOwner, nil] {
                transport.session = active
                try await expectAccountChanged { _ = try await provider.refresh(transport) }
                precondition(transport.requests.isEmpty)
            }

            transport.session = original
            transport.afterAuthRead = { [weak transport] in transport?.session = replacement }
            try await expectAccountChanged { _ = try await provider.refresh(transport) }
            precondition(transport.requests.isEmpty, "A stale Auth snapshot must not dispatch a provider refresh")
            transport.afterAuthRead = nil

            transport.session = original
            transport.afterClientCreation = { [weak transport] in transport?.session = replacement }
            try await expectAccountChanged { _ = try await provider.refresh(transport) }
            precondition(transport.requests.isEmpty, "Replacing Auth during client construction must stop the refresh")
            transport.afterClientCreation = nil

            for lateSession in [replacement, nil] {
                transport.session = original
                transport.afterDispatch = { [weak transport] in transport?.session = lateSession }
                provider.useSuccessReply(transport)
                try await expectAccountChanged { _ = try await provider.refresh(transport) }
                precondition(transport.requests == [originalRequest])

                transport.requests = []
                transport.session = original
                transport.edgeError(provider.permissionFailure.code, for: provider.route)
                try await expectAccountChanged { _ = try await provider.refresh(transport) }
                precondition(transport.requests == [originalRequest], "A stale provider error must yield to session loss")
                transport.requests = []
            }

            transport.session = original
            let rotated = transport.makeSession(tokenSuffix: "rotated-token")
            transport.afterDispatch = { [weak transport] in transport?.session = rotated }
            provider.useSuccessReply(transport)
            let count = try await provider.refresh(transport)
            precondition(count == 12 && transport.requests == [originalRequest])

            transport.afterDispatch = nil
            let rotatedCount = try await provider.refresh(transport)
            precondition(rotatedCount == 12 && transport.requests.last == provider.request(transport, token: rotated.accessToken))
        }
    }

    private static func checkCurrentProviderErrors() async throws {
        for provider in RefreshProvider.allCases {
            let transport = PostLinkTransport()
            for (code, expected) in [
                provider.permissionFailure,
                ("provider_not_configured", CreatorCampaignCalendarError.providerUnavailable),
                ("sync_in_progress", CreatorCampaignCalendarError.retrySoon),
            ] {
                transport.edgeError(code, for: provider.route)
                do {
                    _ = try await provider.refresh(transport)
                    preconditionFailure("The active session must receive the typed provider error")
                } catch let error as CreatorCampaignCalendarError {
                    precondition(error == expected)
                }
                precondition(transport.requests == [provider.request(transport, token: transport.originalToken)])
                transport.requests = []
            }
        }
    }

    private static func checkTikTokRefreshDelegation() async throws {
        let transport = PostLinkTransport()
        let route = "creator-performance"
        transport.edgeResponse([
            "ok": true, "platform": "tiktok", "video_count": 9, "reporting_period": "lifetime_snapshot",
            "refreshed_at": "2025-06-01T00:00:00Z", "deal_id": transport.dealID.uuidString,
            "connection_id": transport.connectionID.uuidString,
        ], for: route)
        let count = try await CreatorCampaignPostTrackingService.refresh(
            dealID: transport.dealID, connectionID: transport.connectionID,
            platform: "tiktok", expectedSession: transport.identity
        )
        precondition(count == 9)
        precondition(transport.requests == [.init(name: route, token: transport.originalToken, fields: [
            "action": "refresh_campaign_posts", "deal_id": transport.dealID.uuidString,
            "connection_id": transport.connectionID.uuidString,
        ])])

        transport.requests = []
        transport.session = transport.makeSession(id: UUID(), tokenSuffix: "replacement")
        do {
            _ = try await CreatorCampaignPostTrackingService.refresh(
                dealID: transport.dealID, connectionID: transport.connectionID,
                platform: "tiktok", expectedSession: transport.identity
            )
            preconditionFailure("The TikTok delegation must preserve the captured session identity")
        } catch CreatorPerformanceServiceError.accountChanged {}
        precondition(transport.requests.isEmpty)
    }

    private static func checkMismatchedRows() async throws {
        let transport = PostLinkTransport()
        let attempt = transport.attempt("youtube")
        let valid = transport.receipt(attempt)
        for rows in [
            [valid, valid], [transport.receipt(attempt, dealID: UUID())], [transport.receipt(attempt, connectionID: UUID())],
            [transport.receipt(attempt, contentID: "QwErTy12345")], [transport.receipt(attempt, platform: "instagram")],
            [transport.receipt(attempt, url: "https://www.youtube.com/watch?v=QwErTy12345")],
        ] {
            for operation in [Operation.link, .receipt] {
                transport.rows(rows, for: operation.route(platform: "youtube"))
                do {
                    _ = try await operation.execute(attempt, expectedSession: transport.identity)
                    preconditionFailure("Link results must match the original deal, account and post")
                } catch CreatorCampaignCalendarError.invalidResponse {}
            }
        }
    }

    private static func checkReceiptEndpointCompatibility() async throws {
        let transport = PostLinkTransport()
        let attempt = transport.attempt("youtube")
        transport.rows([], for: PostLinkTransport.receiptRoute)
        let absent = try await CreatorCampaignPostTrackingService.receipt(for: attempt, expectedSession: transport.identity)
        precondition(absent == nil)

        transport.replies[PostLinkTransport.receiptRoute] = .failure(.init(code: "PGRST202", message: "unknown RPC"))
        let unsupported = try await CreatorCampaignPostTrackingService.receipt(for: attempt, expectedSession: transport.identity)
        precondition(unsupported == nil)
        do {
            _ = try await CreatorCampaignPostTrackingService.receipt(
                for: attempt, expectedSession: transport.identity, requireEndpoint: true
            )
            preconditionFailure("A missing endpoint must not prove that an original link did not commit")
        } catch let error as PostgrestError { precondition(error.code == "PGRST202") }

        let replacement = transport.makeSession(id: UUID())
        transport.afterDispatch = { [weak transport] in transport?.session = replacement }
        try await expectAccountChanged(.receipt, attempt: attempt, identity: transport.identity)
        precondition(transport.requests.allSatisfy { $0.name == PostLinkTransport.receiptRoute })
    }

    private static func checkSavedLinkView() async {
        for result in ["saved", "missing", "unavailable", "replaced-session"] {
            let transport = PostLinkTransport()
            let attempt = transport.attempt("youtube")
            let view = SavedLinkViewFixture(transport, attempt: attempt)
            view.accessDenied = true
            view.needsFreshAccess = true
            view.canCreatePostLinks = false
            switch result {
            case "saved", "replaced-session":
                transport.rows([transport.receipt(attempt)], for: PostLinkTransport.receiptRoute)
            case "missing":
                transport.rows([], for: PostLinkTransport.receiptRoute)
            default:
                transport.replies[PostLinkTransport.receiptRoute] = .failure(.init(code: "PGRST202", message: "unknown RPC"))
            }
            if result == "replaced-session" {
                let replacement = transport.makeSession(id: UUID())
                transport.afterDispatch = { [weak transport] in transport?.session = replacement }
            }
            await view.check(attempt)
            precondition(transport.requests.map(\.name) == [PostLinkTransport.receiptRoute])
            precondition(view.rows.isEmpty && view.busyContentID == nil)
            if result == "saved" {
                precondition(view.pendingLink == nil && transport.savedAttempt == nil)
                precondition(transport.clearedAttempts == [attempt])
                precondition(view.message?.contains("Post linked") == true && !view.messageIsError)
            } else {
                precondition(view.pendingLink == attempt && transport.savedAttempt == attempt)
                precondition(transport.clearedAttempts.isEmpty)
                switch result {
                case "missing": precondition(view.message?.contains("confirmed") == true && !view.messageIsError)
                case "unavailable": precondition(view.message?.contains("Couldn’t check") == true && view.messageIsError)
                default: precondition(view.message == nil)
                }
            }
        }
    }

    private static func checkCandidateFailureRecovery() async throws {
        let listRoute = Operation.list.route(platform: "youtube")
        let failures = [
            PostgrestError(code: "42501", message: "campaign_post_tracking_unavailable"),
            PostgrestError(code: "PGRST001", message: "temporary database interruption"),
        ]
        for failure in failures {
            for saved in [false, true] {
                let transport = PostLinkTransport()
                let attempt = transport.attempt("youtube")
                let view = SavedLinkViewFixture(transport, attempt: attempt)
                let staleLinked = try JSONSerialization.data(withJSONObject: transport.candidate(attempt, linked: true))
                view.rows = [try JSONDecoder().decode(CreatorCampaignPostCandidate.self, from: staleLinked)]
                transport.replies[listRoute] = .failure(failure)
                transport.rows(saved ? [transport.receipt(attempt)] : [], for: PostLinkTransport.receiptRoute)
                await view.refreshCandidates()
                if failure.code == "42501" {
                    precondition(view.rows.isEmpty, "A denied candidate read must hide previously loaded rows")
                }
                precondition(transport.requests.map(\.name) == [listRoute, PostLinkTransport.receiptRoute])
                precondition(view.pendingLink == (saved ? nil : attempt))
                precondition(transport.clearedAttempts == (saved ? [attempt] : []))
                await view.retry(attempt)
                precondition(transport.requests.count == 2, "Retry requires a fresh matching candidate")
            }
        }
    }

    private static func checkConfirmedLinkRemovesStaleCandidate() async throws {
        let transport = PostLinkTransport()
        let attempt = transport.attempt("youtube")
        let view = SavedLinkViewFixture(transport, attempt: attempt)
        let sibling = CreatorCampaignPostLinkAttempt(
            dealID: attempt.dealID, connectionID: attempt.connectionID, contentID: "QwErTy12345",
            platform: attempt.platform, requestID: UUID()
        )
        let stale = try JSONSerialization.data(withJSONObject: [transport.candidate(attempt), transport.candidate(sibling)])
        view.rows = try JSONDecoder().decode([CreatorCampaignPostCandidate].self, from: stale)
        transport.rows([transport.receipt(attempt)], for: PostLinkTransport.receiptRoute)
        await view.check(attempt)
        precondition(view.pendingLink == nil && transport.clearedAttempts == [attempt])
        precondition(view.rows.count == 1 && sibling.matches(view.rows[0]))
        precondition(transport.requests.map(\.name) == [PostLinkTransport.receiptRoute])
    }

    private static func checkExplicitRetry() async throws {
        let transport = PostLinkTransport()
        let attempt = transport.attempt("youtube")
        let view = SavedLinkViewFixture(transport, attempt: attempt)
        let listRoute = Operation.list.route(platform: "youtube")
        let linkRoute = Operation.link.route(platform: "youtube")
        let candidate = try JSONSerialization.data(withJSONObject: transport.candidate(attempt))
        view.rows = [try JSONDecoder().decode(CreatorCampaignPostCandidate.self, from: candidate)]
        transport.rows([transport.candidate(attempt)], for: listRoute)
        transport.rows([], for: PostLinkTransport.receiptRoute)
        transport.rows([transport.receipt(attempt)], for: linkRoute)
        await view.retry(attempt)
        let writes = transport.requests.filter { $0.name == linkRoute }
        precondition(writes.count == 1)
        precondition(writes.first?.fields["p_request_id"] == attempt.requestID.uuidString)
        precondition(writes.first?.fields["p_connection_id"] == attempt.connectionID.uuidString)
        precondition(writes.first?.fields["p_video_id"] == attempt.contentID)
        precondition(view.pendingLink == nil && transport.clearedAttempts == [attempt])
    }

    private static func expectAccountChanged(
        _ operation: Operation, attempt: CreatorCampaignPostLinkAttempt, identity: EmailRecoverySessionPolicy.Identity
    ) async throws {
        try await expectAccountChanged { _ = try await operation.execute(attempt, expectedSession: identity) }
    }

    private static func expectAccountChanged(_ operation: () async throws -> Void) async throws {
        do {
            try await operation()
            preconditionFailure("A replaced Auth session must not return or dispatch a campaign-post operation")
        } catch CreatorCampaignCalendarError.accountChanged {}
    }
}
