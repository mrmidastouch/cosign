import Foundation

private struct PostgrestError: Error {
    let code: String
}

private struct Session: Sendable {
    struct User: Sendable { let id: UUID }

    let user: User
    let accessToken: String
}

private enum AuthChangeEvent: Sendable {
    case initialSession
    case tokenRefreshed
    case signedIn
    case signedOut
}

@MainActor private enum EmailAuthService {
    static var activeRecoveryIdentity: EmailRecoverySessionPolicy.Identity? {
        AssignmentProbeTransport.active?.session.map(recoveryIdentity)
    }

    // Insert production recoveryIdentity.
}

@MainActor private enum CosignBackend {
    static var isProduction: Bool { AssignmentProbeTransport.active!.production }
    static var client: SupabaseClient { get throws { SupabaseClient(token: nil) } }

    static func client(accessToken: String) throws -> SupabaseClient {
        SupabaseClient(token: accessToken)
    }
}

@MainActor private struct SupabaseClient {
    struct Auth {
        @MainActor var currentSession: Session? { AssignmentProbeTransport.active?.session }
        var session: Session {
            @MainActor get async throws {
                guard let currentSession else { throw URLError(.userAuthenticationRequired) }
                AssignmentProbeTransport.active?.afterAuthRead?()
                return currentSession
            }
        }

        @MainActor var authStateChanges: AsyncStream<(AuthChangeEvent, Session?)> {
            AsyncStream(unfolding: { @MainActor in
                let transport = AssignmentProbeTransport.active!
                guard !transport.authEvents.isEmpty else { return nil }
                let event = transport.authEvents.removeFirst()
                transport.session = event.1
                return event
            })
        }
    }

    @MainActor struct Read {
        struct Response<Value> { let value: Value }

        let name: String
        let token: String?
        var arguments: [String: String] = [:]
        var columns: String?

        func select(_ columns: String) -> Self {
            var copy = self
            copy.columns = columns
            return copy
        }

        func eq(_ column: String, value: String) -> Self {
            var copy = self
            copy.arguments[column] = value
            return copy
        }

        func maybeSingle() -> Self { self }

        func execute<Value: Decodable>() async throws -> Response<Value> {
            let data = try AssignmentProbeTransport.active!.respond(to: self)
            return Response(value: try JSONDecoder().decode(Value.self, from: data))
        }

        func execute() async throws {
            _ = try AssignmentProbeTransport.active!.respond(to: self)
        }
    }

    let token: String?
    let auth = Auth()

    func rpc<Parameters: Encodable>(_ name: String, params: Parameters) -> Read {
        let data = try! JSONEncoder().encode(params)
        let values = try! JSONSerialization.jsonObject(with: data) as! [String: Any]
        return Read(name: name, token: token, arguments: values.mapValues { String(describing: $0) })
    }

    func from(_ name: String) -> Read { Read(name: name, token: token) }
}

@MainActor private enum BrandApplicantsService {
    // Insert production canReview.
}

private struct BrandApplicantRow: Equatable { let id: UUID }
private struct BrandApplicantCursor: Equatable { let value: UUID }
private struct BrandApplicantDecisionAttempt: Equatable { let requestID: UUID }
private typealias BrandPassAttempt = BrandApplicantDecisionAttempt
private typealias BrandMarkUnderReviewAttempt = BrandApplicantDecisionAttempt
private typealias BrandAcceptAttempt = BrandApplicantDecisionAttempt

private enum BrandApplicantSheetRoute: Equatable {
    case applicant(BrandApplicantRow)
    case acceptedDeal(dealID: UUID, workspaceID: UUID)

    var applicant: BrandApplicantRow? {
        if case .applicant(let row) = self { return row }
        return nil
    }
}

private enum BrandApplicantDecisionNotice { case passed }
private enum BrandApplicantFilter: String, Codable { case all, toReview }
private enum CosignCampaignType: String, Decodable { case ugc }

@MainActor private final class AssignmentProbeTransport {
    static var active: AssignmentProbeTransport?
    nonisolated static let permissionRPC = "can_my_brand_review_campaign_applications"
    let ownerID = UUID()
    let sessionID = UUID()
    let campaignID = UUID()
    let workspaceID = UUID()
    let applicant = BrandApplicantRow(id: UUID())
    let savedDecision = BrandApplicantDecisionAttempt(requestID: UUID())
    var storedDecisionAttempts: [BrandApplicantDecisionAttempt] = []
    var session: Session?
    var authEvents: [(AuthChangeEvent, Session?)] = []
    var reads: [SupabaseClient.Read] = []
    var production = true
    var afterAuthRead: (() -> Void)?
    var afterProbe: (() -> Void)?
    var result: Result<Bool, Error> = .success(true)
    var previewContextMatches = true
    var previewQueueError: Error?

