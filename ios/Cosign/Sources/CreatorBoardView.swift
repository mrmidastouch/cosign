import SwiftUI
import Supabase

enum CreatorBoardApplicationStatusRealtimePolicy {
    static let invalidationDebounceNanoseconds: UInt64 = 300_000_000
    static let fallbackRefreshIntervalNanoseconds: UInt64 = 15_000_000_000
    static let reconnectIntervalNanoseconds: UInt64 = 15_000_000_000
    static let reconnectGraceNanoseconds: UInt64 = 5_000_000_000

    static func shouldListen(
        isSceneActive: Bool, isCancelled: Bool, isReadOnly: Bool
    ) -> Bool {
        isSceneActive && !isCancelled && !isReadOnly
    }

    static func shouldReplaceUnsubscribedChannel(
        hasSubscribed: Bool,
        isStillUnsubscribed: Bool,
        isSceneActive: Bool,
        isCancelled: Bool,
        isReadOnly: Bool
    ) -> Bool {
        hasSubscribed && isStillUnsubscribed &&
            shouldListen(isSceneActive: isSceneActive, isCancelled: isCancelled, isReadOnly: isReadOnly)
    }

    static func canRefresh(
        isSceneActive: Bool,
        isCancelled: Bool,
        isReadOnly: Bool,
        isLoading: Bool,
        isRefreshing: Bool,
        isLoadingMore: Bool,
        isRefreshingStatuses: Bool
    ) -> Bool {
        shouldListen(
            isSceneActive: isSceneActive,
            isCancelled: isCancelled,
            isReadOnly: isReadOnly
        ) && !isLoading && !isRefreshing && !isLoadingMore && !isRefreshingStatuses
    }
}

enum CreatorBoardPaginationPolicy {
    static func canLoadMore(
        hasNextPage: Bool,
        isLoading: Bool,
        isRefreshing: Bool,
        isLoadingMore: Bool
    ) -> Bool {
        hasNextPage && !isLoading && !isRefreshing && !isLoadingMore
    }

    static func appendingUnique<Element, ID: Hashable>(
        existing: [Element],
        incoming: [Element],
        id: (Element) -> ID
    ) -> [Element] {
        var seen = Set(existing.map(id))
        return existing + incoming.filter { seen.insert(id($0)).inserted }
    }
}

enum CreatorBoardForegroundRefreshPolicy {
    static func shouldRefresh(wasActive: Bool, isActive: Bool) -> Bool {
        !wasActive && isActive
    }
}

// Reusable REF-004/068 Board surface. Release routing waits for the hosted
// Board migration, real campaign publication, and completed Creator entry.
struct CreatorBoardView: View {
    private static let mediaRequestConcurrencyLimit = 4

    let onOpenDesk: (() -> Void)?
    let onContinueSetup: (() -> Void)?
    let readOnly: Bool
    let initialCampaignID: UUID?

    init(
        onOpenDesk: (() -> Void)? = nil,
        readOnly: Bool = false,
        onContinueSetup: (() -> Void)? = nil,
        initialCampaignID: UUID? = nil
    ) {
        self.onOpenDesk = onOpenDesk
        self.readOnly = readOnly
        self.onContinueSetup = onContinueSetup
        self.initialCampaignID = initialCampaignID
    }

    private struct CardItem: Identifiable {
        let card: PublicCampaignCard
        var brandAvatarURL: URL?
        var shopImageURL: URL?
        var applicationStatus: CosignApplicationState?
        var applicationStatusChecked: Bool
        var applicationStatusFailed: Bool
        var id: UUID { card.campaign_id }

        init(card: PublicCampaignCard) {
            self.card = card
            brandAvatarURL = nil
            shopImageURL = nil
            applicationStatus = nil
            applicationStatusChecked = false
            applicationStatusFailed = false
        }
    }

