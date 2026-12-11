import Supabase
import SwiftUI

enum DealCompletionDisputeFilingPolicy {
    static func buttonTitle(
        for status: DealCompletionDisputeStatus?,
        isStatusLoaded: Bool,
        hasPendingAttempt: Bool
    ) -> String? {
        guard isStatusLoaded, !hasPendingAttempt else { return nil }
        return switch status {
        case nil: "Raise a completion dispute"
        case .brandUpheld: "Request another review"
        case .open, .creatorResponded, .creatorUpheld: nil
        }
    }

    static func canFile(
        isBrand: Bool,
        isCreatorMarkedComplete: Bool,
        status: DealCompletionDisputeStatus?,
        hasApprovedDeliverables: Bool,
        hasPendingAttempt: Bool,
        isLoading: Bool,
        didFail: Bool,
        isBusy: Bool
    ) -> Bool {
        guard isBrand,
              isCreatorMarkedComplete,
              hasApprovedDeliverables,
              !hasPendingAttempt,
              !isLoading,
              !didFail,
              !isBusy else {
            return false
        }
        return status == nil || status == .brandUpheld
    }
}

struct DealCompletionWorkspaceView: View {
    let dealID: UUID
    let workspaceID: UUID?
    let expectedOwnerID: UUID
    var observedStage: CosignDealStage? = nil
    var onStageChange: ((CosignDealStage) -> Void)? = nil

    @Environment(\.scenePhase) private var scenePhase
    @State private var status: DealCompletionStatus?
    @State private var loadedScope: Scope?
    @State private var savedAttempt: DealPaymentActionAttempt?
    @State private var busy = false
    @State private var failed = false
    @State private var notice: String?
    @State private var approvalReview: Review?
    @State private var generation = 0

    private var scope: String {
        "\(expectedOwnerID.uuidString):\(dealID.uuidString):\(workspaceID?.uuidString ?? "creator")"
    }
    private struct Scope: Equatable {
        let session: EmailRecoverySessionPolicy.Identity
        let dealID: UUID
        let workspaceID: UUID?
    }
    private struct Review: Equatable {
        let scope: Scope
        let contractVersion: Int
    }

    private var activeScope: Scope? {
        guard let session = EmailAuthService.activeRecoveryIdentity,
              session.ownerID == expectedOwnerID, session.sessionID != nil else { return nil }
        return Scope(session: session, dealID: dealID, workspaceID: workspaceID)
    }
    private var operation: DealCompletionOperation { workspaceID == nil ? .markComplete : .approveCompletion }
    private var currentStatus: DealCompletionStatus? {
        guard let activeScope, loadedScope == activeScope,
              let status, status.matches(dealID: dealID, workspaceID: workspaceID) else { return nil }
        return status
    }
    private var currentReview: Review? {
        guard let activeScope, let currentStatus, currentStatus.can_submit,
              let contractVersion = currentStatus.contract_version else { return nil }
        return Review(scope: activeScope, contractVersion: contractVersion)
    }

    static func isRelevant(_ stage: CosignDealStage) -> Bool {
        switch stage {
        case .inProgress, .creatorMarkedComplete, .brandDispute, .approved,
             .paymentDue, .paymentInProgress, .completed: true
        case .acceptedOrOutreach, .contractPending, .signedPreStart, .readOnlyArchive: false
        }
    }