    init() {
        session = makeSession()
        storedDecisionAttempts = [savedDecision]
        Self.active = self
    }

    var identity: EmailRecoverySessionPolicy.Identity { .init(ownerID: ownerID, sessionID: sessionID) }
    var initialToken: String { makeSession().accessToken }

    func makeSession(ownerID: UUID? = nil, sessionID: UUID? = nil, marker: String = "initial") -> Session {
        let payload = try! JSONEncoder().encode(["session_id": (sessionID ?? self.sessionID).uuidString])
        let segment = payload.base64EncodedString().replacingOccurrences(of: "=", with: "")
        return Session(user: .init(id: ownerID ?? self.ownerID), accessToken: "header.\(segment).\(marker)")
    }

    func respond(to request: SupabaseClient.Read) throws -> Data {
        reads.append(request)
        switch request.name {
        case Self.permissionRPC:
            afterProbe?()
            return try JSONEncoder().encode(result.get())
        case "campaigns":
            if !previewContextMatches { return Data("null".utf8) }
            return try JSONEncoder().encode(["brand_workspace_id": workspaceID.uuidString, "kind": "ugc"])
        case "list_brand_applicants":
            if let previewQueueError { throw previewQueueError }
            return Data("[]".utf8)
        default:
            preconditionFailure("Unexpected endpoint \(request.name)")
        }
    }
}

@MainActor private enum BrandApplicantDecisionAttemptStore {
    static func clear(_ attempt: BrandApplicantDecisionAttempt) throws {
        AssignmentProbeTransport.active?.storedDecisionAttempts.removeAll { $0 == attempt }
    }
}

@MainActor private final class AssignmentQueueFixture {
    enum ScenePhase { case active, background }

    var campaignID: UUID
    var workspaceID: UUID
    var campaignVersion: Int? = 2
    var scenePhase = ScenePhase.active
    var reviewSession: EmailRecoverySessionPolicy.Identity?
    var reviewAccess = BrandApplicantReviewAccess.available
    var didVerifyReviewAccess = true
    var reviewAccessRequestID = UUID()
    var realtimeOwnerID: UUID?
    var realtimeConnectionGeneration = 9
    var realtimeRefreshPending = false
    var realtimeDebounceTask: Task<Void, Never>?
    var applicants: [BrandApplicantRow]
    var cursor: BrandApplicantCursor? = .init(value: UUID())
    var loading = false
    var refreshing = false
    var failed = false
    private var loadFailure: QueueFailure?
    var refreshFailed = false
    var loadingMore = false
    var moreFailed = false
    var generation = 3
    var decisionContextGeneration = 4
    var decisionActorID: UUID?
    var activeDecisionOperationID: UUID? = UUID()
    var sheetRoute: BrandApplicantSheetRoute?
    var scopedInitialApplicant: BrandApplicantRow?
    var openedInitialApplicant = true
    var decisionRecoveryReady: Set<UUID> = []
    var decisionRecoveryBlocked: Set<UUID> = []
    var decisionRecoveryMessages: [UUID: String] = [:]
    var pendingPasses: [UUID: BrandPassAttempt] = [:]
    var passErrors: [UUID: String] = [:]
    var passBusyID: UUID?
    var pendingReviews: [UUID: BrandMarkUnderReviewAttempt] = [:]
    var reviewErrors: [UUID: String] = [:]
    var reviewBusyID: UUID?
    var pendingAccepts: [UUID: BrandAcceptAttempt] = [:]
    var acceptErrors: [UUID: String] = [:]
    var acceptBusyID: UUID?
    var decisionNotice: BrandApplicantDecisionNotice? = .passed
    var query = ""
    var search = ""
    let initialFilter = BrandApplicantFilter.all
    var filter = BrandApplicantFilter.all
    var refreshedQueues: [Bool] = []

