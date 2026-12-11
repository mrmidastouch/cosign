import Foundation

@main
enum DealPaymentEventHistoryTests {
    @MainActor static func main() async throws {
        let dealID = UUID(uuidString: "b840fa5e-01a6-44fb-8e89-50b00676e267")!
        let otherDealID = UUID(uuidString: "3c3d1e60-668e-455d-a553-7ecbd900ac0c")!
        let event = DealPaymentHistoryEvent(
            event_id: 42,
            deal_id: dealID,
            event_type: .fundsCleared,
            occurred_at: "2026-11-03T10:15:30.123Z",
            recorded_at: "2026-11-03T10:15:31Z",
            has_more: true
        )

        precondition(event.id == 42, "Payment history events need a stable row identity.")
        precondition(event.isValid(for: dealID), "A valid event for this deal was rejected.")
        precondition(!event.isValid(for: otherDealID), "An event from another deal was accepted.")
        precondition(
            DealPaymentTimestamp.date(from: "2026-11-03T10:15:30.123Z") != nil,
            "Fractional ISO-8601 timestamps should decode."
        )
        precondition(
            DealPaymentTimestamp.date(from: "2026-11-03T10:15:30Z") != nil,
            "Whole-second ISO-8601 timestamps should decode."
        )
        precondition(
            DealPaymentTimestamp.date(from: "not-a-timestamp") == nil,
            "Malformed timestamps must not be presented as valid history."
        )

        let invalidID = DealPaymentHistoryEvent(
            event_id: 0,
            deal_id: dealID,
            event_type: .fundsCleared,
            occurred_at: event.occurred_at,
            recorded_at: event.recorded_at,
            has_more: false
        )
        precondition(!invalidID.isValid(for: dealID), "A non-positive event ID was accepted.")

        let invalidOccurredAt = DealPaymentHistoryEvent(
            event_id: 43,
            deal_id: dealID,
            event_type: .fundsReceived,
            occurred_at: "invalid",
            recorded_at: event.recorded_at,
            has_more: false
        )
        precondition(
            !invalidOccurredAt.isValid(for: dealID),
            "A malformed occurrence timestamp was accepted."
        )

        let invalidRecordedAt = DealPaymentHistoryEvent(
            event_id: 44,
            deal_id: dealID,
            event_type: .fundsReceived,
            occurred_at: event.occurred_at,
            recorded_at: "invalid",
            has_more: false
        )
        precondition(
            !invalidRecordedAt.isValid(for: dealID),
            "A malformed recording timestamp was accepted."
        )

        let titles = DealPaymentHistoryEventType.allCases.map(\.title)
        precondition(
            DealPaymentHistoryEventType.allCases.count == 9 &&
                titles.allSatisfy { !$0.isEmpty } && Set(titles).count == titles.count,
            "Every payment event type needs a distinct safe display label."
        )
        precondition(
            DealPaymentHistoryEventType.obligationCreated.title == "Payment obligation recorded" &&
                DealPaymentHistoryEventType.fundingRefundRecorded.title ==
                    "Provider confirmed a Brand refund" &&
                DealPaymentHistoryEventType.fundingChargebackRecorded.title ==
                    "Provider confirmed a lost chargeback",
            "Payment adjustments must have accurate, user-readable labels."
        )

        let json = """
        {
          "event_id": 45,
          "deal_id": "\(dealID.uuidString)",
          "event_type": "funds_cleared",
          "occurred_at": "2026-11-03T10:15:30.123Z",
          "recorded_at": "2026-11-03T10:15:31Z",
          "has_more": false
        }
        """
        let decoded = try JSONDecoder().decode(
            DealPaymentHistoryEvent.self,
            from: Data(json.utf8)
        )
        precondition(
            decoded.event_type == .fundsCleared && decoded.isValid(for: dealID),
            "The hosted payment history response did not decode into a valid event."
        )
        let testReceipt = try JSONDecoder().decode(
            DealPaymentHistoryEvent.self,
            from: Data(json.replacingOccurrences(of: "funds_cleared", with: "stripe_test_funds_received").utf8)
        )
        precondition(
            testReceipt.event_type == .stripeTestFundsReceived && testReceipt.isValid(for: dealID) &&
                testReceipt.event_type.title == "Stripe Test payment received",
            "A verified Test receipt needs its own history label."
        )

        try paymentRecordsSnapshot(dealID: dealID)
        try await paymentRecordsRefresh(dealID: dealID)
        paymentRecordsAvailability()
        print("Deal payment event history model tests passed.")
    }