    var body: some View {
        if DealCompletionDisputeAvailability.participantReady {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("Deal completion")
                        .font(.headline)
                        .accessibilityAddTraits(.isHeader)
                    Spacer(minLength: 0)
                    if activeScope != nil {
                        Button {
                            Task { await refresh() }
                        } label: {
                            Image(systemName: "arrow.clockwise")
                                .frame(width: 44, height: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Refresh completion status")
                        .disabled(busy)
                    }
                }
                if let scope = activeScope {
                    if let currentStatus, loadedScope == scope {
                        Text(statusMessage(currentStatus))
                            .font(.footnote)
                            .fixedSize(horizontal: false, vertical: true)
                        if let savedAttempt {
                            let canRetry = currentStatus.can_submit
                                && savedAttempt.completionContractVersion == currentStatus.contract_version
                            Button(canRetry ? "Retry saved completion request" : "Check saved completion request") {
                                Task { await perform(savedAttempt, in: scope, allowSubmission: canRetry) }
                            }
                            .buttonStyle(.bordered)
                            .disabled(busy || failed)
                        } else if let review = currentReview {
                            Button(operation == .markComplete ? "Submit completion for review" : "Approve completion") {
                                if operation == .approveCompletion {
                                    approvalReview = review
                                } else {
                                    Task { await begin(review) }
                                }
                            }
                            .buttonStyle(.borderedProminent)
                            .disabled(busy || failed)
                            .accessibilityIdentifier("deal.completion.submit")
                        }
                        DealCompletionDisputePanel(
                            dealID: dealID,
                            role: workspaceID == nil ? .creator : .brand,
                            stage: currentStatus.deal_stage,
                            expectedOwnerID: expectedOwnerID,
                            onStageChange: { stage in
                                onStageChange?(stage)
                                Task { await refresh() }
                            }
                        )
                    }
                    if let notice, loadedScope == scope {
                        Text(notice).font(.footnote).accessibilityAddTraits(.updatesFrequently)
                    }
                    if failed {
                        Button("Reload completion status") { Task { await refresh() } }
                            .buttonStyle(.bordered)
                            .disabled(busy)
                    } else if busy {
                        ProgressView("Checking completion…")
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .task(id: scope) {
                clearPrivateState()
                await refresh()
            }
            .task { await watchOwner() }
            .onChange(of: observedStage) { _, stage in
                guard let stage, status?.deal_stage != stage else { return }
                approvalReview = nil
                Task { await refresh() }
            }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active {
                    Task { await refresh() }
                } else {
                    approvalReview = nil
                }
            }
            .confirmationDialog(
                "Approve completed work?",
                isPresented: Binding(
                    get: { approvalReview != nil && approvalReview == currentReview },
                    set: { if !$0 { approvalReview = nil } }
                ),
                titleVisibility: .visible,
                presenting: approvalReview
            ) { review in
                Button("Approve completion") { Task { await begin(review) } }
            } message: { review in
                Text("This approves completed work under agreement version \(review.contractVersion). Supported payment terms create a payment-due record.")
            }
        }
    }

    private func statusMessage(_ status: DealCompletionStatus) -> String {
        switch status.deal_stage {
        case .brandDispute: return "Completion is under review."
        case .approved: return "Completion approved."
        case .paymentDue: return "Completion approved. Payment is due."
        case .paymentInProgress: return "Completion approved. Payment is processing."
        case .completed: return "Deal completed."
        case .creatorMarkedComplete where operation == .markComplete: return "Submitted to the Brand for review."
        default:
            if status.contract_version == nil { return "A signed agreement is required for completion." }
            if !status.deliverables_approved { return "Every deliverable must be approved before completion." }
            if status.can_submit {
                return operation == .markComplete
                    ? "Work is ready to submit for review." : "Work is ready for your decision."
            }
            return "Completion isn’t available at this stage."
        }
    }

    @MainActor private func refresh() async {
        guard let scope = activeScope, !busy, scenePhase != .background else { return }
        if loadedScope != scope {
            clearPrivateState()
            loadedScope = scope
        }
        if failed { notice = nil }
        generation += 1
        let request = generation
        busy = true
        defer { if generation == request { busy = false } }
        do {
            let next = try await DealPaymentsService.completionStatus(
                dealID: scope.dealID, workspaceID: scope.workspaceID,
                expectedOwnerID: scope.session.ownerID, expectedSession: scope.session
            )
            guard accepts(request, in: scope) else { return }
            status = next
            if approvalReview != currentReview { approvalReview = nil }
            let saved = try DealPaymentActionAttemptStore.load(userID: scope.session.ownerID, dealID: scope.dealID)
            guard saved == nil || saved?.action.completionOperation == next.operation else {
                savedAttempt = nil
                failed = true
                notice = "An earlier request needs confirmation before a new completion request can be sent."
                return
            }
            savedAttempt = saved
            failed = false
            if let saved {
                await recoverSavedReceipt(saved, in: scope, request: request)
            }
        } catch {
            guard accepts(request, in: scope) else { return }
            status = nil
            savedAttempt = nil
            failed = true
            notice = "Completion status couldn’t load. Try again."
        }
    }

    @MainActor private func recoverSavedReceipt(
        _ attempt: DealPaymentActionAttempt, in scope: Scope, request: Int
    ) async {
        do {
            let result = try await completionReceipt(for: attempt, in: scope)
            guard accepts(request, in: scope), savedAttempt == attempt, let result else { return }
            await finishCompletion(result, attempt: attempt, in: scope)
        } catch {
            guard accepts(request, in: scope), savedAttempt == attempt else { return }
            showReceiptFailure(error)
        }
    }

    @MainActor private func begin(_ review: Review) async {
        guard !busy, !failed, savedAttempt == nil, currentReview == review else { return }
        let scope = review.scope
        let attempt = DealPaymentActionAttempt(
            dealID: scope.dealID, action: operation == .markComplete ? .markComplete : .approveCompletion,
            expectedVersion: review.contractVersion, requestID: UUID(), completionContractVersion: review.contractVersion
        )
        do {
            try DealPaymentActionAttemptStore.save(attempt, userID: scope.session.ownerID)
            savedAttempt = attempt
            await perform(attempt, in: scope, allowSubmission: true)
        } catch {
            notice = "The request couldn’t be saved securely. Try again."
        }
    }

    @MainActor private func perform(
        _ attempt: DealPaymentActionAttempt, in scope: Scope, allowSubmission: Bool
    ) async {
        guard loadedScope == scope, activeScope == scope, !busy, !failed, savedAttempt == attempt,
              attempt.dealID == scope.dealID, attempt.action.completionOperation == operation else { return }
        generation += 1
        let request = generation
        busy = true
        defer { if generation == request { busy = false } }
        do {
            var result = try await completionReceipt(for: attempt, in: scope)
            guard accepts(request, in: scope), savedAttempt == attempt else { return }
            if result == nil, let version = attempt.completionContractVersion {
                let checked = try await DealPaymentsService.completionStatus(
                    dealID: scope.dealID, workspaceID: scope.workspaceID,
                    expectedOwnerID: scope.session.ownerID, expectedSession: scope.session
                )
                guard accepts(request, in: scope), savedAttempt == attempt else { return }
                status = checked
                if let currentVersion = checked.contract_version, currentVersion > version {
                    // The original request may have committed before the newer version became current.
                    result = try await completionReceipt(for: attempt, in: scope)
                    guard accepts(request, in: scope), savedAttempt == attempt else { return }
                    if result == nil {
                        try DealPaymentActionAttemptStore.clear(attempt, userID: scope.session.ownerID)
                        savedAttempt = nil
                        notice = "The saved request was for an older agreement. Review the current agreement before continuing."
                        return
                    }
                } else if allowSubmission, checked.can_submit, checked.contract_version == version {
                    result = try await DealPaymentsService.submitCompletion(
                        dealID: scope.dealID, operation: operation, expectedContractVersion: version,
                        requestID: attempt.requestID, expectedOwnerID: scope.session.ownerID,
                        expectedSession: scope.session
                    )
                }
            }
            guard accepts(request, in: scope), savedAttempt == attempt else { return }
            guard let result else {
                notice = "No receipt was found. The saved request is still available to check."
                return
            }
            await finishCompletion(result, attempt: attempt, in: scope)
        } catch {
            guard accepts(request, in: scope), savedAttempt == attempt else { return }
            showReceiptFailure(error)
        }
    }

    private func completionReceipt(
        for attempt: DealPaymentActionAttempt, in scope: Scope
    ) async throws -> DealCompletionResult? {
        try await DealPaymentsService.completionReceipt(
            dealID: scope.dealID, operation: operation, expectedContractVersion: attempt.completionContractVersion,
            requestID: attempt.requestID, expectedOwnerID: scope.session.ownerID, expectedSession: scope.session
        )
    }

    @MainActor private func finishCompletion(
        _ result: DealCompletionResult, attempt: DealPaymentActionAttempt, in scope: Scope
    ) async {
        // A matching receipt reports what the saved request did and the stage that is current now.
        do {
            try DealPaymentActionAttemptStore.clear(attempt, userID: scope.session.ownerID)
            savedAttempt = nil
            notice = switch operation {
            case .markComplete: "Completion submitted."
            case .approveCompletion: "Completion approved."
            }
        } catch {
            notice = "Completion was recorded. Check again to clear the saved request on this device."
        }
        let needsReload = status?.deal_stage != result.current_stage
        if needsReload { status = nil }
        onStageChange?(result.current_stage)
        if needsReload, savedAttempt == nil {
            busy = false
            await refresh()
        }
    }

    @MainActor private func showReceiptFailure(_ error: any Error) {
        notice = "The request couldn’t be confirmed. Check the saved request before trying again."
        if DealPaymentAuthContextPolicy.isAccessDenial((error as? PostgrestError)?.code) {
            status = nil
            failed = true
        }
    }

    @MainActor private func accepts(_ request: Int, in scope: Scope) -> Bool {
        !Task.isCancelled && generation == request && activeScope == scope && loadedScope == scope
    }

    @MainActor private func clearPrivateState() {
        generation += 1
        status = nil
        loadedScope = nil
        savedAttempt = nil
        approvalReview = nil
        notice = nil
        busy = false
        failed = false
    }

    @MainActor private func watchOwner() async {
        guard let client = try? CosignBackend.client else { return }
        var observed = activeScope
        for await _ in client.auth.authStateChanges {
            guard !Task.isCancelled else { return }
            let next = activeScope
            guard next != observed || (loadedScope != nil && loadedScope != next) else { continue }
            observed = next
            clearPrivateState()
            if next != nil { await refresh() }
        }
    }

}

struct DealCompletionDisputePanel: View {
    let dealID: UUID
    let role: DealDeliverableActorRole
    let stage: CosignDealStage?
    let expectedOwnerID: UUID
    var notificationID: UUID? = nil
    var onStageChange: ((CosignDealStage) -> Void)? = nil

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.scenePhase) private var scenePhase
    @State private var dispute: DealCompletionDispute?
    @State private var deliverables: [DealDeliverableTitle] = []
    @State private var pendingAttempt: SavedDealCompletionDisputeAttempt?
    @State private var receiptLookup: DealCompletionDisputeReceiptLookup?
    @State private var verifiedSession: EmailRecoverySessionPolicy.Identity?
    @State private var isLoading = true
    @State private var operationID: UUID?
    @State private var didFail = false
    @State private var note: String?
    @State private var filingSheetPresented = false
    @State private var confirmationMessage: String?
    @State private var requestGeneration = 0
    @State private var loadedContextKey: String?
    @State private var answer = ""

    private var dark: Bool { colorScheme == .dark }
    private var ink: Color { dark ? CosignTheme.darkInk : CosignTheme.ink }
    private var muted: Color { dark ? CosignTheme.darkMuted : CosignTheme.muted }
    private var surface: Color { dark ? CosignTheme.darkSurface : CosignTheme.softSurface }
    private var accent: Color { CosignTheme.selectionAccent(isDark: dark) }
    private var border: Color { CosignTheme.controlBorder(isDark: dark) }
    private var isBusy: Bool { operationID != nil }
    private var isRelevant: Bool {
        notificationID != nil || stage == .readOnlyArchive || stage.map(DealCompletionWorkspaceView.isRelevant) == true
    }
    private var showsPanel: Bool {
        notificationID != nil || stage == .creatorMarkedComplete || stage == .brandDispute
            || pendingAttempt != nil || dispute != nil || note != nil
    }
    private var isFilingStage: Bool {
        notificationID == nil && role == .brand && stage == .creatorMarkedComplete
    }
    private var contextKey: String {
        "\(expectedOwnerID.uuidString)-\(dealID.uuidString)-\(role.rawValue)-\(notificationID?.uuidString ?? stage?.rawValue ?? "unavailable")"
    }
    private var currentSession: EmailRecoverySessionPolicy.Identity? {
        guard let identity = EmailAuthService.activeRecoveryIdentity,
              identity.ownerID == expectedOwnerID, identity.sessionID != nil else { return nil }
        return identity
    }
    private var filingButtonTitle: String? {
        DealCompletionDisputeFilingPolicy.buttonTitle(
            for: dispute?.status,
            isStatusLoaded: !isLoading && !didFail,
            hasPendingAttempt: pendingAttempt != nil
        )
    }
    private var caseAllowsResponse: Bool {
        role == .creator && dispute?.status == .open && dispute?.creator_can_respond == true &&
            (notificationID != nil || stage == .brandDispute)
    }
    private var canRespond: Bool {
        caseAllowsResponse && !isLoading && !didFail && !isBusy && pendingAttempt == nil
    }
    private var canFile: Bool {
        DealCompletionDisputeFilingPolicy.canFile(
            isBrand: role == .brand,
            isCreatorMarkedComplete: isFilingStage,
            status: dispute?.status,
            hasApprovedDeliverables: !deliverables.isEmpty,
            hasPendingAttempt: pendingAttempt != nil,
            isLoading: isLoading,
            didFail: didFail,
            isBusy: isBusy
        )
    }

    var body: some View {
        if DealCompletionDisputeAvailability.participantReady && isRelevant {
            VStack(alignment: .leading, spacing: 0) {
                if let currentSession, currentSession == verifiedSession, showsPanel { reviewCard }
            }
            .task(id: contextKey) { await load() }
            .task { await watchAuthChanges() }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active { Task { await load() } }
                else if phase == .background { clearPrivateState() }
            }
            .sheet(isPresented: $filingSheetPresented) {
                DealCompletionDisputeFilingSheet(deliverables: deliverables, isBusy: isBusy) { itemID, version, reason, statement in
                    filingSheetPresented = false
                    let attempt = DealCompletionDisputeFileAttempt(
                        dealID: dealID,
                        expectedStage: CosignDealStage.creatorMarkedComplete.rawValue,
                        deliverableID: itemID,
                        expectedDeliverableVersion: version,
                        reason: reason,
                        statement: statement,
                        requestID: UUID()
                    )
                    Task { await start(.file(attempt)) }
                }
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
                .presentationCornerRadius(24)
            }
            .confirmationDialog(
                "Send this response to Cosign?",
                isPresented: Binding(
                    get: { confirmationMessage != nil },
                    set: { if !$0 { confirmationMessage = nil } }
                ),
                titleVisibility: .visible
            ) {
                Button("Send response") {
                    let text = answer.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard canRespond, let dispute else { return }
                    confirmationMessage = nil
                    let attempt = DealCompletionDisputeResponseAttempt(
                        dealID: dealID,
                        disputeID: dispute.dispute_id,
                        expectedVersion: dispute.version,
                        response: text,
                        requestID: UUID()
                    )
                    Task { await start(.respond(attempt)) }
                }
                Button("Not now", role: .cancel) { confirmationMessage = nil }
            } message: {
                Text(confirmationMessage ?? "")
            }
        }
    }