    init(_ transport: AssignmentProbeTransport) {
        campaignID = transport.campaignID
        workspaceID = transport.workspaceID
        decisionActorID = transport.ownerID
        realtimeOwnerID = transport.ownerID
        reviewSession = transport.identity
        applicants = [transport.applicant]
        sheetRoute = .applicant(transport.applicant)
        pendingPasses[transport.applicant.id] = transport.savedDecision
        pendingReviews[transport.applicant.id] = transport.savedDecision
        pendingAccepts[transport.applicant.id] = transport.savedDecision
        decisionRecoveryReady = [transport.applicant.id]
    }

    private func refresh(clearResults: Bool = false) async {
        refreshedQueues.append(clearResults)
    }

    // Insert production queue methods.

    func probe() async { await checkReviewAccess() }
    func observeAuth() async { await watchAuthChanges() }
    func watchAccessUntilCancelled() async {
        let task = Task { await watchReviewAccess() }
        await task.value
    }

    var canDecide: Bool { canReviewApplicants }
    var showsReviewContent: Bool { canShowReviewContent }
    var accessDenied: Bool { loadFailure == .accessDenied }

    func accepts(responseFrom context: Int, operation: UUID, actor: UUID) -> Bool {
        decisionResponseIsCurrent(
            generation: context, campaignID: campaignID, workspaceID: workspaceID,
            actorID: actor, operationID: operation
        )
    }
}

@main @MainActor private enum BrandApplicantAssignmentAccessTests {
    static func main() async throws {
        await foregroundStartsIndependentProbe()
        await firstVerificationGatesCachedContent()
        await allowedProbePreservesQueue()
        await denialClosesPrivateSheetsAndKeepsDurableRetries()
        await transientFailureDisablesDecisionsUntilRechecked()
        await staleProbeCannotChangeTheQueue()
        await authenticationWatcherDistinguishesReplacementFromRefresh()
        await authenticationWatcherRestartPreservesSessionIsolation()
        try await previewFallbackAndSessionPinning()
        print("Brand Applicants assignment checks passed for access loss, temporary failure, and exact session scope.")
    }

    private static func foregroundStartsIndependentProbe() async {
        let transport = AssignmentProbeTransport()
        let queue = AssignmentQueueFixture(transport)
        queue.scenePhase = .background
        await queue.watchAccessUntilCancelled()
        precondition(transport.reads.isEmpty)

        queue.scenePhase = .active
        transport.afterProbe = {
            withUnsafeCurrentTask { $0?.cancel() }
        }
        await queue.watchAccessUntilCancelled()
        verifyProbe(transport)
        precondition(queue.realtimeOwnerID == transport.ownerID && queue.realtimeConnectionGeneration == 9)
        precondition(queue.applicants == [transport.applicant] && queue.refreshedQueues.isEmpty)
        verifyNoDecisionWrite(transport)
    }

    private static func firstVerificationGatesCachedContent() async {
        let transport = AssignmentProbeTransport()
        let queue = AssignmentQueueFixture(transport)
        queue.didVerifyReviewAccess = false
        queue.reviewAccess = .checking
        queue.openedInitialApplicant = false
        queue.scopedInitialApplicant = transport.applicant
        precondition(!queue.showsReviewContent && !queue.canDecide)
        transport.result = .failure(URLError(.timedOut))
        await queue.probe()
        precondition(!queue.showsReviewContent && !queue.canDecide && queue.refreshedQueues.isEmpty)
        transport.result = .success(true)
        await queue.probe()
        precondition(queue.showsReviewContent && queue.canDecide)
        precondition(queue.refreshedQueues == [false], "Refresh the exact deep link once after access is verified")
        verifyProbe(transport, times: 2)
        verifyNoDecisionWrite(transport)
    }

    private static func allowedProbePreservesQueue() async {
        let transport = AssignmentProbeTransport()
        let queue = AssignmentQueueFixture(transport)
        let sheet = queue.sheetRoute
        let cursor = queue.cursor
        let operation = queue.activeDecisionOperationID
        let queueGeneration = queue.generation
        let decisionGeneration = queue.decisionContextGeneration
        let realtimeGeneration = queue.realtimeConnectionGeneration
        await queue.probe()
        verifyProbe(transport)
        precondition(queue.canDecide && queue.applicants == [transport.applicant])
        precondition(queue.sheetRoute == sheet && queue.cursor == cursor)
        precondition(queue.generation == queueGeneration && queue.decisionContextGeneration == decisionGeneration)
        precondition(queue.activeDecisionOperationID == operation)
        precondition(queue.realtimeConnectionGeneration == realtimeGeneration && queue.realtimeOwnerID == transport.ownerID)
        precondition(queue.refreshedQueues.isEmpty)
        verifyNoDecisionWrite(transport)
    }