    private static func paymentRecordsSnapshot(dealID: UUID) throws {
        let obligationID = UUID()
        let preflight = DealPaymentPreflight(
            deal_id: dealID, contract_version: 7, amount_minor: 4200, currency_code: "USD",
            obligation_id: obligationID, funding_status: .notReceived, submission_status: .notReported,
            payment_version: 2, status_at: "2026-11-03T10:15:31Z", can_create_obligation: false,
            reason_code: "obligation_exists"
        )
        precondition(preflight.isValid)
        func cycle(version: Int = 7, obligationID: UUID = obligationID) -> DealPaymentCycle {
            DealPaymentCycle(
                deal_id: dealID, contract_version: version, installment_sequence: 1, installment_count: 1,
                payment_schedule: "on_completion", due_on: nil, amount_minor: 4200, currency_code: "USD",
                contract_total_amount_minor: 4200, obligation_id: obligationID, funding_status: .notReceived,
                submission_status: .notReported, payment_version: 2, deliverable_count: 1,
                approved_deliverable_count: 1, cycle_state: .paymentDue
            )
        }
        func event(_ id: Int64, more: Bool = true) -> DealPaymentHistoryEvent {
            DealPaymentHistoryEvent(event_id: id, deal_id: dealID, event_type: .fundsCleared,
                                    occurred_at: "2026-11-03T10:15:30Z", recorded_at: "2026-11-03T10:15:31Z", has_more: more)
        }
        func rejectsMismatch(_ operation: () throws -> Void) throws {
            do {
                try operation()
                preconditionFailure("Mismatched payment records were accepted")
            } catch DealPaymentsServiceError.mismatchedResult {}
        }

        precondition(DealPaymentCycle.validateSchedule([cycle()], dealID: dealID))
        try rejectsMismatch { _ = try DealPaymentRecordsSnapshot(preflight: preflight, cycles: [cycle(version: 8)], events: []) }
        try rejectsMismatch { _ = try DealPaymentRecordsSnapshot(preflight: preflight, cycles: [cycle(obligationID: UUID())], events: []) }
        let withoutCycles = try DealPaymentRecordsSnapshot(preflight: preflight, cycles: [], events: [])
        precondition(withoutCycles.preflight.obligation_id == obligationID && withoutCycles.nextEventID == nil)

        var records = try DealPaymentRecordsSnapshot(preflight: preflight, cycles: [cycle()], events: [event(42), event(40)])
        precondition(records.events.map(\.id) == [42, 40] && records.nextEventID == 40)
        try rejectsMismatch { try records.append([event(41)]) }
        try rejectsMismatch { try records.append([event(40), event(38)]) }
        precondition(records.events.map(\.id) == [42, 40] && records.nextEventID == 40)
        try records.append([event(38), event(37)])
        precondition(records.events.map(\.id) == [42, 40, 38, 37] && records.nextEventID == 37)
        precondition(records.matchesNewestEvents([event(42), event(40)]))
        precondition(!records.matchesNewestEvents([event(42), event(40, more: false)]))
        try rejectsMismatch { try records.append([event(39)]) }
        try records.append([event(36, more: false)])
        precondition(records.events.map(\.id) == [42, 40, 38, 37, 36] && records.nextEventID == nil)
        try rejectsMismatch { try records.append([event(35, more: false)]) }

        var noRemainingEvents = try DealPaymentRecordsSnapshot(preflight: preflight, cycles: [], events: [event(42)])
        try noRemainingEvents.append([])
        precondition(noRemainingEvents.events.map(\.id) == [42] && noRemainingEvents.nextEventID == nil)
        print("Deal payment records reconcile contract versions and obligations, advance and exhaust pages, and reject stale pages.")
    }

