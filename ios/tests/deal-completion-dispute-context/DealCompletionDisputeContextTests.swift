import Foundation

private func expect(_ condition: @autoclosure () -> Bool, _ message: String) {
    guard condition() else {
        fputs("FAIL: \(message)\n", stderr)
        exit(1)
    }
}

@main
private struct DealCompletionDisputeContextTests {
    @MainActor static func main() async {
        let dealID = UUID()
        let userID = UUID()

        expect(DealCompletionDisputeMutationContextPolicy.responseBelongsToCurrentContext(
            operationGeneration: 4,
            currentGeneration: 4,
            operationDealID: dealID,
            currentDealID: dealID,
            operationUserID: userID,
            currentUserID: userID,
            currentSessionUserID: userID
        ), "A dispute response applies only in the initiating deal and account context")

        expect(!DealCompletionDisputeMutationContextPolicy.responseBelongsToCurrentContext(
            operationGeneration: 4,
            currentGeneration: 5,
            operationDealID: dealID,
            currentDealID: dealID,
            operationUserID: userID,
            currentUserID: userID,
            currentSessionUserID: userID
        ), "A refresh or route invalidation must retain the exact attempt for retry")

        expect(!DealCompletionDisputeMutationContextPolicy.responseBelongsToCurrentContext(
            operationGeneration: 4,
            currentGeneration: 4,
            operationDealID: dealID,
            currentDealID: UUID(),
            operationUserID: userID,
            currentUserID: userID,
            currentSessionUserID: userID
        ), "A response for another deal cannot update the visible case")

        expect(!DealCompletionDisputeMutationContextPolicy.responseBelongsToCurrentContext(
            operationGeneration: 4,
            currentGeneration: 4,
            operationDealID: dealID,
            currentDealID: dealID,
            operationUserID: userID,
            currentUserID: UUID(),
            currentSessionUserID: UUID()
        ), "A response cannot update another account's private case state")

        expect(!DealCompletionDisputeMutationContextPolicy.responseBelongsToCurrentContext(
            operationGeneration: 4,
            currentGeneration: 4,
            operationDealID: dealID,
            currentDealID: dealID,
            operationUserID: userID,
            currentUserID: userID,
            currentSessionUserID: nil
        ), "A response after sign-out cannot clear its saved retry")

        await completionRecovery()
        await ParticipantDisputeFixture.checkRecovery()
        print("Deal completion dispute context tests passed.")
    }

