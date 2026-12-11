import SwiftUI
import Supabase

struct DealDeliverablesView: View {
    let dealID: UUID
    let role: DealDeliverableActorRole
    var standalone = false
    var initialDeliverableID: UUID? = nil
    var expectedOwnerID: UUID? = nil
    var creatorReviewNotice: CreatorDeliverableNoticeTarget? = nil
    var dealStage: CosignDealStage? = nil
    var onStageChange: ((CosignDealStage) -> Void)?
    var onPanelReady: (@MainActor () async -> Void)? = nil

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @FocusState private var focusedSubmissionFieldID: UUID?
    @AccessibilityFocusState(for: .voiceOver) private var focusedDeliverableID: UUID?
    @State private var items: [DealDeliverable] = []
    @State private var creatorInstallments: [UUID: [DealDeliverableInstallment]] = [:]
    @State private var brandCreatorPostLinks: [BrandDealCreatorPostLink] = []
    @State private var brandCreatorPostLinksLoaded = false
    @State private var brandCreatorPostLinksFailed = false
    @State private var drafts: [UUID: String] = [:]
    @State private var savedDraftIDs: Set<UUID> = []
    @State private var draftsRestoredFor: String?
    @State private var draftSaveTasks: [UUID: Task<Void, Never>] = [:]
    @State private var submissionValidationVisible: Set<UUID> = []
    @State private var feedback: [UUID: String] = [:]
    @State private var instructionsExpansionOverrides: [UUID: Bool] = [:]
    @State private var pending: DealDeliverableSubmissionAttempt?
    @State private var submissionConfirmed = false
    @State private var pendingReview: DealDeliverableReviewAttempt?
    @State private var reviewConfirmed = false
    @State private var userID: UUID?
    @State private var loadedDealID: UUID?
    @State private var loadedUserID: UUID?
    @State private var loadedSession: EmailRecoverySessionPolicy.Identity?
    @State private var creatorDealStage: CosignDealStage?
    @State private var refreshGeneration = 0
    @State private var contextGeneration = 0
    @State private var loading = true
    @State private var failed = false
    @State private var sessionUnavailable = false
    @State private var busyID: UUID?
    @State private var recoveryBlocked = false
    @State private var reviewRecoveryBlocked = false
    @State private var confirmingSubmissionDiscard = false
    @State private var notice: String?
    @State private var realtimeConnectionGeneration = 0
    @State private var realtimeListenerID: UUID?
    @State private var realtimeRefreshPending = false
    @State private var realtimeDebounceTask: Task<Void, Never>?

    private var dark: Bool { colorScheme == .dark }
    private var ink: Color { dark ? CosignTheme.darkInk : CosignTheme.ink }
    private var muted: Color { dark ? CosignTheme.darkMuted : CosignTheme.muted }
    private var surface: Color { dark ? CosignTheme.darkSurface : CosignTheme.softSurface }
    private var currentSessionIdentity: EmailRecoverySessionPolicy.Identity? {
        guard let session = EmailAuthService.activeRecoveryIdentity, session.sessionID != nil,
              DealDeliverableAccessPolicy.ownerForRoute(session.ownerID, expected: expectedOwnerID) != nil else {
            return nil
        }
        return session
    }
    private var currentSessionUserID: UUID? { currentSessionIdentity?.ownerID }
    private var notificationOwnerUnavailable: Bool {
        expectedOwnerID != nil && currentSessionUserID == nil
    }
    private var noticeReview: DealDeliverableReviewEvent? {
        guard role == .creator, let creatorReviewNotice,
              let expectedOwnerID, isCurrentOwnerContext(expectedOwnerID) else { return nil }
        return creatorReviewNotice.review(in: items, dealID: dealID)
    }
    private var initialFocusID: UUID? {
        guard let initialDeliverableID, items.contains(where: { $0.deliverable_id == initialDeliverableID }),
              creatorReviewNotice == nil || noticeReview != nil else { return nil }
        return initialDeliverableID
    }
    private var readyPanelSession: EmailRecoverySessionPolicy.Identity? {
        guard onPanelReady != nil, !loading, !failed, !sessionUnavailable,
              let loadedSession, isCurrentOwnerContext(loadedSession.ownerID) else { return nil }
        return loadedSession
    }
    private func isCurrentOwnerContext(_ expectedOwnerID: UUID) -> Bool {
        loadedDealID == dealID && loadedUserID == expectedOwnerID
            && userID == expectedOwnerID && currentSessionUserID == expectedOwnerID
            && loadedSession == currentSessionIdentity
    }
    private var nextCreatorDeliverableID: UUID? {
        guard role == .creator else { return nil }
        if let pending, items.contains(where: { $0.deliverable_id == pending.deliverableID }) {
            return pending.deliverableID
        }
        return items.first(where: { workflowIsOpen($0) && $0.state == .revisionRequested })?.deliverable_id
            ?? items.first(where: { workflowIsOpen($0) && $0.state == .notStarted })?.deliverable_id
    }
    private var activeDeliverableID: UUID? {
        if role == .creator { return nextCreatorDeliverableID }
        if let pendingReview,
           items.contains(where: { $0.deliverable_id == pendingReview.deliverableID }) {
            return pendingReview.deliverableID
        }
        return items.first(where: { workflowIsOpen($0) && $0.state == .inReview })?.deliverable_id
            ?? items.first(where: { workflowIsOpen($0) && canReview($0.state) })?.deliverable_id
    }
    private var knownDealStage: CosignDealStage? { creatorDealStage ?? dealStage }
    private func workflowIsOpen(_ item: DealDeliverable) -> Bool {
        DealDeliverableWorkflowPolicy.canStartWorkflowAction(
            serverAllowsWorkflow: item.workflow_open,
            dealStageRawValue: knownDealStage?.rawValue
        )
    }
    private var realtimeTaskKey: String {
        "\(dealID.uuidString):\(role.rawValue):\(expectedOwnerID?.uuidString ?? "current"):"
            + "\(scenePhase == .active ? "active" : "inactive")-\(realtimeConnectionGeneration)"
    }

    static func isEnabled(for role: DealDeliverableActorRole) -> Bool {
        CosignBackend.dealDeliverablesEnabled(role == .creator ? .creator : .brand)
    }