    private var reviewCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 9) {
                Image(systemName: "scale.3d")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(accent)
                    .accessibilityHidden(true)
                Text("Completion review")
                    .font(.headline.weight(.semibold))
                    .foregroundStyle(ink)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 4)
                if isLoading {
                    ProgressView().controlSize(.small)
                } else {
                    Button {
                        Task { await load() }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(accent)
                            .frame(width: 40, height: 40)
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .disabled(isBusy)
                    .accessibilityLabel("Refresh completion review")
                }
            }

            if isLoading && dispute == nil {
                Label("Checking review status…", systemImage: "hourglass")
                    .font(.footnote)
                    .foregroundStyle(muted)
            } else if didFail && dispute == nil {
                VStack(alignment: .leading, spacing: 7) {
                    Text("Couldn’t load this completion review.")
                        .font(.footnote)
                        .foregroundStyle(muted)
                        .fixedSize(horizontal: false, vertical: true)
                    Button("Try again") { Task { await load() } }
                        .font(.footnote.weight(.semibold))
                        .disabled(isLoading || isBusy)
                }
            } else if let dispute {
                disputeSummary(dispute)
                if role == .creator && dispute.status == .open {
                    if caseAllowsResponse {
                        creatorResponseForm(dispute)
                    } else {
                        Text("The 7-day response window is closed. Cosign will continue reviewing the case. Payment remains paused.")
                            .font(.footnote)
                            .foregroundStyle(muted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                if role == .brand && dispute.status == .open {
                    Text(brandWaitingMessage(for: dispute))
                        .font(.footnote)
                        .foregroundStyle(muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if isFilingStage && dispute.status == .brandUpheld {
                    Text("A revised submission is ready. You can request another review if a specific deliverable still does not meet the agreed scope.")
                        .font(.footnote)
                        .foregroundStyle(muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } else if notificationID != nil {
                Text("This completion review is unavailable to your account.")
                    .font(.footnote)
                    .foregroundStyle(muted)
                    .fixedSize(horizontal: false, vertical: true)
            } else if isFilingStage {
                Text("If the work does not match the agreed scope, request a Cosign review. This pauses completion approval while the case is handled.")
                    .font(.footnote)
                    .foregroundStyle(muted)
                    .fixedSize(horizontal: false, vertical: true)
                if !isLoading && !didFail && deliverables.isEmpty {
                    Text("There are no approved deliverables available to review yet.")
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            if isFilingStage, let filingButtonTitle {
                Button {
                    filingSheetPresented = true
                } label: {
                    Label(
                        isBusy ? "Sending request…" : filingButtonTitle,
                        systemImage: "exclamationmark.bubble"
                    )
                    .frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.bordered)
                .tint(accent)
                .disabled(!canFile || isBusy)
                .accessibilityIdentifier("deal.completion-dispute.file")
            }

            if let pendingAttempt {
                VStack(alignment: .leading, spacing: 6) {
                    Text("The last request needs confirmation.")
                        .font(.caption)
                        .foregroundStyle(muted)
                    Button(canRetrySubmission(pendingAttempt) ? "Retry saved request" : "Check saved request") {
                        Task { await perform(pendingAttempt) }
                    }
                    .font(.caption.weight(.semibold))
                    .disabled(isBusy || isLoading)
                    .accessibilityIdentifier("deal.completion-dispute.retry")
                    if receiptLookup == .absent && !canRetrySubmission(pendingAttempt) {
                        Button("Discard saved request", role: .destructive) { discardUnsubmitted(pendingAttempt) }
                            .font(.caption.weight(.semibold))
                            .disabled(isBusy || isLoading)
                    }
                }
            }
            if let note {
                Text(note)
                    .font(.footnote)
                    .foregroundStyle(muted)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("deal.completion-dispute.feedback")
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(border, lineWidth: 1))
    }

    private func disputeSummary(_ dispute: DealCompletionDispute) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(title(for: dispute))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(ink)
                Spacer(minLength: 4)
                Text(dispute.reason_code.title)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(accent)
                    .multilineTextAlignment(.trailing)
            }
            Text("Deliverable · \(dispute.deliverable_title)")
                .font(.caption.weight(.medium))
                .foregroundStyle(muted)
            Text(dispute.brand_statement)
                .font(.footnote)
                .foregroundStyle(ink)
                .fixedSize(horizontal: false, vertical: true)
            if let creatorResponse = dispute.creator_response {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Creator response")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(muted)
                    Text(creatorResponse)
                        .font(.footnote)
                        .foregroundStyle(ink)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            if let summary = dispute.resolution_summary {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Cosign’s decision")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(muted)
                    Text(summary)
                        .font(.footnote)
                        .foregroundStyle(ink)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            if !dispute.status.isResolved {
                Text("Payment remains paused while Cosign reviews this case.")
                    .font(.caption)
                    .foregroundStyle(muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func title(for dispute: DealCompletionDispute) -> String {
        if dispute.status == .open {
            if role == .creator {
                return dispute.creator_can_respond ? "Your response is needed" : "Response window closed"
            }
            return dispute.creator_can_respond ? "Awaiting Creator response" : "Ready for Cosign review"
        }
        return dispute.status.title
    }

    private func brandWaitingMessage(for dispute: DealCompletionDispute) -> String {
        if dispute.creator_can_respond {
            if let deadline = dispute.creatorResponseDeadline {
                return "The Creator can respond until \(deadline.formatted(date: .abbreviated, time: .shortened)) in your local time. Payment remains paused."
            }
            return "Waiting for the Creator’s response. Payment remains paused."
        }
        return "The 7-day response window is closed. Cosign can review the case now. Payment remains paused."
    }

    private func creatorResponseForm(_ dispute: DealCompletionDispute) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Add your response")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(ink)
            Text("Explain how the submitted work meets the agreed scope. Cosign will consider both sides before deciding.")
                .font(.caption)
                .foregroundStyle(muted)
                .fixedSize(horizontal: false, vertical: true)
            if let deadline = dispute.creatorResponseDeadline {
                Text("Respond by \(deadline.formatted(date: .abbreviated, time: .shortened)) in your local time.")
                    .font(.caption)
                    .foregroundStyle(muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            TextEditor(text: $answer)
                .frame(minHeight: 100, maxHeight: 180)
                .scrollContentBackground(.hidden)
                .padding(8)
                .background(dark ? CosignTheme.darkCanvas : .white, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(border, lineWidth: 1))
                .accessibilityLabel("Your response")
                .accessibilityIdentifier("deal.completion-dispute.response")
            HStack {
                Text("\(answer.unicodeScalars.count)/4000")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(muted)
                Spacer()
                Button(isBusy ? "Sending…" : "Send response") {
                    let cleaned = answer.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard (20...4_000).contains(cleaned.unicodeScalars.count) else {
                        note = "Please write at least 20 characters so Cosign can review your response."
                        return
                    }
                    confirmationMessage = "Your response will be shared with the Brand and Cosign’s review team."
                }
                .buttonStyle(.borderedProminent)
                .tint(accent)
                .disabled(!canRespond || answer.trimmingCharacters(in: .whitespacesAndNewlines).unicodeScalars.count < 20)
                .accessibilityIdentifier("deal.completion-dispute.send-response")
            }
        }
        .padding(.top, 4)
    }

    @MainActor
    private func load(preservingFeedback: Bool = false) async {
        guard DealCompletionDisputeAvailability.participantReady, isRelevant,
              scenePhase != .background else { return }
        guard let session = currentSession, let backendURL = CosignBackend.authBackendURL else {
            clearPrivateState()
            isLoading = false
            didFail = true
            return
        }
        if loadedContextKey != contextKey || verifiedSession != session {
            clearPrivateState()
            loadedContextKey = contextKey
            verifiedSession = session
        }
        requestGeneration += 1
        let request = requestGeneration
        isLoading = true
        didFail = false
        if !preservingFeedback { note = nil }
        defer { if request == requestGeneration { isLoading = false } }
        do {
            let loaded = try await DealCompletionDisputesService.load(
                dealID: dealID, notificationID: notificationID, expectedSession: session
            )
            let titles: [DealDeliverableTitle]
            if isFilingStage {
                titles = try await DealDeliverablesService.listTitles(dealID: dealID, expectedUserID: session.ownerID)
                    .filter {
                        !$0.title.isEmpty && $0.title.unicodeScalars.count <= 120 &&
                            $0.current_version > 0 && $0.state == .approved
                    }
            } else {
                titles = []
            }
            guard mutationResponseIsCurrent(generation: request, dealID: dealID, session: session) else { return }
            if dispute?.id != loaded?.id {
                answer = ""
                confirmationMessage = nil
            }
            dispute = loaded
            deliverables = titles
            receiptLookup = nil
            let saved = try DealCompletionDisputeAttemptStore.load(
                userID: session.ownerID, dealID: dealID, backendURL: backendURL
            )
            pendingAttempt = saved.flatMap { mayReadSaved($0.attempt) ? $0 : nil }
            guard let pendingAttempt else { return }
            let lookup = try await DealCompletionDisputesService.receipt(for: pendingAttempt.attempt, expectedSession: session)
            guard mutationResponseIsCurrent(generation: request, dealID: dealID, session: session) else { return }
            _ = try applyReceipt(lookup, to: pendingAttempt, session: session)
        } catch {
            guard mutationResponseIsCurrent(generation: request, dealID: dealID, session: session) else { return }
            let failure = DealCompletionDisputesService.participantError(error)
            if failure == .unavailable || failure == .ownerChanged {
                dispute = nil
                deliverables = []
                pendingAttempt = nil
                receiptLookup = nil
                answer = ""
                confirmationMessage = nil
                filingSheetPresented = false
            }
            didFail = true
            if !preservingFeedback || note == nil {
                note = pendingAttempt == nil ? failure.userMessage : "Cosign couldn’t check the saved request. Refresh to try again."
            }
        }
    }

    @MainActor
    private func start(_ attempt: DealCompletionDisputeAttempt) async {
        guard let session = verifiedSession, currentSession == session,
              let backendURL = CosignBackend.authBackendURL, attempt.isValid else { return }
        switch attempt {
        case .file:
            guard canFile else { return }
        case .respond(let response):
            guard canRespond, response.disputeID == dispute?.id else { return }
        }
        do {
            try DealCompletionDisputeAttemptStore.save(attempt, userID: session.ownerID, backendURL: backendURL)
        } catch {
            note = "This action couldn’t be saved securely for a safe retry. Nothing was sent."
            return
        }
        let saved = SavedDealCompletionDisputeAttempt(attempt: attempt, backendURL: backendURL)
        pendingAttempt = saved
        receiptLookup = nil
        await perform(saved, checkingReceipt: false)
    }

    @MainActor
    private func perform(_ saved: SavedDealCompletionDisputeAttempt, checkingReceipt: Bool = true) async {
        let attempt = saved.attempt
        guard let session = verifiedSession, currentSession == session, attempt.dealID == dealID,
              !isBusy, !isLoading, pendingAttempt == saved, mayReadSaved(attempt) else {
            note = DealCompletionDisputeError.ownerChanged.userMessage
            return
        }
        let operationGeneration = requestGeneration
        let operation = UUID()
        operationID = operation
        note = nil
        defer { if operationID == operation { operationID = nil } }
        var sentMutation = false
        do {
            if checkingReceipt {
                let lookup = try await DealCompletionDisputesService.receipt(for: attempt, expectedSession: session)
                guard mutationResponseIsCurrent(generation: operationGeneration, dealID: attempt.dealID, session: session) else { return }
                if try applyReceipt(lookup, to: saved, session: session) {
                    await load(preservingFeedback: true)
                    return
                }
            }
            guard canRetrySubmission(saved) else {
                note = receiptLookup == .unsupported
                    ? "This server can’t check the saved request here."
                    : "There’s no confirmed receipt. This review no longer accepts that saved submission."
                return
            }

            sentMutation = true
            let updatedStage: CosignDealStage?
            switch attempt {
            case .file(let fileAttempt):
                let result = try await DealCompletionDisputesService.file(fileAttempt, expectedSession: session)
                updatedStage = CosignDealStage(rawValue: result.deal_stage)
            case .respond(let responseAttempt):
                _ = try await DealCompletionDisputesService.respond(responseAttempt, expectedSession: session)
                updatedStage = nil
            }
            guard mutationResponseIsCurrent(generation: operationGeneration, dealID: attempt.dealID, session: session) else { return }
            try confirmSaved(saved, session: session)
            if let updatedStage { onStageChange?(updatedStage) }
            await load(preservingFeedback: true)
        } catch {
            guard mutationResponseIsCurrent(generation: operationGeneration, dealID: attempt.dealID, session: session) else { return }
            let failure = DealCompletionDisputesService.participantError(error)
            note = failure.userMessage
            if sentMutation, failure.canDiscardStaffResolutionAttempt,
               (try? DealCompletionDisputeAttemptStore.clear(saved, userID: session.ownerID)) != nil {
                pendingAttempt = nil
                receiptLookup = nil
                await load(preservingFeedback: true)
            }
        }
    }

    @MainActor
    private func applyReceipt(
        _ lookup: DealCompletionDisputeReceiptLookup, to saved: SavedDealCompletionDisputeAttempt,
        session: EmailRecoverySessionPolicy.Identity
    ) throws -> Bool {
        if case .committed = lookup {
            try confirmSaved(saved, session: session)
            return true
        }
        receiptLookup = lookup
        return false
    }

    @MainActor
    private func confirmSaved(_ saved: SavedDealCompletionDisputeAttempt, session: EmailRecoverySessionPolicy.Identity) throws {
        guard pendingAttempt == saved else { throw DealCompletionDisputeError.conflict }
        try DealCompletionDisputeAttemptStore.clear(saved, userID: session.ownerID)
        pendingAttempt = nil
        receiptLookup = nil
        if case .respond = saved.attempt { answer = "" }
        note = saved.attempt.operation == "file" ? "Cosign received your review request." : "Cosign received your response."
    }

    @MainActor
    private func discardUnsubmitted(_ saved: SavedDealCompletionDisputeAttempt) {
        guard let session = verifiedSession, currentSession == session,
              pendingAttempt == saved, receiptLookup == .absent, !canRetrySubmission(saved), !isBusy, !isLoading else { return }
        do {
            try DealCompletionDisputeAttemptStore.clear(saved, userID: session.ownerID)
            pendingAttempt = nil
            receiptLookup = nil
            note = "Saved copy removed from this device."
        } catch {
            note = "The saved copy couldn’t be removed. Refresh to try again."
        }
    }

    private func mayReadSaved(_ attempt: DealCompletionDisputeAttempt) -> Bool {
        switch attempt {
        case .file:
            return role == .brand && notificationID == nil
        case .respond(let response):
            return role == .creator && (notificationID == nil || response.disputeID == dispute?.id)
        }
    }

    private func canRetrySubmission(_ saved: SavedDealCompletionDisputeAttempt) -> Bool {
        guard let backendURL = saved.backendURL, backendURL == CosignBackend.authBackendURL,
              !didFail, mayReadSaved(saved.attempt) else { return false }
        switch saved.attempt {
        case .file(let attempt):
            return isFilingStage && (dispute == nil || dispute?.status == .brandUpheld)
                && deliverables.contains { $0.deliverable_id == attempt.deliverableID && $0.current_version == attempt.expectedDeliverableVersion }
        case .respond(let attempt):
            return caseAllowsResponse && dispute?.id == attempt.disputeID && dispute?.version == attempt.expectedVersion
        }
    }

    private func mutationResponseIsCurrent(
        generation: Int,
        dealID: UUID,
        session: EmailRecoverySessionPolicy.Identity
    ) -> Bool {
        guard !Task.isCancelled, verifiedSession == session, currentSession == session,
              loadedContextKey == contextKey, scenePhase != .background else { return false }
        return DealCompletionDisputeMutationContextPolicy.responseBelongsToCurrentContext(
            operationGeneration: generation,
            currentGeneration: requestGeneration,
            operationDealID: dealID,
            currentDealID: self.dealID,
            operationUserID: session.ownerID,
            currentUserID: verifiedSession?.ownerID,
            currentSessionUserID: currentSession?.ownerID
        )
    }

    @MainActor
    private func watchAuthChanges() async {
        guard let client = try? CosignBackend.client else { return }
        for await (event, _) in client.auth.authStateChanges {
            guard !Task.isCancelled else { return }
            guard event != .initialSession, currentSession != verifiedSession else { continue }
            clearPrivateState()
            await load()
        }
    }

    @MainActor
    private func clearPrivateState() {
        requestGeneration += 1
        verifiedSession = nil
        operationID = nil
        dispute = nil
        deliverables = []
        pendingAttempt = nil
        receiptLookup = nil
        answer = ""
        confirmationMessage = nil
        filingSheetPresented = false
        note = nil
        didFail = false
        isLoading = true
    }
}

private struct DealCompletionDisputeFilingSheet: View {
    let deliverables: [DealDeliverableTitle]
    let isBusy: Bool
    let submit: (UUID, Int, DealCompletionDisputeReason, String) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @State private var selectedDeliverableID: UUID?
    @State private var reason: DealCompletionDisputeReason = .scopeMismatch
    @State private var statement = ""
    @State private var confirmSubmission = false

    private var dark: Bool { colorScheme == .dark }
    private var ink: Color { dark ? CosignTheme.darkInk : CosignTheme.ink }
    private var muted: Color { dark ? CosignTheme.darkMuted : CosignTheme.muted }
    private var accent: Color { CosignTheme.selectionAccent(isDark: dark) }
    private var border: Color { CosignTheme.controlBorder(isDark: dark) }
    private var cleanedStatement: String { statement.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Request a completion review")
                            .font(.title2.weight(.bold))
                            .foregroundStyle(ink)
                            .accessibilityAddTraits(.isHeader)
                        Text("Choose the affected deliverable and explain the specific concern. Your statement will be shared with the Creator and Cosign.")
                            .font(.subheadline)
                            .foregroundStyle(muted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    VStack(alignment: .leading, spacing: 7) {
                        Text("DELIVERABLE")
                            .font(.caption.weight(.bold))
                            .tracking(0.8)
                            .foregroundStyle(muted)
                        Picker("Deliverable", selection: $selectedDeliverableID) {
                            Text("Choose a deliverable").tag(UUID?.none)
                            ForEach(deliverables) { item in
                                Text(item.title).tag(Optional(item.deliverable_id))
                            }
                        }
                        .pickerStyle(.menu)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 12)
                        .frame(minHeight: 48)
                        .background(dark ? CosignTheme.darkSurface : CosignTheme.softSurface,
                                    in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(border, lineWidth: 1))
                    }
                    VStack(alignment: .leading, spacing: 7) {
                        Text("REASON")
                            .font(.caption.weight(.bold))
                            .tracking(0.8)
                            .foregroundStyle(muted)
                        Picker("Reason", selection: $reason) {
                            ForEach(DealCompletionDisputeReason.allCases) { value in
                                Text(value.title).tag(value)
                            }
                        }
                        .pickerStyle(.menu)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 12)
                        .frame(minHeight: 48)
                        .background(dark ? CosignTheme.darkSurface : CosignTheme.softSurface,
                                    in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(border, lineWidth: 1))
                    }
                    VStack(alignment: .leading, spacing: 7) {
                        HStack {
                            Text("WHAT NEEDS REVIEW")
                                .font(.caption.weight(.bold))
                                .tracking(0.8)
                                .foregroundStyle(muted)
                            Spacer()
                            Text("\(statement.unicodeScalars.count)/4000")
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(muted)
                        }
                        TextEditor(text: $statement)
                            .frame(minHeight: 150, maxHeight: 240)
                            .scrollContentBackground(.hidden)
                            .padding(10)
                            .background(dark ? CosignTheme.darkSurface : CosignTheme.softSurface,
                                        in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(border, lineWidth: 1))
                            .accessibilityIdentifier("deal.completion-dispute.statement")
                    }
                    Label("Completion approval and any payment stay paused while the case is reviewed. No funds move when you submit this request.", systemImage: "pause.circle")
                        .font(.footnote)
                        .foregroundStyle(muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(20)
                .padding(.bottom, 20)
            }
            .background((dark ? CosignTheme.darkCanvas : CosignTheme.canvas).ignoresSafeArea())
            .navigationTitle("Completion review")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Cancel") { dismiss() }.foregroundStyle(accent)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Continue") { confirmSubmission = true }
                        .fontWeight(.semibold)
                        .foregroundStyle(accent)
                        .disabled(selectedDeliverableID == nil || !(20...4_000).contains(cleanedStatement.unicodeScalars.count) || isBusy)
                }
            }
            .confirmationDialog("Send this dispute request?", isPresented: $confirmSubmission, titleVisibility: .visible) {
                Button("Send to Cosign") {
                    guard let selectedDeliverableID,
                          let version = deliverables.first(where: { $0.deliverable_id == selectedDeliverableID })?.current_version else { return }
                    submit(selectedDeliverableID, version, reason, cleanedStatement)
                }
                Button("Review details", role: .cancel) {}
            } message: {
                Text("Your statement will be shared with the Creator and Cosign’s review team. The completion review will pause.")
            }
        }
        .preferredColorScheme(dark ? .dark : .light)
    }
}
