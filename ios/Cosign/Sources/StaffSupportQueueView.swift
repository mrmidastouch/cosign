import SwiftUI
import UIKit

@MainActor
private func monitorSupportAccess(_ recheck: () async -> Bool) async {
    while !Task.isCancelled {
        do { try await Task.sleep(for: .seconds(15)) }
        catch { return }
        guard !Task.isCancelled, await recheck() else { return }
    }
}

struct StaffSupportQueueView: View {
    let appearance: CosignAppearance

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var filter: SupportTicketQueueFilter = .open
    @State private var tickets: [SupportTicket] = []
    @State private var cursor: SupportTicketCursor?
    @State private var hasMore = false
    @State private var isLoading = true
    @State private var isLoadingMore = false
    @State private var requestGeneration = 0
    @State private var actorID: UUID?
    @State private var authSessionSnapshot: StaffSensitiveSessionSnapshot?
    @State private var loadError: String?
    @State private var selectedTicket: SupportTicket?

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
                    if let loadError {
                        retryPanel(loadError)
                    }
                    if tickets.isEmpty {
                        emptyState
                    } else {
                        caseList
                    }
                    if hasMore {
                        Button(isLoadingMore ? "Loading cases…" : "Load older cases") {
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
        .navigationTitle("Support cases")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    Task { await load() }
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .disabled(isLoading || isLoadingMore)
                .accessibilityLabel("Refresh support cases")
            }
        }
        .sheet(item: $selectedTicket) { ticket in
            NavigationStack {
                StaffSupportCaseDetailView(
                    ticket: ticket,
                    appearance: appearance,
                    onUpdated: applyMutation,
                    onAccessLost: removeUnavailableCase
                )
            }
            .presentationDetents([.large])
            .presentationDragIndicator(.visible)
            .presentationCornerRadius(26)
        }
        .task { await initialize() }
        .task { await watchAuthChanges() }
        .task(id: scenePhase) {
            guard scenePhase == .active else { return }
            await monitorSupportAccess(recheckQueueScope)
        }
        .onChange(of: scenePhase) { _, phase in
            guard phase == .active else { return }
            Task { await initialize() }
        }
        .onChange(of: filter) { _, newValue in
            Task { await load(status: newValue, clearResults: true) }
        }
        .preferredColorScheme(colorScheme(for: appearance))
    }

    private var privacyNote: some View {
        Label {
            Text("Use case details only to help the requester. Never ask for passwords, bank or card details, or tax IDs.")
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
            Text("Cases")
                .font(.headline)
                .foregroundStyle(ink)
            Spacer(minLength: 8)
            Picker("Show cases", selection: $filter) {
                ForEach(SupportTicketQueueFilter.allCases) { item in
                    Text(item.title).tag(item)
                }
            }
            .pickerStyle(.menu)
            .disabled(isLoading || isLoadingMore)
            .accessibilityLabel("Filter support cases")
        }
        .padding(.vertical, 4)
    }

    @ViewBuilder
    private var emptyState: some View {
        if isLoading && loadError == nil {
            ProgressView("Loading cases…")
                .tint(accent)
                .frame(maxWidth: .infinity, minHeight: 120)
                .accessibilityElement(children: .combine)
        } else if loadError == nil {
            VStack(alignment: .leading, spacing: 5) {
                Text("No cases in this view")
                    .font(.headline)
                    .foregroundStyle(ink)
                Text("New cases will appear here when submitted.")
                    .font(.subheadline)
                    .foregroundStyle(muted)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(18)
            .background(surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(border, lineWidth: 1))
        }
    }

    private var caseList: some View {
        VStack(spacing: 0) {
            ForEach(Array(tickets.enumerated()), id: \.element.ticket_id) { index, ticket in
                Button {
                    selectedTicket = ticket
                } label: {
                    caseRow(ticket)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(caseAccessibilityLabel(ticket))
                .accessibilityHint("Opens the private case conversation")
                if index < tickets.count - 1 {
                    Rectangle()
                        .fill(border.opacity(0.72))
                        .frame(height: 1)
                        .padding(.leading, 16)
                }
            }
        }
        .background(surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(border, lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(alignment: .bottom) {
            if isLoading && !tickets.isEmpty {
                ProgressView("Updating cases…")
                    .tint(accent)
                    .font(.caption)
                    .padding(.top, 7)
                    .accessibilityElement(children: .combine)
            }
        }
    }

    private func caseRow(_ ticket: SupportTicket) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 3) {
                    Text(ticket.subject)
                        .font(.headline)
                        .foregroundStyle(ink)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(staffStatusTitle(ticket.status))
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(statusColor(ticket.status))
                        .fixedSize(horizontal: false, vertical: true)
                }
            } else {
                HStack(alignment: .firstTextBaseline, spacing: 9) {
                    Text(ticket.subject)
                        .font(.headline)
                        .foregroundStyle(ink)
                        .lineLimit(2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Text(staffStatusTitle(ticket.status))
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(statusColor(ticket.status))
                        .fixedSize()
                }
            }
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Case \(ticket.ticket_id.uuidString.prefix(8))")
                    Text(ticket.requester_handle.map { "@\($0)" } ?? "Account unavailable")
                }
                .font(.caption)
                .foregroundStyle(muted)
                .fixedSize(horizontal: false, vertical: true)
            } else {
                HStack(spacing: 6) {
                    Text("Case \(ticket.ticket_id.uuidString.prefix(8))")
                    Text("·")
                    Text(ticket.requester_handle.map { "@\($0)" } ?? "Account unavailable")
                }
                .font(.caption)
                .foregroundStyle(muted)
                .lineLimit(1)
            }
            if ticket.owner_review_state == .requested {
                Label("Senior review requested", systemImage: "person.crop.circle.badge.questionmark")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(accent)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 3) {
                    Text(ticket.category.title)
                    if let clientVersion = ticket.client_version, !clientVersion.isEmpty {
                        Text(clientVersion)
                    }
                    Text(Self.timestampLabel(ticket.updated_at))
                }
                .font(.caption2)
                .foregroundStyle(muted)
                .fixedSize(horizontal: false, vertical: true)
            } else {
                HStack(spacing: 7) {
                    Text(ticket.category.title)
                    if let clientVersion = ticket.client_version, !clientVersion.isEmpty {
                        Text("·")
                        Text(clientVersion)
                    }
                    Text("·")
                    Text(Self.timestampLabel(ticket.updated_at))
                }
                .font(.caption2)
                .foregroundStyle(muted)
                .lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .contentShape(Rectangle())
    }

    private func retryPanel(_ message: String) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            Label(message, systemImage: "exclamationmark.circle")
                .font(.subheadline)
                .foregroundStyle(dark ? CosignTheme.darkErrorInk : CosignTheme.errorInk)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.updatesFrequently)
            Button(isLoading ? "Checking access…" : "Retry") {
                Task { await load() }
            }
            .font(.subheadline.weight(.semibold))
            .frame(minHeight: 44)
            .foregroundStyle(accent)
            .disabled(isLoading || isLoadingMore)
            .accessibilityHint("Checks staff access and reloads the queue")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(15)
        .background(surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(border, lineWidth: 1))
    }

    private func initialize() async {
        guard SupportTicketsAvailability.ready else {
            actorID = currentUserID()
            loadError = "Support case review is unavailable right now."
            isLoading = false
            isLoadingMore = false
            tickets = []
            cursor = nil
            hasMore = false
            selectedTicket = nil
            return
        }
        let signedInID = currentUserID()
        guard actorID == nil || actorID == signedInID else {
            actorID = signedInID
            tickets = []
            cursor = nil
            hasMore = false
            selectedTicket = nil
            loadError = nil
            await load()
            return
        }
        actorID = signedInID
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

            requestGeneration += 1
            actorID = nextOwnerID
            tickets = []
            cursor = nil
            hasMore = false
            selectedTicket = nil
            loadError = nextOwnerID == nil ? "Sign in to access support cases." : nil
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
        status: SupportTicketQueueFilter? = nil,
        before nextCursor: SupportTicketCursor? = nil,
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
        let requestedFilter = status ?? filter
        let requestedActor = currentUserID()
        if requestedActor != actorID {
            actorID = requestedActor
            tickets = []
            cursor = nil
            hasMore = false
            selectedTicket = nil
        }
        guard let requestedActor else {
            loadError = "Sign in to access support cases."
            isLoading = false
            isLoadingMore = false
            return
        }
        guard SupportTicketsAvailability.ready else {
            loadError = "Support case review is unavailable right now."
            tickets = []
            cursor = nil
            hasMore = false
            selectedTicket = nil
            return
        }
        isLoading = !append
        isLoadingMore = append
        loadError = nil
        if clearResults {
            tickets = []
            cursor = nil
            hasMore = false
        }
        do {
            let page = try await SupportTicketsService.listForStaff(
                status: requestedFilter,
                expectedOwnerID: requestedActor,
                before: append ? nextCursor : nil
            )
            guard !Task.isCancelled, request == requestGeneration else { return }
            guard currentUserID() == requestedActor else {
                clearPrivateQueueForAccountChange()
                return
            }
            if append {
                let existing = Set(tickets.map(\.ticket_id))
                tickets.append(contentsOf: page.items.filter { !existing.contains($0.ticket_id) })
            } else {
                tickets = page.items
            }
            cursor = page.nextCursor
            hasMore = page.hasMore
            loadError = nil
        } catch {
            guard !Task.isCancelled, request == requestGeneration else { return }
            guard currentUserID() == requestedActor else {
                clearPrivateQueueForAccountChange()
                return
            }
            if case SupportTicketServiceError.unavailable = error {
                tickets = []
                cursor = nil
                hasMore = false
                selectedTicket = nil
            }
            loadError = (error as? SupportTicketServiceError)?.userMessage
                ?? SupportTicketServiceError.retryable.userMessage
        }
    }

    @MainActor
    private func recheckQueueScope() async -> Bool {
        guard scenePhase == .active else { return false }
        guard SupportTicketsAvailability.ready, !isLoading, !isLoadingMore,
              let actorID, currentUserID() == actorID else { return true }
        var visibleIDs = Set(tickets.map(\.ticket_id))
        if let selectedTicket { visibleIDs.insert(selectedTicket.ticket_id) }
        guard !visibleIDs.isEmpty else { return true }
        let generation = requestGeneration
        let scope: StaffSupportTicketScope?
        do {
            scope = try await SupportTicketsService.currentStaffTicketScope(
                ticketIDs: visibleIDs, expectedOwnerID: actorID
            )
        } catch SupportTicketServiceError.unavailable {
            guard queueScopeIsCurrent(generation, ownerID: actorID) else { return true }
            requestGeneration += 1
            tickets = []
            cursor = nil
            hasMore = false
            selectedTicket = nil
            loadError = SupportTicketServiceError.unavailable.userMessage
            return true
        } catch {
            return true
        }
        guard queueScopeIsCurrent(generation, ownerID: actorID) else { return true }
        // Older backends still recheck scope through the normal authorized readers.
        guard let scope else { return false }
        let unavailableIDs = visibleIDs.subtracting(scope.ticket_ids)
        tickets.removeAll { unavailableIDs.contains($0.ticket_id) }
        if let selectedTicket, unavailableIDs.contains(selectedTicket.ticket_id) {
            self.selectedTicket = nil
        }
        return true
    }

    private func queueScopeIsCurrent(_ generation: Int, ownerID: UUID) -> Bool {
        !Task.isCancelled && scenePhase == .active && generation == requestGeneration
            && actorID == ownerID && currentUserID() == ownerID
    }

    @MainActor
    private func removeUnavailableCase(_ ticketID: UUID) {
        requestGeneration += 1
        isLoading = false
        isLoadingMore = false
        tickets.removeAll { $0.ticket_id == ticketID }
        if selectedTicket?.ticket_id == ticketID { selectedTicket = nil }
    }

    @MainActor
    private func applyMutation(_ ticketID: UUID, result: SupportTicketMutationResult) {
        tickets = tickets.compactMap { old in
            guard old.ticket_id == ticketID else { return old }
            if filter != .all, filter.rawValue != result.status.rawValue { return nil }
            return SupportTicket(
                ticket_id: old.ticket_id,
                category: old.category,
                subject: old.subject,
                status: result.status,
                version: result.version,
                created_at: old.created_at,
                updated_at: result.updated_at,
                requester_handle: old.requester_handle,
                client_version: old.client_version,
                owner_review_state: result.owner_review_state ?? old.owner_review_state
            )
        }
    }

    @MainActor
    private func clearPrivateQueueForAccountChange() {
        requestGeneration += 1
        actorID = currentUserID()
        tickets = []
        cursor = nil
        hasMore = false
        selectedTicket = nil
        isLoading = actorID != nil
        isLoadingMore = false
        loadError = actorID == nil ? "Sign in to access support cases." : nil
        if actorID != nil {
            Task { await initialize() }
        } else {
            isLoading = false
        }
    }

    private func caseAccessibilityLabel(_ ticket: SupportTicket) -> String {
        "\(ticket.subject). \(staffStatusTitle(ticket.status)). \(ticket.category.title). Case \(ticket.ticket_id.uuidString.prefix(8))."
    }

    private func staffStatusTitle(_ status: SupportTicketStatus) -> String {
        switch status {
        case .open: "Open"
        case .awaitingSupport: "Waiting for support"
        case .awaitingUser: "Waiting for requester"
        case .resolved: "Resolved"
        }
    }

    private func statusColor(_ status: SupportTicketStatus) -> Color {
        status == .resolved ? muted : accent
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

    fileprivate static func timestampLabel(_ value: String) -> String {
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        guard let date = fractional.date(from: value) ?? ISO8601DateFormatter().date(from: value) else {
            return "Time unavailable"
        }
        return date.formatted(date: .abbreviated, time: .shortened)
    }
}