    private static func paymentRecordsAvailability() {
        let flag = NativeDealPaymentRecords.flag
        let environment = "COSIGN_BACKEND_ENVIRONMENT"
        let endpoint = "COSIGN_SUPABASE_URL"
        let workspace = NativeWorkspaceAvailability.releaseFlag
        let marketplace = NativeCampaignMarketplace.releaseFlag
        precondition(flag == "COSIGN_ENABLE_IOS_DEAL_PAYMENT_RECORDS")
        var info: [String: Any] = [
            environment: "production", workspace: "YES", marketplace: "YES",
            endpoint: "https://\(SupabaseBackendHostPolicy.productionProjectHost)",
            "COSIGN_ENABLE_CREATOR_DEALS_PREVIEW": "YES", "COSIGN_ENABLE_CREATOR_DEAL_WORKSPACE_PREVIEW": "YES",
        ]
        func enabled(_ configured: Bool = true) -> Bool {
            NativeDealPaymentRecords.isEnabled(info: info, backendConfigured: configured)
        }
        precondition(!enabled())
        for off: Any in ["", "NO", "yes", true] {
            info[flag] = off
            precondition(!enabled())
        }
        info[flag] = "YES"
        for host in [SupabaseBackendHostPolicy.productionProjectHost, SupabaseBackendHostPolicy.productionCustomHost] {
            info[endpoint] = "https://\(host)"
            precondition(enabled() && !enabled(false))
        }
        for prerequisite in [marketplace, workspace] {
            info[prerequisite] = "NO"
            precondition(!enabled(), "Preview flags cannot substitute for a Production prerequisite")
            info[prerequisite] = "YES"
        }
        info[endpoint] = "https://\(SupabaseBackendHostPolicy.stagingProjectHost)"
        precondition(!enabled())
        info[endpoint] = "https://\(SupabaseBackendHostPolicy.productionCustomHost)/payment"
        precondition(!enabled())

        info[environment] = "staging"
        info[workspace] = "NO"
        info[marketplace] = "NO"
        for host in [SupabaseBackendHostPolicy.stagingProjectHost, SupabaseBackendHostPolicy.stagingCustomHost] {
            info[endpoint] = "https://\(host)"
            info[flag] = "NO"
            precondition(!enabled())
            info[flag] = "YES"
            precondition(enabled() && !enabled(false))
        }
        let staging = SupabaseBackendHostPolicy.stagingCustomHost
        for invalid in [
            "not a URL", "http://\(staging)", "https://\(staging).invalid", "https://user@\(staging)",
            "https://\(staging):443", "https://\(staging)/payment", "https://\(staging)?x=1", "https://\(staging)#payment",
            "https://\(SupabaseBackendHostPolicy.productionProjectHost)",
        ] {
            info[endpoint] = invalid
            precondition(!enabled())
        }
        info[endpoint] = "https://\(staging)"
        for unknown in ["development", "preview", "unknown"] {
            info[environment] = unknown
            precondition(!enabled())
        }
        info.removeValue(forKey: environment)
        precondition(!enabled())
        print("Deal payment records default off and require the exact opt-in, validated Production gates or an approved Staging host.")
    }
}

private struct Session {
    struct User { let id: UUID }
    let user: User
    let accessToken: String
}

private struct PostgrestError: Error { let code: String? }

@MainActor
private enum CosignBackend {
    static let dealPaymentRecordsEnabled = true
    static var activeSession: Session?
    static var client: Client { get throws { Client(auth: .init(currentSession: activeSession)) } }

    struct Client {
        struct Auth { let currentSession: Session? }
        let auth: Auth
    }
}

@MainActor
private enum EmailAuthService {
    // Insert production payment-record Auth methods.
}

private enum ScenePhase { case active, inactive }

@MainActor
private enum DealPaymentsService {
    enum Read: Equatable { case preflight, cycles, history(Int64?), work }

    static var fixture: Fixture?

    struct Fixture {
        let preflight: DealPaymentPreflight
        let cycles: [DealPaymentCycle]
        let session: EmailRecoverySessionPolicy.Identity
        var newestEventID: Int64 = 60
        var calls: [Read] = []
        var failure: Read?
        var beforeResponse: ((Read) -> Void)?
    }

    private static func read(_ call: Read, dealID: UUID, owner: UUID,
                             session: EmailRecoverySessionPolicy.Identity?) async throws {
        guard let current = fixture else { preconditionFailure("Install the payment records response fixture.") }
        precondition(dealID == current.preflight.deal_id && owner == current.session.ownerID && session == current.session,
                     "A payment records read drifted from the selected deal or exact initiating session.")
        fixture?.calls.append(call)
        await Task.yield()
        current.beforeResponse?(call)
        if current.failure == call { throw PostgrestError(code: "08006") }
    }

