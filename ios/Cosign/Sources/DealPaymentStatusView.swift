import SwiftUI
import Supabase
import Security

private struct StripeTestPaymentSheetContext: Equatable {
    let presentationID = UUID()
    let dealID: UUID
    let session: EmailRecoverySessionPolicy.Identity
    let generation: Int
    let obligationID: UUID
    let cycle: DealPaymentCycle
    let workTitles: [String]

    var ownerID: UUID { session.ownerID }
}

struct BrandPaymentVerificationHandoff: Equatable, Identifiable {
    let scope: BrandBillingScope
    let dealID: UUID
    let obligationID: UUID
    let paymentVersion: Int
    let generation: Int

    var id: UUID { obligationID }

    func matches(_ preflight: DealPaymentPreflight) -> Bool {
        preflight.deal_id == dealID && preflight.obligation_id == obligationID
            && preflight.payment_version == paymentVersion
            && preflight.funding_status == .notReceived && preflight.submission_status == .notReported
    }
}

struct DealPaymentPhaseSummary: Equatable {
    let title: String
    let detail: String
}

enum DealPaymentAuthContextPolicy {
    enum RefreshFailureDisposition: Equatable {
        case ignoreStaleRequest
        case retainVerifiedOwnerData
        case clearPrivateDataAndShowRetry
        case clearPrivateDataAndShowAccessUnavailable
    }

    static func shouldReset(previousOwnerID: UUID?, nextOwnerID: UUID?) -> Bool {
        previousOwnerID != nextOwnerID
    }

    static func refreshFailureDisposition(
        isCurrentRequest: Bool,
        hasVerifiedOwner: Bool,
        errorCode: String? = nil
    ) -> RefreshFailureDisposition {
        guard isCurrentRequest else { return .ignoreStaleRequest }
        if errorCode == "42501" { return .clearPrivateDataAndShowAccessUnavailable }
        if errorCode == "28000" { return .clearPrivateDataAndShowRetry }
        return hasVerifiedOwner ? .retainVerifiedOwnerData : .clearPrivateDataAndShowRetry
    }

    static func isAccessDenial(_ code: String?) -> Bool {
        code == "42501" || code == "28000"
    }

    static func acceptsOwner(expectedOwnerID: UUID, currentOwnerID: UUID?) -> Bool {
        currentOwnerID == expectedOwnerID
    }

    static func acceptsRefreshResult(
        expectedOwnerID: UUID,
        currentOwnerID: UUID?,
        loadedOwnerID: UUID?
    ) -> Bool {
        currentOwnerID == expectedOwnerID && loadedOwnerID == expectedOwnerID
    }
}

enum DealPaymentStatusRefreshPolicy {
    static func shouldRefreshAfterStageChange(
        previousStage: CosignDealStage,
        nextStage: CosignDealStage
    ) -> Bool {
        previousStage != nextStage
    }

    static func canRefresh(isActive: Bool, isLoading: Bool, isBusy: Bool) -> Bool {
        isActive && !isLoading && !isBusy
    }
}

enum DealPaymentStatusCopy {
    static func completionFailureMessage(code: String, message: String) -> String? {
        if code == "42501", message.contains("deal_completion_unavailable") {
            return "Your Brand role can’t review this deal. Ask a workspace owner to check your campaign access."
        }
        guard code == "55000" else { return nil }
        if message.contains("deal_completion_deliverables_not_approved") {
            return "Finish and get approval on every required deliverable below, then retry the saved completion request."
        }
        if message.contains("deal_completion_signed_contract_required") {
            return "The current contract must be signed before completion can be submitted. Refresh the deal after it’s signed."
        }
        if message.contains("deal_completion_creator_confirmation_required") {
            return "The Creator must submit completion for this signed agreement before the Brand can approve it."
        }
        return nil
    }

    static func paymentUnavailableMessage(code: String, message: String) -> String? {
        if code == "42501", message.contains("brand_payment_permission_required") {
            return "Your Brand role can’t manage spending for this campaign. Ask a workspace owner to update your access."
        }
        if code == "55000", message.contains("payment_cycle_not_due") {
            return "This installment isn’t due yet. Refresh the signed payment schedule before continuing."
        }
        if code == "55000", message.contains("payment_cycle_work_not_approved") {
            return "The work assigned to this installment needs Brand approval before checkout. Refresh the deal to see its latest status."
        }
        guard code == "55000", message.contains("cosign_payment_processing_not_live") else {
            return nil
        }
        return "Cosign payments aren’t available yet. No payment was recorded; don’t arrange payment outside Cosign."
    }

    static func submissionDetail(
        _ status: DealPaymentSubmissionStatus?,
        role: DealDeliverableActorRole,
        stagingCheckoutAvailable: Bool = false,
        liveCheckoutAvailable: Bool = false
    ) -> String {
        switch status {
        case .notReported:
            if liveCheckoutAvailable {
                return role == .brand
                    ? "No payment receipt is confirmed. Review the signed amount and card fees below."
                    : "The Brand can pay through Cosign after business verification."
            }
            return stagingCheckoutAvailable
                ? "No payment receipt is confirmed. The Brand can use Staging test checkout for this signed obligation; no live funds move."
                : "Cosign checkout isn’t available yet. Don’t arrange payment outside Cosign."
        case .brandReportedSent:
            return role == .brand
                ? "Historical report: your workspace reported a transfer before Cosign checkout was available. Receipt isn’t verified."
                : "Historical report: the Brand reported a transfer before Cosign checkout was available. Receipt isn’t verified."
        case .brandReportedCancelled:
            return "Historical transfer report withdrawn. No Cosign payment receipt is verified."
        case nil:
            return "No verified receipt is recorded."
        }
    }

    static func statusUpdate(_ timestamp: String?) -> String? {
        guard let timestamp, let date = DealPaymentTimestamp.date(from: timestamp) else { return nil }
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return "Updated \(formatter.string(from: date))"
    }

    static func phase(
        role: DealDeliverableActorRole,
        stage: CosignDealStage,
        details: DealPaymentPreflight,
        stagingCheckoutAvailable: Bool = false,
        liveCheckoutAvailable: Bool = false
    ) -> DealPaymentPhaseSummary {
        switch stage {
        case .inProgress:
            return summary(
                "Work in progress",
                "Approved installments follow their signed due dates while the remaining work continues."
            )
        case .creatorMarkedComplete:
            return role == .creator
                ? summary("Awaiting Brand approval", "Your completion is with the Brand for review.")
                : summary("Completion submitted", "Review it below. Approval starts payment tracking when the signed terms are supported.")
        case .approved:
            if details.reason_code == "unsupported_contract_payment_terms" {
                return summary("Completion approved", "Cosign checkout doesn’t support the signed schedule yet. Contact Cosign before payment is due.")
            }
            if details.can_create_obligation || details.reason_code == "brand_action_required" {
                return summary(
                    "Completion approved",
                    role == .brand
                        ? "Record the signed contract obligation to begin payment tracking."
                        : "The Brand needs to record the signed contract obligation before tracking begins."
                )
            }
            return summary("Completion approved", "Payment tracking hasn’t started.")
        case .paymentDue:
            if details.obligation_id != nil {
                if liveCheckoutAvailable {
                    return summary("Payment due", "The signed payment amount is ready for the Brand to review.")
                }
                let detail = stagingCheckoutAvailable
                    ? (role == .brand
                        ? "The signed obligation is ready for Staging test checkout. Use a Stripe test card; no live funds move."
                        : "The signed obligation is ready for the Brand’s Staging test checkout. No live funds move.")
                    : "The signed contract obligation is recorded. Cosign checkout isn’t available yet; don’t arrange payment outside Cosign."
                return summary("Payment due", detail)
            }
            if details.reason_code == "brand_payment_permission_required" {
                return summary("Payment due", "Your Brand role can’t record this payment obligation. Ask a workspace owner for campaign spending access.")
            }
            if details.can_create_obligation {
                return summary(
                    "Payment due",
                    role == .brand
                        ? "Record the signed contract obligation to begin payment tracking."
                        : "The Brand needs to record the signed contract obligation before tracking begins."
                )
            }
            if details.reason_code == "unsupported_contract_payment_terms" {
                return summary("Payment due", "Cosign checkout doesn’t support the signed schedule yet. Contact Cosign before payment is due.")
            }
            if details.reason_code == "brand_action_required" {
                return summary(
                    "Payment due",
                    "The Brand needs to record the signed contract obligation before tracking begins."
                )
            }
            return summary("Payment due", "The signed contract obligation hasn’t been recorded.")
        case .paymentInProgress:
            if details.reason_code == "unsupported_contract_payment_terms" {
                return summary("Payment tracking unavailable", "Cosign checkout doesn’t support the signed schedule yet. Contact Cosign before payment is due.")
            }
            if details.reason_code == "brand_payment_permission_required" {
                return summary("Payment obligation needed", "Your Brand role can’t record this payment obligation. Ask a workspace owner for campaign spending access.")
            }
            if details.can_create_obligation || details.reason_code == "brand_action_required" {
                return summary(
                    "Payment obligation needed",
                    role == .brand
                        ? "Record the signed contract obligation to begin payment tracking."
                        : "The Brand needs to record the signed contract obligation before tracking begins."
                )
            }
            if details.obligation_id != nil {
                let detail = stagingCheckoutAvailable
                    ? (role == .brand
                        ? "The signed obligation is ready for Staging test checkout. Use a Stripe test card; no live funds move."
                        : "The signed obligation is ready for the Brand’s Staging test checkout. No live funds move.")
                    : "The signed contract obligation is recorded. Cosign checkout isn’t available yet; don’t arrange payment outside Cosign."
                return summary("Payment tracking", detail)
            }
            return summary("Payment tracking", "No provider-confirmed receipt is available yet.")
        case .completed:
            if details.obligation_id != nil {
                return summary("Deal completed", "Final payment receipt details appear below.")
            }
            let detail: String
            switch details.funding_status {
            case .notReceived:
                detail = "No payment receipt is confirmed."
            case .received:
                detail = "Payment receipt is verified."
            case .cleared:
                detail = "Payment is cleared by the provider."
            case .returned:
                detail = "The provider reports that payment was returned."
            case nil:
                detail = "Payment receipt status is unavailable."
            }
            return summary("Deal completed", detail)
        case .brandDispute:
            if details.obligation_id != nil {
                return summary(
                    "Deal under review",
                    "Payment actions are paused while this deal is under review. Receipt status remains visible below."
                )
            }
            return summary(
                "Deal under review",
                "Payment actions are paused while this deal is under review. Cosign doesn’t move or hold funds."
            )
        case .acceptedOrOutreach, .contractPending, .signedPreStart, .readOnlyArchive:
            return summary("Payment unavailable", "Payment status isn’t available at this deal stage.")
        }
    }

    private static func summary(_ title: String, _ detail: String) -> DealPaymentPhaseSummary {
        DealPaymentPhaseSummary(title: title, detail: detail)
    }
}

enum DealPaymentCycleObligationPolicy {
    static func matches(
        _ cycle: DealPaymentCycle,
        preflight: DealPaymentPreflight
    ) -> Bool {
        cycle.deal_id == preflight.deal_id
            && cycle.contract_version == preflight.contract_version
            && cycle.obligation_id == preflight.obligation_id
            && cycle.amount_minor == preflight.amount_minor
            && cycle.currency_code == preflight.currency_code
            && cycle.funding_status == preflight.funding_status
            && cycle.submission_status == preflight.submission_status
            && cycle.payment_version == preflight.payment_version
    }
}

private struct DealPaymentTestAdjustmentCaption: View {
    let adjustment: DealPaymentTestAdjustment
    let currencyCode: String

