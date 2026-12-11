import SwiftUI
import Supabase

enum BrandPrivateInboxRealtimeRefreshPolicy {
    static let invalidationDebounceNanoseconds: UInt64 = 300_000_000
    // Retry an initial inbox-channel failure on the same cadence as the
    // authorized history fallback, so incoming messages do not sit stale.
    static let reconnectIntervalNanoseconds: UInt64 = 15_000_000_000
    static let reconnectGraceNanoseconds: UInt64 = 5_000_000_000
    static let fallbackRefreshIntervalNanoseconds: UInt64 = 15_000_000_000

    static func shouldListen(isSceneActive: Bool, isCancelled: Bool) -> Bool {
        isSceneActive && !isCancelled
    }

    static func shouldReplaceUnsubscribedChannel(
        hasSubscribed: Bool,
        isStillUnsubscribed: Bool,
        isSceneActive: Bool,
        isCancelled: Bool
    ) -> Bool {
        hasSubscribed && isStillUnsubscribed &&
            shouldListen(isSceneActive: isSceneActive, isCancelled: isCancelled)
    }

    static func canRefresh(
        isSceneActive: Bool,
        isCancelled: Bool,
        isRefreshing: Bool,
        isLoading: Bool,
        isLoadingRooms: Bool,
        isLoadingMore: Bool,
        isLoadingMoreRooms: Bool
    ) -> Bool {
        shouldListen(isSceneActive: isSceneActive, isCancelled: isCancelled) &&
            !isRefreshing && !isLoading && !isLoadingRooms &&
            !isLoadingMore && !isLoadingMoreRooms
    }

    static func acceptsResponse(
        expectedOwnerID: UUID,
        currentOwnerID: UUID?,
        expectedWorkspaceID: UUID,
        loadedWorkspaceID: UUID?,
        requestGeneration: Int,
        currentGeneration: Int,
        isCancelled: Bool
    ) -> Bool {
        !isCancelled && currentOwnerID == expectedOwnerID &&
            loadedWorkspaceID == expectedWorkspaceID &&
            requestGeneration == currentGeneration
    }
}

// REF-045: campaign rooms and private accepted-deal conversations.
private enum BrandInboxCategoryFilter: String, CaseIterable, Identifiable {
    case all
    case tiktokShop
    case ugc
    case metaAds

    var id: String { rawValue }

    var title: String {
        switch self {
        case .all: "All types"
        case .tiktokShop: "TikTok Shop"
        case .ugc: "UGC"
        case .metaAds: "Meta Ads"
        }
    }

    func includes(_ kind: CosignCampaignType) -> Bool {
        switch self {
        case .all: true
        case .tiktokShop: kind == .tiktokShop
        case .ugc: kind == .ugc
        case .metaAds: kind == .metaAds
        }
    }
}

struct BrandPrivateInboxView: View {
    let workspaceID: UUID
    let brandName: String
    let onOpenDesk: (() -> Void)?
    let onOpenCampaigns: (() -> Void)?
    let onOpenCreators: (() -> Void)?
    let onOpenContracts: (() -> Void)?
    let onOpenNotifications: (() -> Void)?

