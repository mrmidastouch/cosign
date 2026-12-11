import SwiftUI
import Supabase
import Security

private struct BrandCampaignCreateAttempt: Codable, Equatable {
    let actorID: UUID
    let workspaceID: UUID
    let kind: CosignCampaignType
    let visibility: CosignCampaignVisibility
    let requestID: UUID

    private enum CodingKeys: String, CodingKey {
        case actorID, workspaceID, kind, visibility, requestID
    }

    init(
        actorID: UUID, workspaceID: UUID, kind: CosignCampaignType,
        visibility: CosignCampaignVisibility = .public, requestID: UUID
    ) {
        self.actorID = actorID
        self.workspaceID = workspaceID
        self.kind = kind
        self.visibility = visibility
        self.requestID = requestID
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        actorID = try values.decode(UUID.self, forKey: .actorID)
        workspaceID = try values.decode(UUID.self, forKey: .workspaceID)
        kind = try values.decode(CosignCampaignType.self, forKey: .kind)
        // Safely recover creation attempts saved before visibility was stored.
        visibility = try values.decodeIfPresent(
            CosignCampaignVisibility.self, forKey: .visibility
        ) ?? .public
        requestID = try values.decode(UUID.self, forKey: .requestID)
    }
}

private enum BrandCampaignCreateAttemptStore {
    private static let service = "com.cosign.brand-campaign-create"