    var body: some View {
        if let date = DealPaymentTimestamp.date(from: adjustment.occurred_at) {
            let amount = DealPaymentCurrencyPresentation.amount(adjustment.amount_minor, currencyCode: currencyCode)
            let timestamp = date.formatted(date: .abbreviated, time: .shortened)
            Text("Stripe Test adjustment: \(amount) · \(timestamp)")
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

enum DealPaymentCycleCheckoutVerificationPolicy {
    static func hasVerifiedAssignments(
        for cycle: DealPaymentCycle,
        cycles: [DealPaymentCycle],
        titlesBySequence: [Int: [String]]
    ) -> Bool {
        guard cycle.installment_count > 1 else { return true }
        let expectedSequences = Set(cycles.map(\.installment_sequence))
        return expectedSequences.count == cycles.count
            && Set(titlesBySequence.keys) == expectedSequences
            && titlesBySequence.values.allSatisfy { !$0.isEmpty }
            && titlesBySequence[cycle.installment_sequence]?.isEmpty == false
    }
}

enum DealPaymentCycleAssignmentPresentationPolicy {
    static func titlesBySequence(
        cycles: [DealPaymentCycle],
        contract: DealContractLifecycleStatus,
        deliverables: [DealDeliverableTitle]
    ) -> [Int: [String]]? {
        guard let first = cycles.first,
              cycles.count > 1,
              DealPaymentCycle.validateSchedule(cycles, dealID: first.deal_id),
              contract.deal_id == first.deal_id,
              contract.contract_version == first.contract_version,
              (contract.contract_state == .signed
                  || contract.contract_state == .completedArchive),
              let commercialTerms = contract.commercial_terms,
              let totalMinor = commercialTerms.flat_pay_minor,
              totalMinor == first.contract_total_amount_minor,
              commercialTerms.currency_code == first.currency_code,
              let draftTerms = commercialTerms.draft_terms,
              let rawSchedule = draftTerms.payment_schedule,
              let schedule = BrandContractPaymentSchedule(rawValue: rawSchedule),
              schedule != .onCompletion,
              let installments = draftTerms.payment_installments,
              installments.count == cycles.count else {
            return nil
        }

        var titles: [UUID: String] = [:]
        for deliverable in deliverables {
            guard titles[deliverable.deliverable_id] == nil else { return nil }
            titles[deliverable.deliverable_id] = deliverable.title
        }
        guard installments.enumerated().allSatisfy({ pair in
                let (offset, installment) = pair
                return installment.sequence == offset + 1
                    && installment.amount_minor > 0
                    && installment.amount_minor <= PaymentLifecycle.maximumSafeMinorUnits
                    && !installment.deliverable_ids.isEmpty
                    && Set(installment.deliverable_ids).count == installment.deliverable_ids.count
                    && installment.deliverable_ids.allSatisfy { titles[$0] != nil }
                    && isDateOnly(installment.due_on)
        }) else {
            return nil
        }
        var planTotal: Int64 = 0
        for installment in installments {
            let (nextTotal, overflow) = planTotal.addingReportingOverflow(installment.amount_minor)
            guard !overflow else { return nil }
            planTotal = nextTotal
        }
        let assignedDeliverableIDs = Set(installments.flatMap(\.deliverable_ids))
        guard planTotal == totalMinor,
              Set(titles.keys).isSubset(of: assignedDeliverableIDs) else { return nil }

        var result: [Int: [String]] = [:]
        for cycle in cycles {
            guard let installment = installments.first(where: {
                $0.sequence == cycle.installment_sequence
            }),
                  cycle.installment_count == installments.count,
                  cycle.payment_schedule == schedule.rawValue,
                  cycle.contract_total_amount_minor == totalMinor,
                  cycle.amount_minor == installment.amount_minor,
                  cycle.due_on == installment.due_on,
                  cycle.deliverable_count == installment.deliverable_ids.count else {
                return nil
            }
            let assignedTitles = installment.deliverable_ids.compactMap { id in
                titles[id]
            }
            guard assignedTitles.count == installment.deliverable_ids.count,
                  assignedTitles.allSatisfy({ !$0.isEmpty }) else {
                return nil
            }
            result[cycle.installment_sequence] = assignedTitles
        }
        return result.count == cycles.count ? result : nil
    }

    private static func isDateOnly(_ value: String) -> Bool {
        guard value.range(of: #"^\d{4}-\d{2}-\d{2}$"#, options: .regularExpression) != nil,
              let parsed = ISO8601DateFormatter().date(from: value + "T00:00:00Z") else {
            return false
        }
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyy-MM-dd"
        formatter.isLenient = false
        return formatter.string(from: parsed) == value
    }
}

struct DealPaymentRecordsSnapshot {
    let preflight: DealPaymentPreflight
    let cycles: [DealPaymentCycle]
    let workTitles: [Int: [String]]
    private let newestEventCount: Int
    private(set) var events: [DealPaymentHistoryEvent]
    private(set) var nextEventID: Int64?

    init(
        preflight: DealPaymentPreflight, cycles: [DealPaymentCycle],
        events: [DealPaymentHistoryEvent], workTitles: [Int: [String]] = [:]
    ) throws {
        guard cycles.allSatisfy({ $0.contract_version == preflight.contract_version }),
              preflight.obligation_id.map({ id in cycles.isEmpty || cycles.contains { $0.obligation_id == id } }) ?? true else {
            throw DealPaymentsServiceError.mismatchedResult
        }
        self.preflight = preflight
        self.cycles = cycles
        self.workTitles = workTitles
        self.events = events
        self.newestEventCount = events.count
        self.nextEventID = events.last.flatMap { $0.has_more ? $0.event_id : nil }
    }

    func matchesNewestEvents(_ page: [DealPaymentHistoryEvent]) -> Bool {
        events.prefix(newestEventCount).elementsEqual(page)
    }

    mutating func append(_ page: [DealPaymentHistoryEvent]) throws {
        guard let boundary = nextEventID, page.allSatisfy({ $0.event_id < boundary }) else {
            throw DealPaymentsServiceError.mismatchedResult
        }
        events.append(contentsOf: page)
        nextEventID = page.last.flatMap { $0.has_more ? $0.event_id : nil }
    }
}

struct DealPaymentRecordsView: View {
    let dealID: UUID
    let expectedOwnerID: UUID

    private struct Scope: Equatable {
        let dealID: UUID
        let session: EmailRecoverySessionPolicy.Identity

        var ownerID: UUID { session.ownerID }
    }

    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.colorScheme) private var colorScheme
    @State private var observedSession: EmailRecoverySessionPolicy.Identity?
    @State private var snapshot: DealPaymentRecordsSnapshot?
    @State private var loadedScope: Scope?
    @State private var requestID: UUID?
    @State private var lastReadID: UUID?
    @State private var failure: String?

    private var recordScope: Scope? {
        guard CosignBackend.dealPaymentRecordsEnabled, let session = observedSession,
              session.ownerID == expectedOwnerID, session.sessionID != nil,
              EmailAuthService.activeRecoveryIdentity == session else { return nil }
        return Scope(dealID: dealID, session: session)
    }

    private var activeScope: Scope? { scenePhase == .active ? recordScope : nil }

    var body: some View {
        if CosignBackend.dealPaymentRecordsEnabled {
            VStack(alignment: .leading, spacing: 9) {
                Text("Payment records").font(.headline).accessibilityAddTraits(.isHeader)
                if activeScope != nil, loadedScope == activeScope, let snapshot {
                    recordedTerms(snapshot)
                    ForEach(snapshot.events) { event in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(event.event_type.title).font(.subheadline.weight(.semibold))
                            if let time = DealPaymentTimestamp.date(from: event.occurred_at) {
                                Text(time.formatted(date: .abbreviated, time: .shortened))
                                    .font(.footnote).foregroundStyle(.secondary)
                            }
                        }
                        .accessibilityElement(children: .combine)
                    }
                    if let beforeEventID = snapshot.nextEventID {
                        Button {
                            Task { await load(beforeEventID: beforeEventID) }
                        } label: {
                            Text("Earlier payment updates").frame(minHeight: 44)
                        }
                        .disabled(requestID != nil)
                    }
                }
                if activeScope != nil, let failure {
                    Text(failure).font(.subheadline).foregroundStyle(.secondary)
                } else if requestID != nil {
                    ProgressView("Checking payment records…")
                }
                Button {
                    Task { await load() }
                } label: {
                    Text(failure == nil ? "Refresh records" : "Retry payment records").frame(minHeight: 44)
                }
                .disabled(activeScope == nil || requestID != nil)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(15)
            .background(colorScheme == .dark ? CosignTheme.darkSurface : CosignTheme.contentGlassWash,
                        in: RoundedRectangle(cornerRadius: 17))
            .accessibilityIdentifier("deal.payment.records")
            .task { await watchRecordSession() }
            .task(id: activeScope) {
                if loadedScope != recordScope {
                    snapshot = nil
                    loadedScope = nil
                    failure = nil
                }
                requestID = nil
                lastReadID = nil
                if let scope = activeScope { await watchRecords(in: scope) }
            }
        }
    }

    @ViewBuilder private func recordedTerms(_ snapshot: DealPaymentRecordsSnapshot) -> some View {
        if let first = snapshot.cycles.first {
            Text("Signed total: \(amount(first.contract_total_amount_minor, first.currency_code))")
                .font(.subheadline.weight(.semibold))
            ForEach(snapshot.cycles) { cycle in
                VStack(alignment: .leading, spacing: 3) {
                    Text("Payment \(cycle.installment_sequence) of \(cycle.installment_count) · \(amount(cycle.amount_minor, cycle.currency_code)) · \(cycle.statusTitle)")
                        .font(.footnote)
                    if let adjustment = cycle.test_adjustment {
                        DealPaymentTestAdjustmentCaption(adjustment: adjustment, currencyCode: cycle.currency_code)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    if let titles = snapshot.workTitles[cycle.installment_sequence] {
                        Text("Covers: \(titles.joined(separator: ", "))")
                            .font(.footnote).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("deal.payment.records.cycle.\(cycle.installment_sequence)")
            }
        } else if let minor = snapshot.preflight.amount_minor, let currency = snapshot.preflight.currency_code {
            Text("Recorded amount: \(amount(minor, currency))").font(.subheadline.weight(.semibold))
        } else if snapshot.preflight.reason_code == "signed_contract_required" {
            Text("Payment records appear after both parties sign the agreement.")
                .font(.subheadline).foregroundStyle(.secondary)
                .accessibilityIdentifier("deal.payment.records.unsigned")
        } else {
            Text("There is no recorded payment amount for this deal.").font(.subheadline).foregroundStyle(.secondary)
        }
    }

    private func amount(_ minor: Int64, _ currency: String) -> String {
        DealPaymentCurrencyPresentation.amount(minor, currencyCode: currency)
    }

    @MainActor private func watchRecordSession() async {
        guard let client = try? CosignBackend.client else { return }
        for await _ in client.auth.authStateChanges {
            guard !Task.isCancelled else { return }
            observedSession = EmailAuthService.activeRecoveryIdentity
        }
    }

    @MainActor private func watchRecords(in scope: Scope) async {
        await load()
        while !Task.isCancelled, activeScope == scope {
            do { try await Task.sleep(nanoseconds: InAppNotificationRefreshPolicy.activeRefreshIntervalNanoseconds) }
            catch { return }
            guard activeScope == scope, !Task.isCancelled else { return }
            await recheckRecords(in: scope)
        }
    }

    @MainActor private func recheckRecords(in scope: Scope) async {
        guard requestID == nil, loadedScope == scope, let snapshot else { return }
        let priorRead = lastReadID
        do {
            let current = try await DealPaymentsService.preflight(
                dealID: scope.dealID, expectedOwnerID: scope.ownerID, expectedSession: scope.session
            )
            guard lastReadID == priorRead, activeScope == scope, !Task.isCancelled else { return }
            if current != snapshot.preflight {
                await load()
                return
            }
            // Preflight follows the current obligation. A later installment can
            // change independently, and a new history event can leave both unchanged.
            async let cycles: [DealPaymentCycle] = current.amount_minor == nil ? [] : DealPaymentsService.paymentCycles(
                dealID: scope.dealID, expectedOwnerID: scope.ownerID, expectedSession: scope.session
            )
            async let events: [DealPaymentHistoryEvent] = current.obligation_id == nil ? [] : DealPaymentsService.history(
                dealID: scope.dealID, expectedOwnerID: scope.ownerID, expectedSession: scope.session
            )
            let (currentCycles, newestEvents) = try await (cycles, events)
            guard lastReadID == priorRead, activeScope == scope, !Task.isCancelled else { return }
            if currentCycles != snapshot.cycles || !snapshot.matchesNewestEvents(newestEvents) {
                await load()
            }
        } catch {
            guard lastReadID == priorRead, activeScope == scope, !Task.isCancelled else { return }
            _ = clearDeniedRecords(error)
        }
    }

    @MainActor private func load(beforeEventID: Int64? = nil) async {
        guard let scope = activeScope, requestID == nil else { return }
        let request = UUID()
        requestID = request
        lastReadID = request
        failure = nil
        defer { if requestID == request { requestID = nil } }
        do {
            if let beforeEventID {
                guard loadedScope == scope, var records = snapshot,
                      records.nextEventID == beforeEventID else { return }
                let page = try await DealPaymentsService.history(
                    dealID: scope.dealID, expectedOwnerID: scope.ownerID, beforeEventID: beforeEventID,
                    expectedSession: scope.session
                )
                guard requestID == request, activeScope == scope, !Task.isCancelled else { return }
                try records.append(page)
                snapshot = records
                return
            }
            let priorHistoryBoundary = loadedScope == scope ? snapshot?.events.last?.event_id : nil
            let preflight = try await DealPaymentsService.preflight(
                dealID: scope.dealID, expectedOwnerID: scope.ownerID, expectedSession: scope.session
            )
            guard requestID == request, activeScope == scope, !Task.isCancelled else { return }
            async let cycles: [DealPaymentCycle] = preflight.amount_minor == nil ? [] : DealPaymentsService.paymentCycles(
                dealID: scope.dealID, expectedOwnerID: scope.ownerID, expectedSession: scope.session
            )
            async let events: [DealPaymentHistoryEvent] = preflight.obligation_id == nil ? [] : DealPaymentsService.history(
                dealID: scope.dealID, expectedOwnerID: scope.ownerID, expectedSession: scope.session
            )
            let (listedCycles, newestEvents) = try await (cycles, events)
            guard requestID == request, activeScope == scope, !Task.isCancelled else { return }
            let workTitles = try await loadWorkTitles(for: listedCycles, in: scope)
            var records = try DealPaymentRecordsSnapshot(
                preflight: preflight, cycles: listedCycles, events: newestEvents, workTitles: workTitles
            )
            // Preserve the oldest visible update, including when new events
            // shift it down by an entire page.
            while let priorHistoryBoundary, let cursor = records.nextEventID, cursor > priorHistoryBoundary {
                guard requestID == request, activeScope == scope, !Task.isCancelled else { return }
                let page = try await DealPaymentsService.history(
                    dealID: scope.dealID, expectedOwnerID: scope.ownerID, beforeEventID: cursor,
                    expectedSession: scope.session
                )
                try records.append(page)
            }
            guard requestID == request, activeScope == scope, !Task.isCancelled else { return }
            loadedScope = scope
            snapshot = records
        } catch {
            guard requestID == request, activeScope == scope, !Task.isCancelled else { return }
            if !clearDeniedRecords(error) {
                failure = "Payment records couldn’t refresh."
            }
        }
    }

    private func loadWorkTitles(for cycles: [DealPaymentCycle], in scope: Scope) async throws -> [Int: [String]] {
        guard cycles.count > 1, let first = cycles.first else { return [:] }
        do {
            guard let work = try await DealPaymentsService.paymentCycleWork(
                dealID: scope.dealID, contractVersion: first.contract_version, expectedOwnerID: scope.ownerID,
                expectedSession: scope.session
            ) else { return [:] }
            return DealPaymentCycleWork.titlesBySequence(work, matching: cycles) ?? [:]
        } catch {
            if DealPaymentAuthContextPolicy.isAccessDenial((error as? PostgrestError)?.code) { throw error }
            return [:]
        }
    }

    @MainActor private func clearDeniedRecords(_ error: Error) -> Bool {
        guard DealPaymentAuthContextPolicy.isAccessDenial((error as? PostgrestError)?.code) else { return false }
        snapshot = nil
        loadedScope = nil
        failure = "This account can’t view payment records for this deal."
        return true
    }
}

struct DealPaymentStatusView: View {
    let dealID: UUID
    let role: DealDeliverableActorRole
    let stage: CosignDealStage
    var brandWorkspaceID: UUID? = nil
    var showsCompletionActions = true
    var onStageChange: ((CosignDealStage) -> Void)? = nil

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var details: DealPaymentPreflight?
    @State private var paymentCycles: [DealPaymentCycle] = []
    @State private var paymentCycleAssignmentTitles: [Int: [String]] = [:]
    @State private var paymentCyclesLoaded = false
    @State private var paymentCyclesFailed = false
    @State private var displayedStage: CosignDealStage?
    @State private var userID: UUID?
    @State private var loadedUserID: UUID?
    @State private var loadedDealID: UUID?
    @State private var loadedCheckoutSessionID: UUID?
    @State private var refreshGeneration = 0
    @State private var contextGeneration = 0
    @State private var pendingAttempt: DealPaymentActionAttempt?
    @State private var attemptConfirmed = false
    @State private var loading = true
    @State private var failed = false
    @State private var paymentAccessUnavailable = false
    @State private var busy = false
    @State private var recoveryBlocked = false
    @State private var feedback: String?
    @State private var confirmation: Confirmation?
    @State private var stripeTestIntentConfirmationPresented = false
    @State private var stripeTestIntentReceipt: StripeTestPaymentIntentReceipt?
    @State private var stripeTestIntentFeedback: String?
    @State private var stripeTestCollectionConfirmationPresented = false
    @State private var stripeTestCollectionFeedback: String?
    @State private var stripeTestReviewedQuote: StripeTestPaymentIntentReceipt?
    @State private var stripeTestPaymentSheetSession: StripeTestPaymentCollectionSession?
    @State private var stripeTestPaymentSheetPresented = false
    @State private var stripeTestPaymentSheetContext: StripeTestPaymentSheetContext?
    @State private var stripeTestCheckoutAttempt: StripeTestCheckoutAttempt?
    @State private var stripeTestCheckoutRecoveryBlocked = false
    @State private var stripeTestVerificationContext: StripeTestPaymentSheetContext?
    @State private var brandVerificationBlock: BrandPaymentVerificationHandoff?
    @State private var presentedBrandVerification: BrandPaymentVerificationHandoff?
    @State private var brandVerificationReadID: UUID?
    @State private var needsForegroundRefresh = false
    @State private var needsStageRefresh = false
    @State private var historyExpanded = false
    @State private var historyEvents: [DealPaymentHistoryEvent] = []
    @State private var historyCursor: Int64?
    @State private var historyHasMore = false
    @State private var historyLoaded = false
    @State private var historyLoading = false
    @State private var historyFailed = false
    @State private var historyRetryCursor: Int64?
    @State private var historyRetryAppend = false
    @State private var historyRequestGeneration = 0

    private var dark: Bool { colorScheme == .dark }
    private var ink: Color { dark ? CosignTheme.darkInk : CosignTheme.ink }
    private var muted: Color { dark ? CosignTheme.darkMuted : CosignTheme.muted }

    static func isRelevant(_ stage: CosignDealStage) -> Bool {
        switch stage {
        case .inProgress, .creatorMarkedComplete, .approved,
             .paymentDue, .paymentInProgress, .completed, .brandDispute: true
        case .acceptedOrOutreach, .contractPending, .signedPreStart,
             .readOnlyArchive: false
        }
    }

    private var activeStage: CosignDealStage { displayedStage ?? stage }

    private var tracksCheckoutSession: Bool {
        DealPaymentsService.stripeTestPaymentCollectionPreviewEnabled || StripeLiveCheckoutAvailability.isEnabled
    }

    private var brandVerificationCandidate: BrandPaymentVerificationHandoff? {
        guard role == .brand, BrandBillingAvailability.verificationStatusReady,
              let workspaceID = brandWorkspaceID, let ownerID = loadedUserID,
              loadedDealID == dealID, !failed, stripeTestCheckoutAttempt == nil,
              !stripeTestCheckoutRecoveryBlocked, let details, details.deal_id == dealID,
              let obligationID = details.obligation_id, let paymentVersion = details.payment_version,
              details.funding_status == .notReceived, details.submission_status == .notReported,
              activeStage == .inProgress || activeStage == .paymentDue else { return nil }
        return BrandPaymentVerificationHandoff(
            scope: BrandBillingScope(workspaceID: workspaceID, ownerID: ownerID),
            dealID: dealID, obligationID: obligationID, paymentVersion: paymentVersion,
            generation: contextGeneration
        )
    }

    private var currentBrandVerificationBlock: BrandPaymentVerificationHandoff? {
        guard let block = brandVerificationBlock, brandVerificationCandidate == block else { return nil }
        return block
    }

    var body: some View {
        if Self.isRelevant(stage) {
            panel
                .task(id: dealID) {
                    displayedStage = stage
                    await refresh()
                }
                .task { await watchAuthChanges() }
                .task(id: scenePhase == .active ? brandVerificationCandidate : nil) {
                    await refreshBrandVerificationBlock()
                }
                .sheet(item: $presentedBrandVerification, onDismiss: {
                    Task {
                        guard let handoff = brandVerificationCandidate, isCurrentBrandVerification(handoff) else { return }
                        await refresh()
                        guard isCurrentBrandVerification(handoff) else { return }
                        await refreshBrandVerificationBlock()
                    }
                }) { handoff in
                    if isCurrentBrandVerification(handoff) {
                        BrandBillingView(
                            workspaceID: handoff.scope.workspaceID, expectedOwnerID: handoff.scope.ownerID,
                            surface: BrandBillingAvailability.previewReady ? .verificationPreview : .verificationStatus
                        )
                    }
                }
                .onChange(of: brandVerificationCandidate) { _, current in
                    if let presentedBrandVerification, presentedBrandVerification != current {
                        self.presentedBrandVerification = nil
                    }
                }
                .task(id: stripeTestVerificationContext?.presentationID) {
                    guard let context = stripeTestVerificationContext,
                          let attempt = stripeTestCheckoutAttempt else { return }
                    await waitForStripeTestPaymentVerification(context, attempt: attempt)
                }
                .task(id: "\(dealID.uuidString):\(scenePhase == .active)") {
                    await recheckBrandPaymentAccessWhileActive()
                }
                .onChange(of: stage) { oldStage, newStage in
                    displayedStage = newStage
                    guard DealPaymentStatusRefreshPolicy.shouldRefreshAfterStageChange(
                        previousStage: oldStage,
                        nextStage: newStage
                    ) else { return }
                    needsStageRefresh = true
                    refreshWhenReady()
                }
                .confirmationDialog(
                    confirmation?.title ?? "",
                    isPresented: Binding(
                        get: { confirmation != nil },
                        set: { if !$0 { confirmation = nil } }
                    ),
                    titleVisibility: .visible
                ) {
                    if let confirmation {
                        Button(confirmation.actionTitle, role: confirmation.isDestructive ? .destructive : nil) {
                            self.confirmation = nil
                            Task {
                                await begin(
                                    confirmation.action,
                                    expectedVersion: confirmation.expectedVersion
                                )
                            }
                        }
                    }
                    Button("Not now", role: .cancel) { confirmation = nil }
                } message: {
                    Text(confirmation?.message ?? "")
                }
                .onChange(of: scenePhase) { _, phase in
                    if phase == .background {
                        needsForegroundRefresh = true
                        if !stripeTestPaymentSheetPresented { clearStripeTestReview() }
                    } else if phase == .active {
                        refreshWhenReady()
                    }
                }
                .onChange(of: busy) { _, isBusy in
                    if !isBusy { refreshWhenReady() }
                }
                .onChange(of: loading) { _, isLoading in
                    if !isLoading { refreshWhenReady() }
                }
        }
    }

    private var panel: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 9) {
                Text("Completion & payment")
                    .font(.headline.weight(.semibold))
                    .foregroundStyle(ink)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 4)
                Button {
                    Task {
                        await refresh()
                        await refreshBrandVerificationBlock()
                    }
                } label: {
                    Group {
                        if loading {
                            ProgressView().controlSize(.small)
                        } else {
                            Image(systemName: "arrow.clockwise")
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(CosignTheme.selectionAccent(isDark: dark))
                        }
                    }
                    .frame(
                        width: dynamicTypeSize.isAccessibilitySize ? 44 : 40,
                        height: dynamicTypeSize.isAccessibilitySize ? 44 : 40
                    )
                    .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .disabled(loading || busy)
                .accessibilityLabel("Refresh payment status")
                .accessibilityHint("Loads the latest completion and payment status.")
                .accessibilityValue(loading ? "Refreshing" : failed ? "Refresh failed" : "Loaded")
                .accessibilityIdentifier("deal.payment.refresh")
            }

            if loading && details == nil {
                inlineState("Checking the signed contract…", isLoading: true)
            } else if failed && details == nil {
                VStack(alignment: .leading, spacing: 8) {
                    inlineState(paymentAccessUnavailable
                        ? "This account can’t view payment details for this deal."
                        : "Payment details couldn’t load.")
                    Button("Retry payment status") { Task { await refresh() } }
                        .font(.footnote.weight(.semibold))
                        .buttonStyle(.bordered)
                        .tint(CosignTheme.selectionAccent(isDark: dark))
                        .disabled(loading || busy)
                        .accessibilityHint("Reloads the latest signed-contract and payment status.")
                        .accessibilityIdentifier("deal.payment.retry-load")
                }
            } else if let details {
                if failed {
                    statusMessage("Couldn’t refresh. Showing the last loaded status.")
                }
                if let cycleTotal = paymentCycles.first?.contract_total_amount_minor,
                   let currency = paymentCycles.first?.currency_code {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(paymentCycles.count > 1 ? "Signed contract total" : "Signed flat fee")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(muted)
                        Text(money(cycleTotal, currency: currency))
                            .font(.title3.weight(.bold))
                            .foregroundStyle(ink)
                            .accessibilityLabel("Signed contract total, \(money(cycleTotal, currency: currency))")
                    }
                } else if let amount = details.amount_minor,
                          let currency = details.currency_code {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Signed payment amount")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(muted)
                        Text(money(amount, currency: currency))
                            .font(.title3.weight(.bold))
                            .foregroundStyle(ink)
                    }
                }

                if paymentCyclesLoaded && !paymentCycles.isEmpty {
                    paymentScheduleSection
                } else if paymentCyclesFailed && details.contract_version != nil {
                    statusMessage("The signed payment schedule couldn’t be loaded. Payment actions are paused until it can be confirmed.")
                }

                phaseSummary(details)

                if showsCompletionActions, let loadedUserID {
                    DealCompletionDisputePanel(
                        dealID: dealID,
                        role: role,
                        stage: activeStage,
                        expectedOwnerID: loadedUserID,
                        onStageChange: { newStage in
                            displayedStage = newStage
                            onStageChange?(newStage)
                        }
                    )
                }

                if details.obligation_id != nil {
                    obligationStatus(details)
                    if let handoff = currentBrandVerificationBlock {
                        businessVerificationAction(handoff)
                    }
                    paymentHistorySection
                }

                if let scope = liveCheckoutScope {
                    StripeLiveCheckoutView(
                        scope: scope, target: liveCheckoutTarget(details),
                        onVerificationRequired: { recordBrandVerificationBlock(for: details) },
                        onPaymentStatusChanged: { await refresh() }
                    )
                    .id(scope)
                }

                if showsCompletionActions { completionActions(details) }

                if let feedback, pendingAttempt == nil {
                    Text(feedback)
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(muted)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("deal.payment.feedback")
                        .accessibilityAddTraits(.updatesFrequently)
                }

                if recoveryBlocked {
                    VStack(alignment: .leading, spacing: 7) {
                        Text("A saved payment request couldn’t be verified. Reload before making another update.")
                            .font(.footnote)
                            .foregroundStyle(muted)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityElement(children: .combine)
                            .accessibilityIdentifier("deal.payment.recovery-blocked")
                        Button("Reload payment status") { Task { await refresh() } }
                            .font(.footnote.weight(.semibold))
                            .buttonStyle(.bordered)
                            .tint(CosignTheme.selectionAccent(isDark: dark))
                            .accessibilityIdentifier("deal.payment.reload-recovery")
                    }
                } else if pendingAttempt != nil && activeStage == .brandDispute {
                    statusMessage("This saved update is paused while the deal is under review. Its status will remain visible.")
                } else if let pendingAttempt,
                          (pendingAttempt.action == .reportTransfer ||
                            pendingAttempt.action == .withdrawTransferReport) {
                    statusMessage("Checking a saved legacy transfer update. It won’t be submitted again.")
                } else if let pendingAttempt {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(feedback ?? (attemptConfirmed
                             ? "The server confirmed this update, but its saved retry couldn’t be cleared. Confirm the saved update to clear it."
                             : "Cosign couldn’t confirm this update."))
                            .font(.footnote.weight(.medium))
                            .foregroundStyle(muted)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityElement(children: .combine)
                            .accessibilityAddTraits(.updatesFrequently)
                            .accessibilityIdentifier("deal.payment.attempt-status")
                        Button {
                            Task { await perform(pendingAttempt.action) }
                        } label: {
                            HStack(spacing: 8) {
                                if busy { ProgressView().controlSize(.small) }
                                Text(busy ? "Checking…" : attemptConfirmed
                                     ? "Confirm saved update" : "Retry same request")
                                    .font(.footnote.weight(.semibold))
                            }
                            .frame(maxWidth: .infinity, minHeight: 44)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(CosignTheme.selectionAccent(isDark: dark))
                        .disabled(busy || loading)
                        .accessibilityHint("Retries the same saved request to confirm its status.")
                        .accessibilityIdentifier("deal.payment.retry-action")
                    }
                } else if role == .brand {
                    brandActions(details)
                }
            } else if failed {
                inlineState("Payment details couldn’t load.")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(15)
        .background {
            let shape = RoundedRectangle(cornerRadius: 17, style: .continuous)
            if dark {
                shape.fill(CosignTheme.darkSurface)
            } else {
                shape.fill(CosignTheme.contentGlassWash)
            }
        }
        .overlay {
            RoundedRectangle(cornerRadius: 17, style: .continuous).strokeBorder(
                CosignTheme.contentBorderStyle(isDark: dark),
                lineWidth: 1
            )
        }
        .overlay {
            if let context = stripeTestPaymentSheetContext, isCurrentStripeTestAction(context) {
                StripeTestPaymentSheetAdapter(
                    session: stripeTestPaymentSheetSession,
                    isPresented: Binding(
                        get: {
                            stripeTestPaymentSheetContext == context && stripeTestPaymentSheetPresented
                                && isCurrentStripeTestAction(context)
                        },
                        set: {
                            if stripeTestPaymentSheetContext == context {
                                stripeTestPaymentSheetPresented = $0
                            }
                        }
                    ),
                    onCompletion: { finishStripeTestPaymentSheet($0, context: context) }
                )
                .id(context.presentationID)
            }
        }
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder private func obligationStatus(_ details: DealPaymentPreflight) -> some View {
        let currentCycle = paymentCyclesLoaded ? paymentCycles.first {
            DealPaymentCycleObligationPolicy.matches($0, preflight: details)
        } : nil
        let testReceiptVerified = currentCycle?.test_receipt_verified == true
        let reversalState = currentCycle?.live_reversal_state
        let testAdjustment = currentCycle?.test_adjustment
        let statusTint = reversalState == nil && testAdjustment == nil ? fundingTint(details.funding_status) : muted
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("Payment receipt")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(muted)
                Spacer(minLength: 4)
                Text(reversalState?.title ?? testAdjustment?.title ?? (testReceiptVerified
                    ? "Stripe Test received" : fundingLabel(details.funding_status)))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(statusTint)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(statusTint.opacity(dark ? 0.18 : 0.10),
                                in: Capsule())
            }

            if reversalState == nil, testAdjustment == nil,
               let updatedAt = DealPaymentStatusCopy.statusUpdate(details.status_at) {
                Text(updatedAt)
                    .font(.caption)
                    .foregroundStyle(muted)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityLabel("Latest payment status update, \(updatedAt)")
                    .accessibilityIdentifier("deal.payment.status-updated")
            }

            if details.funding_status == .notReceived {
                Text(DealPaymentStatusCopy.submissionDetail(
                    details.submission_status,
                    role: role,
                    stagingCheckoutAvailable: stagingCheckoutAvailableForCurrentObligation(details),
                    liveCheckoutAvailable: liveCheckoutAvailableForCurrentObligation(details)
                ))
                    .font(.footnote)
                    .foregroundStyle(muted)
                    .fixedSize(horizontal: false, vertical: true)
            } else if let reversalState {
                Text(reversalState == .heldForReconciliation
                    ? "The payment provider recorded an adjustment. The remaining payment is under review."
                    : "The payment provider recorded a refund or chargeback for this payment.")
                    .font(.footnote)
                    .foregroundStyle(muted)
                    .fixedSize(horizontal: false, vertical: true)
            } else if let testAdjustment, let currentCycle {
                DealPaymentTestAdjustmentCaption(adjustment: testAdjustment, currencyCode: currentCycle.currency_code)
                    .font(.footnote)
                    .foregroundStyle(muted)
            } else if testReceiptVerified {
                Text("Stripe Test verified this checkout receipt.")
                    .font(.footnote)
                    .foregroundStyle(muted)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text("This status comes from verified payment-provider records.")
                    .font(.footnote)
                    .foregroundStyle(muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.top, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .top) {
            Rectangle()
                .fill(dark ? CosignTheme.darkSoftBorder : CosignTheme.softBorder)
                .frame(height: 1)
                .accessibilityHidden(true)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("deal.payment.receipt-status")
    }

    private func phaseSummary(_ details: DealPaymentPreflight) -> some View {
        let summary = DealPaymentStatusCopy.phase(
            role: role,
            stage: activeStage,
            details: details,
            stagingCheckoutAvailable: stagingCheckoutAvailableForCurrentObligation(details),
            liveCheckoutAvailable: liveCheckoutAvailableForCurrentObligation(details)
        )
        return VStack(alignment: .leading, spacing: 3) {
            Text(summary.title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(ink)
                .accessibilityAddTraits(.isHeader)
            Text(summary.detail)
                .font(.footnote)
                .foregroundStyle(muted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("deal.payment.phase")
    }

    @ViewBuilder private func completionActions(_ details: DealPaymentPreflight) -> some View {
        if role == .creator && activeStage == .inProgress {
            if details.reason_code == "signed_contract_required" || details.contract_version == nil {
                statusMessage("A signed current contract is required before completion can be submitted.")
            } else if let version = details.contract_version, version > 0 {
                Button {
                    Task { await begin(.markComplete, expectedVersion: version) }
                } label: {
                    actionLabel("Submit completion for review", isBusy: busy)
                }
                .buttonStyle(.borderedProminent)
                .tint(CosignTheme.selectionAccent(isDark: dark))
                .disabled(busy || loading || failed || pendingAttempt != nil || recoveryBlocked)
                .accessibilityHint("The server checks the signed contract and every deliverable approval before submitting completion.")
            }
        } else if role == .brand && activeStage == .creatorMarkedComplete,
                  let version = details.contract_version, version > 0 {
            Button {
                confirmation = Confirmation(
                    title: "Approve completed work?",
                    actionTitle: "Approve completion",
                    message: "This approves completed work under agreement version \(version). Supported signed terms create a payment-due record.",
                    action: .approveCompletion,
                    expectedVersion: version,
                    isDestructive: false
                )
            } label: {
                actionLabel("Approve completion", isBusy: busy)
            }
            .buttonStyle(.borderedProminent)
            .tint(CosignTheme.selectionAccent(isDark: dark))
            .disabled(busy || loading || failed || pendingAttempt != nil || recoveryBlocked)
            .accessibilityHint("Approval is checked against the signed contract and deliverable history on the server.")
        }
    }

    @ViewBuilder private func brandActions(_ details: DealPaymentPreflight) -> some View {
        if activeStage == .inProgress || activeStage == .paymentDue || activeStage == .paymentInProgress {
            if details.can_create_obligation,
               paymentCyclesLoaded, !paymentCyclesFailed,
               !paymentCycles.isEmpty,
               let contractVersion = details.contract_version {
                Button {
                    Task { await begin(.createObligation, expectedVersion: contractVersion) }
                } label: {
                    actionLabel("Record payment obligation", isBusy: busy)
                }
                .buttonStyle(.borderedProminent)
                .tint(CosignTheme.selectionAccent(isDark: dark))
                .disabled(busy || loading || failed || pendingAttempt != nil || recoveryBlocked)
                .accessibilityHint("Records every payment cycle from the signed contract. It does not move funds.")
            }
        }

        if canCollectStripeTestPayment(details), currentBrandVerificationBlock == nil {
            let cycle = paymentCycles.first { $0.obligation_id == details.obligation_id }
            let reviewCycle = stripeTestReviewedQuote == nil ? nil : stripeTestPaymentSheetContext?.cycle
            let installment = cycle.flatMap { cycle in
                cycle.installment_count > 1
                    ? "Payment \(cycle.installment_sequence) of \(cycle.installment_count)" : nil
            }
            VStack(alignment: .leading, spacing: 8) {
                if let installment, let cycle {
                    Text(installment)
                        .font(.subheadline.weight(.semibold))
                        .fixedSize(horizontal: false, vertical: true)
                    if let dueOn = cycle.due_on {
                        Text(paymentDueDateLabel(dueOn))
                            .font(.footnote).foregroundStyle(muted)
                    }
                    if let titles = paymentCycleAssignmentTitles[cycle.installment_sequence] {
                        Text("Covers: \(titles.joined(separator: ", "))")
                            .font(.footnote).foregroundStyle(muted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Button {
                    clearStripeTestReview()
                    stripeTestCollectionConfirmationPresented = true
                } label: {
                    actionLabel(
                        stripeTestCheckoutAttempt == nil ? "Staging test checkout" : "Resume test checkout",
                        isBusy: busy
                    )
                }
                .buttonStyle(.borderedProminent)
                .tint(CosignTheme.selectionAccent(isDark: dark))
                .disabled(busy || loading || failed || pendingAttempt != nil || recoveryBlocked)
                .accessibilityHint("Opens Stripe’s Staging test checkout for this signed obligation. It cannot charge a real card or move live funds.")
                .accessibilityIdentifier("deal.payment.collect-test")
                .confirmationDialog(
                    reviewCycle.map {
                        $0.installment_count > 1
                            ? "Review payment \($0.installment_sequence) of \($0.installment_count)"
                            : "Review the Staging test amount"
                    }
                        ?? "Open a Staging test checkout?",
                    isPresented: $stripeTestCollectionConfirmationPresented,
                    titleVisibility: .visible
                ) {
                    if let quote = stripeTestReviewedQuote, let context = stripeTestPaymentSheetContext {
                        Button("Continue to Stripe test checkout") {
                            Task { await continueStripeTestPayment(context, reviewedQuote: quote) }
                        }
                    } else {
                        Button("Review amount") {
                            Task { await reviewStripeTestPayment() }
                        }
                    }
                    Button("Not now", role: .cancel) {
                        clearStripeTestReview()
                    }
                } message: {
                    if let quote = stripeTestReviewedQuote {
                        Text("Creator amount: \(money(quote.amount_minor, currency: quote.currency_code))\nCosign transaction fee: \(money(quote.cosign_fee_minor, currency: quote.currency_code))\nEstimated Stripe processing: \(money(quote.stripe_processing_fee_minor, currency: quote.currency_code))\nBrand total: \(money(quote.brand_total_minor, currency: quote.currency_code))\n\nUse a Stripe test card only. No live card or funds are involved.")
                    } else {
                        Text("This uses Stripe Test mode. You’ll review the complete fee breakdown before opening the test checkout. No live card will be charged.")
                    }
                }

                Text("Staging only · Stripe test card · no live funds")
                    .font(.caption)
                    .foregroundStyle(muted)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("deal.payment.test-checkout-disclosure")

            }
            .padding(.top, 8)
        }
        if let stripeTestCollectionFeedback {
            Text(stripeTestCollectionFeedback)
                .font(.footnote)
                .foregroundStyle(muted)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("deal.payment.test-checkout-feedback")
        }

        if canPrepareStripeTestPaymentIntent(details), currentBrandVerificationBlock == nil {
            VStack(alignment: .leading, spacing: 8) {
                Button {
                    stripeTestIntentConfirmationPresented = true
                } label: {
                    actionLabel(
                        stripeTestIntentReceipt == nil
                            ? "Prepare Test-mode PaymentIntent"
                            : "Check Test-mode PaymentIntent",
                        isBusy: busy
                    )
                }
                .buttonStyle(.bordered)
                .tint(CosignTheme.selectionAccent(isDark: dark))
                .disabled(busy || loading || failed || pendingAttempt != nil || recoveryBlocked)
                .accessibilityHint("Staging QA only. Creates or returns an unconfirmed Stripe Test-mode object; no funds move.")
                .accessibilityIdentifier("deal.payment.prepare-test-intent")
                .confirmationDialog(
                    "Prepare a Staging test payment?",
                    isPresented: $stripeTestIntentConfirmationPresented,
                    titleVisibility: .visible
                ) {
                    Button("Prepare Test PaymentIntent") {
                        Task { await prepareStripeTestPaymentIntent() }
                    }
                    Button("Not now", role: .cancel) {}
                } message: {
                    Text("This creates or reuses an unconfirmed Stripe Test-mode object for the existing signed obligation. It does not attach a card, confirm a payment, or move funds.")
                }

                if let stripeTestIntentReceipt {
                    Text("Test mode · \(stripeTestIntentReceipt.payment_intent_id) · \(stripeTestIntentReceipt.status)")
                        .font(.caption)
                        .foregroundStyle(muted)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("deal.payment.test-intent-receipt")
                    paymentQuoteBreakdown(
                        creatorAmount: stripeTestIntentReceipt.amount_minor,
                        cosignFee: stripeTestIntentReceipt.cosign_fee_minor,
                        stripeFee: stripeTestIntentReceipt.stripe_processing_fee_minor,
                        total: stripeTestIntentReceipt.brand_total_minor,
                        currency: stripeTestIntentReceipt.currency_code
                    )
                }
                if let stripeTestIntentFeedback {
                    Text(stripeTestIntentFeedback)
                        .font(.footnote)
                        .foregroundStyle(muted)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("deal.payment.test-intent-feedback")
                }
            }
            .padding(.top, 8)
        }
    }

    private func businessVerificationAction(_ handoff: BrandPaymentVerificationHandoff) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text("Business verification is required for this payment.")
                .font(.footnote)
                .foregroundStyle(muted)
                .fixedSize(horizontal: false, vertical: true)
            Button {
                Task { await openBrandVerification(handoff) }
            } label: {
                Label("Open business verification", systemImage: "checkmark.shield")
                    .font(.footnote.weight(.semibold))
                    .frame(minHeight: 44)
            }
            .buttonStyle(.bordered)
            .tint(CosignTheme.selectionAccent(isDark: dark))
            .disabled(busy || loading || presentedBrandVerification != nil)
            .accessibilityIdentifier("deal.payment.open-business-verification")
        }
    }

    @MainActor
    private func refreshBrandVerificationBlock() async {
        guard scenePhase == .active, let handoff = brandVerificationCandidate,
              isCurrentBrandVerification(handoff) else { return }
        let requestID = UUID()
        brandVerificationReadID = requestID
        guard await hasBrandVerificationWorkspaceAccess(handoff),
              brandVerificationReadID == requestID, scenePhase == .active else { return }
        guard let status = try? await DealPaymentsService.brandBusinessVerificationStatus(
            workspaceID: handoff.scope.workspaceID, expectedOwnerID: handoff.scope.ownerID
        ), brandVerificationReadID == requestID, isCurrentBrandVerification(handoff),
           scenePhase == .active else { return }
        if status.status == "verified" {
            if brandVerificationBlock == handoff {
                stripeTestCollectionFeedback = nil
                stripeTestIntentFeedback = nil
                feedback = CosignBackend.isProduction
                    ? "Business verification is complete. You can review the payment when it’s available."
                    : "Business verification is complete. You can review the test payment when it’s available."
            }
            brandVerificationBlock = nil
        } else {
            brandVerificationBlock = handoff
        }
    }

    @MainActor
    private func openBrandVerification(_ handoff: BrandPaymentVerificationHandoff) async {
        guard scenePhase == .active, !busy, !loading, currentBrandVerificationBlock == handoff,
              isCurrentBrandVerification(handoff) else { return }
        busy = true
        defer {
            if handoff.generation == contextGeneration { busy = false }
        }
        guard await hasBrandVerificationWorkspaceAccess(handoff) else { return }
        let latest = try? await DealPaymentsService.preflight(
            dealID: handoff.dealID, expectedOwnerID: handoff.scope.ownerID
        )
        guard scenePhase == .active, isCurrentBrandVerification(handoff),
              currentBrandVerificationBlock == handoff else { return }
        guard let latest, handoff.matches(latest) else {
            feedback = "Refresh payment status before opening business verification."
            return
        }
        presentedBrandVerification = handoff
    }

    private func isCurrentBrandVerification(_ handoff: BrandPaymentVerificationHandoff) -> Bool {
        !Task.isCancelled && brandVerificationCandidate == handoff
            && (try? CosignBackend.client.auth.currentSession?.user.id) == handoff.scope.ownerID
    }

    private func recordBrandVerificationBlock(for original: DealPaymentPreflight) {
        guard let handoff = brandVerificationCandidate, isCurrentBrandVerification(handoff),
              handoff.matches(original) else { return }
        brandVerificationReadID = nil
        brandVerificationBlock = handoff
    }

    @MainActor
    private func hasBrandVerificationWorkspaceAccess(_ handoff: BrandPaymentVerificationHandoff) async -> Bool {
        guard isCurrentBrandVerification(handoff) else { return false }
        let card = try? await BrandContractsService.get(
            workspaceID: handoff.scope.workspaceID, dealID: handoff.dealID,
            expectedActorID: handoff.scope.ownerID
        )
        return card?.deal_id == handoff.dealID && isCurrentBrandVerification(handoff)
    }

    private func canPrepareStripeTestPaymentIntent(_ details: DealPaymentPreflight) -> Bool {
        role == .brand
            && DealPaymentsService.stripeTestPaymentIntentPreviewEnabled
            && stripeTestCheckoutAttempt == nil && !stripeTestCheckoutRecoveryBlocked
            && hasCollectablePaymentObligation(details)
    }

    private var liveCheckoutScope: StripeLiveCheckoutScope? {
        guard role == .brand, StripeLiveCheckoutAvailability.isEnabled, !failed, !paymentAccessUnavailable,
              loadedDealID == dealID, let ownerID = loadedUserID,
              let identity = EmailAuthService.activeRecoveryIdentity, identity.ownerID == ownerID,
              let sessionID = identity.sessionID, loadedCheckoutSessionID == sessionID else { return nil }
        return StripeLiveCheckoutScope(dealID: dealID, ownerID: ownerID, sessionID: sessionID)
    }

    private func liveCheckoutTarget(_ details: DealPaymentPreflight) -> StripeLiveCheckoutTarget? {
        guard !busy, !loading, !recoveryBlocked, pendingAttempt == nil, currentBrandVerificationBlock == nil,
              hasCollectablePaymentObligation(details),
              let cycle = paymentCycles.first(where: { $0.obligation_id == details.obligation_id }) else { return nil }
        return StripeLiveCheckoutTarget(preflight: details, cycle: cycle)
    }

    private func canCollectStripeTestPayment(_ details: DealPaymentPreflight) -> Bool {
        role == .brand
            && !stripeTestCheckoutRecoveryBlocked
            && (stripeTestCheckoutAttempt == nil
                || stripeTestCheckoutAttempt?.obligationID == details.obligation_id)
            && stagingCheckoutAvailableForCurrentObligation(details)
    }

    private func stagingCheckoutAvailableForCurrentObligation(
        _ details: DealPaymentPreflight
    ) -> Bool {
        DealPaymentsService.stripeTestPaymentCollectionPreviewEnabled
            && hasCollectablePaymentObligation(details)
    }

    private func liveCheckoutAvailableForCurrentObligation(_ details: DealPaymentPreflight) -> Bool {
        StripeLiveCheckoutAvailability.isEnabled && hasCollectablePaymentObligation(details)
    }

    private func hasCollectablePaymentObligation(_ details: DealPaymentPreflight) -> Bool {
        guard paymentCyclesLoaded, !paymentCyclesFailed,
              let obligationID = details.obligation_id,
              let cycle = paymentCycles.first(where: { $0.obligation_id == obligationID }),
              DealPaymentCycleObligationPolicy.matches(cycle, preflight: details),
              DealPaymentCycleCheckoutVerificationPolicy.hasVerifiedAssignments(
                for: cycle,
                cycles: paymentCycles,
                titlesBySequence: paymentCycleAssignmentTitles
              ) else {
            return false
        }
        return (activeStage == .inProgress || activeStage == .paymentDue || activeStage == .paymentInProgress)
            && cycle.cycle_state == .paymentDue
            && cycle.amount_minor == details.amount_minor
            && cycle.currency_code == details.currency_code
            && details.funding_status == .notReceived
            && details.submission_status == .notReported
    }

    private var paymentScheduleSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Payment schedule")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(ink)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("deal.payment.schedule")

            ForEach(paymentCycles) { cycle in
                VStack(alignment: .leading, spacing: 5) {
                    Group {
                        if dynamicTypeSize.isAccessibilitySize {
                            VStack(alignment: .leading, spacing: 3) {
                                Text("Payment \(cycle.installment_sequence)")
                                    .font(.footnote.weight(.semibold))
                                    .foregroundStyle(ink)
                                    .fixedSize(horizontal: false, vertical: true)
                                Text(money(cycle.amount_minor, currency: cycle.currency_code))
                                    .font(.footnote.weight(.semibold))
                                    .foregroundStyle(ink)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        } else {
                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                Text("Payment \(cycle.installment_sequence)")
                                    .font(.footnote.weight(.semibold))
                                    .foregroundStyle(ink)
                                Spacer(minLength: 4)
                                Text(money(cycle.amount_minor, currency: cycle.currency_code))
                                    .font(.footnote.weight(.semibold))
                                    .foregroundStyle(ink)
                            }
                        }
                    }

                    Group {
                        if dynamicTypeSize.isAccessibilitySize {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(cycle.due_on.map(paymentDueDateLabel) ?? "On completion")
                                    .font(.caption)
                                    .foregroundStyle(muted)
                                    .fixedSize(horizontal: false, vertical: true)
                                Text(cycle.statusTitle)
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(cycle.showsPaidStatus
                                        ? CosignTheme.selectionAccent(isDark: dark) : muted)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        } else {
                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                Text(cycle.due_on.map(paymentDueDateLabel) ?? "On completion")
                                    .font(.caption)
                                    .foregroundStyle(muted)
                                Spacer(minLength: 4)
                                Text(cycle.statusTitle)
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(cycle.showsPaidStatus
                                        ? CosignTheme.selectionAccent(isDark: dark) : muted)
                            }
                        }
                    }

                    if let adjustment = cycle.test_adjustment {
                        DealPaymentTestAdjustmentCaption(adjustment: adjustment, currencyCode: cycle.currency_code)
                            .font(.caption)
                            .foregroundStyle(muted)
                    }

                    Text("\(cycle.approved_deliverable_count) of \(cycle.deliverable_count) assigned deliverables approved")
                        .font(.caption)
                        .foregroundStyle(muted)
                        .fixedSize(horizontal: false, vertical: true)

                    if cycle.installment_count > 1 {
                        Text(paymentCycleAssignmentTitles[cycle.installment_sequence].map {
                            "Covers: " + $0.joined(separator: ", ")
                        } ?? "Assigned work is listed in the signed agreement.")
                        .font(.caption)
                        .foregroundStyle(muted)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier(
                            "deal.payment.cycle.\(cycle.installment_sequence).assignments"
                        )
                    }
                }
                .padding(.vertical, 8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .overlay(alignment: .top) {
                    Rectangle()
                        .fill(dark ? CosignTheme.darkSoftBorder : CosignTheme.softBorder)
                        .frame(height: 1)
                        .accessibilityHidden(true)
                }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("deal.payment.cycle.\(cycle.installment_sequence)")
            }
        }
        .padding(.top, 8)
    }

    private func paymentDueDateLabel(_ value: String) -> String {
        let parser = DateFormatter()
        parser.calendar = Calendar(identifier: .gregorian)
        parser.locale = Locale(identifier: "en_US_POSIX")
        parser.timeZone = TimeZone(secondsFromGMT: 0)
        parser.dateFormat = "yyyy-MM-dd"
        guard let date = parser.date(from: value) else { return "Due date unavailable" }
        let display = DateFormatter()
        // A payment due date is a calendar date, not a local instant. Keep the
        // formatter on UTC so western timezones don’t render the prior day.
        display.timeZone = TimeZone(secondsFromGMT: 0)
        display.dateStyle = .medium
        display.timeStyle = .none
        return "Due \(display.string(from: date))"
    }

    @MainActor private func reviewStripeTestPayment() async {
        guard scenePhase == .active, !busy, !loading, !failed, pendingAttempt == nil, !recoveryBlocked,
              currentBrandVerificationBlock == nil,
              let session = EmailAuthService.activeRecoveryIdentity,
              let details,
              canCollectStripeTestPayment(details),
              let obligationID = details.obligation_id,
              let cycle = paymentCycles.first(where: { $0.obligation_id == obligationID }),
              let amountMinor = details.amount_minor,
              let currencyCode = details.currency_code else { return }

        let context = StripeTestPaymentSheetContext(
            dealID: dealID, session: session, generation: contextGeneration, obligationID: obligationID,
            cycle: cycle, workTitles: paymentCycleAssignmentTitles[cycle.installment_sequence] ?? []
        )
        guard isCurrentStripeTestAction(context) else { return }
        busy = true
        stripeTestVerificationContext = nil
        stripeTestCollectionFeedback = nil
        defer {
            if isCurrentStripeTestAction(context) { busy = false }
        }

        do {
            let quote = try await DealPaymentsService.prepareStripeTestPaymentIntent(
                obligationID: obligationID, expectedOwnerID: context.ownerID,
                expectedAmountMinor: amountMinor,
                expectedCurrencyCode: currencyCode,
                reviewSession: context.session,
                savedAttempt: stripeTestCheckoutAttempt
            )
            guard isCurrentStripeTestAction(context) else { return }
            guard scenePhase == .active, !loading, !failed,
                  let current = self.details, matchesStripeTestInstallment(context, preflight: current),
                  canCollectStripeTestPayment(current) else {
                throw DealPaymentsServiceError.testPaymentReviewChanged
            }

            stripeTestPaymentSheetContext = context
            stripeTestReviewedQuote = quote
            stripeTestCollectionFeedback = "Review the full total before continuing. Cosign updates the receipt only after the Staging webhook verifies the result."
            stripeTestCollectionConfirmationPresented = true
        } catch {
            guard isCurrentStripeTestAction(context) else { return }
            if case DealPaymentsServiceError.ownerChanged = error {
                clearForIdentityChange()
                await refresh()
                return
            }
            switch error as? DealPaymentsServiceError {
            case _ where stripeTestCheckoutAttempt != nil:
                stripeTestCollectionFeedback = "Couldn’t reopen the saved test checkout. Refresh to check its payment status."
            case .testPaymentUnavailable:
                stripeTestCollectionFeedback = "Staging test checkout isn’t configured yet. No payment was taken."
            case .testPaymentQuoteUnavailable:
                stripeTestCollectionFeedback = "A verified Staging payment quote isn’t available for this currency yet. No payment was taken."
            case .brandBusinessVerificationRequired:
                recordBrandVerificationBlock(for: details)
                stripeTestCollectionFeedback = "The Brand must complete business verification before paying. No payment was taken."
            case .brandPaymentPermissionRequired:
                stripeTestCollectionFeedback = "Your Brand role doesn’t have permission to manage campaign spending. Ask a workspace owner to update your access."
            case .testPaymentNotEligible:
                stripeTestCollectionFeedback = "This obligation cannot start a new Staging test checkout. Refresh its payment status."
            case .testPaymentNeedsReconciliation:
                stripeTestCollectionFeedback = "The existing Staging intent needs reconciliation before another checkout. No new intent was created."
            case .testPaymentReviewChanged:
                stripeTestCollectionFeedback = "Payment status changed. Refresh it and review the amount again."
            default:
                stripeTestCollectionFeedback = "Couldn’t prepare the Staging test checkout. Refresh payment status before trying again."
            }
        }
    }

    @MainActor private func continueStripeTestPayment(
        _ context: StripeTestPaymentSheetContext, reviewedQuote: StripeTestPaymentIntentReceipt
    ) async {
        guard stripeTestPaymentSheetContext == context, stripeTestReviewedQuote == reviewedQuote else { return }
        guard !busy, !stripeTestPaymentSheetPresented else { return }
        guard let initial = details, isCurrentStripeTestReview(context, reviewedQuote: reviewedQuote) else {
            clearStripeTestReview()
            stripeTestCollectionFeedback = "Payment status changed. Refresh it and review the amount again."
            return
        }

        busy = true
        stripeTestCollectionFeedback = "Checking the reviewed test payment…"
        defer {
            if isCurrentStripeTestAction(context) { busy = false }
        }
        do {
            let latest = try await DealPaymentsService.preflight(
                dealID: context.dealID, expectedOwnerID: context.ownerID, expectedSession: context.session
            )
            guard matchesStripeTestInstallment(context, preflight: latest),
                  isCurrentStripeTestReview(context, reviewedQuote: reviewedQuote) else {
                throw DealPaymentsServiceError.testPaymentReviewChanged
            }
            let verified = try await DealPaymentsService.collectStripeTestPayment(
                obligationID: context.obligationID, expectedSession: context.session,
                expectedAmountMinor: reviewedQuote.amount_minor,
                expectedCurrencyCode: reviewedQuote.currency_code, reviewedQuote: reviewedQuote
            )
            let attempt = StripeTestCheckoutAttempt(dealID: context.dealID, session: verified)
            guard try await DealPaymentsService.stripeTestCheckoutStatus(
                attempt, expectedSession: context.session
            ) == .unverified else {
                throw DealPaymentsServiceError.testPaymentReviewChanged
            }
            guard isCurrentStripeTestReview(context, reviewedQuote: reviewedQuote) else {
                throw DealPaymentsServiceError.testPaymentReviewChanged
            }
            try StripeTestCheckoutAttemptStore.save(attempt, ownerID: context.ownerID)
            stripeTestCheckoutAttempt = attempt
            stripeTestReviewedQuote = nil
            stripeTestPaymentSheetSession = verified
            stripeTestCollectionFeedback = nil
            stripeTestPaymentSheetPresented = true
        } catch {
            guard isCurrentStripeTestAction(context) else { return }
            if case DealPaymentsServiceError.ownerChanged = error {
                clearForIdentityChange()
                await refresh()
                return
            }
            clearStripeTestReview()
            if case DealPaymentsServiceError.brandBusinessVerificationRequired = error {
                recordBrandVerificationBlock(for: initial)
                stripeTestCollectionFeedback = "Business verification is required before this payment can continue."
            } else if case DealPaymentsServiceError.testPaymentUnavailable = error {
                stripeTestCollectionFeedback = "Staging test checkout isn’t configured yet. No payment was taken."
            } else {
                stripeTestCollectionFeedback = "Couldn’t confirm this test checkout. Refresh payment status and review the amount again."
            }
        }
    }

    private func isCurrentStripeTestReview(
        _ context: StripeTestPaymentSheetContext, reviewedQuote: StripeTestPaymentIntentReceipt
    ) -> Bool {
        guard stripeTestPaymentSheetContext == context, isCurrentStripeTestAction(context),
              scenePhase == .active, !loading, !failed, pendingAttempt == nil, !recoveryBlocked,
              currentBrandVerificationBlock == nil,
              stripeTestReviewedQuote == reviewedQuote,
              let details, matchesStripeTestInstallment(context, preflight: details) else { return false }
        return canCollectStripeTestPayment(details)
    }

    private func matchesStripeTestInstallment(
        _ context: StripeTestPaymentSheetContext, preflight: DealPaymentPreflight
    ) -> Bool {
        DealPaymentCycleObligationPolicy.matches(context.cycle, preflight: preflight)
            && paymentCycles.contains(context.cycle)
            && context.workTitles == (paymentCycleAssignmentTitles[context.cycle.installment_sequence] ?? [])
    }

    private func isCurrentStripeTestAction(_ context: StripeTestPaymentSheetContext) -> Bool {
        isCurrentAction(dealID: context.dealID, userID: context.ownerID, contextGeneration: context.generation)
            && matchesCheckoutSession(context.session)
    }

    private func matchesCheckoutSession(_ session: EmailRecoverySessionPolicy.Identity) -> Bool {
        guard let sessionID = session.sessionID else { return false }
        return loadedCheckoutSessionID == sessionID && EmailAuthService.activeRecoveryIdentity == session
    }

    @MainActor private func clearStripeTestReview() {
        stripeTestCollectionConfirmationPresented = false
        stripeTestReviewedQuote = nil
        stripeTestPaymentSheetSession = nil
        stripeTestPaymentSheetContext = nil
    }

    @MainActor private func finishStripeTestPaymentSheet(
        _ result: PaymentCollectionSheetOutcome, context: StripeTestPaymentSheetContext
    ) {
        guard stripeTestPaymentSheetContext == context,
              stripeTestCheckoutAttempt?.obligationID == context.obligationID,
              isCurrentStripeTestAction(context) else { return }

        stripeTestPaymentSheetPresented = false
        clearStripeTestReview()
        stripeTestCollectionFeedback = switch result {
        case .completed: "Checking for Stripe’s test payment confirmation…"
        case .cancelled: "Test checkout closed. Checking payment status…"
        case .failed: "Test checkout reported a problem. Checking payment status…"
        }
        stripeTestVerificationContext = context
    }

    @MainActor private func waitForStripeTestPaymentVerification(
        _ context: StripeTestPaymentSheetContext, attempt: StripeTestCheckoutAttempt
    ) async {
        let delays: [UInt64] = [0, 1_400_000_000, 2_400_000_000, 3_800_000_000]
        for delay in delays {
            do {
                try await Task.sleep(nanoseconds: delay)
            } catch {
                return
            }
            guard !Task.isCancelled, stripeTestVerificationContext == context,
                  stripeTestPaymentSheetContext == nil, stripeTestCheckoutAttempt == attempt,
                  isCurrentStripeTestAction(context) else { return }
            guard scenePhase == .active, !busy, !loading else {
                needsForegroundRefresh = true
                continue
            }
            await refresh()
        }
    }

    @MainActor private func prepareStripeTestPaymentIntent() async {
        guard !busy, !loading, !failed, pendingAttempt == nil, !recoveryBlocked,
              currentBrandVerificationBlock == nil,
              let requestedOwnerID = loadedUserID,
              loadedDealID == dealID,
              let details,
              canPrepareStripeTestPaymentIntent(details),
              let obligationID = details.obligation_id,
              let amountMinor = details.amount_minor,
              let currencyCode = details.currency_code else { return }

        let requestedDealID = dealID
        let requestedContextGeneration = contextGeneration
        busy = true
        stripeTestIntentFeedback = nil
        guard await authenticatedOwnerMatches(requestedOwnerID) else {
            guard isCurrentAction(
                dealID: requestedDealID, userID: requestedOwnerID,
                contextGeneration: requestedContextGeneration
            ) else { return }
            clearForIdentityChange()
            await refresh()
            return
        }

        do {
            let receipt = try await DealPaymentsService.prepareStripeTestPaymentIntent(
                obligationID: obligationID,
                expectedOwnerID: requestedOwnerID,
                expectedAmountMinor: amountMinor,
                expectedCurrencyCode: currencyCode
            )
            guard isCurrentAction(
                dealID: requestedDealID, userID: requestedOwnerID,
                contextGeneration: requestedContextGeneration
            ) else { return }
            let currentOwnerID = try? await CosignBackend.client.auth.session.user.id
            guard currentOwnerID == requestedOwnerID,
                  isCurrentAction(
                    dealID: requestedDealID, userID: requestedOwnerID,
                    contextGeneration: requestedContextGeneration
                  ) else {
                clearForIdentityChange()
                await refresh()
                return
            }
            stripeTestIntentReceipt = receipt
            stripeTestIntentFeedback = "Unconfirmed Test-mode intent prepared. No payment was taken and no funds moved."
        } catch {
            guard isCurrentAction(
                dealID: requestedDealID, userID: requestedOwnerID,
                contextGeneration: requestedContextGeneration
            ) else { return }
            if case DealPaymentsServiceError.ownerChanged = error {
                clearForIdentityChange()
                await refresh()
                return
            }
            switch error as? DealPaymentsServiceError {
            case .testPaymentUnavailable:
                stripeTestIntentFeedback = "Staging Test payments aren’t configured right now. No payment was taken."
            case .testPaymentQuoteUnavailable:
                stripeTestIntentFeedback = "A verified Staging payment quote isn’t available for this currency yet. No payment was taken."
            case .brandBusinessVerificationRequired:
                recordBrandVerificationBlock(for: details)
                stripeTestIntentFeedback = "The Brand must complete business verification before paying. No payment was taken."
            case .brandPaymentPermissionRequired:
                stripeTestIntentFeedback = "Your Brand role doesn’t have permission to manage campaign spending. Ask a workspace owner to update your access."
            case .testPaymentNotEligible:
                stripeTestIntentFeedback = "This signed obligation can’t prepare a test payment in its current state. Refresh to check it."
            case .testPaymentNeedsReconciliation:
                stripeTestIntentFeedback = "The previous Test-mode request needs reconciliation. Contact Cosign support before retrying."
            default:
                stripeTestIntentFeedback = "Couldn’t confirm the Test-mode intent. Try checking it again; the request is idempotent."
            }
        }
        if isCurrentAction(
            dealID: requestedDealID, userID: requestedOwnerID,
            contextGeneration: requestedContextGeneration
        ) {
            busy = false
        }
    }

    private func actionLabel(_ title: String, isBusy: Bool) -> some View {
        HStack(spacing: 8) {
            if isBusy { ProgressView().controlSize(.small) }
            Text(isBusy ? "Saving…" : title)
                .font(.footnote.weight(.semibold))
        }
        .frame(maxWidth: .infinity, minHeight: 44)
    }

    private func statusMessage(_ text: String) -> some View {
        Text(text)
            .font(.footnote)
            .foregroundStyle(muted)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(11)
            .background(dark ? CosignTheme.darkSoftSurface : CosignTheme.softSurface,
                        in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.updatesFrequently)
    }

    private func inlineState(_ text: String, isLoading: Bool = false) -> some View {
        HStack(spacing: 9) {
            if isLoading { ProgressView().controlSize(.small) }
            Text(text)
                .font(.footnote)
                .foregroundStyle(muted)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, minHeight: 38, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.updatesFrequently)
        .accessibilityIdentifier(isLoading ? "deal.payment.loading" : "deal.payment.load-error")
    }

    private func fundingLabel(_ status: DealPaymentFundingStatus?) -> String {
        switch status {
        case .notReceived: "No receipt confirmed"
        case .received: "Received · verified"
        case .cleared: "Cleared · verified"
        case .returned: "Returned · verified"
        case nil: "Unavailable"
        }
    }

    private func fundingTint(_ status: DealPaymentFundingStatus?) -> Color {
        switch status {
        case .notReceived:
            dark ? CosignTheme.darkAppearanceAccent : CosignTheme.appearanceAccent
        case .received, .cleared:
            dark ? CosignTheme.darkSuccessInk : CosignTheme.successInk
        case .returned:
            dark ? CosignTheme.darkWarningInk : CosignTheme.warningInk
        case nil:
            muted
        }
    }

    private func money(_ minor: Int64, currency: String) -> String {
        DealPaymentCurrencyPresentation.amount(minor, currencyCode: currency)
    }

    @ViewBuilder private func paymentQuoteBreakdown(
        creatorAmount: Int64,
        cosignFee: Int64,
        stripeFee: Int64,
        total: Int64,
        currency: String
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            paymentQuoteLine("Creator contract amount", amount: creatorAmount, currency: currency)
            paymentQuoteLine("Cosign transaction fee", amount: cosignFee, currency: currency)
            paymentQuoteLine("Estimated Stripe processing", amount: stripeFee, currency: currency)
            Divider()
            paymentQuoteLine("Brand total", amount: total, currency: currency, emphasized: true)
        }
        .padding(12)
        .background(
            dark ? CosignTheme.darkSurface : CosignTheme.surface,
            in: RoundedRectangle(cornerRadius: 12)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 12)
                .strokeBorder(CosignTheme.controlBorder(isDark: dark).opacity(0.7), lineWidth: 1)
        }
        .accessibilityIdentifier("deal.payment.test-fee-breakdown")
    }

    private func paymentQuoteLine(
        _ title: String,
        amount: Int64,
        currency: String,
        emphasized: Bool = false
    ) -> some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 3) {
                    Text(title)
                        .foregroundStyle(emphasized ? ink : muted)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(money(amount, currency: currency))
                        .foregroundStyle(ink)
                        .monospacedDigit()
                        .fixedSize(horizontal: false, vertical: true)
                }
            } else {
                HStack(spacing: 12) {
                    Text(title)
                        .foregroundStyle(emphasized ? ink : muted)
                    Spacer(minLength: 8)
                    Text(money(amount, currency: currency))
                        .foregroundStyle(ink)
                        .monospacedDigit()
                }
            }
        }
        .font(emphasized ? .subheadline.weight(.semibold) : .footnote)
        .accessibilityElement(children: .combine)
    }

    private var paymentHistorySection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button {
                historyExpanded.toggle()
                if historyExpanded && !historyLoaded && !historyLoading {
                    Task { await loadPaymentHistory() }
                }
            } label: {
                HStack(spacing: 8) {
                    Text("Payment history")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(ink)
                    Spacer(minLength: 4)
                    Text(historyExpanded ? "Hide" : "View")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(CosignTheme.selectionAccent(isDark: dark))
                }
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("deal.payment.history-toggle")
            .accessibilityValue(historyExpanded ? "Expanded" : "Collapsed")

            if historyExpanded {
                if historyLoading && historyEvents.isEmpty {
                    inlineState("Loading payment history…", isLoading: true)
                }
                if historyFailed {
                    VStack(alignment: .leading, spacing: 7) {
                        Text("Couldn’t load payment history.")
                            .font(.footnote)
                            .foregroundStyle(muted)
                            .accessibilityAddTraits(.updatesFrequently)
                        Button("Retry payment history") {
                            Task {
                                await loadPaymentHistory(
                                    beforeEventID: historyRetryCursor,
                                    append: historyRetryAppend
                                )
                            }
                        }
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                        .buttonStyle(.bordered)
                        .disabled(historyLoading)
                        .accessibilityIdentifier("deal.payment.history-retry")
                    }
                }
                if historyLoaded && historyEvents.isEmpty && !historyFailed {
                    Text("No payment history is available yet.")
                        .font(.footnote)
                        .foregroundStyle(muted)
                }
                ForEach(historyEvents) { event in
                    VStack(alignment: .leading, spacing: 3) {
                        Text(event.event_type.title)
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(ink)
                        Text("Occurred \(historyDate(event.occurred_at))")
                            .font(.caption)
                            .foregroundStyle(muted)
                        Text("Recorded \(historyDate(event.recorded_at))")
                            .font(.caption)
                            .foregroundStyle(muted)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 8)
                    .overlay(alignment: .bottom) {
                        Rectangle()
                            .fill(dark ? CosignTheme.darkSoftBorder : CosignTheme.softBorder)
                            .frame(height: 1)
                            .accessibilityHidden(true)
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("deal.payment.history-event.\(event.event_id)")
                }
                if historyHasMore {
                    Button {
                        Task { await loadPaymentHistory(beforeEventID: historyCursor, append: true) }
                    } label: {
                        actionLabel("Load earlier updates", isBusy: historyLoading)
                    }
                    .buttonStyle(.bordered)
                    .tint(CosignTheme.selectionAccent(isDark: dark))
                    .disabled(historyLoading || historyCursor == nil)
                    .accessibilityIdentifier("deal.payment.history-more")
                } else if historyLoaded && !historyEvents.isEmpty {
                    Text("End of payment history")
                        .font(.caption)
                        .foregroundStyle(muted)
                }
                if historyLoaded && !historyEvents.isEmpty {
                    Button("Refresh history") {
                        Task { await loadPaymentHistory() }
                    }
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
                    .font(.footnote.weight(.semibold))
                    .buttonStyle(.plain)
                    .foregroundStyle(CosignTheme.selectionAccent(isDark: dark))
                    .disabled(historyLoading)
                    .accessibilityIdentifier("deal.payment.history-refresh")
                }
            }
        }
        .padding(.top, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .top) {
            Rectangle()
                .fill(dark ? CosignTheme.darkSoftBorder : CosignTheme.softBorder)
                .frame(height: 1)
                .accessibilityHidden(true)
        }
    }

    private func historyDate(_ value: String) -> String {
        guard let date = DealPaymentTimestamp.date(from: value) else { return "Time unavailable" }
        return date.formatted(date: .abbreviated, time: .shortened)
    }

    @MainActor private func loadPaymentHistory(
        beforeEventID: Int64? = nil,
        append: Bool = false
    ) async {
        guard let requestedOwnerID = loadedUserID,
              loadedDealID == dealID, details?.obligation_id != nil,
              !historyLoading else { return }
        historyRequestGeneration += 1
        let request = historyRequestGeneration
        let requestedDealID = dealID
        let requestedContextGeneration = contextGeneration
        historyLoading = true
        historyFailed = false
        historyRetryCursor = beforeEventID
        historyRetryAppend = append

        guard await authenticatedOwnerMatches(requestedOwnerID) else {
            guard isCurrentHistory(
                request: request, dealID: requestedDealID,
                userID: requestedOwnerID, contextGeneration: requestedContextGeneration
            ) else { return }
            clearForIdentityChange()
            await refresh()
            return
        }
        do {
            let page = try await DealPaymentsService.history(
                dealID: requestedDealID,
                expectedOwnerID: requestedOwnerID,
                beforeEventID: beforeEventID,
                limit: 25
            )
            guard isCurrentHistory(
                request: request, dealID: requestedDealID,
                userID: requestedOwnerID, contextGeneration: requestedContextGeneration
            ) else { return }
            let currentOwnerID = try? await CosignBackend.client.auth.session.user.id
            guard currentOwnerID == requestedOwnerID,
                  isCurrentHistory(
                    request: request, dealID: requestedDealID,
                    userID: requestedOwnerID, contextGeneration: requestedContextGeneration
                  ) else {
                clearForIdentityChange()
                await refresh()
                return
            }
            historyEvents = append ? historyEvents + page : page
            historyCursor = page.last?.event_id
            historyHasMore = page.first?.has_more ?? false
            historyLoaded = true
            historyFailed = false
        } catch {
            guard isCurrentHistory(
                request: request, dealID: requestedDealID,
                userID: requestedOwnerID, contextGeneration: requestedContextGeneration
            ) else { return }
            if case DealPaymentsServiceError.ownerChanged = error {
                clearForIdentityChange()
                await refresh()
                return
            }
            if DealPaymentAuthContextPolicy.isAccessDenial((error as? PostgrestError)?.code) {
                historyEvents = []
                historyCursor = nil
                historyHasMore = false
                historyLoaded = false
                historyLoading = false
                historyFailed = true
                historyRetryCursor = nil
                historyRetryAppend = false
                await refresh()
                return
            }
            historyFailed = true
        }
        if isCurrentHistory(
            request: request, dealID: requestedDealID,
            userID: requestedOwnerID, contextGeneration: requestedContextGeneration
        ) {
            historyLoading = false
        }
    }

    @MainActor private func refresh() async {
        refreshGeneration += 1
        let request = refreshGeneration
        let requestedDealID = dealID
        var requestedContextGeneration = contextGeneration
        if loadedDealID != requestedDealID {
            contextGeneration += 1
            requestedContextGeneration = contextGeneration
            loadedDealID = requestedDealID
            clearPaymentContext()
            loadedUserID = nil
        }
        loading = true
        failed = false
        paymentAccessUnavailable = false
        paymentCyclesLoaded = false
        paymentCyclesFailed = false
        paymentCycleAssignmentTitles = [:]
        feedback = nil
        var requestedOwnerID: UUID?
        do {
            let authSession = try await CosignBackend.client.auth.session
            let actor = authSession.user
            guard isCurrentRefresh(
                request: request, dealID: requestedDealID,
                contextGeneration: requestedContextGeneration
            ) else { return }
            requestedOwnerID = actor.id
            let authIdentity = EmailAuthService.recoveryIdentity(authSession)
            let checkoutSessionID = tracksCheckoutSession ? authIdentity.sessionID : nil
            if let loadedUserID, loadedUserID != actor.id || loadedCheckoutSessionID != checkoutSessionID {
                contextGeneration += 1
                requestedContextGeneration = contextGeneration
                clearPaymentContext()
            }
            userID = actor.id
            loadedUserID = actor.id
            loadedCheckoutSessionID = checkoutSessionID
            do {
                let saved = try DealPaymentActionAttemptStore.load(
                    userID: actor.id, dealID: requestedDealID
                )
                pendingAttempt = showsCompletionActions || saved?.action.completionOperation == nil ? saved : nil
                attemptConfirmed = false
                recoveryBlocked = false
            } catch {
                pendingAttempt = nil
                attemptConfirmed = false
                recoveryBlocked = true
            }
            var latest = try await DealPaymentsService.preflight(
                dealID: requestedDealID, expectedOwnerID: actor.id
            )
            guard latest.deal_id == requestedDealID,
                  await refreshResultStillOwned(
                    by: actor.id,
                    request: request,
                    dealID: requestedDealID,
                    contextGeneration: requestedContextGeneration
                  ) else { return }
            if await restoreStripeTestCheckout(
                session: authIdentity,
                dealID: requestedDealID,
                request: request,
                contextGeneration: requestedContextGeneration
            ) {
                latest = try await DealPaymentsService.preflight(
                    dealID: requestedDealID, expectedOwnerID: actor.id
                )
            }
            guard isCurrentRefresh(
                request: request, dealID: requestedDealID,
                contextGeneration: requestedContextGeneration
            ) else { return }
            do {
                let cycles = try await DealPaymentsService.paymentCycles(
                    dealID: requestedDealID, expectedOwnerID: actor.id
                )
                guard await refreshResultStillOwned(
                    by: actor.id,
                    request: request,
                    dealID: requestedDealID,
                    contextGeneration: requestedContextGeneration
                ) else { return }
                paymentCycles = cycles
                paymentCyclesLoaded = true
                paymentCyclesFailed = false
            } catch {
                if case DealPaymentsServiceError.ownerChanged = error {
                    throw error
                }
                if DealPaymentAuthContextPolicy.isAccessDenial((error as? PostgrestError)?.code) {
                    throw error
                }
                guard isCurrentRefresh(
                    request: request,
                    dealID: requestedDealID,
                    contextGeneration: requestedContextGeneration
                ) else { return }
                paymentCycles = []
                paymentCyclesLoaded = false
                paymentCyclesFailed = true
            }
            details = latest
            failed = false
            try await reconcilePendingAttempt(
                latest, actorID: actor.id, request: request, contextGeneration: requestedContextGeneration
            )
            guard isCurrentRefresh(
                request: request, dealID: requestedDealID, contextGeneration: requestedContextGeneration
            ) else { return }
            loading = false
            if paymentCyclesLoaded, paymentCycles.count > 1 {
                let assignmentOwnerID = actor.id
                let assignmentContextGeneration = requestedContextGeneration
                Task { @MainActor in
                    await loadPaymentCycleAssignmentTitles(
                        dealID: requestedDealID,
                        ownerID: assignmentOwnerID,
                        request: request,
                        contextGeneration: assignmentContextGeneration
                    )
                }
            }
        } catch {
            let disposition = DealPaymentAuthContextPolicy.refreshFailureDisposition(
                isCurrentRequest: isCurrentRefresh(
                    request: request,
                    dealID: requestedDealID,
                    contextGeneration: requestedContextGeneration
                ),
                hasVerifiedOwner: requestedOwnerID != nil,
                errorCode: (error as? PostgrestError)?.code
            )
            switch disposition {
            case .ignoreStaleRequest:
                return
            case .retainVerifiedOwnerData:
                guard let requestedOwnerID,
                      await refreshResultStillOwned(
                        by: requestedOwnerID,
                        request: request,
                        dealID: requestedDealID,
                        contextGeneration: requestedContextGeneration
                      ) else { return }
                failed = true
                loading = false
            case .clearPrivateDataAndShowRetry:
                showAuthenticationRetryState(dealID: requestedDealID)
            case .clearPrivateDataAndShowAccessUnavailable:
                showAuthenticationRetryState(dealID: requestedDealID, accessUnavailable: true)
            }
        }
    }

    @MainActor private func restoreStripeTestCheckout(
        session: EmailRecoverySessionPolicy.Identity, dealID requestedDealID: UUID, request: Int,
        contextGeneration requestedContextGeneration: Int
    ) async -> Bool {
        guard role == .brand, DealPaymentsService.stripeTestPaymentCollectionPreviewEnabled,
              stripeTestPaymentSheetContext == nil, matchesCheckoutSession(session) else { return false }
        let ownerID = session.ownerID
        do {
            guard let attempt = try StripeTestCheckoutAttemptStore.load(
                ownerID: ownerID, dealID: requestedDealID
            ) else {
                stripeTestCheckoutAttempt = nil
                stripeTestCheckoutRecoveryBlocked = false
                return false
            }
            let status = try await DealPaymentsService.stripeTestCheckoutStatus(
                attempt, expectedSession: session
            )
            guard !Task.isCancelled, await refreshResultStillOwned(
                by: ownerID, request: request, dealID: requestedDealID,
                contextGeneration: requestedContextGeneration
            ), matchesCheckoutSession(session) else { return false }
            if status == .unverified {
                stripeTestCheckoutAttempt = attempt
            } else {
                try StripeTestCheckoutAttemptStore.clear(attempt, ownerID: ownerID)
                stripeTestCheckoutAttempt = nil
            }
            stripeTestCheckoutRecoveryBlocked = false
            stripeTestCollectionFeedback = status.message
            // The receipt can arrive after the first read of the payment projection.
            return status != .unverified
        } catch {
            guard !Task.isCancelled, await refreshResultStillOwned(
                by: ownerID, request: request, dealID: requestedDealID,
                contextGeneration: requestedContextGeneration
            ), matchesCheckoutSession(session) else { return false }
            stripeTestCheckoutRecoveryBlocked = true
            stripeTestCollectionFeedback = "Test checkout status is unavailable. Refresh payment status before trying again."
            return false
        }
    }

    @MainActor private func loadPaymentCycleAssignmentTitles(
        dealID requestedDealID: UUID,
        ownerID expectedOwnerID: UUID,
        request: Int,
        contextGeneration requestedContextGeneration: Int
    ) async {
        guard isCurrentRefresh(
            request: request,
            dealID: requestedDealID,
            contextGeneration: requestedContextGeneration
        ),
              paymentCyclesLoaded,
              paymentCycles.count > 1,
              let firstCycle = paymentCycles.first,
              paymentCycles.allSatisfy({ $0.payment_schedule != BrandContractPaymentSchedule.onCompletion.rawValue }) else {
            return
        }
        var usesLegacyAssignmentReader = false
        do {
            let scopedWork = try await DealPaymentsService.paymentCycleWork(
                dealID: requestedDealID, contractVersion: firstCycle.contract_version,
                expectedOwnerID: expectedOwnerID
            )
            guard await refreshResultStillOwned(
                by: expectedOwnerID,
                request: request,
                dealID: requestedDealID,
                contextGeneration: requestedContextGeneration
            ) else { return }
            if let scopedWork {
                paymentCycleAssignmentTitles = DealPaymentCycleWork.titlesBySequence(scopedWork, matching: paymentCycles) ?? [:]
                return
            }

            usesLegacyAssignmentReader = true
            let contract = try await DealContractLifecycleService.status(
                dealID: requestedDealID,
                expectedActorUserID: expectedOwnerID
            )
            guard await refreshResultStillOwned(
                by: expectedOwnerID,
                request: request,
                dealID: requestedDealID,
                contextGeneration: requestedContextGeneration
            ) else { return }
            let deliverables = try await DealDeliverablesService.listTitles(
                dealID: requestedDealID,
                expectedUserID: expectedOwnerID
            )
            guard await refreshResultStillOwned(
                by: expectedOwnerID,
                request: request,
                dealID: requestedDealID,
                contextGeneration: requestedContextGeneration
            ) else { return }
            paymentCycleAssignmentTitles = DealPaymentCycleAssignmentPresentationPolicy
                .titlesBySequence(
                    cycles: paymentCycles,
                    contract: contract,
                    deliverables: deliverables
                ) ?? [:]
        } catch {
            guard await refreshResultStillOwned(
                by: expectedOwnerID,
                request: request,
                dealID: requestedDealID,
                contextGeneration: requestedContextGeneration
            ) else { return }
            let errorCode = (error as? PostgrestError)?.code
            if !usesLegacyAssignmentReader, DealPaymentAuthContextPolicy.isAccessDenial(errorCode) {
                showAuthenticationRetryState(dealID: requestedDealID, accessUnavailable: errorCode == "42501")
                return
            }
            paymentCycleAssignmentTitles = [:]
        }
    }

    @MainActor private func showAuthenticationRetryState(
        dealID requestedDealID: UUID, accessUnavailable: Bool = false
    ) {
        refreshGeneration += 1
        contextGeneration += 1
        loadedDealID = requestedDealID
        loadedUserID = nil
        clearPaymentContext()
        paymentAccessUnavailable = accessUnavailable
        failed = true
        loading = false
    }

    @MainActor private func refreshResultStillOwned(
        by expectedOwnerID: UUID?,
        request: Int,
        dealID requestedDealID: UUID,
        contextGeneration requestedContextGeneration: Int
    ) async -> Bool {
        guard isCurrentRefresh(
            request: request,
            dealID: requestedDealID,
            contextGeneration: requestedContextGeneration
        ), let expectedOwnerID else { return false }

        let currentOwnerID = try? await CosignBackend.client.auth.session.user.id
        guard isCurrentRefresh(
            request: request,
            dealID: requestedDealID,
            contextGeneration: requestedContextGeneration
        ) else { return false }
        guard DealPaymentAuthContextPolicy.acceptsRefreshResult(
            expectedOwnerID: expectedOwnerID,
            currentOwnerID: currentOwnerID,
            loadedOwnerID: loadedUserID
        ), userID == expectedOwnerID else {
            clearForIdentityChange()
            await refresh()
            return false
        }
        return true
    }

    @MainActor private func clearPaymentContext() {
        loadedCheckoutSessionID = nil
        details = nil
        paymentCycles = []
        paymentCyclesLoaded = false
        paymentCyclesFailed = false
        paymentCycleAssignmentTitles = [:]
        userID = nil
        pendingAttempt = nil
        attemptConfirmed = false
        failed = false
        paymentAccessUnavailable = false
        busy = false
        recoveryBlocked = false
        feedback = nil
        confirmation = nil
        stripeTestIntentConfirmationPresented = false
        stripeTestIntentReceipt = nil
        stripeTestIntentFeedback = nil
        stripeTestCollectionFeedback = nil
        stripeTestPaymentSheetPresented = false
        stripeTestCheckoutAttempt = nil
        stripeTestCheckoutRecoveryBlocked = false
        stripeTestVerificationContext = nil
        brandVerificationBlock = nil
        presentedBrandVerification = nil
        brandVerificationReadID = nil
        clearStripeTestReview()
        historyRequestGeneration += 1
        historyExpanded = false
        historyEvents = []
        historyCursor = nil
        historyHasMore = false
        historyLoaded = false
        historyLoading = false
        historyFailed = false
        historyRetryCursor = nil
        historyRetryAppend = false
    }

    @MainActor private func clearForIdentityChange() {
        refreshGeneration += 1
        contextGeneration += 1
        loadedDealID = dealID
        loadedUserID = nil
        clearPaymentContext()
        loading = true
        failed = false
    }

    @MainActor private func watchAuthChanges() async {
        guard let client = try? CosignBackend.client else { return }
        for await _ in client.auth.authStateChanges {
            guard !Task.isCancelled else { return }
            let active = client.auth.currentSession.map(EmailAuthService.recoveryIdentity)
            let nextOwnerID = active?.ownerID
            let checkoutSessionChanged = tracksCheckoutSession && active?.sessionID != loadedCheckoutSessionID
            guard checkoutSessionChanged || DealPaymentAuthContextPolicy.shouldReset(
                previousOwnerID: loadedUserID,
                nextOwnerID: nextOwnerID
            ) else { continue }
            clearForIdentityChange()
            await refresh()
        }
    }

    @MainActor private func recheckBrandPaymentAccessWhileActive() async {
        guard role == .brand, scenePhase == .active else { return }
        while !Task.isCancelled {
            do {
                try await Task.sleep(
                    nanoseconds: InAppNotificationRefreshPolicy.activeRefreshIntervalNanoseconds
                )
            } catch {
                return
            }
            guard scenePhase == .active, !Task.isCancelled else { return }
            guard let expectedOwnerID = loadedUserID, loadedDealID == dealID,
                  details != nil, !loading, !busy else { continue }
            let request = refreshGeneration
            let expectedContext = contextGeneration
            do {
                _ = try await DealPaymentsService.preflight(
                    dealID: dealID, expectedOwnerID: expectedOwnerID
                )
            } catch {
                let code = (error as? PostgrestError)?.code
                guard !Task.isCancelled, isCurrentRefresh(
                    request: request, dealID: dealID, contextGeneration: expectedContext
                ), loadedUserID == expectedOwnerID,
                   DealPaymentAuthContextPolicy.isAccessDenial(code) else { continue }
                showAuthenticationRetryState(dealID: dealID, accessUnavailable: code == "42501")
            }
        }
    }

    @MainActor private func authenticatedOwnerMatches(_ expectedOwnerID: UUID) async -> Bool {
        let currentOwnerID = try? await CosignBackend.client.auth.session.user.id
        guard DealPaymentAuthContextPolicy.acceptsOwner(
            expectedOwnerID: expectedOwnerID,
            currentOwnerID: currentOwnerID
        ) else { return false }
        return userID == expectedOwnerID && loadedUserID == expectedOwnerID
    }

    private func isCurrentRefresh(
        request: Int, dealID requestedDealID: UUID, contextGeneration requestedContext: Int
    ) -> Bool {
        request == refreshGeneration && requestedDealID == dealID
            && requestedContext == contextGeneration && loadedDealID == requestedDealID
    }

    private func isCurrentAction(
        dealID requestedDealID: UUID, userID requestedUserID: UUID,
        contextGeneration requestedContext: Int
    ) -> Bool {
        requestedDealID == dealID && requestedUserID == userID
            && requestedContext == contextGeneration
            && loadedDealID == requestedDealID && loadedUserID == requestedUserID
    }

    private func isCurrentHistory(
        request: Int,
        dealID requestedDealID: UUID,
        userID requestedUserID: UUID,
        contextGeneration requestedContext: Int
    ) -> Bool {
        request == historyRequestGeneration && requestedDealID == dealID
            && requestedUserID == userID && requestedContext == contextGeneration
            && loadedDealID == requestedDealID && loadedUserID == requestedUserID
    }

    @MainActor private func refreshWhenReady() {
        guard DealPaymentStatusRefreshPolicy.canRefresh(
            isActive: scenePhase == .active,
            isLoading: loading,
            isBusy: busy
        ) else { return }
        guard needsStageRefresh || needsForegroundRefresh else { return }
        needsStageRefresh = false
        needsForegroundRefresh = false
        Task { await refresh() }
    }

    @MainActor private func begin(_ action: DealPaymentAction, expectedVersion: Int) async {
        guard let userID, !busy, !loading, !failed, !recoveryBlocked, pendingAttempt == nil,
              expectedVersion > 0 else { return }
        if let operation = action.completionOperation {
            guard details?.contract_version == expectedVersion, activeStage == operation.expectedStage else {
                feedback = "The agreement or deal stage changed. Refresh before confirming completion."
                return
            }
        }
        let attempt = DealPaymentActionAttempt(
            dealID: dealID, action: action,
            expectedVersion: expectedVersion, requestID: UUID(),
            completionContractVersion: action.completionOperation == nil ? nil : expectedVersion
        )
        do {
            try DealPaymentActionAttemptStore.save(attempt, userID: userID)
            pendingAttempt = attempt
            attemptConfirmed = false
            await perform(action, retry: false)
        } catch {
            feedback = "This update couldn’t be secured. Try again."
        }
    }

    @MainActor private func perform(_ action: DealPaymentAction, retry: Bool = true) async {
        guard let userID, let attempt = pendingAttempt,
              attempt.action == action, attempt.dealID == dealID,
              loadedDealID == dealID, loadedUserID == userID, !busy else { return }
        if action == .reportTransfer || action == .withdrawTransferReport {
            clearLegacyTransferAttempt(userID: userID)
            feedback = "This saved transfer update can’t be retried. Cosign checkout isn’t available yet."
            return
        }
        let requestedDealID = attempt.dealID
        let requestedUserID = userID
        let requestedContextGeneration = contextGeneration
        busy = true
        feedback = nil
        defer {
            if isCurrentAction(
                dealID: requestedDealID, userID: requestedUserID,
                contextGeneration: requestedContextGeneration
            ) { busy = false }
        }
        guard await authenticatedOwnerMatches(requestedUserID) else {
            guard isCurrentAction(
                dealID: requestedDealID, userID: requestedUserID,
                contextGeneration: requestedContextGeneration
            ) else { return }
            clearForIdentityChange()
            await refresh()
            return
        }
        var confirmedFeedback: String?
        do {
            switch action {
            case .markComplete, .approveCompletion:
                guard let operation = action.completionOperation else {
                    throw DealPaymentsServiceError.invalidRequest
                }
                let result = try await performCompletion(
                    attempt, operation: operation, ownerID: requestedUserID,
                    contextGeneration: requestedContextGeneration, retry: retry
                )
                guard isCurrentAction(
                    dealID: requestedDealID, userID: requestedUserID,
                    contextGeneration: requestedContextGeneration
                ), pendingAttempt == attempt else { return }
                guard let result else {
                    try DealPaymentActionAttemptStore.clear(attempt, userID: requestedUserID)
                    pendingAttempt = nil
                    feedback = "This older request has no confirmation. Review the current agreement before trying again."
                    return
                }
                attemptConfirmed = true
                confirmedFeedback = publishCompletion(result, operation: operation)
                if operation == .approveCompletion {
                    do {
                        let latest = try await DealPaymentsService.preflight(
                            dealID: requestedDealID, expectedOwnerID: requestedUserID
                        )
                        guard isCurrentAction(
                            dealID: requestedDealID, userID: requestedUserID,
                            contextGeneration: requestedContextGeneration
                        ), latest.deal_id == requestedDealID, pendingAttempt == attempt else { return }
                        details = latest
                        failed = false
                    } catch {
                        guard isCurrentAction(
                            dealID: requestedDealID, userID: requestedUserID,
                            contextGeneration: requestedContextGeneration
                        ), pendingAttempt == attempt else { return }
                        if case DealPaymentsServiceError.ownerChanged = error {
                            clearForIdentityChange()
                            await refresh()
                            return
                        }
                        if DealPaymentAuthContextPolicy.isAccessDenial((error as? PostgrestError)?.code) {
                            showAuthenticationRetryState(dealID: requestedDealID, accessUnavailable: true)
                            return
                        }
                        failed = true
                        confirmedFeedback = "Completion approved. Refresh to check the latest payment status."
                    }
                }
            case .createObligation:
                try await recordObligation(
                    attempt, ownerID: requestedUserID, contextGeneration: requestedContextGeneration, retry: retry
                )
                await finishRecordedObligation(
                    attempt, ownerID: requestedUserID, contextGeneration: requestedContextGeneration
                )
                return
            case .reportTransfer:
                let result = try await DealPaymentsService.recordSubmission(
                    dealID: requestedDealID,
                    expectedOwnerID: requestedUserID,
                    expectedVersion: attempt.expectedVersion,
                    requestID: attempt.requestID
                )
                guard isCurrentAction(
                    dealID: requestedDealID, userID: requestedUserID,
                    contextGeneration: requestedContextGeneration
                ) else { return }
                attemptConfirmed = true
                update(details, obligationID: result.obligation_id,
                       funding: result.funding_status,
                       submission: result.submission_status,
                       version: result.payment_version,
                       statusAt: result.brand_submitted_at)
            case .withdrawTransferReport:
                let result = try await DealPaymentsService.recordSubmissionCancellation(
                    dealID: requestedDealID,
                    expectedOwnerID: requestedUserID,
                    expectedVersion: attempt.expectedVersion,
                    requestID: attempt.requestID
                )
                guard isCurrentAction(
                    dealID: requestedDealID, userID: requestedUserID,
                    contextGeneration: requestedContextGeneration
                ) else { return }
                attemptConfirmed = true
                update(details, obligationID: result.obligation_id,
                       funding: result.funding_status,
                       submission: result.submission_status,
                       version: result.payment_version,
                       statusAt: result.brand_submission_cancelled_at)
            }
            finishPaymentAttempt(
                attempt, ownerID: requestedUserID, message: confirmedFeedback ?? successMessage(action)
            )
        } catch {
            guard isCurrentAction(
                dealID: requestedDealID, userID: requestedUserID,
                contextGeneration: requestedContextGeneration
            ) else { return }
            if case DealPaymentsServiceError.ownerChanged = error {
                clearForIdentityChange()
                await refresh()
                return
            }
            if let operation = action.completionOperation {
                await recoverCompletionFailure(
                    error, attempt: attempt, operation: operation, ownerID: requestedUserID,
                    contextGeneration: requestedContextGeneration, retry: retry
                )
                return
            }
            if action == .createObligation {
                await recoverObligationFailure(
                    error, attempt: attempt, ownerID: requestedUserID,
                    contextGeneration: requestedContextGeneration
                )
                return
            }
            if let error = error as? PostgrestError,
               let paymentMessage = DealPaymentStatusCopy.paymentUnavailableMessage(
                    code: error.code ?? "", message: error.message
               ) {
                clearLegacyTransferAttempt(userID: requestedUserID)
                feedback = paymentMessage
            } else {
                feedback = attemptConfirmed
                    ? "The server confirmed this update, but its saved retry couldn’t be cleared. Confirm the saved update to clear it."
                    : "Couldn’t confirm this update. Retry the same request."
            }
        }
    }

    @MainActor private func recordObligation(
        _ attempt: DealPaymentActionAttempt, ownerID: UUID, contextGeneration: Int, retry: Bool
    ) async throws {
        if retry {
            do {
                if try await obligationReceipt(for: attempt, ownerID: ownerID) != nil { return }
            } catch let error as PostgrestError where error.code == "PGRST202" {
                // Explicit retries on older backends still use the same
                // actor, agreement version, and request key.
            }
        }
        guard !Task.isCancelled, pendingAttempt == attempt,
              isCurrentAction(dealID: attempt.dealID, userID: ownerID, contextGeneration: contextGeneration) else {
            throw DealPaymentsServiceError.ownerChanged
        }
        _ = try await DealPaymentsService.createObligation(
            dealID: attempt.dealID, expectedOwnerID: ownerID,
            expectedContractVersion: attempt.expectedVersion, requestID: attempt.requestID
        )
    }

    private func obligationReceipt(
        for attempt: DealPaymentActionAttempt, ownerID: UUID
    ) async throws -> DealObligationReceipt? {
        try await DealPaymentsService.obligationReceipt(
            dealID: attempt.dealID, expectedOwnerID: ownerID,
            expectedContractVersion: attempt.expectedVersion, requestID: attempt.requestID
        )
    }

    @MainActor private func finishRecordedObligation(
        _ attempt: DealPaymentActionAttempt, ownerID: UUID, contextGeneration: Int
    ) async {
        guard pendingAttempt == attempt,
              isCurrentAction(dealID: attempt.dealID, userID: ownerID, contextGeneration: contextGeneration) else { return }
        let message = successMessage(.createObligation)
        finishPaymentAttempt(attempt, ownerID: ownerID, message: message)
        guard pendingAttempt == nil else { return }
        await refresh()
        guard isCurrentAction(dealID: attempt.dealID, userID: ownerID, contextGeneration: contextGeneration),
              pendingAttempt == nil, !failed else { return }
        feedback = message
    }

    @MainActor private func recoverObligationFailure(
        _ error: Error, attempt: DealPaymentActionAttempt, ownerID: UUID, contextGeneration: Int
    ) async {
        guard pendingAttempt == attempt,
              (try? CosignBackend.client.auth.currentSession?.user.id) == ownerID else { return }
        if let error = error as? PostgrestError {
            if error.code == "28000" {
                showAuthenticationRetryState(dealID: attempt.dealID)
                return
            }
            if error.code == "40001", error.message == "deal_payment_contract_version_changed" {
                do {
                    try DealPaymentActionAttemptStore.clear(attempt, userID: ownerID)
                    pendingAttempt = nil
                    feedback = "The signed agreement changed. Refresh before recording its obligation."
                } catch {
                    feedback = "The saved request couldn’t be cleared. Try again."
                }
                return
            }
            if let message = DealPaymentStatusCopy.paymentUnavailableMessage(
                code: error.code ?? "", message: error.message
            ) {
                feedback = message
                return
            }
        }
        let receipt = try? await obligationReceipt(for: attempt, ownerID: ownerID)
        guard !Task.isCancelled, pendingAttempt == attempt,
              isCurrentAction(dealID: attempt.dealID, userID: ownerID, contextGeneration: contextGeneration),
              (try? CosignBackend.client.auth.currentSession?.user.id) == ownerID else { return }
        if receipt != nil {
            await finishRecordedObligation(attempt, ownerID: ownerID, contextGeneration: contextGeneration)
        } else {
            feedback = "Obligation status is unconfirmed. The saved request is available to check again."
        }
    }

    @MainActor private func performCompletion(
        _ attempt: DealPaymentActionAttempt, operation: DealCompletionOperation, ownerID: UUID,
        contextGeneration: Int, retry: Bool
    ) async throws -> DealCompletionResult? {
        if retry {
            do {
                let receipt = try await completionReceipt(for: attempt, operation: operation, ownerID: ownerID)
                // A legacy unconfirmed request lacks the signed version needed
                // to submit under the new contract.
                if receipt != nil || attempt.completionContractVersion == nil { return receipt }
            } catch let error as PostgrestError where error.code == "PGRST202"
                && attempt.completionContractVersion == nil {
                // The legacy RPC can replay its own request on an older backend.
            }
        }
        guard !Task.isCancelled, pendingAttempt == attempt,
              isCurrentAction(dealID: attempt.dealID, userID: ownerID, contextGeneration: contextGeneration) else {
            throw DealPaymentsServiceError.ownerChanged
        }
        if let version = attempt.completionContractVersion {
            return try await DealPaymentsService.submitCompletion(
                dealID: attempt.dealID, operation: operation, expectedContractVersion: version,
                requestID: attempt.requestID, expectedOwnerID: ownerID
            )
        }
        switch operation {
        case .markComplete:
            return try await DealPaymentsService.markCompletion(
                dealID: attempt.dealID, expectedOwnerID: ownerID, requestID: attempt.requestID
            )
        case .approveCompletion:
            return try await DealPaymentsService.approveCompletion(
                dealID: attempt.dealID, expectedOwnerID: ownerID, requestID: attempt.requestID
            )
        }
    }

    private func completionReceipt(
        for attempt: DealPaymentActionAttempt, operation: DealCompletionOperation, ownerID: UUID
    ) async throws -> DealCompletionResult? {
        try await DealPaymentsService.completionReceipt(
            dealID: attempt.dealID, operation: operation, expectedContractVersion: attempt.completionContractVersion,
            requestID: attempt.requestID, expectedOwnerID: ownerID
        )
    }

    @MainActor private func recoverCompletionFailure(
        _ error: Error, attempt: DealPaymentActionAttempt, operation: DealCompletionOperation,
        ownerID: UUID, contextGeneration: Int, retry: Bool
    ) async {
        guard pendingAttempt == attempt,
              (try? CosignBackend.client.auth.currentSession?.user.id) == ownerID else { return }
        if let error = error as? PostgrestError {
            if error.code == "28000" || (operation == .markComplete && error.code == "42501") {
                showAuthenticationRetryState(dealID: attempt.dealID, accessUnavailable: error.code == "42501")
                return
            }
            let stale = error.code == "40001" && (
                error.message == "deal_completion_contract_changed" || error.message == "deal_completion_stage_changed"
            )
            if stale || (error.code == "PGRST202" && !retry) {
                do {
                    try DealPaymentActionAttemptStore.clear(attempt, userID: ownerID)
                    pendingAttempt = nil
                    feedback = stale
                        ? "The agreement or deal stage changed. Refresh and review the current agreement."
                        : "Completion updates are unavailable. Try again later."
                } catch {
                    feedback = "The saved request couldn’t be cleared. Try again."
                }
                return
            }
            if let message = DealPaymentStatusCopy.completionFailureMessage(
                code: error.code ?? "", message: error.message
            ) {
                feedback = message
                return
            }
        }
        let receipt = try? await completionReceipt(for: attempt, operation: operation, ownerID: ownerID)
        guard !Task.isCancelled, pendingAttempt == attempt,
              isCurrentAction(dealID: attempt.dealID, userID: ownerID, contextGeneration: contextGeneration),
              (try? CosignBackend.client.auth.currentSession?.user.id) == ownerID else { return }
        if let receipt {
            let message = publishCompletion(receipt, operation: operation)
            finishPaymentAttempt(attempt, ownerID: ownerID, message: message)
        } else {
            feedback = "Completion status is unconfirmed. The saved request is available to check again."
        }
    }

    @MainActor private func publishCompletion(
        _ result: DealCompletionResult, operation: DealCompletionOperation
    ) -> String {
        displayedStage = result.current_stage
        onStageChange?(result.current_stage)
        if operation == .markComplete { return successMessage(.markComplete) }
        return result.payment_blocker == nil
            ? "Completion approved. The signed payment obligation was recorded."
            : "Completion approved. Cosign couldn’t track the signed payment schedule."
    }

    @MainActor private func finishPaymentAttempt(
        _ attempt: DealPaymentActionAttempt, ownerID: UUID, message: String
    ) {
        guard pendingAttempt == attempt,
              (try? CosignBackend.client.auth.currentSession?.user.id) == ownerID else { return }
        do {
            try DealPaymentActionAttemptStore.clear(attempt, userID: ownerID)
            pendingAttempt = nil
            attemptConfirmed = false
            recoveryBlocked = false
            feedback = message
        } catch {
            attemptConfirmed = true
            feedback = "The server confirmed this update, but its saved retry couldn’t be cleared. Confirm the saved update to clear it."
        }
    }

    @MainActor private func update(
        _ current: DealPaymentPreflight?, obligationID: UUID,
        funding: DealPaymentFundingStatus, submission: DealPaymentSubmissionStatus,
        version: Int, statusAt: String
    ) {
        guard let current else { return }
        details = DealPaymentPreflight(
            deal_id: dealID,
            contract_version: current.contract_version,
            amount_minor: current.amount_minor,
            currency_code: current.currency_code,
            obligation_id: obligationID,
            funding_status: funding,
            submission_status: submission,
            payment_version: version,
            status_at: statusAt,
            can_create_obligation: false,
            reason_code: "obligation_exists"
        )
    }

    @MainActor private func reconcilePendingAttempt(
        _ latest: DealPaymentPreflight, actorID: UUID, request: Int, contextGeneration: Int
    ) async throws {
        guard let attempt = pendingAttempt else { return }
        if let operation = attempt.action.completionOperation {
            do {
                let receipt = try await completionReceipt(for: attempt, operation: operation, ownerID: actorID)
                guard await refreshResultStillOwned(
                    by: actorID, request: request, dealID: attempt.dealID, contextGeneration: contextGeneration
                ), pendingAttempt == attempt else { return }
                if let receipt {
                    let message = publishCompletion(receipt, operation: operation)
                    finishPaymentAttempt(attempt, ownerID: actorID, message: message)
                }
            } catch {
                if case DealPaymentsServiceError.ownerChanged = error { throw error }
                let code = (error as? PostgrestError)?.code
                if code == "28000" || (operation == .markComplete && code == "42501") { throw error }
                guard await refreshResultStillOwned(
                    by: actorID, request: request, dealID: attempt.dealID, contextGeneration: contextGeneration
                ), pendingAttempt == attempt else { return }
                feedback = "Completion status couldn’t be checked. Your request is still saved."
            }
            return
        }
        if attempt.action == .createObligation {
            do {
                let receipt = try await obligationReceipt(for: attempt, ownerID: actorID)
                guard await refreshResultStillOwned(
                    by: actorID, request: request, dealID: attempt.dealID, contextGeneration: contextGeneration
                ), pendingAttempt == attempt else { return }
                if receipt != nil {
                    finishPaymentAttempt(attempt, ownerID: actorID, message: successMessage(.createObligation))
                }
            } catch {
                if case DealPaymentsServiceError.ownerChanged = error { throw error }
                if (error as? PostgrestError)?.code == "28000" { throw error }
                guard await refreshResultStillOwned(
                    by: actorID, request: request, dealID: attempt.dealID, contextGeneration: contextGeneration
                ), pendingAttempt == attempt else { return }
                feedback = "Obligation status couldn’t be checked. Your request is still saved."
            }
            return
        }

        let operationConfirmed: Bool
        switch attempt.action {
        case .reportTransfer: operationConfirmed = latest.submission_status == .brandReportedSent
        case .withdrawTransferReport: operationConfirmed = latest.submission_status == .brandReportedCancelled
        case .markComplete, .approveCompletion, .createObligation: return
        }
        if operationConfirmed {
            finishPaymentAttempt(attempt, ownerID: actorID, message: successMessage(attempt.action))
        } else {
            clearLegacyTransferAttempt(userID: actorID)
            feedback = "This saved transfer update can’t be retried. Cosign checkout isn’t available yet."
        }
    }

    @MainActor private func clearLegacyTransferAttempt(userID: UUID) {
        do {
            try DealPaymentActionAttemptStore.clear(userID: userID, dealID: dealID)
            recoveryBlocked = false
        } catch {
            recoveryBlocked = true
        }
        pendingAttempt = nil
        attemptConfirmed = false
    }

    private func successMessage(_ action: DealPaymentAction) -> String {
        switch action {
        case .markComplete: "Completion sent to the Brand for review."
        case .approveCompletion:
            activeStage == .approved
                ? "Completion approved. The signed payment schedule isn’t supported for tracking; no funds moved."
                : "Completion approved. The signed payment obligation is due; no funds moved."
        case .createObligation: "The signed contract obligation is recorded."
        case .reportTransfer: "Historical transfer report remains unverified."
        case .withdrawTransferReport: "Historical transfer report was withdrawn; no Cosign receipt is verified."
        }
    }

    private struct Confirmation {
        let title: String
        let actionTitle: String
        let message: String
        let action: DealPaymentAction
        let expectedVersion: Int
        let isDestructive: Bool
    }
}

enum DealPaymentAction: String, Codable {
    case markComplete
    case approveCompletion
    case createObligation
    case reportTransfer
    case withdrawTransferReport

