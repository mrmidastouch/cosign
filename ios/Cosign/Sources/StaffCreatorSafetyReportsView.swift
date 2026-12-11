import SwiftUI

struct StaffCreatorSafetyReportsView: View {
    let appearance: CosignAppearance

    private struct EvidenceSelection: Identifiable {
        let content: CreatorSafetyReportContent
        let ownerID: UUID

        var id: UUID { content.report_id }
    }

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var filter: CreatorSafetyReportFilter = .open
    @State private var reports: [CreatorSafetyReport] = []
    @State private var cursor: CreatorSafetyReportCursor?
    @State private var hasMore = false
    @State private var isLoading = true
    @State private var isLoadingMore = false
    @State private var requestGeneration = 0
    @State private var actorID: UUID?
    @State private var authSessionSnapshot: StaffSensitiveSessionSnapshot?
    @State private var loadError: String?
    @State private var notice: String?
    @State private var pendingAttempts: [UUID: CreatorSafetyReportTransitionAttempt] = [:]
    @State private var attemptRestoreFailures: Set<UUID> = []
    @State private var busyReportIDs: Set<UUID> = []
    @State private var resolveCandidate: CreatorSafetyReport?
    @State private var evidenceSelection: EvidenceSelection?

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
                VStack(alignment: .leading, spacing: 16) {
                    privacyNote
                    filterPicker
                    if let notice {
                        Label(notice, systemImage: "checkmark.circle.fill")
                            .font(.subheadline)
                            .foregroundStyle(accent)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if let loadError { retryPanel(loadError) }
                    if reports.isEmpty {
                        emptyState
                    } else {
                        reportList
                    }
                    if hasMore {
                        Button(isLoadingMore ? "Loading older reports…" : "Load older reports") {
                            Task { await load(before: cursor, append: true) }
                        }
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .foregroundStyle(accent)
                        .disabled(isLoading || isLoadingMore)
                    }
                }
                .frame(maxWidth: 680, alignment: .leading)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, CosignTheme.mobileContentInset)
                .padding(.top, 12)
                .padding(.bottom, 28)
            }
            .scrollIndicators(.hidden)
            .refreshable { await load() }
        }
        .navigationTitle("Safety reports")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    Task { await load() }
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .disabled(isLoading || isLoadingMore)
                .accessibilityLabel("Refresh safety reports")
            }
        }
        .confirmationDialog(
            "Resolve this report?",
            isPresented: Binding(
                get: { resolveCandidate != nil },
                set: { if !$0 { resolveCandidate = nil } }
            ),
            titleVisibility: .visible
        ) {
            if let report = resolveCandidate {
                Button("Resolve report", role: .destructive) {
                    let selected = report
                    resolveCandidate = nil
                    Task { await startTransition(report: selected, to: .resolved) }
                }
                Button("Cancel", role: .cancel) { resolveCandidate = nil }
            }
        } message: {
            Text("This records the report as resolved. It does not suspend an account or remove content.")
        }
        .sheet(item: $evidenceSelection) { selection in
            StaffReportEvidenceView(content: selection.content, ownerID: selection.ownerID) { error in
                clearPrivateQueue(invalidateRequests: true)
                loadError = error.userMessage
            }
        }
        .task { await initialize() }
        .task { await watchAuthChanges() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                Task { await initialize() }
            } else if phase == .background {
                clearPrivateQueue(invalidateRequests: true)
            }
        }
        .onChange(of: filter) { _, _ in
            Task { await load(clearResults: true) }
        }
        .preferredColorScheme(colorScheme(for: appearance))
    }

    private var privacyNote: some View {
        Label {
            Text("Reports may contain sensitive details. Use them only for review. Status changes do not restrict accounts or remove content.")
        } icon: {
            Image(systemName: "lock.shield")
        }
        .font(.caption)
        .foregroundStyle(muted)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 2)
    }

    private var filterPicker: some View {
        HStack(spacing: 12) {
            Text("Reports")
                .font(.headline)
                .foregroundStyle(ink)
            Spacer(minLength: 8)
            Picker("Show reports", selection: $filter) {
                ForEach(CreatorSafetyReportFilter.allCases) { item in
                    Text(item.title).tag(item)
                }
            }
            .pickerStyle(.menu)
            .disabled(isLoading || isLoadingMore)
            .accessibilityIdentifier("staffSafetyReports.filter")
        }
        .padding(.horizontal, 14)
        .frame(minHeight: 48)
        .background(surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(border, lineWidth: 1))
    }

    private var reportList: some View {
        LazyVStack(spacing: 12) {
            ForEach(reports) { report in
                reportCard(report)
            }
        }
    }

    private func reportCard(_ report: CreatorSafetyReport) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 10) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("\(handle(report.reporter_handle)) reported \(handle(report.target_handle))")
                        .font(.headline)
                        .foregroundStyle(ink)
                        .fixedSize(horizontal: false, vertical: true)
                    Text("\(report.categoryTitle) · \(Self.timestampLabel(report.created_at))")
                        .font(.caption)
                        .foregroundStyle(muted)
                }
                Spacer(minLength: 0)
                Text(report.state.title)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(accent)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(accent.opacity(dark ? 0.18 : 0.10), in: Capsule())
                    .accessibilityLabel("Status: \(report.state.title)")
            }

            if let content = report.content {
                VStack(alignment: .leading, spacing: 6) {
                    contentReference(content.content_kind.title, value: content.content_id.uuidString.lowercased())
                    if let contextID = content.context_id {
                        contentReference(content.content_kind.contextTitle, value: contextID.uuidString.lowercased())
                    }
                    if let version = content.content_version {
                        contentReference("Brief version", value: String(version))
                    }
                    let presentation = content.content_kind.evidencePresentation
                    Button {
                        guard let actorID, currentUserID() == actorID, scenePhase == .active,
                              !isLoading else { return }
                        evidenceSelection = EvidenceSelection(content: content, ownerID: actorID)
                    } label: {
                        Label(presentation.action, systemImage: "doc.text.magnifyingglass")
                            .font(.subheadline.weight(.semibold))
                            .frame(minHeight: 44)
                    }
                    .disabled(isLoading)
                    .foregroundStyle(accent)
                    .accessibilityIdentifier("staffSafetyReports.\(presentation.identifier).\(report.id.uuidString)")
                }
                .accessibilityIdentifier("staffSafetyReports.content.\(report.id.uuidString)")
            }

            Text(report.details.isEmpty ? "No additional details were provided." : report.details)
                .font(.subheadline)
                .foregroundStyle(muted)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)

            if let attempt = pendingAttempts[report.id] {
                if dynamicTypeSize.isAccessibilitySize {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("An update needs confirmation.")
                            .font(.caption)
                            .foregroundStyle(muted)
                            .fixedSize(horizontal: false, vertical: true)
                        Button {
                            Task { await performTransition(attempt) }
                        } label: {
                            Text("Retry \(attempt.nextState.title.lowercased())")
                                .font(.caption.weight(.semibold))
                                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                                .contentShape(Rectangle())
                        }
                        .disabled(busyReportIDs.contains(report.id))
                        .accessibilityIdentifier("staffSafetyReports.retry.\(report.id.uuidString)")
                    }
                } else {
                    HStack(spacing: 10) {
                        Text("An update needs confirmation.")
                            .font(.caption)
                            .foregroundStyle(muted)
                        Spacer(minLength: 4)
                        Button("Retry \(attempt.nextState.title.lowercased())") {
                            Task { await performTransition(attempt) }
                        }
                        .font(.caption.weight(.semibold))
                        .frame(minHeight: 44)
                        .disabled(busyReportIDs.contains(report.id))
                        .accessibilityIdentifier("staffSafetyReports.retry.\(report.id.uuidString)")
                    }
                }
            } else if attemptRestoreFailures.contains(report.id) {
                Label("Saved update status couldn’t be checked. Refresh before acting.", systemImage: "exclamationmark.triangle")
                    .font(.caption)
                    .foregroundStyle(muted)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                actionButtons(for: report)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(border, lineWidth: 1))
        .accessibilityIdentifier("staffSafetyReports.row.\(report.id.uuidString)")
    }

    private func contentReference(_ title: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption.weight(.semibold)).foregroundStyle(ink)
            Text(value).font(.caption.monospaced()).foregroundStyle(muted)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
        }
    }

    @ViewBuilder
    private func actionButtons(for report: CreatorSafetyReport) -> some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 8) {
                    if report.state == .open {
                        reviewButton(for: report)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    if report.state == .open || report.state == .reviewing {
                        resolveButton(for: report)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    if busyReportIDs.contains(report.id) {
                        ProgressView()
                    }
                }
            } else {
                HStack(spacing: 10) {
                    if report.state == .open {
                        reviewButton(for: report)
                    }
                    if report.state == .open || report.state == .reviewing {
                        resolveButton(for: report)
                    }
                    Spacer(minLength: 0)
                    if busyReportIDs.contains(report.id) {
                        ProgressView().controlSize(.small)
                    }
                }
            }
        }
        .disabled(busyReportIDs.contains(report.id) || isLoading)
    }

    private func reviewButton(for report: CreatorSafetyReport) -> some View {
        Button("Mark in review") {
            Task { await startTransition(report: report, to: .reviewing) }
        }
        .buttonStyle(.borderedProminent)
        .tint(CosignTheme.purple)
        .frame(minHeight: 44)
        .accessibilityIdentifier("staffSafetyReports.review.\(report.id.uuidString)")
    }

    private func resolveButton(for report: CreatorSafetyReport) -> some View {
        Button("Resolve") { resolveCandidate = report }
            .buttonStyle(.bordered)
            .tint(accent)
            .frame(minHeight: 44)
            .accessibilityIdentifier("staffSafetyReports.resolve.\(report.id.uuidString)")
    }

    private var emptyState: some View {
        VStack(alignment: .leading, spacing: 8) {
            if isLoading {
                ProgressView("Loading reports…")
                    .tint(accent)
                    .foregroundStyle(muted)
            } else {
                Text(filter == .open ? "No open reports" : "No reports in this view")
                    .font(.headline)
                    .foregroundStyle(ink)
                Text("Reports will appear here only for staff accounts allowed to review them.")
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
            Text(message)
                .font(.subheadline)
                .foregroundStyle(ink)
                .fixedSize(horizontal: false, vertical: true)
            Button {
                Task { await load() }
            } label: {
                Text("Try again")
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
            }
                .disabled(isLoading || isLoadingMore)
                .accessibilityIdentifier("staffSafetyReports.retryLoad")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(border, lineWidth: 1))
        .accessibilityIdentifier("staffSafetyReports.error")
    }

    private func handle(_ value: String?) -> String {
        guard let value, !value.isEmpty else { return "an account" }
        return value.hasPrefix("@") ? value : "@\(value)"
    }

    private func initialize() async {
        guard CreatorSafetyReportReviewAvailability.ready else {
            clearPrivateQueue()
            loadError = "Safety report review is unavailable in this build."
            isLoading = false
            return
        }
        await load()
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
            let nextOwnerID = session?.user.id

            actorID = nextOwnerID
            clearPrivateQueue(invalidateRequests: true)
            resolveCandidate = nil
            notice = nil
            loadError = nextOwnerID == nil
                ? "Sign in with an authorized staff account to review reports."
                : nil
            isLoading = nextOwnerID != nil
            isLoadingMore = false

            guard nextOwnerID != nil else {
                isLoading = false
                continue
            }
            await initialize()
        }
    }

    @MainActor
    private func load(
        before nextCursor: CreatorSafetyReportCursor? = nil,
        append: Bool = false,
        clearResults: Bool = false
    ) async {
        requestGeneration += 1
        let request = requestGeneration
        defer {
            if request == requestGeneration {
                isLoading = false
                isLoadingMore = false
            }
        }
        guard scenePhase != .background else { return }
        let requestedActor = currentUserID()
        if requestedActor != actorID {
            actorID = requestedActor
            clearPrivateQueue()
        }
        guard let requestedActor else {
            clearPrivateQueue()
            loadError = "Sign in with an authorized staff account to review reports."
            return
        }
        guard CreatorSafetyReportReviewAvailability.ready else {
            clearPrivateQueue()
            loadError = "Safety report review is unavailable in this build."
            return
        }
        isLoading = !append
        isLoadingMore = append
        loadError = nil
        notice = nil
        if !append { evidenceSelection = nil }
        if clearResults {
            reports = []
            cursor = nil
            hasMore = false
            pendingAttempts = [:]
            attemptRestoreFailures = []
        }
        do {
            let page = try await CreatorSafetyReportReviewService.list(
                filter: filter,
                before: append ? nextCursor : nil,
                expectedOwnerID: requestedActor
            )
            guard !Task.isCancelled, request == requestGeneration else { return }
            guard currentUserID() == requestedActor else {
                clearPrivateQueue(invalidateRequests: true)
                loadError = "The signed-in account changed. Reload to continue."
                return
            }
            var loadedAttempts: [UUID: CreatorSafetyReportTransitionAttempt] = [:]
            var restoreFailures: Set<UUID> = []
            for report in page.reports {
                do {
                    if let attempt = try CreatorSafetyReportAttemptStore.load(
                        userID: requestedActor, reportID: report.id
                    ) {
                        loadedAttempts[report.id] = attempt
                    }
                } catch {
                    restoreFailures.insert(report.id)
                }
            }
            if append {
                let existing = Set(reports.map(\.id))
                reports.append(contentsOf: page.reports.filter { !existing.contains($0.id) })
                pendingAttempts.merge(loadedAttempts) { _, new in new }
                attemptRestoreFailures.formUnion(restoreFailures)
            } else {
                reports = page.reports
                pendingAttempts = loadedAttempts
                attemptRestoreFailures = restoreFailures
            }
            cursor = page.nextCursor
            hasMore = page.hasMore
        } catch {
            guard !Task.isCancelled, request == requestGeneration else { return }
            guard currentUserID() == requestedActor else {
                clearPrivateQueue(invalidateRequests: true)
                loadError = "The signed-in account changed. Reload to continue."
                return
            }
            let reviewError = (error as? CreatorSafetyReportReviewError) ?? .retryable
            if reviewError == .actorChanged || reviewError == .unavailable {
                clearPrivateQueue(invalidateRequests: true)
            }
            loadError = reviewError.userMessage
        }
    }

    @MainActor
    private func startTransition(report: CreatorSafetyReport, to nextState: CreatorSafetyReportState) async {
        guard let actorID, currentUserID() == actorID,
              !busyReportIDs.contains(report.id) else { return }
        if let existing = pendingAttempts[report.id] {
            guard existing.nextState == nextState else {
                loadError = "Retry the saved update before choosing another status."
                return
            }
            await performTransition(existing)
            return
        }
        guard !attemptRestoreFailures.contains(report.id) else {
            loadError = "Refresh this report before updating it."
            return
        }
        let attempt = CreatorSafetyReportTransitionAttempt(
            reportID: report.id,
            expectedVersion: report.version,
            nextState: nextState,
            requestID: UUID()
        )
        do {
            try CreatorSafetyReportAttemptStore.save(attempt, userID: actorID)
        } catch {
            loadError = "This update wasn’t sent because its safe retry record couldn’t be saved. Try again."
            return
        }
        pendingAttempts[report.id] = attempt
        await performTransition(attempt)
    }

    @MainActor
    private func performTransition(_ attempt: CreatorSafetyReportTransitionAttempt) async {
        guard let actorID, currentUserID() == actorID,
              !busyReportIDs.contains(attempt.reportID) else { return }
        busyReportIDs.insert(attempt.reportID)
        defer { busyReportIDs.remove(attempt.reportID) }
        loadError = nil
        do {
            let result = try await CreatorSafetyReportReviewService.transition(
                attempt, expectedOwnerID: actorID
            )
            guard currentUserID() == actorID else {
                clearPrivateQueue(invalidateRequests: true)
                return
            }
            do {
                try CreatorSafetyReportAttemptStore.clear(userID: actorID, reportID: attempt.reportID)
                pendingAttempts[attempt.reportID] = nil
                attemptRestoreFailures.remove(attempt.reportID)
            } catch {
                // The exact retry key remains on device. Retrying remains safe because
                // the database returns the result for this exact actor/request pair.
                notice = "Updated. The local retry record still needs clearing; retrying is safe."
            }
            reports = reports.map { report in
                report.id == attempt.reportID ? report.updating(state: result.state, version: result.version) : report
            }
            if filter != .all && filter.rawValue != result.state.rawValue {
                reports.removeAll { $0.id == attempt.reportID }
            }
            if notice == nil { notice = "Report status updated." }
        } catch {
            guard currentUserID() == actorID else {
                clearPrivateQueue(invalidateRequests: true)
                return
            }
            let reviewError = (error as? CreatorSafetyReportReviewError) ?? .retryable
            if reviewError == .actorChanged {
                clearPrivateQueue(invalidateRequests: true)
                loadError = reviewError.userMessage
                return
            }
            if reviewError.shouldDiscardAttempt {
                try? CreatorSafetyReportAttemptStore.clear(userID: actorID, reportID: attempt.reportID)
                pendingAttempts[attempt.reportID] = nil
                attemptRestoreFailures.remove(attempt.reportID)
            }
            loadError = reviewError.userMessage
            if reviewError == .conflict {
                await load(clearResults: true)
            }
        }
    }

    @MainActor
    private func clearPrivateQueue(invalidateRequests: Bool = false) {
        if invalidateRequests {
            requestGeneration += 1
            isLoading = false
            isLoadingMore = false
        }
        reports = []
        cursor = nil
        hasMore = false
        pendingAttempts = [:]
        attemptRestoreFailures = []
        busyReportIDs = []
        resolveCandidate = nil
        evidenceSelection = nil
    }

    private func currentUserID() -> UUID? {
        do { return try CosignBackend.client.auth.currentSession?.user.id }
        catch { return nil }
    }

    private func colorScheme(for value: CosignAppearance) -> ColorScheme? {
        switch value {
        case .light: .light
        case .dark: .dark
        case .system: nil
        }
    }

    private static func timestampLabel(_ value: String) -> String {
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        guard let date = fractional.date(from: value) ?? ISO8601DateFormatter().date(from: value) else {
            return "Time unavailable"
        }
        return date.formatted(date: .abbreviated, time: .shortened)
    }
}