    @MainActor private static func completionRecovery() async {
        let newer = DealCompletionStatus(contract_version: 8, can_submit: true)
        let ineligible = DealCompletionStatus(contract_version: 7, can_submit: false)
        let eligible = DealCompletionStatus(contract_version: 7, can_submit: true)
        let approved = DealCompletionResult(current_stage: "approved")
        let approvedStatus = DealCompletionStatus(contract_version: 7, can_submit: false, deal_stage: "approved")

        let superseded = await CompletionWorkspaceFixture.run([
            .receipt(.success(nil)), .status(newer), .receipt(.success(nil)), .clear
        ], allowSubmission: false)
        expect(superseded.savedAttempt == nil && superseded.status == newer && !superseded.failed,
               "Two exact misses and a newer signed version retire the saved request and expose the new status")
        expect(superseded.publishedStages.isEmpty, "Retiring a superseded request cannot report a stage change")

        let late = await CompletionWorkspaceFixture.run([
            .receipt(.success(nil)), .status(newer), .receipt(.success(approved)), .clear, .status(approvedStatus)
        ], allowSubmission: false)
        expect(late.savedAttempt == nil && late.publishedStages == [approved.current_stage],
               "A receipt arriving after the first lookup takes precedence over the newer agreement")

        let blocked = await CompletionWorkspaceFixture.run([
            .receipt(.success(nil)), .status(ineligible)
        ], allowSubmission: true)
        expect(blocked.savedAttempt != nil && blocked.status == ineligible && blocked.publishedStages.isEmpty,
               "Same-version ineligibility keeps the request and does not submit or clear it")

        let receiptOnly = await CompletionWorkspaceFixture.run([
            .receipt(.success(nil)), .status(eligible)
        ], allowSubmission: false)
        expect(receiptOnly.savedAttempt != nil && receiptOnly.publishedStages.isEmpty,
               "Checking a saved request cannot submit it if the server later reports eligibility")

        let retried = await CompletionWorkspaceFixture.run([
            .receipt(.success(nil)), .status(eligible), .submit(approved), .clear, .status(approvedStatus)
        ], allowSubmission: true)
        expect(retried.savedAttempt == nil && retried.publishedStages == [approved.current_stage],
               "An eligible retry reuses the original request and agreement version")

        let firstFailure = await CompletionWorkspaceFixture.run([.receipt(.failure(.offline))], allowSubmission: true)
        expect(firstFailure.savedAttempt != nil && firstFailure.notice != nil,
               "A failed receipt read leaves the saved request available")

        let secondFailure = await CompletionWorkspaceFixture.run([
            .receipt(.success(nil)), .status(newer), .receipt(.failure(.offline))
        ], allowSubmission: false)
        expect(secondFailure.savedAttempt != nil && secondFailure.status == newer && secondFailure.notice != nil,
               "A failed confirmation read cannot retire a saved request even after the signed agreement changes")
        let reopened = await CompletionWorkspaceFixture.run([
            .status(eligible), .receipt(.success(approved)), .clear, .status(approvedStatus)
        ], allowSubmission: nil)
        expect(reopened.savedAttempt == nil && reopened.status == approvedStatus &&
               reopened.publishedStages == [approved.current_stage],
               "Reopening confirms the saved approval and loads its authoritative stage without submitting again")

        let missing = await CompletionWorkspaceFixture.run([
            .status(eligible), .receipt(.success(nil))
        ], allowSubmission: nil)
        expect(missing.savedAttempt != nil && missing.status == eligible && missing.publishedStages.isEmpty,
               "An absent receipt on reopen never submits the saved attempt, even if still eligible")

        let offline = await CompletionWorkspaceFixture.run([
            .status(eligible), .receipt(.failure(.offline))
        ], allowSubmission: nil)
        expect(offline.savedAttempt != nil && offline.status == eligible && offline.notice != nil && !offline.failed,
               "A transient receipt failure preserves the current status and saved request")

        let replaced = await CompletionWorkspaceFixture.run([
            .status(eligible), .receipt(.success(approved))
        ], allowSubmission: nil, replaceSessionOnReceipt: true)
        expect(replaced.savedAttempt != nil && replaced.publishedStages.isEmpty,
               "A response from an earlier sign-in cannot clear or publish a recovered approval")
        print("Release completion recovery passed for supersession, late receipts, eligibility, replay, read-only reopen, and replaced sign-ins.")
    }
}

private enum DealDeliverableActorRole: String { case creator, brand }
private enum FixtureScenePhase { case active, background }
private struct DealCompletionDispute {
    let id: UUID
    let status: DealCompletionDisputeStatus
    let version: Int
    let creator_can_respond: Bool
}
private struct DealDeliverableTitle {
    let deliverable_id: UUID
    let current_version: Int
}
private enum EmailRecoverySessionPolicy {
    struct Identity: Equatable {
        let ownerID: UUID
        let sessionID: UUID?
    }
}

@MainActor private enum CosignBackend {
    static var authBackendURL: URL? = URL(string: "https://staging.example.test")!
}

@MainActor private final class ParticipantDisputeFixture {
    enum Step {
        case receipt(DealCompletionDisputeReceiptLookup)
        case receiptFailure(DealCompletionDisputeError)
        case submit
        case clear
        case refresh(DealCompletionDispute, preservingFeedback: Bool)
    }