    static func preflight(dealID: UUID, expectedOwnerID: UUID,
                          expectedSession: EmailRecoverySessionPolicy.Identity? = nil) async throws -> DealPaymentPreflight {
        try await read(.preflight, dealID: dealID, owner: expectedOwnerID, session: expectedSession)
        return fixture!.preflight
    }

    static func paymentCycles(dealID: UUID, expectedOwnerID: UUID,
                              expectedSession: EmailRecoverySessionPolicy.Identity? = nil) async throws -> [DealPaymentCycle] {
        try await read(.cycles, dealID: dealID, owner: expectedOwnerID, session: expectedSession)
        return fixture!.cycles
    }

    static func history(dealID: UUID, expectedOwnerID: UUID, beforeEventID: Int64? = nil, limit: Int = 25,
                        expectedSession: EmailRecoverySessionPolicy.Identity? = nil) async throws -> [DealPaymentHistoryEvent] {
        precondition(limit == 25)
        try await read(.history(beforeEventID), dealID: dealID, owner: expectedOwnerID, session: expectedSession)
        let upper = min(fixture!.newestEventID, (beforeEventID ?? Int64.max) - 1)
        guard upper >= 1 else { return [] }
        let lower = max(1, upper - Int64(limit) + 1)
        return stride(from: upper, through: lower, by: -1).map { id in
            DealPaymentHistoryEvent(event_id: id, deal_id: dealID, event_type: .fundingRefundRecorded,
                                    occurred_at: "2026-11-03T10:15:30Z", recorded_at: "2026-11-03T10:15:31Z",
                                    has_more: lower > 1)
        }
    }

    static func paymentCycleWork(dealID: UUID, contractVersion: Int, expectedOwnerID: UUID,
                                 expectedSession: EmailRecoverySessionPolicy.Identity? = nil) async throws -> [DealPaymentCycleWork]? {
        try await read(.work, dealID: dealID, owner: expectedOwnerID, session: expectedSession)
        return nil
    }
}

@MainActor
private final class OpenPaymentRecords {
    let dealID: UUID
    let expectedOwnerID: UUID
    var scenePhase = ScenePhase.active
    private var observedSession: EmailRecoverySessionPolicy.Identity?
    private(set) var snapshot: DealPaymentRecordsSnapshot?
    private var loadedScope: Scope?
    private var requestID: UUID?
    private var lastReadID: UUID?
    private(set) var failure: String?

    init(dealID: UUID, ownerID: UUID) {
        self.dealID = dealID
        expectedOwnerID = ownerID
        observedSession = EmailAuthService.activeRecoveryIdentity
    }

    // Insert production payment-record view methods.

    func open() async { await load() }
    func loadEarlier() async {
        guard let cursor = snapshot?.nextEventID else { preconditionFailure("The test requires an earlier page.") }
        await load(beforeEventID: cursor)
    }

    func checkWhileOpen() async {
        guard let scope = activeScope else { return }
        await recheckRecords(in: scope)
    }

    func supersedePoll() { lastReadID = UUID() }
    func supersedeLoad() { requestID = UUID() }

    var visibleSnapshot: DealPaymentRecordsSnapshot? {
        activeScope != nil && loadedScope == activeScope ? snapshot : nil
    }
}