private struct StaffReportEvidenceView: View {
    let content: CreatorSafetyReportContent
    let ownerID: UUID
    let onAccessLost: (CreatorSafetyReportReviewError) -> Void

    private enum LoadState {
        case loading, unavailable, failed
        case loaded(CreatorSafetyReportEvidence)
    }

    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @State private var state: LoadState = .loading
    @State private var requestID = UUID()

    private var title: String { content.content_kind.evidencePresentation.title }

    private var unavailableMessage: String {
        switch content.content_kind {
        case .profile: "This report has no current public profile to show."
        case .campaign: "The reported version is no longer available."
        case .friendMessage, .dealMessage, .campaignMessage: "The reported message is no longer available."
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                if scenePhase == .active {
                    VStack(alignment: .leading, spacing: 12) {
                        switch state {
                        case .loading:
                            ProgressView("Loading \(title.lowercased())…")
                        case .unavailable:
                            Text(unavailableMessage)
                        case .failed:
                            Text("Couldn’t load the \(title.lowercased()).")
                            Button("Try again") { requestID = UUID() }
                                .frame(minHeight: 44)
                        case .loaded(.profile(let evidence)):
                            Text(evidence.display_name).font(.title2.bold())
                            Text("\(evidence.profile_kind.title) · @\(evidence.handle)")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                            if evidence.updated_since_report {
                                Text("The profile was updated after this report.")
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                            }
                            if let bio = evidence.bio, !bio.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                Text(bio).accessibilityIdentifier("staffSafetyReports.reportedProfileBio")
                            }
                        case .loaded(.campaign(let evidence)):
                            Text(evidence.title).font(.title2.bold())
                            Text("Published version \(evidence.published_version)")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                            Text(evidence.brief)
                        case .loaded(.message(let evidence)):
                            Text(evidence.body)
                                .accessibilityIdentifier("staffSafetyReports.reportedMessageBody")
                        }
                    }
                    .frame(maxWidth: CosignTheme.workspaceContentMaxWidth, alignment: .leading)
                    .frame(maxWidth: .infinity)
                    .padding()
                }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .task(id: requestID) { await load() }
        }
    }

    @MainActor
    private func load() async {
        state = .loading
        do {
            let evidence = try await CreatorSafetyReportReviewService.evidence(
                for: content, expectedOwnerID: ownerID
            )
            guard !Task.isCancelled, scenePhase != .background else { return }
            state = evidence.map(LoadState.loaded) ?? .unavailable
        } catch {
            guard !Task.isCancelled, scenePhase != .background else { return }
            if let reviewError = error as? CreatorSafetyReportReviewError,
               reviewError == .unavailable || reviewError == .actorChanged {
                onAccessLost(reviewError)
            } else {
                state = .failed
            }
        }
    }
}