    var completionOperation: DealCompletionOperation? {
        switch self {
        case .markComplete: .markComplete
        case .approveCompletion: .approveCompletion
        case .createObligation, .reportTransfer, .withdrawTransferReport: nil
        }
    }
}

struct DealPaymentActionAttempt: Codable, Equatable {
    let dealID: UUID
    let action: DealPaymentAction
    // The original attempt format also used this for legacy payment actions.
    let expectedVersion: Int
    let requestID: UUID
    // Older completion attempts stored a placeholder in expectedVersion.
    let completionContractVersion: Int?

    var isValid: Bool {
        expectedVersion > 0 && (completionContractVersion.map {
            action.completionOperation != nil && $0 == expectedVersion
        } ?? true)
    }
}

private enum DealPaymentActionAttemptStoreError: Error {
    case unavailable(OSStatus)
    case invalidSavedAttempt
}

@MainActor
enum DealPaymentActionAttemptStore {
    private static let service = "com.cosign.deal-payment-attempt"

    private static func query(userID: UUID, dealID: UUID) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String:
                "\(userID.uuidString.lowercased()):\(dealID.uuidString.lowercased())"
        ]
    }

    static func load(userID: UUID, dealID: UUID) throws -> DealPaymentActionAttempt? {
        var request = query(userID: userID, dealID: dealID)
        request[kSecReturnData as String] = true
        request[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(request as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else {
            throw DealPaymentActionAttemptStoreError.unavailable(status)
        }
        guard let data = result as? Data,
              let attempt = try? JSONDecoder().decode(DealPaymentActionAttempt.self, from: data),
              attempt.dealID == dealID, attempt.isValid else {
            throw DealPaymentActionAttemptStoreError.invalidSavedAttempt
        }
        return attempt
    }

    static func save(_ attempt: DealPaymentActionAttempt, userID: UUID) throws {
        guard attempt.isValid else {
            throw DealPaymentActionAttemptStoreError.invalidSavedAttempt
        }
        if let current = try load(userID: userID, dealID: attempt.dealID), current != attempt {
            throw DealPaymentActionAttemptStoreError.invalidSavedAttempt
        }
        let data = try JSONEncoder().encode(attempt)
        let base = query(userID: userID, dealID: attempt.dealID)
        let update = SecItemUpdate(base as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if update == errSecSuccess { return }
        guard update == errSecItemNotFound else {
            throw DealPaymentActionAttemptStoreError.unavailable(update)
        }
        var add = base
        add[kSecValueData as String] = data
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let status = SecItemAdd(add as CFDictionary, nil)
        guard status == errSecSuccess else {
            throw DealPaymentActionAttemptStoreError.unavailable(status)
        }
    }

    static func clear(userID: UUID, dealID: UUID) throws {
        let status = SecItemDelete(query(userID: userID, dealID: dealID) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw DealPaymentActionAttemptStoreError.unavailable(status)
        }
    }

    static func clear(_ attempt: DealPaymentActionAttempt, userID: UUID) throws {
        guard let saved = try load(userID: userID, dealID: attempt.dealID) else { return }
        guard saved == attempt else { throw DealPaymentActionAttemptStoreError.invalidSavedAttempt }
        try clear(userID: userID, dealID: attempt.dealID)
    }
}

/// Persists only the references needed to verify an interrupted Staging checkout.
@MainActor
private enum StripeTestCheckoutAttemptStore {
    private static func query(ownerID: UUID, dealID: UUID) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "com.cosign.staging-stripe-checkout-attempt",
            kSecAttrAccount as String: "\(ownerID.uuidString):\(dealID.uuidString)"
        ]
    }

    static func load(ownerID: UUID, dealID: UUID) throws -> StripeTestCheckoutAttempt? {
        var request = query(ownerID: ownerID, dealID: dealID)
        request[kSecReturnData as String] = true
        request[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(request as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else {
            throw DealPaymentActionAttemptStoreError.unavailable(status)
        }
        guard let data = item as? Data,
              let attempt = try? JSONDecoder().decode(StripeTestCheckoutAttempt.self, from: data),
              attempt.dealID == dealID, attempt.isValid else {
            throw DealPaymentActionAttemptStoreError.invalidSavedAttempt
        }
        return attempt
    }

    static func save(_ attempt: StripeTestCheckoutAttempt, ownerID: UUID) throws {
        guard attempt.isValid else { throw DealPaymentActionAttemptStoreError.invalidSavedAttempt }
        var item = query(ownerID: ownerID, dealID: attempt.dealID)
        item[kSecValueData as String] = try JSONEncoder().encode(attempt)
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let status = SecItemAdd(item as CFDictionary, nil)
        if status == errSecDuplicateItem,
           try load(ownerID: ownerID, dealID: attempt.dealID) == attempt { return }
        guard status == errSecSuccess else {
            throw DealPaymentActionAttemptStoreError.unavailable(status)
        }
    }

    static func clear(_ attempt: StripeTestCheckoutAttempt, ownerID: UUID) throws {
        guard let saved = try load(ownerID: ownerID, dealID: attempt.dealID) else { return }
        guard saved == attempt else { throw DealPaymentActionAttemptStoreError.invalidSavedAttempt }
        let status = SecItemDelete(query(ownerID: ownerID, dealID: attempt.dealID) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw DealPaymentActionAttemptStoreError.unavailable(status)
        }
    }
}