    static var active: ParticipantDisputeFixture?
    let dealID = UUID()
    let disputeID = UUID()
    let ownerID = UUID()
    var role: DealDeliverableActorRole = .creator
    var stage: CosignDealStage? = .brandDispute
    var notificationID: UUID?
    var verifiedSession: EmailRecoverySessionPolicy.Identity?
    var currentSession: EmailRecoverySessionPolicy.Identity?
    var pendingAttempt: SavedDealCompletionDisputeAttempt?
    var receiptLookup: DealCompletionDisputeReceiptLookup?
    var dispute: DealCompletionDispute?
    var deliverables: [DealDeliverableTitle] = []
    var requestGeneration = 1
    var contextKey = "authorized-case-route"
    var loadedContextKey: String? = "authorized-case-route"
    var scenePhase = FixtureScenePhase.active
    var operationID: UUID?
    var note: String?
    var answer = "Saved local response draft"
    var didFail = false
    var isLoading = false
    var onStageChange: ((CosignDealStage) -> Void)?
    var publishedStages: [CosignDealStage] = []
    var steps: [Step] = []
    var afterReceipt: (() -> Void)?

    init(legacy: Bool = false) {
        let session = EmailRecoverySessionPolicy.Identity(ownerID: ownerID, sessionID: UUID())
        verifiedSession = session
        currentSession = session
        dispute = .init(id: disputeID, status: .open, version: 1, creator_can_respond: true)
        pendingAttempt = .init(attempt: .respond(.init(
            dealID: dealID, disputeID: disputeID, expectedVersion: 1,
            response: "The work matches the approved deliverable.", requestID: UUID()
        )), backendURL: legacy ? nil : CosignBackend.authBackendURL)
        onStageChange = { [weak self] in self?.publishedStages.append($0) }
    }

    private var isBusy: Bool { operationID != nil }

    func next() -> Step {
        guard !steps.isEmpty else { fatalError("Unexpected extra dispute action") }
        return steps.removeFirst()
    }

    func run(_ steps: [Step]) async {
        precondition(Self.active == nil)
        Self.active = self
        defer { Self.active = nil }
        self.steps = steps
        await perform(pendingAttempt!)
        expect(self.steps.isEmpty && !isBusy, "Every expected action must finish and release the busy state")
    }

    private func load(preservingFeedback: Bool = false) async {
        guard case let .refresh(fresh, expectedPreservation) = next(), expectedPreservation == preservingFeedback else {
            fatalError("Unexpected dispute refresh or confirmation handling")
        }
        dispute = fresh
    }

    private var originalReceipt: DealCompletionDisputeReceiptLookup {
        .committed(.init(dispute_id: disputeID, resulting_status: .creatorResponded, resulting_stage: "brand_dispute"))
    }