private struct StaffSupportCaseDetailView: View {
    let appearance: CosignAppearance
    let onUpdated: (UUID, SupportTicketMutationResult) -> Void
    let onAccessLost: (UUID) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @FocusState private var replyFocused: Bool
    @State private var ticket: SupportTicket
    @State private var messages: [SupportTicketMessage] = []
    @State private var caseAccessLost = false
    @State private var messageCursor: SupportTicketMessageCursor?
    @State private var hasMoreMessages = false
    @State private var actorID: UUID?
    @State private var authSessionSnapshot: StaffSensitiveSessionSnapshot?
    @State private var pendingReply: SupportTicketReplyAttempt?
    @State private var pendingTransition: SupportTicketTransitionAttempt?
    @State private var pendingOwnerReview: SupportTicketOwnerReviewAttempt?
    @State private var replyAttemptRestoreFailed = false
    @State private var transitionAttemptRestoreFailed = false
    @State private var ownerReviewAttemptRestoreFailed = false
    @State private var isLoading = true
    @State private var isLoadingOlder = false
    @State private var isBusy = false
    @State private var loadError: String?
    @State private var notice: (text: String, isError: Bool)?
    @State private var requestGeneration = 0
    @State private var showResolveConfirmation = false
    @State private var assignmentMembers: [CosignStaffAccessMember] = []
    @State private var assignmentState: StaffSupportAssignmentState?
    @State private var selectedAssigneeUserID: UUID?
    @State private var canManageAssignments = false
    @State private var isLoadingAssignmentControls = true
    @State private var isSavingAssignment = false
    @State private var assignmentError: String?
    @State private var assignmentNotice: String?
    @State private var pendingAssignment: StaffSupportAssignmentAttempt?
    @State private var assignmentGeneration = 0