    private static func query(actorID: UUID, workspaceID: UUID) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String:
                "\(actorID.uuidString.lowercased()):\(workspaceID.uuidString.lowercased())"
        ]
    }

    static func load(actorID: UUID, workspaceID: UUID) throws -> BrandCampaignCreateAttempt? {
        var request = query(actorID: actorID, workspaceID: workspaceID)
        request[kSecReturnData as String] = true
        request[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(request as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess,
              let data = result as? Data,
              let attempt = try? JSONDecoder().decode(BrandCampaignCreateAttempt.self, from: data),
              attempt.actorID == actorID, attempt.workspaceID == workspaceID else {
            throw CampaignCreateAttemptStoreError.unavailable
        }
        return attempt
    }

    static func save(_ attempt: BrandCampaignCreateAttempt) throws {
        let base = query(actorID: attempt.actorID, workspaceID: attempt.workspaceID)
        if let existing = try load(actorID: attempt.actorID, workspaceID: attempt.workspaceID) {
            guard existing == attempt else { throw CampaignCreateAttemptStoreError.differentAttempt }
            return
        }
        var request = base
        request[kSecValueData as String] = try JSONEncoder().encode(attempt)
        request[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let status = SecItemAdd(request as CFDictionary, nil)
        guard status == errSecSuccess || status == errSecDuplicateItem else {
            throw CampaignCreateAttemptStoreError.unavailable
        }
        if status == errSecDuplicateItem,
           try load(actorID: attempt.actorID, workspaceID: attempt.workspaceID) != attempt {
            throw CampaignCreateAttemptStoreError.differentAttempt
        }
    }

    static func clear(_ attempt: BrandCampaignCreateAttempt) throws {
        if let existing = try load(actorID: attempt.actorID, workspaceID: attempt.workspaceID),
           existing.requestID != attempt.requestID {
            throw CampaignCreateAttemptStoreError.differentAttempt
        }
        let status = SecItemDelete(query(actorID: attempt.actorID, workspaceID: attempt.workspaceID) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw CampaignCreateAttemptStoreError.unavailable
        }
    }
}

private enum CampaignCreateAttemptStoreError: Error {
    case unavailable
    case differentAttempt
}

private struct BrandCampaignsMembership: Decodable {
    let role: String
    let revoked_at: String?
}

private enum BrandCampaignStatusFilter: String, CaseIterable, Hashable, Identifiable {
    case all
    case published
    case drafts
    case past

    var id: Self { self }

    var title: String {
        switch self {
        case .all: "All"
        case .published: "Published"
        case .drafts: "Drafts & checks"
        case .past: "Paused & past"
        }
    }

    func includes(_ state: BrandCampaignState) -> Bool {
        switch self {
        case .all: true
        case .published: state == .published
        case .drafts: state == .draft || state == .pendingChecks
        case .past:
            state == .paused || state == .filledOrClosed || state == .archived || state == .removed
        }
    }
}

enum BrandCampaignApplicantSummaryAccessibility {
    static func label(
        applicantCount: Int,
        pendingReviewCount: Int,
        allVersionCountKnown: Bool = true
    ) -> String {
        let applicantLabel = applicantCount == 1 ? "applicant" : "applicants"
        let reviewLabel = pendingReviewCount == 1 ? "application to review" : "applications to review"
        guard allVersionCountKnown else {
            return "\(applicantCount) \(applicantLabel), all-version review count unavailable; check all brief versions"
        }
        return "\(applicantCount) \(applicantLabel), \(pendingReviewCount) \(reviewLabel)"
    }
}

enum BrandCampaignRouteContextPolicy {
    static func acceptsRouteResponse(
        requestGeneration: Int, currentGeneration: Int,
        requestWorkspaceID: UUID, currentWorkspaceID: UUID
    ) -> Bool {
        requestGeneration == currentGeneration && requestWorkspaceID == currentWorkspaceID
    }

    static func acceptsCreateResponse(
        requestWorkspaceID: UUID, currentWorkspaceID: UUID,
        requestActorID: UUID, currentActorID: UUID?,
        requestID: UUID, pendingRequestID: UUID?,
        operationID: UUID, activeOperationID: UUID?
    ) -> Bool {
        requestWorkspaceID == currentWorkspaceID && requestActorID == currentActorID &&
            requestID == pendingRequestID && operationID == activeOperationID
    }
}

enum BrandCampaignAuthContextPolicy {
    static func shouldReset(previousOwnerID: UUID?, nextOwnerID: UUID?) -> Bool {
        previousOwnerID != nextOwnerID
    }
}

enum BrandCampaignMembershipPolicy {
    static func mayReadCampaigns(membershipExists: Bool, isRevoked: Bool) -> Bool {
        membershipExists && !isRevoked
    }
}

enum BrandCampaignResumeRefreshPolicy {
    static func shouldRefresh(
        sceneIsActive: Bool,
        loadedWorkspaceMatches: Bool,
        isLoading: Bool,
        isCheckingAccess: Bool,
        isCreating: Bool,
        isLoadingMore: Bool
    ) -> Bool {
        sceneIsActive && loadedWorkspaceMatches && !isLoading && !isCheckingAccess &&
            !isCreating && !isLoadingMore
    }
}

// REF-039/040/057/060 Brand campaigns and draft lifecycle.
struct BrandCampaignsView: View {
    let workspaceID: UUID
    let brandName: String
    let onOpenDesk: (() -> Void)?
    let onOpenCreators: (() -> Void)?
    let onOpenContracts: (() -> Void)?
    let onOpenInbox: (() -> Void)?

    init(
        workspaceID: UUID,
        brandName: String,
        onOpenDesk: (() -> Void)? = nil,
        onOpenCreators: (() -> Void)? = nil,
        onOpenContracts: (() -> Void)? = nil,
        onOpenInbox: (() -> Void)? = nil
    ) {
        self.workspaceID = workspaceID
        self.brandName = brandName
        self.onOpenDesk = onOpenDesk
        self.onOpenCreators = onOpenCreators
        self.onOpenContracts = onOpenContracts
        self.onOpenInbox = onOpenInbox
    }

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.cosignWorkspaceHeaderIsPresented) private var workspaceHeaderIsPresented
    @State private var campaigns: [BrandCampaignSummary] = []
    @State private var cursor: BrandCampaignCursor?
    @State private var loading = true
    @State private var failed = false
    @State private var refreshFailed = false
    @State private var loadingMore = false
    @State private var moreFailed = false
    @State private var generation = 0
    @State private var selected: BrandCampaignSummary?
    @State private var confirmingCampaignClose = false
    @State private var closingCampaignID: UUID?
    @State private var activeCampaignCloseOperationID: UUID?
    @State private var campaignCloseError: String?
    @State private var pastCampaignsExpanded = false
    @State private var campaignSearch = ""
    @FocusState private var campaignSearchFocused: Bool
    @State private var statusFilter: BrandCampaignStatusFilter = .all
    @State private var editingCampaignID: UUID?
    @State private var reviewingCampaignID: UUID?
    @State private var reviewingAllApplicantVersions = false
    @State private var createdCampaignID: UUID?
    @State private var pendingCreate: BrandCampaignCreateAttempt?
    @State private var creating = false
    @State private var activeCreateOperationID: UUID?
    @State private var createError: String?
    @State private var canManageCampaigns = false
    @State private var campaignMembershipActive = false
    @State private var checkingCampaignAccess = true
    @State private var campaignAccessCheckFailed = false
    @State private var campaignCreateRecoveryFailed = false
    @State private var campaignActorID: UUID?
    @State private var campaignAuthOwnerID: UUID?
    @State private var loadedWorkspaceID: UUID?

    private var dark: Bool { colorScheme == .dark }
    private var ink: Color { dark ? CosignTheme.darkInk : CosignTheme.ink }
    private var muted: Color { dark ? CosignTheme.darkMuted : CosignTheme.muted }
    private var surface: Color { dark ? CosignTheme.darkSurface : CosignTheme.softSurface }
    private var border: Color { dark ? CosignTheme.darkSoftBorder : CosignTheme.softBorder }
    private var inboxReady: Bool {
        CosignBackend.dealCommunicationEnabled(.brandInbox)
    }
    private var creatorDiscoveryReady: Bool {
        CosignBackend.marketplaceEnabled(.brandCreators)
    }
    private var contractsReady: Bool {
        let contractsFlag = Bundle.main.object(forInfoDictionaryKey: "COSIGN_ENABLE_BRAND_CONTRACTS_PREVIEW")
        let campaignsFlag = Bundle.main.object(forInfoDictionaryKey: "COSIGN_ENABLE_BRAND_CAMPAIGNS_PREVIEW")
        let contractsEnabled = contractsFlag as? String == "YES" || contractsFlag as? Bool == true
        let campaignsEnabled = campaignsFlag as? String == "YES" || campaignsFlag as? Bool == true
        return !CosignBackend.isProduction && contractsEnabled && campaignsEnabled && inboxReady
    }

    private var publishedCampaigns: [BrandCampaignSummary] {
        matchingCampaigns
            .enumerated()
            .filter { $0.element.campaign_state == .published }
            .sorted { left, right in
                let leftReviewCount = visiblePendingReviewCount(left.element)
                let rightReviewCount = visiblePendingReviewCount(right.element)
                if leftReviewCount != rightReviewCount {
                    return leftReviewCount > rightReviewCount
                }
                return left.offset < right.offset
            }
            .map(\.element)
    }

    private var draftCampaigns: [BrandCampaignSummary] {
        matchingCampaigns.filter { $0.campaign_state == .draft || $0.campaign_state == .pendingChecks }
    }

    private var pastCampaigns: [BrandCampaignSummary] {
        matchingCampaigns.filter {
            $0.campaign_state == .paused || $0.campaign_state == .filledOrClosed ||
            $0.campaign_state == .archived || $0.campaign_state == .removed
        }
    }

    private var matchingCampaigns: [BrandCampaignSummary] {
        let query = campaignSearch.trimmingCharacters(in: .whitespacesAndNewlines)
        return campaigns.filter { summary in
            guard mayViewCampaign(summary) else { return false }
            guard statusFilter.includes(summary.campaign_state) else { return false }
            guard !query.isEmpty else { return true }
            let searchable: [String] = [
                nonempty(summary.title),
                nonempty(summary.latest_draft_title),
                nonempty(summary.deliverables_summary),
                kindLabel(summary.campaign_type),
                stateLabel(summary.campaign_state),
                compensation(summary)
            ].compactMap { $0 }
            return searchable.contains { $0.localizedCaseInsensitiveContains(query) }
        }
    }

    private var hasCampaignFilter: Bool {
        statusFilter != .all || !campaignSearch.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func campaignCountText(_ count: Int) -> String {
        if hasCampaignFilter {
            let match = count == 1 ? "match" : "matches"
            return cursor == nil ? "\(count) \(match)" : "\(count) loaded \(match)"
        }
        return cursor == nil ? "\(count)" : "\(count) loaded"
    }

    private func campaignCountAccessibilityLabel(_ count: Int) -> String {
        let campaign = count == 1 ? "campaign" : "campaigns"
        if hasCampaignFilter {
            return cursor == nil
                ? "\(count) matching \(campaign)"
                : "\(count) matching \(campaign) loaded"
        }
        return cursor == nil ? "\(count) \(campaign)" : "\(count) \(campaign) loaded"
    }

    var body: some View {
        Group {
            if workspaceHeaderIsPresented {
                campaignNavigationContent
            } else {
                NavigationStack { campaignNavigationContent }
            }
        }
        .onAppear {
            guard let analyticsOwnerID = ProductAnalyticsService.currentAuthenticatedActorID else { return }
            Task { await ProductAnalyticsService.recordPageView(.brandCampaigns, expectedActorID: analyticsOwnerID) }
        }
        .sheet(item: $selected) { summary in
            summarySheet(summary)
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
                .presentationCornerRadius(26)
        }
        .task(id: workspaceID) { await refresh() }
        .task { await watchAuthChanges() }
        .onChange(of: scenePhase) { _, phase in
            guard BrandCampaignResumeRefreshPolicy.shouldRefresh(
                sceneIsActive: phase == .active,
                loadedWorkspaceMatches: loadedWorkspaceID == workspaceID,
                isLoading: loading,
                isCheckingAccess: checkingCampaignAccess,
                isCreating: creating,
                isLoadingMore: loadingMore
            ) else { return }
            Task { await refresh() }
        }
        .onChange(of: campaignSearch) { _, value in
            if !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
               !pastCampaigns.isEmpty {
                pastCampaignsExpanded = true
            }
        }
    }

    private var campaignNavigationContent: some View {
        ZStack {
            CosignWorkspaceBackground(isDark: dark)
            ScrollView {
                VStack(alignment: .leading, spacing: CosignTheme.sectionSpacing) {
                    if !workspaceHeaderIsPresented {
                        header
                        campaignHero
                    }
                    createControls.padding(.top, workspaceHeaderIsPresented ? 18 : 0)
                    content
                }
                .frame(maxWidth: CosignTheme.workspaceContentMaxWidth, alignment: .leading)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, CosignTheme.mobileContentInset)
                .padding(.top, 20)
                .padding(.bottom, 30)
            }
            .scrollIndicators(.hidden)
            .refreshable { await refresh() }
        }
        // The workspace host adds its shared dock with the route header. Keep
        // this standalone dock only when campaigns owns its header.
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if !workspaceHeaderIsPresented {
                navigationBar
            }
        }
        .toolbar(.hidden, for: .navigationBar)
        .navigationDestination(item: $createdCampaignID) { id in
            BrandCampaignDraftEditorView(campaignID: id, workspaceID: workspaceID) {
                Task { await refresh() }
            }
        }
        .navigationDestination(item: $editingCampaignID) { id in
            BrandCampaignDraftEditorView(campaignID: id, workspaceID: workspaceID) {
                Task { await refresh() }
            }
        }
    }

    private var header: some View {
        let isAccessibilitySize = dynamicTypeSize.isAccessibilitySize
        return HStack(alignment: isAccessibilitySize ? .top : .center, spacing: 8) {
            CosignWordmarkArtwork(isDark: dark, width: 126)
            Spacer(minLength: 0)
            Text(brandName)
                .font(.caption.weight(.semibold)).foregroundStyle(muted)
                .fixedSize(horizontal: false, vertical: true)
                .multilineTextAlignment(.trailing)
                .layoutPriority(1)
        }
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .center)
    }

    private var campaignHero: some View {
        CosignWorkspacePageHeading(title: "Campaigns", detail: nil, isDark: dark)
            .padding(.vertical, 3)
    }

    @ViewBuilder
    private var createMenuIcon: some View {
        if creating {
            ProgressView()
                .controlSize(.small)
                .tint(CosignTheme.selectionAccent(isDark: dark))
                .accessibilityHidden(true)
        } else {
            Image(systemName: "plus")
                .font(.subheadline.weight(.bold))
                .foregroundStyle(CosignTheme.selectionAccent(isDark: dark))
                .accessibilityHidden(true)
        }
    }

    private var createMenuChevron: some View {
        Image(systemName: "chevron.down")
            .font(.caption.weight(.bold))
            .foregroundStyle(CosignTheme.selectionAccent(isDark: dark))
            .accessibilityHidden(true)
    }

    private var createControls: some View {
        VStack(alignment: .leading, spacing: 11) {
            if checkingCampaignAccess {
                ProgressView("Checking campaign access…")
                    .font(.footnote)
                    .tint(CosignTheme.selectionAccent(isDark: dark))
                    .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
            } else if campaignAccessCheckFailed {
                Label("Campaign access couldn’t be checked.", systemImage: "lock.circle")
                    .font(.footnote)
                    .foregroundStyle(muted)
                Button("Try again") { Task { await refresh() } }
                    .buttonStyle(.bordered)
                    .frame(minHeight: 44)
            } else if campaignCreateRecoveryFailed {
                Label("An earlier campaign creation couldn’t be checked.", systemImage: "exclamationmark.circle")
                    .font(.footnote)
                    .foregroundStyle(dark ? CosignTheme.darkErrorInk : CosignTheme.errorInk)
                    .fixedSize(horizontal: false, vertical: true)
                Button("Retry check") { Task { await refresh() } }
                    .buttonStyle(.bordered)
                    .frame(minHeight: 44)
            } else if !campaignMembershipActive {
                Label("This Brand workspace isn’t available.", systemImage: "lock")
                    .font(.footnote)
                    .foregroundStyle(muted)
                    .fixedSize(horizontal: false, vertical: true)
            } else if canManageCampaigns {
                Menu {
                    Menu("Public campaign") {
                        Button("TikTok Shop draft") {
                            Task { await beginCreate(.tiktokShop, visibility: .public) }
                        }
                        Button("UGC draft") {
                            Task { await beginCreate(.ugc, visibility: .public) }
                        }
                        Button("Meta Ads draft") {
                            Task { await beginCreate(.metaAds, visibility: .public) }
                        }
                    }
                    Menu {
                        Text("Only Featured and Icon Creators can receive invitations.")
                        Button("TikTok Shop draft") {
                            Task { await beginCreate(.tiktokShop, visibility: .inviteOnly) }
                        }
                        Button("UGC draft") {
                            Task { await beginCreate(.ugc, visibility: .inviteOnly) }
                        }
                        Button("Meta Ads draft") {
                            Task { await beginCreate(.metaAds, visibility: .inviteOnly) }
                        }
                    } label: {
                        Label("Invite-only campaign", systemImage: "lock")
                    }
                } label: {
                    Group {
                        if dynamicTypeSize.isAccessibilitySize {
                            VStack(alignment: .leading, spacing: 6) {
                                HStack {
                                    createMenuIcon
                                    Spacer(minLength: 8)
                                    createMenuChevron
                                }
                                VStack(alignment: .leading, spacing: 0) {
                                    Text(creating ? "Creating" : "New")
                                        .fixedSize(horizontal: true, vertical: false)
                                    Text(creating ? "draft…" : "campaign")
                                        .fixedSize(horizontal: true, vertical: false)
                                }
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(ink)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        } else {
                            HStack(spacing: 12) {
                                createMenuIcon
                                Text(creating ? "Creating draft…" : "New campaign")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(ink)
                                    .fixedSize(horizontal: false, vertical: true)
                                    .layoutPriority(1)
                                Spacer(minLength: 8)
                                createMenuChevron
                            }
                        }
                    }
                    .padding(.horizontal, 15)
                    .padding(.vertical, dynamicTypeSize.isAccessibilitySize ? 12 : 0)
                    .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
                    .background(campaignControlSurface(
                        RoundedRectangle(cornerRadius: CosignTheme.controlRadius, style: .continuous)
                    ))
                    .overlay {
                        RoundedRectangle(cornerRadius: CosignTheme.controlRadius, style: .continuous)
                            .strokeBorder(border.opacity(dark ? 0.9 : 0.75), lineWidth: 1)
                    }
                }
                .disabled(creating || pendingCreate != nil)
                .buttonStyle(.plain)
                .accessibilityLabel(creating ? "Creating campaign draft" : "New campaign")
                .accessibilityHint("Choose a public or invite-only campaign and format.")
                .accessibilityIdentifier("brand.campaigns.create-menu")
                if let createError {
                    Label(createError, systemImage: "exclamationmark.circle.fill")
                        .font(.footnote)
                        .foregroundStyle(dark ? CosignTheme.darkErrorInk : CosignTheme.errorInk)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, 2)
                }
                if pendingCreate != nil {
                    Button {
                        Task { await sendCreate() }
                    } label: {
                        Label(creating ? "Checking creation…" : "Retry original creation",
                              systemImage: creating ? "clock" : "arrow.clockwise")
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity, minHeight: 46)
                    }
                    .disabled(creating)
                    .buttonStyle(.borderedProminent)
                    .tint(CosignTheme.purple)
                }
            } else {
                Label("Only workspace owners can create or edit campaigns.",
                      systemImage: "lock")
                    .font(.footnote)
                    .foregroundStyle(muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    @ViewBuilder private var content: some View {
        if !campaignMembershipActive || campaignAccessCheckFailed {
            EmptyView()
        } else if loading && campaigns.isEmpty {
            statePanel("Loading campaigns…", isLoading: true)
        } else if failed && campaigns.isEmpty {
            VStack(spacing: 14) {
                statePanel("Campaigns couldn’t load.")
                Button("Retry") { Task { await refresh() } }
                    .buttonStyle(.borderedProminent)
                    .tint(CosignTheme.purple)
                    .frame(minHeight: 44)
            }
        } else {
            VStack(alignment: .leading, spacing: 20) {
                if refreshFailed {
                    refreshFailureNotice
                }
                if campaigns.isEmpty {
                    emptyCampaignsPanel
                } else if matchingCampaigns.isEmpty && campaigns.allSatisfy({ !mayViewCampaign($0) }) {
                    campaignVisibilityUnconfirmedPanel
                } else {
                    campaignListControls
                    if matchingCampaigns.isEmpty {
                        noCampaignMatchesPanel
                    } else {
                        campaignGroup("Published", campaigns: publishedCampaigns)
                        campaignGroup("Drafts & checks", campaigns: draftCampaigns)
                        pastCampaignsSection
                    }
                }
                if cursor != nil && campaigns.contains(where: mayViewCampaign) {
                    if moreFailed {
                        Text("More campaigns didn’t load.")
                            .font(.caption)
                            .foregroundStyle(muted)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    Button {
                        Task { await loadMore() }
                    } label: {
                        HStack(spacing: 8) {
                            if loadingMore {
                                ProgressView()
                                    .controlSize(.small)
                                    .tint(CosignTheme.selectionAccent(isDark: dark))
                                    .accessibilityHidden(true)
                            }
                            Text(loadingMore ? "Loading more…" :
                                 moreFailed ? "Retry loading more" : "Load more")
                        }
                        .frame(maxWidth: .infinity, minHeight: 48)
                    }
                    .disabled(loadingMore)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(CosignTheme.purple)
                    .background(campaignControlSurface(
                        RoundedRectangle(cornerRadius: CosignTheme.controlRadius, style: .continuous)
                    ))
                    .accessibilityIdentifier("brand.campaigns.load-more")
                    .accessibilityLabel(loadingMore ? "Loading more campaigns" :
                                        moreFailed ? "Retry loading more campaigns" : "Load more campaigns")
                    .accessibilityHint(loadingMore ? "The next page is loading." :
                                       moreFailed ? "Retries the next page of campaigns." :
                                       "Loads the next page of campaigns.")
                }
            }
        }
    }

    private var refreshFailureNotice: some View {
        Button {
            Task { await refresh() }
        } label: {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 9) {
                    Image(systemName: "arrow.clockwise")
                        .font(.caption.weight(.semibold))
                        .accessibilityHidden(true)
                    Text("Couldn’t refresh campaigns.")
                        .font(.footnote.weight(.medium))
                        .fixedSize()
                    Spacer(minLength: 4)
                    Text("Retry")
                        .font(.footnote.weight(.semibold))
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text("Couldn’t refresh campaigns.")
                        .font(.footnote.weight(.medium))
                    Text("Retry")
                        .font(.footnote.weight(.semibold))
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .foregroundStyle(dark ? CosignTheme.darkWarningInk : CosignTheme.warningInk)
            .padding(.horizontal, 14)
            .frame(maxWidth: .infinity, minHeight: 44)
            .background(surface, in: RoundedRectangle(cornerRadius: CosignTheme.controlRadius, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: CosignTheme.controlRadius, style: .continuous)
                    .strokeBorder(border.opacity(0.85), lineWidth: 1)
            }
            .contentShape(RoundedRectangle(cornerRadius: CosignTheme.controlRadius, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityHint("Reloads campaigns for this workspace")
        .accessibilityIdentifier("brand.campaigns.refresh-retry")
    }

    private var emptyCampaignsPanel: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(canManageCampaigns ? "No campaigns" : "No campaigns in this workspace")
                .font(.headline.weight(.semibold))
                .foregroundStyle(ink)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            Text(canManageCampaigns
                 ? "Drafts stay off Creator Board until published."
                 : "A workspace owner can create a campaign.")
                .font(.footnote)
                .foregroundStyle(muted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .cosignBrandCard(isDark: dark)
    }

    private var campaignVisibilityUnconfirmedPanel: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Campaign access couldn’t be confirmed")
                .font(.headline.weight(.semibold))
                .foregroundStyle(ink)
            Text("Refresh after your workspace permissions are updated.")
                .font(.footnote)
                .foregroundStyle(muted)
            Button("Refresh campaigns") { Task { await refresh() } }
                .buttonStyle(.borderedProminent)
                .tint(CosignTheme.purple)
                .frame(minHeight: 44)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .cosignBrandCard(isDark: dark)
    }

    @ViewBuilder private var campaignListControls: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                campaignSearchField
                campaignStatusMenu
            }
            VStack(alignment: .leading, spacing: 8) {
                campaignSearchField
                campaignStatusMenu
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var campaignSearchField: some View {
        HStack(spacing: 9) {
            Image(systemName: "magnifyingglass")
                .font(.subheadline.weight(.medium))
                .foregroundStyle(muted)
                .accessibilityHidden(true)
            TextField("Search campaigns", text: $campaignSearch)
                .font(.body)
                .textInputAutocapitalization(.never)
                .submitLabel(.search)
                .focused($campaignSearchFocused)
                .onSubmit { campaignSearchFocused = false }
                .accessibilityLabel("Search campaigns")
                .accessibilityHint(cursor == nil
                    ? "Searches campaigns in this workspace."
                    : "Searches loaded campaigns. Load more for older results.")
                .accessibilityIdentifier("brand.campaigns.search")
            if !campaignSearch.isEmpty {
                Button {
                    campaignSearch = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.body)
                        .foregroundStyle(muted)
                        .frame(width: 44, height: 44)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear campaign search")
            }
        }
        .padding(.leading, 14)
        .padding(.trailing, campaignSearch.isEmpty ? 14 : 4)
        .frame(maxWidth: .infinity, minHeight: 46)
        .background(campaignControlSurface(
            RoundedRectangle(cornerRadius: CosignTheme.controlRadius, style: .continuous)
        ))
        .overlay(RoundedRectangle(cornerRadius: CosignTheme.controlRadius, style: .continuous).strokeBorder(border, lineWidth: 1))
    }

    private var campaignStatusMenu: some View {
        Menu {
            ForEach(BrandCampaignStatusFilter.allCases) { filter in
                Button {
                    statusFilter = filter
                    if filter == .past { pastCampaignsExpanded = true }
                } label: {
                    if statusFilter == filter {
                        Label(filter.title, systemImage: "checkmark")
                    } else {
                        Text(filter.title)
                    }
                }
            }
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "line.3.horizontal.decrease")
                    .accessibilityHidden(true)
                Text(statusFilter == .all ? "Filter" : statusFilter.title)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
            }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(ink)
            .padding(.horizontal, 13)
            .frame(minHeight: 46)
            .background(campaignControlSurface(
                RoundedRectangle(cornerRadius: CosignTheme.controlRadius, style: .continuous)
            ))
            .overlay(RoundedRectangle(cornerRadius: CosignTheme.controlRadius, style: .continuous).strokeBorder(border, lineWidth: 1))
            .contentShape(RoundedRectangle(cornerRadius: CosignTheme.controlRadius, style: .continuous))
        }
        .accessibilityLabel("Filter campaigns by status")
        .accessibilityValue(statusFilter.title)
        .accessibilityHint("Shows all campaigns or a status group.")
    }

    private var noCampaignMatchesPanel: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("No matching campaigns")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(ink)
                .accessibilityAddTraits(.isHeader)
            if cursor != nil {
                Text("Load more to search older campaigns.")
                    .font(.footnote)
                    .foregroundStyle(muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Button("Clear search and filter") {
                campaignSearch = ""
                statusFilter = .all
            }
            .font(.footnote.weight(.semibold))
            .buttonStyle(.bordered)
            .accessibilityHint("Shows all campaigns currently loaded.")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .cosignBrandCard(isDark: dark)
    }

    @ViewBuilder private func campaignGroup(
        _ title: String, campaigns entries: [BrandCampaignSummary]
    ) -> some View {
        if !entries.isEmpty {
            VStack(alignment: .leading, spacing: 11) {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 12) {
                        campaignGroupTitle(title)
                        Rectangle().fill(border).frame(height: 1).accessibilityHidden(true)
                        campaignGroupCount(entries.count)
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        campaignGroupTitle(title)
                        HStack(spacing: 8) {
                            Rectangle().fill(border).frame(height: 1).accessibilityHidden(true)
                            campaignGroupCount(entries.count)
                        }
                    }
                }
                VStack(spacing: 0) {
                    ForEach(entries) { summary in
                        campaignCard(summary, showsDivider: summary.campaign_id != entries.last?.campaign_id)
                    }
                }
                .cosignBrandCard(isDark: dark, padding: 0)
            }
        }
    }

    private func campaignGroupTitle(_ title: String) -> some View {
        Text(title)
            .font(.headline.weight(.bold))
            .foregroundStyle(ink)
            .fixedSize(horizontal: true, vertical: false)
            .accessibilityAddTraits(.isHeader)
    }

    private func campaignGroupCount(_ count: Int) -> some View {
        Text(campaignCountText(count))
            .font(.caption.weight(.semibold).monospacedDigit())
            .foregroundStyle(muted)
            .fixedSize(horizontal: true, vertical: false)
            .accessibilityLabel(campaignCountAccessibilityLabel(count))
    }

    @ViewBuilder private var pastCampaignsSection: some View {
        if !pastCampaigns.isEmpty {
            VStack(alignment: .leading, spacing: 11) {
                Button {
                    withAnimation(.easeInOut(duration: 0.18)) {
                        pastCampaignsExpanded.toggle()
                    }
                } label: {
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 12) {
                            Text("Paused & past")
                                .font(.headline.weight(.semibold))
                                .foregroundStyle(ink)
                            Rectangle()
                                .fill(border)
                                .frame(height: 1)
                                .accessibilityHidden(true)
                            pastCampaignCountAndChevron
                        }
                        VStack(alignment: .leading, spacing: 7) {
                            Text("Paused & past")
                                .font(.headline.weight(.semibold))
                                .foregroundStyle(ink)
                            HStack(spacing: 8) {
                                Rectangle()
                                    .fill(border)
                                    .frame(height: 1)
                                    .accessibilityHidden(true)
                                pastCampaignCountAndChevron
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Paused and past campaigns, \(pastCampaigns.count)")
                .accessibilityValue(pastCampaignsExpanded ? "Expanded" : "Collapsed")
                .accessibilityHint(pastCampaignsExpanded ? "Hides these campaigns" : "Shows these campaigns")
                .accessibilityIdentifier("brand.campaigns.past-toggle")

                if pastCampaignsExpanded {
                    VStack(spacing: 0) {
                        ForEach(pastCampaigns) { summary in
                            campaignCard(summary, showsDivider: summary.campaign_id != pastCampaigns.last?.campaign_id)
                        }
                    }
                    .cosignBrandCard(isDark: dark, padding: 0)
                }
            }
        }
    }

    private var pastCampaignCountAndChevron: some View {
        HStack(spacing: 8) {
            Text(campaignCountText(pastCampaigns.count))
                .font(.caption.weight(.semibold).monospacedDigit())
                .foregroundStyle(muted)
                .accessibilityLabel(campaignCountAccessibilityLabel(pastCampaigns.count))
            Image(systemName: "chevron.down")
                .font(.caption.weight(.bold))
                .foregroundStyle(muted)
                .rotationEffect(.degrees(pastCampaignsExpanded ? 180 : 0))
                .accessibilityHidden(true)
        }
    }

    private func campaignCard(_ summary: BrandCampaignSummary, showsDivider: Bool = false) -> some View {
        let canEdit = canEditCampaign(summary)
        let needsEditing = summary.campaign_state == .draft
        let compensationText = compensation(summary)
        return VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 9) {
                campaignMeta(summary)
                Text(nonempty(summary.title) ?? "Untitled campaign")
                    .font(.system(.title3, design: .rounded, weight: .bold))
                    .foregroundStyle(ink)
                    .fixedSize(horizontal: false, vertical: true)
                if let published = summary.published_version,
                   summary.latest_version > published {
                    Text(draftNote(summary))
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(CosignTheme.selectionAccent(isDark: dark))
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let deliverables = nonempty(summary.deliverables_summary) {
                    (Text("Deliverables · ")
                        .fontWeight(.semibold)
                        .foregroundColor(muted)
                     + Text(deliverables)
                        .fontWeight(.regular)
                        .foregroundColor(muted))
                        .font(.footnote)
                        .fixedSize(horizontal: false, vertical: true)
                }
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text("Compensation")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(muted)
                        Spacer(minLength: 6)
                        Text(compensationText)
                            .font(.footnote.weight(.medium))
                            .foregroundStyle(ink)
                            .fixedSize(horizontal: true, vertical: false)
                    }
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Compensation")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(muted)
                        Text(compensationText)
                            .font(.footnote.weight(.medium))
                            .foregroundStyle(ink)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .combine)
                if mayReviewApplications(summary) &&
                   (summary.applicant_count > 0 || summary.allPendingReviewCount > 0
                    || summary.all_pending_review_count == nil) {
                    applicantSummary(summary)
                        .padding(.top, 2)
                }
                if canEdit {
                    if needsEditing {
                        editCampaignButton(summary, prominent: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    } else {
                        ViewThatFits(in: .horizontal) {
                            HStack(spacing: 10) {
                                editCampaignButton(summary, prominent: false)
                                Spacer(minLength: 4)
                                openCampaignButton(summary, prominent: true)
                            }
                            VStack(spacing: 8) {
                                editCampaignButton(summary, prominent: false)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                openCampaignButton(summary, prominent: true)
                                    .frame(maxWidth: .infinity)
                            }
                        }
                    }
                } else {
                    openCampaignButton(summary, prominent: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                if summary.published_version != nil &&
                    (canEditCampaign(summary) || mayReviewApplications(summary)) {
                    Button {
                        campaignCloseError = nil
                        selected = summary
                    } label: {
                        Text("Manage campaign")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(accent(summary.campaign_type))
                            .frame(minHeight: 44, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Manage campaign \(nonempty(summary.title) ?? "Untitled campaign")")
                    .accessibilityIdentifier("brand.campaign.manage.\(summary.campaign_id.uuidString.lowercased())")
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 15)
            if showsDivider {
                Rectangle()
                    .fill(border.opacity(0.8))
                    .frame(height: 1)
                    .padding(.leading, 16)
                    .accessibilityHidden(true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private func campaignMeta(_ summary: BrandCampaignSummary) -> some View {
        let category = HStack(spacing: 7) {
            Text(kindLabel(summary.campaign_type))
                .font(.caption.weight(.semibold))
                .foregroundStyle(accent(summary.campaign_type))
                .fixedSize(horizontal: false, vertical: true)
            if summary.visibility == .inviteOnly {
                Label("Invite only", systemImage: "lock.fill")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(muted)
                    .accessibilityLabel("Invite only campaign")
            }
        }

        if dynamicTypeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 7) {
                category
                campaignStateBadge(summary.campaign_state)
            }
        } else {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    category
                    Spacer(minLength: 0)
                    campaignStateBadge(summary.campaign_state)
                }
                VStack(alignment: .leading, spacing: 7) {
                    category
                    campaignStateBadge(summary.campaign_state)
                }
            }
        }
    }

    private func campaignStateBadge(_ state: BrandCampaignState) -> some View {
        let title: String
        switch state {
        case .draft: title = "Unpublished draft"
        case .pendingChecks: title = "Waiting on checks"
        case .published, .paused, .filledOrClosed, .archived, .removed:
            title = stateLabel(state)
        }
        return HStack(spacing: 6) {
            Circle()
                .fill(stateTint(state))
                .frame(width: 6, height: 6)
                .accessibilityHidden(true)
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(stateTint(state))
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Status: \(title)")
    }

    @ViewBuilder private func applicantSummary(_ summary: BrandCampaignSummary) -> some View {
        let applicantCount = visibleApplicantCount(summary)
        let pendingReviewCount = visiblePendingReviewCount(summary)
        let applied = Text("\(applicantCount) applied")
            .foregroundColor(muted)
        let review = Text(summary.all_pending_review_count == nil
            ? (pendingReviewCount > 0 ? "At least \(pendingReviewCount) to review" : "Review count unavailable")
            : "\(pendingReviewCount) to review")
            .foregroundColor(pendingReviewCount > 0
                ? CosignTheme.selectionAccent(isDark: dark) : muted)
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 3) {
                    applied
                    review
                }
            } else {
                (applied + Text(" · ").foregroundColor(muted) + review)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .font(.caption.weight(.medium).monospacedDigit())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(BrandCampaignApplicantSummaryAccessibility.label(
            applicantCount: applicantCount,
            pendingReviewCount: pendingReviewCount,
            allVersionCountKnown: summary.all_pending_review_count != nil
        ))
    }

    @ViewBuilder private func openCampaignButton(
        _ summary: BrandCampaignSummary, prominent: Bool
    ) -> some View {
        // The card already shows the applicant and review counts above this action.
        let canReview = mayReviewApplications(summary)
        let pendingReviewCount = visiblePendingReviewCount(summary)
        let countUnavailable = summary.all_pending_review_count == nil
        let applicationAction = countUnavailable
            ? "Review application history"
            : pendingReviewCount > 0 ? "Review applications" : "View applications"
        let includeAllBriefVersions = summary.shouldReviewAllApplicantVersions
        let detailAction = summary.campaign_state == .pendingChecks
            ? "View check status"
            : summary.published_version != nil && !canReview
                ? "View details"
                : prominent ? "Open campaign" : "View details"
        if (summary.campaign_state == .published || pendingReviewCount > 0),
           canReview,
           let publishedVersion = summary.published_version {
            NavigationLink {
                BrandApplicantsView(
                    campaignID: summary.campaign_id,
                    workspaceID: workspaceID,
                    version: includeAllBriefVersions ? nil : publishedVersion,
                    title: summary.title ?? "Untitled campaign",
                    kind: summary.campaign_type,
                    initialFilter: BrandCampaignApplicantReviewPolicy.shouldStartInReviewFilter(
                        allPendingReviewCount: summary.all_pending_review_count,
                        currentVersionPendingReviewCount: summary.pending_review_count
                    ) ? .toReview : .all,
                    backButtonTitle: "Back to campaigns"
                )
            } label: {
                campaignActionLabel(applicationAction, prominent: prominent)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(applicationAction) for \(nonempty(summary.title) ?? "Untitled campaign")")
        } else {
            Button {
                campaignCloseError = nil
                selected = summary
            } label: {
                campaignActionLabel(detailAction, prominent: prominent)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Open campaign details for \(nonempty(summary.title) ?? "Untitled campaign")")
        }
    }

    @ViewBuilder
    private func campaignControlSurface<Shape: InsettableShape>(_ shape: Shape) -> some View {
        if dark {
            shape.fill(.ultraThinMaterial)
                .overlay { shape.fill(CosignTheme.darkSurface.opacity(0.58)) }
        } else {
            shape.fill(CosignTheme.contentGlassWash)
        }
    }

    private func campaignActionLabel(_ title: String, prominent: Bool) -> some View {
        Text(title)
            .font(.footnote.weight(.semibold))
            .foregroundStyle(prominent ? Color.white : CosignTheme.selectionAccent(isDark: dark))
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 14)
            .frame(minHeight: 44)
            .background {
                if prominent {
                    RoundedRectangle(cornerRadius: 12, style: .continuous).fill(CosignTheme.purple)
                } else {
                    campaignControlSurface(RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
            }
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(
                prominent ? Color.clear : (dark ? Color.white.opacity(0.14) : border), lineWidth: 1
            ))
    }

    private func editCampaignButton(_ summary: BrandCampaignSummary, prominent: Bool) -> some View {
        let title: String
        if summary.campaign_state == .draft {
            title = "Continue editing"
        } else if let publishedVersion = summary.published_version,
                  summary.latest_version > publishedVersion {
            title = "Edit draft"
        } else {
            title = "Edit brief"
        }
        return Button { editingCampaignID = summary.campaign_id } label: {
            Text(title)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(prominent ? Color.white : CosignTheme.selectionAccent(isDark: dark))
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 12)
                .frame(minHeight: 44)
                .background {
                    if prominent {
                        RoundedRectangle(cornerRadius: 12, style: .continuous).fill(CosignTheme.purple)
                    } else {
                        campaignControlSurface(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                }
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(
                    prominent ? Color.clear : (dark ? Color.white.opacity(0.14) : border), lineWidth: 1
                ))
        }
        .buttonStyle(.plain)
        .disabled(!canEditCampaign(summary))
        .accessibilityLabel("\(title) for \(nonempty(summary.title) ?? "Untitled campaign")")
        .accessibilityHint(canEditCampaign(summary)
            ? "Edits this campaign draft."
            : campaignEditUnavailableCopy(summary))
    }

    private func summarySheet(_ summary: BrandCampaignSummary) -> some View {
        NavigationStack {
            ZStack {
                surface.ignoresSafeArea()
                ScrollView {
                    VStack(alignment: .leading, spacing: CosignTheme.sectionSpacing) {
                        HStack {
                            Spacer()
                            Button { selected = nil } label: {
                                Image(systemName: "xmark")
                                    .font(.subheadline.weight(.bold))
                                    .foregroundStyle(muted)
                                    .frame(width: 44, height: 44)
                                    .background(CosignTheme.lavenderWash, in: Circle())
                            }
                            .accessibilityLabel("Close campaign summary")
                        }
                        Text(kindLabel(summary.campaign_type))
                            .font(.caption.weight(.bold))
                            .foregroundStyle(CosignTheme.purple)
                        Text(nonempty(summary.title) ?? "Untitled draft")
                            .font(.largeTitle.weight(.bold))
                            .foregroundStyle(ink)
                            .accessibilityAddTraits(.isHeader)
                        Text(compensation(summary))
                            .font(.headline).foregroundStyle(ink)
                        if mayReviewApplications(summary) {
                            Group {
                                if dynamicTypeSize.isAccessibilitySize {
                                    VStack(alignment: .leading, spacing: 12) {
                                        tile(stateLabel(summary.campaign_state), "Status")
                                        tile("\(summary.applicant_count)", "Applicants")
                                        tile(BrandCampaignApplicantReviewPolicy.pendingReviewCountLabel(
                                            allPendingReviewCount: summary.all_pending_review_count,
                                            currentVersionPendingReviewCount: summary.pending_review_count
                                        ), "To review")
                                    }
                                } else {
                                    HStack(spacing: 0) {
                                        tile(stateLabel(summary.campaign_state), "Status")
                                        Rectangle()
                                            .fill(border)
                                            .frame(width: 1, height: 34)
                                            .padding(.horizontal, 10)
                                            .accessibilityHidden(true)
                                        tile("\(summary.applicant_count)", "Applicants")
                                        Rectangle()
                                            .fill(border)
                                            .frame(width: 1, height: 34)
                                            .padding(.horizontal, 10)
                                            .accessibilityHidden(true)
                                        tile(BrandCampaignApplicantReviewPolicy.pendingReviewCountLabel(
                                            allPendingReviewCount: summary.all_pending_review_count,
                                            currentVersionPendingReviewCount: summary.pending_review_count
                                        ), "To review")
                                    }
                                }
                            }
                            .padding(.vertical, 11)
                            .overlay(alignment: .top) { Rectangle().fill(border).frame(height: 1) }
                            .overlay(alignment: .bottom) { Rectangle().fill(border).frame(height: 1) }
                        }
                        VStack(alignment: .leading, spacing: 8) {
                            Text("DELIVERABLES")
                                .font(.caption.weight(.bold))
                                .tracking(0.75)
                                .foregroundStyle(muted)
                            Text(nonempty(summary.deliverables_summary) ??
                                 "Not set in this draft.")
                                .font(.subheadline).foregroundStyle(ink)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        if summary.campaign_state == .pendingChecks {
                            Label("Campaign checks are in progress. Editing resumes when they finish.",
                                  systemImage: "clock")
                                .font(.footnote).foregroundStyle(muted)
                                .fixedSize(horizontal: false, vertical: true)
                        } else if summary.published_version == nil {
                            Text("Applicants will appear after this campaign is published.")
                                .font(.footnote).foregroundStyle(muted)
                        }
                        if supportsDraftEditing(summary) && !canEditCampaign(summary) {
                            Label(campaignEditUnavailableCopy(summary),
                                  systemImage: "lock")
                                .font(.footnote)
                                .foregroundStyle(muted)
                        }
                        if summary.published_version != nil && !mayReviewApplications(summary) {
                            Label(reviewApplicationsUnavailableCopy(summary),
                                  systemImage: "lock")
                                .font(.footnote)
                                .foregroundStyle(muted)
                        }
                        if canEditCampaign(summary) ||
                           (summary.published_version != nil && mayReviewApplications(summary)) {
                            ViewThatFits(in: .horizontal) {
                                HStack(spacing: 10) {
                                    if canEditCampaign(summary) {
                                        Button("Edit listing") { editingCampaignID = summary.campaign_id }
                                    }
                                    if summary.published_version != nil && mayReviewApplications(summary) {
                                        Button(summary.all_pending_review_count == nil
                                               ? "Review application history"
                                               : visiblePendingReviewCount(summary) > 0
                                                   ? "Review applications" : "View applications") {
                                            reviewingAllApplicantVersions =
                                                summary.shouldReviewAllApplicantVersions
                                            reviewingCampaignID = summary.campaign_id
                                        }
                                    }
                                }
                                .frame(maxWidth: .infinity)
                                VStack(spacing: 8) {
                                    if canEditCampaign(summary) {
                                        Button("Edit listing") { editingCampaignID = summary.campaign_id }
                                            .frame(maxWidth: .infinity, minHeight: 44)
                                    }
                                    if summary.published_version != nil && mayReviewApplications(summary) {
                                        Button(summary.all_pending_review_count == nil
                                               ? "Review application history"
                                               : visiblePendingReviewCount(summary) > 0
                                                   ? "Review applications" : "View applications") {
                                            reviewingAllApplicantVersions =
                                                summary.shouldReviewAllApplicantVersions
                                            reviewingCampaignID = summary.campaign_id
                                        }
                                        .frame(maxWidth: .infinity, minHeight: 44)
                                    }
                                }
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(CosignTheme.purple)
                            .frame(maxWidth: .infinity)
                        }
                        campaignClosureControls(summary)
                    }
                    .frame(maxWidth: CosignTheme.workspaceContentMaxWidth, alignment: .leading)
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, CosignTheme.mobileContentInset)
                    .padding(.top, 20)
                    .padding(.bottom, 30)
                }
            }
            .toolbar(.hidden, for: .navigationBar)
            .confirmationDialog(
                "Close this campaign listing?",
                isPresented: $confirmingCampaignClose,
                titleVisibility: .visible
            ) {
                Button("Close listing", role: .destructive) {
                    Task { await closeCampaignListing(summary) }
                }
                Button("Keep listing open", role: .cancel) { }
            } message: {
                Text("New applications will stop. Review or pass pending applications first. Existing accepted deals and the published brief stay unchanged.")
            }
            .navigationDestination(item: $editingCampaignID) { id in
                BrandCampaignDraftEditorView(campaignID: id, workspaceID: workspaceID) {
                    Task { await refresh() }
                }
            }
            .navigationDestination(item: $reviewingCampaignID) { id in
                BrandApplicantsView(
                    campaignID: id,
                    workspaceID: workspaceID,
                    version: reviewingAllApplicantVersions
                        ? nil : summary.published_version,
                    title: summary.title ?? "Untitled campaign",
                    kind: summary.campaign_type,
                    initialFilter: BrandCampaignApplicantReviewPolicy.shouldStartInReviewFilter(
                        allPendingReviewCount: summary.all_pending_review_count,
                        currentVersionPendingReviewCount: summary.pending_review_count
                    ) ? .toReview : .all
                )
            }
        }
    }

    @ViewBuilder
    private func campaignClosureControls(_ summary: BrandCampaignSummary) -> some View {
        if canManageCampaigns &&
            (summary.campaign_state == .published || summary.campaign_state == .paused) {
            VStack(alignment: .leading, spacing: 9) {
                if summary.all_pending_review_count == nil {
                    Label(
                        "The all-version review count is unavailable. Review all brief versions first; the server will refuse closure if pending applications remain.",
                        systemImage: "questionmark.circle"
                    )
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(muted)
                    .fixedSize(horizontal: false, vertical: true)
                    if mayReviewApplications(summary) {
                        Button("Review application history") {
                            reviewingAllApplicantVersions = true
                            reviewingCampaignID = summary.campaign_id
                        }
                        .font(.footnote.weight(.semibold))
                    }
                }
                if visiblePendingReviewCount(summary) > 0 {
                    Label(
                        "Review or pass all pending applications before closing.",
                        systemImage: "person.crop.circle.badge.exclamationmark"
                    )
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(muted)
                    .fixedSize(horizontal: false, vertical: true)
                } else {
                    Button {
                        if campaignCloseError != nil && !campaignCloseNeedsConfirmation {
                            Task { await closeCampaignListing(summary) }
                        } else {
                            confirmingCampaignClose = true
                        }
                    } label: {
                        HStack(spacing: 9) {
                            if closingCampaignID == summary.campaign_id {
                                ProgressView().tint(muted)
                            }
                            Text(closingCampaignID == summary.campaign_id
                                 ? "Closing listing…"
                                 : campaignCloseNeedsConfirmation
                                     ? "Review and confirm"
                                     : (campaignCloseError == nil ? "Close listing" : "Retry closing"))
                            Spacer(minLength: 0)
                        }
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(dark ? CosignTheme.darkErrorInk : CosignTheme.errorInk)
                        .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(closingCampaignID == summary.campaign_id || !canManageCampaigns)
                    .accessibilityLabel(campaignCloseNeedsConfirmation
                        ? "Review updated listing for \(nonempty(summary.title) ?? "Untitled campaign")"
                        : "Close listing for \(nonempty(summary.title) ?? "Untitled campaign")")
                    .accessibilityIdentifier("brand.campaign.close-listing.\(summary.campaign_id.uuidString.lowercased())")
                    .accessibilityHint(campaignCloseNeedsConfirmation
                        ? "Opens a new confirmation for the updated listing."
                        : "Stops new applications and preserves the published brief and existing deals.")
                }
                if let campaignCloseError {
                    Label(campaignCloseError, systemImage: "exclamationmark.circle")
                        .font(.footnote)
                        .foregroundStyle(dark ? CosignTheme.darkErrorInk : CosignTheme.errorInk)
                        .fixedSize(horizontal: false, vertical: true)
                    if campaignCloseError == CampaignClosureError.pendingApplications.localizedDescription {
                        Button("Review pending applications") {
                            // A close rejection is authoritative evidence that pending work
                            // exists even if this client is paired with the older summary RPC,
                            // which has no all-version count. Open the complete queue.
                            reviewingAllApplicantVersions = true
                            reviewingCampaignID = summary.campaign_id
                        }
                        .font(.footnote.weight(.semibold))
                        .accessibilityHint("Opens the full application history so earlier brief versions can be reviewed before closing the listing.")
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 4)
        }
    }

    @MainActor
    private func closeCampaignListing(_ summary: BrandCampaignSummary) async {
        guard canManageCampaigns, let actorID = campaignActorID,
              let publishedVersion = summary.published_version,
              summary.campaign_state == .published || summary.campaign_state == .paused else {
            campaignCloseError = CampaignClosureError.invalidRequest.localizedDescription
            return
        }
        guard closingCampaignID == nil else { return }
        let operationID = UUID()
        let requestWorkspaceID = workspaceID
        closingCampaignID = summary.campaign_id
        activeCampaignCloseOperationID = operationID
        campaignCloseError = nil

        var attempt: BrandCampaignCloseAttempt?
        do {
            if let saved = try BrandCampaignCloseAttemptStore.load(
                actorID: actorID, campaignID: summary.campaign_id
            ) {
                guard saved.workspaceID == requestWorkspaceID else {
                    throw CampaignClosureError.unavailableSavedAttempt
                }
                attempt = saved
            } else {
                let newAttempt = try BrandCampaignCloseAttempt.make(
                    workspaceID: requestWorkspaceID, actorID: actorID,
                    campaignID: summary.campaign_id,
                    publishedVersion: publishedVersion,
                    expectedState: summary.campaign_state
                )
                try BrandCampaignCloseAttemptStore.save(newAttempt)
                attempt = newAttempt
            }
            guard let requestAttempt = attempt else {
                throw CampaignClosureError.unavailableSavedAttempt
            }
            _ = try await CampaignClosureService.close(requestAttempt)
            _ = BrandCampaignCloseAttemptStore.clear(ifMatching: requestAttempt)
            guard mayApplyCampaignCloseCompletion(
                operationID: operationID,
                actorID: actorID,
                workspaceID: requestWorkspaceID,
                campaignID: summary.campaign_id
            ) else { return }
            activeCampaignCloseOperationID = nil
            campaignCloseError = nil
            selected = nil
            closingCampaignID = nil
            await refresh()
        } catch let error as PostgrestError where
            CampaignClosureRecoveryPolicy.isDefinitiveStateConflict(
                code: error.code, message: error.message
            ) {
            guard mayApplyCampaignCloseCompletion(
                operationID: operationID,
                actorID: actorID,
                workspaceID: requestWorkspaceID,
                campaignID: summary.campaign_id
            ) else { return }
            guard let requestAttempt = attempt,
                  BrandCampaignCloseAttemptStore.clear(ifMatching: requestAttempt) else {
                campaignCloseError = CampaignClosureError.unavailableSavedAttempt.localizedDescription
                activeCampaignCloseOperationID = nil
                closingCampaignID = nil
                await refresh()
                return
            }
            campaignCloseError = CampaignClosureError.listingChangedNeedsReview.localizedDescription
            activeCampaignCloseOperationID = nil
            closingCampaignID = nil
            await refreshCampaignForFreshCloseConfirmation(
                campaignID: summary.campaign_id,
                actorID: actorID,
                workspaceID: requestWorkspaceID
            )
        } catch {
            guard mayApplyCampaignCloseCompletion(
                operationID: operationID,
                actorID: actorID,
                workspaceID: requestWorkspaceID,
                campaignID: summary.campaign_id
            ) else { return }
            campaignCloseError = campaignClosureMessage(for: error)
            activeCampaignCloseOperationID = nil
            closingCampaignID = nil
        }
    }

    private var campaignCloseNeedsConfirmation: Bool {
        campaignCloseError == CampaignClosureError.listingChangedNeedsReview.localizedDescription
    }

    @MainActor
    private func refreshCampaignForFreshCloseConfirmation(
        campaignID: UUID,
        actorID: UUID,
        workspaceID requestWorkspaceID: UUID
    ) async {
        let shouldReopenSelected = selected?.campaign_id == campaignID
        if shouldReopenSelected {
            selected = nil
        }
        await refresh()
        guard shouldReopenSelected,
              workspaceID == requestWorkspaceID,
              campaignActorID == actorID,
              loadedWorkspaceID == requestWorkspaceID,
              campaignMembershipActive,
              canManageCampaigns,
              !loading,
              !failed,
              !refreshFailed,
              let refreshed = campaigns.first(where: { $0.campaign_id == campaignID }),
              refreshed.campaign_state == .published || refreshed.campaign_state == .paused else {
            return
        }
        await Task.yield()
        selected = refreshed
    }

    private func mayApplyCampaignCloseCompletion(
        operationID: UUID,
        actorID: UUID,
        workspaceID requestWorkspaceID: UUID,
        campaignID: UUID
    ) -> Bool {
        CampaignClosureRecoveryPolicy.mayApplyCompletion(
            requestOperationID: operationID,
            currentOperationID: activeCampaignCloseOperationID,
            requestActorID: actorID,
            currentActorID: campaignActorID,
            requestWorkspaceID: requestWorkspaceID,
            currentWorkspaceID: workspaceID,
            requestCampaignID: campaignID,
            currentCampaignID: closingCampaignID
        )
    }

    private func campaignClosureMessage(for error: Error) -> String {
        if let closureError = error as? CampaignClosureError {
            return closureError.localizedDescription
        }
        let diagnostic = "\(error) \(error.localizedDescription)".lowercased()
        if diagnostic.contains("campaign_pending_applications") {
            return CampaignClosureError.pendingApplications.localizedDescription
        }
        return "The listing wasn’t confirmed closed. Retry the same request to check its status."
    }

    private func tile(_ value: String, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(value)
                .font(.subheadline.weight(.bold).monospacedDigit())
                .foregroundStyle(ink)
                .fixedSize(horizontal: false, vertical: true)
            Text(label)
                .font(.caption2)
                .foregroundStyle(muted)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private func statePanel(_ message: String, isLoading: Bool = false) -> some View {
        HStack(spacing: 12) {
            if isLoading {
                ProgressView().tint(CosignTheme.selectionAccent(isDark: dark))
                    .accessibilityHidden(true)
            }
            Text(message)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(muted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, minHeight: 72, alignment: .leading)
        .padding(.horizontal, 16)
        .background {
            let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
            if dark {
                shape.fill(CosignTheme.selectionSurface(isDark: true))
            } else {
                shape.fill(CosignTheme.contentGlassWash)
            }
        }
        .overlay {
            if !dark {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(CosignTheme.contentGlassBorder, lineWidth: 1)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(message)
    }

    private func supportsDraftEditing(_ summary: BrandCampaignSummary) -> Bool {
        switch summary.campaign_state {
        case .draft, .published, .paused: true
        case .pendingChecks, .filledOrClosed, .archived, .removed: false
        }
    }

    private func canEditCampaign(_ summary: BrandCampaignSummary) -> Bool {
        (summary.edit_campaigns_visible ?? canManageCampaigns) && supportsDraftEditing(summary)
    }

    private func campaignEditUnavailableCopy(_ summary: BrandCampaignSummary) -> String {
        guard supportsDraftEditing(summary) else {
            return "Campaign editing is unavailable in this status."
        }
        if summary.edit_campaigns_visible == false {
            return "Campaign editing isn’t assigned to your role."
        }
        return "Only workspace owners can edit campaigns."
    }

    private func mayReviewApplications(_ summary: BrandCampaignSummary) -> Bool {
        summary.review_applications_visible ?? canManageCampaigns
    }

    private func mayViewCampaign(_ summary: BrandCampaignSummary) -> Bool {
        summary.view_campaigns_visible ?? canManageCampaigns
    }

    private func visibleApplicantCount(_ summary: BrandCampaignSummary) -> Int {
        mayReviewApplications(summary) ? summary.applicant_count : 0
    }

    private func visiblePendingReviewCount(_ summary: BrandCampaignSummary) -> Int {
        mayReviewApplications(summary) ? summary.allPendingReviewCount : 0
    }

    private func reviewApplicationsUnavailableCopy(_ summary: BrandCampaignSummary) -> String {
        summary.review_applications_visible == false
            ? "Application review isn’t assigned to your role."
            : "Application review access couldn’t be confirmed for this campaign."
    }

    private func kindLabel(_ kind: CosignCampaignType) -> String {
        switch kind {
        case .tiktokShop: "TikTok Shop"
        case .ugc: "UGC"
        case .metaAds: "Meta Ads"
        }
    }

    private func accent(_ kind: CosignCampaignType) -> Color {
        switch kind {
        case .tiktokShop: CosignTheme.purple
        case .ugc: Color(red: 0.61, green: 0.28, blue: 0.49)
        case .metaAds: Color(red: 0.21, green: 0.42, blue: 0.53)
        }
    }

    private func stateLabel(_ state: BrandCampaignState) -> String {
        switch state {
        case .draft: "Draft"
        case .pendingChecks: "Pending checks"
        case .published: "Published"
        case .paused: "Paused"
        case .filledOrClosed: "Filled or closed"
        case .archived: "Archived"
        case .removed: "Removed"
        }
    }

    private func stateTint(_ state: BrandCampaignState) -> Color {
        switch state {
        case .published: dark ? CosignTheme.darkSuccessInk : CosignTheme.successInk
        case .paused, .pendingChecks: dark ? CosignTheme.darkWarningInk : CosignTheme.warningInk
        case .draft: CosignTheme.selectionAccent(isDark: dark)
        case .filledOrClosed, .archived, .removed: muted
        }
    }

    private func nonempty(_ value: String?) -> String? {
        guard let value = value?.trimmingCharacters(in: .whitespacesAndNewlines),
              !value.isEmpty else { return nil }
        return value
    }

    private func draftNote(_ summary: BrandCampaignSummary) -> String {
        if let draftTitle = nonempty(summary.latest_draft_title),
           draftTitle != summary.title {
            if summary.campaign_state == .published {
                return "Published version is live. Draft saved: \(draftTitle)."
            }
            return "Draft saved: \(draftTitle)."
        }
        return summary.campaign_state == .published
            ? "Published version is live. Draft changes are saved."
            : "Draft changes are saved."
    }

    private func compensation(_ summary: BrandCampaignSummary) -> String {
        guard summary.budget_visible == true else {
            return "Budget details aren’t available for your role"
        }
        var parts: [String] = []
        if let minor = summary.flat_pay_minor, minor >= 0,
           let currency = summary.currency_code, currency.count == 3 {
            let formatter = NumberFormatter()
            formatter.numberStyle = .currency
            formatter.currencyCode = currency
            let divisor = pow(10.0, Double(formatter.maximumFractionDigits))
            if let amount = formatter.string(from: NSNumber(value: Double(minor) / divisor)) {
                parts.append("\(amount) flat")
            }
        }
        for value in [summary.commission_terms, summary.product_terms,
                      summary.reimbursement_terms] {
            if let value = nonempty(value) { parts.append(value) }
        }
        return parts.isEmpty ? "Compensation not set" : parts.joined(separator: " · ")
    }

    private var navigationBar: some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                LazyVGrid(columns: accessibilityNavigationColumns, spacing: 6) {
                    navigationItems(accessibilityGrid: true)
                }
                .accessibilityElement(children: .contain)
                .accessibilityLabel("Brand destinations")
            } else {
                HStack(spacing: 1) { navigationItems(accessibilityGrid: false) }
            }
        }
        .cosignFloatingNavigationSurface(isDark: dark)
    }

    private var accessibilityNavigationColumns: [GridItem] {
        Array(repeating: GridItem(.flexible(minimum: 0), spacing: 6), count: 3)
    }

    @ViewBuilder private func navigationItems(accessibilityGrid: Bool) -> some View {
        if let onOpenDesk {
            Button(action: onOpenDesk) {
                navItem("Desk", glyph: "desk", accessibilityGrid: accessibilityGrid)
            }
            .buttonStyle(.plain)
        } else {
            navItem("Desk", glyph: "desk", disabled: true, accessibilityGrid: accessibilityGrid)
        }
        navItem("Campaigns", glyph: "campaigns", selected: true, accessibilityGrid: accessibilityGrid)
        if let onOpenCreators {
            Button(action: onOpenCreators) {
                navItem("Creators", glyph: "creators", accessibilityGrid: accessibilityGrid)
            }
            .buttonStyle(.plain)
        } else if creatorDiscoveryReady {
            NavigationLink {
                BrandCreatorDiscoveryView(workspaceID: workspaceID, brandName: brandName)
            } label: {
                navItem("Creators", glyph: "creators", accessibilityGrid: accessibilityGrid)
            }
            .buttonStyle(.plain)
        } else {
            navItem("Creators", glyph: "creators", disabled: true, accessibilityGrid: accessibilityGrid)
        }
        if let onOpenContracts {
            Button(action: onOpenContracts) {
                navItem("Contracts", glyph: "contracts", accessibilityGrid: accessibilityGrid)
            }
            .buttonStyle(.plain)
        } else if contractsReady {
            NavigationLink {
                BrandContractsView(workspaceID: workspaceID, brandName: brandName)
            } label: {
                navItem("Contracts", glyph: "contracts", accessibilityGrid: accessibilityGrid)
            }
            .buttonStyle(.plain)
        } else {
            navItem("Contracts", glyph: "contracts", disabled: true, accessibilityGrid: accessibilityGrid)
        }
        if let onOpenInbox {
            Button(action: onOpenInbox) {
                navItem("Inbox", glyph: "inbox", accessibilityGrid: accessibilityGrid)
            }
            .buttonStyle(.plain)
        } else if inboxReady {
            NavigationLink {
                BrandPrivateInboxView(workspaceID: workspaceID, brandName: brandName)
            } label: {
                navItem("Inbox", glyph: "inbox", accessibilityGrid: accessibilityGrid)
            }
            .buttonStyle(.plain)
        } else {
            navItem("Inbox", glyph: "inbox", disabled: true, accessibilityGrid: accessibilityGrid)
        }
    }

    private func navItem(_ title: String, glyph: String, selected: Bool = false,
                         disabled: Bool = false,
                         accessibilityGrid: Bool = false) -> some View {
        CosignWorkspaceNavigationTab(title: title, glyph: glyph, selected: selected,
                                     disabled: disabled, isDark: dark, accessibilityGrid: accessibilityGrid)
    }

    @MainActor private func refresh() async {
        generation += 1
        let request = generation
        let requestWorkspaceID = workspaceID
        if loadedWorkspaceID != requestWorkspaceID {
            campaigns = []
            cursor = nil
            loadedWorkspaceID = nil
            refreshFailed = false
            confirmingCampaignClose = false
            closingCampaignID = nil
            activeCampaignCloseOperationID = nil
            campaignCloseError = nil
            campaignSearch = ""
            statusFilter = .all
            pastCampaignsExpanded = false
            selected = nil
            editingCampaignID = nil
            reviewingCampaignID = nil
            reviewingAllApplicantVersions = false
            campaignCloseError = nil
            confirmingCampaignClose = false
            createdCampaignID = nil
            pendingCreate = nil
            creating = false
            activeCreateOperationID = nil
            createError = nil
            campaignCreateRecoveryFailed = false
        }
        loading = campaigns.isEmpty
        failed = false
        refreshFailed = false
        loadingMore = false
        moreFailed = false
        await refreshOwnerAccess(request: request, workspaceID: requestWorkspaceID)
        guard !Task.isCancelled, BrandCampaignRouteContextPolicy.acceptsRouteResponse(
            requestGeneration: request, currentGeneration: generation,
            requestWorkspaceID: requestWorkspaceID, currentWorkspaceID: workspaceID
        ) else { return }
        guard campaignMembershipActive, !campaignAccessCheckFailed else {
            loading = false
            failed = false
            refreshFailed = false
            return
        }
        guard let requestOwnerID = campaignActorID else {
            loading = false
            failed = true
            return
        }
        campaignCreateRecoveryFailed = false
        if canManageCampaigns, let campaignActorID {
            do {
                pendingCreate = try BrandCampaignCreateAttemptStore.load(
                    actorID: campaignActorID, workspaceID: requestWorkspaceID
                )
                if pendingCreate != nil {
                    createError = "A previous creation is unconfirmed. Retry it before starting another."
                } else {
                    createError = nil
                }
            } catch {
                pendingCreate = nil
                campaignCreateRecoveryFailed = true
                createError = "An earlier creation couldn’t be checked."
            }
        } else if !canManageCampaigns {
            pendingCreate = nil
        }
        do {
            let page = try await BrandCampaignSummariesService.list(
                workspaceID: requestWorkspaceID, ownerID: requestOwnerID
            )
            guard !Task.isCancelled, BrandCampaignRouteContextPolicy.acceptsRouteResponse(
                requestGeneration: request, currentGeneration: generation,
                requestWorkspaceID: requestWorkspaceID, currentWorkspaceID: workspaceID
            ) else { return }
            campaigns = page.campaigns
            cursor = page.nextCursor
            loadedWorkspaceID = requestWorkspaceID
            loading = false
            failed = false
            refreshFailed = false
        } catch {
            guard !Task.isCancelled, BrandCampaignRouteContextPolicy.acceptsRouteResponse(
                requestGeneration: request, currentGeneration: generation,
                requestWorkspaceID: requestWorkspaceID, currentWorkspaceID: workspaceID
            ) else { return }
            loading = false
            failed = campaigns.isEmpty
            refreshFailed = !campaigns.isEmpty
        }
    }

    @MainActor private func watchAuthChanges() async {
        guard let client = try? CosignBackend.client else { return }
        campaignAuthOwnerID = client.auth.currentSession?.user.id

        for await (event, session) in client.auth.authStateChanges {
            guard !Task.isCancelled else { return }
            let nextOwnerID = session?.user.id
            if event == .initialSession {
                // The initial event also closes the race between the first
                // identity read and attaching this listener. Normally it
                // repeats the same owner; if an account changed in that gap,
                // clear data loaded for the old owner before reloading.
                let previousOwnerID = campaignAuthOwnerID ?? campaignActorID
                if previousOwnerID != nil && BrandCampaignAuthContextPolicy.shouldReset(
                    previousOwnerID: previousOwnerID,
                    nextOwnerID: nextOwnerID
                ) {
                    campaignAuthOwnerID = nextOwnerID
                    resetForIdentityChange()
                    await refresh()
                } else {
                    campaignAuthOwnerID = nextOwnerID
                }
                continue
            }
            guard BrandCampaignAuthContextPolicy.shouldReset(
                previousOwnerID: campaignAuthOwnerID,
                nextOwnerID: nextOwnerID
            ) else { continue }
            campaignAuthOwnerID = nextOwnerID
            resetForIdentityChange()
            await refresh()
        }
    }

    @MainActor private func resetForIdentityChange() {
        generation += 1
        campaigns = []
        cursor = nil
        loadedWorkspaceID = nil
        selected = nil
        editingCampaignID = nil
        reviewingCampaignID = nil
        reviewingAllApplicantVersions = false
        campaignCloseError = nil
        confirmingCampaignClose = false
        closingCampaignID = nil
        activeCampaignCloseOperationID = nil
        createdCampaignID = nil
        pendingCreate = nil
        creating = false
        activeCreateOperationID = nil
        createError = nil
        canManageCampaigns = false
        checkingCampaignAccess = true
        campaignAccessCheckFailed = false
        campaignCreateRecoveryFailed = false
        campaignActorID = nil
        campaignMembershipActive = false
        loading = true
        failed = false
        refreshFailed = false
        loadingMore = false
        moreFailed = false
        campaignSearch = ""
        statusFilter = .all
        pastCampaignsExpanded = false
    }

    @MainActor private func refreshOwnerAccess(request: Int, workspaceID requestedWorkspaceID: UUID) async {
        checkingCampaignAccess = true
        campaignAccessCheckFailed = false
        canManageCampaigns = false
        campaignMembershipActive = false
        do {
            let authClient = try CosignBackend.client
            let session = try await authClient.auth.session
            let requestClient = try CosignBackend.client(accessToken: session.accessToken)
            let userID = session.user.id
            guard !Task.isCancelled, BrandCampaignRouteContextPolicy.acceptsRouteResponse(
                requestGeneration: request, currentGeneration: generation,
                requestWorkspaceID: requestedWorkspaceID, currentWorkspaceID: workspaceID
            ) else { return }
            let membership: BrandCampaignsMembership? = try await requestClient
                .from("brand_memberships")
                .select("role,revoked_at")
                .eq("workspace_id", value: requestedWorkspaceID.uuidString)
                .eq("user_id", value: userID.uuidString)
                .maybeSingle()
                .execute()
                .value
            let activeOwnerID = try? await authClient.auth.session.user.id
            guard BrandCampaignSummaryOwnerContext.matches(
                expectedOwnerID: userID, activeOwnerID: activeOwnerID
            ) else {
                throw BrandCampaignSummariesError.ownerChanged
            }
            guard !Task.isCancelled, BrandCampaignRouteContextPolicy.acceptsRouteResponse(
                requestGeneration: request, currentGeneration: generation,
                requestWorkspaceID: requestedWorkspaceID, currentWorkspaceID: workspaceID
            ) else { return }
            campaignActorID = userID
            campaignMembershipActive = BrandCampaignMembershipPolicy.mayReadCampaigns(
                membershipExists: membership != nil,
                isRevoked: membership?.revoked_at != nil
            )
            canManageCampaigns = membership?.role == "owner" && membership?.revoked_at == nil
            if !campaignMembershipActive {
                clearCampaignDataForUnavailableWorkspace()
            }
        } catch {
            guard !Task.isCancelled, BrandCampaignRouteContextPolicy.acceptsRouteResponse(
                requestGeneration: request, currentGeneration: generation,
                requestWorkspaceID: requestedWorkspaceID, currentWorkspaceID: workspaceID
            ) else { return }
            campaignActorID = nil
            campaignMembershipActive = false
            clearCampaignDataForUnavailableWorkspace()
            campaignAccessCheckFailed = true
        }
        checkingCampaignAccess = false
    }

    @MainActor private func clearCampaignDataForUnavailableWorkspace() {
        campaigns = []
        cursor = nil
        loadedWorkspaceID = nil
        selected = nil
        editingCampaignID = nil
        reviewingCampaignID = nil
        reviewingAllApplicantVersions = false
        campaignCloseError = nil
        confirmingCampaignClose = false
        closingCampaignID = nil
        activeCampaignCloseOperationID = nil
        createdCampaignID = nil
        pendingCreate = nil
        creating = false
        activeCreateOperationID = nil
        createError = nil
        campaignCreateRecoveryFailed = false
        loading = false
        failed = false
        refreshFailed = false
        loadingMore = false
        moreFailed = false
    }

    @MainActor private func loadMore() async {
        guard let cursor, let requestOwnerID = campaignActorID, !loadingMore else { return }
        let request = generation
        let requestWorkspaceID = workspaceID
        loadingMore = true
        moreFailed = false
        do {
            let page = try await BrandCampaignSummariesService.list(
                workspaceID: requestWorkspaceID, ownerID: requestOwnerID, before: cursor
            )
            guard !Task.isCancelled, BrandCampaignRouteContextPolicy.acceptsRouteResponse(
                requestGeneration: request, currentGeneration: generation,
                requestWorkspaceID: requestWorkspaceID, currentWorkspaceID: workspaceID
            ) else { return }
            let known = Set(campaigns.map(\.campaign_id))
            campaigns.append(contentsOf: page.campaigns.filter {
                !known.contains($0.campaign_id)
            })
            self.cursor = page.nextCursor
            loadingMore = false
        } catch {
            guard !Task.isCancelled, BrandCampaignRouteContextPolicy.acceptsRouteResponse(
                requestGeneration: request, currentGeneration: generation,
                requestWorkspaceID: requestWorkspaceID, currentWorkspaceID: workspaceID
            ) else { return }
            loadingMore = false
            moreFailed = true
        }
    }

    @MainActor private func beginCreate(
        _ kind: CosignCampaignType,
        visibility: CosignCampaignVisibility = .public
    ) async {
        guard canManageCampaigns, !creating, pendingCreate == nil,
              !campaignCreateRecoveryFailed, let campaignActorID else { return }
        let attempt = BrandCampaignCreateAttempt(
            actorID: campaignActorID, workspaceID: workspaceID, kind: kind,
            visibility: visibility, requestID: UUID()
        )
        do {
            try BrandCampaignCreateAttemptStore.save(attempt)
            pendingCreate = attempt
        } catch {
            createError = "Couldn’t save recovery details. Try creating the draft again."
            return
        }
        await sendCreate()
    }

    @MainActor private func sendCreate() async {
        guard let attempt = pendingCreate, !creating,
              canManageCampaigns, campaignActorID == attempt.actorID,
              workspaceID == attempt.workspaceID else { return }
        let operationID = UUID()
        activeCreateOperationID = operationID
        creating = true
        createError = nil
        defer {
            if activeCreateOperationID == operationID {
                activeCreateOperationID = nil
                creating = false
            }
        }
        do {
            let currentOwnerID = try? CosignBackend.client.auth.currentSession?.user.id
            guard BrandCampaignRouteContextPolicy.acceptsCreateResponse(
                requestWorkspaceID: attempt.workspaceID, currentWorkspaceID: workspaceID,
                requestActorID: attempt.actorID, currentActorID: campaignActorID,
                requestID: attempt.requestID, pendingRequestID: pendingCreate?.requestID,
                operationID: operationID, activeOperationID: activeCreateOperationID
            ) else { return }
            guard currentOwnerID == attempt.actorID else {
                createError = "Sign in with the Brand account that started this draft before retrying."
                return
            }
            let id = try await CampaignDraftService.create(
                workspaceID: attempt.workspaceID, kind: attempt.kind,
                visibility: attempt.visibility, requestID: attempt.requestID,
                expectedActorID: attempt.actorID
            )
            // The account may have changed while the idempotent create request
            // was in flight. Keep its recovery key and avoid routing the new
            // session into a draft created for the previous Brand account.
            let confirmedOwnerID = try? CosignBackend.client.auth.currentSession?.user.id
            guard BrandCampaignRouteContextPolicy.acceptsCreateResponse(
                requestWorkspaceID: attempt.workspaceID, currentWorkspaceID: workspaceID,
                requestActorID: attempt.actorID, currentActorID: campaignActorID,
                requestID: attempt.requestID, pendingRequestID: pendingCreate?.requestID,
                operationID: operationID, activeOperationID: activeCreateOperationID
            ) else { return }
            guard confirmedOwnerID == attempt.actorID else {
                createError = "Sign in with the Brand account that started this draft before continuing."
                return
            }
            var cleared = false
            do {
                try BrandCampaignCreateAttemptStore.clear(attempt)
                cleared = true
            } catch {
                // Keep the original ID in secure storage so the outcome is recoverable.
            }
            guard BrandCampaignRouteContextPolicy.acceptsCreateResponse(
                requestWorkspaceID: attempt.workspaceID, currentWorkspaceID: workspaceID,
                requestActorID: attempt.actorID, currentActorID: campaignActorID,
                requestID: attempt.requestID, pendingRequestID: pendingCreate?.requestID,
                operationID: operationID, activeOperationID: activeCreateOperationID
            ) else { return }
            if cleared {
                creating = false
                pendingCreate = nil
            } else {
                createError = "Draft created, but this device couldn’t finish confirming it. Retry the original creation."
            }
            createdCampaignID = id
            Task { await refresh() }
        } catch CampaignDraftServiceError.ownerChanged {
            if BrandCampaignRouteContextPolicy.acceptsCreateResponse(
                requestWorkspaceID: attempt.workspaceID, currentWorkspaceID: workspaceID,
                requestActorID: attempt.actorID, currentActorID: campaignActorID,
                requestID: attempt.requestID, pendingRequestID: pendingCreate?.requestID,
                operationID: operationID, activeOperationID: activeCreateOperationID
            ) {
                createError = CampaignDraftServiceError.ownerChanged.localizedDescription
            }
        } catch let error as PostgrestError {
            let rpcUnavailable = ["PGRST202", "42883"].contains(error.code)
            if rpcUnavailable || ["22023", "23505", "42501", "28000"].contains(error.code) {
                do {
                    try BrandCampaignCreateAttemptStore.clear(attempt)
                    guard BrandCampaignRouteContextPolicy.acceptsCreateResponse(
                        requestWorkspaceID: attempt.workspaceID, currentWorkspaceID: workspaceID,
                        requestActorID: attempt.actorID, currentActorID: campaignActorID,
                        requestID: attempt.requestID, pendingRequestID: pendingCreate?.requestID,
                        operationID: operationID, activeOperationID: activeCreateOperationID
                    ) else { return }
                    creating = false
                    pendingCreate = nil
                    createError = rpcUnavailable
                        ? "Campaign creation isn’t available yet. Try again after the server update."
                        : "Couldn’t create draft. Check access and try again."
                } catch {
                    if BrandCampaignRouteContextPolicy.acceptsCreateResponse(
                        requestWorkspaceID: attempt.workspaceID, currentWorkspaceID: workspaceID,
                        requestActorID: attempt.actorID, currentActorID: campaignActorID,
                        requestID: attempt.requestID, pendingRequestID: pendingCreate?.requestID,
                        operationID: operationID, activeOperationID: activeCreateOperationID
                    ) {
                        createError = rpcUnavailable
                            ? "Campaign creation isn’t available yet, and the saved retry couldn’t be cleared. Reload before trying again."
                            : "Draft creation was rejected, but this device couldn’t clear the retry. Reload before creating another."
                    }
                }
            } else {
                if BrandCampaignRouteContextPolicy.acceptsCreateResponse(
                    requestWorkspaceID: attempt.workspaceID, currentWorkspaceID: workspaceID,
                    requestActorID: attempt.actorID, currentActorID: campaignActorID,
                    requestID: attempt.requestID, pendingRequestID: pendingCreate?.requestID,
                    operationID: operationID, activeOperationID: activeCreateOperationID
                ) {
                    createError = "Creation may have succeeded. Retry this request before creating another."
                }
            }
        } catch {
            if BrandCampaignRouteContextPolicy.acceptsCreateResponse(
                requestWorkspaceID: attempt.workspaceID, currentWorkspaceID: workspaceID,
                requestActorID: attempt.actorID, currentActorID: campaignActorID,
                requestID: attempt.requestID, pendingRequestID: pendingCreate?.requestID,
                operationID: operationID, activeOperationID: activeCreateOperationID
            ) {
                createError = "Creation may have succeeded. Retry this request before creating another."
            }
        }
    }
}
