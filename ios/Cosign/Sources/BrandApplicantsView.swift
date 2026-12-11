import SwiftUI
import Supabase

enum BrandApplicantsRealtimeRefreshPolicy {
    static let invalidationDebounceNanoseconds: UInt64 = 300_000_000
    static let reconnectIntervalNanoseconds: UInt64 = 15_000_000_000
    static let reconnectGraceNanoseconds: UInt64 = 5_000_000_000

    static func shouldListen(isSceneActive: Bool, isCancelled: Bool) -> Bool {
        isSceneActive && !isCancelled
    }

    static func shouldReplaceUnsubscribedChannel(
        hasSubscribed: Bool,
        isStillUnsubscribed: Bool,
        isSceneActive: Bool,
        isCancelled: Bool
    ) -> Bool {
        hasSubscribed && isStillUnsubscribed && isSceneActive && !isCancelled
    }
}

enum BrandApplicantDecisionFreshnessPolicy {
    static func isLoading(
        isRefreshing: Bool, hasActor: Bool, recoveryIsReady: Bool
    ) -> Bool {
        isRefreshing || !hasActor || !recoveryIsReady
    }

    static func blocksDecision(
        refreshFailed: Bool, hasActor: Bool, recoveryIsBlocked: Bool
    ) -> Bool {
        refreshFailed || !hasActor || recoveryIsBlocked
    }

    static func loadingMessage(isRefreshing: Bool) -> String {
        isRefreshing ? "Refreshing application status…" : "Checking for a previous decision…"
    }

    static func blockedMessage(refreshFailed: Bool, recoveryMessage: String?) -> String? {
        if refreshFailed {
            return "Couldn’t confirm this application’s current status. Reload applicants before deciding."
        }
        return recoveryMessage
    }

    static func showsAcknowledgment(
        acknowledgedState: CosignApplicationState,
        currentState: CosignApplicationState,
        isRefreshing: Bool, refreshFailed: Bool
    ) -> Bool {
        !isRefreshing && !refreshFailed && currentState == acknowledgedState
    }
}

private enum BrandApplicantReviewAccess {
    case checking, available, retryRequired
}

// REF-041/042 applicant review surface.
enum BrandApplicantContextPolicy {
    static func isSignInFailure(code: String?) -> Bool {
        // Auth can return a cached local session while PostgREST rejects its
        // JWT. Clear private queue rows for both SQLSTATE and gateway auth errors.
        guard let code else { return false }
        return ["28000", "PGRST301", "PGRST302", "PGRST303"].contains(code)
    }

    static func isAuthorizationFailure(code: String?) -> Bool {
        code == "42501" || isSignInFailure(code: code)
    }

    static func acceptsQueueRequest(
        requestGeneration: Int, currentGeneration: Int,
        requestCampaignID: UUID, currentCampaignID: UUID,
        requestWorkspaceID: UUID, currentWorkspaceID: UUID,
        requestCampaignVersion: Int?, currentCampaignVersion: Int?
    ) -> Bool {
        requestGeneration == currentGeneration && requestCampaignID == currentCampaignID &&
            requestWorkspaceID == currentWorkspaceID &&
            requestCampaignVersion == currentCampaignVersion
    }

    static func matchesQueueOwner(expectedOwnerID: UUID, currentOwnerID: UUID?) -> Bool {
        currentOwnerID == expectedOwnerID
    }

    static func matchesDecisionWorkspace(
        expectedWorkspaceID: UUID, currentWorkspaceID: UUID
    ) -> Bool {
        expectedWorkspaceID == currentWorkspaceID
    }

    static func isSameDeepLinkQueueRecord(
        expectedCampaignID: UUID,
        initialApplicationID: UUID,
        initialCampaignID: UUID,
        initialCampaignVersion: Int,
        queueApplicationID: UUID,
        queueCampaignID: UUID,
        queueCampaignVersion: Int
    ) -> Bool {
        initialCampaignID == expectedCampaignID &&
            queueCampaignID == expectedCampaignID &&
            initialApplicationID == queueApplicationID &&
            initialCampaignVersion > 0 &&
            queueCampaignVersion == initialCampaignVersion
    }

    static func matchesDecisionAttemptContext(
        expectedCampaignID: UUID,
        expectedWorkspaceID: UUID,
        expectedApplicationID: UUID,
        expectedCampaignVersion: Int,
        attemptCampaignID: UUID,
        attemptWorkspaceID: UUID?,
        attemptApplicationID: UUID,
        attemptCampaignVersion: Int?
    ) -> Bool {
        expectedCampaignVersion > 0 &&
            attemptCampaignVersion == expectedCampaignVersion &&
            attemptCampaignID == expectedCampaignID &&
            attemptWorkspaceID == expectedWorkspaceID &&
            attemptApplicationID == expectedApplicationID
    }

    static func acceptsDecisionResponse(
        requestGeneration: Int, currentGeneration: Int,
        requestCampaignID: UUID, currentCampaignID: UUID,
        requestWorkspaceID: UUID, currentWorkspaceID: UUID,
        requestActorID: UUID, currentActorID: UUID?,
        operationID: UUID, activeOperationID: UUID?
    ) -> Bool {
        requestGeneration == currentGeneration &&
            requestCampaignID == currentCampaignID &&
            requestWorkspaceID == currentWorkspaceID &&
            requestActorID == currentActorID &&
            operationID == activeOperationID
    }
}

private enum BrandApplicantSheetRoute: Identifiable {
    case applicant(BrandApplicantRow)
    case acceptedDeal(dealID: UUID, workspaceID: UUID)

    var id: String {
        switch self {
        case let .applicant(applicant): "applicant:\(applicant.application_id.uuidString)"
        case let .acceptedDeal(dealID, _): "deal:\(dealID.uuidString)"
        }
    }

    var applicant: BrandApplicantRow? {
        guard case let .applicant(value) = self else { return nil }
        return value
    }
}

private enum BrandApplicantDecisionNotice {
    case underReview(applicationID: UUID)
    case passed
    case accepted

    var message: String {
        switch self {
        case .underReview: "Application moved to review."
        case .passed: "Application passed."
        case .accepted: "Deal created with draft terms."
        }
    }
}

struct BrandApplicantsView: View {
    let campaignID: UUID
    let workspaceID: UUID
    /// Nil loads the complete application history, including applications
    /// pinned to a prior published brief version.
    let campaignVersion: Int?
    let title: String
    let kind: CosignCampaignType
    let initialApplicant: BrandApplicantRow?
    let initialFilter: BrandApplicantFilter
    let backButtonTitle: String

    init(
        campaignID: UUID, workspaceID: UUID, version: Int?, title: String,
        kind: CosignCampaignType, initialApplicant: BrandApplicantRow? = nil,
        initialFilter: BrandApplicantFilter = .all,
        backButtonTitle: String = "Back"
    ) {
        self.campaignID = campaignID
        self.workspaceID = workspaceID
        self.campaignVersion = version
        self.title = title
        self.kind = kind
        self.initialApplicant = initialApplicant
        self.initialFilter = initialFilter
        self.backButtonTitle = backButtonTitle
        self._filter = State(initialValue: initialFilter)
    }

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @FocusState private var searchFocused: Bool
    @State private var query = ""
    @State private var search = ""
    @State private var filter: BrandApplicantFilter
    @State private var applicants: [BrandApplicantRow] = []
    @State private var cursor: BrandApplicantCursor?
    @State private var loading = true
    @State private var refreshing = false
    @State private var failed = false
    @State private var loadFailure: QueueFailure?
    @State private var refreshFailed = false
    @State private var loadingMore = false
    @State private var moreFailed = false
    @State private var generation = 0
    @State private var decisionContextGeneration = 0
    @State private var realtimeOwnerID: UUID?
    @State private var realtimeConnectionGeneration = 0
    @State private var realtimeRefreshPending = false
    @State private var realtimeDebounceTask: Task<Void, Never>?
    @State private var activeDecisionOperationID: UUID?
    @State private var decisionActorID: UUID?
    @State private var reviewSession: EmailRecoverySessionPolicy.Identity?
    @State private var reviewAccess: BrandApplicantReviewAccess = .checking
    @State private var didVerifyReviewAccess = false
    @State private var reviewAccessRequestID = UUID()
    @State private var sheetRoute: BrandApplicantSheetRoute?
    @State private var openedInitialApplicant = false
    @State private var decisionRecoveryReady: Set<UUID> = []
    @State private var decisionRecoveryBlocked: Set<UUID> = []
    @State private var decisionRecoveryMessages: [UUID: String] = [:]
    @State private var pendingPasses: [UUID: BrandPassAttempt] = [:]
    @State private var passErrors: [UUID: String] = [:]
    @State private var passBusyID: UUID?
    @State private var pendingReviews: [UUID: BrandMarkUnderReviewAttempt] = [:]
    @State private var reviewErrors: [UUID: String] = [:]
    @State private var reviewBusyID: UUID?
    @State private var pendingAccepts: [UUID: BrandAcceptAttempt] = [:]
    @State private var acceptErrors: [UUID: String] = [:]
    @State private var acceptBusyID: UUID?
    @State private var decisionNotice: BrandApplicantDecisionNotice?

    private enum QueueFailure: Equatable {
        case accessDenied
        case signInRequired
        case temporary

        var title: String {
            switch self {
            case .accessDenied: "Applicant access unavailable"
            case .signInRequired: "Sign in to continue"
            case .temporary: "Applicants couldn’t load."
            }
        }

        var detail: String {
            switch self {
            case .accessDenied:
                "Your account can’t review this campaign’s applicants. Ask the workspace owner to confirm your review access and campaign assignment, then reopen the queue."
            case .signInRequired:
                "Restore your session, then try again."
            case .temporary:
                "Try again in a moment."
            }
        }
    }