    private static func denialClosesPrivateSheetsAndKeepsDurableRetries() async {
        for openDeal in [false, true] {
            let transport = AssignmentProbeTransport()
            let queue = AssignmentQueueFixture(transport)
            if openDeal {
                queue.sheetRoute = .acceptedDeal(dealID: UUID(), workspaceID: transport.workspaceID)
            }
            let originalDecision = queue.activeDecisionOperationID!
            let originalDecisionContext = queue.decisionContextGeneration
            let originalQueueGeneration = queue.generation
            transport.result = openDeal ? .success(false) : .failure(PostgrestError(code: "42501"))
            await queue.probe()
            verifyProbe(transport)
            precondition(queue.accessDenied && !queue.canDecide)
            precondition(!queue.didVerifyReviewAccess)
            precondition(queue.applicants.isEmpty && queue.sheetRoute == nil && queue.cursor == nil)
            precondition(queue.pendingPasses.isEmpty && queue.pendingReviews.isEmpty && queue.pendingAccepts.isEmpty)
            precondition(queue.decisionRecoveryReady.isEmpty && queue.activeDecisionOperationID == nil)
            precondition(queue.generation > originalQueueGeneration && queue.decisionContextGeneration > originalDecisionContext)
            precondition(!queue.accepts(responseFrom: originalDecisionContext, operation: originalDecision, actor: transport.ownerID))
            verifyNoDecisionWrite(transport)
        }
    }

    private static func transientFailureDisablesDecisionsUntilRechecked() async {
        let transport = AssignmentProbeTransport()
        let queue = AssignmentQueueFixture(transport)
        let oldOperation = queue.activeDecisionOperationID
        let sheet = queue.sheetRoute
        queue.refreshFailed = true
        transport.result = .failure(URLError(.timedOut))
        await queue.probe()
        precondition(!queue.canDecide && !queue.accessDenied)
        precondition(queue.applicants == [transport.applicant] && queue.sheetRoute == sheet)
        precondition(queue.pendingAccepts[transport.applicant.id] == transport.savedDecision)
        precondition(queue.activeDecisionOperationID == oldOperation)
        precondition(queue.refreshFailed, "Assignment checks do not replace independent applicant refresh state")
        transport.result = .success(true)
        await queue.probe()
        verifyProbe(transport, times: 2)
        precondition(queue.canDecide && queue.refreshFailed && queue.applicants == [transport.applicant])
        precondition(queue.didVerifyReviewAccess)
        precondition(queue.sheetRoute == sheet)
        verifyNoDecisionWrite(transport)
    }

    private static func staleProbeCannotChangeTheQueue() async {
        let changes: [(AssignmentProbeTransport, AssignmentQueueFixture) -> Void] = [
            { _, queue in queue.workspaceID = UUID() },
            { _, queue in queue.campaignID = UUID() },
            { _, queue in queue.scenePhase = .background },
            { transport, _ in transport.session = transport.makeSession(sessionID: UUID(), marker: "replacement") },
            { _, queue in queue.reviewAccessRequestID = UUID() },
        ]
        for replaceContext in changes {
            let transport = AssignmentProbeTransport()
            let queue = AssignmentQueueFixture(transport)
            let previousSheet = queue.sheetRoute
            transport.result = .failure(PostgrestError(code: "42501"))
            transport.afterProbe = { [weak transport, weak queue] in
                if let transport, let queue { replaceContext(transport, queue) }
            }
            await queue.probe()
            verifyProbe(transport)
            precondition(!queue.accessDenied && queue.applicants == [transport.applicant] && queue.sheetRoute == previousSheet)
            precondition(queue.activeDecisionOperationID != nil && queue.pendingAccepts[transport.applicant.id] != nil)
            verifyNoDecisionWrite(transport)
        }
    }

    private static func authenticationWatcherDistinguishesReplacementFromRefresh() async {
        let transport = AssignmentProbeTransport()
        let queue = AssignmentQueueFixture(transport)
        let replacementID = UUID()
        transport.authEvents = [
            (.initialSession, transport.makeSession()),
            (.tokenRefreshed, transport.makeSession(marker: "refresh")),
            (.signedIn, transport.makeSession(sessionID: replacementID, marker: "replacement")),
        ]
        let previousQueueGeneration = queue.generation
        let previousDecisionContext = queue.decisionContextGeneration
        await queue.observeAuth()
        precondition(queue.refreshedQueues == [true], "A new session for the same owner should reload once")
        precondition(queue.applicants.isEmpty && queue.sheetRoute == nil && !queue.canDecide)
        precondition(!queue.showsReviewContent)
        precondition(queue.generation > previousQueueGeneration && queue.decisionContextGeneration > previousDecisionContext)
        precondition(queue.activeDecisionOperationID == nil)
        verifyNoDecisionWrite(transport)
    }