    static func checkRecovery() async {
        let confirmed = ParticipantDisputeFixture()
        let resolved = DealCompletionDispute(id: confirmed.disputeID, status: .brandUpheld, version: 3, creator_can_respond: false)
        await confirmed.run([.receipt(confirmed.originalReceipt), .clear, .refresh(resolved, preservingFeedback: true)])
        expect(confirmed.pendingAttempt == nil && confirmed.answer.isEmpty && confirmed.dispute?.status == .brandUpheld,
               "The exact saved response is confirmed without a resend and the newer resolution replaces the open case")
        expect(confirmed.publishedStages.isEmpty, "A historical dispute receipt must not publish the original deal stage")

        let stale = ParticipantDisputeFixture()
        stale.stage = .inProgress
        stale.dispute = .init(id: stale.disputeID, status: .brandUpheld, version: 3, creator_can_respond: false)
        await stale.run([.receipt(.absent)])
        expect(stale.pendingAttempt != nil, "An exact absence after a stage change must not send or automatically discard")

        let legacy = ParticipantDisputeFixture(legacy: true)
        await legacy.run([.receipt(.absent)])
        expect(legacy.pendingAttempt != nil, "An unbound legacy attempt may check a receipt but cannot be submitted")
        await legacy.run([.receipt(.unsupported)])
        expect(legacy.pendingAttempt != nil, "A server without receipt support cannot submit a legacy attempt")
        let legacyConfirmed = DealCompletionDispute(id: legacy.disputeID, status: .creatorResponded, version: 2, creator_can_respond: false)
        await legacy.run([.receipt(legacy.originalReceipt), .clear, .refresh(legacyConfirmed, preservingFeedback: true)])
        expect(legacy.pendingAttempt == nil, "An unbound legacy attempt can still clear its exact committed receipt")

        let eligible = ParticipantDisputeFixture()
        let responded = DealCompletionDispute(id: eligible.disputeID, status: .creatorResponded, version: 2, creator_can_respond: false)
        await eligible.run([.receipt(.absent), .submit, .clear, .refresh(responded, preservingFeedback: true)])
        expect(eligible.pendingAttempt == nil && eligible.dispute?.status == .creatorResponded,
               "An eligible scoped retry reuses exactly the saved case and request after checking its receipt")

        let compatible = ParticipantDisputeFixture()
        let onOlderServer = DealCompletionDispute(id: compatible.disputeID, status: .creatorResponded, version: 2, creator_can_respond: false)
        await compatible.run([.receipt(.unsupported), .submit, .clear, .refresh(onOlderServer, preservingFeedback: true)])
        expect(compatible.pendingAttempt == nil && compatible.dispute?.status == .creatorResponded,
               "An older server may accept only the unchanged request already scoped to that backend")

        let failedRead = ParticipantDisputeFixture()
        await failedRead.run([.receiptFailure(.retryable)])
        expect(failedRead.pendingAttempt != nil && failedRead.note != nil, "A failed receipt read must preserve the request")

        let staleSession = ParticipantDisputeFixture()
        staleSession.afterReceipt = { [weak staleSession] in
            guard let staleSession else { return }
            staleSession.currentSession = .init(ownerID: staleSession.ownerID, sessionID: UUID())
        }
        await staleSession.run([.receipt(staleSession.originalReceipt)])
        expect(staleSession.pendingAttempt != nil && staleSession.publishedStages.isEmpty && staleSession.note == nil,
               "A late receipt for a previous session of the same user must not clear the saved request or change UI")

        let changedPending = ParticipantDisputeFixture()
        let replacement = SavedDealCompletionDisputeAttempt(attempt: .respond(.init(
            dealID: changedPending.dealID, disputeID: changedPending.disputeID, expectedVersion: 1,
            response: "This other response changed while confirmation was pending.", requestID: UUID()
        )), backendURL: CosignBackend.authBackendURL)
        changedPending.afterReceipt = { [weak changedPending] in changedPending?.pendingAttempt = replacement }
        await changedPending.run([.receipt(changedPending.originalReceipt)])
        expect(changedPending.pendingAttempt == replacement && changedPending.publishedStages.isEmpty,
               "A receipt cannot clear a replacement attempt in the same account and route")

        let wrongNotice = ParticipantDisputeFixture()
        wrongNotice.notificationID = UUID()
        wrongNotice.dispute = .init(id: UUID(), status: .open, version: 1, creator_can_respond: true)
        await wrongNotice.run([])
        expect(wrongNotice.pendingAttempt != nil, "A Creator notice cannot check or submit a response for a different case")
        wrongNotice.notificationID = nil
        await wrongNotice.run([.receipt(.absent)])
        expect(wrongNotice.pendingAttempt != nil, "The general deal route can read an old receipt, but cannot resubmit it in a newer case")

        let wrongBackend = ParticipantDisputeFixture()
        wrongBackend.pendingAttempt = .init(attempt: wrongBackend.pendingAttempt!.attempt,
                                             backendURL: URL(string: "https://other.example.test")!)
        await wrongBackend.run([.receipt(.absent)])
        expect(wrongBackend.pendingAttempt != nil, "A saved request for a different backend cannot be replayed")

        let brand = ParticipantDisputeFixture()
        brand.role = .brand
        brand.stage = .creatorMarkedComplete
        brand.dispute = nil
        let filing = DealCompletionDisputeFileAttempt(dealID: brand.dealID, expectedStage: "creator_marked_complete",
            deliverableID: UUID(), expectedDeliverableVersion: 2, reason: .qualityConcern,
            statement: "The work differs from the agreed scope.", requestID: UUID())
        brand.pendingAttempt = .init(attempt: .file(filing), backendURL: CosignBackend.authBackendURL)
        brand.deliverables = [.init(deliverable_id: filing.deliverableID, current_version: 3)]
        await brand.run([.receipt(.absent)])
        expect(brand.pendingAttempt != nil, "A changed approved item version must not resend the old filing")
        brand.deliverables = [.init(deliverable_id: filing.deliverableID, current_version: 2)]
        let opened = DealCompletionDispute(id: brand.disputeID, status: .open, version: 1, creator_can_respond: true)
        await brand.run([.receipt(.absent), .submit, .clear, .refresh(opened, preservingFeedback: true)])
        expect(brand.pendingAttempt == nil && brand.publishedStages == [.brandDispute],
               "A currently eligible Brand filing resends the exact item/request and applies only its current response stage")
        print("Participant dispute recovery passed for committed and absent receipts, later resolution, scoped exact replay, and stale sessions/routes.")
    }