    private struct CampaignSelection: Identifiable, Hashable {
        let id: UUID
        let publishedVersion: Int?
        let startsApplication: Bool
    }

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.cosignWorkspaceHeaderIsPresented) private var workspaceHeaderIsPresented
    @FocusState private var searchFocused: Bool
    @State private var searchDraft = ""
    @State private var submittedSearch = ""
    @State private var searchError: String?
    @State private var selectedKind: CosignCampaignType?
    @State private var cards: [CardItem] = []
    @State private var cursor: PublicCampaignCursor?
    @State private var loading = true
    @State private var failed = false
    @State private var refreshingExistingResults = false
    @State private var refreshFailed = false
    @State private var loadingMore = false
    @State private var moreFailed = false
    @State private var generation = 0
    @State private var selectedCampaign: CampaignSelection?
    @State private var selectedReadOnlyCampaign: CampaignSelection?
    @State private var initialCampaignOpenAttempted = false
    @State private var applicationStatusOwnerID: UUID?
    @State private var applicationStatusGeneration = 0
    @State private var refreshingApplicationStatuses = false
    @State private var realtimeRefreshPending = false
    @State private var realtimeConnectionGeneration = 0
    @State private var realtimeDebounceTask: Task<Void, Never>?

    private var realtimeTaskKey: String {
        "\(scenePhase == .active ? "active" : "inactive")-\(realtimeConnectionGeneration)"
    }

    private var dark: Bool { colorScheme == .dark }
    private var ink: Color { dark ? CosignTheme.darkInk : CosignTheme.ink }
    private var muted: Color { dark ? CosignTheme.darkMuted : CosignTheme.muted }
    private var surface: Color { dark ? CosignTheme.darkSurface : CosignTheme.softSurface }
    private var border: Color { dark ? CosignTheme.darkSoftBorder : CosignTheme.softBorder }
    private var hasActiveSearchOrFilter: Bool {
        !submittedSearch.isEmpty
            || selectedKind != nil
    }
    private var hasInlineFilterRecovery: Bool {
        failed || (!loading && cards.isEmpty)
    }
    private var emptyStateTitle: String {
        if !submittedSearch.isEmpty { return "No matching campaigns" }
        if let selectedKind { return "No \(label(for: selectedKind)) campaigns" }
        return "No published campaigns"
    }
    private var emptyStateMessage: String {
        if !submittedSearch.isEmpty {
            return "Try a different search or clear the filters."
        }
        if selectedKind != nil {
            return "Try another campaign type or view all campaigns."
        }
        return "Published briefs will appear here."
    }
    private var resultsContext: String? {
        if let selectedKind {
            if submittedSearch.isEmpty {
                return "\(label(for: selectedKind)) campaigns"
            }
            return "\(label(for: selectedKind)) campaigns matching “\(submittedSearch)”"
        }
        guard !submittedSearch.isEmpty else { return nil }
        return "Results for “\(submittedSearch)”"
    }

    var body: some View {
        ZStack {
            CosignWorkspaceBackground(isDark: dark)
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    if !workspaceHeaderIsPresented { header }
                    resultsHeading.padding(.top, 14)
                    searchSection.padding(.top, 12)
                    if let searchError {
                        validationMessage(searchError)
                            .padding(.top, 8)
                    }
                    filters.padding(.top, 10)
                    results.padding(.top, 14)
                }
                .frame(maxWidth: CosignTheme.workspaceContentMaxWidth, alignment: .leading)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, CosignTheme.mobileContentInset)
                .padding(.top, 20)
                .padding(.bottom, 30)
            }
            .scrollIndicators(.hidden)
            // Keep the current results on screen while an ordinary pull
            // refresh runs. Search and filter changes still clear the old
            // set so results from a different query are never shown.
            .refreshable { await refresh(retainExistingResults: true) }
            .accessibilityIdentifier("creator-board-scroll-view")
        }
        .toolbar(.hidden, for: .navigationBar)
        .onAppear {
            guard let analyticsOwnerID = ProductAnalyticsService.currentAuthenticatedActorID else { return }
            Task { await ProductAnalyticsService.recordPageView(.creatorBoard, expectedActorID: analyticsOwnerID) }
        }
        .sheet(item: $selectedCampaign, onDismiss: {
            Task { await refreshApplicationStatuses() }
        }) { selection in
            PublicCampaignDetailView(campaignID: selection.id,
                                     expectedPublishedVersion: selection.publishedVersion,
                                     startsWithApplication: selection.startsApplication)
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
                .presentationCornerRadius(26)
        }
        .navigationDestination(item: $selectedReadOnlyCampaign) { selection in
            CreatorReadOnlyCampaignBriefView(
                campaignID: selection.id,
                expectedPublishedVersion: selection.publishedVersion,
                onContinueSetup: onContinueSetup
            )
        }
        .task { await refresh() }
        .task(id: realtimeTaskKey) { await refreshApplicationStatusesWhileActive() }
        .task { await watchApplicationStatusAuthChanges() }
        .onChange(of: scenePhase) { previousPhase, nextPhase in
            guard CreatorBoardForegroundRefreshPolicy.shouldRefresh(
                wasActive: previousPhase == .active,
                isActive: nextPhase == .active
            ) else { return }
            // Marketplace listings may have changed while the app was away.
            // Keep the visible page in place until the refreshed page arrives.
            Task { await refresh(retainExistingResults: true) }
        }
        .onDisappear {
            realtimeDebounceTask?.cancel()
            realtimeDebounceTask = nil
            realtimeRefreshPending = false
        }
    }

    private var header: some View {
        HStack {
            CosignWordmarkArtwork(isDark: dark, width: 112)
            Spacer(minLength: 0)
            if readOnly {
                Button("Done") { dismiss() }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(dark ? CosignTheme.darkAppearanceAccent : CosignTheme.purple)
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
                    .accessibilityIdentifier("creator-board.read-only.dismiss")
            }
        }
        .frame(minHeight: dynamicTypeSize.isAccessibilitySize ? 48 : 36, alignment: .leading)
    }

    private var searchSection: some View {
        searchField
    }

    private var resultsHeading: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                resultsTitle
                Spacer(minLength: 0)
                resetFiltersButton
            }
            VStack(alignment: .leading, spacing: 4) {
                resultsTitle
                resetFiltersButton
            }
        }
    }

    private var resultsTitle: some View {
        CosignWorkspacePageHeading(
            title: "Browse campaigns",
            detail: resultsContext,
            isDark: dark,
            detailFont: .caption,
            detailLineLimit: dynamicTypeSize.isAccessibilitySize ? nil : 2,
            accessibilityIdentifier: "creator-board.title"
        )
    }

    @ViewBuilder private var resetFiltersButton: some View {
        if hasActiveSearchOrFilter && !hasInlineFilterRecovery {
            Button("Reset filters") {
                clearSearchAndFilters()
            }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(CosignTheme.selectionAccent(isDark: dark))
            .frame(minHeight: 44)
            .accessibilityLabel("Clear campaign search and filters")
        }
    }

    private func validationMessage(_ message: String) -> some View {
        Label(message, systemImage: "exclamationmark.circle.fill")
            .font(.footnote.weight(.medium))
            .foregroundStyle(dark ? CosignTheme.darkWarningInk : CosignTheme.warningInk)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityAddTraits(.updatesFrequently)
    }

    @ViewBuilder private var searchField: some View {
        if dynamicTypeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 7) {
                searchInput
                searchButton.frame(maxWidth: .infinity)
            }
            .padding(8)
            .background(boardSurface(cornerRadius: CosignTheme.cardRadius))
            .overlay(RoundedRectangle(cornerRadius: CosignTheme.cardRadius, style: .continuous).strokeBorder(border.opacity(dark ? 0.92 : 0.84), lineWidth: 1))
        } else {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) {
                    searchInput
                        .frame(minWidth: 0, maxWidth: .infinity)
                    searchButton
                }
                VStack(spacing: 8) {
                    searchInput
                    searchButton.frame(maxWidth: .infinity)
                }
            }
            .padding(6)
            .background(boardSurface(cornerRadius: CosignTheme.cardRadius))
            .overlay(RoundedRectangle(cornerRadius: CosignTheme.cardRadius, style: .continuous).strokeBorder(border.opacity(dark ? 0.92 : 0.84), lineWidth: 1))
        }
    }

    private var searchInput: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(muted)
                .accessibilityHidden(true)
            TextField("Search campaigns or brands", text: $searchDraft)
                .font(.subheadline)
                .frame(minWidth: 0, maxWidth: .infinity)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.search)
                .focused($searchFocused)
                .onSubmit {
                    // Drop focus synchronously before the async results refresh.
                    // Otherwise the floating Creator dock can sit above the
                    // keyboard while the final campaign action remains behind it.
                    searchFocused = false
                    Task { await submitSearch() }
                }
                .accessibilityLabel("Search campaigns or brands")
            if !searchDraft.isEmpty {
                Button {
                    searchDraft = ""
                    Task { await submitSearch() }
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(muted)
                        .frame(width: 44, height: 44)
                        .contentShape(Circle())
                }
                .accessibilityLabel("Clear search")
            }
        }
        .onChange(of: searchDraft) { _, _ in
            searchError = nil
        }
        .padding(.horizontal, 10)
        .frame(minHeight: 44)
    }

    private var searchButton: some View {
        Button {
            searchFocused = false
            Task { await submitSearch() }
        } label: {
            Text("Search")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(dark ? CosignTheme.darkAppearanceAccent : CosignTheme.appearanceAccent)
                .padding(.horizontal, 13)
                .frame(minHeight: 44)
                .background(dark ? CosignTheme.darkSurface : CosignTheme.surface, in: Capsule())
                .overlay(Capsule().strokeBorder(
                    dark ? CosignTheme.darkSoftBorder : CosignTheme.softBorder,
                    lineWidth: 1
                ))
        }
        .buttonStyle(.plain)
        .accessibilityHint("Search published campaigns and brands")
    }

    private var filters: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                filter("All", kind: nil)
                filter("TikTok Shop", kind: .tiktokShop)
                filter("UGC", kind: .ugc)
                filter("Meta Ads", kind: .metaAds)
            }
            .padding(.vertical, 2)
        }
        .scrollIndicators(.hidden)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Campaign type filters")
    }

    private func filter(_ title: String, kind: CosignCampaignType?) -> some View {
        let selected = selectedKind == kind
        return Button {
            let query = searchDraft.trimmingCharacters(in: .whitespacesAndNewlines)
            guard query.count <= 80 else {
                searchError = "Search is limited to 80 characters."
                return
            }
            guard selectedKind != kind || submittedSearch != query else { return }
            selectedKind = kind
            prepareForQueryChange()
            Task { await submitSearch() }
        } label: {
            Text(title)
                .font(.subheadline.weight(selected ? .semibold : .medium))
                .foregroundStyle(selected
                    ? (dark ? CosignTheme.darkAppearanceAccent : CosignTheme.appearanceAccent)
                    : muted)
                .padding(.horizontal, 16)
                .frame(minHeight: 44)
                .background(filterSurface(isSelected: selected))
                .overlay(Capsule().strokeBorder(
                    selected
                        ? CosignTheme.selectionAccent(isDark: dark).opacity(dark ? 0.66 : 0.48)
                        : border.opacity(dark ? 0.9 : 0.82),
                    lineWidth: 1
                ))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(kind == nil ? "All campaign types" : "\(title) campaigns")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    @ViewBuilder
    private func filterSurface(isSelected: Bool) -> some View {
        let capsule = Capsule()
        let fill = isSelected
            ? CosignTheme.selectionSurface(isDark: dark)
            : (dark ? CosignTheme.darkSoftSurface : CosignTheme.softSurface)
        capsule.fill(fill)
    }

    @ViewBuilder private var results: some View {
        if loading {
            campaignLoadingList
        } else if failed {
            VStack(spacing: 14) {
                statePanel("Couldn’t load campaigns.", symbol: "wifi.slash")
                Button("Try again") { Task { await refresh() } }
                    .buttonStyle(.borderedProminent)
                    .tint(CosignTheme.purple)
                    .frame(minHeight: 44)
                    .accessibilityHint("Reloads published campaigns")
                if hasActiveSearchOrFilter {
                    Button("Clear search and filters") { clearSearchAndFilters() }
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(CosignTheme.selectionAccent(isDark: dark))
                        .frame(minHeight: 44)
                }
            }
        } else if cards.isEmpty {
            VStack(spacing: 12) {
                statePanel(
                    emptyStateTitle,
                    detail: emptyStateMessage,
                    symbol: hasActiveSearchOrFilter ? "line.3.horizontal.decrease.circle" : "square.stack.3d.up"
                )
                if hasActiveSearchOrFilter {
                    Button {
                        clearSearchAndFilters()
                    } label: {
                        Label("Clear search and filters", systemImage: "xmark.circle")
                            .font(.subheadline.weight(.semibold))
                            .frame(minHeight: 44)
                    }
                    .buttonStyle(.bordered)
                    .tint(CosignTheme.purple)
                } else {
                    if let onOpenDesk {
                        Button(action: onOpenDesk) {
                            Text("Open your Desk")
                                .font(.subheadline.weight(.semibold))
                                .frame(maxWidth: .infinity, minHeight: 46)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(CosignTheme.purple)
                    }
                    Button {
                        Task { await refresh() }
                    } label: {
                        Label("Refresh campaigns", systemImage: "arrow.clockwise")
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(CosignTheme.selectionAccent(isDark: dark))
                    .accessibilityHint("Check for newly published campaigns")
                }
            }
        } else {
            campaignResultsList
        }
    }

    // The Board starts empty while the public listing RPC runs. These are
    // shape-only placeholders inside the same shared results surface; they
    // never imply that sample campaigns exist, and VoiceOver gets one concise
    // loading announcement instead of reading decorative rows.
    private var campaignLoadingList: some View {
        VStack(spacing: 0) {
            ForEach(0..<3, id: \.self) { index in
                campaignLoadingRow(index: index)
                if index < 2 {
                    Rectangle()
                        .fill(border.opacity(dark ? 0.82 : 0.75))
                        .frame(height: 1)
                        .padding(.horizontal, 16)
                        .accessibilityHidden(true)
                }
            }
        }
        .background(boardContentSurface(cornerRadius: CosignTheme.featuredRadius))
        .overlay(RoundedRectangle(cornerRadius: CosignTheme.featuredRadius, style: .continuous)
            .strokeBorder(border.opacity(dark ? 0.88 : 0.74), lineWidth: 1))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Loading campaigns")
        .accessibilityAddTraits(.updatesFrequently)
        .accessibilityIdentifier("creator-board.loading")
    }

    private func campaignLoadingRow(index: Int) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 9) {
                Circle()
                    .fill(placeholderTint)
                    .frame(width: 36, height: 36)
                Capsule().fill(placeholderTint).frame(width: index == 1 ? 116 : 94, height: 12)
                Spacer(minLength: 8)
                Capsule().fill(placeholderTint).frame(width: 76, height: 24)
            }
            HStack(alignment: .top, spacing: 14) {
                VStack(alignment: .leading, spacing: 10) {
                    Capsule().fill(placeholderTint).frame(maxWidth: index == 2 ? 168 : 210, alignment: .leading).frame(height: 17)
                    HStack(spacing: 8) {
                        Capsule().fill(placeholderTint).frame(width: 82, height: 24)
                        Capsule().fill(placeholderTint).frame(width: 118, height: 11)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if index == 1 {
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(placeholderTint)
                        .frame(width: 86, height: 96)
                }
            }
            Capsule().fill(placeholderTint).frame(width: 82, height: 11)
            Capsule().fill(placeholderTint).frame(maxWidth: index == 0 ? 230 : 190, alignment: .leading).frame(height: 12)
            Rectangle()
                .fill(border.opacity(dark ? 0.9 : 0.75))
                .frame(height: 1)
                .padding(.top, 1)
            HStack {
                Spacer()
                Capsule().fill(placeholderTint).frame(width: 72, height: 18)
            }
        }
        .padding(16)
        .accessibilityHidden(true)
    }

    private var placeholderTint: Color {
        CosignTheme.selectionAccent(isDark: dark).opacity(dark ? 0.15 : 0.09)
    }

    private var campaignResultsList: some View {
        TimelineView(.periodic(from: .now, by: 30)) { timeline in
            campaignResultsContent(now: timeline.date)
        }
    }

    private func campaignResultsContent(now: Date) -> some View {
        LazyVStack(spacing: 0) {
            if cards.contains(where: \.applicationStatusFailed) {
                campaignRefreshStatus(
                    title: "Couldn’t check your application status.",
                    symbol: "wifi.slash",
                    retry: { Task { await refreshApplicationStatuses() } }
                )
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            }
            if refreshingExistingResults {
                campaignRefreshStatus(
                    title: "Updating published campaigns",
                    symbol: nil
                )
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            } else if refreshFailed {
                campaignRefreshStatus(
                    title: "Couldn’t update campaigns. Showing previous results.",
                    symbol: "wifi.slash",
                    retry: { Task { await refresh(retainExistingResults: true) } }
                )
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            }
            ForEach(Array(cards.enumerated()), id: \.element.id) { index, item in
                campaignCard(item, now: now)
                if index < cards.count - 1 {
                    Rectangle()
                        .fill(border.opacity(dark ? 0.82 : 0.75))
                        .frame(height: 1)
                        .padding(.horizontal, 16)
                        .accessibilityHidden(true)
                }
            }
            if cursor != nil {
                if moreFailed {
                    Label("More briefs couldn’t load.", systemImage: "wifi.slash")
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(dark ? CosignTheme.darkWarningInk : CosignTheme.warningInk)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 16)
                        .padding(.top, 12)
                        .accessibilityAddTraits(.updatesFrequently)
                }
                Button {
                    Task { await loadMore() }
                } label: {
                    HStack(spacing: 8) {
                        if loadingMore {
                            ProgressView().tint(CosignTheme.selectionAccent(isDark: dark))
                                .accessibilityHidden(true)
                        }
                        Text(loadingMore ? "Loading more…" : moreFailed ? "Retry" : "Load more briefs")
                        if !loadingMore && !moreFailed {
                            Image(systemName: "arrow.down")
                                .font(.caption.weight(.bold))
                                .accessibilityHidden(true)
                        }
                    }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(CosignTheme.selectionAccent(isDark: dark))
                    .frame(maxWidth: .infinity, minHeight: 50)
                    .background(surface, in: Capsule())
                    .overlay(Capsule().strokeBorder(border, lineWidth: 1))
                }
                .disabled(!CreatorBoardPaginationPolicy.canLoadMore(
                    hasNextPage: cursor != nil,
                    isLoading: loading,
                    isRefreshing: refreshingExistingResults,
                    isLoadingMore: loadingMore
                ))
                .accessibilityHint(moreFailed ? "Retries loading more published briefs" : "Loads the next page of published briefs")
            }
        }
        .background {
            boardContentSurface(cornerRadius: CosignTheme.featuredRadius)
        }
        .overlay {
            let shape = RoundedRectangle(cornerRadius: CosignTheme.featuredRadius, style: .continuous)
            if dark {
                shape.strokeBorder(border.opacity(0.88), lineWidth: 1)
            } else {
                shape.strokeBorder(CosignTheme.contentGlassBorder, lineWidth: 1)
            }
        }
    }

    @ViewBuilder
    private func boardSurface(cornerRadius: CGFloat) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        shape.fill(surface)
    }

    @ViewBuilder
    private func boardContentSurface(cornerRadius: CGFloat) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        if dark {
            shape.fill(surface)
        } else {
            shape.fill(CosignTheme.contentGlassWash)
        }
    }

    private func statePanel(_ message: String, detail: String? = nil,
                            symbol: String = "magnifyingglass", isLoading: Bool = false) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Group {
                if isLoading {
                    ProgressView().tint(CosignTheme.selectionAccent(isDark: dark))
                } else {
                    Image(systemName: symbol)
                        .font(.system(size: 17, weight: .medium))
                        .foregroundStyle(CosignTheme.selectionAccent(isDark: dark))
                }
            }
            .frame(width: 38, height: 38)
            .background(CosignTheme.selectionSurface(isDark: dark), in: Circle())
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(message)
                    .font(detail == nil ? .subheadline.weight(.medium) : .headline.weight(.semibold))
                    .foregroundStyle(detail == nil ? muted : ink)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(detail == nil ? .updatesFrequently : .isHeader)
                if let detail {
                    Text(detail)
                        .font(.subheadline)
                        .foregroundStyle(muted)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(boardContentSurface(cornerRadius: CosignTheme.featuredRadius))
        .overlay(RoundedRectangle(cornerRadius: CosignTheme.featuredRadius, style: .continuous)
            .strokeBorder(border.opacity(dark ? 0.92 : 0.84), lineWidth: 1))
    }

    private func campaignRefreshStatus(
        title: String,
        symbol: String?,
        retry: (() -> Void)? = nil
    ) -> some View {
        HStack(spacing: 9) {
            if let symbol {
                Image(systemName: symbol)
                    .foregroundStyle(dark ? CosignTheme.darkWarningInk : CosignTheme.warningInk)
                    .accessibilityHidden(true)
            } else {
                ProgressView()
                    .controlSize(.small)
                    .tint(CosignTheme.selectionAccent(isDark: dark))
                    .accessibilityHidden(true)
            }
            Text(title)
                .font(.footnote.weight(.medium))
                .foregroundStyle(muted)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityAddTraits(.updatesFrequently)
            if let retry {
                Button("Retry", action: retry)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(CosignTheme.selectionAccent(isDark: dark))
                    .frame(minHeight: 44)
            }
        }
        .frame(minHeight: 44)
        .accessibilityElement(children: .contain)
    }

    private func campaignTypeBadge(for kind: CosignCampaignType) -> some View {
        HStack(spacing: 5) {
            Image(systemName: campaignTypeSymbol(for: kind))
                .font(.system(size: 10, weight: .bold))
                .accessibilityHidden(true)
            Text(label(for: kind))
                .font(.caption.weight(.semibold))
                .fixedSize(horizontal: false, vertical: true)
        }
        .foregroundStyle(accent(for: kind))
        .padding(.horizontal, 9)
        .frame(minHeight: 28)
        .background(accent(for: kind).opacity(dark ? 0.16 : 0.09), in: Capsule())
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(label(for: kind)) campaign")
    }

    private func campaignCard(_ item: CardItem, now: Date) -> some View {
        let card = item.card
        let intakeOpen = CampaignIntakePresentation.isOpen(
            card.application_intake, closesAt: card.applications_close_at, now: now
        )
        let intakeStatus = CampaignIntakePresentation.label(
            card.application_intake, closesAt: card.applications_close_at, now: now
        )
        let applicationStatus = item.applicationStatus
        let displayedStatus: String
        if item.applicationStatusChecked {
            displayedStatus = applicationStatus.map(CreatorApplicationStatusPresentation.title(for:)) ?? intakeStatus
        } else if item.applicationStatusFailed {
            displayedStatus = "Application status unavailable"
        } else {
            displayedStatus = intakeStatus
        }
        let statusIsPositive = applicationStatus == .accepted
            || (item.applicationStatusChecked && applicationStatus == nil && intakeOpen)
        let closingDate = CampaignIntakePresentation.futureDeadline(
            card.applications_close_at, now: now
        )
        let flatFee = flatFeeSummary(card)
        let terms = additionalTerms(card)
        let titleAndMetadata = VStack(alignment: .leading, spacing: 10) {
            if let title = nonempty(card.title) {
                Text(title)
                    .font(.system(.title3, design: .rounded, weight: .bold))
                    .tracking(dynamicTypeSize.isAccessibilitySize ? 0 : -0.35)
                    .foregroundStyle(ink)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
            }

            ViewThatFits(in: .horizontal) {
                HStack(alignment: .center, spacing: 9) {
                    campaignTypeBadge(for: card.campaign_type)
                    closingDateLabel(closingDate)
                }
                VStack(alignment: .leading, spacing: 6) {
                    campaignTypeBadge(for: card.campaign_type)
                    closingDateLabel(closingDate)
                }
            }
        }
        return VStack(alignment: .leading, spacing: 0) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .center, spacing: 10) {
                    campaignBrandLink(item)
                    Spacer(minLength: 6)
                    intakeStatusBadge(displayedStatus, isOpen: statusIsPositive)
                }
                VStack(alignment: .leading, spacing: 7) {
                    campaignBrandLink(item)
                    intakeStatusBadge(displayedStatus, isOpen: statusIsPositive)
                }
            }

            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 12) {
                    titleAndMetadata
                    if let imageURL = item.shopImageURL {
                        HStack {
                            Spacer(minLength: 0)
                            shopArtwork(imageURL, brandName: card.brand_display_name)
                        }
                    }
                }
            } else {
                HStack(alignment: .top, spacing: 14) {
                    titleAndMetadata
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if let imageURL = item.shopImageURL {
                        shopArtwork(imageURL, brandName: card.brand_display_name)
                    }
                }
            }

            VStack(alignment: .leading, spacing: 4) {
                Text("Compensation")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(muted)
                if let flatFee {
                    if dynamicTypeSize.isAccessibilitySize {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(flatFee)
                                .font(.system(.title3, design: .rounded, weight: .bold))
                                .foregroundStyle(ink)
                                .fixedSize(horizontal: false, vertical: true)
                            Text("flat fee")
                                .font(.caption.weight(.medium))
                                .foregroundStyle(muted)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    } else {
                        HStack(alignment: .firstTextBaseline, spacing: 7) {
                            Text(flatFee)
                                .font(.system(.title3, design: .rounded, weight: .bold))
                                .foregroundStyle(ink)
                            Text("flat fee")
                                .font(.caption.weight(.medium))
                                .foregroundStyle(muted)
                        }
                    }
                } else {
                    Text(terms.isEmpty ? "Not listed in this brief" : "See campaign terms")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(ink)
                }
                if !terms.isEmpty {
                    Text(terms.joined(separator: " · "))
                        .font(.caption)
                        .foregroundStyle(muted)
                        .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 12)

            if let summary = nonempty(card.deliverables_summary) {
                Text(summary)
                    .font(.subheadline)
                    .foregroundStyle(muted)
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 2)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.top, 8)
            }

            Rectangle()
                .fill(border.opacity(dark ? 0.9 : 0.75))
                .frame(height: 1)
                .padding(.top, 13)

            HStack {
                Spacer(minLength: 0)
                briefButton(for: item, now: now)
            }
            .frame(maxWidth: .infinity)
            .padding(.top, 2)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
    }

    @ViewBuilder private func closingDateLabel(_ date: Date?) -> some View {
        if let date {
            Text("Apply by \(date.formatted(date: .abbreviated, time: .shortened))")
                .font(.caption.weight(.medium))
                .foregroundStyle(muted)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func shopArtwork(_ imageURL: URL, brandName: String) -> some View {
        AsyncImage(url: imageURL) { phase in
            ZStack {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(dark ? CosignTheme.darkSoftSurface : CosignTheme.lavenderWash)
                switch phase {
                case .success(let image):
                    image.resizable().scaledToFill()
                case .failure:
                    ZStack {
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .fill(LinearGradient(
                                colors: [
                                    CosignTheme.selectionAccent(isDark: dark).opacity(dark ? 0.22 : 0.12),
                                    CosignTheme.lavenderWash.opacity(dark ? 0.12 : 0.72)
                                ],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            ))
                        CosignMarkArtwork(size: 42)
                            .shadow(color: CosignTheme.purple.opacity(0.12), radius: 8, x: 0, y: 3)
                    }
                    .accessibilityHidden(true)
                case .empty:
                    ProgressView().tint(CosignTheme.selectionAccent(isDark: dark))
                        .accessibilityHidden(true)
                @unknown default:
                    CosignMarkArtwork(size: 42)
                        .accessibilityHidden(true)
                }
            }
            .frame(width: 86, height: 96)
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(border, lineWidth: 1))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(imageAccessibilityLabel(for: phase, brandName: brandName))
        }
    }

    private func imageAccessibilityLabel(for phase: AsyncImagePhase, brandName: String) -> String {
        switch phase {
        case .success:
            "Product image for \(brandName)'s campaign"
        case .empty:
            "Loading product image for \(brandName)'s campaign"
        case .failure:
            "Product image unavailable"
        @unknown default:
            "Product image unavailable"
        }
    }

    private func campaignBrandLink(_ item: CardItem) -> some View {
        NavigationLink {
            PublishedProfileView(handle: item.card.brand_handle)
        } label: {
            HStack(spacing: 9) {
                avatar(item)
                Text(item.card.brand_display_name)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(ink)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(minHeight: 44, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint("Opens the Brand profile")
    }

    private func intakeStatusBadge(_ status: String, isOpen: Bool) -> some View {
        HStack(spacing: 6) {
            Circle()
                .fill(isOpen
                    ? (dark ? CosignTheme.darkSuccessInk : CosignTheme.successInk)
                    : muted)
                .frame(width: 6, height: 6)
                .accessibilityHidden(true)
            Text(status)
                .font(.caption.weight(.semibold))
                .foregroundStyle(isOpen
                    ? (dark ? CosignTheme.darkSuccessInk : CosignTheme.successInk)
                    : muted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 10)
        .frame(minHeight: 30)
        .background(isOpen
            ? (dark ? CosignTheme.darkSuccessInk.opacity(0.13) : CosignTheme.successSurface)
            : CosignTheme.softSurface, in: Capsule())
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Application status: \(status)")
    }

    private func briefButton(for item: CardItem, now: Date) -> some View {
        let card = item.card
        let title = nonempty(card.title) ?? card.brand_display_name
        let open = CampaignIntakePresentation.isOpen(
            card.application_intake,
            closesAt: card.applications_close_at,
            now: now
        )
        let hasApplication = !readOnly && item.applicationStatusChecked && item.applicationStatus != nil
        let startsApplication = !readOnly && item.applicationStatusChecked && item.applicationStatus == nil && open
        let buttonTitle = readOnly ? "View details" : hasApplication ? "View application" : startsApplication ? "Apply" : "View brief"
        return Button {
            let selection = CampaignSelection(
                id: card.campaign_id,
                publishedVersion: card.published_version,
                startsApplication: startsApplication
            )
            if readOnly {
                selectedReadOnlyCampaign = selection
            } else {
                selectedCampaign = selection
            }
        } label: {
            HStack(spacing: 6) {
                Text(buttonTitle)
                Image(systemName: "arrow.right")
                    .font(.caption.weight(.semibold))
                    .accessibilityHidden(true)
            }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(startsApplication
                ? CosignTheme.primaryActionForeground(isEnabled: true, isDark: dark)
                : CosignTheme.selectionAccent(isDark: dark))
            .frame(minHeight: 44)
            .padding(.horizontal, startsApplication ? 15 : 0)
            .background(startsApplication ? CosignTheme.purple : .clear, in: Capsule())
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(readOnly ? "View details for \(title)" : hasApplication ? "View application for \(title)" : startsApplication ? "Apply to \(title)" : "View brief for \(title)")
        .accessibilityHint(readOnly
            ? "Opens the published campaign details in read-only mode."
            : hasApplication
            ? "Opens your existing application and its current status."
            : startsApplication
            ? "Opens the application form. The complete brief is available in the form."
            : "Opens campaign details.")
        .accessibilityIdentifier("creator-board.campaign-\(card.campaign_id.uuidString.lowercased())")
    }

    private func nonempty(_ value: String?) -> String? {
        guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty else { return nil }
        return trimmed
    }

    private func avatar(_ item: CardItem) -> some View {
        ZStack {
            Circle().fill(CosignTheme.lavenderWash)
            if let url = item.brandAvatarURL {
                AsyncImage(url: url) { image in
                    image.resizable().scaledToFill()
                } placeholder: {
                    Text(String(item.card.brand_display_name.prefix(1)).uppercased())
                }
            } else {
                Text(String(item.card.brand_display_name.prefix(1)).uppercased())
            }
        }
        .frame(width: 36, height: 36)
        .clipShape(Circle())
        .foregroundStyle(CosignTheme.purple)
        .accessibilityHidden(true)
    }

    @MainActor private func submitSearch() async {
        let value = searchDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard value.count <= 80 else {
            searchError = "Search is limited to 80 characters."
            return
        }
        searchError = nil
        searchFocused = false
        submittedSearch = value
        await refresh()
    }

    @MainActor private func clearSearchAndFilters() {
        searchDraft = ""
        submittedSearch = ""
        selectedKind = nil
        searchError = nil
        searchFocused = false
        prepareForQueryChange()
        Task { await refresh() }
    }

    @MainActor private func prepareForQueryChange() {
        // Invalidate an older search/page response before the replacement task
        // is scheduled, so it cannot flash results from the previous filters.
        generation += 1
        cards = []
        cursor = nil
        loading = true
        failed = false
        refreshingExistingResults = false
        refreshFailed = false
        loadingMore = false
        moreFailed = false
    }

    @MainActor private func refresh(retainExistingResults: Bool = false) async {
        generation += 1
        let request = generation
        let keepResults = retainExistingResults && !cards.isEmpty && !failed
        refreshingExistingResults = keepResults
        refreshFailed = false
        loading = !keepResults
        failed = false
        loadingMore = false
        moreFailed = false
        if !keepResults {
            cards = []
            cursor = nil
        }
        do {
            let page = try await PublicCampaignCardsService.list(
                kind: selectedKind, search: submittedSearch
            )
            guard request == generation else { return }
            cards = page.cards.map { CardItem(card: $0) }
            cursor = page.nextCursor
            if !initialCampaignOpenAttempted, let initialCampaignID {
                initialCampaignOpenAttempted = true
                if let card = page.cards.first(where: { $0.campaign_id == initialCampaignID }) {
                    selectedCampaign = CampaignSelection(
                        id: card.campaign_id,
                        publishedVersion: card.published_version,
                        startsApplication: false
                    )
                } else {
                    // Widget snapshots can outlive a Board refresh or a campaign
                    // moving off the first page. Load the current public brief by
                    // ID instead of silently dropping the requested destination.
                    let selection = CampaignSelection(
                        id: initialCampaignID,
                        publishedVersion: nil,
                        startsApplication: false
                    )
                    if readOnly {
                        selectedReadOnlyCampaign = selection
                    } else {
                        selectedCampaign = selection
                    }
                }
            }
            if !readOnly, selectedKind == nil, submittedSearch.isEmpty {
                let featured = page.cards.first {
                    CampaignIntakePresentation.isOpen(
                        $0.application_intake,
                        closesAt: $0.applications_close_at,
                        now: .now
                    )
                }
                CreatorCampaignWidgetTimelineBridge.update(featured: featured)
            }
            loading = false
            refreshingExistingResults = false
            refreshFailed = false
            if !readOnly {
                let statusRequest = applicationStatusGeneration
                Task {
                    await loadApplicationStatuses(
                        for: page.cards, generation: request,
                        statusGeneration: statusRequest
                    )
                }
            }
            await loadMedia(for: page.cards, generation: request)
        } catch {
            guard request == generation else { return }
            refreshingExistingResults = false
            if Task.isCancelled || error is CancellationError {
                // A route transition or foreground change can cancel a read.
                // Keep the retryable loading state for an initial load, and
                // preserve the visible results for a pull refresh without
                // presenting cancellation as a network failure.
                loading = !keepResults
                refreshFailed = false
                failed = false
            } else {
                loading = false
                if keepResults {
                    refreshFailed = true
                } else {
                    failed = true
                }
            }
        }
        await flushPendingApplicationStatusRefresh()
    }

    @MainActor private func loadMore() async {
        guard CreatorBoardPaginationPolicy.canLoadMore(
            hasNextPage: cursor != nil,
            isLoading: loading,
            isRefreshing: refreshingExistingResults,
            isLoadingMore: loadingMore
        ), let cursor else { return }
        let request = generation
        loadingMore = true
        moreFailed = false
        do {
            let page = try await PublicCampaignCardsService.list(
                kind: selectedKind, search: submittedSearch, before: cursor
            )
            guard request == generation else { return }
            let existingCampaignIDs = Set(cards.map { $0.card.campaign_id })
            let newPageCards = page.cards.filter { !existingCampaignIDs.contains($0.campaign_id) }
            let newItems = newPageCards.map { CardItem(card: $0) }
            cards = CreatorBoardPaginationPolicy.appendingUnique(
                existing: cards,
                incoming: newItems,
                id: { $0.card.campaign_id }
            )
            self.cursor = page.nextCursor
            loadingMore = false
            if !readOnly {
                let statusRequest = applicationStatusGeneration
                Task {
                    await loadApplicationStatuses(
                        for: newPageCards, generation: request,
                        statusGeneration: statusRequest
                    )
                }
            }
            await loadMedia(for: newPageCards, generation: request)
        } catch {
            guard request == generation else { return }
            loadingMore = false
            moreFailed = true
        }
        await flushPendingApplicationStatusRefresh()
    }

    @MainActor private func loadApplicationStatuses(
        for newCards: [PublicCampaignCard], generation request: Int,
        statusGeneration statusRequest: Int
    ) async {
        guard !newCards.isEmpty else { return }
        do {
            let client = try CosignBackend.client
            let ownerID = try await client.auth.session.user.id
            guard request == generation,
                  statusRequest == applicationStatusGeneration else { return }
            adoptApplicationStatusOwner(ownerID)
            let acceptedStatusRequest = applicationStatusGeneration
            do {
                let statuses = try await CampaignApplicationService.applicationStatuses(
                    for: newCards,
                    expectedOwnerID: ownerID
                )
                let currentOwnerID = try? await client.auth.session.user.id
                guard request == generation,
                      acceptedStatusRequest == applicationStatusGeneration,
                      currentOwnerID == ownerID,
                      applicationStatusOwnerID == ownerID else { return }
                let byCampaign = Dictionary(uniqueKeysWithValues: statuses.map { ($0.campaign_id, $0) })
                for card in newCards {
                    guard let index = cards.firstIndex(where: {
                        $0.card.campaign_id == card.campaign_id
                            && $0.card.published_version == card.published_version
                    }) else { continue }
                    cards[index].applicationStatus = byCampaign[card.campaign_id]?.application_state
                    cards[index].applicationStatusChecked = true
                    cards[index].applicationStatusFailed = false
                }
            } catch {
                guard request == generation,
                      acceptedStatusRequest == applicationStatusGeneration,
                      applicationStatusOwnerID == ownerID else { return }
                for card in newCards {
                    guard let index = cards.firstIndex(where: {
                        $0.card.campaign_id == card.campaign_id
                            && $0.card.published_version == card.published_version
                    }) else { continue }
                    cards[index].applicationStatusFailed = true
                }
            }
        } catch {
            // This is only a generic availability state, never a private
            // application result. A current generation check keeps an older
            // search or account from annotating newer cards.
            guard request == generation,
                  statusRequest == applicationStatusGeneration else { return }
            for card in newCards {
                guard let index = cards.firstIndex(where: {
                    $0.card.campaign_id == card.campaign_id
                        && $0.card.published_version == card.published_version
                }) else { continue }
                cards[index].applicationStatusFailed = true
            }
        }
    }

    @MainActor private func refreshApplicationStatuses() async {
        guard !readOnly, !cards.isEmpty else { return }
        guard !refreshingApplicationStatuses else {
            realtimeRefreshPending = true
            return
        }
        refreshingApplicationStatuses = true
        defer {
            refreshingApplicationStatuses = false
            if realtimeRefreshPending { scheduleRealtimeApplicationStatusRefresh() }
        }
        let request = generation
        let statusGenerationAtStart = applicationStatusGeneration
        guard let client = try? CosignBackend.client,
              let ownerID = try? await client.auth.session.user.id else {
            guard request == generation,
                  statusGenerationAtStart == applicationStatusGeneration else { return }
            clearApplicationStatuses(for: nil)
            for index in cards.indices {
                cards[index].applicationStatusFailed = true
            }
            return
        }
        guard request == generation else { return }
        adoptApplicationStatusOwner(ownerID)
        applicationStatusGeneration += 1
        let statusRequest = applicationStatusGeneration
        let visibleCards = cards.map(\.card)
        // The owner-scoped batch endpoint caps a lookup at 50 campaigns.
        // Keep large, paginated Board sessions within that contract too.
        for start in stride(from: 0, to: visibleCards.count, by: 50) {
            guard request == generation,
                  statusRequest == applicationStatusGeneration else { return }
            let end = min(start + 50, visibleCards.count)
            await loadApplicationStatuses(
                for: Array(visibleCards[start..<end]),
                generation: request,
                statusGeneration: statusRequest
            )
        }
        let currentOwnerID = try? await client.auth.session.user.id
        if currentOwnerID != ownerID { clearApplicationStatuses(for: currentOwnerID) }
    }

    @MainActor private func refreshApplicationStatusesWhileActive() async {
        defer {
            realtimeDebounceTask?.cancel()
            realtimeDebounceTask = nil
            realtimeRefreshPending = false
        }
        guard CreatorBoardApplicationStatusRealtimePolicy.shouldListen(
            isSceneActive: scenePhase == .active,
            isCancelled: Task.isCancelled,
            isReadOnly: readOnly
        ) else { return }

        await refreshApplicationStatuses()
        while CreatorBoardApplicationStatusRealtimePolicy.shouldListen(
            isSceneActive: scenePhase == .active,
            isCancelled: Task.isCancelled,
            isReadOnly: readOnly
        ) {
            do {
                let client = try CosignBackend.client
                let ownerID = try await client.auth.session.user.id
                guard applicationStatusOwnerID == ownerID else {
                    adoptApplicationStatusOwner(ownerID)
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
                        guard CreatorBoardApplicationStatusRealtimePolicy.shouldListen(
                            isSceneActive: scenePhase == .active,
                            isCancelled: Task.isCancelled,
                            isReadOnly: readOnly
                        ) else { break }
                        if case .subscribed = status {
                            if hasSubscribed {
                                let currentOwnerID = try? await client.auth.session.user.id
                                guard currentOwnerID == ownerID else {
                                    adoptApplicationStatusOwner(currentOwnerID)
                                    break
                                }
                                scheduleRealtimeApplicationStatusRefresh()
                            } else {
                                hasSubscribed = true
                            }
                            continue
                        }

                        guard case .unsubscribed = status, hasSubscribed else { continue }
                        do {
                            try await Task.sleep(
                                nanoseconds: CreatorBoardApplicationStatusRealtimePolicy.reconnectGraceNanoseconds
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
                        guard CreatorBoardApplicationStatusRealtimePolicy.shouldReplaceUnsubscribedChannel(
                            hasSubscribed: hasSubscribed,
                            isStillUnsubscribed: stillUnsubscribed,
                            isSceneActive: scenePhase == .active,
                            isCancelled: Task.isCancelled,
                            isReadOnly: readOnly
                        ), applicationStatusOwnerID == ownerID else { continue }
                        let currentOwnerID = try? await client.auth.session.user.id
                        guard currentOwnerID == ownerID else {
                            adoptApplicationStatusOwner(currentOwnerID)
                            break
                        }

                        await client.removeChannel(channel)
                        realtimeConnectionGeneration += 1
                        return
                    }
                }

                do {
                    try await channel.subscribeWithError()
                    guard CreatorBoardApplicationStatusRealtimePolicy.shouldListen(
                        isSceneActive: scenePhase == .active,
                        isCancelled: Task.isCancelled,
                        isReadOnly: readOnly
                    ) else {
                        reconnectTask.cancel()
                        await client.removeChannel(channel)
                        return
                    }
                    // Close the gap between the last status read and joining
                    // Realtime so a recent Brand decision is reflected.
                    await refreshApplicationStatuses()
                    let fallbackRefreshTask = Task { @MainActor in
                        while CreatorBoardApplicationStatusRealtimePolicy.shouldListen(
                            isSceneActive: scenePhase == .active,
                            isCancelled: Task.isCancelled,
                            isReadOnly: readOnly
                        ) {
                            do {
                                try await Task.sleep(
                                    nanoseconds: CreatorBoardApplicationStatusRealtimePolicy.fallbackRefreshIntervalNanoseconds
                                )
                            } catch {
                                return
                            }
                            guard !Task.isCancelled else { return }
                            let currentOwnerID = try? await client.auth.session.user.id
                            guard currentOwnerID == ownerID else {
                                adoptApplicationStatusOwner(currentOwnerID)
                                return
                            }
                            scheduleRealtimeApplicationStatusRefresh()
                        }
                    }
                    for await _ in updates {
                        guard CreatorBoardApplicationStatusRealtimePolicy.shouldListen(
                            isSceneActive: scenePhase == .active,
                            isCancelled: Task.isCancelled,
                            isReadOnly: readOnly
                        ) else { break }
                        let currentOwnerID = try? await client.auth.session.user.id
                        guard currentOwnerID == ownerID else {
                            adoptApplicationStatusOwner(currentOwnerID)
                            break
                        }
                        scheduleRealtimeApplicationStatusRefresh()
                    }
                    fallbackRefreshTask.cancel()
                } catch {
                    // Keep the Board usable when Realtime is unavailable.
                }
                reconnectTask.cancel()
                await client.removeChannel(channel)
            } catch {
                // Authentication or channel setup may recover on retry.
            }

            guard await waitForApplicationStatusRealtimeRetry() else { return }
            await refreshApplicationStatuses()
        }
    }

    @MainActor private func scheduleRealtimeApplicationStatusRefresh() {
        realtimeRefreshPending = true
        realtimeDebounceTask?.cancel()
        realtimeDebounceTask = Task { @MainActor in
            do {
                try await Task.sleep(
                    nanoseconds: CreatorBoardApplicationStatusRealtimePolicy.invalidationDebounceNanoseconds
                )
            } catch {
                return
            }
            guard !Task.isCancelled else { return }
            await flushPendingApplicationStatusRefresh()
        }
    }

    @MainActor private func flushPendingApplicationStatusRefresh() async {
        guard realtimeRefreshPending,
              CreatorBoardApplicationStatusRealtimePolicy.canRefresh(
                isSceneActive: scenePhase == .active,
                isCancelled: Task.isCancelled,
                isReadOnly: readOnly,
                isLoading: loading,
                isRefreshing: refreshingExistingResults,
                isLoadingMore: loadingMore,
                isRefreshingStatuses: refreshingApplicationStatuses
              ) else { return }
        realtimeRefreshPending = false
        realtimeDebounceTask = nil
        await refreshApplicationStatuses()
    }

    @MainActor private func waitForApplicationStatusRealtimeRetry() async -> Bool {
        do {
            try await Task.sleep(
                nanoseconds: CreatorBoardApplicationStatusRealtimePolicy.reconnectIntervalNanoseconds
            )
        } catch {
            return false
        }
        return CreatorBoardApplicationStatusRealtimePolicy.shouldListen(
            isSceneActive: scenePhase == .active,
            isCancelled: Task.isCancelled,
            isReadOnly: readOnly
        )
    }

    @MainActor private func watchApplicationStatusAuthChanges() async {
        guard !readOnly, let client = try? CosignBackend.client else { return }
        let initialOwnerID = try? await client.auth.session.user.id
        if applicationStatusOwnerID == nil { adoptApplicationStatusOwner(initialOwnerID) }
        for await (event, session) in client.auth.authStateChanges {
            guard !Task.isCancelled else { return }
            let nextOwnerID = session?.user.id
            if event == .initialSession {
                if applicationStatusOwnerID == nil { adoptApplicationStatusOwner(nextOwnerID) }
                continue
            }
            guard nextOwnerID != applicationStatusOwnerID else { continue }
            clearApplicationStatuses(for: nextOwnerID)
        }
    }

    @MainActor private func adoptApplicationStatusOwner(_ ownerID: UUID?) {
        guard applicationStatusOwnerID != ownerID else { return }
        clearApplicationStatuses(for: ownerID)
    }

    @MainActor private func clearApplicationStatuses(for ownerID: UUID?) {
        let didChangeOwner = applicationStatusOwnerID != ownerID
        applicationStatusOwnerID = ownerID
        applicationStatusGeneration += 1
        for index in cards.indices {
            cards[index].applicationStatus = nil
            cards[index].applicationStatusChecked = false
            cards[index].applicationStatusFailed = false
        }
        if didChangeOwner { realtimeConnectionGeneration += 1 }
    }

    @MainActor private func loadMedia(for newCards: [PublicCampaignCard], generation request: Int) async {
        guard !newCards.isEmpty else { return }
        await withTaskGroup(of: (UUID, PublicCampaignCardMedia).self) { group in
            var nextCardIndex = 0
            let initialCount = min(Self.mediaRequestConcurrencyLimit, newCards.count)
            for card in newCards.prefix(initialCount) {
                group.addTask {
                    (card.campaign_id, await PublicCampaignCardsService.media(for: card))
                }
                nextCardIndex += 1
            }

            while let (campaignID, media) = await group.next() {
                guard request == generation else {
                    group.cancelAll()
                    return
                }
                if let index = cards.firstIndex(where: { $0.id == campaignID }) {
                    cards[index].brandAvatarURL = media.brandAvatarURL
                    cards[index].shopImageURL = media.shopImageURL
                }
                guard nextCardIndex < newCards.count else { continue }
                let card = newCards[nextCardIndex]
                nextCardIndex += 1
                group.addTask {
                    (card.campaign_id, await PublicCampaignCardsService.media(for: card))
                }
            }
        }
    }

    private func label(for kind: CosignCampaignType) -> String {
        switch kind {
        case .tiktokShop: "TikTok Shop"
        case .ugc: "UGC"
        case .metaAds: "Meta Ads"
        }
    }

    private func campaignTypeSymbol(for kind: CosignCampaignType) -> String {
        switch kind {
        case .tiktokShop: "bag"
        case .ugc: "video"
        case .metaAds: "megaphone"
        }
    }

    private func accent(for kind: CosignCampaignType) -> Color {
        switch kind {
        case .tiktokShop: CosignTheme.purple
        case .ugc: Color(red: 0.61, green: 0.28, blue: 0.49)
        case .metaAds: Color(red: 0.21, green: 0.42, blue: 0.53)
        }
    }

    private func flatFeeSummary(_ card: PublicCampaignCard) -> String? {
        if let minor = card.flat_pay_minor, minor >= 0,
           let currency = card.currency_code, currency.count == 3 {
            let formatter = NumberFormatter()
            formatter.numberStyle = .currency
            formatter.currencyCode = currency
            let divisor = pow(10.0, Double(formatter.maximumFractionDigits))
            return formatter.string(from: NSNumber(value: Double(minor) / divisor))
        }
        return nil
    }

    private func additionalTerms(_ card: PublicCampaignCard) -> [String] {
        [
            ("Commission", card.commission_terms),
            ("Product", card.product_terms),
            ("Reimbursement", card.reimbursement_terms)
        ]
        .compactMap { label, value in
            nonempty(value).map { "\(label): \($0)" }
        }
    }
}

/// Public brief reader used while a Creator profile is still in draft.
/// This view only calls the public campaign detail RPC and exposes no action
/// that can create or change an application.
private struct CreatorReadOnlyCampaignBriefView: View {
    let campaignID: UUID
    let expectedPublishedVersion: Int?
    let onContinueSetup: (() -> Void)?

    @Environment(\.colorScheme) private var colorScheme
    @State private var detail: PublicCampaignDetail?
    @State private var media = PublicCampaignDetailMedia(brandAvatarURL: nil, shopImageURLs: [])
    @State private var loading = true
    @State private var failed = false
    @State private var generation = 0

    private var dark: Bool { colorScheme == .dark }
    private var ink: Color { dark ? CosignTheme.darkInk : CosignTheme.ink }
    private var muted: Color { dark ? CosignTheme.darkMuted : CosignTheme.muted }
    private var surface: Color { dark ? CosignTheme.darkSurface : CosignTheme.softSurface }
    private var border: Color { dark ? CosignTheme.darkSoftBorder : CosignTheme.softBorder }

    var body: some View {
        ZStack {
            CosignWorkspaceBackground(isDark: dark)
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if loading {
                        statePanel("Loading campaign details…", symbol: "doc.text")
                    } else if failed {
                        statePanel("Campaign details couldn’t load.", symbol: "wifi.slash")
                        Button { Task { await refresh() } } label: {
                            Label("Try again", systemImage: "arrow.clockwise")
                                .font(.headline.weight(.semibold))
                                .frame(maxWidth: .infinity, minHeight: 48)
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(CosignTheme.purple)
                        .accessibilityIdentifier("creator-board.read-only.retry")
                    } else if let detail {
                        briefContent(detail)
                    } else {
                        statePanel("This campaign is no longer available.", symbol: "doc.text.magnifyingglass")
                    }
                }
                .frame(maxWidth: CosignTheme.workspaceContentMaxWidth, alignment: .leading)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, CosignTheme.mobileContentInset)
                .padding(.top, 18)
                .padding(.bottom, 32)
            }
            .scrollIndicators(.hidden)
        }
        .navigationTitle("Campaign")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .task(id: "\(campaignID.uuidString):\(expectedPublishedVersion.map(String.init) ?? "latest")") {
            await refresh()
        }
    }

    @ViewBuilder private func briefContent(_ detail: PublicCampaignDetail) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 11) {
                brandAvatar(detail)
                VStack(alignment: .leading, spacing: 2) {
                    Text(detail.brand_display_name)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(ink)
                    Text("@\(detail.brand_handle) · \(campaignTypeLabel(detail.campaign_type))")
                        .font(.caption)
                        .foregroundStyle(muted)
                }
            }
            Text(nonempty(detail.title) ?? detail.brand_display_name)
                .font(.system(.largeTitle, design: .rounded, weight: .bold))
                .foregroundStyle(ink)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 4)
            if let deadline = deadlineLabel(detail.due_at) {
                Label("Due \(deadline)", systemImage: "calendar")
                    .font(.subheadline)
                    .foregroundStyle(muted)
                    .padding(.top, 2)
            }
        }
        .accessibilityElement(children: .contain)

        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "lock.circle.fill")
                    .foregroundStyle(CosignTheme.purple)
                    .accessibilityHidden(true)
                Text("Campaign actions unlock after profile setup and account verification.")
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let onContinueSetup {
                Button(action: onContinueSetup) {
                    Label("Continue setup", systemImage: "arrow.right")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.borderedProminent)
                .tint(CosignTheme.purple)
                .accessibilityHint("Closes the campaign preview and returns to Creator setup.")
                .accessibilityIdentifier("creator-board.read-only.continue-setup")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(13)
        .background(detailContentSurface(cornerRadius: 16))
        .overlay {
            let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
            if dark {
                shape.strokeBorder(border, lineWidth: 1)
            } else {
                shape.strokeBorder(CosignTheme.contentGlassBorder, lineWidth: 1)
            }
        }
        .accessibilityIdentifier("creator-board.read-only.access-gate")

        if let brief = nonempty(detail.brief) {
            section("Campaign brief") {
                Text(brief).font(.body).foregroundStyle(ink)
            }
        }

        if detail.campaign_type == .metaAds, let goal = nonempty(detail.requirements) {
            section("Campaign goal") {
                Text(goal)
                    .font(.subheadline)
                    .foregroundStyle(ink)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }

        if nonempty(detail.deliverables_summary) != nil || !detail.deliverable_items.isEmpty {
            section("Deliverables") {
                if let summary = nonempty(detail.deliverables_summary) {
                    Text(summary).font(.subheadline).foregroundStyle(muted)
                }
                ForEach(Array(detail.deliverable_items.enumerated()), id: \.element.id) { index, item in
                    HStack(alignment: .top, spacing: 12) {
                        Text(String(format: "%02d", index + 1))
                            .font(.caption.weight(.bold).monospacedDigit())
                            .foregroundStyle(CosignTheme.purple)
                            .frame(width: 30, height: 30)
                            .background(CosignTheme.purple.opacity(0.1), in: Circle())
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(item.title).font(.subheadline.weight(.semibold)).foregroundStyle(ink)
                            if let instructions = nonempty(item.instructions) {
                                Text(instructions).font(.footnote).foregroundStyle(muted)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .padding(.vertical, 5)
                }
            }
        }

        let campaignRequirements = detail.campaign_type == .metaAds ? nil : detail.requirements
        if nonempty(campaignRequirements) != nil || nonempty(detail.account_requirements) != nil
            || !(detail.required_two_account_platforms ?? []).isEmpty {
            section(detail.campaign_type == .metaAds ? "Creator requirements" : "Requirements") {
                fact("Campaign", campaignRequirements)
                fact(detail.campaign_type == .metaAds ? "Account requirements" : "Accounts", detail.account_requirements)
                if let platforms = detail.required_two_account_platforms, !platforms.isEmpty {
                    fact("Verified accounts", platforms.map { "two \(platformLabel($0)) accounts" }.joined(separator: " · "))
                }
            }
        }

        section("Compensation") {
            fact("Flat fee", money(detail.flat_pay_minor, detail.currency_code))
            fact("Commission", detail.commission_terms)
            fact("Product", detail.product_terms)
            fact("Reimbursement", detail.reimbursement_terms)
            fact("Usage rights", detail.rights_summary)
            if detail.flat_pay_minor == nil && [detail.commission_terms, detail.product_terms, detail.reimbursement_terms].allSatisfy({ nonempty($0) == nil }) {
                Text("No compensation terms are listed in this brief.")
                    .font(.subheadline).foregroundStyle(muted)
            }
        }

        campaignSpecificDetails(detail)

        if !media.shopImageURLs.isEmpty {
            section("Product") {
                if let name = nonempty(detail.shop?.product_name) {
                    Text(name).font(.subheadline.weight(.semibold)).foregroundStyle(ink)
                }
                ScrollView(.horizontal) {
                    HStack(spacing: 10) {
                        ForEach(Array(media.shopImageURLs.enumerated()), id: \.offset) { index, url in
                            AsyncImage(url: url) { image in
                                image.resizable().scaledToFill()
                            } placeholder: {
                                RoundedRectangle(cornerRadius: 14).fill(border)
                            }
                            .frame(width: 210, height: 164)
                            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                            .accessibilityLabel("Product image \(index + 1)")
                        }
                    }
                }
                .scrollIndicators(.hidden)
            }
        }
    }

    @ViewBuilder private func campaignSpecificDetails(_ detail: PublicCampaignDetail) -> some View {
        switch detail.campaign_type {
        case .tiktokShop:
            if let url = safeExternalURL(detail.shop?.shop_product_url) {
                Link("View product", destination: url)
                    .foregroundStyle(CosignTheme.purple)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
            }
            if let url = safeExternalURL(detail.shop?.product_video_url) {
                Link("View product video", destination: url)
                    .foregroundStyle(CosignTheme.purple)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
            }
        case .ugc:
            if let ugc = detail.ugc {
                section("UGC details") {
                    fact("Posting model", ugc.posting_model)
                    fact("Platform", ugc.required_platform)
                    if let rounds = ugc.revision_rounds { fact("Revisions", "\(rounds) rounds") }
                    fact("Usage terms", ugc.usage_terms)
                }
            }
        case .metaAds:
            if let ads = detail.meta_ads {
                section("Meta Ads details") {
                    fact("Creative scope", ads.creative_scope)
                    fact("Planned ad budget", money(ads.planned_ad_budget_minor, ads.ad_budget_currency_code))
                    fact("Usage terms", ads.usage_terms)
                }
            }
        }
    }

    private func brandAvatar(_ detail: PublicCampaignDetail) -> some View {
        ZStack {
            Circle().fill(dark ? CosignTheme.darkSoftSurface : CosignTheme.lavenderWash)
            if let url = media.brandAvatarURL {
                AsyncImage(url: url) { image in image.resizable().scaledToFill() } placeholder: {
                    Text(String(detail.brand_display_name.prefix(1)).uppercased())
                }
            } else {
                Text(String(detail.brand_display_name.prefix(1)).uppercased())
                    .font(.headline.weight(.bold)).foregroundStyle(CosignTheme.purple)
            }
        }
        .frame(width: 42, height: 42)
        .clipShape(Circle())
        .accessibilityHidden(true)
    }

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 11) {
            Text(title).font(.headline.weight(.semibold)).foregroundStyle(ink)
                .accessibilityAddTraits(.isHeader)
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(detailContentSurface(cornerRadius: 20))
        .overlay {
            let shape = RoundedRectangle(cornerRadius: 20, style: .continuous)
            if dark {
                shape.strokeBorder(border, lineWidth: 1)
            } else {
                shape.strokeBorder(CosignTheme.contentGlassBorder, lineWidth: 1)
            }
        }
    }

    @ViewBuilder private func fact(_ title: String, _ value: String?) -> some View {
        if let value = nonempty(value) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.caption.weight(.semibold)).foregroundStyle(muted)
                Text(value).font(.subheadline).foregroundStyle(ink).fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func statePanel(_ message: String, symbol: String) -> some View {
        Label(message, systemImage: symbol)
            .font(.subheadline.weight(.medium))
            .foregroundStyle(muted)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
            .background(detailContentSurface(cornerRadius: 16))
            .overlay {
                let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
                if dark {
                    shape.strokeBorder(border, lineWidth: 1)
                } else {
                    shape.strokeBorder(CosignTheme.contentGlassBorder, lineWidth: 1)
                }
            }
    }

    @ViewBuilder private func detailContentSurface(cornerRadius: CGFloat) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        if dark {
            shape.fill(surface)
        } else {
            shape.fill(CosignTheme.contentGlassWash)
        }
    }

    @MainActor private func refresh() async {
        generation += 1
        let request = generation
        loading = true
        failed = false
        do {
            guard let result = try await PublicCampaignDetailService.load(
                campaignID: campaignID,
                expectedPublishedVersion: expectedPublishedVersion
            ) else {
                guard request == generation else { return }
                detail = nil
                loading = false
                return
            }
            let resultMedia = await PublicCampaignDetailService.media(for: result)
            guard request == generation else { return }
            detail = result
            media = resultMedia
            loading = false
        } catch {
            guard request == generation else { return }
            failed = true
            loading = false
        }
    }

    private func campaignTypeLabel(_ type: CosignCampaignType) -> String {
        switch type {
        case .tiktokShop: "TikTok Shop"
        case .ugc: "UGC"
        case .metaAds: "Meta Ads"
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

    private func money(_ minor: Int?, _ currency: String?) -> String? {
        guard let minor, minor >= 0, let currency,
              currency.range(of: "^[A-Z]{3}$", options: .regularExpression) != nil else { return nil }
        let formatter = NumberFormatter()
        formatter.numberStyle = .currency
        formatter.currencyCode = currency
        let digits = formatter.maximumFractionDigits
        return formatter.string(from: NSNumber(value: Double(minor) / pow(10, Double(digits))))
    }

    private func deadlineLabel(_ value: String?) -> String? {
        guard let value, let date = PublicCampaignPageRules.timestamp(value) else { return nil }
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .none
        return formatter.string(from: date)
    }

    private func safeExternalURL(_ value: String?) -> URL? {
        guard let value, let url = URL(string: value), url.scheme?.lowercased() == "https",
              url.host != nil else { return nil }
        return url
    }

    private func nonempty(_ value: String?) -> String? {
        guard let value = value?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else { return nil }
        return value
    }
}