    var body: some View {
        let actionContext = contextGeneration
        Group {
            if notificationOwnerUnavailable || (loadedSession != nil && currentSessionIdentity == nil) {
                if standalone {
                    ScrollView {
                        signInRequiredState
                            .padding(.horizontal, 18)
                            .padding(.top, 18)
                    }
                }
            } else if let loadedSession, loadedSession != currentSessionIdentity {
                loadingState("Loading deliverables")
            } else if Self.isEnabled(for: role) {
                if standalone {
                    ScrollViewReader { proxy in
                        ScrollView { panel }
                            .scrollIndicators(.hidden)
                            .task(id: initialFocusID) {
                                guard let target = initialFocusID else { return }
                                do { try await Task.sleep(for: .milliseconds(150)) }
                                catch { return }
                                guard !Task.isCancelled, initialFocusID == target,
                                      !notificationOwnerUnavailable else { return }
                                let anchor: UnitPoint = creatorReviewNotice == nil ? .center : .top
                                if reduceMotion {
                                    proxy.scrollTo(target, anchor: anchor)
                                } else {
                                    withAnimation {
                                        proxy.scrollTo(target, anchor: anchor)
                                    }
                                }
                                focusedDeliverableID = target
                            }
                    }
                } else {
                    panel
                }
            } else if standalone {
                ScrollView {
                    unavailableStandaloneState
                        .padding(.horizontal, 18)
                        .padding(.top, 18)
                }
                .scrollIndicators(.hidden)
            }
        }
        .navigationTitle(standalone ? "Deliverables" : "")
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog(
            "Discard the saved link request?",
            isPresented: $confirmingSubmissionDiscard,
            titleVisibility: .visible
        ) {
            Button("Discard saved retry", role: .destructive) { discardSavedRetry(expectedContext: actionContext) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The request may already have been saved. A later submission could create another version.")
        }
        .task(id: realtimeTaskKey) {
            guard Self.isEnabled(for: role) else { return }
            await refreshWhileActive()
        }
        .task {
            guard Self.isEnabled(for: role) else { return }
            await watchAuthChanges()
        }
        .task(id: readyPanelSession) {
            guard let session = readyPanelSession else { return }
            await Task.yield()
            guard !Task.isCancelled, readyPanelSession == session else { return }
            await onPanelReady?()
        }
        .onChange(of: dealStage) { _, newStage in
            guard let newStage else { return }
            guard creatorDealStage != newStage else { return }
            creatorDealStage = newStage
            Task { await refresh() }
        }
        .onChange(of: scenePhase) { _, newPhase in
            if newPhase != .active {
                flushDrafts()
                creatorInstallments = [:]
            }
        }
        .onDisappear {
            flushDrafts()
            realtimeListenerID = nil
            realtimeDebounceTask?.cancel()
            realtimeDebounceTask = nil
            realtimeRefreshPending = false
        }
    }

    private var panel: some View {
        let actionContext = contextGeneration
        return VStack(alignment: .leading, spacing: 13) {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 4) {
                    panelTitle
                    refreshButton
                }
            } else {
                HStack(alignment: .firstTextBaseline) {
                    panelTitle
                    Spacer(minLength: 6)
                    refreshButton
                }
            }

            if let notice {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "info.circle")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(CosignTheme.selectionAccent(isDark: dark))
                        .accessibilityHidden(true)
                    Text(notice)
                        .font(.footnote)
                        .foregroundStyle(muted)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.vertical, 3)
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.updatesFrequently)
            }
            if role == .brand, brandCreatorPostLinksLoaded,
               !brandCreatorPostLinks.isEmpty {
                brandCreatorPostLinksSection
            } else if role == .brand, brandCreatorPostLinksFailed {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: "exclamationmark.circle")
                        .foregroundStyle(muted)
                    VStack(alignment: .leading, spacing: 5) {
                        Text("Creator-linked posts couldn’t load")
                            .font(.footnote.weight(.semibold)).foregroundStyle(ink)
                        Text("Refresh to check for verified social posts matched to this campaign.")
                            .font(.caption).foregroundStyle(muted)
                        Button("Try again") {
                            guard let userID else { return }
                            Task { await loadBrandCreatorPostLinks(
                                expectedUserID: userID,
                                expectedDealID: dealID,
                                expectedRequest: refreshGeneration,
                                expectedContext: contextGeneration
                            ) }
                        }
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(CosignTheme.purple)
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                }
                .padding(13)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
            if loading && (items.isEmpty || (creatorReviewNotice != nil && noticeReview == nil)) {
                loadingState("Loading deliverables")
            } else if sessionUnavailable {
                signInRequiredState
            } else if failed && (items.isEmpty || (creatorReviewNotice != nil && noticeReview == nil)) {
                VStack(alignment: .leading, spacing: 9) {
                    statePanel(
                        title: "Deliverables couldn’t load",
                        detail: "Try again to check the latest saved links and review status.",
                        symbol: "exclamationmark.circle"
                    )
                    Button("Try again") { Task { await refresh() } }
                        .buttonStyle(.borderedProminent).tint(CosignTheme.purple)
                        .frame(maxWidth: .infinity, minHeight: 46)
                        .accessibilityLabel("Retry loading deliverables")
                }
            } else if creatorReviewNotice != nil && noticeReview == nil {
                VStack(alignment: .leading, spacing: 9) {
                    statePanel(
                        title: "Review update unavailable",
                        detail: "This notification’s review couldn’t be found for this deliverable.",
                        symbol: "doc.text.magnifyingglass"
                    )
                    Button("Check again") { Task { await refresh() } }
                        .buttonStyle(.bordered).tint(CosignTheme.purple)
                        .frame(minHeight: 44)
                }
                .accessibilityIdentifier("creator-deliverable-notice-unavailable")
            } else {
                if loading && !items.isEmpty {
                    refreshStatus("Updating deliverables…", isError: false)
                } else if failed && !items.isEmpty {
                    refreshStatus("Couldn’t update. Showing the last loaded version.", isError: true)
                }
                if recoveryBlocked || reviewRecoveryBlocked {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(recoveryBlocked
                             ? "A saved link couldn’t be verified. Reload or discard it before submitting again."
                             : "A saved review couldn’t be verified. Reload or discard it before reviewing again.")
                            .font(.footnote).foregroundStyle(muted)
                        Button(recoveryBlocked ? "Discard saved retry" : "Discard saved review") {
                            if recoveryBlocked {
                                confirmingSubmissionDiscard = true
                            } else {
                                discardSavedReview(expectedContext: actionContext)
                            }
                        }
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(CosignTheme.purple)
                            .disabled(busyID != nil)
                    }
                }
                if items.isEmpty {
                    emptyState
                } else {
                    if let payment = creatorPaymentDisclosure {
                        paymentStatus(payment.title, detail: payment.detail)
                    }
                    if role == .creator, !loading {
                        creatorProgressSummary
                    } else if role == .brand, !loading, activeDeliverableID == nil,
                              items.contains(where: { workflowIsOpen($0) }) {
                        brandWaitingSummary
                    }
                    if items.contains(where: { !workflowIsOpen($0) && $0.state != .approved }) {
                        Text(workflowClosedMessage)
                            .font(.footnote).foregroundStyle(muted)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    VStack(spacing: 0) {
                        ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                            if index > 0 {
                                Divider().padding(.leading, 39)
                            }
                            itemCard(item)
                        }
                    }
                }
            }
        }
        .padding(standalone ? 16 : 0)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            if standalone || role == .brand {
                let shape = RoundedRectangle(cornerRadius: 17, style: .continuous)
                if dark {
                    shape.fill(surface)
                } else {
                    shape.fill(CosignTheme.contentGlassWash)
                }
            }
        }
        .overlay {
            if standalone || role == .brand {
                RoundedRectangle(cornerRadius: 17, style: .continuous).strokeBorder(
                    CosignTheme.contentBorderStyle(isDark: dark),
                    lineWidth: 1
                )
            }
        }
        .frame(maxWidth: CosignTheme.workspaceContentMaxWidth)
        .frame(maxWidth: .infinity)
        .padding(.vertical, standalone ? 18 : 0)
        .padding(.horizontal, standalone ? 18 : 0)
    }

    private var panelTitle: some View {
        VStack(alignment: .leading, spacing: 4) {
            if role == .brand {
                Text("Campaign review")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(CosignTheme.purple)
            }
            Text("Deliverables")
                .font(.title3.weight(.bold))
                .foregroundStyle(ink)
                .accessibilityAddTraits(.isHeader)
        }
    }

    private var signInRequiredState: some View {
        statePanel(
            title: "Sign in to view this deal",
            detail: "Sign in again with an account that has access to this deal.",
            symbol: "lock"
        )
    }

    private var unavailableStandaloneState: some View {
        VStack(alignment: .leading, spacing: 13) {
            panelTitle
            statePanel(
                title: "Deliverables are unavailable",
                detail: "This section isn’t available in this version of the app.",
                symbol: "lock"
            )
        }
        .frame(maxWidth: CosignTheme.workspaceContentMaxWidth, alignment: .leading)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private var refreshButton: some View {
        if !items.isEmpty || (!loading && !failed) {
            Button {
                Task { await refresh() }
            } label: {
                HStack(spacing: 6) {
                    if loading && !items.isEmpty {
                        ProgressView().controlSize(.small)
                    }
                    Text(loading && !items.isEmpty ? "Updating" :
                         failed && !items.isEmpty ? "Retry" : "Refresh")
                }
                .font(.footnote.weight(.semibold))
                .foregroundStyle(CosignTheme.purple)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(loading || busyID != nil)
            .accessibilityLabel(loading && !items.isEmpty
                ? "Updating deliverables"
                : failed && !items.isEmpty ? "Retry loading deliverables" : "Refresh deliverables")
            .accessibilityHint(loading && !items.isEmpty
                ? "An update is in progress"
                : failed && !items.isEmpty ? "Reloads the latest deliverables"
                    : "Reloads saved deliverables and their current status")
        }
    }

    private func itemCard(_ item: DealDeliverable) -> some View {
        let actionContext = contextGeneration
        let ownerContextIsCurrent = userID.map(isCurrentOwnerContext) ?? false
        let workflowOpen = workflowIsOpen(item)
        let isPending = pending?.deliverableID == item.deliverable_id
        let blockedByPending = pending != nil && !isPending
        let isPendingReview = pendingReview?.deliverableID == item.deliverable_id
        let blockedByPendingReview = pendingReview != nil && !isPendingReview
        let busy = busyID == item.deliverable_id
        let isActiveStep = item.deliverable_id == activeDeliverableID
        let revisionFeedbackCount = (feedback[item.deliverable_id] ?? "").unicodeScalars.count
        let latestRevision = item.review_history.last(where: {
            $0.event == "revision_requested"
        })
        let reviewFromNotice = item.deliverable_id == creatorReviewNotice?.deliverableID ? noticeReview : nil

        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 11) {
                Text(String(format: "%02d", item.item_position))
                    .font(.caption.monospacedDigit().weight(.semibold))
                    .foregroundStyle(isActiveStep ? CosignTheme.selectionAccent(isDark: dark) : muted)
                    .frame(width: dynamicTypeSize.isAccessibilitySize ? 44 : 28, alignment: .leading)
                    .accessibilityLabel("Deliverable \(item.item_position)")
                    .accessibilityHidden(true)
                deliverableHeading(item, isActiveStep: isActiveStep)
            }
            if let reviewFromNotice { noticeDecisionCard(reviewFromNotice) }
            if role == .creator, ownerContextIsCurrent, scenePhase == .active {
                ForEach(creatorInstallments[item.deliverable_id] ?? []) { installment in
                    Text("Installment \(installment.installment_sequence) of \(installment.installment_count) · Scheduled payment \(installment.dateLabel)")
                        .font(.footnote)
                        .foregroundStyle(muted)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("creator-deliverable-installment.\(item.deliverable_id.uuidString.lowercased()).\(installment.id)")
                }
            }
            if let instructions = item.instructions, !instructions.isEmpty {
                DisclosureGroup(
                    "Instructions",
                    isExpanded: instructionsExpansionBinding(for: item, isNext: isActiveStep)
                ) {
                    Text(instructions).font(.footnote).foregroundStyle(muted)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 5)
                }
                .font(.footnote.weight(.medium))
                .tint(CosignTheme.purple)
            }
            if role == .creator, item.state == .revisionRequested,
               latestRevision?.request_id != reviewFromNotice?.request_id,
               let latestFeedback = latestRevision?.feedback, !latestFeedback.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Changes requested").font(.caption.weight(.semibold)).foregroundStyle(ink)
                    Text(latestFeedback).font(.footnote).foregroundStyle(muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.leading, 10)
                .overlay(alignment: .leading) {
                    Capsule().fill(dark ? CosignTheme.darkWarningInk : CosignTheme.warningInk)
                        .frame(width: 2)
                }
            }
            submissionReceipt(item)

            if role == .brand {
                if isPendingReview {
                    VStack(alignment: .leading, spacing: 9) {
                        Text(reviewConfirmed
                             ? reviewSavedMessage(pendingReview?.action ?? .begin)
                             : reviewUnconfirmedMessage(pendingReview?.action ?? .begin))
                            .font(.footnote).foregroundStyle(muted)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityAddTraits(.updatesFrequently)
                        Button {
                            Task { await review(item, retry: true, expectedContext: actionContext) }
                        } label: {
                            actionLabel(busy ? "Checking…" :
                                        reviewConfirmed ? "Check saved review" : "Retry saved review",
                                        busy: busy)
                        }
                        .buttonStyle(.borderedProminent).tint(CosignTheme.purple)
                        .disabled(busyID != nil || !ownerContextIsCurrent)
                            .accessibilityHint("Checks or retries the saved review request")
                        Button("Discard saved review", role: .cancel) {
                            discardSavedReview(expectedContext: actionContext)
                        }
                        .buttonStyle(.plain)
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(muted)
                        .disabled(busyID != nil || !ownerContextIsCurrent)
                        .frame(minHeight: 44)
                    }
                } else if workflowOpen, canReview(item.state) {
                    Button {
                        Task { await review(item, action: .begin, expectedContext: actionContext) }
                    } label: {
                        actionLabel(busy ? "Opening review…" : "Review latest link", busy: busy)
                    }
                    .buttonStyle(.borderedProminent).tint(CosignTheme.purple)
                    .disabled(loading || failed || busyID != nil || !ownerContextIsCurrent
                        || blockedByPendingReview || reviewRecoveryBlocked)
                    .accessibilityHint("Opens the current link for review")
                } else if workflowOpen, item.state == .inReview {
                    TextField("Describe requested changes", text: binding(for: item, in: $feedback), axis: .vertical)
                        .lineLimit(3...5).textFieldStyle(.roundedBorder)
                        .accessibilityLabel("Revision feedback for \(item.title)")
                        .disabled(loading || failed || busyID != nil || !ownerContextIsCurrent
                            || blockedByPendingReview || reviewRecoveryBlocked)
                    Text("\(revisionFeedbackCount) of 2,000 characters")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(revisionFeedbackCount > 2_000
                            ? (dark ? CosignTheme.darkErrorInk : CosignTheme.errorInk) : muted)
                        .frame(maxWidth: .infinity, alignment: .trailing)
                        .accessibilityLabel("Revision feedback character count")
                        .accessibilityValue("\(revisionFeedbackCount) of 2,000")
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 9) {
                            approveButton(item, busy: busy, blocked: blockedByPendingReview || reviewRecoveryBlocked)
                            revisionButton(item, busy: busy, blocked: blockedByPendingReview || reviewRecoveryBlocked)
                        }
                        VStack(spacing: 9) {
                            approveButton(item, busy: busy, blocked: blockedByPendingReview || reviewRecoveryBlocked)
                            revisionButton(item, busy: busy, blocked: blockedByPendingReview || reviewRecoveryBlocked)
                        }
                    }
                }
            }

            if role == .creator,
               isPending || (workflowOpen && canSubmit(item.state)) {
                let link = submissionBinding(for: item)
                let draft = link.wrappedValue
                let linkIsValid = DealDeliverablesService.normalizedHTTPSLink(draft) != nil
                let showLinkError = !linkIsValid &&
                    (!draft.isEmpty || submissionValidationVisible.contains(item.deliverable_id))
                VStack(alignment: .leading, spacing: 9) {
                    if isActiveStep && !isPending {
                        Text(item.state == .revisionRequested
                             ? "Use the Brand’s notes, then submit an updated link."
                             : "Add an HTTPS link to send this work for review.")
                            .font(.caption)
                            .foregroundStyle(muted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    TextField(linkFieldTitle(item), text: link)
                        .keyboardType(.URL).textInputAutocapitalization(.never)
                        .autocorrectionDisabled().textFieldStyle(.roundedBorder)
                        .submitLabel(.go)
                        .focused($focusedSubmissionFieldID, equals: item.deliverable_id)
                        .accessibilityLabel("\(linkFieldTitle(item)) for \(item.title)")
                        .accessibilityHint(linkIsValid
                            ? "Valid HTTPS link. Submit to save a new version."
                            : "Enter a shareable HTTPS link of up to 2,048 characters.")
                        .onSubmit {
                            Task { await submit(item, retry: false, expectedContext: actionContext) }
                        }
                        .disabled(loading || busyID != nil || !ownerContextIsCurrent
                            || isPending || blockedByPending || recoveryBlocked)
                    if showLinkError {
                        Label(draft.isEmpty ? "Enter a shareable HTTPS link." : "Enter a valid HTTPS link.",
                              systemImage: "exclamationmark.circle")
                            .font(.caption)
                            .foregroundStyle(dark ? CosignTheme.darkErrorInk : CosignTheme.errorInk)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityElement(children: .combine)
                            .accessibilityAddTraits(.updatesFrequently)
                    }
                    if !isPending, savedDraftIDs.contains(item.deliverable_id), !draft.isEmpty {
                        Text("Draft saved on this device")
                            .font(.caption)
                            .foregroundStyle(muted)
                            .accessibilityLabel("Draft saved on this device")
                    }
                    if isPending {
                        VStack(alignment: .leading, spacing: 9) {
                            Text(submissionConfirmed
                                 ? "Submission saved. You can safely check it again."
                                 : "Submission status is still unclear.")
                                .font(.footnote).foregroundStyle(muted)
                                .fixedSize(horizontal: false, vertical: true)
                                .accessibilityAddTraits(.updatesFrequently)
                            Button {
                                Task { await submit(item, retry: true, expectedContext: actionContext) }
                            } label: {
                                actionLabel(busy ? "Checking…" :
                                            submissionConfirmed ? "Check saved submission" : "Retry link submission",
                                            busy: busy)
                            }
                            .buttonStyle(.borderedProminent).tint(CosignTheme.purple)
                            .disabled(loading || busyID != nil || !ownerContextIsCurrent)
                            .accessibilityHint(
                                "Checks the saved request without creating another submission"
                                    + ". Retry uses the same link."
                            )
                            Button("Discard saved retry", role: .cancel) {
                                confirmingSubmissionDiscard = true
                            }
                            .buttonStyle(.bordered)
                            .disabled(loading || busyID != nil || !ownerContextIsCurrent)
                            .frame(maxWidth: .infinity, minHeight: 46)
                        }
                    } else {
                        Button {
                            Task { await submit(item, retry: false, expectedContext: actionContext) }
                        } label: {
                            actionLabel(busy ? "Submitting…" : submitButtonTitle(item.state), busy: busy)
                        }
                        .buttonStyle(.borderedProminent).tint(CosignTheme.purple)
                        .disabled(loading || failed || busyID != nil || !ownerContextIsCurrent
                            || blockedByPending || recoveryBlocked || !linkIsValid)
                        .accessibilityHint(linkIsValid
                            ? "Saves the current HTTPS link as a new deliverable version"
                            : "Enter a valid HTTPS link before submitting")
                    }
                }
                .padding(.leading, 39)
                .padding(.top, 3)
            }
            if item.review_started_at != nil { history(item) }
        }
        .padding(.vertical, 14)
        .padding(.leading, isActiveStep ? 8 : 0)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .leading) {
            if isActiveStep {
                Capsule()
                    .fill(CosignTheme.selectionAccent(isDark: dark))
                    .frame(width: 2)
                    .padding(.vertical, 7)
                    .accessibilityHidden(true)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("\(role.rawValue)-deliverable-card.\(item.deliverable_id.uuidString.lowercased())")
        .id(item.deliverable_id)
    }

    @ViewBuilder private func deliverableHeading(
        _ item: DealDeliverable, isActiveStep: Bool
    ) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            deliverableTitle(item)
            Group {
                if dynamicTypeSize.isAccessibilitySize {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(alignment: .top, spacing: 7) {
                            Image(systemName: stateSymbol(item))
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(stateTint(item))
                                .accessibilityHidden(true)
                            Text(stateLabel(item))
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(stateTint(item))
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        if isActiveStep {
                            Text(activeStepLabel(for: item))
                                .font(.caption.weight(.medium))
                                .foregroundStyle(CosignTheme.selectionAccent(isDark: dark))
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        if item.current_version > 0 {
                            Text("v\(item.current_version)")
                                .font(.caption.monospacedDigit().weight(.medium))
                                .foregroundStyle(muted)
                                .accessibilityLabel("Version \(item.current_version)")
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    HStack(spacing: 7) {
                        Image(systemName: stateSymbol(item))
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(stateTint(item))
                            .accessibilityHidden(true)
                        Text(stateLabel(item))
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(stateTint(item))
                            .fixedSize(horizontal: false, vertical: true)
                        if isActiveStep {
                            Text("·")
                                .foregroundStyle(muted)
                                .accessibilityHidden(true)
                            Text(activeStepLabel(for: item))
                                .font(.caption.weight(.medium))
                                .foregroundStyle(CosignTheme.selectionAccent(isDark: dark))
                        }
                        Spacer(minLength: 4)
                        if item.current_version > 0 {
                            Text("v\(item.current_version)")
                                .font(.caption.monospacedDigit().weight(.medium))
                                .foregroundStyle(muted)
                                .accessibilityLabel("Version \(item.current_version)")
                        }
                    }
                }
            }
            .accessibilityElement(children: .combine)
        }
    }

    private func activeStepLabel(for item: DealDeliverable) -> String {
        if pending?.deliverableID == item.deliverable_id {
            return submissionConfirmed ? "Saved" : "Retry saved"
        }
        if pendingReview?.deliverableID == item.deliverable_id {
            return reviewConfirmed ? "Saved" : "Retry saved"
        }
        if role == .creator {
            return item.state == .revisionRequested ? "Resubmit next" : "Submit next"
        }
        return item.state == .inReview ? "Decision needed" : "Review next"
    }

    private func deliverableTitle(_ item: DealDeliverable) -> some View {
        Text(item.title)
            .font(.headline.weight(.semibold))
            .foregroundStyle(ink)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityAddTraits(.isHeader)
            .accessibilityFocused($focusedDeliverableID, equals: item.deliverable_id)
    }

    private func revisionButton(_ item: DealDeliverable, busy: Bool, blocked: Bool) -> some View {
        let actionContext = contextGeneration
        let value = feedback[item.deliverable_id] ?? ""
        let isEmpty = value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let exceedsLimit = value.unicodeScalars.count > 2_000
        return Button {
            Task { await review(item, action: .revision, expectedContext: actionContext) }
        } label: {
            actionLabel(busy ? "Sending…" : "Request changes", busy: busy)
        }
        .buttonStyle(.bordered)
        .disabled(loading || failed || busyID != nil || blocked || isEmpty || exceedsLimit
            || userID.map(isCurrentOwnerContext) != true)
        .accessibilityHint("Sends the written feedback to the Creator")
    }

    private func approveButton(_ item: DealDeliverable, busy: Bool, blocked: Bool) -> some View {
        let actionContext = contextGeneration
        return Button {
            Task { await review(item, action: .approve, expectedContext: actionContext) }
        } label: {
            actionLabel(busy ? "Saving…" : "Approve", busy: busy)
        }
        .buttonStyle(.borderedProminent).tint(CosignTheme.purple)
        .disabled(loading || failed || busyID != nil || blocked || userID.map(isCurrentOwnerContext) != true)
        .accessibilityHint("Approves the version currently under review")
    }

    private func actionLabel(_ title: String, busy: Bool) -> some View {
        HStack(spacing: 8) {
            if busy {
                ProgressView().controlSize(.small).tint(.white)
                    .accessibilityHidden(true)
            }
            Text(title)
        }
        .frame(maxWidth: .infinity, minHeight: 46)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
    }

    private func linkFieldTitle(_ item: DealDeliverable) -> String {
        if item.state == .revisionRequested { return "Updated version link" }
        return item.current_version == 0 ? "Submission link" : "Replacement link"
    }

    private func submissionReceipt(_ item: DealDeliverable) -> some View {
        Group {
            if let url = item.current_url,
               let safeURL = DealDeliverablesService.normalizedHTTPSLink(url)
                .flatMap({ URL(string: $0) }) {
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .center, spacing: 10) {
                        submissionReceiptDetails(item)
                        Spacer(minLength: 6)
                        currentLinkButton(safeURL)
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        submissionReceiptDetails(item)
                        currentLinkButton(safeURL)
                    }
                }
                .accessibilityElement(children: .contain)
            }
        }
    }

    private func submissionReceiptDetails(_ item: DealDeliverable) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("Submitted · v\(item.current_version)")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(ink)
            if let submittedAt = item.current_submitted_at,
               let date = DealDeliverablesService.dateLabel(submittedAt) {
                Text(date)
                    .font(.caption)
                    .foregroundStyle(muted)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private func currentLinkButton(_ url: URL) -> some View {
        Link(destination: url) {
            Label("Open link", systemImage: "arrow.up.right")
                .font(.footnote.weight(.semibold))
                .labelStyle(.titleAndIcon)
                .frame(minHeight: 44)
        }
        .tint(CosignTheme.purple)
        .accessibilityHint("Opens the current deliverable link in a browser")
    }

    private func submitButtonTitle(_ state: DealDeliverableState) -> String {
        switch state {
        case .notStarted: "Submit for review"
        case .revisionRequested: "Resubmit for review"
        case .submitted, .replacedPreReview, .inReview, .resubmitted, .approved:
            "Replace submission"
        }
    }

    private func noticeDecisionCard(_ event: DealDeliverableReviewEvent) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("From this notification")
                .font(.caption).foregroundStyle(muted)
            Text(reviewEventLabel(event))
                .font(.subheadline.weight(.semibold)).foregroundStyle(ink)
            if let feedback = event.feedback, !feedback.isEmpty {
                Text(feedback).font(.footnote).foregroundStyle(ink)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let date = DealDeliverablesService.dateLabel(event.occurred_at) {
                Text(date).font(.caption).foregroundStyle(muted)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(CosignTheme.selectionSurface(isDark: dark), in: RoundedRectangle(cornerRadius: 12))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("creator-deliverable-notice-decision-\(event.request_id.uuidString.lowercased())")
    }

    private func history(_ item: DealDeliverable) -> some View {
        DisclosureGroup("Version history") {
            VStack(alignment: .leading, spacing: 9) {
                ForEach(item.submission_history) { submission in
                    let submittedAt = DealDeliverablesService.dateLabel(submission.submitted_at) ?? "Date unavailable"
                    if dynamicTypeSize.isAccessibilitySize {
                        VStack(alignment: .leading, spacing: 2) {
                            historySubmissionLink(submission)
                            Text(submittedAt).font(.caption2).foregroundStyle(muted)
                        }
                    } else {
                        HStack {
                            historySubmissionLink(submission)
                            Spacer(minLength: 4)
                            Text(submittedAt).font(.caption2).foregroundStyle(muted)
                        }
                    }
                }
                ForEach(item.review_history) { event in
                    VStack(alignment: .leading, spacing: 3) {
                        Text(reviewEventLabel(event))
                            .font(.caption.weight(.semibold)).foregroundStyle(ink)
                        if let feedback = event.feedback, !feedback.isEmpty {
                            Text(feedback).font(.caption).foregroundStyle(muted)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Text(DealDeliverablesService.dateLabel(event.occurred_at) ?? "Date unavailable")
                            .font(.caption2).foregroundStyle(muted)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding(.top, 7)
        }
        .font(.footnote.weight(.semibold))
        .tint(CosignTheme.purple)
    }

    @ViewBuilder
    private func historySubmissionLink(_ submission: DealDeliverableSubmission) -> some View {
        if let url = URL(string: submission.url) {
            Link(destination: url) {
                Text("Open version \(submission.version)")
                    .font(.caption.weight(.semibold))
                    .frame(minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
            }
        } else {
            Text("Version \(submission.version)")
                .font(.caption.weight(.semibold))
                .frame(minHeight: 44, alignment: .leading)
        }
    }

    private func state(_ message: String) -> some View {
        Text(message).font(.footnote).foregroundStyle(muted)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 12)
            .padding(.horizontal, 4)
            .accessibilityElement(children: .combine)
    }

    private var emptyState: some View {
        let title = role == .creator ? "No deliverable links" : "No deliverables to review"
        return HStack(alignment: .top, spacing: 11) {
            Image(systemName: "checklist")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(CosignTheme.selectionAccent(isDark: dark))
                .frame(width: 36, height: 36)
                .background(CosignTheme.selectionSurface(isDark: dark), in: Circle())
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(ink)
                    .fixedSize(horizontal: false, vertical: true)
                Text(emptyStateDetail)
                    .font(.footnote)
                    .foregroundStyle(muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 10)
        .accessibilityElement(children: .combine)
    }

    private var emptyStateDetail: String {
        guard role == .creator else { return "There are no links to review." }
        guard let stage = creatorDealStage ?? dealStage else {
            return "Check the brief for the agreed way to submit your work."
        }
        return switch stage {
        case .acceptedOrOutreach, .contractPending:
            "Check the brief for the agreed way to submit your work."
        case .signedPreStart:
            "Submissions open when the Brand starts the deal."
        case .inProgress:
            "Check the brief for the agreed way to submit your work."
        case .creatorMarkedComplete:
            "The Brand is reviewing completion. Check the status above for updates."
        case .brandDispute:
            "Completion is under review. Check the status above for updates."
        case .approved, .paymentDue, .paymentInProgress, .completed:
            "This deal stage is closed to new link submissions."
        case .readOnlyArchive:
            "This deal is archived. Saved history remains available."
        }
    }

    private func loadingState(_ message: String) -> some View {
        HStack(spacing: 9) {
            ProgressView().controlSize(.small).accessibilityHidden(true)
            Text(message).font(.footnote.weight(.medium)).foregroundStyle(muted)
        }
        .frame(maxWidth: .infinity, minHeight: 50, alignment: .leading)
        .padding(.horizontal, 12)
        .background {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(dark ? CosignTheme.darkSoftSurface : CosignTheme.softSurface)
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.updatesFrequently)
    }

    private func statePanel(title: String, detail: String, symbol: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: symbol)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(dark ? CosignTheme.darkErrorInk : CosignTheme.errorInk)
                .frame(width: 34, height: 34)
                .background(
                    (dark ? CosignTheme.darkErrorInk : CosignTheme.errorInk).opacity(0.1),
                    in: Circle()
                )
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(ink)
                Text(detail)
                    .font(.footnote)
                    .foregroundStyle(muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            let shape = RoundedRectangle(cornerRadius: 13, style: .continuous)
            if dark {
                shape.fill(surface)
            } else {
                shape.fill(CosignTheme.contentGlassWash)
            }
        }
        .overlay {
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .strokeBorder(
                    CosignTheme.contentBorderStyle(isDark: dark),
                    lineWidth: 1
                )
        }
        .accessibilityElement(children: .combine)
    }

    private func refreshStatus(_ message: String, isError: Bool) -> some View {
        HStack(spacing: 8) {
            if isError {
                Image(systemName: "exclamationmark.triangle")
                    .accessibilityHidden(true)
            } else {
                ProgressView().controlSize(.small)
                    .accessibilityHidden(true)
            }
            Text(message)
                .font(.caption)
                .fixedSize(horizontal: false, vertical: true)
        }
        .foregroundStyle(isError
            ? (dark ? CosignTheme.darkErrorInk : CosignTheme.errorInk)
            : muted)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }

    private var creatorPaymentDisclosure: (title: String, detail: String)? {
        guard role == .creator, let stage = creatorDealStage ?? dealStage else { return nil }
        return switch stage {
        case .approved:
            ("Work approved", "Cosign payments aren’t available yet. Don’t arrange payment outside Cosign.")
        case .paymentDue:
            ("Payment due", "Cosign checkout isn’t available yet. Keep payment within Cosign and wait for checkout.")
        case .paymentInProgress:
            ("Payment marked in progress", "This older payment status isn’t verified by Cosign. New payments must use Cosign checkout.")
        case .completed:
            ("Deal completed", "Cosign does not verify whether the campaign payment was transferred.")
        case .acceptedOrOutreach, .contractPending, .signedPreStart, .inProgress,
             .creatorMarkedComplete, .brandDispute, .readOnlyArchive:
            nil
        }
    }

    private func paymentStatus(_ title: String, detail: String) -> some View {
        HStack(alignment: .top, spacing: 9) {
            Image(systemName: "creditcard")
                .font(.caption.weight(.semibold))
                .foregroundStyle(muted)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(ink)
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.leading, 10)
        .overlay(alignment: .leading) {
            Capsule().fill(muted.opacity(0.5)).frame(width: 2)
        }
        .accessibilityElement(children: .combine)
    }

    private var creatorProgressSummary: some View {
        let approved = items.filter { $0.state == .approved }.count
        let withBrandReview = items.filter {
            [.submitted, .replacedPreReview, .inReview, .resubmitted].contains($0.state)
        }.count
        let title = DealDeliverablePresentationPolicy.creatorProgressSummary(
            approvedCount: approved,
            totalCount: items.count,
            withBrandReviewCount: withBrandReview,
            hasNextAction: nextCreatorDeliverableID != nil
        )

        return VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(approved == items.count
                                 ? (dark ? CosignTheme.darkSuccessInk : CosignTheme.successInk)
                                 : muted)
                .fixedSize(horizontal: false, vertical: true)
            CosignProgressTrack(
                progress: items.isEmpty ? 0 : Double(approved) / Double(items.count),
                tint: dark ? CosignTheme.darkSuccessInk : CosignTheme.successInk,
                isDark: dark
            )
                .accessibilityLabel("Deliverables approved")
                .accessibilityValue("\(approved) of \(items.count)")
        }
        .padding(.vertical, 3)
    }

    private var brandWaitingSummary: some View {
        HStack(spacing: 8) {
            Image(systemName: "hourglass")
                .font(.caption.weight(.semibold))
                .foregroundStyle(muted)
                .accessibilityHidden(true)
            Text("Waiting for Creator links")
                .font(.caption.weight(.semibold))
                .foregroundStyle(muted)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, minHeight: 36, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.updatesFrequently)
    }

    private var workflowClosedMessage: String {
        guard let stage = creatorDealStage ?? dealStage else {
            return "Submissions open when the deal is in progress and the current contract is signed."
        }
        return switch stage {
        case .acceptedOrOutreach, .contractPending:
            role == .creator
                ? "Link submissions open after the contract is signed and the deal starts."
                : "Review opens after the contract is signed and the deal starts."
        case .signedPreStart:
            role == .creator
                ? "Link submissions open when the deal starts."
                : "Review opens when the deal starts."
        case .inProgress:
            "Actions are unavailable. Refresh to check the current contract and deal status."
        case .creatorMarkedComplete, .brandDispute:
            role == .creator
                ? "The Brand is reviewing the work. Link changes are paused."
                : "Completion review is in progress. Further review actions are paused."
        case .approved, .paymentDue, .paymentInProgress, .completed:
            role == .creator
                ? "The work is approved. Link submissions are closed."
                : "The work is approved. Review actions are closed."
        case .readOnlyArchive:
            "This deal is archived. Saved links and review history remain available."
        }
    }

    private func stateTint(_ item: DealDeliverable) -> Color {
        switch item.state {
        case .notStarted: muted
        case .revisionRequested: dark ? CosignTheme.darkWarningInk : CosignTheme.warningInk
        case .approved: dark ? CosignTheme.darkSuccessInk : CosignTheme.successInk
        case .submitted, .replacedPreReview, .inReview, .resubmitted:
            dark ? CosignTheme.darkAppearanceAccent : CosignTheme.purple
        }
    }

    private func stateLabel(_ item: DealDeliverable) -> String {
        switch item.state {
        case .notStarted: "Not submitted"
        case .submitted: "Awaiting Brand review"
        case .replacedPreReview: "Replacement submitted"
        case .inReview: "Brand reviewing v\(item.reviewed_version ?? item.current_version)"
        case .revisionRequested: "Changes requested"
        case .resubmitted: "Updated · awaiting review"
        case .approved: "Approved"
        }
    }

    private func stateSymbol(_ item: DealDeliverable) -> String {
        switch item.state {
        case .notStarted: "circle.dashed"
        case .submitted: "clock"
        case .replacedPreReview: "arrow.triangle.2.circlepath"
        case .inReview: "eye"
        case .revisionRequested: "arrow.uturn.backward"
        case .resubmitted: "clock"
        case .approved: "checkmark.seal.fill"
        }
    }

    private func reviewEventLabel(_ event: DealDeliverableReviewEvent) -> String {
        let name = switch event.event {
        case "review_started": "Review started"
        case "revision_requested": "Revision requested"
        default: "Approved"
        }
        return "\(name) · version \(event.version)"
    }

    private func canSubmit(_ state: DealDeliverableState) -> Bool {
        [.notStarted, .submitted, .replacedPreReview, .revisionRequested, .resubmitted]
            .contains(state)
    }

    private func canReview(_ state: DealDeliverableState) -> Bool {
        [.submitted, .replacedPreReview, .resubmitted].contains(state)
    }

    private func binding(
        for item: DealDeliverable, in values: Binding<[UUID: String]>
    ) -> Binding<String> {
        let inputContext = contextGeneration
        return Binding(
            get: { values.wrappedValue[item.deliverable_id] ?? "" },
            set: { value in
                guard inputContext == contextGeneration, let userID, isCurrentOwnerContext(userID) else { return }
                var current = values.wrappedValue
                current[item.deliverable_id] = value
                values.wrappedValue = current
            }
        )
    }

    private func submissionBinding(for item: DealDeliverable) -> Binding<String> {
        let inputContext = contextGeneration
        return Binding(
            get: {
                DealDeliverableDraftPolicy.displayedLink(
                    draft: drafts[item.deliverable_id], deliverableID: item.deliverable_id, pending: pending
                )
            },
            set: { value in
                guard pending == nil, inputContext == contextGeneration,
                      let userID, isCurrentOwnerContext(userID) else { return }
                var updated = drafts
                updated[item.deliverable_id] = value
                drafts = updated
                savedDraftIDs.remove(item.deliverable_id)
                scheduleDraftSave(value, deliverableID: item.deliverable_id)
            }
        )
    }

    @MainActor private func scheduleDraftSave(_ value: String, deliverableID: UUID) {
        draftSaveTasks[deliverableID]?.cancel()
        guard DealDeliverableDraftPolicy.shouldPersist(
            isCreator: role == .creator,
            contextLoaded: loadedDealID == dealID && loadedUserID == userID,
            hasPendingSubmission: pending != nil,
            isBusy: busyID != nil || loading
        ), let ownerID = userID,
           DealDeliverableDraftPolicy.isValid(value) else { return }
        let inputContext = contextGeneration

        draftSaveTasks[deliverableID] = Task { @MainActor in
            do {
                try await Task.sleep(nanoseconds: 350_000_000)
            } catch {
                return
            }
            guard !Task.isCancelled,
                  inputContext == contextGeneration, isCurrentOwnerContext(ownerID),
                  drafts[deliverableID] == value,
                  pending == nil, busyID == nil, !loading,
                  DealDeliverableDraftPolicy.shouldPersist(
                    isCreator: role == .creator, contextLoaded: true,
                    hasPendingSubmission: false, isBusy: false
                  ) else { return }
            do {
                try DealDeliverableDraftStore.save(
                    value, userID: ownerID, dealID: dealID,
                    deliverableID: deliverableID
                )
                if value.isEmpty {
                    savedDraftIDs.remove(deliverableID)
                } else {
                    savedDraftIDs.insert(deliverableID)
                }
            } catch {
                notice = "This link draft couldn’t be saved securely on this device."
            }
            draftSaveTasks[deliverableID] = nil
        }
    }

    @MainActor private func restoreDraftsIfNeeded(
        for latestItems: [DealDeliverable], ownerID: UUID
    ) {
        let key = DealDeliverableDraftPolicy.contextKey(userID: ownerID, dealID: dealID)
        guard DealDeliverableDraftPolicy.shouldRestore(
            isCreator: role == .creator, contextChanged: draftsRestoredFor != key
        ) else { return }

        var restored: [UUID: String] = [:]
        var saved = Set<UUID>()
        for item in latestItems {
            do {
                if let draft = try DealDeliverableDraftStore.load(
                    userID: ownerID, dealID: dealID,
                    deliverableID: item.deliverable_id
                ), !draft.isEmpty {
                    restored[item.deliverable_id] = draft
                    saved.insert(item.deliverable_id)
                }
            } catch {
                notice = "A saved link draft couldn’t be restored from this device."
            }
        }
        drafts = restored
        savedDraftIDs = saved
        draftsRestoredFor = key
    }

    @MainActor private func flushDrafts() {
        cancelDraftSaveTasks()
        guard DealDeliverableDraftPolicy.shouldPersist(
            isCreator: role == .creator,
            contextLoaded: loadedDealID != nil && loadedUserID != nil,
            hasPendingSubmission: pending != nil,
            isBusy: busyID != nil
        ), let ownerID = loadedUserID ?? userID,
           let ownerDealID = loadedDealID else { return }
        for (deliverableID, draft) in drafts where !savedDraftIDs.contains(deliverableID) {
            do {
                try DealDeliverableDraftStore.save(
                    draft, userID: ownerID, dealID: ownerDealID,
                    deliverableID: deliverableID
                )
                if draft.isEmpty {
                    savedDraftIDs.remove(deliverableID)
                } else {
                    savedDraftIDs.insert(deliverableID)
                }
            } catch {
                notice = "This link draft couldn’t be saved securely on this device."
            }
        }
    }

    @MainActor private func cancelDraftSaveTasks() {
        for task in draftSaveTasks.values { task.cancel() }
        draftSaveTasks = [:]
    }

    private func instructionsExpansionBinding(
        for item: DealDeliverable, isNext: Bool
    ) -> Binding<Bool> {
        Binding(
            get: {
                DealDeliverablePresentationPolicy.instructionsExpanded(
                    isNext: isNext,
                    userChoice: instructionsExpansionOverrides[item.deliverable_id]
                )
            },
            set: { instructionsExpansionOverrides[item.deliverable_id] = $0 }
        )
    }

    @MainActor private func refreshWhileActive() async {
        guard !notificationOwnerUnavailable, DealDeliverablesRealtimeRefreshPolicy.shouldListen(
            isSceneActive: scenePhase == .active,
            isCancelled: Task.isCancelled
        ) else { return }
        let listenerID = UUID()
        realtimeListenerID = listenerID
        defer {
            if realtimeListenerID == listenerID {
                realtimeListenerID = nil
                realtimeDebounceTask?.cancel()
                realtimeDebounceTask = nil
                realtimeRefreshPending = false
            }
        }

        await refresh()
        while !notificationOwnerUnavailable, DealDeliverablesRealtimeRefreshPolicy.shouldListen(
            isSceneActive: scenePhase == .active,
            isCancelled: Task.isCancelled
        ), realtimeListenerID == listenerID {
            guard let listenerSession = loadedSession, isCurrentOwnerContext(listenerSession.ownerID) else {
                guard await waitForRealtimeRetry() else { return }
                await refresh()
                continue
            }

            do {
                let authClient = try CosignBackend.client
                let authenticated = try await authClient.auth.session
                guard !Task.isCancelled, realtimeListenerID == listenerID else { return }
                guard EmailAuthService.recoveryIdentity(authenticated) == listenerSession,
                      currentSessionIdentity == listenerSession else {
                    await refresh()
                    continue
                }

                let ownerID = listenerSession.ownerID
                let client = try CosignBackend.privateRealtimeClient(expectedOwnerID: ownerID)
                guard currentSessionIdentity == listenerSession else { continue }
                let channel = client.channel(
                    InAppNotificationRealtimeContract.topic(for: ownerID)
                ) { config in
                    config.isPrivate = true
                }
                let updates = channel.broadcastStream(
                    event: InAppNotificationRealtimeContract.event
                )
                let reconnects = channel.statusChange
                let reconnectTask = Task { @MainActor in
                    var hasSubscribed = false
                    for await status in reconnects {
                        guard realtimeListenerID == listenerID,
                              DealDeliverablesRealtimeRefreshPolicy.shouldListen(
                            isSceneActive: scenePhase == .active,
                            isCancelled: Task.isCancelled
                        ) else { break }
                        if case .subscribed = status {
                            if hasSubscribed {
                                guard currentSessionIdentity == listenerSession else {
                                    break
                                }
                                scheduleRealtimeRefresh()
                            } else {
                                hasSubscribed = true
                            }
                            continue
                        }

                        guard case .unsubscribed = status, hasSubscribed else { continue }
                        do {
                            try await Task.sleep(
                                nanoseconds: DealDeliverablesRealtimeRefreshPolicy
                                    .realtimeReconnectGraceNanoseconds
                            )
                        } catch {
                            return
                        }
                        let stillUnsubscribed: Bool
                        if case .unsubscribed = channel.status {
                            stillUnsubscribed = true
                        } else {
                            stillUnsubscribed = false
                        }
                        guard DealDeliverablesRealtimeRefreshPolicy.shouldRecoverUnsubscribedChannel(
                            hasSubscribed: hasSubscribed,
                            isStillUnsubscribed: stillUnsubscribed,
                            isSceneActive: scenePhase == .active,
                            isCancelled: Task.isCancelled
                        ) else { continue }

                        guard realtimeListenerID == listenerID,
                              currentSessionIdentity == listenerSession else { break }

                        // Replacing this owner-scoped channel restarts the
                        // listener for the current deal. Its post-join read
                        // fills any status changes missed during disconnection.
                        await client.removeChannel(channel)
                        guard realtimeListenerID == listenerID, !Task.isCancelled,
                              currentSessionIdentity == listenerSession else { return }
                        realtimeConnectionGeneration += 1
                        return
                    }
                }
                let accessRecheckTask = Task { @MainActor in
                    guard role == .brand else { return }
                    while await waitForRealtimeRetry() {
                        guard realtimeListenerID == listenerID,
                              currentSessionIdentity == listenerSession else { return }
                        scheduleRealtimeRefresh()
                    }
                }

                do {
                    try await channel.subscribeWithError()
                    if realtimeListenerID == listenerID,
                       currentSessionIdentity == listenerSession,
                       DealDeliverablesRealtimeRefreshPolicy.shouldListen(
                        isSceneActive: scenePhase == .active,
                        isCancelled: Task.isCancelled
                    ) {
                        // Catch updates between the first read and joining.
                        scheduleRealtimeRefresh()
                        for await _ in updates {
                            guard realtimeListenerID == listenerID,
                                  currentSessionIdentity == listenerSession,
                                  DealDeliverablesRealtimeRefreshPolicy.shouldListen(
                                isSceneActive: scenePhase == .active,
                                isCancelled: Task.isCancelled
                            ) else { break }
                            scheduleRealtimeRefresh()
                        }
                    }
                } catch {
                    // Manual and foreground refresh remain available when
                    // Realtime is unavailable.
                }
                reconnectTask.cancel()
                accessRecheckTask.cancel()
                await client.removeChannel(channel)
            } catch {
                // Authentication and Realtime failures are retried below.
            }

            guard await waitForRealtimeRetry(), realtimeListenerID == listenerID else { return }
            scheduleRealtimeRefresh()
        }
    }

    @MainActor private func scheduleRealtimeRefresh() {
        realtimeRefreshPending = true
        realtimeDebounceTask?.cancel()
        realtimeDebounceTask = Task { @MainActor in
            do {
                try await Task.sleep(
                    nanoseconds: DealDeliverablesRealtimeRefreshPolicy.invalidationDebounceNanoseconds
                )
            } catch {
                return
            }
            guard !Task.isCancelled else { return }
            realtimeDebounceTask = nil
            await flushPendingRealtimeRefresh()
        }
    }

    @MainActor private func flushPendingRealtimeRefresh() async {
        guard realtimeRefreshPending,
              DealDeliverablesRealtimeRefreshPolicy.canRefresh(
                isSceneActive: scenePhase == .active,
                isCancelled: Task.isCancelled,
                isLoading: loading, isMutating: busyID != nil
              ) else { return }
        realtimeRefreshPending = false
        await refresh()
    }

    @MainActor private func waitForRealtimeRetry() async -> Bool {
        do {
            try await Task.sleep(
                nanoseconds: InAppNotificationRefreshPolicy.activeRefreshIntervalNanoseconds
            )
        } catch {
            return false
        }
        return DealDeliverablesRealtimeRefreshPolicy.shouldListen(
            isSceneActive: scenePhase == .active,
            isCancelled: Task.isCancelled
        )
    }

    @MainActor private func refresh() async {
        refreshGeneration += 1
        let request = refreshGeneration
        guard let requestSession = currentSessionIdentity else {
            clearAccessScopedState()
            sessionUnavailable = true
            loading = false
            failed = false
            return
        }
        if loadedDealID != dealID || loadedSession != requestSession {
            clearAccessScopedState()
        }
        let context = contextGeneration
        let actorID = requestSession.ownerID
        loading = true
        failed = false
        sessionUnavailable = false
        do {
            userID = actorID
            if role == .creator {
                do {
                    let savedSubmission = try DealDeliverableAttemptStore.load(
                        userID: actorID, dealID: dealID
                    )
                    if pending != savedSubmission { submissionConfirmed = false }
                    pending = savedSubmission
                    recoveryBlocked = false
                } catch {
                    pending = nil
                    submissionConfirmed = false
                    recoveryBlocked = true
                }
            } else {
                do {
                    pendingReview = try DealDeliverableReviewAttemptStore.load(
                        userID: actorID, dealID: dealID
                    )
                    reviewConfirmed = false
                    reviewRecoveryBlocked = false
                } catch {
                    pendingReview = nil
                    reviewRecoveryBlocked = true
                }
            }
            if role == .creator, busyID == nil, let savedSubmission = pending {
                let confirmed: Bool
                do {
                    confirmed = try await DealDeliverablesService.hasSubmissionReceipt(
                        savedSubmission, expectedUserID: actorID, expectedSession: requestSession
                    )
                } catch {
                    guard request == refreshGeneration, context == contextGeneration,
                          !Task.isCancelled, currentSessionIdentity == requestSession else { return }
                    if hideDeliverablesAfterAccessDenial(error) { return }
                    // The current history can still confirm a saved link.
                    confirmed = false
                }
                guard request == refreshGeneration, context == contextGeneration,
                      !Task.isCancelled, currentSessionIdentity == requestSession else { return }
                if confirmed, pending == savedSubmission {
                    finalizeConfirmedSubmission(
                        savedSubmission, userID: actorID, successMessage: "Link submission saved."
                    )
                }
            }
            if busyID == nil, let savedReview = pendingReview {
                // A smaller receipt can confirm a saved decision even if the
                // current review history takes longer to load.
                let confirmed: Bool
                do {
                    confirmed = try await DealDeliverablesService.hasReviewReceipt(
                        savedReview, expectedUserID: actorID, expectedSession: requestSession
                    )
                } catch {
                    guard request == refreshGeneration, context == contextGeneration,
                          !Task.isCancelled, currentSessionIdentity == requestSession else { return }
                    if hideDeliverablesAfterAccessDenial(error) { return }
                    // A temporary receipt error still permits the normal history read.
                    confirmed = false
                }
                guard request == refreshGeneration, context == contextGeneration,
                      !Task.isCancelled, currentSessionIdentity == requestSession else { return }
                if confirmed, pendingReview == savedReview {
                    finalizeConfirmedReview(savedReview, userID: actorID)
                }
            }
            let latestItems = try await DealDeliverablesService.list(
                dealID: dealID, expectedUserID: actorID, expectedSession: requestSession
            )
            guard request == refreshGeneration, context == contextGeneration else { return }
            guard !Task.isCancelled, currentSessionIdentity == requestSession else { return }
            restoreDraftsIfNeeded(for: latestItems, ownerID: actorID)
            items = latestItems
            loadedDealID = dealID
            loadedUserID = actorID
            loadedSession = requestSession
            let loadedContext = context
            if role == .brand {
                Task { @MainActor in
                    await loadBrandCreatorPostLinks(
                        expectedUserID: actorID,
                        expectedDealID: dealID,
                        expectedRequest: request,
                        expectedContext: loadedContext
                    )
                }
            } else if !latestItems.isEmpty {
                Task { @MainActor in
                    await loadCreatorInstallments(
                        dealID: dealID, ownerID: actorID, deliverableIDs: Set(latestItems.map(\.id)),
                        generation: request, context: loadedContext
                    )
                }
            } else {
                creatorInstallments = [:]
            }
            if let pending, DealDeliverablesService.confirms(
                pending, in: latestItems, acknowledgedMutation: submissionConfirmed
            ) {
                finalizeConfirmedSubmission(
                    pending, userID: actorID, successMessage: "Link submission saved."
                )
            }
            if let pendingReview, DealDeliverablesService.confirms(pendingReview, in: latestItems) {
                reviewConfirmed = true
                finalizeConfirmedReview(pendingReview, userID: actorID)
            }
            loading = false
            if let pending, !items.contains(where: {
                $0.deliverable_id == pending.deliverableID
            }) { recoveryBlocked = true }
            if let pendingReview, !items.contains(where: {
                $0.deliverable_id == pendingReview.deliverableID
            }) { reviewRecoveryBlocked = true }
            if role == .creator {
                do {
                    let workspace = try await CreatorDealWorkspaceService.load(
                        dealID: dealID, expectedOwnerID: actorID
                    )
                    guard request == refreshGeneration, context == contextGeneration,
                          !Task.isCancelled, currentSessionIdentity == requestSession else { return }
                    if let latestStage = workspace?.deal_stage {
                        creatorDealStage = latestStage
                        if latestStage != dealStage { onStageChange?(latestStage) }
                    } else {
                        creatorDealStage = nil
                    }
                } catch {
                    guard request == refreshGeneration, context == contextGeneration,
                          !Task.isCancelled, currentSessionIdentity == requestSession else { return }
                    if case CreatorDealWorkspaceError.accountChanged = error {
                        clearAccessScopedState()
                        loading = true
                        failed = false
                        await refresh()
                        return
                    }
                    creatorDealStage = nil
                }
            }
            await flushPendingRealtimeRefresh()
        } catch {
            guard request == refreshGeneration, context == contextGeneration,
                  !Task.isCancelled, currentSessionIdentity == requestSession else { return }
            if hideDeliverablesAfterAccessDenial(error) { return }
            failed = true
            loading = false
            await flushPendingRealtimeRefresh()
        }
    }

    @MainActor private func watchAuthChanges() async {
        guard let client = try? CosignBackend.client else { return }
        var observed = currentSessionIdentity
        for await _ in client.auth.authStateChanges {
            guard !Task.isCancelled else { return }
            let nextSession = currentSessionIdentity
            let loadedSessionChanged = loadedSession != nil && loadedSession != nextSession
            guard observed != nextSession || loadedSessionChanged else { continue }
            observed = nextSession
            refreshGeneration += 1
            clearAccessScopedState()
            sessionUnavailable = nextSession == nil
            loading = nextSession != nil
            failed = false
            // Restart the existing refresh and private channel from the replacement session.
            realtimeConnectionGeneration += 1
        }
    }

    @MainActor private func clearAccessScopedState() {
        flushDrafts()
        cancelDraftSaveTasks()
        contextGeneration += 1
        items = []
        creatorInstallments = [:]
        brandCreatorPostLinks = []
        brandCreatorPostLinksLoaded = false
        brandCreatorPostLinksFailed = false
        drafts = [:]
        savedDraftIDs = []
        draftsRestoredFor = nil
        submissionValidationVisible = []
        feedback = [:]
        instructionsExpansionOverrides = [:]
        pending = nil
        pendingReview = nil
        submissionConfirmed = false
        reviewConfirmed = false
        userID = nil
        loadedUserID = nil
        loadedSession = nil
        loadedDealID = nil
        sessionUnavailable = false
        creatorDealStage = nil
        busyID = nil
        recoveryBlocked = false
        reviewRecoveryBlocked = false
        confirmingSubmissionDiscard = false
        focusedSubmissionFieldID = nil
        notice = nil
    }

    @MainActor private func hideDeliverablesAfterAccessDenial(_ error: any Error) -> Bool {
        let code = (error as? PostgrestError)?.code
        guard DealDeliverableAccessPolicy.deniesAccess(code: code) else { return false }
        clearAccessScopedState()
        sessionUnavailable = code == "28000"
        loading = false
        failed = true
        return true
    }

    private var brandCreatorPostLinksSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Creator-linked \(brandCreatorPostLinks.first?.platformName ?? "campaign") posts")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(ink)
                .accessibilityAddTraits(.isHeader)
            ForEach(brandCreatorPostLinks) { link in
                if link.hasPost, let rawURL = link.provider_content_url,
                   let url = URL(string: rawURL) {
                    Group {
                        if dynamicTypeSize.isAccessibilitySize {
                            VStack(alignment: .leading, spacing: 8) {
                                creatorPostLinkDetails(link, url: url)
                                creatorPostTimingStatus(link)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        } else {
                            HStack(alignment: .top, spacing: 12) {
                                creatorPostLinkDetails(link, url: url)
                                Spacer(minLength: 8)
                                creatorPostTimingStatus(link)
                            }
                        }
                    }
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                } else {
                    Text("No \(link.platformName) posts have been matched to this campaign yet.")
                        .font(.footnote).foregroundStyle(muted)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(12)
                        .background(surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(dark ? CosignTheme.darkSoftSurface : CosignTheme.contentGlassWash,
                    in: RoundedRectangle(cornerRadius: 15, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 15, style: .continuous).strokeBorder(
            CosignTheme.contentBorderStyle(isDark: dark), lineWidth: 1
        ))
    }

    private func creatorPostLinkDetails(
        _ link: BrandDealCreatorPostLink,
        url: URL
    ) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Link("Open verified \(link.platformName) post", destination: url)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(CosignTheme.purple)
                .fixedSize(horizontal: false, vertical: true)
                .frame(
                    maxWidth: dynamicTypeSize.isAccessibilitySize ? .infinity : nil,
                    minHeight: 44,
                    alignment: .leading
                )
                .contentShape(Rectangle())
            if let published = link.publishedDate {
                Text("Published \(published.formatted(date: .abbreviated, time: .shortened))")
                    .font(.caption).foregroundStyle(muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let matched = link.linkedDate {
                Text("Matched \(matched.formatted(date: .abbreviated, time: .shortened))")
                    .font(.caption).foregroundStyle(muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func creatorPostTimingStatus(_ link: BrandDealCreatorPostLink) -> some View {
        Text(link.is_late ? "Late" : "On time")
            .font(.caption.weight(.semibold))
            .foregroundStyle(link.is_late
                ? (dark ? CosignTheme.darkWarningInk : CosignTheme.warningInk)
                : (dark ? CosignTheme.darkSuccessInk : CosignTheme.successInk))
            .fixedSize(horizontal: false, vertical: true)
    }

    @MainActor private func loadBrandCreatorPostLinks(
        expectedUserID: UUID,
        expectedDealID: UUID,
        expectedRequest: Int,
        expectedContext: Int
    ) async {
        guard role == .brand, expectedDealID == dealID,
              expectedRequest == refreshGeneration,
              expectedContext == contextGeneration,
              isCurrentOwnerContext(expectedUserID) else { return }
        do {
            let links = try await BrandDealCreatorPostLinksService.list(
                dealID: expectedDealID, expectedUserID: expectedUserID
            )
            guard expectedRequest == refreshGeneration,
                  expectedContext == contextGeneration,
                  isCurrentOwnerContext(expectedUserID) else { return }
            brandCreatorPostLinks = links
            brandCreatorPostLinksLoaded = true
            brandCreatorPostLinksFailed = false
        } catch {
            guard expectedRequest == refreshGeneration,
                  expectedContext == contextGeneration,
                  isCurrentOwnerContext(expectedUserID) else { return }
            let description = String(describing: error).lowercased()
            let endpointNotDeployed = description.contains("pgrst202")
                || (description.contains("list_brand_deal_creator_post_links")
                    && description.contains("schema cache"))
            brandCreatorPostLinks = []
            brandCreatorPostLinksLoaded = endpointNotDeployed
            brandCreatorPostLinksFailed = !endpointNotDeployed
        }
    }

    @MainActor private func loadCreatorInstallments(
        dealID requestedDealID: UUID, ownerID: UUID, deliverableIDs: Set<UUID>, generation: Int, context: Int
    ) async {
        guard role == .creator, dealID == requestedDealID, scenePhase == .active,
              generation == refreshGeneration, context == contextGeneration,
              let session = loadedSession, isCurrentOwnerContext(ownerID)
        else { return }
        let result = try? await DealDeliverablesService.creatorInstallmentAssignments(
            dealID: requestedDealID, expectedUserID: ownerID, deliverableIDs: deliverableIDs,
            expectedSession: session
        )
        guard !Task.isCancelled, scenePhase == .active, dealID == requestedDealID,
              generation == refreshGeneration, context == contextGeneration, isCurrentOwnerContext(ownerID)
        else { return }
        creatorInstallments = result ?? [:]
    }

    private func responseBelongsToCurrentView(
        generation: Int, dealID operationDealID: UUID, session: EmailRecoverySessionPolicy.Identity
    ) -> Bool {
        guard !Task.isCancelled, loadedSession == session, currentSessionIdentity == session else { return false }
        let activeSessionUserID = currentSessionUserID
        return DealDeliverableWorkflowPolicy.responseBelongsToCurrentContext(
            operationGeneration: generation,
            currentGeneration: contextGeneration,
            operationDealID: operationDealID,
            currentDealID: dealID,
            operationUserID: session.ownerID,
            currentUserID: userID,
            currentSessionUserID: activeSessionUserID
        )
    }

    @MainActor private func applySuccessfulHistoryRead(_ latestItems: [DealDeliverable]) {
        items = latestItems
        failed = false
    }

    @MainActor private func submit(_ item: DealDeliverable, retry: Bool, expectedContext: Int) async {
        guard busyID == nil, expectedContext == contextGeneration,
              let userID, let operationSession = loadedSession, isCurrentOwnerContext(userID) else { return }
        let operationContext = contextGeneration
        let operationDealID = dealID
        let operationUserID = userID
        if !retry {
            guard !loading, !failed, pending == nil, !recoveryBlocked,
                  workflowIsOpen(item), canSubmit(item.state),
                  let current = items.first(where: {
                      $0.deliverable_id == item.deliverable_id
                  }), current.current_version == item.current_version,
                  current.state == item.state, workflowIsOpen(current) else {
                notice = "Refresh this deliverable before submitting a link."
                return
            }
        }
        let attempt: DealDeliverableSubmissionAttempt
        if retry {
            guard !loading, let pending, pending.deliverableID == item.deliverable_id else { return }
            if submissionConfirmed {
                await refresh()
                return
            }
            attempt = pending
        } else {
            let raw = drafts[item.deliverable_id] ?? ""
            guard let url = DealDeliverablesService.normalizedHTTPSLink(raw) else {
                submissionValidationVisible.insert(item.deliverable_id)
                focusedSubmissionFieldID = item.deliverable_id
                return
            }
            submissionValidationVisible.remove(item.deliverable_id)
            attempt = DealDeliverableSubmissionAttempt(
                dealID: dealID, deliverableID: item.deliverable_id,
                expectedVersion: item.current_version, requestID: UUID(), url: url
            )
            flushDrafts()
            do {
                try DealDeliverableAttemptStore.save(attempt, userID: userID)
                pending = attempt
                submissionConfirmed = false
                recoveryBlocked = false
            } catch {
                notice = "The link retry could not be secured. Try again."
                return
            }
        }
        focusedSubmissionFieldID = nil
        busyID = item.deliverable_id
        notice = nil
        if retry {
            do {
                let confirmed = try await DealDeliverablesService.hasSubmissionReceipt(
                    attempt, expectedUserID: operationUserID, expectedSession: operationSession
                )
                guard responseBelongsToCurrentView(
                    generation: operationContext, dealID: operationDealID, session: operationSession
                ) else { return }
                guard pending == attempt else {
                    busyID = nil
                    await flushPendingRealtimeRefresh()
                    return
                }
                if confirmed {
                    finalizeConfirmedSubmission(
                        attempt, userID: operationUserID, successMessage: "Link submission saved."
                    )
                    busyID = nil
                    await refresh()
                    return
                }
            } catch {
                guard responseBelongsToCurrentView(
                    generation: operationContext, dealID: operationDealID, session: operationSession
                ) else { return }
                if hideDeliverablesAfterAccessDenial(error) { return }
                notice = "Couldn’t check the saved submission. Check again before sending another link."
                busyID = nil
                await flushPendingRealtimeRefresh()
                return
            }
        }
        do {
            _ = try await DealDeliverablesService.submit(
                attempt, expectedUserID: operationUserID, expectedSession: operationSession
            )
            guard responseBelongsToCurrentView(
                generation: operationContext, dealID: operationDealID, session: operationSession
            ) else { return }
            if role == .creator {
                Task {
                    guard currentSessionIdentity == operationSession else { return }
                    await ProductAnalyticsService.record(
                        .deliverableSubmitted,
                        at: .creatorDealDetail,
                        eventID: attempt.requestID,
                        expectedActorID: operationUserID
                    )
                }
            }
            // Keep the request until the current authorized projection can be loaded.
            submissionConfirmed = true
            do {
                let latestItems = try await DealDeliverablesService.list(
                    dealID: operationDealID, expectedUserID: operationUserID, expectedSession: operationSession
                )
                guard responseBelongsToCurrentView(
                    generation: operationContext, dealID: operationDealID, session: operationSession
                ) else { return }
                applySuccessfulHistoryRead(latestItems)
                if DealDeliverablesService.confirms(attempt, in: latestItems, acknowledgedMutation: true) {
                    finalizeConfirmedSubmission(
                        attempt, userID: userID, successMessage: "Link submission saved."
                    )
                } else {
                    pending = attempt
                    submissionConfirmed = true
                    notice = "Link saved. History is still updating. Check the saved submission to refresh it."
                }
            } catch {
                guard responseBelongsToCurrentView(
                    generation: operationContext, dealID: operationDealID, session: operationSession
                ) else { return }
                if hideDeliverablesAfterAccessDenial(error) { return }
                pending = attempt
                submissionConfirmed = true
                failed = true
                notice = "Link saved. History couldn’t refresh. Check the saved submission again."
            }
        } catch let error as DealDeliverablesError where error == .invalidInput {
            guard responseBelongsToCurrentView(
                generation: operationContext, dealID: operationDealID, session: operationSession
            ) else { return }
            if hideDeliverablesAfterAccessDenial(error) { return }
            submissionConfirmed = false
            _ = clearSubmissionAttempt(attempt, userID: userID)
            notice = "The submission details are invalid. Refresh this deliverable before trying again."
        } catch {
            guard responseBelongsToCurrentView(
                generation: operationContext, dealID: operationDealID, session: operationSession
            ) else { return }
            submissionConfirmed = false
            if let error = error as? PostgrestError,
               ["22023", "23505", "42501", "28000", "55000", "40001"]
                .contains(error.code) {
                _ = clearSubmissionAttempt(attempt, userID: userID)
                notice = error.code == "40001"
                    ? "This deliverable changed. Refresh it before trying again."
                    : "The submission was rejected. Refresh before starting a new link."
            } else {
                pending = attempt
                notice = "The result is uncertain. Check the saved submission before trying again."
                busyID = nil
                await refresh()
                return
            }
        }
        if responseBelongsToCurrentView(
            generation: operationContext, dealID: operationDealID, session: operationSession
        ) {
            busyID = nil
            await flushPendingRealtimeRefresh()
        }
    }

    @MainActor private func review(
        _ item: DealDeliverable,
        action: DealDeliverableReviewAction? = nil,
        retry: Bool = false,
        expectedContext: Int
    ) async {
        guard busyID == nil, expectedContext == contextGeneration,
              let userID, let operationSession = loadedSession, isCurrentOwnerContext(userID) else { return }
        let operationContext = contextGeneration
        let operationDealID = dealID
        let operationUserID = userID
        let attempt: DealDeliverableReviewAttempt
        if retry, let pendingReview,
           pendingReview.deliverableID == item.deliverable_id {
            attempt = pendingReview
        } else {
            guard pendingReview == nil, !reviewRecoveryBlocked,
                  let action else { return }
            guard !loading, !failed, workflowIsOpen(item),
                  let current = items.first(where: {
                      $0.deliverable_id == item.deliverable_id
                  }), current.current_version == item.current_version,
                  current.reviewed_version == item.reviewed_version,
                  current.state == item.state, workflowIsOpen(current),
                  (action == .begin ? canReview(current.state) : current.state == .inReview) else {
                notice = "Refresh this deliverable before reviewing it."
                return
            }
            let expectedVersion: Int
            switch action {
            case .begin:
                expectedVersion = item.current_version
            case .revision, .approve:
                guard let reviewedVersion = item.reviewed_version else {
                    notice = "Refresh this deliverable before reviewing it."
                    return
                }
                expectedVersion = reviewedVersion
            }
            guard expectedVersion > 0 else {
                notice = "Refresh this deliverable before reviewing it."
                return
            }
            let revisionFeedback: String?
            if action == .revision {
                let value = (feedback[item.deliverable_id] ?? "")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                guard !value.isEmpty, value.unicodeScalars.count <= 2_000 else {
                    notice = "Add feedback in 2,000 characters or fewer."
                    return
                }
                revisionFeedback = value
            } else {
                revisionFeedback = nil
            }
            attempt = DealDeliverableReviewAttempt(
                dealID: dealID, deliverableID: item.deliverable_id,
                expectedVersion: expectedVersion, requestID: UUID(),
                action: action, feedback: revisionFeedback
            )
            do {
                try DealDeliverableReviewAttemptStore.save(attempt, userID: userID)
                pendingReview = attempt
                reviewConfirmed = false
            } catch {
                notice = "The review couldn’t be secured for retry. Try again."
                return
            }
        }
        busyID = item.deliverable_id
        notice = nil
        if retry {
            do {
                let confirmed = try await DealDeliverablesService.hasReviewReceipt(
                    attempt, expectedUserID: operationUserID, expectedSession: operationSession
                )
                guard responseBelongsToCurrentView(
                    generation: operationContext, dealID: operationDealID, session: operationSession
                ) else { return }
                guard pendingReview == attempt else {
                    busyID = nil
                    await flushPendingRealtimeRefresh()
                    return
                }
                if confirmed {
                    finalizeConfirmedReview(attempt, userID: operationUserID)
                    busyID = nil
                    await refresh()
                    return
                }
            } catch {
                guard responseBelongsToCurrentView(
                    generation: operationContext, dealID: operationDealID, session: operationSession
                ) else { return }
                if hideDeliverablesAfterAccessDenial(error) { return }
                notice = "Couldn’t check the saved review. Check again to confirm its status."
                busyID = nil
                await flushPendingRealtimeRefresh()
                return
            }
        }
        do {
            let result = try await DealDeliverablesService.performReview(
                attempt, expectedUserID: operationUserID, expectedSession: operationSession
            )
            guard responseBelongsToCurrentView(
                generation: operationContext, dealID: operationDealID, session: operationSession
            ) else { return }
            reviewConfirmed = true
            do {
                let latestItems = try await DealDeliverablesService.list(
                    dealID: operationDealID, expectedUserID: operationUserID, expectedSession: operationSession
                )
                guard responseBelongsToCurrentView(
                    generation: operationContext, dealID: operationDealID, session: operationSession
                ) else { return }
                applySuccessfulHistoryRead(latestItems)
                if DealDeliverablesService.confirms(attempt, in: latestItems) {
                    recordReviewAnalyticsIfRelevant(
                        attempt, confirmedState: result.state, session: operationSession
                    )
                    finalizeConfirmedReview(attempt, userID: operationUserID)
                } else {
                    pendingReview = attempt
                    notice = "Review saved. History is still updating; check the saved review to retry safely."
                }
            } catch {
                guard responseBelongsToCurrentView(
                    generation: operationContext, dealID: operationDealID, session: operationSession
                ) else { return }
                if hideDeliverablesAfterAccessDenial(error) { return }
                pendingReview = attempt
                failed = true
                notice = "Review saved. History couldn’t refresh; retrying will check the same review safely."
            }
        } catch let error as DealDeliverablesError where error == .invalidInput {
            guard responseBelongsToCurrentView(
                generation: operationContext, dealID: operationDealID, session: operationSession
            ) else { return }
            reviewConfirmed = false
            do {
                try DealDeliverableReviewAttemptStore.clear(attempt, userID: operationUserID)
                pendingReview = nil
                reviewRecoveryBlocked = false
            } catch {
                // Keep the exact local request so it can be discarded safely.
            }
            notice = "The review details are invalid. Refresh this deliverable before trying again."
        } catch let error as PostgrestError
            where ["22023", "23505", "40001", "42501", "28000", "55000"]
                .contains(error.code) {
            guard responseBelongsToCurrentView(
                generation: operationContext, dealID: operationDealID, session: operationSession
            ) else { return }
            if hideDeliverablesAfterAccessDenial(error) { return }
            reviewConfirmed = false
            do {
                try DealDeliverableReviewAttemptStore.clear(attempt, userID: operationUserID)
                pendingReview = nil
            } catch {
                // Preserve the exact rejected attempt so it can still be discarded.
            }
            notice = error.code == "40001"
                ? "This deliverable changed. Refresh it before reviewing again."
                : "The review was rejected. Refresh before trying again."
            do {
                let latestItems = try await DealDeliverablesService.list(
                    dealID: operationDealID, expectedUserID: operationUserID, expectedSession: operationSession
                )
                guard responseBelongsToCurrentView(
                    generation: operationContext, dealID: operationDealID, session: operationSession
                ) else { return }
                applySuccessfulHistoryRead(latestItems)
            } catch {
                guard responseBelongsToCurrentView(
                    generation: operationContext, dealID: operationDealID, session: operationSession
                ) else { return }
                if hideDeliverablesAfterAccessDenial(error) { return }
                failed = true
            }
        } catch {
            guard responseBelongsToCurrentView(
                generation: operationContext, dealID: operationDealID, session: operationSession
            ) else { return }
            do {
                let latest = try await DealDeliverablesService.list(
                    dealID: operationDealID, expectedUserID: operationUserID, expectedSession: operationSession
                )
                guard responseBelongsToCurrentView(
                    generation: operationContext, dealID: operationDealID, session: operationSession
                ) else { return }
                applySuccessfulHistoryRead(latest)
                if DealDeliverablesService.confirms(attempt, in: latest) {
                    recordReviewAnalyticsIfRelevant(
                        attempt, confirmedState: attempt.action == .approve ? .approved : .revisionRequested,
                        session: operationSession
                    )
                    finalizeConfirmedReview(attempt, userID: userID)
                } else {
                    reviewConfirmed = false
                    pendingReview = attempt
                    notice = "Review result is uncertain. Retry the same review to confirm it."
                }
            } catch {
                guard responseBelongsToCurrentView(
                    generation: operationContext, dealID: operationDealID, session: operationSession
                ) else { return }
                if hideDeliverablesAfterAccessDenial(error) { return }
                reviewConfirmed = false
                pendingReview = attempt
                failed = true
                notice = "Review result is uncertain. Refresh before retrying the same review."
            }
        }
        if responseBelongsToCurrentView(
            generation: operationContext, dealID: operationDealID, session: operationSession
        ) {
            busyID = nil
            await flushPendingRealtimeRefresh()
        }
    }

    @MainActor private func recordReviewAnalyticsIfRelevant(
        _ attempt: DealDeliverableReviewAttempt,
        confirmedState: DealDeliverableState,
        session: EmailRecoverySessionPolicy.Identity
    ) {
        guard role == .brand else { return }
        let event: ProductAnalyticsEventName
        switch attempt.action {
        case .begin:
            return
        case .approve:
            guard confirmedState == .approved else { return }
            event = .deliverableApproved
        case .revision:
            guard confirmedState == .revisionRequested else { return }
            event = .deliverableRevisionRequested
        }
        Task {
            guard currentSessionIdentity == session else { return }
            await ProductAnalyticsService.record(
                event, at: .brandDealMessages,
                eventID: attempt.requestID, expectedActorID: session.ownerID
            )
        }
    }

    @MainActor private func discardSavedReview(expectedContext: Int) {
        guard expectedContext == contextGeneration, !loading, busyID == nil,
              let userID, isCurrentOwnerContext(userID) else { return }
        do {
            if let pendingReview {
                try DealDeliverableReviewAttemptStore.clear(pendingReview, userID: userID)
            } else {
                try DealDeliverableReviewAttemptStore.discardUnrecoverable(
                    userID: userID, dealID: dealID
                )
            }
            pendingReview = nil
            reviewConfirmed = false
            reviewRecoveryBlocked = false
            notice = "Saved review discarded. Refresh before reviewing again."
            Task { await refresh() }
        } catch {
            notice = "Saved review couldn’t be discarded. Try again."
        }
    }

    @MainActor private func finalizeConfirmedReview(
        _ attempt: DealDeliverableReviewAttempt, userID: UUID
    ) {
        reviewConfirmed = true
        do {
            try DealDeliverableReviewAttemptStore.clear(attempt, userID: userID)
            pendingReview = nil
            reviewConfirmed = false
            reviewRecoveryBlocked = false
            if attempt.action == .revision,
               feedback[attempt.deliverableID]?.trimmingCharacters(in: .whitespacesAndNewlines) == attempt.feedback {
                feedback[attempt.deliverableID] = ""
            }
            notice = reviewSavedMessage(attempt.action)
        } catch {
            pendingReview = attempt
            notice = "Review saved. Retry once to clear its saved confirmation."
        }
    }

    @MainActor private func discardSavedRetry(expectedContext: Int) {
        guard expectedContext == contextGeneration, !loading, busyID == nil,
              let userID, isCurrentOwnerContext(userID) else { return }
        let discardedAttempt = pending
        do {
            if let discardedAttempt {
                try DealDeliverableAttemptStore.clear(discardedAttempt, userID: userID)
            } else {
                try DealDeliverableAttemptStore.discardUnrecoverable(
                    userID: userID, dealID: dealID
                )
            }
        } catch {
            notice = "Saved retry couldn’t be cleared. Try again."
            return
        }
        pending = nil
        submissionConfirmed = false
        recoveryBlocked = false
        if let discardedAttempt, drafts[discardedAttempt.deliverableID]?.isEmpty != false {
            do {
                let savedDraft = try DealDeliverableDraftStore.load(
                    userID: userID, dealID: dealID,
                    deliverableID: discardedAttempt.deliverableID
                )
                if savedDraft == nil {
                    try DealDeliverableDraftStore.save(
                        discardedAttempt.url, userID: userID, dealID: dealID,
                        deliverableID: discardedAttempt.deliverableID
                    )
                }
                drafts[discardedAttempt.deliverableID] = savedDraft ?? discardedAttempt.url
                savedDraftIDs.insert(discardedAttempt.deliverableID)
                notice = "Saved retry discarded. The link is back in your draft; refresh before resubmitting."
            } catch {
                drafts[discardedAttempt.deliverableID] = discardedAttempt.url
                notice = "Saved retry discarded. Its link couldn’t be saved as a draft on this device."
            }
        } else {
            notice = "Saved retry discarded. Refresh the saved state before a new submission."
        }
        Task { await refresh() }
    }

    @MainActor private func finalizeConfirmedSubmission(
        _ attempt: DealDeliverableSubmissionAttempt,
        userID: UUID,
        successMessage: String
    ) {
        guard pending == attempt else { return }
        do {
            let savedAttempt = try DealDeliverableAttemptStore.load(userID: userID, dealID: attempt.dealID)
            guard savedAttempt == attempt else {
                pending = savedAttempt
                submissionConfirmed = false
                return
            }
            let retainedDraft = try DealDeliverableDraftStore.clearSubmittedLink(attempt, userID: userID)
            let deliverableID = attempt.deliverableID
            let draft = drafts[deliverableID]
            if draft == nil || DealDeliverableDraftPolicy.matchesSubmittedLink(draft, submittedURL: attempt.url) {
                drafts[deliverableID] = retainedDraft
                if retainedDraft == nil {
                    savedDraftIDs.remove(deliverableID)
                } else {
                    savedDraftIDs.insert(deliverableID)
                }
            }
        } catch {
            pending = attempt
            submissionConfirmed = true
            notice = "Link saved, but this device couldn’t clear the old draft. Check the saved submission again."
            return
        }
        if clearSubmissionAttempt(attempt, userID: userID) {
            notice = successMessage
        } else {
            submissionConfirmed = true
            notice = "\(successMessage) Retry once to clear its saved confirmation."
        }
    }

    @MainActor private func clearSubmissionAttempt(
        _ attempt: DealDeliverableSubmissionAttempt, userID: UUID
    ) -> Bool {
        do {
            try DealDeliverableAttemptStore.clear(attempt, userID: userID)
            pending = nil
            submissionConfirmed = false
            confirmingSubmissionDiscard = false
            recoveryBlocked = false
            return true
        } catch {
            return false
        }
    }

    private func reviewSavedMessage(_ action: DealDeliverableReviewAction) -> String {
        return switch action {
        case .begin: "Review started for the current version."
        case .revision: "Revision feedback was sent."
        case .approve: "Deliverable approval was saved."
        }
    }

    private func reviewUnconfirmedMessage(_ action: DealDeliverableReviewAction) -> String {
        switch action {
        case .begin: "Review start wasn’t confirmed."
        case .revision: "The change request wasn’t confirmed."
        case .approve: "Approval wasn’t confirmed."
        }
    }

}