extension DealPaymentEventHistoryTests {
    @MainActor private static func paymentRecordsRefresh(dealID: UUID) async throws {
        let owner = UUID()
        let obligation = UUID()
        let sessionID = UUID()
        func signedInSession(id: UUID) throws -> Session {
            let claims = try JSONSerialization.data(withJSONObject: ["session_id": id.uuidString])
            let encoded = claims.base64EncodedString()
                .replacingOccurrences(of: "+", with: "-")
                .replacingOccurrences(of: "/", with: "_")
                .replacingOccurrences(of: "=", with: "")
            return Session(user: .init(id: owner), accessToken: "fixture.\(encoded).signature")
        }

        let original = try signedInSession(id: sessionID)
        let replacement = try signedInSession(id: UUID())
        let identity = EmailAuthService.recoveryIdentity(original)
        precondition(identity.sessionID == sessionID)
        let preflight = DealPaymentPreflight(
            deal_id: dealID, contract_version: 7, amount_minor: 4200, currency_code: "USD",
            obligation_id: obligation, funding_status: .notReceived, submission_status: .notReported,
            payment_version: 2, status_at: "2026-11-03T10:15:31Z", can_create_obligation: false,
            reason_code: "obligation_exists"
        )
        let cycle = DealPaymentCycle(
            deal_id: dealID, contract_version: 7, installment_sequence: 1, installment_count: 1,
            payment_schedule: "on_completion", due_on: nil, amount_minor: 4200, currency_code: "USD",
            contract_total_amount_minor: 4200, obligation_id: obligation, funding_status: .notReceived,
            submission_status: .notReported, payment_version: 2, deliverable_count: 1,
            approved_deliverable_count: 1, cycle_state: .paymentDue
        )
        let baseline = DealPaymentsService.Fixture(preflight: preflight, cycles: [cycle], session: identity)

        func openPagedRecords() async -> OpenPaymentRecords {
            CosignBackend.activeSession = original
            DealPaymentsService.fixture = baseline
            let panel = OpenPaymentRecords(dealID: dealID, ownerID: owner)
            await panel.open()
            await panel.loadEarlier()
            precondition(panel.visibleSnapshot?.events.map(\.id) == Array(stride(from: Int64(60), through: 11, by: -1)))
            precondition(panel.visibleSnapshot?.nextEventID == 11)
            DealPaymentsService.fixture?.calls = []
            return panel
        }

        func historyReads() -> [DealPaymentsService.Read] {
            DealPaymentsService.fixture!.calls.filter { call in
                if case .history = call { return true }
                return false
            }
        }

        let panel = await openPagedRecords()
        let olderEvents = panel.visibleSnapshot!.events
        await panel.checkWhileOpen()
        precondition(historyReads() == [.history(nil)], "An unchanged first page must preserve all earlier loaded events.")
        precondition(panel.visibleSnapshot?.events == olderEvents)

        DealPaymentsService.fixture?.calls = []
        DealPaymentsService.fixture?.newestEventID = 61
        // A new head moves the old boundary at 11 into a third page.
        DealPaymentsService.fixture?.failure = .history(12)
        await panel.checkWhileOpen()
        precondition(historyReads() == [.history(nil), .history(nil), .history(37), .history(12)])
        precondition(panel.visibleSnapshot?.events == olderEvents && panel.visibleSnapshot?.nextEventID == 11,
                     "A failed final replay page must not commit an incomplete timeline.")

        DealPaymentsService.fixture?.calls = []
        DealPaymentsService.fixture?.failure = nil
        await panel.checkWhileOpen()
        precondition(panel.visibleSnapshot?.events.map(\.id) == Array(stride(from: Int64(61), through: 1, by: -1)))
        precondition(panel.visibleSnapshot?.nextEventID == nil && panel.visibleSnapshot?.preflight == preflight
                     && panel.visibleSnapshot?.cycles == [cycle] && panel.failure == nil,
                     "History-only changes must refresh the full prior visible depth and recover from a transient failure.")

        let supersededPanel = await openPagedRecords()
        DealPaymentsService.fixture?.newestEventID = 61
        DealPaymentsService.fixture?.beforeResponse = { read in
            if read == .history(nil) { supersededPanel.supersedePoll() }
        }
        await supersededPanel.checkWhileOpen()
        precondition(historyReads() == [.history(nil)] && supersededPanel.visibleSnapshot?.events == olderEvents,
                     "An obsolete poll must not apply or replay after a newer request owns the view.")

        let supersededLoad = await openPagedRecords()
        DealPaymentsService.fixture?.newestEventID = 61
        DealPaymentsService.fixture?.beforeResponse = { read in
            if read == .history(12) { supersededLoad.supersedeLoad() }
        }
        await supersededLoad.checkWhileOpen()
        precondition(historyReads().last == .history(12) && supersededLoad.visibleSnapshot?.events == olderEvents,
                     "A superseded replay must not overwrite records after its last page completes.")

        let replacedPanel = await openPagedRecords()
        DealPaymentsService.fixture?.newestEventID = 61
        DealPaymentsService.fixture?.beforeResponse = { read in
            if read == .history(12) { CosignBackend.activeSession = replacement }
        }
        await replacedPanel.checkWhileOpen()
        precondition(historyReads().last == .history(12), "The session replacement must happen during the final replay page.")
        precondition(replacedPanel.snapshot?.events == olderEvents && replacedPanel.visibleSnapshot == nil,
                     "A late read must not publish or display records under a replacement session for the same owner.")
        print("Open payment records refresh history-only changes, replay prior page depth, and discard failed or stale reads.")
    }
}