    private var dark: Bool { appearance == .dark || (appearance == .system && colorScheme == .dark) }
    private var ink: Color { dark ? CosignTheme.darkInk : CosignTheme.ink }
    private var muted: Color { dark ? CosignTheme.darkMuted : CosignTheme.muted }
    private var surface: Color { dark ? CosignTheme.darkSurface : CosignTheme.softSurface }
    private var canvas: Color { dark ? CosignTheme.darkCanvas : CosignTheme.canvas }
    private var accent: Color { CosignTheme.selectionAccent(isDark: dark) }
    private var actionFill: Color { dark ? CosignTheme.darkAppearanceAccent : CosignTheme.purple }
    private var actionInk: Color { dark ? CosignTheme.darkCanvas : .white }
    private var errorInk: Color { dark ? CosignTheme.darkErrorInk : CosignTheme.errorInk }
    private var staffStatusTitle: String {
        switch ticket.status {
        case .open: "Open"
        case .awaitingSupport: "Waiting for support"
        case .awaitingUser: "Waiting for requester"
        case .resolved: "Resolved"
        }
    }
    private var stacksControls: Bool { dynamicTypeSize.isAccessibilitySize }
    private var canSaveAssignment: Bool {
        guard canManageAssignments, let assignmentState,
              !isLoadingAssignmentControls, !isSavingAssignment else { return false }
        return pendingAssignment != nil || selectedAssigneeUserID != assignmentState.assignee_user_id
    }
    private var assignmentActionTitle: String {
        if isSavingAssignment { return "Saving assignment…" }
        if pendingAssignment != nil { return "Retry assignment update" }
        return "Save assignment"
    }
    private var replyText: Binding<String> {
        Binding(
            get: { pendingReply?.body ?? draftReply },
            set: { draftReply = $0 }
        )
    }
    @State private var draftReply = ""
    private var trimmedReply: String { replyText.wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines) }

    init(
        ticket: SupportTicket,
        appearance: CosignAppearance,
        onUpdated: @escaping (UUID, SupportTicketMutationResult) -> Void,
        onAccessLost: @escaping (UUID) -> Void
    ) {
        self.appearance = appearance
        self.onUpdated = onUpdated
        self.onAccessLost = onAccessLost
        _ticket = State(initialValue: ticket)
    }

    var body: some View {
        ZStack {
            canvas.ignoresSafeArea()
            if caseAccessLost {
                Text("Support case access changed.")
                    .foregroundStyle(muted)
                    .padding()
            } else {
                caseContent
            }
        }
        .navigationTitle(caseAccessLost ? "Support case" : "Case \(ticket.ticket_id.uuidString.prefix(8))")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("Done") { dismiss() }
                    .accessibilityLabel("Close support case")
            }
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("Done") { replyFocused = false }
            }
        }
        .confirmationDialog(
            "Resolve this case?",
            isPresented: $showResolveConfirmation,
            titleVisibility: .visible
        ) {
            Button("Mark resolved", role: .destructive) {
                Task { await transition(to: .resolved) }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The requester can reply later to reopen the case.")
        }
        .task { await initialize() }
        .task { await loadAssignmentControls() }
        .task { await watchAuthChanges() }
        .task(id: scenePhase) {
            guard scenePhase == .active else { return }
            await monitorSupportAccess(recheckCaseScope)
        }
        .onDisappear {
            caseAccessLost = true
            requestGeneration += 1
            resetAssignmentControls()
        }
        .onChange(of: scenePhase) { _, phase in
            guard phase == .active else { return }
            Task { await initialize() }
        }
        .preferredColorScheme(colorScheme(for: appearance))
    }

    private var caseContent: some View {
        VStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 15) {
                        caseHeader
                        if ticket.owner_review_state != .none {
                            ownerReviewPanel
                        }
                        if canManageAssignments {
                            assignmentPanel
                        }
                        if let loadError {
                            errorPanel(loadError)
                        }
                        messagesPanel
                        if let actorID, let identity = EmailAuthService.activeRecoveryIdentity,
                           identity.ownerID == actorID {
                            StaffSupportScreenshotView(
                                ticketID: ticket.ticket_id, identity: identity,
                                onAccessLost: closeCaseAfterAccessLoss
                            )
                            .id(identity)
                        }
                        if hasMoreMessages {
                            Button(isLoadingOlder ? "Loading messages…" : "Load earlier messages") {
                                Task { await loadMessages(before: messageCursor, append: true) }
                            }
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .foregroundStyle(accent)
                            .disabled(isLoading || isLoadingOlder)
                        }
                        if let notice {
                            Text(notice.text)
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(notice.isError ? errorInk : (dark ? CosignTheme.darkSuccessInk : CosignTheme.successInk))
                                .fixedSize(horizontal: false, vertical: true)
                                .accessibilityAddTraits(.updatesFrequently)
                        }
                        Color.clear.frame(height: 1).id("support-case-bottom")
                    }
                    .frame(maxWidth: 680, alignment: .leading)
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, CosignTheme.mobileContentInset)
                    .padding(.top, 14)
                    .padding(.bottom, 20)
                }
                .scrollIndicators(.hidden)
                .scrollDismissesKeyboard(.interactively)
                .onChange(of: replyFocused) { _, focused in
                    guard focused else { return }
                    withAnimation(.easeOut(duration: 0.2)) {
                        proxy.scrollTo("support-case-bottom", anchor: .bottom)
                    }
                }
            }
            replyComposer
        }
    }

    private var caseHeader: some View {
        VStack(alignment: .leading, spacing: 10) {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 5) {
                    Text(ticket.subject)
                        .font(.title3.weight(.bold))
                        .tracking(-0.2)
                        .foregroundStyle(ink)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityAddTraits(.isHeader)
                    Text(staffStatusTitle)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(ticket.status == .resolved ? muted : accent)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } else {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(ticket.subject)
                        .font(.title3.weight(.bold))
                        .tracking(-0.2)
                        .foregroundStyle(ink)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityAddTraits(.isHeader)
                    Spacer(minLength: 4)
                    Text(staffStatusTitle)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(ticket.status == .resolved ? muted : accent)
                        .fixedSize()
                }
            }
            Text("\(ticket.category.title) · \(ticket.requester_handle.map { "@\($0)" } ?? "Account unavailable") · \(StaffSupportQueueView.timestampLabel(ticket.created_at))")
                .font(.caption)
                .foregroundStyle(muted)
                .fixedSize(horizontal: false, vertical: true)
            Text("Client version: \(ticket.client_version ?? "Unavailable")")
                .font(.caption2)
                .foregroundStyle(muted)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(CosignTheme.controlBorder(isDark: dark), lineWidth: 1))
    }

    private var ownerReviewPanel: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(
                ticket.owner_review_state == .requested ? "Senior review requested" : "Senior review complete",
                systemImage: ticket.owner_review_state == .requested
                    ? "person.crop.circle.badge.questionmark" : "checkmark.seal"
            )
            .font(.headline)
            .foregroundStyle(accent)
            .accessibilityAddTraits(.isHeader)
            Text(ticket.owner_review_state == .requested
                ? "The requester asked for a closer look. Record the review after checking the case."
                : "This case has a completed senior review.")
                .font(.subheadline)
                .foregroundStyle(muted)
                .fixedSize(horizontal: false, vertical: true)
            if ownerReviewAttemptRestoreFailed {
                Label("A saved review update could not be restored. Reopen the case before trying again.", systemImage: "lock.trianglebadge.exclamationmark")
                    .font(.caption)
                    .foregroundStyle(errorInk)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if ticket.owner_review_state == .requested
                || pendingOwnerReview?.nextState == .reviewed {
                Button(ownerReviewButtonTitle) {
                    Task { await markOwnerReviewComplete() }
                }
                .font(.subheadline.weight(.bold))
                .frame(maxWidth: .infinity, minHeight: 44)
                .foregroundStyle(actionInk)
                .background(actionFill, in: Capsule())
                .disabled(isBusy || actorID == nil || ownerReviewAttemptRestoreFailed)
                .accessibilityIdentifier("staff.support.owner-review.complete")
                .accessibilityHint("Records that the requested senior review is complete")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous)
            .strokeBorder(CosignTheme.controlBorder(isDark: dark), lineWidth: 1))
    }

    private var ownerReviewButtonTitle: String {
        if isBusy { return "Saving review…" }
        if pendingOwnerReview != nil { return "Retry review update" }
        return "Mark review complete"
    }

    private var assignmentPanel: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack(spacing: 8) {
                Image(systemName: "person.crop.circle.badge.checkmark")
                    .foregroundStyle(accent)
                    .accessibilityHidden(true)
                Text("Case assignment")
                    .font(.headline)
                    .foregroundStyle(ink)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                if isLoadingAssignmentControls { ProgressView().tint(accent) }
            }
            Text("Assigned reviewers and staff access managers can open and reply to this case.")
                .font(.caption)
                .foregroundStyle(muted)
                .fixedSize(horizontal: false, vertical: true)
            Picker("Assigned support teammate", selection: $selectedAssigneeUserID) {
                Text("Unassigned").tag(Optional<UUID>.none)
                if let selectedAssigneeUserID,
                   !assignmentMembers.contains(where: { $0.user_id == selectedAssigneeUserID }) {
                    Text("Teammate unavailable").tag(Optional(selectedAssigneeUserID))
                }
                ForEach(assignmentMembers) { member in
                    Text(member.email).tag(Optional(member.user_id))
                }
            }
            .pickerStyle(.menu)
            .disabled(assignmentState == nil || pendingAssignment != nil
                || isLoadingAssignmentControls || isSavingAssignment)
            .accessibilityLabel("Assigned support teammate")
            .accessibilityIdentifier("staff.support.assignment.picker")
            if assignmentState == nil && !isLoadingAssignmentControls {
                Button("Reload assignment") {
                    Task { await loadAssignmentControls() }
                }
            }
            if assignmentMembers.isEmpty && !isLoadingAssignmentControls {
                Text("Grant Support cases access to a staff account before assigning cases.")
                    .font(.caption)
                    .foregroundStyle(muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let assignmentError {
                Label(assignmentError, systemImage: "exclamationmark.circle")
                    .font(.caption)
                    .foregroundStyle(errorInk)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.updatesFrequently)
            }
            if let assignmentNotice {
                Label(assignmentNotice, systemImage: "checkmark.circle")
                    .font(.caption)
                    .foregroundStyle(dark ? CosignTheme.darkSuccessInk : CosignTheme.successInk)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.updatesFrequently)
            }
            Button(assignmentActionTitle) {
                Task { await saveAssignment() }
            }
            .font(.subheadline.weight(.bold))
            .frame(maxWidth: .infinity, minHeight: 44)
            .foregroundStyle(actionInk)
            .background(actionFill, in: Capsule())
            .disabled(!canSaveAssignment)
            .accessibilityIdentifier("staff.support.assignment.save")
            .accessibilityHint("Updates who can access and respond to this support case")
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous)
            .strokeBorder(CosignTheme.controlBorder(isDark: dark), lineWidth: 1))
    }

    @ViewBuilder
    private var messagesPanel: some View {
        if isLoading && messages.isEmpty {
            ProgressView("Loading conversation…")
                .tint(accent)
                .frame(maxWidth: .infinity, minHeight: 120)
                .accessibilityElement(children: .combine)
        } else if messages.isEmpty && loadError == nil {
            Text("No messages in this case yet.")
                .font(.subheadline)
                .foregroundStyle(muted)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(16)
                .background(surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        } else if !messages.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(messages.enumerated()), id: \.element.message_id) { index, message in
                    VStack(alignment: .leading, spacing: 5) {
                        HStack {
                            Text(message.author_role == .staff ? "Cosign Support" : ticket.requester_handle.map { "@\($0)" } ?? "Requester")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(message.author_role == .staff ? accent : muted)
                            Spacer()
                            Text(StaffSupportQueueView.timestampLabel(message.created_at))
                                .font(.caption2)
                                .foregroundStyle(muted)
                        }
                        Text(message.body)
                            .font(.subheadline)
                            .foregroundStyle(ink)
                            .fixedSize(horizontal: false, vertical: true)
                            .textSelection(.enabled)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(14)
                    if index < messages.count - 1 {
                        Rectangle().fill(CosignTheme.controlBorder(isDark: dark)).frame(height: 1)
                    }
                }
            }
            .background(surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(CosignTheme.controlBorder(isDark: dark), lineWidth: 1))
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
    }

    private var replyComposer: some View {
        VStack(alignment: .leading, spacing: 10) {
            if replyAttemptRestoreFailed || transitionAttemptRestoreFailed {
                Label("A saved request could not be restored securely. Refresh the case before continuing.", systemImage: "lock.trianglebadge.exclamationmark")
                    .font(.caption)
                    .foregroundStyle(errorInk)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if ticket.status == .resolved {
                Text("This case is resolved. The requester can reply to reopen it.")
                    .font(.subheadline)
                    .foregroundStyle(muted)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                TextEditor(text: replyText)
                    .frame(minHeight: stacksControls ? 92 : 72, maxHeight: 150)
                    .scrollContentBackground(.hidden)
                    .padding(8)
                    .background(canvas, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(CosignTheme.controlBorder(isDark: dark), lineWidth: 1))
                    .focused($replyFocused)
                    .disabled(isBusy || pendingReply != nil || actorID == nil || replyAttemptRestoreFailed)
                    .accessibilityLabel("Reply to requester")
                    .accessibilityHint("Up to 4,000 characters")
                    .overlay(alignment: .topLeading) {
                        if replyText.wrappedValue.isEmpty {
                            Text("Write a reply")
                                .font(.body)
                                .foregroundStyle(muted.opacity(0.8))
                                .padding(.horizontal, 13)
                                .padding(.vertical, 16)
                                .allowsHitTesting(false)
                        }
                    }
                actionRow
            }
        }
        .padding(.horizontal, CosignTheme.mobileContentInset)
        .padding(.top, 10)
        .padding(.bottom, 10)
        .cosignStickyActionBarSurface(isDark: dark)
    }

    @ViewBuilder
    private var actionRow: some View {
        if stacksControls {
            VStack(alignment: .leading, spacing: 9) {
                Text("\(replyText.wrappedValue.unicodeScalars.count)/4,000")
                    .font(.caption)
                    .foregroundStyle(muted)
                    .accessibilityLabel("Reply length")
                    .accessibilityValue("\(replyText.wrappedValue.unicodeScalars.count) of 4,000 characters")
                replyButton.frame(maxWidth: .infinity)
                if ticket.status != .resolved {
                    resolveButton.frame(maxWidth: .infinity)
                }
            }
        } else {
            HStack(spacing: 9) {
                resolveButton
                Spacer(minLength: 0)
                replyButton
            }
        }
    }

    private var replyButton: some View {
        Button(pendingReply == nil ? (isBusy ? "Sending…" : "Send reply") : (isBusy ? "Retrying…" : "Retry same reply")) {
            Task { await sendReply() }
        }
        .font(.subheadline.weight(.bold))
        .frame(minWidth: stacksControls ? 0 : 145, maxWidth: stacksControls ? .infinity : nil, minHeight: 46)
        .foregroundStyle(actionInk)
        .background(actionFill, in: Capsule())
        .disabled(isBusy || (pendingReply == nil && !canSendReply) || actorID == nil || replyAttemptRestoreFailed)
        .accessibilityHint(pendingReply == nil ? "Sends a reply and moves the case to waiting for requester" : "Retries the saved reply with the same request ID")
    }

    private var resolveButton: some View {
        Button(pendingTransition == nil ? "Resolve case" : "Retry resolution") {
            if pendingTransition != nil {
                Task { await transition(to: .resolved) }
            } else {
                showResolveConfirmation = true
            }
        }
        .font(.subheadline.weight(.semibold))
        .frame(minWidth: stacksControls ? 0 : 120, maxWidth: stacksControls ? .infinity : nil, minHeight: 46)
        .foregroundStyle(accent)
        .disabled(isBusy || actorID == nil || transitionAttemptRestoreFailed)
        .accessibilityHint("Marks the case resolved after confirmation")
    }

    private var canSendReply: Bool {
        (1...4000).contains(trimmedReply.unicodeScalars.count)
    }

    private func errorPanel(_ text: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(text, systemImage: "exclamationmark.circle")
                .font(.subheadline)
                .foregroundStyle(errorInk)
                .fixedSize(horizontal: false, vertical: true)
            Button(isLoading ? "Loading…" : "Retry") {
                Task { await loadMessages() }
            }
            .font(.subheadline.weight(.semibold))
            .frame(minHeight: 44)
            .foregroundStyle(accent)
            .disabled(isLoading || isLoadingOlder)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    @MainActor
    private func initialize() async {
        guard !caseAccessLost else { return }
        guard SupportTicketsAvailability.ready else {
            closeCaseAfterAccessLoss()
            return
        }
        guard let signedInID = currentUserID() else {
            closeCaseAfterAccessLoss()
            return
        }
        if signedInID != actorID {
            requestGeneration += 1
            messages = []
            actorID = signedInID
            pendingReply = nil
            pendingTransition = nil
            pendingOwnerReview = nil
            replyAttemptRestoreFailed = false
            transitionAttemptRestoreFailed = false
            ownerReviewAttemptRestoreFailed = false
            do {
                pendingReply = try SupportTicketAttemptStore.loadReply(
                    userID: signedInID, ticketID: ticket.ticket_id
                )
                pendingTransition = try SupportTicketAttemptStore.loadTransition(
                    userID: signedInID, ticketID: ticket.ticket_id
                )
                pendingOwnerReview = try SupportTicketAttemptStore.loadOwnerReview(
                    userID: signedInID, ticketID: ticket.ticket_id
                )
                draftReply = pendingReply?.body ?? ""
            } catch {
                replyAttemptRestoreFailed = true
                transitionAttemptRestoreFailed = true
                ownerReviewAttemptRestoreFailed = true
            }
        }
        await loadMessages()
    }

    @MainActor
    private func recheckCaseScope() async -> Bool {
        guard scenePhase == .active, !caseAccessLost else { return false }
        guard let actorID, currentUserID() == actorID else { return true }
        let generation = requestGeneration
        let scope: StaffSupportTicketScope?
        do {
            scope = try await SupportTicketsService.currentStaffTicketScope(
                ticketIDs: [ticket.ticket_id], expectedOwnerID: actorID
            )
        } catch SupportTicketServiceError.unavailable {
            guard caseScopeIsCurrent(generation, ownerID: actorID) else { return true }
            closeCaseAfterAccessLoss()
            return false
        } catch {
            return true
        }
        guard caseScopeIsCurrent(generation, ownerID: actorID) else { return true }
        guard let scope else { return false }
        guard scope.ticket_ids.contains(ticket.ticket_id) else {
            closeCaseAfterAccessLoss()
            return false
        }
        if !scope.can_manage_assignments, canManageAssignments || isLoadingAssignmentControls {
            resetAssignmentControls()
        }
        return true
    }

    private func caseScopeIsCurrent(_ generation: Int, ownerID: UUID) -> Bool {
        !Task.isCancelled && scenePhase == .active && !caseAccessLost && generation == requestGeneration
            && actorID == ownerID && currentUserID() == ownerID
    }

    @MainActor
    private func loadAssignmentControls() async {
        guard !isSavingAssignment else { return }
        guard !caseAccessLost, let expectedOwnerID = currentUserID(),
              let backendURL = CosignBackend.authBackendURL else {
            resetAssignmentControls()
            return
        }
        assignmentGeneration += 1
        isLoadingAssignmentControls = true
        assignmentError = nil
        let generation = assignmentGeneration
        defer {
            if generation == assignmentGeneration { isLoadingAssignmentControls = false }
        }
        do {
            let staff = try await CosignStaffAccessService.list(expectedOwnerID: expectedOwnerID)
            guard assignmentContextIsCurrent(generation, ownerID: expectedOwnerID) else { return }
            canManageAssignments = true
            assignmentMembers = staff.filter {
                $0.active && $0.capabilities.contains(CosignStaffCapability.supportTicketsReview.rawValue)
            }
            do {
                let state = try await CosignStaffAccessService.assignmentState(
                    ticketID: ticket.ticket_id, expectedOwnerID: expectedOwnerID
                )
                guard assignmentContextIsCurrent(generation, ownerID: expectedOwnerID) else { return }
                let pending = try SupportTicketAttemptStore.loadAssignment(
                    userID: expectedOwnerID, ticketID: ticket.ticket_id, backendURL: backendURL
                )
                assignmentState = state
                pendingAssignment = pending
                if let pending {
                    selectedAssigneeUserID = pending.assigneeUserID
                } else {
                    selectedAssigneeUserID = state.assignee_user_id
                }
            } catch {
                guard assignmentContextIsCurrent(generation, ownerID: expectedOwnerID) else { return }
                assignmentError = "Assignment details couldn’t be verified. Reload before changing access."
                assignmentState = nil
                selectedAssigneeUserID = nil
            }
        } catch {
            guard assignmentContextIsCurrent(generation, ownerID: expectedOwnerID) else { return }
            // This endpoint is manager-only. Regular staff keep the case view
            // without seeing a permission-management control.
            resetAssignmentControls()
        }
    }

    @MainActor
    private func saveAssignment() async {
        guard !caseAccessLost, canSaveAssignment, let assignmentState,
              let expectedOwnerID = actorID, currentUserID() == expectedOwnerID,
              let backendURL = CosignBackend.authBackendURL else { return }
        assignmentError = nil
        assignmentNotice = nil
        let attempt = pendingAssignment ?? StaffSupportAssignmentAttempt(
            ticketID: ticket.ticket_id, assigneeUserID: selectedAssigneeUserID,
            expectedRevision: assignmentState.revision, requestID: UUID()
        )
        do {
            try SupportTicketAttemptStore.saveAssignment(attempt, userID: expectedOwnerID, backendURL: backendURL)
        } catch {
            assignmentError = "The assignment couldn’t be saved securely for retry."
            return
        }
        pendingAssignment = attempt
        let generation = assignmentGeneration
        isSavingAssignment = true
        defer {
            if generation == assignmentGeneration { isSavingAssignment = false }
        }
        do {
            let result = try await CosignStaffAccessService.assign(attempt, expectedOwnerID: expectedOwnerID)
            guard assignmentContextIsCurrent(generation, ownerID: expectedOwnerID) else { return }
            self.assignmentState = result.state
            try SupportTicketAttemptStore.clearAssignment(
                userID: expectedOwnerID, ticketID: ticket.ticket_id, backendURL: backendURL
            )
            pendingAssignment = nil
            selectedAssigneeUserID = result.state.assignee_user_id
            if result.outcome == .changed {
                assignmentError = "The case assignment changed. Review the current teammate before making another change."
            } else if result.state.assignee_user_id != attempt.assigneeUserID {
                assignmentNotice = "Your update was recorded. The case assignment has since changed."
            } else {
                assignmentNotice = result.state.assignee_user_id == nil
                    ? "Case is now unassigned." : "Case assignment updated."
            }
        } catch StaffSupportAssignmentError.rejected {
            guard assignmentContextIsCurrent(generation, ownerID: expectedOwnerID) else { return }
            do {
                try SupportTicketAttemptStore.clearAssignment(
                    userID: expectedOwnerID, ticketID: ticket.ticket_id, backendURL: backendURL
                )
                pendingAssignment = nil
                self.assignmentState = nil
                selectedAssigneeUserID = nil
                assignmentError = "The assignment was rejected. Reload before choosing a teammate."
            } catch {
                assignmentError = "The saved update couldn’t be cleared. Retry the same update."
            }
        } catch {
            guard assignmentContextIsCurrent(generation, ownerID: expectedOwnerID) else { return }
            assignmentError = "The assignment couldn’t be confirmed. Retry to check the same request status."
            _ = await recheckCaseScope()
        }
    }

    private func assignmentContextIsCurrent(_ generation: Int, ownerID: UUID) -> Bool {
        !Task.isCancelled && !caseAccessLost && generation == assignmentGeneration
            && currentUserID() == ownerID
    }

    @MainActor
    private func resetAssignmentControls() {
        assignmentGeneration += 1
        assignmentMembers = []
        assignmentState = nil
        selectedAssigneeUserID = nil
        canManageAssignments = false
        isLoadingAssignmentControls = false
        isSavingAssignment = false
        pendingAssignment = nil
        assignmentError = nil
        assignmentNotice = nil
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
            closeCaseAfterAccessLoss()
            return
        }
    }

    @MainActor
    private func loadMessages(
        before nextCursor: SupportTicketMessageCursor? = nil,
        append: Bool = false
    ) async {
        guard !caseAccessLost, SupportTicketsAvailability.ready,
              let actorID, currentUserID() == actorID else {
            closeCaseAfterAccessLoss()
            return
        }
        requestGeneration += 1
        let request = requestGeneration
        defer {
            if request == requestGeneration {
                isLoading = false
                isLoadingOlder = false
            }
        }
        isLoading = !append
        isLoadingOlder = append
        loadError = nil
        do {
            let page = try await SupportTicketsService.messages(
                ticketID: ticket.ticket_id,
                expectedOwnerID: actorID,
                before: append ? nextCursor : nil
            )
            guard !Task.isCancelled, request == requestGeneration else { return }
            guard currentUserID() == actorID else {
                closeCaseAfterAccessLoss()
                return
            }
            if append {
                let existing = Set(messages.map(\.message_id))
                messages = page.items.filter { !existing.contains($0.message_id) } + messages
            } else {
                messages = page.items
            }
            messageCursor = page.nextCursor
            hasMoreMessages = page.hasMore
            loadError = nil
        } catch {
            guard !Task.isCancelled, request == requestGeneration else { return }
            guard currentUserID() == actorID else {
                closeCaseAfterAccessLoss()
                return
            }
            let serviceError = (error as? SupportTicketServiceError) ?? SupportTicketServiceError.mapped(error)
            guard !closeCaseIfAccessLost(serviceError) else { return }
            loadError = serviceError.userMessage
        }
    }

    @MainActor
    private func sendReply() async {
        guard !caseAccessLost, SupportTicketsAvailability.ready,
              !isBusy, let actorID, currentUserID() == actorID else { return }
        if pendingReply == nil,
           !SupportTicketMutationVersionPolicy.canAdvance(expectedVersion: ticket.version) {
            notice = ("This support case has reached its version limit and can’t accept another reply.", true)
            return
        }
        let attempt = pendingReply ?? SupportTicketReplyAttempt(
            ticketID: ticket.ticket_id,
            expectedVersion: ticket.version,
            requestID: UUID(),
            body: trimmedReply
        )
        do {
            try SupportTicketAttemptStore.saveReply(attempt, userID: actorID)
        } catch {
            notice = ("The reply couldn’t be saved securely for retry. Try again.", true)
            return
        }
        pendingReply = attempt
        draftReply = attempt.body
        isBusy = true
        defer { isBusy = false }
        notice = nil
        do {
            let result = try await SupportTicketsService.reply(
                attempt, expectedOwnerID: actorID
            )
            guard !caseAccessLost, currentUserID() == actorID else {
                closeCaseAfterAccessLoss()
                return
            }
            apply(result)
            messages.removeAll()
            await loadMessages()
            guard !caseAccessLost else { return }
            do {
                try SupportTicketAttemptStore.clearReply(userID: actorID, ticketID: ticket.ticket_id)
                pendingReply = nil
                draftReply = ""
                notice = ("Reply sent.", false)
            } catch {
                notice = ("Reply sent. Retry the same request to clear its saved status.", true)
            }
        } catch {
            guard !caseAccessLost else { return }
            guard currentUserID() == actorID else {
                closeCaseAfterAccessLoss()
                return
            }
            let serviceError = (error as? SupportTicketServiceError) ?? SupportTicketServiceError.mapped(error)
            guard !closeCaseIfAccessLost(serviceError) else { return }
            if serviceError.shouldDiscardAttempt {
                try? SupportTicketAttemptStore.clearReply(userID: actorID, ticketID: ticket.ticket_id)
                pendingReply = nil
                if serviceError == .conflict {
                    await loadMessages()
                }
            }
            guard !caseAccessLost else { return }
            notice = (serviceError.userMessage, true)
        }
    }

    @MainActor
    private func markOwnerReviewComplete() async {
        guard !caseAccessLost, SupportTicketsAvailability.ready,
              !isBusy, !ownerReviewAttemptRestoreFailed,
              let actorID, currentUserID() == actorID else { return }
        let attempt = pendingOwnerReview ?? SupportTicketOwnerReviewAttempt(
            ticketID: ticket.ticket_id,
            expectedVersion: ticket.version,
            nextState: .reviewed,
            requestID: UUID()
        )
        guard attempt.ticketID == ticket.ticket_id,
              attempt.nextState == .reviewed,
              pendingOwnerReview != nil || ticket.owner_review_state == .requested else { return }
        if pendingOwnerReview == nil, ticket.version >= Int(Int32.max) {
            notice = ("This case has reached the version limit for review updates.", true)
            return
        }
        do {
            try SupportTicketAttemptStore.saveOwnerReview(attempt, userID: actorID)
        } catch {
            notice = ("The review update couldn’t be saved securely. Try again.", true)
            return
        }
        pendingOwnerReview = attempt
        isBusy = true
        defer { isBusy = false }
        notice = nil
        do {
            let result = try await SupportTicketsService.transitionOwnerReview(
                attempt, expectedOwnerID: actorID
            )
            guard !caseAccessLost, currentUserID() == actorID else {
                closeCaseAfterAccessLoss()
                return
            }
            apply(result)
            do {
                try SupportTicketAttemptStore.clearOwnerReview(
                    userID: actorID, ticketID: ticket.ticket_id
                )
                pendingOwnerReview = nil
                notice = ("Senior review marked complete.", false)
            } catch {
                notice = ("Review confirmed. Retry the same update to clear its saved status.", true)
            }
        } catch {
            guard !caseAccessLost else { return }
            guard currentUserID() == actorID else {
                closeCaseAfterAccessLoss()
                return
            }
            let serviceError = (error as? SupportTicketServiceError) ?? SupportTicketServiceError.mapped(error)
            guard !closeCaseIfAccessLost(serviceError) else { return }
            if serviceError.shouldDiscardAttempt {
                do {
                    try SupportTicketAttemptStore.clearOwnerReview(
                        userID: actorID, ticketID: ticket.ticket_id
                    )
                    pendingOwnerReview = nil
                } catch {
                    notice = ("Couldn't clear the saved review update. Retry the same update to resolve it.", true)
                    return
                }
                if serviceError == .conflict { await initialize() }
            }
            guard !caseAccessLost else { return }
            notice = (serviceError.userMessage, true)
        }
    }

    @MainActor
    private func transition(to nextStatus: SupportTicketStatus) async {
        guard !caseAccessLost, SupportTicketsAvailability.ready,
              !isBusy, let actorID, currentUserID() == actorID else { return }
        if pendingTransition == nil,
           !SupportTicketMutationVersionPolicy.canAdvance(expectedVersion: ticket.version) {
            notice = ("This support case has reached its version limit and can’t change status.", true)
            return
        }
        let attempt = pendingTransition ?? SupportTicketTransitionAttempt(
            ticketID: ticket.ticket_id,
            expectedVersion: ticket.version,
            nextStatus: nextStatus,
            requestID: UUID()
        )
        do {
            try SupportTicketAttemptStore.saveTransition(attempt, userID: actorID)
        } catch {
            notice = ("The status change couldn’t be saved securely for retry.", true)
            return
        }
        pendingTransition = attempt
        isBusy = true
        defer { isBusy = false }
        notice = nil
        do {
            let result = try await SupportTicketsService.transition(
                attempt, expectedOwnerID: actorID
            )
            guard !caseAccessLost, currentUserID() == actorID else {
                closeCaseAfterAccessLoss()
                return
            }
            apply(result)
            do {
                try SupportTicketAttemptStore.clearTransition(userID: actorID, ticketID: ticket.ticket_id)
                pendingTransition = nil
                notice = ("Case resolved.", false)
            } catch {
                notice = ("Case resolved. Retry the same request to clear its saved status.", true)
            }
        } catch {
            guard !caseAccessLost else { return }
            guard currentUserID() == actorID else {
                closeCaseAfterAccessLoss()
                return
            }
            let serviceError = (error as? SupportTicketServiceError) ?? SupportTicketServiceError.mapped(error)
            guard !closeCaseIfAccessLost(serviceError) else { return }
            if serviceError.shouldDiscardAttempt {
                try? SupportTicketAttemptStore.clearTransition(userID: actorID, ticketID: ticket.ticket_id)
                pendingTransition = nil
                if serviceError == .conflict { await loadMessages() }
            }
            guard !caseAccessLost else { return }
            notice = (serviceError.userMessage, true)
        }
    }

    @MainActor
    private func apply(_ result: SupportTicketMutationResult) {
        ticket = SupportTicket(
            ticket_id: ticket.ticket_id,
            category: ticket.category,
            subject: ticket.subject,
            status: result.status,
            version: result.version,
            created_at: ticket.created_at,
            updated_at: result.updated_at,
            requester_handle: ticket.requester_handle,
            client_version: ticket.client_version,
            owner_review_state: result.owner_review_state ?? ticket.owner_review_state
        )
        onUpdated(ticket.ticket_id, result)
    }

    private func currentUserID() -> UUID? {
        do { return try CosignBackend.client.auth.currentSession?.user.id }
        catch { return nil }
    }

    @MainActor
    private func closeCaseAfterAccessLoss() {
        guard !caseAccessLost else { return }
        caseAccessLost = true
        requestGeneration += 1
        actorID = nil
        messages = []
        messageCursor = nil
        hasMoreMessages = false
        resetAssignmentControls()
        pendingReply = nil
        pendingTransition = nil
        pendingOwnerReview = nil
        replyAttemptRestoreFailed = false
        transitionAttemptRestoreFailed = false
        ownerReviewAttemptRestoreFailed = false
        draftReply = ""
        notice = nil
        loadError = nil
        isLoading = false
        isLoadingOlder = false
        isBusy = false
        replyFocused = false
        showResolveConfirmation = false
        onAccessLost(ticket.ticket_id)
        dismiss()
    }

    @MainActor
    private func closeCaseIfAccessLost(_ error: SupportTicketServiceError) -> Bool {
        guard error == .unavailable || error == .signedInAccountChanged else { return false }
        closeCaseAfterAccessLoss()
        return true
    }

    private func colorScheme(for value: CosignAppearance) -> ColorScheme? {
        switch value {
        case .light: .light
        case .dark: .dark
        case .system: nil
        }
    }
}

