import SwiftUI

enum StaffCompletionDisputeResolutionPolicy {
    static let creatorResponseWindow: TimeInterval = 7 * 24 * 60 * 60

    static func canResolve(status: String, filedAt timestamp: String, now: Date = .now) -> Bool {
        guard let filedAt = parseTimestamp(timestamp) else { return false }
        if status == "creator_responded" { return true }
        return status == "open" &&
            now >= filedAt.addingTimeInterval(creatorResponseWindow)
    }

    static func responseWindowClosed(filedAt timestamp: String, now: Date = .now) -> Bool {
        guard let filedAt = parseTimestamp(timestamp) else { return false }
        return now >= filedAt.addingTimeInterval(creatorResponseWindow)
    }

    private static func parseTimestamp(_ value: String) -> Date? {
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return fractional.date(from: value) ?? ISO8601DateFormatter().date(from: value)
    }
}

struct StaffDealCompletionDisputesView: View {
    let appearance: CosignAppearance

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.scenePhase) private var scenePhase
    @State private var filter: StaffDealCompletionDisputeFilter = .open
    @State private var cases: [StaffDealCompletionDispute] = []
    @State private var cursor: DealCompletionDisputeCursor?
    @State private var hasMore = false
    @State private var isLoading = true
    @State private var isLoadingMore = false
    @State private var isBusy = false
    @State private var actorID: UUID?
    @State private var authSessionSnapshot: StaffSensitiveSessionSnapshot?
    @State private var errorMessage: String?
    @State private var notice: String?
    @State private var attempts: [UUID: StaffDealCompletionDisputeResolutionAttempt] = [:]
    @State private var attemptRestoreFailures: Set<UUID> = []
    @State private var pendingRestoreFailed = false
    @State private var selectedCase: ResolutionSelection?
    @State private var requestGeneration = 0
    @State private var operationGeneration = 0

    private struct ResolutionSelection: Identifiable {
        let caseRecord: StaffDealCompletionDispute
        let session: EmailRecoverySessionPolicy.Identity
        let generation: Int

        var id: UUID { caseRecord.id }
    }

    private var dark: Bool { appearance == .dark || (appearance == .system && colorScheme == .dark) }
    private var ink: Color { dark ? CosignTheme.darkInk : CosignTheme.ink }
    private var muted: Color { dark ? CosignTheme.darkMuted : CosignTheme.muted }
    private var surface: Color { dark ? CosignTheme.darkSurface : CosignTheme.softSurface }
    private var accent: Color { CosignTheme.selectionAccent(isDark: dark) }
    private var border: Color { CosignTheme.controlBorder(isDark: dark) }

    var body: some View {
        ZStack {
            CosignWorkspaceBackground(isDark: dark)
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    privacyNote
                    filterPicker
                    if let notice {
                        Label(notice, systemImage: "checkmark.circle.fill")
                            .font(.subheadline)
                            .foregroundStyle(accent)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("staffCompletionDisputes.confirmed")
                    }
                    if let errorMessage { retryPanel(errorMessage) }
                    savedDecisionsOutsidePage
                    if cases.isEmpty { emptyState }
                    else { caseList }
                    if hasMore {
                        Button(isLoadingMore ? "Loading more cases…" : "Load older cases") {
                            Task { await load(before: cursor, append: true) }
                        }
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .foregroundStyle(accent)
                        .disabled(isLoading || isLoadingMore)
                    }
                }
                .frame(maxWidth: 720, alignment: .leading)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, CosignTheme.mobileContentInset)
                .padding(.top, 12)
                .padding(.bottom, 28)
            }
            .scrollIndicators(.hidden)
            .refreshable { await load() }
        }
        .navigationTitle("Completion disputes")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { Task { await load() } } label: { Image(systemName: "arrow.clockwise") }
                    .disabled(isLoading || isLoadingMore || isBusy)
                    .accessibilityLabel("Refresh completion disputes")
            }
        }
        .sheet(item: $selectedCase) { selection in
            StaffDealCompletionDisputeResolutionSheet(caseRecord: selection.caseRecord, isBusy: isBusy) { outcome, summary in
                guard isCurrent(session: selection.session, generation: selection.generation) else { return }
                selectedCase = nil
                let attempt = StaffDealCompletionDisputeResolutionAttempt(
                    disputeID: selection.id,
                    expectedVersion: selection.caseRecord.version,
                    outcome: outcome,
                    publicSummary: summary,
                    requestID: UUID()
                )
                Task { await perform(attempt, session: selection.session, generation: selection.generation) }
            }
            .presentationDetents([.large])
            .presentationDragIndicator(.visible)
            .presentationCornerRadius(24)
        }
        .task { await load() }
        .task { await watchAuthChanges() }
        .onChange(of: filter) { _, _ in Task { await load(clearResults: true) } }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { Task { await load() } }
            else if phase == .background { clearQueue(invalidate: true) }
        }
        .onDisappear { clearQueue(invalidate: true) }
        .preferredColorScheme(dark ? .dark : appearance == .light ? .light : nil)
    }

    private var privacyNote: some View {
        Label {
            Text("Case statements are shared only with the parties and authorized Cosign reviewers. Decisions are recorded in the audit trail. This queue cannot initiate a payment.")
        } icon: {
            Image(systemName: "lock.shield")
        }
        .font(.caption)
        .foregroundStyle(muted)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 2)
    }

    private var filterPicker: some View {
        HStack(spacing: 10) {
            Text("Cases").font(.headline).foregroundStyle(ink)
            Spacer(minLength: 4)
            Picker("Show cases", selection: $filter) {
                ForEach(StaffDealCompletionDisputeFilter.allCases) { option in
                    Text(option.title).tag(option)
                }
            }
            .pickerStyle(.menu)
            .disabled(isLoading || isLoadingMore || isBusy)
            .accessibilityIdentifier("staffCompletionDisputes.filter")
        }
        .padding(.horizontal, 14)
        .frame(minHeight: 48)
        .background(surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(border, lineWidth: 1))
    }

    private var caseList: some View {
        LazyVStack(spacing: 12) {
            ForEach(cases) { caseRecord in caseCard(caseRecord) }
        }
    }

    @ViewBuilder
    private var savedDecisionsOutsidePage: some View {
        let visible = Set(cases.map(\.id))
        let hidden = attempts.values.filter { !visible.contains($0.disputeID) }
            .sorted { $0.disputeID.uuidString < $1.disputeID.uuidString }
        if pendingRestoreFailed {
            Label("Saved decisions couldn’t be checked. Refresh before recording a decision.",
                  systemImage: "exclamationmark.triangle")
                .font(.subheadline)
                .foregroundStyle(muted)
                .fixedSize(horizontal: false, vertical: true)
        }
        if !hidden.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text("Decisions awaiting confirmation")
                    .font(.headline)
                    .foregroundStyle(ink)
                    .accessibilityAddTraits(.isHeader)
                ForEach(hidden, id: \.disputeID) { attempt in
                    VStack(alignment: .leading, spacing: 5) {
                        Text("Case \(attempt.disputeID.uuidString.prefix(8)) · \(attempt.outcome.title)")
                            .font(.subheadline)
                            .foregroundStyle(muted)
                            .fixedSize(horizontal: false, vertical: true)
                        Button("Retry decision") { retry(attempt) }
                            .font(.subheadline.weight(.semibold))
                            .frame(minHeight: 44)
                            .disabled(isBusy || isLoading || pendingRestoreFailed)
                            .accessibilityIdentifier("staffCompletionDisputes.pending.\(attempt.disputeID.uuidString)")
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
            .background(surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
    }

    private func caseCard(_ item: StaffDealCompletionDispute) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 10) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(item.campaign_title)
                        .font(.headline)
                        .foregroundStyle(ink)
                        .fixedSize(horizontal: false, vertical: true)
                    Text("\(item.brand_name) · \(item.creator_handle.map(handle) ?? "Creator account removed")")
                        .font(.caption)
                        .foregroundStyle(muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 4)
                Text(item.status.title)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(accent)
                    .multilineTextAlignment(.trailing)
            }
            Divider().overlay(border)
            Text("\(item.reason_code.title) · \(item.deliverable_title) · version \(item.deliverable_version)")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(ink)
                .fixedSize(horizontal: false, vertical: true)
            Text(item.brand_statement)
                .font(.subheadline)
                .foregroundStyle(muted)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
            if let response = item.creator_response {
                VStack(alignment: .leading, spacing: 5) {
                    Text("CREATOR RESPONSE")
                        .font(.caption.weight(.bold))
                        .tracking(0.7)
                        .foregroundStyle(muted)
                    Text(response)
                        .font(.subheadline)
                        .foregroundStyle(ink)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                }
            }
            if let summary = item.resolution_summary {
                VStack(alignment: .leading, spacing: 5) {
                    Text("DECISION · \(item.outcome?.title ?? "Resolved")")
                        .font(.caption.weight(.bold))
                        .tracking(0.7)
                        .foregroundStyle(accent)
                    Text(summary)
                        .font(.subheadline)
                        .foregroundStyle(ink)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            caseActions(item)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(border, lineWidth: 1))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("staffCompletionDisputes.row.\(item.id.uuidString)")
    }

    @ViewBuilder
    private func caseActions(_ item: StaffDealCompletionDispute) -> some View {
        if let attempt = attempts[item.id] {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 8) {
                    Text("A decision needs confirmation.")
                        .font(.caption)
                        .foregroundStyle(muted)
                        .fixedSize(horizontal: false, vertical: true)
                    Button {
                        retry(attempt)
                    } label: {
                        Text("Retry")
                            .font(.caption.weight(.semibold))
                            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .disabled(isBusy || isLoading || pendingRestoreFailed)
                    .accessibilityIdentifier("staffCompletionDisputes.retry.\(item.id.uuidString)")
                }
            } else {
                HStack(spacing: 8) {
                    Text("A decision needs confirmation.")
                        .font(.caption)
                        .foregroundStyle(muted)
                    Spacer(minLength: 4)
                    Button("Retry") { retry(attempt) }
                        .font(.caption.weight(.semibold))
                        .frame(minHeight: 44)
                        .disabled(isBusy || isLoading || pendingRestoreFailed)
                        .accessibilityIdentifier("staffCompletionDisputes.retry.\(item.id.uuidString)")
                }
            }
        } else if attemptRestoreFailures.contains(item.id) {
            Label("Saved update status couldn’t be checked. Refresh before acting.", systemImage: "exclamationmark.triangle")
                .font(.caption)
                .foregroundStyle(muted)
                .fixedSize(horizontal: false, vertical: true)
        } else if !item.status.isResolved {
            VStack(alignment: .leading, spacing: 8) {
                if item.status == .open && !StaffCompletionDisputeResolutionPolicy.responseWindowClosed(
                    filedAt: item.filed_at
                ) {
                    Text("The Creator has a seven-day response window. The case can’t be decided until that window closes or they respond.")
                        .font(.caption)
                        .foregroundStyle(muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Button("Review and decide") {
                    guard let session = currentStaffSession, session.ownerID == actorID else { return }
                    selectedCase = ResolutionSelection(caseRecord: item, session: session, generation: operationGeneration)
                }
                    .buttonStyle(.borderedProminent)
                    .tint(accent)
                    .frame(minHeight: 44)
                    .disabled(isBusy || isLoading || pendingRestoreFailed || !canResolve(item))
                    .accessibilityIdentifier("staffCompletionDisputes.resolve.\(item.id.uuidString)")
            }
        }
    }

    private var emptyState: some View {
        VStack(alignment: .leading, spacing: 8) {
            if isLoading {
                ProgressView("Loading cases…").tint(accent).foregroundStyle(muted)
            } else {
                Text(filter == .open ? "No open completion disputes" : "No cases in this view")
                    .font(.headline)
                    .foregroundStyle(ink)
                Text("Cases appear here only for an authenticated Cosign staff account with the required review permission.")
                    .font(.subheadline)
                    .foregroundStyle(muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(18)
        .background(surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(border, lineWidth: 1))
    }

    private func retryPanel(_ message: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(message).font(.subheadline).foregroundStyle(ink).fixedSize(horizontal: false, vertical: true)
            Button {
                Task { await load() }
            } label: {
                Text("Try again")
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
            }
                .disabled(isLoading || isLoadingMore)
                .accessibilityIdentifier("staffCompletionDisputes.retryLoad")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(border, lineWidth: 1))
        .accessibilityIdentifier("staffCompletionDisputes.error")
    }

    private func canResolve(_ item: StaffDealCompletionDispute) -> Bool {
        StaffCompletionDisputeResolutionPolicy.canResolve(
            status: item.status.rawValue,
            filedAt: item.filed_at
        )
    }

    private func handle(_ value: String) -> String { value.hasPrefix("@") ? value : "@\(value)" }

    @MainActor
    private func load(
        before nextCursor: DealCompletionDisputeCursor? = nil,
        append: Bool = false,
        clearResults: Bool = false
    ) async {
        requestGeneration += 1
        let request = requestGeneration
        defer {
            if request == requestGeneration { isLoading = false; isLoadingMore = false }
        }
        guard scenePhase != .background else { return }
        guard DealCompletionDisputeAvailability.staffReady else {
            clearQueue()
            errorMessage = "Completion dispute review is unavailable in this build."
            return
        }
        do {
            // The RPC owns staff capability. Pin the locally verified session
            // before loading any case data or restoring pending decisions.
            guard let querySession = currentStaffSession,
                  let backendURL = CosignBackend.authBackendURL else {
                clearQueue(invalidate: true)
                actorID = nil
                isLoading = false
                isLoadingMore = false
                errorMessage = "Sign in with an authorized staff account to review cases."
                return
            }
            let actor = querySession.ownerID
            if actor != actorID { clearQueue(); actorID = actor }
            isLoading = !append
            isLoadingMore = append
            errorMessage = nil
            notice = nil
            if clearResults { cases = []; cursor = nil; hasMore = false; attempts = [:]; attemptRestoreFailures = [] }
            let page = try await DealCompletionDisputesService.listStaff(
                filter: filter,
                before: append ? nextCursor : nil,
                expectedOwnerID: actor
            )
            guard !Task.isCancelled, request == requestGeneration,
                  currentStaffSession == querySession else { return }
            if append {
                let known = Set(cases.map(\.id))
                cases += page.disputes.filter { !known.contains($0.id) }
            } else {
                cases = page.disputes
            }
            var loaded: [UUID: StaffDealCompletionDisputeResolutionAttempt] = [:]
            do {
                loaded = try StaffDealCompletionDisputeAttemptStore.pending(userID: actor, backendURL: backendURL)
                pendingRestoreFailed = false
            } catch {
                pendingRestoreFailed = true
            }
            var failures: Set<UUID> = []
            for caseRecord in cases where loaded[caseRecord.id] == nil {
                do {
                    if let attempt = try StaffDealCompletionDisputeAttemptStore.load(
                        userID: actor, disputeID: caseRecord.id
                    ) { loaded[caseRecord.id] = attempt }
                } catch { failures.insert(caseRecord.id) }
            }
            attempts = loaded
            attemptRestoreFailures = failures
            cursor = page.nextCursor
            hasMore = page.hasMore
            actorID = actor
        } catch {
            guard request == requestGeneration else { return }
            isLoading = false
            isLoadingMore = false
            if let failure = error as? DealCompletionDisputeError,
               failure == .unavailable || failure == .ownerChanged {
                clearQueue(invalidate: true)
                isLoading = false
                errorMessage = "Completion disputes require an authorized Staff session."
            } else {
                errorMessage = "The completion dispute queue couldn’t load."
            }
        }
    }

    @MainActor
    private func retry(_ attempt: StaffDealCompletionDisputeResolutionAttempt) {
        guard let session = currentStaffSession, session.ownerID == actorID,
              attempts[attempt.disputeID] == attempt else { return }
        let generation = operationGeneration
        Task { await perform(attempt, session: session, generation: generation) }
    }

    @MainActor
    private func perform(
        _ attempt: StaffDealCompletionDisputeResolutionAttempt,
        session: EmailRecoverySessionPolicy.Identity, generation: Int
    ) async {
        guard isCurrent(session: session, generation: generation),
              !isBusy, !pendingRestoreFailed, attempt.isValid,
              let backendURL = CosignBackend.authBackendURL else { return }
        notice = nil
        errorMessage = nil
        do {
            try StaffDealCompletionDisputeAttemptStore.save(attempt, userID: session.ownerID, backendURL: backendURL)
        }
        catch {
            errorMessage = "This decision couldn’t be saved securely for a safe retry. Nothing was sent."
            return
        }
        attempts[attempt.disputeID] = attempt
        isBusy = true
        defer {
            if generation == operationGeneration { isBusy = false }
        }
        do {
            _ = try await DealCompletionDisputesService.resolve(attempt, expectedSession: session)
        } catch {
            guard isCurrent(session: session, generation: generation) else { return }
            let mapped = (error as? DealCompletionDisputeError) ?? .retryable
            if mapped == .unavailable || mapped == .ownerChanged {
                await load()
            } else if mapped.canDiscardStaffResolutionAttempt {
                do {
                    try StaffDealCompletionDisputeAttemptStore.clear(attempt, userID: session.ownerID, backendURL: backendURL)
                    attempts[attempt.disputeID] = nil
                    await load()
                } catch {
                    errorMessage = "The saved decision couldn’t be cleared. Retry the same decision."
                    return
                }
            }
            guard isCurrent(session: session, generation: generation) else { return }
            errorMessage = mapped.userMessage
            return
        }
        guard isCurrent(session: session, generation: generation) else { return }
        do {
            try StaffDealCompletionDisputeAttemptStore.clear(attempt, userID: session.ownerID, backendURL: backendURL)
            attempts[attempt.disputeID] = nil
        } catch {
            errorMessage = "The decision was recorded. Retry the same decision to clear its saved status."
            return
        }
        await load()
        guard isCurrent(session: session, generation: generation) else { return }
        notice = "The decision was recorded."
    }

    private func isCurrent(session: EmailRecoverySessionPolicy.Identity, generation: Int) -> Bool {
        !Task.isCancelled && scenePhase == .active && generation == operationGeneration
            && actorID == session.ownerID && currentStaffSession == session
    }

    private var currentStaffSession: EmailRecoverySessionPolicy.Identity? {
        guard let session = try? CosignBackend.client.auth.currentSession,
              StaffSupportVerificationPolicy.isElevated(session) else { return nil }
        let identity = EmailAuthService.recoveryIdentity(session)
        return identity.sessionID == nil ? nil : identity
    }

    @MainActor
    private func watchAuthChanges() async {
        guard let client = try? CosignBackend.client else { return }
        for await (event, session) in client.auth.authStateChanges {
            guard !Task.isCancelled else { return }
            let nextSnapshot = StaffSensitiveSessionSnapshot(
                ownerID: session?.user.id,
                accessToken: session?.accessToken
            )
            let shouldInvalidate = StaffSensitiveSessionRefreshPolicy.shouldInvalidatePrivateContent(
                event: event.rawValue,
                previous: authSessionSnapshot,
                next: nextSnapshot
            )
            authSessionSnapshot = nextSnapshot
            guard shouldInvalidate else { continue }
            clearQueue(invalidate: true)
            actorID = session?.user.id
            errorMessage = actorID == nil ? "Sign in with an authorized staff account to review cases." : nil
            await load()
        }
    }

    @MainActor
    private func clearQueue(invalidate: Bool = false) {
        if invalidate { requestGeneration += 1 }
        operationGeneration += 1
        cases = []
        cursor = nil
        hasMore = false
        attempts = [:]
        attemptRestoreFailures = []
        pendingRestoreFailed = false
        selectedCase = nil
        notice = nil
        errorMessage = nil
        isBusy = false
        isLoading = true
        isLoadingMore = false
    }

}

private struct StaffDealCompletionDisputeResolutionSheet: View {
    let caseRecord: StaffDealCompletionDispute
    let isBusy: Bool
    let submit: (DealCompletionDisputeStatus, String) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @State private var outcome: DealCompletionDisputeStatus = .creatorUpheld
    @State private var summary = ""
    @State private var showingConfirmation = false

    private var dark: Bool { colorScheme == .dark }
    private var ink: Color { dark ? CosignTheme.darkInk : CosignTheme.ink }
    private var muted: Color { dark ? CosignTheme.darkMuted : CosignTheme.muted }
    private var accent: Color { CosignTheme.selectionAccent(isDark: dark) }
    private var border: Color { CosignTheme.controlBorder(isDark: dark) }
    private var cleanedSummary: String { summary.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text("Review both sides before recording a decision. The Creator will be able to see the outcome and summary.")
                        .font(.subheadline)
                        .foregroundStyle(muted)
                        .fixedSize(horizontal: false, vertical: true)
                    Group {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Brand’s concern").font(.caption.weight(.semibold)).foregroundStyle(muted)
                            Text(caseRecord.brand_statement).font(.subheadline).foregroundStyle(ink)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        if let response = caseRecord.creator_response {
                            VStack(alignment: .leading, spacing: 6) {
                                Text("Creator’s response").font(.caption.weight(.semibold)).foregroundStyle(muted)
                                Text(response).font(.subheadline).foregroundStyle(ink)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(dark ? CosignTheme.darkSurface : CosignTheme.softSurface,
                                in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(border, lineWidth: 1))

                    VStack(alignment: .leading, spacing: 8) {
                        Text("DECISION")
                            .font(.caption.weight(.bold))
                            .tracking(0.8)
                            .foregroundStyle(muted)
                        Picker("Decision", selection: $outcome) {
                            Text("Creator upheld").tag(DealCompletionDisputeStatus.creatorUpheld)
                            Text("Brand concern upheld").tag(DealCompletionDisputeStatus.brandUpheld)
                        }
                        .pickerStyle(.segmented)
                    }
                    VStack(alignment: .leading, spacing: 7) {
                        HStack {
                            Text("PUBLIC DECISION SUMMARY")
                                .font(.caption.weight(.bold))
                                .tracking(0.8)
                                .foregroundStyle(muted)
                            Spacer()
                            Text("\(summary.unicodeScalars.count)/2000")
                                .font(.caption2.monospacedDigit()).foregroundStyle(muted)
                        }
                        TextEditor(text: $summary)
                            .accessibilityIdentifier("staffCompletionDisputes.publicSummary")
                            .frame(minHeight: 130, maxHeight: 220)
                            .scrollContentBackground(.hidden)
                            .padding(10)
                            .background(dark ? CosignTheme.darkSurface : CosignTheme.softSurface,
                                        in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(border, lineWidth: 1))
                    }
                    Label(outcome == .creatorUpheld
                          ? "The Brand can then approve the submitted completion. No payment is created by this decision."
                          : "The disputed deliverable will reopen for revision. No payment is created by this decision.",
                          systemImage: "info.circle")
                        .font(.footnote)
                        .foregroundStyle(muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(20)
                .padding(.bottom, 20)
            }
            .background((dark ? CosignTheme.darkCanvas : CosignTheme.canvas).ignoresSafeArea())
            .navigationTitle("Resolve case")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { Button("Cancel") { dismiss() }.foregroundStyle(accent) }
                ToolbarItem(placement: .topBarTrailing) {
                    Button(isBusy ? "Saving…" : "Record decision") { showingConfirmation = true }
                        .fontWeight(.semibold)
                        .foregroundStyle(accent)
                        .disabled(isBusy || !(20...2_000).contains(cleanedSummary.unicodeScalars.count))
                        .accessibilityIdentifier("staffCompletionDisputes.record")
                }
            }
            .confirmationDialog("Record this decision?", isPresented: $showingConfirmation, titleVisibility: .visible) {
                Button("Record decision") { submit(outcome, cleanedSummary) }
                Button("Review case", role: .cancel) {}
            } message: {
                Text("This decision is visible to both parties, is recorded in the audit trail, and does not initiate a payment.")
            }
        }
        .preferredColorScheme(dark ? .dark : .light)
    }
}