    // Insert production participant dispute methods.
}

@MainActor private enum DealCompletionDisputesService {
    static func receipt(for attempt: DealCompletionDisputeAttempt,
                        expectedSession: EmailRecoverySessionPolicy.Identity) async throws -> DealCompletionDisputeReceiptLookup {
        let fixture = ParticipantDisputeFixture.active!
        expect(attempt == fixture.pendingAttempt?.attempt && expectedSession == fixture.verifiedSession,
               "Receipt lookup must use the exact saved attempt and captured session")
        let step = fixture.next()
        fixture.afterReceipt?()
        switch step {
        case .receipt(let result): return result
        case .receiptFailure(let failure): throw failure
        default: fatalError("Unexpected participant receipt lookup")
        }
    }

    static func respond(_ attempt: DealCompletionDisputeResponseAttempt,
                        expectedSession: EmailRecoverySessionPolicy.Identity) async throws -> DealCompletionDisputeMutationResult {
        let fixture = ParticipantDisputeFixture.active!
        expect(fixture.pendingAttempt?.attempt == .respond(attempt) && expectedSession == fixture.verifiedSession,
               "Submitting a retry must preserve the case, version, response, request ID and session")
        guard case .submit = fixture.next() else { fatalError("Unexpected participant response submission") }
        return .init(dispute_id: attempt.disputeID, status: .creatorResponded, version: 2,
                     deal_stage: "brand_dispute", occurred_at: "2026-12-02T12:00:00Z")
    }

    static func file(_ attempt: DealCompletionDisputeFileAttempt,
                     expectedSession: EmailRecoverySessionPolicy.Identity) async throws -> DealCompletionDisputeMutationResult {
        let fixture = ParticipantDisputeFixture.active!
        expect(fixture.pendingAttempt?.attempt == .file(attempt) && expectedSession == fixture.verifiedSession,
               "A filing retry must preserve the exact item, version, statement, request ID and session")
        guard case .submit = fixture.next() else { fatalError("Unexpected participant filing submission") }
        return .init(dispute_id: fixture.disputeID, status: .open, version: 1,
                     deal_stage: "brand_dispute", occurred_at: "2026-12-02T12:00:00Z")
    }

    static func participantError(_ error: Error) -> DealCompletionDisputeError {
        (error as? DealCompletionDisputeError) ?? .retryable
    }
}