private struct StaffSupportScreenshotView: View {
    let ticketID: UUID
    let identity: EmailRecoverySessionPolicy.Identity
    let onAccessLost: () -> Void

    @Environment(\.scenePhase) private var scenePhase
    @State private var available = false
    @State private var request: UUID?
    @State private var screenshot: UIImage?
    @State private var status: String?

    var body: some View {
        Group {
            if scenePhase == .active, available {
                VStack(alignment: .leading, spacing: 6) {
                    if let screenshot {
                        Image(uiImage: screenshot)
                            .resizable().scaledToFit()
                            .frame(maxWidth: .infinity, maxHeight: 320)
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                            .accessibilityLabel("Screenshot shared with Support")
                        Button("Hide screenshot") { self.screenshot = nil }
                            .frame(minHeight: 44)
                    } else if request != nil {
                        ProgressView("Loading screenshot…")
                    } else {
                        Button("View shared screenshot") {
                            status = nil
                            request = UUID()
                        }
                        .frame(minHeight: 44)
                        .accessibilityIdentifier("staff.support.screenshot")
                    }
                    if let status {
                        Text(status).font(.footnote).foregroundStyle(.secondary)
                    }
                }
            }
        }
        .task(id: scenePhase) {
            guard scenePhase == .active else {
                available = false
                request = nil
                screenshot = nil
                status = nil
                return
            }
            let enabled = try? await SupportTicketsService.supportAttachmentsAvailable(expectedOwnerID: identity.ownerID)
            guard !Task.isCancelled, EmailAuthService.activeRecoveryIdentity == identity else { return }
            available = enabled == true
        }
        .task(id: request) { if let request { await loadScreenshot(request) } }
    }

    private func loadScreenshot(_ attempt: UUID) async {
        defer { if request == attempt { request = nil } }
        do {
            let data = try await SupportTicketsService.staffScreenshot(ticketID: ticketID, identity: identity)
            guard isCurrent(attempt) else { return }
            if let data {
                screenshot = try SupportTicketAttachmentImage.thumbnail(from: data)
            } else {
                status = "No screenshot was shared with this case."
            }
        } catch {
            guard isCurrent(attempt) else { return }
            if let failure = error as? SupportTicketServiceError,
               failure == .unavailable || failure == .signedInAccountChanged {
                onAccessLost()
            } else {
                status = "The screenshot couldn’t be loaded. Try again."
            }
        }
    }

    private func isCurrent(_ attempt: UUID) -> Bool {
        !Task.isCancelled && request == attempt && scenePhase == .active
            && EmailAuthService.activeRecoveryIdentity == identity
    }
}