    init(
        workspaceID: UUID,
        brandName: String,
        onOpenDesk: (() -> Void)? = nil,
        onOpenCampaigns: (() -> Void)? = nil,
        onOpenCreators: (() -> Void)? = nil,
        onOpenContracts: (() -> Void)? = nil,
        onOpenNotifications: (() -> Void)? = nil
    ) {
        self.workspaceID = workspaceID
        self.brandName = brandName
        self.onOpenDesk = onOpenDesk
        self.onOpenCampaigns = onOpenCampaigns
        self.onOpenCreators = onOpenCreators
        self.onOpenContracts = onOpenContracts
        self.onOpenNotifications = onOpenNotifications
    }

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.cosignWorkspaceHeaderIsPresented) private var workspaceHeaderIsPresented
    @Environment(\.scenePhase) private var scenePhase
    @State private var rows: [BrandPrivateInboxRow] = []
    @State private var rooms: [BrandCampaignSummary] = []
    @State private var campaignWorkspaceOwner = false
    @State private var roomsLoading = false
    @State private var roomsFailed = false
    @State private var roomCursor: BrandCampaignCursor?
    @State private var cursor: BrandInboxCursor?
    @State private var loading = true
    @State private var failed = false
    @State private var accessDenied = false
    @State private var permissionResponseUnavailable = false
    @State private var loadingMore = false
    @State private var moreFailed = false
    @State private var loadingMoreRooms = false
    @State private var roomsMoreFailed = false
    @State private var generation = 0
    @State private var loadedWorkspaceID: UUID?
    @State private var refreshing = false
    @State private var searchText = ""
    @State private var categoryFilter: BrandInboxCategoryFilter = .all
    @FocusState private var searchFocused: Bool
    @State private var realtimeConnectionGeneration = 0
    @State private var realtimeOwnerID: UUID?
    @State private var identityResolved = false
    @State private var realtimeRefreshPending = false
    @State private var realtimeDebounceTask: Task<Void, Never>?

    private var realtimeTaskKey: String {
        "\(workspaceID.uuidString)-\(scenePhase == .active ? "active" : "inactive")-\(realtimeConnectionGeneration)"
    }

    private var dark: Bool { colorScheme == .dark }
    private var ink: Color { dark ? CosignTheme.darkInk : CosignTheme.ink }
    private var muted: Color { dark ? CosignTheme.darkMuted : CosignTheme.muted }
    private var surface: Color { dark ? CosignTheme.darkSurface : CosignTheme.softSurface }
    private var normalizedSearch: String {
        String(searchText.trimmingCharacters(in: .whitespacesAndNewlines).prefix(80))
    }
    private var hasInboxFilter: Bool {
        !normalizedSearch.isEmpty || categoryFilter != .all
    }
    private var visibleRows: [BrandPrivateInboxRow] {
        rows.filter { row in
            categoryFilter.includes(row.campaign_type) &&
                BrandPrivateInboxDisplayRules.matches(
                    search: normalizedSearch,
                    fields: [
                        row.creator_display_name,
                        row.creator_handle,
                        row.campaign_title ?? "",
                        row.last_message_preview ?? ""
                    ]
                )
        }
    }
    private var visibleRooms: [BrandCampaignSummary] {
        guard roomReady else { return [] }
        return rooms.filter { room in
            (room.view_campaigns_visible ?? campaignWorkspaceOwner) &&
                categoryFilter.includes(room.campaign_type) &&
                BrandPrivateInboxDisplayRules.matches(
                    search: normalizedSearch,
                    fields: [room.title ?? "", room.latest_draft_title ?? ""]
                )
        }
    }
    private var roomReady: Bool {
        CosignBackend.dealCommunicationEnabled(.brandRoom)
    }
    private var contractsReady: Bool {
        let contracts = Bundle.main.object(forInfoDictionaryKey: "COSIGN_ENABLE_BRAND_CONTRACTS_PREVIEW")
        let campaigns = Bundle.main.object(forInfoDictionaryKey: "COSIGN_ENABLE_BRAND_CAMPAIGNS_PREVIEW")
        let inbox = Bundle.main.object(forInfoDictionaryKey: "COSIGN_ENABLE_BRAND_INBOX_PREVIEW")
        return !CosignBackend.isProduction &&
            (contracts as? String == "YES" || contracts as? Bool == true) &&
            (campaigns as? String == "YES" || campaigns as? Bool == true) &&
            (inbox as? String == "YES" || inbox as? Bool == true)
    }
    private var campaignsReady: Bool {
        CosignBackend.marketplaceEnabled(.brandCampaigns)
    }
    private var creatorsReady: Bool {
        CosignBackend.marketplaceEnabled(.brandCreators)
    }
    private var notificationsReady: Bool {
        guard CosignBackend.inAppNotificationsEnabled else { return false }
        if CosignBackend.isProduction { return CosignBackend.dealCommunicationEnabled(.brandInbox) }
        let applicants = Bundle.main.object(
            forInfoDictionaryKey: "COSIGN_ENABLE_BRAND_APPLICANT_DEEPLINK_PREVIEW"
        )
        return CosignBackend.dealCommunicationEnabled(.brandInbox) &&
            (applicants as? String == "YES" || applicants as? Bool == true) &&
            roomReady
    }

    var body: some View {
        if CosignBackend.isProduction && !CosignBackend.dealCommunicationEnabled(.brandInbox) {
            ContentUnavailableView("Inbox unavailable", systemImage: "tray")
        } else {
            inboxContent
        }
    }

    private var inboxContent: some View {
        ZStack {
            CosignWorkspaceBackground(isDark: dark)
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    if !workspaceHeaderIsPresented {
                        workspaceHeader
                        inboxIntro.padding(.top, 14)
                        }
                    content.padding(.top, 22)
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
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if !workspaceHeaderIsPresented {
                navigationBar
            }
        }
        .toolbar(.hidden, for: .navigationBar)
        .onAppear {
            guard let analyticsOwnerID = ProductAnalyticsService.currentAuthenticatedActorID else { return }
            Task { await ProductAnalyticsService.recordPageView(.brandInbox, expectedActorID: analyticsOwnerID) }
        }
        .task(id: workspaceID) { await refresh() }
        .task(id: realtimeTaskKey) { await refreshWhileActive() }
        .task { await watchAuthChanges() }
        .onChange(of: workspaceID) { _, _ in resetForWorkspaceChangeIfNeeded() }
    }

    private var workspaceHeader: some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 5) {
                    HStack {
                        CosignWordmarkArtwork(isDark: dark, width: 126)
                        Spacer(minLength: 8)
                        if notificationsReady {
                            InAppNotificationBellLink(role: .brand, onOpen: onOpenNotifications)
                                .foregroundStyle(ink)
                        }
                    }
                    Text(brandName)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(muted)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityLabel("Brand workspace: \(brandName)")
                }
            } else {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 10) {
                        CosignWordmarkArtwork(isDark: dark, width: 126)
                        Spacer(minLength: 8)
                        if notificationsReady {
                            InAppNotificationBellLink(role: .brand, onOpen: onOpenNotifications)
                                .foregroundStyle(ink)
                        }
                        Text(brandName)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(muted)
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                            .accessibilityLabel("Brand workspace: \(brandName)")
                    }
                    VStack(alignment: .leading, spacing: 5) {
                        HStack(spacing: 10) {
                            CosignWordmarkArtwork(isDark: dark, width: 126)
                            Spacer(minLength: 8)
                            if notificationsReady {
                                InAppNotificationBellLink(role: .brand, onOpen: onOpenNotifications)
                                    .foregroundStyle(ink)
                            }
                        }
                        Text(brandName)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(muted)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityLabel("Brand workspace: \(brandName)")
                    }
                }
                .frame(minHeight: 44)
            }
        }
    }

    private var inboxIntro: some View {
        CosignWorkspacePageHeading(
            title: "Inbox",
            detail: roomReady
                ? "Private chats and shared campaign rooms."
                : "Private chats with creators on your campaigns.",
            isDark: dark
        )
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
        navigationItem("Campaigns", glyph: "campaigns",
                       ready: flag("COSIGN_ENABLE_BRAND_CAMPAIGNS_PREVIEW"),
                       action: onOpenCampaigns, accessibilityGrid: accessibilityGrid) {
            BrandCampaignsView(workspaceID: workspaceID, brandName: brandName)
        }
        navigationItem("Creators", glyph: "creators",
                       ready: creatorsReady,
                       action: onOpenCreators, accessibilityGrid: accessibilityGrid) {
            BrandCreatorDiscoveryView(workspaceID: workspaceID, brandName: brandName)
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
        navItem("Inbox", glyph: "inbox", selected: true, accessibilityGrid: accessibilityGrid)
    }

    @ViewBuilder private func navigationItem<Destination: View>(
        _ title: String, glyph: String, ready: Bool, action: (() -> Void)?, accessibilityGrid: Bool,
        @ViewBuilder destination: () -> Destination
    ) -> some View {
        if let action {
            Button(action: action) { navItem(title, glyph: glyph, accessibilityGrid: accessibilityGrid) }.buttonStyle(.plain)
        } else if ready {
            NavigationLink(destination: destination()) {
                navItem(title, glyph: glyph, accessibilityGrid: accessibilityGrid)
            }.buttonStyle(.plain)
        } else {
            navItem(title, glyph: glyph, disabled: true, accessibilityGrid: accessibilityGrid)
        }
    }

    private func navItem(_ title: String, glyph: String,
                         selected: Bool = false, disabled: Bool = false,
                         accessibilityGrid: Bool = false) -> some View {
        CosignWorkspaceNavigationTab(title: title, glyph: glyph, selected: selected,
                                     disabled: disabled, isDark: dark, accessibilityGrid: accessibilityGrid)
    }

    private func flag(_ key: String) -> Bool {
        let value = Bundle.main.object(forInfoDictionaryKey: key)
        return value as? String == "YES" || value as? Bool == true
    }

    @ViewBuilder private var content: some View {
        if loading {
            statePanel("Loading conversations…")
        } else if failed && rows.isEmpty && rooms.isEmpty {
            VStack(spacing: 13) {
                statePanel(accessDenied
                           ? "Inbox access is no longer available."
                           : permissionResponseUnavailable
                           ? "Inbox permissions need an update."
                           : "Inbox couldn’t load.")
                if accessDenied {
                    if let onOpenDesk {
                        Button("Open brand desk", action: onOpenDesk)
                            .buttonStyle(.borderedProminent)
                            .tint(CosignTheme.purple)
                            .frame(minHeight: 44)
                            .accessibilityHint("Return to the brand workspace.")
                    }
                } else {
                    Button(permissionResponseUnavailable
                           ? "Refresh after permissions update" : "Retry inbox") {
                        Task { await refresh() }
                    }
                        .disabled(loading)
                        .buttonStyle(.borderedProminent)
                        .tint(CosignTheme.purple)
                        .frame(minHeight: 44)
                        .accessibilityLabel("Retry loading the inbox")
                        .accessibilityHint("Checks access and reloads conversations.")
                        .accessibilityIdentifier("brand.inbox.initial-retry")
                }
            }
        } else {
            VStack(alignment: .leading, spacing: 20) {
                if failed {
                    conversationsRefreshFailurePanel
                }
                if !rows.isEmpty || !visibleRooms.isEmpty || hasInboxFilter {
                    inboxSearchControls
                }
                if rows.isEmpty && visibleRooms.isEmpty && !hasInboxFilter {
                    if roomsLoading {
                        statePanel("Loading campaign rooms…")
                    } else {
                        emptyInboxPanel
                    }
                } else if visibleRows.isEmpty && visibleRooms.isEmpty {
                    if roomsLoading {
                        statePanel("Loading campaign rooms…")
                    } else {
                        noMatchingInboxItemsPanel
                    }
                }
                if roomsFailed {
                    roomsFailurePanel
                }
                if !visibleRows.isEmpty || !visibleRooms.isEmpty {
                    categorySection(.tiktokShop, "TikTok Shop")
                    categorySection(.ugc, "UGC")
                    categorySection(.metaAds, "Meta Ads")
                }
                if cursor != nil {
                    if moreFailed {
                        Text("More conversations couldn’t load.")
                            .font(.caption)
                            .foregroundStyle(muted)
                    }
                    Button(loadingMore ? "Loading…" : moreFailed
                           ? "Retry conversations" : hasInboxFilter
                           ? "Search more conversations" : "Load more conversations") {
                        Task { await loadMore() }
                    }
                    .disabled(loadingMore)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(CosignTheme.purple)
                    .frame(maxWidth: .infinity, minHeight: 48)
                    .background(paginationSurface)
                    .accessibilityLabel(loadingMore ? "Loading more private conversations" : moreFailed
                        ? "Retry loading more private conversations"
                        : hasInboxFilter ? "Search older conversations" : "Load more private conversations")
                    .accessibilityHint(moreFailed
                        ? "Retries loading more private conversations"
                        : hasInboxFilter
                        ? "Loads older conversations to include in these results"
                        : "Loads the next page of private conversations")
                    .accessibilityAddTraits(.updatesFrequently)
                    .accessibilityIdentifier("brand.inbox.load-more-conversations")
                }
                if roomReady && roomCursor != nil &&
                    (campaignWorkspaceOwner || rooms.contains(where: { $0.view_campaigns_visible == true })) {
                    if roomsMoreFailed {
                        Text("More campaign rooms couldn’t load.")
                            .font(.caption)
                            .foregroundStyle(muted)
                    }
                    Button(loadingMoreRooms ? "Loading…" : roomsMoreFailed
                           ? "Retry campaign rooms" : hasInboxFilter
                           ? "Search more campaign rooms" : "Load more campaign rooms") {
                        Task { await loadMoreRooms() }
                    }
                    .disabled(loadingMoreRooms)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(CosignTheme.purple)
                    .frame(maxWidth: .infinity, minHeight: 48)
                    .background(paginationSurface)
                    .accessibilityLabel(loadingMoreRooms ? "Loading more campaign rooms" : roomsMoreFailed
                        ? "Retry loading more campaign rooms"
                        : hasInboxFilter ? "Search older campaign rooms" : "Load more campaign rooms")
                    .accessibilityHint(roomsMoreFailed
                        ? "Retries loading more campaign rooms"
                        : hasInboxFilter
                        ? "Loads older campaign rooms to include in these results"
                        : "Loads the next page of campaign rooms")
                    .accessibilityAddTraits(.updatesFrequently)
                    .accessibilityIdentifier("brand.inbox.load-more-rooms")
                }
            }
        }
    }

    @ViewBuilder
    private var inboxSearchLayout: some View {
        if dynamicTypeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 8) {
                inboxSearchField
                inboxCategoryFilter
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        } else {
            HStack(spacing: 10) {
                inboxSearchField
                inboxCategoryFilter
            }
        }
    }

    private var inboxSearchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.subheadline.weight(.medium))
                .foregroundStyle(muted)
                .accessibilityHidden(true)
            TextField("Search conversations", text: $searchText)
                .font(.subheadline)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.search)
                .focused($searchFocused)
                .accessibilityLabel("Search conversations and campaigns")
                .accessibilityHint("Searches loaded Creator names, campaign titles, and message previews.")
                .onSubmit { searchFocused = false }
            if !searchText.isEmpty {
                Button {
                    searchText = ""
                    searchFocused = false
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(muted)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear search")
            }
        }
        .padding(.leading, 13)
        .padding(.trailing, 5)
        .frame(minHeight: 48)
        .background(inboxCardSurface(cornerRadius: CosignTheme.controlRadius, tint: CosignTheme.selectionAccent(isDark: dark)))
        .overlay(RoundedRectangle(cornerRadius: CosignTheme.controlRadius, style: .continuous).strokeBorder(
            dark ? CosignTheme.darkSoftBorder : CosignTheme.softBorder, lineWidth: 1
        ))
    }

    private var inboxCategoryFilter: some View {
        Menu {
            Picker("Campaign type", selection: $categoryFilter) {
                ForEach(BrandInboxCategoryFilter.allCases) { option in
                    Text(option.title).tag(option)
                }
            }
        } label: {
            Label(categoryFilter.title, systemImage: "line.3.horizontal.decrease")
                .font(.caption.weight(.semibold))
                .foregroundStyle(ink)
                .padding(.horizontal, 11)
                .frame(minHeight: 48)
                .background(inboxCardSurface(cornerRadius: 15, tint: CosignTheme.selectionAccent(isDark: dark)))
                .overlay(RoundedRectangle(cornerRadius: 15, style: .continuous).strokeBorder(
                    dark ? CosignTheme.darkSoftBorder : CosignTheme.softBorder, lineWidth: 1
                ))
        }
        .accessibilityLabel("Filter by campaign type")
        .accessibilityValue(categoryFilter.title)
        .accessibilityHint("Choose which campaign conversations and rooms to show")
    }

    private var inboxSearchControls: some View {
        VStack(alignment: .leading, spacing: 9) {
            inboxSearchLayout
            if hasInboxFilter {
                Text("Search covers loaded conversations and campaign rooms. Load each section for older results.")
                    .font(.caption)
                    .foregroundStyle(muted)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityElement(children: .combine)
            }
        }
    }

    private var noMatchingInboxItemsPanel: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text("No matches in loaded results")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(ink)
                .accessibilityAddTraits(.isHeader)
            Text(cursor != nil || (roomReady && roomCursor != nil)
                 ? "Try another search or campaign type, or load older results."
                 : "Try another search or campaign type.")
                .font(.subheadline)
                .foregroundStyle(muted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(CosignTheme.cardPadding)
        .background(inboxContentSurface(cornerRadius: CosignTheme.cardRadius, tint: CosignTheme.selectionAccent(isDark: dark)))
        .overlay(RoundedRectangle(cornerRadius: CosignTheme.cardRadius, style: .continuous).strokeBorder(
            dark ? CosignTheme.darkSoftBorder : CosignTheme.softBorder, lineWidth: 1
        ))
        .accessibilityElement(children: .combine)
    }

    private var emptyInboxPanel: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 5) {
                Text(roomReady ? "No conversations yet" : "No private conversations")
                    .font(.headline.weight(.semibold))
                    .foregroundStyle(ink)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                Text(roomReady
                     ? "Accepted work and campaign rooms appear here."
                     : "Accepted applications and approved invitations appear here.")
                    .font(.subheadline)
                    .foregroundStyle(muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if creatorsReady {
                primaryAction(
                    "Browse creators",
                    action: onOpenCreators
                ) {
                    BrandCreatorDiscoveryView(workspaceID: workspaceID, brandName: brandName)
                }
            } else if campaignsReady {
                primaryAction(
                    "View campaigns",
                    action: onOpenCampaigns
                ) {
                    BrandCampaignsView(workspaceID: workspaceID, brandName: brandName)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(CosignTheme.cardPadding)
        .background(inboxContentSurface(cornerRadius: CosignTheme.cardRadius, tint: CosignTheme.selectionAccent(isDark: dark)))
        .overlay(RoundedRectangle(cornerRadius: CosignTheme.cardRadius, style: .continuous).strokeBorder(
            dark ? CosignTheme.darkSoftBorder : CosignTheme.softBorder, lineWidth: 1
        ))
        .accessibilityElement(children: .contain)
    }

    private var conversationsRefreshFailurePanel: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) {
                refreshFailureMessage
                Spacer(minLength: 4)
                retryConversationsButton
            }
            VStack(alignment: .leading, spacing: 8) {
                refreshFailureMessage
                retryConversationsButton
            }
        }
        .padding(CosignTheme.cardPadding)
        .background(inboxContentSurface(cornerRadius: CosignTheme.cardRadius, tint: CosignTheme.selectionAccent(isDark: dark)))
        .overlay(RoundedRectangle(cornerRadius: CosignTheme.cardRadius, style: .continuous).strokeBorder(
            dark ? CosignTheme.darkSoftBorder : CosignTheme.softBorder, lineWidth: 1
        ))
        .accessibilityElement(children: .contain)
    }

    private var refreshFailureMessage: some View {
        Text(permissionResponseUnavailable
             ? "Inbox permissions need an update before conversations can be shown."
             : "Conversations couldn’t refresh.")
            .font(.subheadline.weight(.medium))
            .foregroundStyle(ink)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityAddTraits(.isHeader)
    }

    private var retryConversationsButton: some View {
        Button("Retry") { Task { await refresh() } }
            .buttonStyle(.bordered)
            .tint(CosignTheme.selectionAccent(isDark: dark))
            .frame(minHeight: 44)
            .disabled(refreshing)
        .accessibilityLabel("Retry inbox refresh")
        .accessibilityHint("Reloads private conversations and campaign rooms")
        .accessibilityIdentifier("brand.inbox.refresh-retry")
    }

    private var roomsFailurePanel: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) {
                roomFailureMessage
                Spacer(minLength: 4)
                retryRoomsButton
            }
            VStack(alignment: .leading, spacing: 8) {
                roomFailureMessage
                retryRoomsButton
            }
        }
        .padding(CosignTheme.cardPadding)
        .background(inboxContentSurface(cornerRadius: CosignTheme.cardRadius, tint: CosignTheme.selectionAccent(isDark: dark)))
        .overlay(RoundedRectangle(cornerRadius: CosignTheme.cardRadius, style: .continuous).strokeBorder(
            dark ? CosignTheme.darkSoftBorder : CosignTheme.softBorder, lineWidth: 1
        ))
        .accessibilityElement(children: .contain)
    }

    private var roomFailureMessage: some View {
        Text(rooms.isEmpty ? "Campaign rooms couldn’t load." : "Campaign rooms couldn’t refresh.")
            .font(.subheadline.weight(.medium))
            .foregroundStyle(ink)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityAddTraits(.isHeader)
    }

    private var retryRoomsButton: some View {
        Button(roomsLoading ? "Loading…" : "Retry campaign rooms") {
            Task {
                guard let ownerID = await verifyCurrentOwner() else { return }
                await refreshRooms(request: generation, ownerID: ownerID)
            }
        }
        .buttonStyle(.bordered)
        .tint(CosignTheme.selectionAccent(isDark: dark))
        .frame(minHeight: 44)
        .disabled(roomsLoading)
        .accessibilityLabel(roomsLoading ? "Loading campaign rooms" : "Retry campaign rooms")
        .accessibilityHint("Reloads campaign rooms")
        .accessibilityIdentifier("brand.inbox.rooms-retry")
    }

    @ViewBuilder private func primaryAction<Destination: View>(
        _ title: String, action: (() -> Void)?,
        @ViewBuilder destination: () -> Destination
    ) -> some View {
        if let action {
            Button(action: action) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity, minHeight: 46)
            }
            .buttonStyle(.borderedProminent).tint(CosignTheme.purple)
        } else {
            NavigationLink(destination: destination()) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity, minHeight: 46)
            }
            .buttonStyle(.borderedProminent).tint(CosignTheme.purple)
        }
    }

    @ViewBuilder private func categorySection(
        _ kind: CosignCampaignType, _ label: String
    ) -> some View {
        let entries = visibleRows.filter { $0.campaign_type == kind }
        let kindRooms = visibleRooms.filter { $0.campaign_type == kind }
        if !entries.isEmpty || !kindRooms.isEmpty {
            let campaignIDs = entries.reduce(into: kindRooms.map(\.campaign_id)) { result, row in
                if !result.contains(row.campaign_id) {
                    result.append(row.campaign_id)
                }
            }
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Circle()
                        .fill(accent(kind))
                        .frame(width: 7, height: 7)
                        .accessibilityHidden(true)
                    Text(label)
                        .font(.headline.weight(.semibold))
                        .foregroundStyle(ink)
                        .accessibilityAddTraits(.isHeader)
                    Rectangle()
                        .fill(accent(kind).opacity(dark ? 0.25 : 0.18))
                        .frame(height: 1)
                        .accessibilityHidden(true)
                }
                VStack(spacing: 0) {
                    ForEach(campaignIDs.indices, id: \.self) { index in
                        let campaignID = campaignIDs[index]
                        let campaignEntries = entries.filter { $0.campaign_id == campaignID }
                        let campaignTitle = kindRooms.first(where: {
                            $0.campaign_id == campaignID
                        })?.title ?? campaignEntries.first(where: {
                            $0.campaign_id == campaignID
                        })?.campaign_title ?? "Campaign"
                        VStack(alignment: .leading, spacing: 0) {
                            HStack(alignment: .top, spacing: 10) {
                                RoundedRectangle(cornerRadius: 3, style: .continuous)
                                    .fill(accent(kind).opacity(dark ? 0.9 : 0.76))
                                    .frame(width: 3, height: 28)
                                    .accessibilityHidden(true)
                                Text(campaignTitle)
                                    .font(.headline.weight(.semibold))
                                    .foregroundStyle(ink)
                                    .fixedSize(horizontal: false, vertical: true)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .padding(.horizontal, 14)
                            .padding(.top, 14)
                            .padding(.bottom, 5)
                            if roomReady {
                                NavigationLink {
                                    CampaignRoomView(
                                        campaignID: campaignID,
                                        workspaceID: workspaceID,
                                        dealID: nil,
                                        initialChannel: .main
                                    )
                                } label: {
                                    HStack(alignment: .center, spacing: 11) {
                                        Image(systemName: "person.2.fill")
                                            .font(.subheadline.weight(.semibold))
                                            .foregroundStyle(accent(kind))
                                            .frame(width: 20, height: 24)
                                            .accessibilityHidden(true)
                                        VStack(alignment: .leading, spacing: 3) {
                                            Text("Shared campaign room")
                                                .font(.subheadline.weight(.semibold))
                                                .foregroundStyle(ink)
                                            Text("Brief, announcements, and group chat")
                                                .font(.caption)
                                                .foregroundStyle(muted)
                                        }
                                        Spacer(minLength: 4)
                                        Image(systemName: "chevron.right")
                                            .font(.caption.weight(.semibold))
                                            .foregroundStyle(muted)
                                            .accessibilityHidden(true)
                                    }
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .frame(minHeight: dynamicTypeSize.isAccessibilitySize ? 58 : 48)
                                    .padding(.leading, 14)
                                    .padding(.trailing, 16)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("Open shared campaign room for \(campaignTitle)")
                                .accessibilityHint("View the shared brief, announcements, and group chat")
                                .accessibilityIdentifier("brand.inbox.room.\(campaignID.uuidString.lowercased())")
                            }
                            if !campaignEntries.isEmpty {
                                if roomReady {
                                    inboxDivider.padding(.horizontal, 14)
                                }
                            }
                            ForEach(campaignEntries) { row in
                                conversationRow(row, kind: kind)
                            }
                        }
                        if index < campaignIDs.count - 1 {
                            inboxDivider.padding(.horizontal, 14)
                        }
                    }
                }
                .background(inboxContentSurface(cornerRadius: 20, tint: accent(kind)))
                .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(
                    dark ? CosignTheme.darkSoftBorder : CosignTheme.softBorder, lineWidth: 1
                ))
            }
        }
    }

    private var inboxDivider: some View {
        Rectangle()
            .fill(dark ? CosignTheme.darkSoftBorder : CosignTheme.softBorder)
            .frame(height: 1)
            .accessibilityHidden(true)
    }

    private func conversationRow(
        _ row: BrandPrivateInboxRow, kind: CosignCampaignType
    ) -> some View {
        NavigationLink {
            DealConversationView(
                dealID: row.deal_id,
                counterpartyName: row.creator_display_name,
                campaignTitle: row.campaign_title ?? "Campaign",
                deliverablesRole: .brand,
                contractWorkspaceID: workspaceID,
                contractBrandName: brandName
            )
        } label: {
            HStack(alignment: .top, spacing: 12) {
                Text(creatorMonogram(row.creator_display_name))
                    .font(.caption.weight(.bold).monospaced())
                    .foregroundStyle(dark ? CosignTheme.darkInk : CosignTheme.ink)
                    .frame(width: dynamicTypeSize.isAccessibilitySize ? 48 : 42,
                           height: dynamicTypeSize.isAccessibilitySize ? 48 : 42)
                    .background {
                        Circle()
                            .fill(accent(kind).opacity(dark ? 0.27 : 0.13))
                    }
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    if dynamicTypeSize.isAccessibilitySize {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(row.creator_display_name)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(ink)
                                .fixedSize(horizontal: false, vertical: true)
                            Text(dateLabel(row))
                                .font(.caption)
                                .foregroundStyle(muted)
                                .accessibilityLabel(activityAccessibilityLabel(row))
                        }
                    } else {
                        ViewThatFits(in: .horizontal) {
                            HStack(alignment: .firstTextBaseline, spacing: 6) {
                                Text(row.creator_display_name)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(ink)
                                    .lineLimit(1)
                                    .fixedSize(horizontal: true, vertical: false)
                                Spacer(minLength: 0)
                                Text(dateLabel(row))
                                    .font(.caption2.weight(.medium).monospacedDigit())
                                    .foregroundStyle(muted)
                                    .lineLimit(1)
                                    .fixedSize(horizontal: true, vertical: false)
                                    .accessibilityLabel(activityAccessibilityLabel(row))
                            }
                            VStack(alignment: .leading, spacing: 2) {
                                Text(row.creator_display_name)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(ink)
                                    .fixedSize(horizontal: false, vertical: true)
                                Text(dateLabel(row))
                                    .font(.caption2.weight(.medium).monospacedDigit())
                                    .foregroundStyle(muted)
                                    .fixedSize(horizontal: false, vertical: true)
                                    .accessibilityLabel(activityAccessibilityLabel(row))
                            }
                        }
                    }
                    HStack(alignment: .firstTextBaseline, spacing: 5) {
                        Image(systemName: "lock.fill")
                            .font(.system(size: 9, weight: .semibold))
                            .accessibilityHidden(true)
                        Text("Private · \(row.deal_origin == .brandOutreach ? "Brand invite" : "Application") · \(dealStageLabel(row.deal_stage))")
                            .font(.caption.weight(.semibold))
                            .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .foregroundStyle(accent(kind))
                    Text(messagePreview(row))
                        .font(dynamicTypeSize.isAccessibilitySize ? .subheadline : .caption)
                        .foregroundStyle(muted)
                        .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.vertical, 12)
            .padding(.horizontal, 14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("brand.inbox.deal.\(row.deal_id.uuidString.lowercased())")
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(accent(kind).opacity(dark ? 0.16 : 0.12))
                .frame(height: 1)
                .padding(.leading, 70)
        }
        .accessibilityLabel(
            "Private conversation with \(row.creator_display_name) about \(row.campaign_title ?? "Campaign"), " +
                "\(row.deal_origin == .brandOutreach ? "brand invitation" : "application"), " +
                "status: \(dealStageLabel(row.deal_stage)), " +
                "\(messagePreview(row)), \(activityAccessibilityLabel(row))"
        )
        .accessibilityHint("Open the private conversation")
    }

    private func dealStageLabel(_ stage: CosignDealStage) -> String {
        switch stage {
        case .acceptedOrOutreach: "Accepted"
        case .contractPending: "Contract pending"
        case .signedPreStart: "Terms signed"
        case .inProgress: "Work in progress"
        case .creatorMarkedComplete: "Awaiting Brand review"
        case .brandDispute: "Under review"
        case .approved: "Approved"
        case .paymentDue: "Payment due"
        case .paymentInProgress: "Payment in progress"
        case .completed: "Complete"
        case .readOnlyArchive: "Archived"
        }
    }

    private func creatorMonogram(_ name: String) -> String {
        let initials = name.split(whereSeparator: \.isWhitespace).prefix(2).compactMap(\.first)
        return initials.isEmpty ? "?" : String(initials).uppercased()
    }

    @ViewBuilder private func inboxCardSurface(cornerRadius: CGFloat, tint: Color) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        if dark {
            if #available(iOS 26.0, *) {
                shape.glassEffect(.regular.tint(tint.opacity(0.11)), in: shape)
            } else {
                shape.fill(.ultraThinMaterial)
                    .overlay { shape.fill(CosignTheme.darkSurface.opacity(0.56)) }
            }
        } else {
            shape.fill(CosignTheme.contentGlassWash)
        }
    }

    @ViewBuilder private func inboxContentSurface(cornerRadius: CGFloat, tint: Color) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        if dark {
            if #available(iOS 26.0, *) {
                shape.glassEffect(.regular.tint(tint.opacity(0.11)), in: shape)
            } else {
                shape.fill(.ultraThinMaterial)
                    .overlay(shape.fill(surface.opacity(0.56)))
            }
        } else {
            shape.fill(CosignTheme.contentGlassWash)
        }
    }

    @ViewBuilder private var paginationSurface: some View {
        let shape = Capsule()
        if #available(iOS 26.0, *), dark {
            shape.glassEffect(
                .regular.tint(CosignTheme.darkAppearanceAccent.opacity(0.13)),
                in: shape
            )
        } else {
            if dark {
                shape.fill(.ultraThinMaterial)
                    .overlay { shape.fill(CosignTheme.darkSurface.opacity(0.58)) }
            } else {
                shape.fill(CosignTheme.contentGlassWash)
            }
        }
    }

    private func messagePreview(_ row: BrandPrivateInboxRow) -> String {
        guard let rawPreview = row.last_message_preview else {
            return "No messages yet"
        }
        let preview = rawPreview.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard !preview.isEmpty else { return "No messages yet" }
        let sender = row.last_message_sender_role == .brand ? "You" : "Creator"
        return "\(sender): \(preview)"
    }

    private func accent(_ kind: CosignCampaignType) -> Color {
        switch kind {
        case .tiktokShop: CosignTheme.purple
        case .ugc: Color(red: 0.61, green: 0.28, blue: 0.49)
        case .metaAds: Color(red: 0.21, green: 0.42, blue: 0.53)
        }
    }

    private func statePanel(_ text: String) -> some View {
        VStack(spacing: 10) {
            if text.localizedCaseInsensitiveContains("loading") {
                ProgressView().tint(dark ? CosignTheme.darkAppearanceAccent : CosignTheme.purple)
                    .accessibilityHidden(true)
            } else {
                Image(systemName: "exclamationmark.triangle")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(dark ? CosignTheme.darkErrorInk : CosignTheme.errorInk)
                    .accessibilityHidden(true)
            }
            Text(text).font(.subheadline.weight(.medium)).foregroundStyle(muted)
                .fixedSize(horizontal: false, vertical: true).multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity, minHeight: 88)
        .padding(14)
        .background(inboxContentSurface(cornerRadius: 16, tint: CosignTheme.selectionAccent(isDark: dark)))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(
            dark ? CosignTheme.darkSoftBorder : CosignTheme.softBorder, lineWidth: 1
        ))
        .accessibilityElement(children: .combine)
        .accessibilityLabel(text)
        .accessibilityAddTraits(.updatesFrequently)
    }

    @MainActor private func refreshWhileActive() async {
        defer {
            realtimeDebounceTask?.cancel()
            realtimeDebounceTask = nil
            realtimeRefreshPending = false
        }
        guard BrandPrivateInboxRealtimeRefreshPolicy.shouldListen(
            isSceneActive: scenePhase == .active,
            isCancelled: Task.isCancelled
        ) else { return }

        await refresh()
        while BrandPrivateInboxRealtimeRefreshPolicy.shouldListen(
            isSceneActive: scenePhase == .active,
            isCancelled: Task.isCancelled
        ) {
            do {
                let client = try CosignBackend.client
                guard let ownerID = await verifyCurrentOwner(),
                      !Task.isCancelled,
                      ownerID == realtimeOwnerID else { return }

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
                        guard BrandPrivateInboxRealtimeRefreshPolicy.shouldListen(
                            isSceneActive: scenePhase == .active,
                            isCancelled: Task.isCancelled
                        ) else { break }
                        if case .subscribed = status {
                            if hasSubscribed {
                                let currentOwnerID = client.auth.currentSession?.user.id
                                guard currentOwnerID == ownerID else {
                                    resetForIdentityChange(to: currentOwnerID)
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
                                nanoseconds: BrandPrivateInboxRealtimeRefreshPolicy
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
                        guard BrandPrivateInboxRealtimeRefreshPolicy.shouldReplaceUnsubscribedChannel(
                            hasSubscribed: hasSubscribed,
                            isStillUnsubscribed: stillUnsubscribed,
                            isSceneActive: scenePhase == .active,
                            isCancelled: Task.isCancelled
                        ) else { continue }

                        guard let currentOwnerID = client.auth.currentSession?.user.id,
                              currentOwnerID == ownerID,
                              realtimeOwnerID == ownerID else { break }

                        // Force the inbox task to create a fresh private
                        // channel after Supabase's reconnect grace expires.
                        await client.removeChannel(channel)
                        realtimeConnectionGeneration += 1
                        return
                    }
                }

                do {
                    guard await verifyCurrentOwner() == ownerID,
                          !Task.isCancelled else {
                        reconnectTask.cancel()
                        await client.removeChannel(channel)
                        return
                    }
                    try await channel.subscribeWithError()
                    guard BrandPrivateInboxRealtimeRefreshPolicy.shouldListen(
                        isSceneActive: scenePhase == .active,
                        isCancelled: Task.isCancelled
                    ) else {
                        reconnectTask.cancel()
                        await client.removeChannel(channel)
                        return
                    }
                    guard await verifyCurrentOwner() == ownerID,
                          !Task.isCancelled else {
                        reconnectTask.cancel()
                        await client.removeChannel(channel)
                        return
                    }

                    // Close the gap between the last inbox read and joining the channel.
                    if refreshing || loading || roomsLoading || loadingMore || loadingMoreRooms {
                        scheduleRealtimeRefresh()
                    } else {
                        await refresh()
                    }
                    // Broadcasts are invalidations, not durable delivery. A
                    // quiet channel can miss one without visibly disconnecting,
                    // so periodically reconcile this active inbox through its
                    // owner-checked reads.
                    let fallbackRefreshTask = Task { @MainActor in
                        while BrandPrivateInboxRealtimeRefreshPolicy.shouldListen(
                            isSceneActive: scenePhase == .active,
                            isCancelled: Task.isCancelled
                        ) {
                            do {
                                try await Task.sleep(
                                    nanoseconds: BrandPrivateInboxRealtimeRefreshPolicy
                                        .fallbackRefreshIntervalNanoseconds
                                )
                            } catch {
                                return
                            }
                            guard !Task.isCancelled,
                                  await verifyCurrentOwner() == ownerID,
                                  realtimeOwnerID == ownerID else { return }
                            scheduleRealtimeRefresh()
                        }
                    }
                    for await _ in updates {
                        guard BrandPrivateInboxRealtimeRefreshPolicy.shouldListen(
                            isSceneActive: scenePhase == .active,
                            isCancelled: Task.isCancelled
                        ) else { break }
                        let currentOwnerID = client.auth.currentSession?.user.id
                        guard currentOwnerID == ownerID else {
                            resetForIdentityChange(to: currentOwnerID)
                            break
                        }
                        scheduleRealtimeRefresh()
                    }
                    fallbackRefreshTask.cancel()
                } catch {
                    // Keep the inbox usable when Realtime is unavailable.
                }
                reconnectTask.cancel()
                await client.removeChannel(channel)
            } catch {
                // Authentication or channel setup may recover on retry.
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
                    nanoseconds: BrandPrivateInboxRealtimeRefreshPolicy.invalidationDebounceNanoseconds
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
              BrandPrivateInboxRealtimeRefreshPolicy.canRefresh(
                isSceneActive: scenePhase == .active,
                isCancelled: Task.isCancelled,
                isRefreshing: refreshing,
                isLoading: loading,
                isLoadingRooms: roomsLoading,
                isLoadingMore: loadingMore,
                isLoadingMoreRooms: loadingMoreRooms
              ) else { return }
        realtimeRefreshPending = false
        realtimeDebounceTask = nil
        await refresh()
    }

    @MainActor private func waitForRealtimeRetry() async -> Bool {
        do {
            try await Task.sleep(
                nanoseconds: BrandPrivateInboxRealtimeRefreshPolicy.reconnectIntervalNanoseconds
            )
        } catch {
            return false
        }
        return BrandPrivateInboxRealtimeRefreshPolicy.shouldListen(
            isSceneActive: scenePhase == .active,
            isCancelled: Task.isCancelled
        )
    }

    @MainActor private func watchAuthChanges() async {
        guard let client = try? CosignBackend.client else { return }
        let initialOwnerID = client.auth.currentSession?.user.id
        resetForIdentityChange(to: initialOwnerID)
        for await (event, session) in client.auth.authStateChanges {
            guard !Task.isCancelled else { return }
            let nextOwnerID = session?.user.id
            if event == .initialSession {
                resetForIdentityChange(to: nextOwnerID)
                if let nextOwnerID { await refresh(expectedOwnerID: nextOwnerID) }
                continue
            }
            guard !identityResolved || nextOwnerID != realtimeOwnerID else { continue }
            resetForIdentityChange(to: nextOwnerID)
            if let nextOwnerID { await refresh(expectedOwnerID: nextOwnerID) }
        }
    }

    @MainActor private func verifyCurrentOwner() async -> UUID? {
        let client: SupabaseClient
        do {
            client = try CosignBackend.client
        } catch {
            resetForIdentityChange(to: nil)
            return nil
        }
        guard let ownerID = client.auth.currentSession?.user.id else {
            resetForIdentityChange(to: nil)
            return nil
        }
        if !identityResolved || realtimeOwnerID != ownerID {
            resetForIdentityChange(to: ownerID)
        }
        return ownerID
    }

    @MainActor private func resetForIdentityChange(to nextOwnerID: UUID?) {
        guard !identityResolved || realtimeOwnerID != nextOwnerID else { return }
        realtimeOwnerID = nextOwnerID
        identityResolved = true
        generation += 1
        rows = []
        rooms = []
        campaignWorkspaceOwner = false
        cursor = nil
        roomCursor = nil
        failed = nextOwnerID == nil
        // A missing or temporarily unavailable local session is not proof
        // that Brand membership was revoked. Only the membership-checked
        // inbox RPC can set the explicit access-revoked state.
        accessDenied = false
        permissionResponseUnavailable = false
        loading = nextOwnerID != nil
        refreshing = false
        loadingMore = false
        moreFailed = false
        roomsLoading = false
        roomsFailed = false
        loadingMoreRooms = false
        roomsMoreFailed = false
        searchText = ""
        categoryFilter = .all
        searchFocused = false
        realtimeConnectionGeneration += 1
        realtimeRefreshPending = false
        realtimeDebounceTask?.cancel()
        realtimeDebounceTask = nil
        loadedWorkspaceID = workspaceID
    }

    @MainActor private func resetForWorkspaceChangeIfNeeded() {
        guard loadedWorkspaceID != workspaceID else { return }
        loadedWorkspaceID = workspaceID
        generation += 1
        rows = []
        rooms = []
        campaignWorkspaceOwner = false
        cursor = nil
        roomCursor = nil
        searchText = ""
        categoryFilter = .all
        searchFocused = false
        failed = identityResolved && realtimeOwnerID == nil
        accessDenied = false
        permissionResponseUnavailable = false
        loading = !identityResolved || realtimeOwnerID != nil
        refreshing = false
        loadingMore = false
        moreFailed = false
        roomsLoading = false
        roomsFailed = false
        loadingMoreRooms = false
        roomsMoreFailed = false
        realtimeRefreshPending = false
        realtimeDebounceTask?.cancel()
        realtimeDebounceTask = nil
    }

    @MainActor private func acceptsPrivateResponse(
        request: Int, ownerID: UUID
    ) async -> Bool {
        let currentOwnerID = await verifyCurrentOwner()
        return BrandPrivateInboxRealtimeRefreshPolicy.acceptsResponse(
            expectedOwnerID: ownerID,
            currentOwnerID: currentOwnerID,
            expectedWorkspaceID: workspaceID,
            loadedWorkspaceID: loadedWorkspaceID,
            requestGeneration: request,
            currentGeneration: generation,
            isCancelled: Task.isCancelled
        )
    }

    @MainActor private func refresh(expectedOwnerID: UUID? = nil) async {
        resetForWorkspaceChangeIfNeeded()
        guard let ownerID = await verifyCurrentOwner(),
              !Task.isCancelled,
              expectedOwnerID == nil || expectedOwnerID == ownerID,
              !refreshing else { return }
        refreshing = true
        generation += 1
        let request = generation
        defer {
            // The active-scene Realtime task is cancelled when the app goes
            // inactive. Make sure that cancelled request cannot leave the
            // shared refresh gate set and block the next foreground reload.
            if request == generation { refreshing = false }
        }
        loading = BrandPrivateInboxDisplayRules.requiresInitialLoading(
            hasConversations: !rows.isEmpty,
            hasCampaignRooms: !rooms.isEmpty
        )
        failed = false
        accessDenied = false
        permissionResponseUnavailable = false
        loadingMore = false
        moreFailed = false
        roomsLoading = roomReady
        roomsFailed = false
        loadingMoreRooms = false
        roomsMoreFailed = false
        do {
            let page = try await BrandPrivateInboxService.list(
                workspaceID: workspaceID,
                expectedOwnerID: ownerID
            )
            guard await acceptsPrivateResponse(request: request, ownerID: ownerID) else { return }
            rows = page.conversations
            campaignWorkspaceOwner = page.isWorkspaceOwner
            cursor = page.nextCursor
            loading = false
            if roomReady {
                await refreshRooms(request: request, ownerID: ownerID)
            } else {
                roomsLoading = false
            }
        } catch {
            guard await acceptsPrivateResponse(request: request, ownerID: ownerID) else { return }
            if BrandPrivateInboxService.isAccessDenied(error) {
                clearPrivateInboxAfterAccessLoss()
            } else if let inboxError = error as? BrandPrivateInboxError,
                      case .permissionResponseUnavailable = inboxError {
                rows = []
                rooms = []
                campaignWorkspaceOwner = false
                cursor = nil
                roomCursor = nil
                permissionResponseUnavailable = true
                failed = true
                loading = false
                roomsLoading = false
                roomsFailed = false
            } else {
                failed = true
                loading = false
                roomsLoading = false
            }
        }
        if request == generation { await flushPendingRealtimeRefresh() }
    }

    @MainActor private func refreshRooms(request: Int, ownerID: UUID) async {
        guard roomReady, await acceptsPrivateResponse(request: request, ownerID: ownerID) else { return }
        roomsLoading = true
        roomsFailed = false
        roomsMoreFailed = false
        loadingMoreRooms = false
        do {
            let page = try await BrandCampaignSummariesService.list(
                workspaceID: workspaceID, ownerID: ownerID
            )
            guard await acceptsPrivateResponse(request: request, ownerID: ownerID) else { return }
            let permittedRooms = page.campaigns.filter {
                $0.view_campaigns_visible ?? campaignWorkspaceOwner
            }
            rooms = permittedRooms
            roomCursor = permittedRooms.isEmpty ? nil : page.nextCursor
        } catch {
            guard await acceptsPrivateResponse(request: request, ownerID: ownerID) else { return }
            // Campaign rooms are an optional companion surface. A room RPC
            // denial or outage must not erase private deal conversations or
            // claim that the private inbox itself has been revoked.
            roomsFailed = true
        }
        if request == generation { roomsLoading = false }
    }

    @MainActor private func loadMoreRooms() async {
        guard let ownerID = await verifyCurrentOwner(), !Task.isCancelled else { return }
        guard let roomCursor, !loadingMoreRooms else { return }
        let request = generation
        loadingMoreRooms = true
        roomsMoreFailed = false
        do {
            let page = try await BrandCampaignSummariesService.list(
                workspaceID: workspaceID, ownerID: ownerID, before: roomCursor
            )
            guard await acceptsPrivateResponse(request: request, ownerID: ownerID) else { return }
            let permittedRooms = page.campaigns.filter {
                $0.view_campaigns_visible ?? campaignWorkspaceOwner
            }
            rooms = BrandPrivateInboxDisplayRules.appendingUnique(
                permittedRooms,
                to: rooms,
                id: { $0.campaign_id }
            )
            self.roomCursor = permittedRooms.isEmpty ? nil : page.nextCursor
        } catch {
            if request == generation {
                guard await acceptsPrivateResponse(request: request, ownerID: ownerID) else { return }
                roomsMoreFailed = true
            }
        }
        if request == generation { loadingMoreRooms = false }
        if request == generation { await flushPendingRealtimeRefresh() }
    }

    @MainActor private func loadMore() async {
        guard let ownerID = await verifyCurrentOwner(), !Task.isCancelled else { return }
        guard let cursor, !loadingMore else { return }
        let request = generation
        loadingMore = true
        moreFailed = false
        do {
            let page = try await BrandPrivateInboxService.list(
                workspaceID: workspaceID, before: cursor,
                expectedOwnerID: ownerID
            )
            guard await acceptsPrivateResponse(request: request, ownerID: ownerID) else { return }
            rows = BrandPrivateInboxDisplayRules.appendingUnique(
                page.conversations,
                to: rows,
                id: { $0.deal_id }
            )
            self.cursor = page.nextCursor
        } catch {
            if request == generation {
                guard await acceptsPrivateResponse(request: request, ownerID: ownerID) else { return }
                if BrandPrivateInboxService.isAccessDenied(error) {
                    clearPrivateInboxAfterAccessLoss()
                } else {
                    moreFailed = true
                }
            }
        }
        if request == generation { loadingMore = false }
        if request == generation { await flushPendingRealtimeRefresh() }
    }

    @MainActor private func clearPrivateInboxAfterAccessLoss() {
        generation += 1
        rows = []
        rooms = []
        campaignWorkspaceOwner = false
        cursor = nil
        roomCursor = nil
        searchText = ""
        categoryFilter = .all
        searchFocused = false
        failed = true
        accessDenied = true
        loading = false
        refreshing = false
        loadingMore = false
        moreFailed = false
        roomsLoading = false
        roomsFailed = false
        loadingMoreRooms = false
        roomsMoreFailed = false
    }

    private func activityTimestamp(_ row: BrandPrivateInboxRow) -> String {
        let value = row.last_message_at ?? row.activity_at
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let date = fractional.date(from: value) ??
            ISO8601DateFormatter().date(from: value)
        guard let date else { return "Recently" }

        let calendar = Calendar.current
        let timestamp: String
        if calendar.isDateInToday(date) {
            timestamp = "Today, \(date.formatted(date: .omitted, time: .shortened))"
        } else if calendar.isDateInYesterday(date) {
            timestamp = "Yesterday"
        } else if date > Date.now.addingTimeInterval(-7 * 24 * 60 * 60) {
            timestamp = date.formatted(.relative(presentation: .named))
        } else {
            timestamp = date.formatted(date: .abbreviated, time: .omitted)
        }
        return timestamp
    }

    private func dateLabel(_ row: BrandPrivateInboxRow) -> String {
        row.last_message_at == nil ? "Updated \(activityTimestamp(row))" : activityTimestamp(row)
    }

    private func activityAccessibilityLabel(_ row: BrandPrivateInboxRow) -> String {
        row.last_message_at == nil
            ? "Last updated \(activityTimestamp(row))"
            : "Last message \(activityTimestamp(row))"
    }
}

enum BrandPrivateInboxDisplayRules {
    static func matches(search: String, fields: [String]) -> Bool {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return true }
        return fields.contains { field in
            field.range(
                of: query,
                options: [.caseInsensitive, .diacriticInsensitive],
                locale: .current
            ) != nil
        }
    }

    static func requiresInitialLoading(
        hasConversations: Bool,
        hasCampaignRooms: Bool
    ) -> Bool {
        !hasConversations && !hasCampaignRooms
    }

    static func appendingUnique<Element, ID: Hashable>(
        _ incoming: [Element],
        to existing: [Element],
        id: (Element) -> ID
    ) -> [Element] {
        var seen = Set<ID>()
        return (existing + incoming).filter { seen.insert(id($0)).inserted }
    }
}