    private var dark: Bool { colorScheme == .dark }
    private var realtimeTaskKey: String {
        "\(campaignID.uuidString):\(workspaceID.uuidString):\(scenePhase == .active ? "active" : "inactive"):\(realtimeConnectionGeneration)"
    }
    private var reviewAccessTaskKey: String {
        "\(campaignID):\(workspaceID):\(campaignVersion ?? 0):\(scenePhase == .active):\(reviewSession?.sessionID?.uuidString ?? "none")"
    }
    private var canReviewApplicants: Bool {
        scenePhase == .active && reviewAccess == .available && hasCurrentReviewSession
    }
    private var canShowReviewContent: Bool { didVerifyReviewAccess && hasCurrentReviewSession }
    private var hasCurrentReviewSession: Bool {
        reviewSession?.sessionID != nil && EmailAuthService.activeRecoveryIdentity == reviewSession
    }
    private var ink: Color { dark ? CosignTheme.darkInk : CosignTheme.ink }
    private var muted: Color { dark ? CosignTheme.darkMuted : CosignTheme.muted }
    private var surface: Color { dark ? CosignTheme.darkSurface : CosignTheme.softSurface }
    private var accent: Color {
        dark ? CosignTheme.darkAppearanceAccent : CosignTheme.appearanceAccent
    }
    private var border: Color { dark ? CosignTheme.darkSoftBorder : CosignTheme.softBorder }
    private var hasActiveFilters: Bool {
        hasSearchCriteria || filter != .all
    }
    private var hasSearchCriteria: Bool {
        !search.isEmpty || !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
    private var scopedInitialApplicant: BrandApplicantRow? {
        guard let initialApplicant, initialApplicant.campaign_id == campaignID else { return nil }
        return initialApplicant
    }

    var body: some View {
        ZStack {
            CosignWorkspaceBackground(isDark: dark)
            ScrollView {
                VStack(alignment: .leading, spacing: 17) {
                    Button { dismiss() } label: {
                        Label(backButtonTitle, systemImage: "chevron.left")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(accent)
                            .frame(minHeight: 44, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("brand-applicants.back")
                    .accessibilityLabel(backButtonTitle)
                    reviewHeader
                    searchControls
                    filterControls
                    if canShowReviewContent, let decisionMessage = decisionNotice?.message {
                        HStack(alignment: .top, spacing: 10) {
                            Image(systemName: "checkmark.circle.fill")
                                .foregroundStyle(dark ? CosignTheme.darkSuccessInk : CosignTheme.successInk)
                                .accessibilityHidden(true)
                            Text(decisionMessage)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(ink)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, 2)
                        .accessibilityElement(children: .combine)
                        .accessibilityLabel(decisionMessage)
                        .accessibilityAddTraits(.updatesFrequently)
                    }
                    content
                }
                .frame(maxWidth: CosignTheme.workspaceContentMaxWidth, alignment: .leading)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, CosignTheme.mobileContentInset)
                .padding(.top, 20)
                .padding(.bottom, 35)
            }
            .scrollIndicators(.hidden)
            .scrollDismissesKeyboard(.interactively)
            .refreshable { await refresh() }
        }
        .navigationTitle("Applicants")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            guard let analyticsOwnerID = ProductAnalyticsService.currentAuthenticatedActorID else { return }
            Task { await ProductAnalyticsService.recordPageView(.brandApplicants, expectedActorID: analyticsOwnerID) }
        }
        .onChange(of: scenePhase) { _, _ in
            realtimeConnectionGeneration += 1
            reviewAccess = .checking
        }
        .sheet(item: $sheetRoute) { route in
            switch route {
            case let .applicant(applicant) where canShowReviewContent:
                BrandApplicantProfileSheet(
                    applicant: applicant,
                    campaignTitle: title,
                    campaignKind: kind,
                    workspaceID: workspaceID,
                    applicantOwnerID: decisionActorID,
                    passPending: pendingPasses[applicant.id] != nil,
                    passBusy: passBusyID == applicant.id,
                    passError: passErrors[applicant.id],
                    reviewPending: pendingReviews[applicant.id] != nil,
                    reviewBusy: reviewBusyID == applicant.id,
                    reviewError: reviewErrors[applicant.id],
                    acceptPending: pendingAccepts[applicant.id] != nil,
                    acceptBusy: acceptBusyID == applicant.id,
                    acceptError: acceptErrors[applicant.id],
                    decisionRecoveryLoading: BrandApplicantDecisionFreshnessPolicy.isLoading(
                        isRefreshing: refreshing || reviewAccess == .checking,
                        hasActor: decisionActorID != nil,
                        recoveryIsReady: decisionRecoveryReady.contains(applicant.id)
                    ),
                    decisionRecoveryLoadingMessage: BrandApplicantDecisionFreshnessPolicy.loadingMessage(
                        isRefreshing: refreshing || reviewAccess == .checking
                    ),
                    decisionRecoveryBlocked: BrandApplicantDecisionFreshnessPolicy.blocksDecision(
                        refreshFailed: refreshFailed || !canReviewApplicants,
                        hasActor: decisionActorID != nil,
                        recoveryIsBlocked: decisionRecoveryBlocked.contains(applicant.id)
                    ),
                    decisionRecoveryMessage: BrandApplicantDecisionFreshnessPolicy.blockedMessage(
                        refreshFailed: refreshFailed || !canReviewApplicants,
                        recoveryMessage: decisionRecoveryMessages[applicant.id]
                    ),
                    onPass: { Task { await sendPass(applicant, retry: false) } },
                    onRetryPass: { Task { await sendPass(applicant, retry: true) } },
                    onMarkUnderReview: { Task { await sendMarkUnderReview(applicant, retry: false) } },
                    onRetryMarkUnderReview: { Task { await sendMarkUnderReview(applicant, retry: true) } },
                    onAccept: { Task { await sendAccept(applicant, retry: false) } },
                    onRetryAccept: { Task { await sendAccept(applicant, retry: true) } },
                    onOpenSavedDeal: { Task { await openSavedDeal(applicant) } },
                    onReload: {
                        passErrors[applicant.id] = nil
                        reviewErrors[applicant.id] = nil
                        acceptErrors[applicant.id] = nil
                        Task {
                            await checkReviewAccess()
                            if canReviewApplicants { await refresh() }
                        }
                    }
                )
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
                .presentationCornerRadius(26)
            case let .acceptedDeal(dealID, workspaceID) where canShowReviewContent:
                BrandAcceptedContractHandoffView(dealID: dealID, workspaceID: workspaceID)
                    .presentationDetents([.large])
                    .presentationDragIndicator(.visible)
                    .presentationCornerRadius(26)
            default:
                EmptyView()
            }
        }
        .task(id: "\(campaignID.uuidString):\(workspaceID.uuidString):\(campaignVersion.map { String($0) } ?? "all")") {
            resetForContextChange()
            await refresh(clearResults: true)
        }
        .task { await watchAuthChanges() }
        .task(id: realtimeTaskKey) { await listenForRealtimeInvalidations() }
        .task(id: reviewAccessTaskKey) { await watchReviewAccess() }
    }

    private var kindLabel: String {
        switch kind {
        case .tiktokShop: "TikTok Shop"
        case .ugc: "UGC"
        case .metaAds: "Meta Ads"
        }
    }

    private var reviewHeader: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(title)
                .font(.system(.title2, design: .rounded, weight: .bold))
                .tracking(-0.55)
                .foregroundStyle(ink)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            HStack(spacing: 7) {
                Circle()
                    .fill(accent)
                    .frame(width: 6, height: 6)
                    .accessibilityHidden(true)
                Text(campaignVersion.map { "\(kindLabel) · Brief v\($0)" }
                     ?? "\(kindLabel) · All brief versions")
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
    }

    private var searchControls: some View {
        searchField
    }

    private var searchField: some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(spacing: 8) {
                    searchInput
                    searchButton
                        .frame(maxWidth: .infinity)
                }
            } else {
                HStack(spacing: 9) {
                    searchInput
                    searchButton
                }
            }
        }
        .padding(.horizontal, 13)
        .padding(.vertical, dynamicTypeSize.isAccessibilitySize ? 10 : 0)
        .frame(maxWidth: .infinity, minHeight: 48)
        .background(dark ? CosignTheme.darkSoftSurface : CosignTheme.softSurface,
                    in: RoundedRectangle(cornerRadius: 13, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 13, style: .continuous)
            .strokeBorder(border.opacity(0.8), lineWidth: 1))
    }

    private var searchInput: some View {
        HStack(spacing: 9) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(muted)
                .accessibilityHidden(true)
            TextField("Name or handle", text: $query)
                .focused($searchFocused)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.search)
                .onSubmit(applySearch)
                .accessibilityLabel("Search applicants by name or handle")
            if !query.isEmpty || !search.isEmpty {
                Button {
                    query = ""
                    applySearch()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.body)
                        .foregroundStyle(muted)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear applicant search")
            }
        }
        .padding(.horizontal, dynamicTypeSize.isAccessibilitySize ? 10 : 0)
        .frame(maxWidth: .infinity, minHeight: 44)
    }

    private var searchButton: some View {
        Button(action: applySearch) {
            Text("Search")
                .font(.caption.weight(.bold))
                .foregroundStyle(.white)
                .padding(.horizontal, 13)
                .frame(minHeight: 44)
                .background(CosignTheme.purple, in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Search applicants")
    }

    private var filterControls: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                Text("Status")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(muted)
                if hasActiveFilters {
                    Spacer()
                    Button("Clear filters") { clearFilters() }
                        .font(.caption.weight(.medium))
                        .foregroundStyle(accent)
                        .frame(minHeight: 44)
                        .accessibilityLabel("Clear applicant search and status filters")
                }
            }
            ScrollView(.horizontal) {
                HStack(spacing: 6) {
                    ForEach(BrandApplicantFilter.queueCases, id: \.self) { value in
                        filterButton(value, value.title)
                    }
                }
            }
            .scrollIndicators(.hidden)
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Application status")
        }
    }

    private func filterButton(_ value: BrandApplicantFilter, _ label: String) -> some View {
        Button(label) {
            guard filter != value else { return }
            filter = value
            searchFocused = false
            decisionNotice = nil
            Task { await refresh(clearResults: true) }
        }
        .font(.subheadline.weight(filter == value ? .semibold : .medium))
        .foregroundStyle(filter == value ? ink : muted)
        .padding(.horizontal, 12)
        .frame(minHeight: 44)
        .background {
            if filter == value {
                Capsule().fill(CosignTheme.selectionSurface(isDark: dark))
            }
        }
        .overlay(Capsule().strokeBorder(
            filter == value ? accent.opacity(0.24) : Color.clear,
            lineWidth: 1
        ))
        .accessibilityAddTraits(filter == value ? .isSelected : [])
        .buttonStyle(.plain)
    }

    @ViewBuilder private var content: some View {
        if !failed && !canShowReviewContent && reviewAccess == .retryRequired {
            VStack(alignment: .leading, spacing: 12) {
                statePanel(title: "Couldn’t check applicant access", detail: "Try again to open this campaign’s queue.")
                Button("Check access") { Task { await checkReviewAccess() } }
                    .buttonStyle(.borderedProminent)
                    .tint(CosignTheme.purple)
                    .frame(minHeight: 44)
            }
        } else if !failed && (loading && applicants.isEmpty || !canShowReviewContent) {
            VStack(spacing: 12) {
                ProgressView().tint(accent)
                Text("Loading applicants…")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(muted)
            }
            .frame(maxWidth: .infinity, minHeight: 116)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.updatesFrequently)
        } else if failed && (applicants.isEmpty || !canShowReviewContent) {
            VStack(alignment: .leading, spacing: 12) {
                statePanel(
                    title: loadFailure?.title ?? QueueFailure.temporary.title,
                    detail: loadFailure?.detail ?? QueueFailure.temporary.detail
                )
                if loadFailure == .accessDenied {
                    Button { dismiss() } label: {
                        Text("Go back")
                            .font(.subheadline.weight(.bold))
                            .frame(maxWidth: .infinity, minHeight: 48)
                    }
                    .buttonStyle(.bordered)
                    .tint(accent)
                } else {
                    Button { Task { await refresh() } } label: {
                        Text("Retry")
                            .font(.subheadline.weight(.bold))
                            .frame(maxWidth: .infinity, minHeight: 48)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(CosignTheme.purple)
                    .accessibilityLabel("Retry loading applicants")
                    .accessibilityHint("Reloads this campaign’s applicants and current filter.")
                    .accessibilityIdentifier("brand.applicants.load-retry")
                }
            }
        } else if applicants.isEmpty {
            if !BrandApplicantDisplayRules.hasAppliedSearch(search) && filter == .all {
                statePanel(
                    title: "No applications yet",
                    detail: "Applications submitted to this campaign will appear here."
                )
            } else {
                VStack(alignment: .leading, spacing: 10) {
                    statePanel(
                        title: emptyStateTitle,
                        detail: emptyStateDetail
                    )
                    if hasActiveFilters {
                        Button(emptyStateActionTitle) { clearFilters() }
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(accent)
                            .frame(minHeight: 44, alignment: .leading)
                            .accessibilityHint("Show all applications")
                    }
                }
            }
        } else {
            VStack(alignment: .leading, spacing: 11) {
                HStack(spacing: 8) {
                    Text(cursor == nil
                         ? "\(applicants.count) \(applicants.count == 1 ? "application" : "applications")"
                         : "\(applicants.count) shown")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(muted)
                        .accessibilityAddTraits(.updatesFrequently)
                    Spacer(minLength: 4)
                    if refreshing && !applicants.isEmpty {
                        ProgressView()
                            .controlSize(.small)
                            .tint(accent)
                            .accessibilityLabel("Updating applicants")
                    }
                }
                .frame(minHeight: 24)

                if refreshFailed || reviewAccess == .retryRequired {
                    HStack(alignment: .center, spacing: 10) {
                        Text(refreshFailed ? "Couldn’t refresh. Showing these results." : "Couldn’t confirm review access.")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(muted)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 4)
                        Button("Retry") {
                            Task {
                                await checkReviewAccess()
                                if canReviewApplicants { await refresh() }
                            }
                        }
                            .font(.caption.weight(.bold))
                            .foregroundStyle(accent)
                            .frame(minHeight: 44)
                            .accessibilityLabel("Retry refreshing applicants")
                            .accessibilityHint("Reloads this search and status filter.")
                            .accessibilityIdentifier("brand.applicants.refresh-retry")
                    }
                    .padding(.leading, 12)
                    .cosignBrandCard(isDark: dark, padding: 0, cornerRadius: 15)
                    .accessibilityElement(children: .contain)
                }
                LazyVStack(spacing: 0) {
                    ForEach(Array(applicants.enumerated()), id: \.element.id) { row in
                        applicantCard(row.element)
                        if row.offset < applicants.count - 1 {
                            Rectangle()
                                .fill(border.opacity(dark ? 0.8 : 0.65))
                                .frame(height: 1)
                                .padding(.leading, 70)
                        }
                    }
                }
                if cursor != nil {
                    if moreFailed {
                        HStack(spacing: 8) {
                            Image(systemName: "exclamationmark.circle")
                                .accessibilityHidden(true)
                            Text("More applicants didn’t load.")
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .font(.caption.weight(.medium))
                        .foregroundStyle(muted)
                    }
                    Button(loadingMore ? "Loading more…" : moreFailed ? "Retry" : "Load more") {
                        Task { await loadMore() }
                    }
                    .disabled(loadingMore)
                    .buttonStyle(.borderedProminent)
                    .tint(CosignTheme.purple)
                    .frame(maxWidth: .infinity, minHeight: 48)
                    .padding(.top, 4)
                    .accessibilityIdentifier("brand.applicants.load-more")
                    .accessibilityLabel(BrandApplicantQueueAccessibility.paginationLabel(
                        isLoading: loadingMore, failed: moreFailed
                    ))
                    .accessibilityHint(BrandApplicantQueueAccessibility.paginationHint(
                        isLoading: loadingMore, failed: moreFailed
                    ))
                    .accessibilityAddTraits(.updatesFrequently)
                }
            }
        }
    }

    private var emptyStateTitle: String {
        if BrandApplicantDisplayRules.hasAppliedSearch(search) {
            return "No matching applications"
        }
        switch filter {
        case .toReview: return "No applications to review"
        case .submitted: return "No submitted applications"
        case .underReview: return "No applications in review"
        case .accepted: return "No accepted applications"
        case .passed: return "No passed applications"
        case .withdrawnByCreator: return "No withdrawn applications"
        case .campaignClosed: return "No closed applications"
        case .all: return "No applications yet"
        }
    }

    private var emptyStateDetail: String {
        if BrandApplicantDisplayRules.hasAppliedSearch(search) {
            return "Try another name or handle, or show all applications."
        }
        switch filter {
        case .toReview: return "Submitted and under-review applications appear here."
        case .submitted: return "New applications that haven’t entered review appear here."
        case .underReview: return "Applications marked for review appear here."
        case .accepted: return "Accepted applications for this campaign appear here."
        case .passed: return "Passed applications for this campaign appear here."
        case .withdrawnByCreator: return "Applications withdrawn by Creators appear here."
        case .campaignClosed: return "Applications closed when the campaign ended appear here."
        case .all: return "No applications match this search."
        }
    }

    private var emptyStateActionTitle: String {
        hasSearchCriteria ? "Clear search and filters" : "Show all applications"
    }

    private func applicantCard(_ applicant: BrandApplicantRow) -> some View {
        let needsDecision = applicant.application_state == .submitted ||
            applicant.application_state == .underReview
        let displayName = applicant.creator_display_name ?? "Creator profile unavailable"

        return Button {
            guard canReviewApplicants else { return }
            sheetRoute = .applicant(applicant)
        } label: {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .top, spacing: 12) {
                    applicantMonogram(applicant)
                    VStack(alignment: .leading, spacing: 8) {
                        if dynamicTypeSize.isAccessibilitySize {
                            VStack(alignment: .leading, spacing: 7) {
                                applicantIdentity(applicant)
                                stateBadge(applicant.application_state)
                            }
                        } else {
                            ViewThatFits(in: .horizontal) {
                                HStack(alignment: .top, spacing: 8) {
                                    applicantIdentity(applicant)
                                    Spacer(minLength: 3)
                                    stateBadge(applicant.application_state)
                                }
                                VStack(alignment: .leading, spacing: 7) {
                                    applicantIdentity(applicant)
                                    stateBadge(applicant.application_state)
                                }
                            }
                        }
                        applicantMetadata(applicant)
                    }
                }
                if let pitch = applicant.pitch, !pitch.isEmpty {
                    Text(pitch)
                        .font(.subheadline)
                        .foregroundStyle(muted)
                        .lineSpacing(1)
                        .fixedSize(horizontal: false, vertical: true)
                        .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 2)
                }
                HStack(spacing: 8) {
                    Text(needsDecision ? "Review application" : "View application")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(accent)
                    Spacer(minLength: 6)
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(muted.opacity(0.72))
                        .accessibilityHidden(true)
                }
                .frame(minHeight: 32)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 14)
            .padding(.vertical, 13)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!canReviewApplicants)
        .accessibilityLabel("\(needsDecision ? "Review" : "View") application from \(displayName)")
        .accessibilityValue(accessibilitySummary(applicant))
        .accessibilityHint("Opens the application, creator note, and selected accounts")
    }

    @ViewBuilder private func applicantMetadata(_ applicant: BrandApplicantRow) -> some View {
        let version = Text("Brief v\(applicant.campaign_version)")
            .font(.caption.weight(.semibold))
            .foregroundStyle(accent)
        let date = Text("Applied \(dateLabel(applicant.submitted_at))")
            .font(.caption.weight(.medium))
            .foregroundStyle(muted)

        if dynamicTypeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 3) {
                version
                date
            }
            .fixedSize(horizontal: false, vertical: true)
        } else {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 7) {
                    version
                    Text("·").foregroundStyle(muted).accessibilityHidden(true)
                    date
                }
                VStack(alignment: .leading, spacing: 3) {
                    version
                    date
                }
            }
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func applicantMonogram(_ applicant: BrandApplicantRow) -> some View {
        let name = applicant.creator_display_name?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let initials = name.split(whereSeparator: \.isWhitespace).prefix(2).compactMap(\.first)
        let monogram = initials.isEmpty ? "?" : String(initials).uppercased()

        return ZStack(alignment: .bottomTrailing) {
            Text(monogram)
                .font(.system(.title3, design: .rounded, weight: .bold))
                .foregroundStyle(accent)
                .frame(width: 48, height: 48)
                .background(accent.opacity(dark ? 0.2 : 0.1), in: Circle())
            if applicant.application_state == .submitted || applicant.application_state == .underReview {
                Circle()
                    .fill(accent)
                    .frame(width: 10, height: 10)
                    .overlay(Circle().strokeBorder(surface, lineWidth: 2))
                    .offset(x: 1, y: 1)
                    .accessibilityHidden(true)
            }
        }
        .accessibilityHidden(true)
    }

    private func applicantIdentity(_ applicant: BrandApplicantRow) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(applicant.creator_display_name ?? "Creator profile unavailable")
                .font(.headline.weight(.semibold))
                .foregroundStyle(ink)
                .fixedSize(horizontal: false, vertical: true)
            if let handle = applicant.creator_handle {
                Text("@\(handle)")
                    .font(.subheadline)
                    .foregroundStyle(muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func accessibilitySummary(_ applicant: BrandApplicantRow) -> String {
        var parts = [stateLabel(applicant.application_state),
                     "brief version \(applicant.campaign_version)",
                     "applied \(dateLabel(applicant.submitted_at))"]
        if let handle = applicant.creator_handle { parts.append("@\(handle)") }
        return parts.joined(separator: ", ")
    }

    private func stateBadge(_ state: CosignApplicationState) -> some View {
        HStack(spacing: 6) {
            Circle()
                .fill(stateTint(state))
                .frame(width: 7, height: 7)
                .accessibilityHidden(true)
            Text(stateLabel(state))
                .font(.caption.weight(.semibold))
                .fixedSize(horizontal: false, vertical: true)
        }
        .foregroundStyle(stateTint(state))
            .accessibilityElement(children: .combine)
    }

    private func stateTint(_ state: CosignApplicationState) -> Color {
        switch state {
        case .submitted, .underReview:
            accent
        case .accepted:
            dark ? CosignTheme.darkSuccessInk : CosignTheme.successInk
        case .passed, .withdrawnByCreator:
            muted
        case .campaignClosed:
            dark ? CosignTheme.darkWarningInk : CosignTheme.warningInk
        }
    }

    private func statePanel(title: String, detail: String?) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Capsule()
                .fill(accent.opacity(0.8))
                .frame(width: 3, height: 34)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: detail == nil ? 0 : 8) {
                Text(title)
                    .font(.headline)
                    .foregroundStyle(ink)
                    .fixedSize(horizontal: false, vertical: true)
                if let detail {
                    Text(detail)
                        .font(.subheadline)
                        .foregroundStyle(muted)
                        .lineSpacing(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .cosignBrandCard(isDark: dark, padding: 0, cornerRadius: 18)
    }

    private func applySearch() {
        searchFocused = false
        let next = BrandApplicantDisplayRules.normalizedSearch(query)
        query = next
        guard next != search else { return }
        search = next
        decisionNotice = nil
        Task { await refresh(clearResults: true) }
    }

    private func clearFilters() {
        searchFocused = false
        let changed = hasActiveFilters
        query = ""
        search = ""
        filter = .all
        decisionNotice = nil
        guard changed else { return }
        Task { await refresh(clearResults: true) }
    }

    @MainActor private func resetForContextChange() {
        generation += 1
        decisionContextGeneration += 1
        reviewAccess = .checking
        didVerifyReviewAccess = false
        reviewAccessRequestID = UUID()
        activeDecisionOperationID = nil
        decisionActorID = nil
        sheetRoute = nil
        query = ""
        search = ""
        filter = initialFilter
        applicants = []
        cursor = nil
        loading = true
        refreshing = false
        failed = false
        loadFailure = nil
        refreshFailed = false
        loadingMore = false
        moreFailed = false
        decisionNotice = nil
        realtimeRefreshPending = false
        realtimeDebounceTask?.cancel()
        realtimeDebounceTask = nil
        openedInitialApplicant = false
        clearLocalDecisionRecovery()
    }

    private func refresh(clearResults: Bool = false) async {
        generation += 1
        let current = generation
        defer {
            // This route's active-scene listener is cancelled on backgrounding.
            // Release only this request's busy state so a newer refresh cannot
            // be accidentally unlocked by an older completion.
            if current == generation { refreshing = false }
        }
        let requestCampaignID = campaignID
        let requestWorkspaceID = workspaceID
        let requestCampaignVersion = campaignVersion
        let requestFilter = filter
        let requestSearch = search
        if clearResults {
            applicants = []
            cursor = nil
        }
        loading = applicants.isEmpty
        refreshing = true
        failed = false
        loadFailure = nil
        refreshFailed = false
        loadingMore = false
        moreFailed = false
        let session: EmailRecoverySessionPolicy.Identity
        do {
            let authClient = try CosignBackend.client
            session = EmailAuthService.recoveryIdentity(try await authClient.auth.session)
            guard session.sessionID != nil else { throw BrandApplicantsError.ownerChanged }
        } catch {
            guard BrandApplicantContextPolicy.acceptsQueueRequest(
                requestGeneration: current, currentGeneration: generation,
                requestCampaignID: requestCampaignID, currentCampaignID: campaignID,
                requestWorkspaceID: requestWorkspaceID, currentWorkspaceID: workspaceID,
                requestCampaignVersion: requestCampaignVersion,
                currentCampaignVersion: campaignVersion
            ) else { return }
            decisionActorID = nil
            clearLocalDecisionRecovery()
            clearQueueAfterAccessFailure(.signInRequired)
            return
        }
        guard BrandApplicantContextPolicy.acceptsQueueRequest(
            requestGeneration: current, currentGeneration: generation,
            requestCampaignID: requestCampaignID, currentCampaignID: campaignID,
            requestWorkspaceID: requestWorkspaceID, currentWorkspaceID: workspaceID,
            requestCampaignVersion: requestCampaignVersion,
            currentCampaignVersion: campaignVersion
        ), !Task.isCancelled, EmailAuthService.activeRecoveryIdentity == session,
           reviewSession == nil || reviewSession == session else { return }
        reviewSession = session
        let actorID = session.ownerID
        if let previousActorID = decisionActorID, previousActorID != actorID {
            decisionContextGeneration += 1
            activeDecisionOperationID = nil
            clearLocalDecisionRecovery()
            decisionRecoveryReady = []
            sheetRoute = nil
            openedInitialApplicant = false
        }
        decisionActorID = actorID

        do {
            let page = try await BrandApplicantsService.list(
                campaignID: requestCampaignID, expectedOwnerID: actorID,
                version: requestCampaignVersion,
                filter: requestFilter, search: requestSearch
            )
            guard BrandApplicantContextPolicy.acceptsQueueRequest(
                requestGeneration: current, currentGeneration: generation,
                requestCampaignID: requestCampaignID, currentCampaignID: campaignID,
                requestWorkspaceID: requestWorkspaceID, currentWorkspaceID: workspaceID,
                requestCampaignVersion: requestCampaignVersion,
                currentCampaignVersion: campaignVersion
            ) else { return }
            guard await queueOwnerIsCurrent(actorID) else {
                decisionActorID = nil
                clearQueueAfterAccessFailure(.signInRequired)
                return
            }
            applicants = page.applicants
            cursor = page.nextCursor
            var refreshedInitialApplicant: BrandApplicantRow?
            if let initialApplicant = scopedInitialApplicant {
                refreshedInitialApplicant = page.applicants.first { current in
                    BrandApplicantContextPolicy.isSameDeepLinkQueueRecord(
                        expectedCampaignID: requestCampaignID,
                        initialApplicationID: initialApplicant.application_id,
                        initialCampaignID: initialApplicant.campaign_id,
                        initialCampaignVersion: initialApplicant.campaign_version,
                        queueApplicationID: current.application_id,
                        queueCampaignID: current.campaign_id,
                        queueCampaignVersion: current.campaign_version
                    )
                }
                if refreshedInitialApplicant == nil {
                    // Exact deep links can point to an application outside the
                    // current filtered first page. Re-read that row so a
                    // Realtime refresh can update its status and controls
                    // instead of perpetuating the route's old snapshot.
                    let detail = try await BrandApplicantsService.get(
                        applicationID: initialApplicant.application_id,
                        campaignID: requestCampaignID,
                        workspaceID: requestWorkspaceID,
                        expectedOwnerID: actorID
                    )
                    guard BrandApplicantContextPolicy.acceptsQueueRequest(
                        requestGeneration: current, currentGeneration: generation,
                        requestCampaignID: requestCampaignID, currentCampaignID: campaignID,
                        requestWorkspaceID: requestWorkspaceID, currentWorkspaceID: workspaceID,
                        requestCampaignVersion: requestCampaignVersion,
                        currentCampaignVersion: campaignVersion
                    ) else { return }
                    guard await queueOwnerIsCurrent(actorID) else {
                        decisionActorID = nil
                        clearQueueAfterAccessFailure(.signInRequired)
                        return
                    }
                    refreshedInitialApplicant = detail?.applicant
                }
            }
            // Keep a normally opened review sheet in sync too. Deep-link
            // reconciliation above used to be the only path that replaced a
            // sheet snapshot after Realtime/pull-to-refresh. A second Brand
            // reviewer could change this application while the sheet stayed
            // open, leaving obsolete status and decision controls visible.
            var refreshedOpenApplicant: BrandApplicantRow?
            let openSheetApplicationID = sheetRoute?.applicant?.id
            if let openApplicant = sheetRoute?.applicant,
               openApplicant.id != scopedInitialApplicant?.id,
               openApplicant.campaign_id == requestCampaignID,
               openApplicant.campaign_version > 0 {
                refreshedOpenApplicant = page.applicants.first { current in
                    BrandApplicantContextPolicy.isSameDeepLinkQueueRecord(
                        expectedCampaignID: requestCampaignID,
                        initialApplicationID: openApplicant.application_id,
                        initialCampaignID: openApplicant.campaign_id,
                        initialCampaignVersion: openApplicant.campaign_version,
                        queueApplicationID: current.application_id,
                        queueCampaignID: current.campaign_id,
                        queueCampaignVersion: current.campaign_version
                    )
                }
                if refreshedOpenApplicant == nil {
                    // The active filter or current page may no longer contain
                    // the open row. Read that exact application so a status
                    // transition does not strand stale decision controls.
                    let detail = try await BrandApplicantsService.get(
                        applicationID: openApplicant.application_id,
                        campaignID: requestCampaignID,
                        workspaceID: requestWorkspaceID,
                        expectedOwnerID: actorID
                    )
                    guard BrandApplicantContextPolicy.acceptsQueueRequest(
                        requestGeneration: current, currentGeneration: generation,
                        requestCampaignID: requestCampaignID, currentCampaignID: campaignID,
                        requestWorkspaceID: requestWorkspaceID, currentWorkspaceID: workspaceID,
                        requestCampaignVersion: requestCampaignVersion,
                        currentCampaignVersion: campaignVersion
                    ) else { return }
                    guard await queueOwnerIsCurrent(actorID) else {
                        decisionActorID = nil
                        clearQueueAfterAccessFailure(.signInRequired)
                        return
                    }
                    refreshedOpenApplicant = detail?.applicant
                }
            }
            var recoveryRows = page.applicants
            for routedApplicant in [refreshedInitialApplicant, refreshedOpenApplicant].compactMap({ $0 })
                where !recoveryRows.contains(where: { $0.application_id == routedApplicant.application_id }) {
                recoveryRows.append(routedApplicant)
            }
            if case let .underReview(applicationID) = decisionNotice,
               !recoveryRows.contains(where: {
                   $0.application_id == applicationID && $0.application_state == .underReview
               }) {
                decisionNotice = nil
            }
            for applicant in recoveryRows {
                decisionRecoveryReady.remove(applicant.id)
            }
            recoverDecisionAttempts(for: recoveryRows, actorID: actorID)
            if let initialApplicant = refreshedInitialApplicant {
                if !openedInitialApplicant, canShowReviewContent {
                    openedInitialApplicant = true
                    sheetRoute = .applicant(initialApplicant)
                } else if sheetRoute?.applicant?.id == initialApplicant.id {
                    // A deep link may race with another decision after its exact
                    // detail read. Replace the open sheet with the queue's newer
                    // server state before leaving decision controls available.
                    sheetRoute = .applicant(initialApplicant)
                }
            } else if let initialApplicant = scopedInitialApplicant,
                      sheetRoute?.applicant?.id == initialApplicant.id {
                // The exact route no longer resolves. Do not keep showing its
                // stale private profile or leave obsolete decision controls open.
                sheetRoute = nil
            }
            if let openSheetApplicationID,
               let currentlyOpen = sheetRoute?.applicant,
               currentlyOpen.id == openSheetApplicationID,
               currentlyOpen.id != refreshedInitialApplicant?.id {
                if let refreshedOpenApplicant,
                   refreshedOpenApplicant.id == currentlyOpen.id {
                    sheetRoute = .applicant(refreshedOpenApplicant)
                } else {
                    // If the exact application was removed or is no longer
                    // visible to this workspace, close its stale private sheet.
                    sheetRoute = nil
                }
            }
            loading = false
            refreshing = false
            refreshFailed = false
            await flushPendingRealtimeRefresh()
        } catch {
            guard BrandApplicantContextPolicy.acceptsQueueRequest(
                requestGeneration: current, currentGeneration: generation,
                requestCampaignID: requestCampaignID, currentCampaignID: campaignID,
                requestWorkspaceID: requestWorkspaceID, currentWorkspaceID: workspaceID,
                requestCampaignVersion: requestCampaignVersion,
                currentCampaignVersion: campaignVersion
            ) else { return }
            let failure = queueFailure(for: error)
            if failure != .temporary {
                if failure == .signInRequired {
                    decisionActorID = nil
                    clearLocalDecisionRecovery()
                }
                clearQueueAfterAccessFailure(failure)
            } else {
                loadFailure = failure
                if case .underReview = decisionNotice { decisionNotice = nil }
            }
            failed = applicants.isEmpty
            refreshFailed = !applicants.isEmpty || sheetRoute?.applicant != nil
            loading = false
            refreshing = false
            await flushPendingRealtimeRefresh()
        }
    }

    private func queueOwnerIsCurrent(_ expectedOwnerID: UUID) async -> Bool {
        return BrandApplicantContextPolicy.matchesQueueOwner(
            expectedOwnerID: expectedOwnerID,
            currentOwnerID: hasCurrentReviewSession ? reviewSession?.ownerID : nil
        )
    }

    @MainActor private func decisionOwnerIsCurrent(_ expectedOwnerID: UUID) async -> Bool {
        guard decisionActorID == expectedOwnerID,
              await queueOwnerIsCurrent(expectedOwnerID) else {
            await refresh(clearResults: true)
            return false
        }
        return decisionActorID == expectedOwnerID && canReviewApplicants
    }

    @MainActor private func watchReviewAccess() async {
        guard scenePhase == .active, reviewSession != nil else { return }
        while scenePhase == .active, !Task.isCancelled {
            await checkReviewAccess()
            do { try await Task.sleep(for: .seconds(15)) }
            catch { return }
        }
    }

    @MainActor private func checkReviewAccess() async {
        guard scenePhase == .active, !Task.isCancelled, hasCurrentReviewSession,
              let session = reviewSession else { return }
        let request = UUID()
        reviewAccessRequestID = request
        let requestedCampaignID = campaignID
        let requestedWorkspaceID = workspaceID
        func isCurrent() -> Bool {
            !Task.isCancelled && scenePhase == .active && reviewAccessRequestID == request
                && campaignID == requestedCampaignID && workspaceID == requestedWorkspaceID
                && reviewSession == session && hasCurrentReviewSession
        }
        do {
            let allowed = try await BrandApplicantsService.canReview(
                campaignID: requestedCampaignID, workspaceID: requestedWorkspaceID, expectedSession: session
            )
            guard isCurrent() else { return }
            if allowed {
                let firstVerification = !didVerifyReviewAccess
                didVerifyReviewAccess = true
                reviewAccess = .available
                if loadFailure == .accessDenied ||
                    (firstVerification && !refreshing && !openedInitialApplicant && scopedInitialApplicant != nil) {
                    await refresh()
                }
            } else {
                clearQueueAfterAccessFailure(.accessDenied)
            }
        } catch {
            guard isCurrent() else { return }
            let failure = queueFailure(for: error)
            if failure == .temporary {
                reviewAccess = .retryRequired
            } else {
                clearQueueAfterAccessFailure(failure)
            }
        }
    }

    @MainActor private func listenForRealtimeInvalidations() async {
        guard BrandApplicantsRealtimeRefreshPolicy.shouldListen(
            isSceneActive: scenePhase == .active,
            isCancelled: Task.isCancelled
        ) else { return }

        while BrandApplicantsRealtimeRefreshPolicy.shouldListen(
            isSceneActive: scenePhase == .active,
            isCancelled: Task.isCancelled
        ) {
            do {
                let client = try CosignBackend.client
                let ownerID = try await client.auth.session.user.id
                if let realtimeOwnerID, realtimeOwnerID != ownerID {
                    await refresh(clearResults: true)
                    continue
                }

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
                        guard BrandApplicantsRealtimeRefreshPolicy.shouldListen(
                            isSceneActive: scenePhase == .active,
                            isCancelled: Task.isCancelled
                        ) else { break }
                        if case .subscribed = status {
                            if hasSubscribed {
                                let currentOwnerID = try? await client.auth.session.user.id
                                guard currentOwnerID == ownerID else {
                                    await refresh(clearResults: true)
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
                                nanoseconds: BrandApplicantsRealtimeRefreshPolicy
                                    .reconnectGraceNanoseconds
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
                        guard BrandApplicantsRealtimeRefreshPolicy.shouldReplaceUnsubscribedChannel(
                            hasSubscribed: hasSubscribed,
                            isStillUnsubscribed: stillUnsubscribed,
                            isSceneActive: scenePhase == .active,
                            isCancelled: Task.isCancelled
                        ), realtimeOwnerID == ownerID,
                           let currentOwnerID = try? await client.auth.session.user.id,
                           currentOwnerID == ownerID else { continue }

                        await client.removeChannel(channel)
                        realtimeConnectionGeneration += 1
                        return
                    }
                }

                do {
                    try await channel.subscribeWithError()
                    guard BrandApplicantsRealtimeRefreshPolicy.shouldListen(
                        isSceneActive: scenePhase == .active,
                        isCancelled: Task.isCancelled
                    ) else {
                        reconnectTask.cancel()
                        await client.removeChannel(channel)
                        return
                    }

                    let currentOwnerID = try? await client.auth.session.user.id
                    guard currentOwnerID == ownerID else {
                        await refresh(clearResults: true)
                        reconnectTask.cancel()
                        await client.removeChannel(channel)
                        continue
                    }
                    // Re-read after joining so an applicant or decision event
                    // between the initial request and subscription is not lost.
                    scheduleRealtimeRefresh()

                    for await _ in updates {
                        guard BrandApplicantsRealtimeRefreshPolicy.shouldListen(
                            isSceneActive: scenePhase == .active,
                            isCancelled: Task.isCancelled
                        ) else { break }
                        let authenticatedOwnerID = try? await client.auth.session.user.id
                        guard authenticatedOwnerID == ownerID else {
                            await refresh(clearResults: true)
                            break
                        }
                        scheduleRealtimeRefresh()
                    }
                } catch {
                    // Applicant review stays usable with pull-to-refresh if
                    // the private Realtime channel is temporarily unavailable.
                }
                reconnectTask.cancel()
                await client.removeChannel(channel)
            } catch {
                // Auth or channel setup can recover while this route is open.
            }

            guard await waitForRealtimeRetry() else { return }
            await refresh()
        }
    }

    @MainActor private func scheduleRealtimeRefresh() {
        realtimeRefreshPending = true
        realtimeDebounceTask?.cancel()
        realtimeDebounceTask = Task { @MainActor in
            do {
                try await Task.sleep(
                    nanoseconds: BrandApplicantsRealtimeRefreshPolicy.invalidationDebounceNanoseconds
                )
            } catch {
                return
            }
            guard !Task.isCancelled else { return }
            await flushPendingRealtimeRefresh()
        }
    }

    @MainActor private func flushPendingRealtimeRefresh() async {
        guard realtimeRefreshPending,
              BrandApplicantsRealtimeRefreshPolicy.shouldListen(
                isSceneActive: scenePhase == .active,
                isCancelled: Task.isCancelled
              ) else { return }
        guard !loading && !refreshing && !loadingMore else {
            scheduleRealtimeRefresh()
            return
        }
        realtimeRefreshPending = false
        realtimeDebounceTask = nil
        await refresh()
    }

    @MainActor private func waitForRealtimeRetry() async -> Bool {
        do {
            try await Task.sleep(
                nanoseconds: BrandApplicantsRealtimeRefreshPolicy.reconnectIntervalNanoseconds
            )
        } catch {
            return false
        }
        return BrandApplicantsRealtimeRefreshPolicy.shouldListen(
            isSceneActive: scenePhase == .active,
            isCancelled: Task.isCancelled
        )
    }

    @MainActor private func watchAuthChanges() async {
        guard let client = try? CosignBackend.client else { return }
        for await _ in client.auth.authStateChanges {
            guard !Task.isCancelled else { return }
            let nextSession = client.auth.currentSession.map(EmailAuthService.recoveryIdentity)
            realtimeOwnerID = nextSession?.ownerID
            guard nextSession != reviewSession else { continue }
            reviewSession = nextSession
            resetForContextChange()
            // Refresh after sign-out too so the reset loading state resolves to
            // the queue's sign-in-required state instead of spinning forever.
            await refresh(clearResults: true)
            realtimeConnectionGeneration += 1
        }
    }

    private func clearQueueAfterAccessFailure(_ failure: QueueFailure) {
        generation += 1
        decisionContextGeneration += 1
        reviewAccess = .retryRequired
        didVerifyReviewAccess = false
        reviewAccessRequestID = UUID()
        activeDecisionOperationID = nil
        clearLocalDecisionRecovery()
        decisionNotice = nil
        if failure == .signInRequired {
            decisionActorID = nil
        }
        loadFailure = failure
        applicants = []
        cursor = nil
        sheetRoute = nil
        failed = true
        refreshFailed = false
        loading = false
        refreshing = false
        loadingMore = false
        moreFailed = false
        openedInitialApplicant = false
    }

    private func clearDecisionAttempt(_ attempt: BrandApplicantDecisionAttempt) -> Bool {
        do {
            try BrandApplicantDecisionAttemptStore.clear(attempt)
            return true
        } catch {
            return false
        }
    }

    private func ownerChangeMessage(for error: Error) -> String? {
        guard let applicantError = error as? BrandApplicantsError else { return nil }
        switch applicantError {
        case .ownerChanged:
            return "The Brand account changed before this decision was sent. Sign in to the account that started it to retry."
        case .ownerChangedAfterRequest:
            return "The decision was saved for the original Brand account. Sign in to that account to confirm it."
        default:
            return nil
        }
    }

    private func decisionResponseIsCurrent(
        generation requestGeneration: Int, campaignID requestCampaignID: UUID,
        workspaceID requestWorkspaceID: UUID,
        actorID requestActorID: UUID, operationID: UUID
    ) -> Bool {
        hasCurrentReviewSession && BrandApplicantContextPolicy.acceptsDecisionResponse(
            requestGeneration: requestGeneration,
            currentGeneration: decisionContextGeneration,
            requestCampaignID: requestCampaignID,
            currentCampaignID: campaignID,
            requestWorkspaceID: requestWorkspaceID,
            currentWorkspaceID: workspaceID,
            requestActorID: requestActorID,
            currentActorID: decisionActorID,
            operationID: operationID,
            activeOperationID: activeDecisionOperationID
        )
    }

    private func acknowledgedDecisionIsCurrent(
        _ attempt: BrandApplicantDecisionAttempt,
        state: CosignApplicationState,
        generation: Int, operationID: UUID
    ) -> Bool {
        guard let attemptWorkspaceID = attempt.workspaceID,
              decisionResponseIsCurrent(
                generation: generation, campaignID: attempt.campaignID,
                workspaceID: attemptWorkspaceID, actorID: attempt.actorID, operationID: operationID
              ),
              let applicant = sheetRoute?.applicant,
              BrandApplicantContextPolicy.matchesDecisionAttemptContext(
                expectedCampaignID: applicant.campaign_id,
                expectedWorkspaceID: workspaceID,
                expectedApplicationID: applicant.application_id,
                expectedCampaignVersion: applicant.campaign_version,
                attemptCampaignID: attempt.campaignID,
                attemptWorkspaceID: attemptWorkspaceID,
                attemptApplicationID: attempt.applicationID,
                attemptCampaignVersion: attempt.campaignVersion
              ) else { return false }
        return BrandApplicantDecisionFreshnessPolicy.showsAcknowledgment(
            acknowledgedState: state,
            currentState: applicant.application_state,
            isRefreshing: refreshing,
            refreshFailed: failed || refreshFailed
        )
    }

    private func clearLocalDecisionRecovery() {
        pendingPasses = [:]
        passErrors = [:]
        passBusyID = nil
        pendingReviews = [:]
        reviewErrors = [:]
        reviewBusyID = nil
        pendingAccepts = [:]
        acceptErrors = [:]
        acceptBusyID = nil
        decisionRecoveryReady = []
        decisionRecoveryBlocked = []
        decisionRecoveryMessages = [:]
    }

    private func recoverDecisionAttempts(
        for applicants: [BrandApplicantRow], actorID: UUID
    ) {
        for applicant in applicants {
            pendingPasses[applicant.id] = nil
            passErrors[applicant.id] = nil
            pendingReviews[applicant.id] = nil
            reviewErrors[applicant.id] = nil
            pendingAccepts[applicant.id] = nil
            acceptErrors[applicant.id] = nil
            decisionRecoveryBlocked.remove(applicant.id)
            decisionRecoveryMessages[applicant.id] = nil
            do {
                if [.accepted, .passed, .withdrawnByCreator, .campaignClosed]
                    .contains(applicant.application_state) {
                    do {
                        try BrandApplicantDecisionAttemptStore.clearAll(
                            actorID: actorID,
                            campaignID: campaignID,
                            applicationID: applicant.id
                        )
                    } catch {
                        // An accepted application's deal is opened with a read.
                        // Its completed mutation attempt cannot block that read.
                        if applicant.application_state != .accepted {
                            decisionRecoveryBlocked.insert(applicant.id)
                            decisionRecoveryMessages[applicant.id] =
                                "This application is closed, but a saved decision retry couldn’t be cleared. Reload before taking another action."
                        }
                    }
                    decisionRecoveryReady.insert(applicant.id)
                    continue
                }
                let attempts = try BrandApplicantDecisionAttemptStore.load(
                    actorID: actorID,
                    campaignID: campaignID,
                    applicationID: applicant.id
                )
                guard attempts.count <= 1 else {
                    decisionRecoveryBlocked.insert(applicant.id)
                    decisionRecoveryMessages[applicant.id] =
                        "A previous decision needs to be reloaded before another action can be taken."
                    decisionRecoveryReady.insert(applicant.id)
                    continue
                }
                guard let attempt = attempts.first else {
                    decisionRecoveryReady.insert(applicant.id)
                    continue
                }
                guard BrandApplicantContextPolicy.matchesDecisionAttemptContext(
                    expectedCampaignID: campaignID,
                    expectedWorkspaceID: workspaceID,
                    expectedApplicationID: applicant.id,
                    expectedCampaignVersion: applicant.campaign_version,
                    attemptCampaignID: attempt.campaignID,
                    attemptWorkspaceID: attempt.workspaceID,
                    attemptApplicationID: attempt.applicationID,
                    attemptCampaignVersion: attempt.campaignVersion
                ), applicant.campaign_id == campaignID else {
                    decisionRecoveryBlocked.insert(applicant.id)
                    decisionRecoveryMessages[applicant.id] =
                        "The saved decision belongs to a different campaign, workspace, or brief version. Reload before taking another action."
                    decisionRecoveryReady.insert(applicant.id)
                    continue
                }
                switch attempt.operation {
                case .pass:
                    pendingPasses[applicant.id] = BrandPassAttempt(
                        actorID: attempt.actorID,
                        applicationID: applicant.id,
                        expectedState: attempt.expectedState,
                        requestID: attempt.requestID
                    )
                    passErrors[applicant.id] =
                        "An earlier pass may have completed. Retry to confirm the same decision."
                case .accept:
                    pendingAccepts[applicant.id] = BrandAcceptAttempt(
                        actorID: attempt.actorID,
                        applicationID: applicant.id,
                        expectedState: attempt.expectedState,
                        requestID: attempt.requestID
                    )
                    acceptErrors[applicant.id] =
                        "An earlier acceptance may have saved. Check its status before trying again."
                case .markUnderReview:
                    if applicant.application_state == .underReview {
                        if clearDecisionAttempt(attempt) {
                            decisionRecoveryReady.insert(applicant.id)
                        } else {
                            decisionRecoveryBlocked.insert(applicant.id)
                            decisionRecoveryMessages[applicant.id] =
                                "Review status was updated, but the saved retry couldn’t be cleared. Reload before taking another action."
                            decisionRecoveryReady.insert(applicant.id)
                        }
                        continue
                    }
                    guard attempt.workspaceID == workspaceID,
                          attempt.campaignVersion == applicant.campaign_version,
                          applicant.campaign_id == campaignID else {
                        decisionRecoveryBlocked.insert(applicant.id)
                        decisionRecoveryMessages[applicant.id] =
                            "The saved review update belongs to a different campaign version or workspace. Reload before taking another action."
                        decisionRecoveryReady.insert(applicant.id)
                        continue
                    }
                    pendingReviews[applicant.id] = BrandMarkUnderReviewAttempt(
                        actorID: attempt.actorID,
                        campaignID: attempt.campaignID,
                        workspaceID: workspaceID,
                        applicationID: applicant.id,
                        campaignVersion: applicant.campaign_version,
                        expectedState: attempt.expectedState,
                        requestID: attempt.requestID
                    )
                    reviewErrors[applicant.id] =
                        "An earlier review update may have completed. Retry to confirm the same update."
                }
                decisionRecoveryReady.insert(applicant.id)
            } catch {
                decisionRecoveryBlocked.insert(applicant.id)
                decisionRecoveryMessages[applicant.id] =
                    "A previous decision couldn’t be recovered. Reload before taking another action."
                decisionRecoveryReady.insert(applicant.id)
            }
        }
    }

    private func queueFailure(for error: Error) -> QueueFailure {
        if let applicantError = error as? BrandApplicantsError,
           case .accessDenied = applicantError {
            return .accessDenied
        }
        guard let error = error as? PostgrestError else { return .temporary }
        if error.code == "42501" { return .accessDenied }
        if BrandApplicantContextPolicy.isSignInFailure(code: error.code) {
            return .signInRequired
        }
        return .temporary
    }

    private func loadMore() async {
        guard let cursor, !loadingMore, let requestActorID = decisionActorID else { return }
        let current = generation
        let requestCampaignID = campaignID
        let requestWorkspaceID = workspaceID
        let requestCampaignVersion = campaignVersion
        let requestFilter = filter
        let requestSearch = search
        loadingMore = true
        moreFailed = false
        do {
            let page = try await BrandApplicantsService.list(
                campaignID: requestCampaignID, expectedOwnerID: requestActorID,
                version: requestCampaignVersion, filter: requestFilter,
                search: requestSearch, before: cursor
            )
            guard BrandApplicantContextPolicy.acceptsQueueRequest(
                requestGeneration: current, currentGeneration: generation,
                requestCampaignID: requestCampaignID, currentCampaignID: campaignID,
                requestWorkspaceID: requestWorkspaceID, currentWorkspaceID: workspaceID,
                requestCampaignVersion: requestCampaignVersion,
                currentCampaignVersion: campaignVersion
            ) else { return }
            guard decisionActorID == requestActorID,
                  await queueOwnerIsCurrent(requestActorID) else {
                decisionActorID = nil
                clearQueueAfterAccessFailure(.signInRequired)
                return
            }
            let seen = Set(applicants.map(\.application_id))
            let newApplicants = page.applicants.filter { !seen.contains($0.application_id) }
            applicants += newApplicants
            self.cursor = page.nextCursor
            for applicant in newApplicants {
                decisionRecoveryReady.remove(applicant.id)
            }
            if let actorID = decisionActorID {
                recoverDecisionAttempts(for: newApplicants, actorID: actorID)
            } else {
                for applicant in newApplicants {
                    decisionRecoveryBlocked.insert(applicant.id)
                    decisionRecoveryMessages[applicant.id] =
                        "Sign in again, then reload before taking a decision."
                    decisionRecoveryReady.insert(applicant.id)
                }
            }
        } catch {
            if BrandApplicantContextPolicy.acceptsQueueRequest(
                requestGeneration: current, currentGeneration: generation,
                requestCampaignID: requestCampaignID, currentCampaignID: campaignID,
                requestWorkspaceID: requestWorkspaceID, currentWorkspaceID: workspaceID,
                requestCampaignVersion: requestCampaignVersion,
                currentCampaignVersion: campaignVersion
            ) {
                let failure = queueFailure(for: error)
                if failure == .temporary {
                    moreFailed = true
                } else {
                    clearQueueAfterAccessFailure(failure)
                }
            }
        }
        if BrandApplicantContextPolicy.acceptsQueueRequest(
            requestGeneration: current, currentGeneration: generation,
            requestCampaignID: requestCampaignID, currentCampaignID: campaignID,
            requestWorkspaceID: requestWorkspaceID, currentWorkspaceID: workspaceID,
            requestCampaignVersion: requestCampaignVersion,
            currentCampaignVersion: campaignVersion
        ) {
            loadingMore = false
            await flushPendingRealtimeRefresh()
        }
    }

    @MainActor private func sendPass(_ applicant: BrandApplicantRow, retry: Bool) async {
        guard canReviewApplicants, passBusyID == nil, reviewBusyID == nil, acceptBusyID == nil,
              !refreshing, !refreshFailed,
              pendingAccepts[applicant.id] == nil, pendingReviews[applicant.id] == nil,
              applicant.campaign_id == campaignID, applicant.campaign_version > 0,
              !decisionRecoveryBlocked.contains(applicant.id),
              decisionRecoveryReady.contains(applicant.id),
              let actorID = decisionActorID else { return }
        guard await decisionOwnerIsCurrent(actorID) else { return }
        let attempt: BrandPassAttempt
        if retry {
            guard let original = pendingPasses[applicant.id],
                  original.actorID == actorID,
                  original.applicationID == applicant.id,
                  (original.expectedState == .submitted || original.expectedState == .underReview) else { return }
            attempt = original
        } else {
            guard pendingPasses[applicant.id] == nil,
                  applicant.application_state == .submitted ||
                    applicant.application_state == .underReview else { return }
            attempt = BrandPassAttempt(
                actorID: actorID,
                applicationID: applicant.id,
                expectedState: applicant.application_state,
                requestID: UUID()
            )
        }
        let requestCampaignID = campaignID
        let requestWorkspaceID = workspaceID
        let requestContextGeneration = decisionContextGeneration
        let operationID = UUID()
        let savedAttempt = BrandApplicantDecisionAttempt(
            actorID: actorID,
            campaignID: requestCampaignID,
            workspaceID: requestWorkspaceID,
            applicationID: applicant.id,
            campaignVersion: applicant.campaign_version,
            operation: .pass,
            expectedState: attempt.expectedState,
            requestID: attempt.requestID
        )
        activeDecisionOperationID = operationID
        passBusyID = applicant.id
        defer {
            if activeDecisionOperationID == operationID {
                activeDecisionOperationID = nil
                if passBusyID == applicant.id { passBusyID = nil }
            }
        }

        do {
            let currentActorID = try await CosignBackend.client.auth.session.user.id
            guard decisionResponseIsCurrent(
                generation: requestContextGeneration, campaignID: requestCampaignID,
                workspaceID: requestWorkspaceID,
                actorID: actorID, operationID: operationID
            ) else { return }
            guard currentActorID == actorID else {
                await refresh(clearResults: true)
                return
            }
        } catch {
            guard decisionResponseIsCurrent(
                generation: requestContextGeneration, campaignID: requestCampaignID,
                workspaceID: requestWorkspaceID,
                actorID: actorID, operationID: operationID
            ) else { return }
            decisionActorID = nil
            clearQueueAfterAccessFailure(.signInRequired)
            return
        }

        do {
            let currentWorkspaceID = try await BrandApplicantsService.workspaceID(
                campaignID: requestCampaignID, expectedOwnerID: actorID
            )
            guard decisionResponseIsCurrent(
                generation: requestContextGeneration, campaignID: requestCampaignID,
                workspaceID: requestWorkspaceID,
                actorID: actorID, operationID: operationID
            ) else { return }
            guard BrandApplicantContextPolicy.matchesDecisionWorkspace(
                expectedWorkspaceID: requestWorkspaceID,
                currentWorkspaceID: currentWorkspaceID
            ) else {
                clearQueueAfterAccessFailure(.accessDenied)
                return
            }
        } catch let error as PostgrestError {
            guard decisionResponseIsCurrent(
                generation: requestContextGeneration, campaignID: requestCampaignID,
                workspaceID: requestWorkspaceID,
                actorID: actorID, operationID: operationID
            ) else { return }
            if BrandApplicantContextPolicy.isAuthorizationFailure(code: error.code) {
                clearQueueAfterAccessFailure(
                    error.code == "42501" ? .accessDenied : .signInRequired
                )
            } else {
                passErrors[applicant.id] =
                    "Couldn’t confirm workspace access. Reload applicants before passing."
            }
            return
        } catch {
            guard decisionResponseIsCurrent(
                generation: requestContextGeneration, campaignID: requestCampaignID,
                workspaceID: requestWorkspaceID,
                actorID: actorID, operationID: operationID
            ) else { return }
            passErrors[applicant.id] =
                "Couldn’t confirm workspace access. Reload applicants before passing."
            return
        }

        guard decisionResponseIsCurrent(
            generation: requestContextGeneration, campaignID: requestCampaignID,
            workspaceID: requestWorkspaceID,
            actorID: actorID, operationID: operationID
        ) else { return }
        guard canReviewApplicants else { return }
        do {
            try BrandApplicantDecisionAttemptStore.save(savedAttempt)
            pendingPasses[applicant.id] = attempt
        } catch {
            decisionRecoveryBlocked.insert(applicant.id)
            decisionRecoveryMessages[applicant.id] =
                "Couldn’t save a secure retry. No decision was sent."
            return
        }
        passErrors[applicant.id] = nil
        decisionNotice = nil
        do {
            // Reuse the exact stored request ID after any interrupted response.
            _ = try await BrandApplicantsService.pass(attempt)
            guard decisionResponseIsCurrent(
                generation: requestContextGeneration, campaignID: requestCampaignID,
                workspaceID: requestWorkspaceID,
                actorID: actorID, operationID: operationID
            ) else { return }
            let attemptCleared = clearDecisionAttempt(savedAttempt)
            if attemptCleared {
                pendingPasses[applicant.id] = nil
                passErrors[applicant.id] = nil
                decisionRecoveryBlocked.remove(applicant.id)
                decisionRecoveryMessages[applicant.id] = nil
            } else {
                // The pass is confirmed. Keep its Keychain request intact and
                // block another decision until a reload can clear the record.
                decisionRecoveryBlocked.insert(applicant.id)
                decisionRecoveryMessages[applicant.id] =
                    "The application passed, but its saved retry couldn’t be cleared. Reload before taking another action."
            }
            await refresh()
            guard acknowledgedDecisionIsCurrent(
                savedAttempt, state: .passed, generation: requestContextGeneration, operationID: operationID
            ) else { return }
            if !decisionRecoveryBlocked.contains(applicant.id) {
                decisionNotice = .passed
                sheetRoute = nil
            }
        } catch let error as PostgrestError {
            let isCurrent = decisionResponseIsCurrent(
                generation: requestContextGeneration, campaignID: requestCampaignID,
                workspaceID: requestWorkspaceID,
                actorID: actorID, operationID: operationID
            )
            let authorizationFailure = BrandApplicantContextPolicy.isAuthorizationFailure(
                code: error.code
            )
            if retry && authorizationFailure {
                if isCurrent {
                    passErrors[applicant.id] =
                        "Sign-in or workspace access changed. Restore access, then retry to check this decision."
                }
            } else if ["22023", "23505", "42501", "P0001", "28000"]
                .contains(error.code) {
                let attemptCleared = clearDecisionAttempt(savedAttempt)
                guard isCurrent else { return }
                if attemptCleared {
                    pendingPasses[applicant.id] = nil
                    passErrors[applicant.id] = error.code == "P0001"
                        ? "This application changed while you were reviewing it. Reload to see its current state."
                        : "The decision was rejected. Reload before trying again."
                } else {
                    decisionRecoveryBlocked.insert(applicant.id)
                    decisionRecoveryMessages[applicant.id] =
                        "The server responded, but the saved retry couldn’t be cleared. Reload before deciding again."
                }
            } else {
                if isCurrent {
                    passErrors[applicant.id] =
                        "The decision may have saved. Retry the original decision to confirm it."
                }
            }
            if authorizationFailure && isCurrent {
                clearQueueAfterAccessFailure(
                    error.code == "42501" ? .accessDenied : .signInRequired
                )
            }
        } catch {
            if decisionResponseIsCurrent(
                generation: requestContextGeneration, campaignID: requestCampaignID,
                workspaceID: requestWorkspaceID,
                actorID: actorID, operationID: operationID
            ) {
                passErrors[applicant.id] = ownerChangeMessage(for: error)
                    ?? "The decision may have saved. Retry the original decision to confirm it."
            }
        }
    }

    @MainActor private func sendMarkUnderReview(
        _ applicant: BrandApplicantRow, retry: Bool
    ) async {
        guard canReviewApplicants, reviewBusyID == nil, passBusyID == nil, acceptBusyID == nil,
              !refreshing, !refreshFailed,
              pendingPasses[applicant.id] == nil,
              pendingAccepts[applicant.id] == nil,
              !decisionRecoveryBlocked.contains(applicant.id),
              decisionRecoveryReady.contains(applicant.id),
              applicant.campaign_id == campaignID,
              applicant.campaign_version > 0,
              let actorID = decisionActorID else { return }
        guard await decisionOwnerIsCurrent(actorID) else { return }

        let attempt: BrandMarkUnderReviewAttempt
        if retry {
            guard let original = pendingReviews[applicant.id],
                  original.actorID == actorID,
                  original.expectedState == .submitted,
                  original.campaignID == campaignID,
                  original.workspaceID == workspaceID,
                  original.applicationID == applicant.id,
                  original.campaignVersion == applicant.campaign_version else { return }
            attempt = original
        } else {
            guard applicant.application_state == .submitted,
                  pendingReviews[applicant.id] == nil else { return }
            attempt = BrandMarkUnderReviewAttempt(
                actorID: actorID,
                campaignID: campaignID,
                workspaceID: workspaceID,
                applicationID: applicant.id,
                campaignVersion: applicant.campaign_version,
                expectedState: .submitted,
                requestID: UUID()
            )
        }

        let requestCampaignID = campaignID
        let requestWorkspaceID = workspaceID
        let requestContextGeneration = decisionContextGeneration
        let operationID = UUID()
        let savedAttempt = BrandApplicantDecisionAttempt(
            actorID: actorID,
            campaignID: requestCampaignID,
            workspaceID: requestWorkspaceID,
            applicationID: applicant.id,
            campaignVersion: applicant.campaign_version,
            operation: .markUnderReview,
            expectedState: .submitted,
            requestID: attempt.requestID
        )
        activeDecisionOperationID = operationID
        reviewBusyID = applicant.id
        defer {
            if activeDecisionOperationID == operationID {
                activeDecisionOperationID = nil
                if reviewBusyID == applicant.id { reviewBusyID = nil }
            }
        }

        do {
            let currentActorID = try await CosignBackend.client.auth.session.user.id
            guard decisionResponseIsCurrent(
                generation: requestContextGeneration, campaignID: requestCampaignID,
                workspaceID: requestWorkspaceID,
                actorID: actorID, operationID: operationID
            ) else { return }
            guard currentActorID == actorID else {
                await refresh(clearResults: true)
                return
            }
        } catch {
            guard decisionResponseIsCurrent(
                generation: requestContextGeneration, campaignID: requestCampaignID,
                workspaceID: requestWorkspaceID,
                actorID: actorID, operationID: operationID
            ) else { return }
            decisionActorID = nil
            clearQueueAfterAccessFailure(.signInRequired)
            return
        }

        do {
            let currentWorkspaceID = try await BrandApplicantsService.workspaceID(
                campaignID: requestCampaignID, expectedOwnerID: actorID
            )
            guard decisionResponseIsCurrent(
                generation: requestContextGeneration, campaignID: requestCampaignID,
                workspaceID: requestWorkspaceID,
                actorID: actorID, operationID: operationID
            ) else { return }
            guard BrandApplicantContextPolicy.matchesDecisionWorkspace(
                expectedWorkspaceID: requestWorkspaceID,
                currentWorkspaceID: currentWorkspaceID
            ) else {
                clearQueueAfterAccessFailure(.accessDenied)
                return
            }
        } catch let error as PostgrestError {
            guard decisionResponseIsCurrent(
                generation: requestContextGeneration, campaignID: requestCampaignID,
                workspaceID: requestWorkspaceID,
                actorID: actorID, operationID: operationID
            ) else { return }
            if BrandApplicantContextPolicy.isAuthorizationFailure(code: error.code) {
                clearQueueAfterAccessFailure(
                    error.code == "42501" ? .accessDenied : .signInRequired
                )
            } else {
                reviewErrors[applicant.id] =
                    "Couldn’t confirm workspace access. Reload applicants before updating this status."
            }
            return
        } catch {
            guard decisionResponseIsCurrent(
                generation: requestContextGeneration, campaignID: requestCampaignID,
                workspaceID: requestWorkspaceID,
                actorID: actorID, operationID: operationID
            ) else { return }
            reviewErrors[applicant.id] =
                "Couldn’t confirm workspace access. Reload applicants before updating this status."
            return
        }

        guard decisionResponseIsCurrent(
            generation: requestContextGeneration, campaignID: requestCampaignID,
            workspaceID: requestWorkspaceID,
            actorID: actorID, operationID: operationID
        ) else { return }
        guard canReviewApplicants else { return }
        do {
            try BrandApplicantDecisionAttemptStore.save(savedAttempt)
            pendingReviews[applicant.id] = attempt
        } catch {
            decisionRecoveryBlocked.insert(applicant.id)
            decisionRecoveryMessages[applicant.id] =
                "Couldn’t save a secure retry. No review update was sent."
            return
        }
        reviewErrors[applicant.id] = nil
        decisionNotice = nil
        do {
            let state = try await BrandApplicantsService.markUnderReview(attempt)
            guard decisionResponseIsCurrent(
                generation: requestContextGeneration, campaignID: requestCampaignID,
                workspaceID: requestWorkspaceID,
                actorID: actorID, operationID: operationID
            ) else { return }

            if clearDecisionAttempt(savedAttempt) {
                pendingReviews[applicant.id] = nil
                reviewErrors[applicant.id] = nil
                decisionRecoveryBlocked.remove(applicant.id)
                decisionRecoveryMessages[applicant.id] = nil
            } else {
                decisionRecoveryBlocked.insert(applicant.id)
                decisionRecoveryMessages[applicant.id] =
                    "Review status was updated, but the saved retry couldn’t be cleared. Reload before taking another action."
            }
            await refresh()
            guard acknowledgedDecisionIsCurrent(
                savedAttempt, state: state, generation: requestContextGeneration, operationID: operationID
            ) else { return }
            decisionNotice = .underReview(applicationID: applicant.id)
        } catch let error as PostgrestError {
            guard decisionResponseIsCurrent(
                generation: requestContextGeneration, campaignID: requestCampaignID,
                workspaceID: requestWorkspaceID,
                actorID: actorID, operationID: operationID
            ) else { return }
            if BrandApplicantContextPolicy.isAuthorizationFailure(code: error.code) {
                if retry {
                    reviewErrors[applicant.id] =
                        "Sign-in or workspace access changed. Restore access, then retry to check this update."
                } else {
                    let attemptCleared = clearDecisionAttempt(savedAttempt)
                    if attemptCleared {
                        pendingReviews[applicant.id] = nil
                        reviewErrors[applicant.id] =
                            "Workspace access changed. Reload before updating this status."
                    } else {
                        decisionRecoveryBlocked.insert(applicant.id)
                        decisionRecoveryMessages[applicant.id] =
                            "Workspace access changed, and the saved retry couldn’t be cleared. Reload before taking another action."
                    }
                }
                clearQueueAfterAccessFailure(
                    error.code == "42501" ? .accessDenied : .signInRequired
                )
            } else if BrandApplicantDecisionFailurePolicy.isUnderReviewRPCUnavailable(
                code: error.code
            ) {
                let attemptCleared = clearDecisionAttempt(savedAttempt)
                if attemptCleared {
                    pendingReviews[applicant.id] = nil
                    reviewErrors[applicant.id] =
                        "Review updates aren’t available yet. Reload before choosing another action."
                } else {
                    decisionRecoveryBlocked.insert(applicant.id)
                    decisionRecoveryMessages[applicant.id] =
                        "Review updates aren’t available, and the saved retry couldn’t be cleared. Reload before choosing another action."
                }
            } else if ["22023", "23505", "P0001"].contains(error.code) {
                let attemptCleared = clearDecisionAttempt(savedAttempt)
                if attemptCleared {
                    pendingReviews[applicant.id] = nil
                    reviewErrors[applicant.id] =
                        "This application changed while you were reviewing it. Reload to see its current status."
                } else {
                    decisionRecoveryBlocked.insert(applicant.id)
                    decisionRecoveryMessages[applicant.id] =
                        "The server rejected the update, but the saved retry couldn’t be cleared. Reload before taking another action."
                }
            } else {
                reviewErrors[applicant.id] =
                    "The review update may have saved. Retry the same action to confirm it."
            }
        } catch {
            guard decisionResponseIsCurrent(
                generation: requestContextGeneration, campaignID: requestCampaignID,
                workspaceID: requestWorkspaceID,
                actorID: actorID, operationID: operationID
            ) else { return }
            reviewErrors[applicant.id] = ownerChangeMessage(for: error)
                ?? "The review update may have saved. Retry the same action to confirm it."
        }
    }

    @MainActor private func openSavedDeal(_ applicant: BrandApplicantRow) async {
        guard canReviewApplicants, acceptBusyID == nil, passBusyID == nil, reviewBusyID == nil,
              !refreshing, !refreshFailed,
              applicant.campaign_id == campaignID, applicant.campaign_version > 0,
              let actorID = decisionActorID else { return }
        let requestGeneration = decisionContextGeneration
        let requestCampaignID = campaignID
        let requestWorkspaceID = workspaceID
        let savedAttempt: BrandApplicantDecisionAttempt?
        if applicant.application_state == .accepted {
            savedAttempt = nil
        } else {
            guard decisionRecoveryReady.contains(applicant.id),
                  !decisionRecoveryBlocked.contains(applicant.id),
                  let pending = pendingAccepts[applicant.id], pending.actorID == actorID,
                  pending.applicationID == applicant.id else { return }
            savedAttempt = BrandApplicantDecisionAttempt(
                actorID: actorID, campaignID: requestCampaignID, workspaceID: requestWorkspaceID,
                applicationID: applicant.id, campaignVersion: applicant.campaign_version,
                operation: .accept, expectedState: pending.expectedState, requestID: pending.requestID
            )
        }
        let operationID = UUID()
        activeDecisionOperationID = operationID
        acceptBusyID = applicant.id
        acceptErrors[applicant.id] = nil
        defer {
            if activeDecisionOperationID == operationID {
                activeDecisionOperationID = nil
                acceptBusyID = nil
            }
        }

        func lookupIsCurrent() -> Bool {
            guard !Task.isCancelled, !refreshFailed, canReviewApplicants,
                  (try? CosignBackend.client.auth.currentSession?.user.id) == actorID,
                  let openApplicant = sheetRoute?.applicant else { return false }
            if let savedAttempt {
                guard pendingAccepts[applicant.id].map({ $0.requestID == savedAttempt.requestID }) ?? true
                    else { return false }
            } else {
                guard openApplicant.application_state == .accepted else { return false }
            }
            return decisionResponseIsCurrent(
                generation: requestGeneration, campaignID: requestCampaignID,
                workspaceID: requestWorkspaceID, actorID: actorID, operationID: operationID
            ) && BrandApplicantContextPolicy.isSameDeepLinkQueueRecord(
                expectedCampaignID: requestCampaignID,
                initialApplicationID: applicant.application_id,
                initialCampaignID: applicant.campaign_id,
                initialCampaignVersion: applicant.campaign_version,
                queueApplicationID: openApplicant.application_id,
                queueCampaignID: openApplicant.campaign_id,
                queueCampaignVersion: openApplicant.campaign_version
            )
        }

        guard lookupIsCurrent() else { return }
        do {
            let dealID: UUID?
            if let savedAttempt {
                dealID = try await BrandApplicantsService.acceptanceReceipt(for: savedAttempt)
            } else {
                dealID = try await BrandApplicantsService.savedDealID(
                    for: applicant, workspaceID: requestWorkspaceID, expectedOwnerID: actorID
                )
            }
            guard lookupIsCurrent() else { return }
            guard let dealID else {
                if let savedAttempt {
                    await refresh()
                    guard lookupIsCurrent(), pendingAccepts[applicant.id]?.requestID == savedAttempt.requestID
                        else { return }
                    acceptErrors[applicant.id] = "Cosign hasn’t confirmed this acceptance. Retry acceptance to send the same request again."
                } else {
                    acceptErrors[applicant.id] = "The saved deal isn’t available with your current campaign access."
                }
                return
            }
            if let savedAttempt {
                confirmAcceptance(savedAttempt)
            }
            sheetRoute = .acceptedDeal(dealID: dealID, workspaceID: requestWorkspaceID)
            if savedAttempt != nil { await refresh() }
        } catch {
            guard lookupIsCurrent() else { return }
            if ownerChangeMessage(for: error) != nil {
                await refresh(clearResults: true)
            } else if queueFailure(for: error) == .signInRequired {
                clearQueueAfterAccessFailure(.signInRequired)
            } else if queueFailure(for: error) == .accessDenied {
                clearQueueAfterAccessFailure(.accessDenied)
            } else {
                acceptErrors[applicant.id] = savedAttempt == nil
                    ? "Couldn’t open the saved deal. Try again."
                    : "Couldn’t check acceptance. Try again."
            }
        }
    }

    @MainActor private func confirmAcceptance(_ attempt: BrandApplicantDecisionAttempt) {
        let applicationID = attempt.applicationID
        _ = clearDecisionAttempt(attempt)
        pendingAccepts[applicationID] = nil
        acceptErrors[applicationID] = nil
        decisionRecoveryBlocked.remove(applicationID)
        decisionRecoveryMessages[applicationID] = nil
        decisionNotice = .accepted
        applyDecision(.accepted, to: applicationID)
    }

    @MainActor private func sendAccept(_ applicant: BrandApplicantRow, retry: Bool) async {
        guard canReviewApplicants, acceptBusyID == nil, passBusyID == nil, reviewBusyID == nil,
              !refreshing, !refreshFailed, applicant.application_state != .accepted,
              pendingPasses[applicant.id] == nil, pendingReviews[applicant.id] == nil,
              applicant.campaign_id == campaignID, applicant.campaign_version > 0,
              !decisionRecoveryBlocked.contains(applicant.id),
              decisionRecoveryReady.contains(applicant.id),
              let actorID = decisionActorID else { return }
        guard await decisionOwnerIsCurrent(actorID) else { return }
        let attempt: BrandAcceptAttempt
        if retry {
            guard let original = pendingAccepts[applicant.id],
                  original.actorID == actorID,
                  original.applicationID == applicant.id,
                  (original.expectedState == .submitted || original.expectedState == .underReview) else { return }
            attempt = original
        } else {
            guard pendingAccepts[applicant.id] == nil,
                  applicant.application_state == .submitted ||
                    applicant.application_state == .underReview else { return }
            attempt = BrandAcceptAttempt(
                actorID: actorID,
                applicationID: applicant.id,
                expectedState: applicant.application_state,
                requestID: UUID()
            )
        }
        let requestCampaignID = campaignID
        let requestWorkspaceID = workspaceID
        let requestContextGeneration = decisionContextGeneration
        let operationID = UUID()
        let savedAttempt = BrandApplicantDecisionAttempt(
            actorID: actorID,
            campaignID: requestCampaignID,
            workspaceID: requestWorkspaceID,
            applicationID: applicant.id,
            campaignVersion: applicant.campaign_version,
            operation: .accept,
            expectedState: attempt.expectedState,
            requestID: attempt.requestID
        )
        activeDecisionOperationID = operationID
        acceptBusyID = applicant.id
        defer {
            if activeDecisionOperationID == operationID {
                activeDecisionOperationID = nil
                if acceptBusyID == applicant.id { acceptBusyID = nil }
            }
        }

        do {
            let currentActorID = try await CosignBackend.client.auth.session.user.id
            guard decisionResponseIsCurrent(
                generation: requestContextGeneration, campaignID: requestCampaignID,
                workspaceID: requestWorkspaceID,
                actorID: actorID, operationID: operationID
            ) else { return }
            guard currentActorID == actorID else {
                await refresh(clearResults: true)
                return
            }
        } catch {
            guard decisionResponseIsCurrent(
                generation: requestContextGeneration, campaignID: requestCampaignID,
                workspaceID: requestWorkspaceID,
                actorID: actorID, operationID: operationID
            ) else { return }
            decisionActorID = nil
            clearQueueAfterAccessFailure(.signInRequired)
            return
        }

        do {
            let currentWorkspaceID = try await BrandApplicantsService.workspaceID(
                campaignID: requestCampaignID, expectedOwnerID: actorID
            )
            guard decisionResponseIsCurrent(
                generation: requestContextGeneration, campaignID: requestCampaignID,
                workspaceID: requestWorkspaceID,
                actorID: actorID, operationID: operationID
            ) else { return }
            guard BrandApplicantContextPolicy.matchesDecisionWorkspace(
                expectedWorkspaceID: requestWorkspaceID,
                currentWorkspaceID: currentWorkspaceID
            ) else {
                clearQueueAfterAccessFailure(.accessDenied)
                return
            }
        } catch let error as PostgrestError {
            guard decisionResponseIsCurrent(
                generation: requestContextGeneration, campaignID: requestCampaignID,
                workspaceID: requestWorkspaceID,
                actorID: actorID, operationID: operationID
            ) else { return }
            if BrandApplicantContextPolicy.isAuthorizationFailure(code: error.code) {
                clearQueueAfterAccessFailure(
                    error.code == "42501" ? .accessDenied : .signInRequired
                )
            } else {
                acceptErrors[applicant.id] =
                    "Couldn’t confirm workspace access. Reload applicants before accepting."
            }
            return
        } catch {
            guard decisionResponseIsCurrent(
                generation: requestContextGeneration, campaignID: requestCampaignID,
                workspaceID: requestWorkspaceID,
                actorID: actorID, operationID: operationID
            ) else { return }
            acceptErrors[applicant.id] =
                "Couldn’t confirm workspace access. Reload applicants before accepting."
            return
        }

        guard decisionResponseIsCurrent(
            generation: requestContextGeneration, campaignID: requestCampaignID,
            workspaceID: requestWorkspaceID,
            actorID: actorID, operationID: operationID
        ) else { return }
        guard canReviewApplicants else { return }
        do {
            try BrandApplicantDecisionAttemptStore.save(savedAttempt)
            pendingAccepts[applicant.id] = attempt
        } catch {
            decisionRecoveryBlocked.insert(applicant.id)
            decisionRecoveryMessages[applicant.id] =
                "Couldn’t save a secure retry. No decision was sent."
            return
        }
        acceptErrors[applicant.id] = nil
        do {
            // Reuse the exact stored request ID after any interrupted response.
            let dealID = try await BrandApplicantsService.accept(attempt)
            guard decisionResponseIsCurrent(
                generation: requestContextGeneration, campaignID: requestCampaignID,
                workspaceID: requestWorkspaceID,
                actorID: actorID, operationID: operationID
            ) else { return }
            confirmAcceptance(savedAttempt)
            Task {
                // Attribute the original request without putting deal or Creator IDs in the event.
                await ProductAnalyticsService.record(
                    .campaignApplicationAccepted,
                    at: .brandApplicants,
                    eventID: attempt.requestID,
                    expectedActorID: actorID
                )
            }
            if sheetRoute?.applicant?.id == applicant.id {
                // This queue is already scoped to the active Brand workspace.
                // Reuse that verified context so a second read cannot strand the
                // accepted deal between the server decision and its draft screen.
                sheetRoute = .acceptedDeal(dealID: dealID, workspaceID: requestWorkspaceID)
            }
            await refresh()
        } catch let error as PostgrestError {
            let isCurrent = decisionResponseIsCurrent(
                generation: requestContextGeneration, campaignID: requestCampaignID,
                workspaceID: requestWorkspaceID,
                actorID: actorID, operationID: operationID
            )
            let authorizationFailure = BrandApplicantContextPolicy.isAuthorizationFailure(
                code: error.code
            )
            if retry && authorizationFailure {
                // Preserve the original idempotency key until the result can
                // be checked with valid authentication and workspace access.
                if isCurrent {
                    acceptErrors[applicant.id] =
                        "Sign-in or workspace access changed. Restore access, then retry to check this decision."
                }
            } else if ["22023", "23505", "42501", "P0001", "28000", "55000"]
                .contains(error.code) {
                let attemptCleared = clearDecisionAttempt(savedAttempt)
                guard isCurrent else { return }
                if attemptCleared {
                    pendingAccepts[applicant.id] = nil
                    if error.code == "55000" {
                        acceptErrors[applicant.id] = acceptanceGateMessage(error)
                    } else if error.code == "P0001" {
                        acceptErrors[applicant.id] =
                            "This application changed while you were reviewing it. Reload to see its current state."
                    } else {
                        acceptErrors[applicant.id] =
                            "The decision was rejected. Reload before trying again."
                    }
                } else {
                    decisionRecoveryBlocked.insert(applicant.id)
                    decisionRecoveryMessages[applicant.id] =
                        "The server responded, but the saved retry couldn’t be cleared. Reload before deciding again."
                }
            } else {
                if isCurrent {
                    acceptErrors[applicant.id] =
                        "The decision may have saved. Check acceptance to confirm its deal."
                }
            }
            if authorizationFailure && isCurrent {
                clearQueueAfterAccessFailure(
                    error.code == "42501" ? .accessDenied : .signInRequired
                )
            }
        } catch {
            if decisionResponseIsCurrent(
                generation: requestContextGeneration, campaignID: requestCampaignID,
                workspaceID: requestWorkspaceID,
                actorID: actorID, operationID: operationID
            ) {
                acceptErrors[applicant.id] = ownerChangeMessage(for: error)
                    ?? "The decision may have saved. Check acceptance to confirm its deal."
            }
        }
    }

    private func acceptanceGateMessage(_ error: PostgrestError) -> String {
        if error.message.contains("campaign_acceptance_capacity_reached") {
            return "The campaign has reached its Creator limit. Reload to check availability."
        }
        if error.message.contains("campaign_creator_has_outreach_offer") {
            return "This Creator already has an offer on the campaign. Review that offer before accepting this application."
        }
        if error.message.contains("campaign_not_available_for_acceptance") {
            return "This campaign is no longer available for acceptance. Reload to check its status."
        }
        if error.message.contains("campaign_brief_unavailable") {
            return "The campaign brief is unavailable. Reload and try again."
        }
        return "Campaign rules prevented acceptance. Reload to check availability."
    }

    @discardableResult
    private func applyDecision(
        _ state: CosignApplicationState, to applicationID: UUID
    ) -> BrandApplicantRow? {
        guard BrandApplicantsService.matches(state, filter: filter) else {
            applicants.removeAll { $0.application_id == applicationID }
            return nil
        }
        var updatedApplicant: BrandApplicantRow?
        applicants = applicants.map { applicant in
            guard applicant.application_id == applicationID else { return applicant }
            let updated = BrandApplicantRow(
                application_id: applicant.application_id,
                campaign_id: applicant.campaign_id,
                campaign_version: applicant.campaign_version,
                application_state: state,
                pitch: applicant.pitch,
                submitted_at: applicant.submitted_at,
                creator_profile_id: applicant.creator_profile_id,
                creator_handle: applicant.creator_handle,
                creator_display_name: applicant.creator_display_name,
                creator_avatar_path: applicant.creator_avatar_path,
                creator_bio: applicant.creator_bio,
                creator_experience: applicant.creator_experience,
                creator_niches: applicant.creator_niches,
                creator_signature: applicant.creator_signature,
                creator_work_example_urls: applicant.creator_work_example_urls,
                selected_accounts: applicant.selected_accounts
            )
            updatedApplicant = updated
            return updated
        }
        return updatedApplicant
    }
}

private struct BrandApplicantProfileSheet: View {
    let applicant: BrandApplicantRow
    let campaignTitle: String
    let campaignKind: CosignCampaignType
    let workspaceID: UUID
    let applicantOwnerID: UUID?
    let passPending: Bool
    let passBusy: Bool
    let passError: String?
    let reviewPending: Bool
    let reviewBusy: Bool
    let reviewError: String?
    let acceptPending: Bool
    let acceptBusy: Bool
    let acceptError: String?
    let decisionRecoveryLoading: Bool
    let decisionRecoveryLoadingMessage: String
    let decisionRecoveryBlocked: Bool
    let decisionRecoveryMessage: String?
    let onPass: () -> Void
    let onRetryPass: () -> Void
    let onMarkUnderReview: () -> Void
    let onRetryMarkUnderReview: () -> Void
    let onAccept: () -> Void
    let onRetryAccept: () -> Void
    let onOpenSavedDeal: () -> Void
    let onReload: () -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.scenePhase) private var scenePhase
    @State private var avatarURL: URL?
    @State private var avatarRequestID = UUID()
    @State private var confirmPass = false
    @State private var confirmAccept = false
    @State private var showPublicProfile = false
    @State private var ugcBriefRead: (scope: BrandApplicantUGCBriefScope, requirements: BrandApplicantUGCRequirements?)?
    @State private var ugcBriefRequestID = UUID()

    private var dark: Bool { colorScheme == .dark }
    private var ink: Color { dark ? CosignTheme.darkInk : CosignTheme.ink }
    private var muted: Color { dark ? CosignTheme.darkMuted : CosignTheme.muted }
    private var accent: Color {
        dark ? CosignTheme.darkAppearanceAccent : CosignTheme.appearanceAccent
    }
    private var errorInk: Color { dark ? CosignTheme.darkErrorInk : CosignTheme.errorInk }
    private var successInk: Color { dark ? CosignTheme.darkSuccessInk : CosignTheme.successInk }
    private var ugcBriefScope: BrandApplicantUGCBriefScope? {
        guard campaignKind == .ugc, scenePhase == .active, let applicantOwnerID,
              (try? CosignBackend.client.auth.currentSession?.user.id) == applicantOwnerID else { return nil }
        return BrandApplicantUGCBriefScope(
            ownerID: applicantOwnerID, workspaceID: workspaceID, campaignID: applicant.campaign_id,
            applicationID: applicant.id, version: applicant.campaign_version
        )
    }
    private var visibleUGCBrief: BrandApplicantUGCRequirements? {
        guard let ugcBriefRead, ugcBriefRead.scope == ugcBriefScope else { return nil }
        return ugcBriefRead.requirements
    }
    private var profileCampaignTitle: String {
        guard campaignKind == .ugc else { return campaignTitle }
        return visibleUGCBrief?.title ?? "UGC brief v\(applicant.campaign_version)"
    }

    var body: some View {
        ZStack {
            CosignWorkspaceBackground(isDark: dark)
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    profileHeader
                    profileSections
                }
                .frame(maxWidth: 680, alignment: .leading)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, CosignTheme.mobileContentInset)
                .padding(.top, 16)
                .padding(.bottom, 32)
            }
            .scrollIndicators(.hidden)
            .safeAreaInset(edge: .bottom, spacing: 0) {
                decisionFooter
            }
        }
        .task(id: applicant.id) {
            let requestID = UUID()
            avatarRequestID = requestID
            avatarURL = nil
            let result = await BrandApplicantsService.avatarURL(for: applicant)
            guard avatarRequestID == requestID else { return }
            avatarURL = result
        }
        .task(id: ugcBriefScope) { await loadPinnedUGCRequirements() }
        .sheet(isPresented: $showPublicProfile) {
            if let handle = applicant.creator_handle, !handle.isEmpty {
                NavigationStack {
                    PublishedProfileView(handle: handle)
                }
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
                .presentationCornerRadius(26)
            }
        }
    }

    private var profileHeader: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .center, spacing: 8) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(profileCampaignTitle)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(ink)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(campaignKindLabel)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(muted)
                }
                Spacer(minLength: 10)
                Button { dismiss() } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(ink)
                        .frame(width: 44, height: 44)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Close application")
                .accessibilityIdentifier("brand.applicant.close.\(applicant.id.uuidString.lowercased())")
            }

            HStack(alignment: .center, spacing: 14) {
                profileAvatar
                VStack(alignment: .leading, spacing: 5) {
                    Text(applicant.creator_display_name ?? "Creator profile unavailable")
                        .font(.system(.title2, design: .rounded, weight: .bold))
                        .foregroundStyle(ink)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityAddTraits(.isHeader)
                    if let handle = applicant.creator_handle, !handle.isEmpty {
                        Text("@\(handle)")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(muted)
                            .fixedSize(horizontal: false, vertical: true)
                        Button {
                            showPublicProfile = true
                        } label: {
                            Label("View public profile", systemImage: "arrow.up.right")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(accent)
                                .frame(minHeight: 44, alignment: .leading)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("View @\(handle)'s public profile")
                        .accessibilityHint("Opens the Creator’s published profile.")
                        .accessibilityIdentifier("brand.applicant.public-profile")
                    }
                    if let niches = applicant.creator_niches, !niches.isEmpty {
                        Text(niches.joined(separator: " · "))
                            .font(.subheadline)
                            .foregroundStyle(muted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            ViewThatFits(in: .horizontal) {
                HStack(alignment: .center, spacing: 9) {
                    profileStatusBadge
                    appliedVersionLabel
                }
                VStack(alignment: .leading, spacing: 7) {
                    profileStatusBadge
                    appliedVersionLabel
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder private var profileAvatar: some View {
        if let avatarURL {
            AsyncImage(url: avatarURL) { phase in
                switch phase {
                case .success(let image):
                    image.resizable().scaledToFill()
                case .empty:
                    profileAvatarLoading
                case .failure:
                    profileAvatarFallback
                @unknown default:
                    profileAvatarFallback
                }
            }
            .frame(width: 72, height: 72)
            .clipShape(Circle())
            .overlay(Circle().strokeBorder(accent.opacity(0.22), lineWidth: 1))
            .accessibilityLabel("Creator profile photo")
        } else {
            profileAvatarFallback
        }
    }

    private var profileAvatarLoading: some View {
        Circle().fill(CosignTheme.selectionSurface(isDark: dark))
            .overlay(ProgressView().tint(accent))
    }

    private var profileAvatarFallback: some View {
        Text(String((applicant.creator_display_name ?? "C").prefix(1)).uppercased())
            .font(.system(.title, design: .rounded, weight: .bold))
            .foregroundStyle(accent)
            .frame(width: 72, height: 72)
            .background(CosignTheme.selectionSurface(isDark: dark), in: Circle())
            .overlay(Circle().strokeBorder(accent.opacity(0.22), lineWidth: 1))
            .accessibilityHidden(true)
    }

    private var profileStatusBadge: some View {
        HStack(spacing: 6) {
            Image(systemName: profileStateSymbol)
                .font(.system(size: 10, weight: .bold))
                .accessibilityHidden(true)
            Text(stateLabel(applicant.application_state))
                .font(.caption.weight(.bold))
        }
        .foregroundStyle(profileStateTint)
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(profileStateTint.opacity(dark ? 0.16 : 0.1), in: Capsule())
        .overlay(Capsule().strokeBorder(profileStateTint.opacity(0.24), lineWidth: 1))
        .accessibilityElement(children: .combine)
    }

    private var appliedVersionLabel: some View {
        Text("Applied \(dateLabel(applicant.submitted_at)) · brief v\(applicant.campaign_version)")
            .font(.caption.weight(.semibold))
            .foregroundStyle(muted)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var campaignKindLabel: String {
        switch campaignKind {
        case .tiktokShop: "TikTok Shop"
        case .ugc: "UGC"
        case .metaAds: "Meta Ads"
        }
    }

    private var hasCreatorDetails: Bool {
        !(applicant.creator_bio?.isEmpty ?? true)
            || !(applicant.creator_experience?.isEmpty ?? true)
            || !(applicant.creator_signature?.isEmpty ?? true)
    }

    private var applicationPitch: String? {
        guard let pitch = applicant.pitch?.trimmingCharacters(in: .whitespacesAndNewlines),
              !pitch.isEmpty else { return nil }
        return pitch
    }

    private var missingApplicationMaterialsMessage: String? {
        switch (applicationPitch == nil, workExampleURLs.isEmpty) {
        case (true, true): "No pitch or work samples were submitted."
        case (true, false): "No pitch was submitted."
        case (false, true): "No work samples were submitted."
        case (false, false): nil
        }
    }

    private var workExampleURLs: [URL] {
        (applicant.creator_work_example_urls ?? []).compactMap(
            BrandApplicantDisplayRules.externalURL
        )
    }

    private var creatorDetails: some View {
        section("Creator profile") {
            VStack(alignment: .leading, spacing: 11) {
                if let bio = applicant.creator_bio, !bio.isEmpty {
                    Text(bio)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let experience = applicant.creator_experience, !experience.isEmpty {
                    detailLine("Experience", experience)
                }
                if let signature = applicant.creator_signature, !signature.isEmpty {
                    detailLine("Creative focus", signature.joined(separator: " · "))
                }
            }
        }
    }

    private var applicationDetails: some View {
        section("Application") {
            VStack(alignment: .leading, spacing: 11) {
                if let pitch = applicationPitch {
                    Text(pitch)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if !workExampleURLs.isEmpty {
                    ForEach(Array(workExampleURLs.enumerated()), id: \.offset) { index, url in
                        Link(destination: url) {
                            Label("Work sample \(index + 1)", systemImage: "arrow.up.right")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(accent)
                                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                                .contentShape(Rectangle())
                        }
                    }
                }
                if let missingApplicationMaterialsMessage {
                    Text(missingApplicationMaterialsMessage)
                        .font(.footnote)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private var profileSections: some View {
        VStack(alignment: .leading, spacing: 0) {
            if hasCreatorDetails {
                creatorDetails
                detailDivider
            }
            applicationDetails
            detailDivider
            if campaignKind == .ugc {
                ugcRequirementsSection
                detailDivider
            }
            selectedAccounts
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .cosignBrandCard(isDark: dark, padding: 0, cornerRadius: 20)
    }

    private var ugcRequirementsSection: some View {
        section("Account requirements") {
            VStack(alignment: .leading, spacing: 11) {
                if let brief = visibleUGCBrief {
                    if let setup = brief.terms.accountSetupLabel {
                        detailLine("Creator account", setup)
                    }
                    if let minimum = brief.terms.follower_minimum {
                        detailLine("Minimum followers", minimum.formatted())
                    }
                    if let age = brief.terms.accountAgeLabel {
                        detailLine("Minimum account age", age)
                    }
                    if !brief.requiredAccountPairs.isEmpty {
                        let platforms = brief.requiredAccountPairs.map(platformLabel).joined(separator: ", ")
                        detailLine("Required account pairs", "Two verified accounts each on \(platforms).")
                    }
                    if let note = brief.accountRequirements {
                        Text(note).fixedSize(horizontal: false, vertical: true)
                    }
                    if !brief.hasRequirements {
                        Text("No account requirements were specified for this brief.")
                            .font(.footnote).fixedSize(horizontal: false, vertical: true)
                    }
                } else if let ugcBriefRead, ugcBriefRead.scope == ugcBriefScope {
                    Text("The account requirements for this brief couldn’t load.")
                        .font(.footnote).fixedSize(horizontal: false, vertical: true)
                    Button("Try again") { Task { await loadPinnedUGCRequirements() } }
                        .buttonStyle(.bordered)
                        .frame(minHeight: 44)
                } else {
                    ProgressView("Loading account requirements…").font(.footnote)
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("brand.applicant.pinned-ugc-requirements")
    }

    @MainActor private func loadPinnedUGCRequirements() async {
        guard !Task.isCancelled else { return }
        let requestID = UUID()
        ugcBriefRequestID = requestID
        ugcBriefRead = nil
        guard let scope = ugcBriefScope else { return }
        let requirements: BrandApplicantUGCRequirements?
        do {
            requirements = try await BrandApplicantsService.get(
                applicationID: scope.applicationID, campaignID: scope.campaignID,
                workspaceID: scope.workspaceID, expectedOwnerID: scope.ownerID,
                ugcRequirementsVersion: scope.version
            )?.ugcRequirements
        } catch {
            requirements = nil
        }
        guard !Task.isCancelled, ugcBriefRequestID == requestID, ugcBriefScope == scope else { return }
        ugcBriefRead = (scope, requirements)
    }

    private var detailDivider: some View {
        Rectangle()
            .fill(dark ? CosignTheme.darkSoftBorder : CosignTheme.softBorder)
            .frame(height: 1)
            .padding(.horizontal, 15)
            .accessibilityHidden(true)
    }

    private func detailLine(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label.uppercased())
                .font(.caption2.weight(.bold))
                .tracking(0.55)
                .foregroundStyle(muted)
            Text(value)
                .font(.body)
                .foregroundStyle(ink)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var profileStateTint: Color {
        switch applicant.application_state {
        case .submitted, .underReview: accent
        case .accepted: successInk
        case .passed, .withdrawnByCreator: muted
        case .campaignClosed: dark ? CosignTheme.darkWarningInk : CosignTheme.warningInk
        }
    }

    private var profileStateSymbol: String {
        switch applicant.application_state {
        case .submitted: "paperplane.fill"
        case .underReview: "clock.fill"
        case .accepted: "checkmark"
        case .passed: "xmark"
        case .withdrawnByCreator: "arrow.uturn.backward"
        case .campaignClosed: "lock.fill"
        }
    }

    private var selectedAccounts: some View {
        section("Selected accounts") {
            if applicant.selected_accounts.isEmpty {
                Text("No account selected for this application.")
            } else {
                VStack(spacing: 0) {
                    ForEach(applicant.selected_accounts, id: \.position) { account in
                        selectedAccountRow(account)
                        if account.position != applicant.selected_accounts.last?.position {
                            Rectangle()
                                .fill(dark ? CosignTheme.darkSoftBorder : CosignTheme.softBorder)
                                .frame(height: 1)
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder private var decisionControls: some View {
        if decisionRecoveryLoading {
            HStack(spacing: 10) {
                ProgressView().tint(accent)
                Text(decisionRecoveryLoadingMessage)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(muted)
            }
            .frame(maxWidth: .infinity, minHeight: 48)
            .accessibilityElement(children: .combine)
        } else if decisionRecoveryBlocked {
            errorNotice(decisionRecoveryMessage ??
                "A previous decision couldn’t be recovered. Reload before taking another action.")
            Button("Reload applicants", action: onReload)
                .buttonStyle(.bordered)
                .tint(accent)
                .frame(maxWidth: .infinity, minHeight: 48)
        } else if let acceptError {
            errorNotice(acceptError)
            if let passError { errorNotice(passError) }
            if let reviewError { errorNotice(reviewError) }
        } else if let passError {
            errorNotice(passError)
            if let reviewError { errorNotice(reviewError) }
        } else if let reviewError {
            errorNotice(reviewError)
        }

        if decisionRecoveryLoading || decisionRecoveryBlocked {
            EmptyView()
        } else if applicant.application_state == .accepted {
            Button(acceptBusy ? "Opening deal…" : "Open saved deal", action: onOpenSavedDeal)
                .disabled(acceptBusy)
                .buttonStyle(.borderedProminent)
                .tint(CosignTheme.purple)
                .frame(maxWidth: .infinity, minHeight: 48)
                .accessibilityHint("Opens the existing agreement for this application.")
                .accessibilityIdentifier("brand.applicant.open-saved-deal")
        } else if acceptPending {
            Button("Check acceptance", action: onOpenSavedDeal)
                .disabled(acceptBusy)
                .buttonStyle(.borderedProminent)
                .tint(CosignTheme.purple)
                .frame(maxWidth: .infinity, minHeight: 48)
                .accessibilityHint("Checks whether the original accept request saved a deal.")
                .accessibilityIdentifier("brand.applicant.check-acceptance")
            Button("Retry acceptance", action: onRetryAccept)
                .disabled(acceptBusy)
                .buttonStyle(.bordered)
                .tint(accent)
                .frame(maxWidth: .infinity, minHeight: 48)
                .accessibilityHint("Sends the same accept request again.")
                .accessibilityIdentifier("brand.applicant.retry-acceptance")
        } else if passPending {
            Button(passBusy ? "Checking decision…" : "Retry pass", action: onRetryPass)
                .disabled(passBusy)
                .buttonStyle(.borderedProminent)
                .tint(CosignTheme.purple)
                .frame(maxWidth: .infinity, minHeight: 48)
                .accessibilityLabel(passBusy ? "Checking pass decision" : "Retry pass decision")
                .accessibilityHint("Repeats the original pass request to confirm its result.")
                .accessibilityAddTraits(.updatesFrequently)
        } else if reviewPending {
            Button(reviewBusy ? "Updating review status…" : "Retry review update", action: onRetryMarkUnderReview)
                .disabled(reviewBusy)
                .buttonStyle(.borderedProminent)
                .tint(CosignTheme.purple)
                .frame(maxWidth: .infinity, minHeight: 48)
                .accessibilityLabel(reviewBusy ? "Updating application status" : "Retry review status update")
                .accessibilityHint("Repeats the same status update with its original request ID.")
                .accessibilityAddTraits(.updatesFrequently)
        } else if passError != nil || acceptError != nil || reviewError != nil {
            Button("Reload applicants", action: onReload)
                .buttonStyle(.bordered)
                .tint(accent)
                .frame(maxWidth: .infinity, minHeight: 48)
        } else if applicant.application_state == .submitted ||
                    applicant.application_state == .underReview {
            VStack(alignment: .leading, spacing: 11) {
                Text("Application decision")
                    .font(.headline)
                    .foregroundStyle(ink)
                if confirmAccept {
                    Text("Creates a deal with draft terms. No contract is sent.")
                        .font(.subheadline)
                        .foregroundStyle(muted)
                        .fixedSize(horizontal: false, vertical: true)
                    decisionActionRow(
                        secondaryTitle: "Keep reviewing",
                        secondaryAction: { confirmAccept = false },
                        primaryTitle: acceptBusy ? "Saving…" : "Confirm accept",
                        primaryAction: onAccept,
                        primaryTint: CosignTheme.purple,
                        primaryDisabled: acceptBusy,
                        primaryAccessibilityLabel: "Confirm accepting this application",
                        primaryAccessibilityHint: "Creates a deal with draft terms. No contract is sent."
                    )
                } else if confirmPass {
                    Text("The application will leave your review queue.")
                        .font(.subheadline)
                        .foregroundStyle(muted)
                        .fixedSize(horizontal: false, vertical: true)
                    decisionActionRow(
                        secondaryTitle: "Keep reviewing",
                        secondaryAction: { confirmPass = false },
                        primaryTitle: passBusy ? "Saving…" : "Confirm pass",
                        primaryAction: onPass,
                        primaryTint: errorInk,
                        primaryDisabled: passBusy,
                        primaryAccessibilityLabel: "Confirm passing on this application",
                        primaryAccessibilityHint: "Marks this application as passed and removes it from your review queue."
                    )
                } else {
                    VStack(spacing: 8) {
                        if applicant.application_state == .submitted {
                            Button(action: onMarkUnderReview) {
                                Label(
                                    reviewBusy ? "Updating…" : "Mark under review",
                                    systemImage: "eye"
                                )
                                .frame(maxWidth: .infinity, minHeight: 48)
                            }
                            .disabled(reviewBusy)
                            .buttonStyle(.bordered)
                            .tint(accent)
                            .accessibilityLabel(
                                reviewBusy ? "Updating application status" : "Mark application under review"
                            )
                            .accessibilityHint("Moves this submitted application into the under-review queue.")
                            .accessibilityIdentifier("brand.applicant.mark-under-review")
                        }
                        if dynamicTypeSize.isAccessibilitySize {
                            VStack(spacing: 8) {
                            Button("Pass") { confirmPass = true }
                                .buttonStyle(.bordered)
                                .tint(errorInk)
                                .frame(maxWidth: .infinity, minHeight: 48)
                                .accessibilityHint("Opens a confirmation before passing on this application.")
                            Button("Accept") { confirmAccept = true }
                                .buttonStyle(.borderedProminent)
                                .tint(CosignTheme.purple)
                                .frame(maxWidth: .infinity, minHeight: 48)
                                .accessibilityHint("Opens a confirmation before accepting this application.")
                            }
                        } else {
                            HStack(spacing: 10) {
                                Button("Pass") { confirmPass = true }
                                    .buttonStyle(.bordered)
                                    .tint(errorInk)
                                    .frame(maxWidth: .infinity, minHeight: 48)
                                    .accessibilityHint("Opens a confirmation before passing on this application.")
                                Button("Accept") { confirmAccept = true }
                                    .buttonStyle(.borderedProminent)
                                    .tint(CosignTheme.purple)
                                    .frame(maxWidth: .infinity, minHeight: 48)
                                    .accessibilityHint("Opens a confirmation before accepting this application.")
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, 4)
        }
    }

    @ViewBuilder private var decisionFooter: some View {
        if decisionRecoveryLoading || decisionRecoveryBlocked || acceptPending || passPending || reviewPending ||
            passError != nil || acceptError != nil || reviewError != nil ||
            applicant.application_state == .submitted || applicant.application_state == .underReview ||
            applicant.application_state == .accepted {
            decisionControls
                .frame(maxWidth: 680)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, CosignTheme.mobileContentInset)
                .padding(.top, 10)
                .padding(.bottom, 8)
                .background {
                    let shape = Rectangle()
                    Group {
                        if dark {
                            shape.fill(.ultraThinMaterial)
                                .overlay { shape.fill(CosignTheme.darkSurface.opacity(0.58)) }
                        } else {
                            shape.fill(CosignTheme.contentGlassWash)
                        }
                    }
                    .overlay(alignment: .top) {
                        Rectangle()
                            .fill(dark ? CosignTheme.darkSoftBorder : CosignTheme.softBorder)
                            .frame(height: 1)
                    }
                    .ignoresSafeArea()
                }
        }
    }

    @ViewBuilder private func decisionActionRow(
        secondaryTitle: String,
        secondaryAction: @escaping () -> Void,
        primaryTitle: String,
        primaryAction: @escaping () -> Void,
        primaryTint: Color,
        primaryDisabled: Bool,
        primaryAccessibilityLabel: String,
        primaryAccessibilityHint: String
    ) -> some View {
        if dynamicTypeSize.isAccessibilitySize {
            VStack(spacing: 8) {
                Button(secondaryTitle, action: secondaryAction)
                    .buttonStyle(.bordered)
                    .tint(accent)
                    .frame(maxWidth: .infinity, minHeight: 48)
                Button(primaryTitle, action: primaryAction)
                    .disabled(primaryDisabled)
                    .buttonStyle(.borderedProminent)
                    .tint(primaryTint)
                    .frame(maxWidth: .infinity, minHeight: 48)
                    .accessibilityLabel(primaryAccessibilityLabel)
                    .accessibilityHint(primaryAccessibilityHint)
            }
        } else {
            HStack(spacing: 9) {
                Button(secondaryTitle, action: secondaryAction)
                    .buttonStyle(.bordered)
                    .tint(accent)
                    .frame(maxWidth: .infinity, minHeight: 48)
                Button(primaryTitle, action: primaryAction)
                    .disabled(primaryDisabled)
                    .buttonStyle(.borderedProminent)
                    .tint(primaryTint)
                    .frame(maxWidth: .infinity, minHeight: 48)
                    .accessibilityLabel(primaryAccessibilityLabel)
                    .accessibilityHint(primaryAccessibilityHint)
            }
        }
    }

    private func errorNotice(_ message: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "exclamationmark.circle.fill")
                .foregroundStyle(errorInk)
                .accessibilityHidden(true)
            Text(message)
                .font(.subheadline)
                .foregroundStyle(ink)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.leading, 12)
        .padding(.vertical, 4)
        .overlay(alignment: .leading) {
            Capsule()
                .fill(errorInk.opacity(0.8))
                .frame(width: 2)
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.updatesFrequently)
    }

    private func section<Content: View>(
        _ title: String, @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            Text(title)
                .font(.headline)
                .foregroundStyle(ink)
                .accessibilityAddTraits(.isHeader)
            content()
                .font(.body)
                .foregroundStyle(muted)
                .lineSpacing(2)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(15)
    }

    @ViewBuilder private func selectedAccountRow(_ account: BrandApplicantAccount) -> some View {
        let verified = account.ownership_verified_at != nil
        let accountIdentity = VStack(alignment: .leading, spacing: 4) {
            Text(platformLabel(account.platform))
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(ink)
            Text(NativeTikTokConnectionPolicy.displayIdentity(
                handle: account.display_handle,
                providerDisplayName: verified ? account.provider_display_name : nil
            ) ?? "Handle unavailable")
                .font(.subheadline)
                .foregroundStyle(muted)
                .fixedSize(horizontal: false, vertical: true)
        }
        let verification = Label(
            verified ? "Ownership verified" : "Ownership unverified",
            systemImage: verified ? "checkmark.seal.fill" : "exclamationmark.circle"
        )
        .font(.caption.weight(.medium))
        .foregroundStyle(verified ? successInk : muted)
        let connectionStatus = Text(connectionStateLabel(account.state))
            .font(.caption2.weight(.medium))
            .foregroundStyle(connectionStateTint(account.state))

        Group {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 7) {
                    accountIdentity
                    verification
                    connectionStatus
                }
            } else {
                HStack(alignment: .top, spacing: 12) {
                    accountIdentity
                    Spacer(minLength: 8)
                    VStack(alignment: .trailing, spacing: 5) {
                        verification
                        connectionStatus
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 10)
    }

    private func connectionStateLabel(_ state: CosignSocialConnectionState) -> String {
        switch state {
        case .authorizationPending: "Authorization pending"
        case .connected: "Connected"
        case .syncPending: "Sync pending"
        case .healthy: "Healthy"
        case .permissionLimited: "Limited permissions"
        case .disconnected: "Disconnected"
        case .revoked: "Access revoked"
        case .providerUnavailable: "Provider unavailable"
        }
    }

    private func connectionStateTint(_ state: CosignSocialConnectionState) -> Color {
        switch state {
        case .connected, .healthy: successInk
        case .disconnected, .revoked: errorInk
        case .authorizationPending, .syncPending, .permissionLimited, .providerUnavailable:
            dark ? CosignTheme.darkWarningInk : CosignTheme.warningInk
        }
    }

    private func platformLabel(_ platform: CosignSocialPlatform) -> String {
        switch platform {
        case .tiktok: "TikTok"
        case .tiktokShop: "TikTok Shop"
        case .instagram: "Instagram"
        case .facebook: "Facebook"
        case .youtube: "YouTube"
        }
    }
}

private func stateLabel(_ state: CosignApplicationState) -> String {
    switch state {
    case .submitted: "Submitted"
    case .underReview: "Under review"
    case .accepted: "Accepted"
    case .passed: "Passed"
    case .withdrawnByCreator: "Withdrawn"
    case .campaignClosed: "Campaign closed"
    }
}

private func dateLabel(_ value: String) -> String {
    let parser = ISO8601DateFormatter()
    parser.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    guard let date = parser.date(from: value) ?? ISO8601DateFormatter().date(from: value) else {
        return value
    }
    return date.formatted(date: .abbreviated, time: .omitted)
}