@MainActor private enum DealCompletionDisputeAttemptStore {
    static func clear(_ saved: SavedDealCompletionDisputeAttempt, userID: UUID) throws {
        let fixture = ParticipantDisputeFixture.active!
        expect(saved == fixture.pendingAttempt && userID == fixture.ownerID,
               "Only the exact saved participant request can be cleared")
        guard case .clear = fixture.next() else { fatalError("Unexpected participant attempt removal") }
    }
}

private enum DealCompletionOperation: Equatable { case markComplete, approveCompletion }

private struct DealPaymentActionAttempt: Equatable {
    struct Action: Equatable { let completionOperation: DealCompletionOperation? }

    let dealID: UUID
    let action: Action
    let completionContractVersion: Int?
    let requestID: UUID
}

private struct DealCompletionStatus: Equatable {
    let contract_version: Int?
    let can_submit: Bool
    var deal_stage = "creator_marked_complete"
    var operation: DealCompletionOperation { .approveCompletion }
}

private struct DealCompletionResult { let current_stage: String }
private struct PostgrestError: Error { let code: String? }
private enum ReceiptError: Error { case offline }

@MainActor private final class CompletionWorkspaceFixture {
    enum Step {
        case receipt(Result<DealCompletionResult?, ReceiptError>)
        case status(DealCompletionStatus)
        case submit(DealCompletionResult)
        case clear
    }

    static var active: CompletionWorkspaceFixture?

    let dealID = UUID()
    let workspaceID: UUID? = UUID()
    let expectedOwnerID = UUID()
    let operation = DealCompletionOperation.approveCompletion
    var scenePhase = FixtureScenePhase.active
    private var session: EmailRecoverySessionPolicy.Identity!
    var expectedSession: EmailRecoverySessionPolicy.Identity { session }
    private var activeScope: Scope?
    private var loadedScope: Scope?
    private var approvalReview: Review?
    private var currentReview: Review? { nil }
    var persistedAttempt: DealPaymentActionAttempt?
    var replaceSessionOnReceipt = false
    var generation = 0
    var busy = false
    var failed = false
    var savedAttempt: DealPaymentActionAttempt?
    var status: DealCompletionStatus?
    var notice: String?
    var onStageChange: ((String) -> Void)?
    var publishedStages: [String] = []
    private var steps: [Step]

    private init(_ steps: [Step]) { self.steps = steps }

    static func run(
        _ steps: [Step], allowSubmission: Bool?, replaceSessionOnReceipt: Bool = false
    ) async -> CompletionWorkspaceFixture {
        let fixture = CompletionWorkspaceFixture(steps)
        active = fixture
        defer { active = nil }
        let attempt = DealPaymentActionAttempt(
            dealID: fixture.dealID, action: .init(completionOperation: fixture.operation),
            completionContractVersion: 7, requestID: UUID()
        )
        let session = EmailRecoverySessionPolicy.Identity(ownerID: fixture.expectedOwnerID, sessionID: UUID())
        let scope = Scope(session: session, dealID: fixture.dealID, workspaceID: fixture.workspaceID)
        fixture.session = session
        fixture.activeScope = scope
        fixture.loadedScope = scope
        fixture.savedAttempt = attempt
        fixture.persistedAttempt = attempt
        fixture.replaceSessionOnReceipt = replaceSessionOnReceipt
        fixture.onStageChange = { [weak fixture] in fixture?.publishedStages.append($0) }
        if let allowSubmission {
            await fixture.perform(attempt, in: scope, allowSubmission: allowSubmission)
        } else {
            await fixture.refresh()
        }
        expect(fixture.steps.isEmpty && !fixture.busy, "All expected calls finish and clear the busy state")
        return fixture
    }

    func next() -> Step {
        expect(!steps.isEmpty, "Unexpected extra completion recovery call")
        return steps.removeFirst()
    }