    private static func authenticationWatcherRestartPreservesSessionIsolation() async {
        let transport = AssignmentProbeTransport()
        let queue = AssignmentQueueFixture(transport)
        precondition(queue.showsReviewContent && queue.canDecide)
        let replacement = transport.makeSession(sessionID: UUID(), marker: "replacement")
        transport.session = replacement
        transport.authEvents = [(.initialSession, replacement)]
        await queue.observeAuth()
        precondition(queue.refreshedQueues == [true], "Watcher restart cannot attach prior verification to a new session")
        precondition(queue.applicants.isEmpty && queue.sheetRoute == nil && !queue.showsReviewContent && !queue.canDecide)
        verifyNoDecisionWrite(transport)
    }

    private static func verifyProbe(_ transport: AssignmentProbeTransport, times: Int = 1) {
        precondition(transport.reads.count == times)
        for read in transport.reads {
            precondition(read.name == AssignmentProbeTransport.permissionRPC && read.token == transport.initialToken)
            precondition(read.arguments == [
                "p_campaign_id": transport.campaignID.uuidString,
                "p_workspace_id": transport.workspaceID.uuidString,
            ])
        }
    }

    private static func verifyNoDecisionWrite(_ transport: AssignmentProbeTransport) {
        precondition(transport.reads.allSatisfy {
            [AssignmentProbeTransport.permissionRPC, "campaigns", "list_brand_applicants"].contains($0.name)
        })
        precondition(transport.storedDecisionAttempts == [transport.savedDecision])
    }

    private static func previewFallbackAndSessionPinning() async throws {
        let transport = AssignmentProbeTransport()
        let request = {
            try await BrandApplicantsService.canReview(
                campaignID: transport.campaignID, workspaceID: transport.workspaceID, expectedSession: transport.identity
            )
        }
        transport.result = .failure(PostgrestError(code: "PGRST202"))
        do {
            _ = try await request()
            preconditionFailure("Production cannot substitute an older route for its access check")
        } catch let error as PostgrestError {
            precondition(error.code == "PGRST202")
        }
        verifyProbe(transport)

        transport.production = false
        transport.reads = []
        let allowed = try await request()
        precondition(allowed)
        precondition(transport.reads.map(\.name) == [AssignmentProbeTransport.permissionRPC, "campaigns", "list_brand_applicants"])
        precondition(transport.reads.allSatisfy { $0.token == transport.initialToken })
        let context = transport.reads[1]
        precondition(context.arguments == ["id": transport.campaignID.uuidString, "brand_workspace_id": transport.workspaceID.uuidString])
        precondition(context.columns == "brand_workspace_id,kind")
        let queue = transport.reads[2]
        precondition(queue.arguments["p_campaign_id"] == transport.campaignID.uuidString)
        precondition(queue.arguments["p_limit"] == "1" && queue.columns == "application_id")

        transport.reads = []
        transport.previewContextMatches = false
        let mismatched = try await request()
        precondition(!mismatched && transport.reads.count == 2)

        transport.reads = []
        let replacement = transport.makeSession(sessionID: UUID(), marker: "replacement")
        transport.session = replacement
        do {
            _ = try await request()
            preconditionFailure("A same-owner replacement session must be rejected before dispatch")
        } catch BrandApplicantsError.ownerChanged {}
        precondition(transport.reads.isEmpty)

        transport.session = transport.makeSession()
        transport.afterAuthRead = { [weak transport] in transport?.session = replacement }
        do {
            _ = try await request()
            preconditionFailure("An Auth snapshot replaced before RPC dispatch must be rejected")
        } catch BrandApplicantsError.ownerChanged {}
        precondition(transport.reads.isEmpty)

        transport.afterAuthRead = nil
        transport.session = transport.makeSession(marker: "refresh")
        transport.result = .success(true)
        let afterRefresh = try await request()
        precondition(afterRefresh && transport.reads.first?.token == transport.session?.accessToken)
        verifyNoDecisionWrite(transport)
    }
}