    func checkRequest(dealID: UUID, operation: DealCompletionOperation, version: Int?, requestID: UUID, ownerID: UUID) {
        expect(dealID == self.dealID && operation == self.operation && ownerID == expectedOwnerID,
               "Completion recovery uses the exact deal, operation, and account")
        expect(version == savedAttempt?.completionContractVersion && requestID == savedAttempt?.requestID,
               "Completion recovery preserves the original signed version and request ID")
    }

    func replaceSessionAfterReceiptIfRequested() {
        guard replaceSessionOnReceipt else { return }
        let replacement = EmailRecoverySessionPolicy.Identity(ownerID: expectedOwnerID, sessionID: UUID())
        activeScope = Scope(session: replacement, dealID: dealID, workspaceID: workspaceID)
    }

    // Insert the production completion mutation and context guard.
}

@MainActor private enum DealPaymentsService {
    static func completionReceipt(
        dealID: UUID, operation: DealCompletionOperation, expectedContractVersion: Int?, requestID: UUID,
        expectedOwnerID: UUID, expectedSession: EmailRecoverySessionPolicy.Identity
    ) async throws -> DealCompletionResult? {
        let fixture = CompletionWorkspaceFixture.active!
        fixture.checkRequest(dealID: dealID, operation: operation, version: expectedContractVersion,
                             requestID: requestID, ownerID: expectedOwnerID)
        expect(expectedSession == fixture.expectedSession, "Receipt must use the initiating session")
        guard case let .receipt(result) = fixture.next() else { fatalError("Unexpected receipt lookup") }
        fixture.replaceSessionAfterReceiptIfRequested()
        return try result.get()
    }

    static func completionStatus(
        dealID: UUID, workspaceID: UUID?, expectedOwnerID: UUID, expectedSession: EmailRecoverySessionPolicy.Identity
    ) async throws -> DealCompletionStatus {
        let fixture = CompletionWorkspaceFixture.active!
        expect(dealID == fixture.dealID && workspaceID == fixture.workspaceID && expectedOwnerID == fixture.expectedOwnerID,
               "Completion refresh is pinned to the authorized deal, workspace and owner")
        expect(expectedSession == fixture.expectedSession, "Status must use the initiating session")
        guard case let .status(status) = fixture.next() else { fatalError("Unexpected status lookup") }
        return status
    }

    static func submitCompletion(
        dealID: UUID, operation: DealCompletionOperation, expectedContractVersion: Int, requestID: UUID,
        expectedOwnerID: UUID, expectedSession: EmailRecoverySessionPolicy.Identity
    ) async throws -> DealCompletionResult {
        let fixture = CompletionWorkspaceFixture.active!
        fixture.checkRequest(dealID: dealID, operation: operation, version: expectedContractVersion,
                             requestID: requestID, ownerID: expectedOwnerID)
        expect(expectedSession == fixture.expectedSession, "Submission must use the initiating session")
        guard case let .submit(result) = fixture.next() else { fatalError("Unexpected completion write") }
        return result
    }
}

private enum DealPaymentAuthContextPolicy {
    static func isAccessDenial(_ code: String?) -> Bool { code == "42501" || code == "28000" }
}

@MainActor private enum DealPaymentActionAttemptStore {
    static func load(userID: UUID, dealID: UUID) throws -> DealPaymentActionAttempt? {
        let fixture = CompletionWorkspaceFixture.active!
        expect(userID == fixture.expectedOwnerID && dealID == fixture.dealID, "Only the original account and deal may load the saved request")
        return fixture.persistedAttempt
    }

    static func clear(_ attempt: DealPaymentActionAttempt, userID: UUID) throws {
        let fixture = CompletionWorkspaceFixture.active!
        expect(attempt == fixture.savedAttempt && userID == fixture.expectedOwnerID,
               "Clearing an attempt is scoped to the original request and account")
        guard case .clear = fixture.next() else { fatalError("Unexpected clearing of a saved request") }
        fixture.persistedAttempt = nil
    }
}
