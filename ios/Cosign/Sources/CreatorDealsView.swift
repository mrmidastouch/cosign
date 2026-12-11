import SwiftUI
import StoreKit
import Supabase

private struct CreatorDealsSurface: ViewModifier {
    let isDark: Bool
    let radius: CGFloat

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: radius, style: .continuous)
    }

    func body(content: Content) -> some View {
        content
            .background {
                let plateTint = isDark ? CosignTheme.darkAppearanceAccent : CosignTheme.appearanceAccent
                let plateBase = isDark ? CosignTheme.darkSurface : CosignTheme.lavenderWash
                if isDark {
                    // Glass belongs on the floating navigation. Content
                    // plates use a stable, gently violet fill so they do not
                    // inherit the gray cast of system material.
                    shape.fill(plateBase)
                        .overlay { shape.fill(plateTint.opacity(0.08)) }
                } else {
                    shape.fill(CosignTheme.contentGlassWash)
                }
            }
            .overlay {
                if isDark {
                    shape.strokeBorder(
                        LinearGradient(
                            colors: [plateBorder.opacity(0.34), CosignTheme.darkSoftBorder.opacity(0.9)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: 0.9
                    )
                } else {
                    shape.strokeBorder(CosignTheme.contentGlassBorder, lineWidth: 0.9)
                }
            }
            .shadow(
                color: CosignTheme.selectionAccent(isDark: isDark).opacity(isDark ? 0.045 : 0.025),
                radius: 10,
                x: 0,
                y: 4
            )
    }

    private var plateBorder: Color {
        isDark ? .white : CosignTheme.appearanceAccent
    }
}

private extension View {
    func creatorDealsSurface(isDark: Bool, radius: CGFloat = CosignTheme.cardRadius) -> some View {
        modifier(CreatorDealsSurface(isDark: isDark, radius: radius))
    }
}

enum CreatorDealsPaginationAccessibility {
    static func label(isLoading: Bool, failed: Bool) -> String {
        if isLoading { return "Loading more deals" }
        if failed { return "Retry loading more deals" }
        return "Load more deals"
    }

    static func hint(isLoading: Bool, failed: Bool) -> String {
        if isLoading { return "The next page of deals is loading." }
        if failed { return "Retries the next page of deals." }
        return "Loads the next page of deals."
    }
}

enum CreatorDealsRequestContext {
    static func accepts(ownerID: UUID, currentOwnerID: UUID?, listOwnerID: UUID?) -> Bool {
        ownerID == currentOwnerID && ownerID == listOwnerID
    }

    static func acceptsOutreachResponse(
        ownerID: UUID,
        currentOwnerID: UUID?,
        listOwnerID: UUID?,
        dealID: UUID,
        visibleDealIDs: Set<UUID>
    ) -> Bool {
        accepts(ownerID: ownerID, currentOwnerID: currentOwnerID, listOwnerID: listOwnerID) &&
            visibleDealIDs.contains(dealID)
    }

    static func acceptsOutreachCompletionCleanup(
        ownerID: UUID,
        currentOwnerID: UUID?,
        listOwnerID: UUID?
    ) -> Bool {
        accepts(ownerID: ownerID, currentOwnerID: currentOwnerID, listOwnerID: listOwnerID)
    }
}

enum CreatorDealsRealtimeRefreshPolicy {
    static let invalidationDebounceNanoseconds: UInt64 = 300_000_000
    static let fallbackRefreshIntervalNanoseconds: UInt64 = 15_000_000_000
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

    static func canRefresh(isLoading: Bool, isLoadingMore: Bool, hasPendingResponse: Bool) -> Bool {
        !isLoading && !isLoadingMore && !hasPendingResponse
    }
}

enum CreatorDealsPaymentPresentation {
    static func message(
        stage: CosignDealStage,
        payment: DealPaymentPreflight?,
        isLoading: Bool,
        failed: Bool
    ) -> String? {
        if stage == .brandDispute {
            guard let payment else {
                return "Deal under review; payment actions are paused."
            }
            guard let funding = payment.funding_status else {
                return "Deal under review; payment status is unavailable."
            }
            let pauseNote = "Payment actions are paused during deal review."
            switch funding {
            case .notReceived:
                switch payment.submission_status {
                case .some(.brandReportedSent):
                    return "Historical Brand transfer report; receipt remains unconfirmed. \(pauseNote)"
                case .some(.brandReportedCancelled):
                    return "Historical transfer report withdrawn; receipt remains unconfirmed. \(pauseNote)"
                case .some(.notReported), nil:
                    return "No Cosign payment receipt is recorded. \(pauseNote)"
                }
            case .received:
                return "Payment received; awaiting clearance. \(pauseNote)"
            case .cleared:
                return "Payment cleared. \(pauseNote)"
            case .returned:
                return "Payment returned to the Brand. \(pauseNote)"
            }
        }

        switch stage {
        case .approved, .paymentDue, .paymentInProgress, .completed, .readOnlyArchive:
            break
        case .acceptedOrOutreach, .contractPending, .signedPreStart, .inProgress, .brandDispute:
            return nil
        case .creatorMarkedComplete:
            return "Awaiting Brand review."
        }

        if failed {
            return "Payment status unavailable."
        }
        guard let payment else {
            return isLoading ? "Checking payment status…" : "Payment status unavailable."
        }

        if payment.obligation_id == nil {
            switch payment.reason_code {
            case "unsupported_contract_payment_terms":
                return "Payment schedule can’t be tracked here."
            case "signed_contract_required":
                return "A signed contract is required to track payment."
            case "deal_not_payment_due":
                return stage == .approved
                    ? "Approved. Payment isn’t due yet."
                    : "Payment isn’t due yet."
            default:
                if payment.can_create_obligation || payment.reason_code == "brand_action_required" {
                    return "Waiting for the Brand to record the signed payment obligation."
                }
                return "Signed payment obligation not recorded."
            }
        }

        guard let funding = payment.funding_status else {
            return "Payment status unavailable."
        }
        switch funding {
        case .notReceived:
            switch payment.submission_status {
            case .some(.brandReportedSent):
                return "Historical Brand transfer report; provider hasn’t confirmed receipt."
            case .some(.brandReportedCancelled):
                return "Historical transfer report withdrawn; receipt remains unconfirmed."
            case .some(.notReported), nil:
                return "See the deal’s Payment section for status and available checkout. Keep payment in Cosign."
            }
        case .received:
            return "Payment received; awaiting clearance."
        case .cleared:
            return "Payment cleared."
        case .returned:
            return "Payment returned to the Brand."
        }
    }
}

struct CreatorDealsView: View {
    let onOpenDesk: (() -> Void)?
    let onOpenBoard: (() -> Void)?
    let onOpenCommunity: (() -> Void)?
    let onOpenOffice: (() -> Void)?
    let onOpenTraining: (() -> Void)?
    let onOpenNotifications: (() -> Void)?
    let initialOutreachDealID: UUID?

    init(onOpenDesk: (() -> Void)? = nil, onOpenBoard: (() -> Void)? = nil,
         onOpenCommunity: (() -> Void)? = nil,
         onOpenOffice: (() -> Void)? = nil,
         onOpenTraining: (() -> Void)? = nil,
         onOpenNotifications: (() -> Void)? = nil,
         initialOutreachDealID: UUID? = nil) {
        self.onOpenDesk = onOpenDesk
        self.onOpenBoard = onOpenBoard
        self.onOpenCommunity = onOpenCommunity
        self.onOpenOffice = onOpenOffice
        self.onOpenTraining = onOpenTraining
        self.onOpenNotifications = onOpenNotifications
        self.initialOutreachDealID = initialOutreachDealID
    }

    private struct DealItem: Identifiable {
        var card: CreatorDealCard
        var avatarURL: URL?
        var id: UUID { card.deal_id }
    }

    private struct DealOverviewSnapshot {
        let dueAt: String?
        let workspaceAvailable: Bool
        let deliverables: [DealDeliverable]?
        let workspaceFailed: Bool
        let deliverablesFailed: Bool
        let payment: DealPaymentPreflight?
        let paymentFailed: Bool
        let signedFee: SignedDealFee?
    }

    private struct SignedDealFee {
        let amountMinor: Int64
        let currencyCode: String
    }

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.cosignWorkspaceHeaderIsPresented) private var workspaceHeaderIsPresented
    @Environment(\.requestReview) private var requestReview
    @Environment(\.scenePhase) private var scenePhase
    @State private var items: [DealItem] = []
    @State private var cursor: CreatorDealCursor?
    @State private var loadedPageBoundary: CreatorDealCursor?
    @State private var loading = true
    @State private var failed = false
    @State private var refreshFailed = false
    @State private var loadingMore = false
    @State private var moreFailed = false
    @State private var generation = 0
    @State private var listOwnerID: UUID?
    @State private var responseAttempts: [UUID: CreatorOutreachResponseAttempt] = [:]
    @State private var responseErrors: [UUID: String] = [:]
    @State private var checkedResponses: [UUID: CreatorOutreachResponse] = [:]
    @State private var responseReceiptUnavailable = false
    @State private var responseBusyIDs: Set<UUID> = []
    @State private var responseStoreUnavailable = false
    @State private var declineConfirmationID: UUID?
    @State private var didFocusInitialOutreachDeal = false
    @State private var initialOutreachLoadFailed = false
    @State private var overviewByDealID: [UUID: DealOverviewSnapshot] = [:]
    @State private var overviewLoadingEpochs: [UUID: Int] = [:]
    @State private var overviewEpoch = 0
    @State private var realtimeConnectionGeneration = 0
    @State private var realtimeRefreshPending = false
    @State private var realtimeDebounceTask: Task<Void, Never>?

    private var dark: Bool { colorScheme == .dark }
    private var ink: Color { dark ? CosignTheme.darkInk : CosignTheme.ink }
    private var muted: Color { dark ? CosignTheme.darkMuted : CosignTheme.muted }
    private var accent: Color { CosignTheme.selectionAccent(isDark: dark) }
    private var chatReady: Bool {
        CosignBackend.dealCommunicationEnabled(.creatorConversation)
    }
    private var roomReady: Bool {
        CosignBackend.dealCommunicationEnabled(.creatorRoom)
    }
    private var notificationsReady: Bool {
        CosignBackend.inAppNotificationsEnabled && (CosignBackend.isProduction || (chatReady && roomReady))
    }
    private var realtimeTaskKey: String {
        "\(scenePhase == .active ? "active" : "inactive")-\(realtimeConnectionGeneration)"
    }
    private var workspaceReady: Bool {
        CosignBackend.marketplaceEnabled(.creatorDealBrief)
    }

    var body: some View {
        ZStack {
            (dark ? CosignTheme.darkCanvas : CosignTheme.canvas).ignoresSafeArea()
            RadialGradient(
                colors: [(dark ? CosignTheme.darkAppearanceAccent : CosignTheme.lavenderWash).opacity(dark ? 0.18 : 0.72), .clear],
                center: .topTrailing,
                startRadius: 12,
                endRadius: 460
            )
            .ignoresSafeArea()
            RadialGradient(
                colors: [(dark ? CosignTheme.darkAppearanceAccent : CosignTheme.lavenderWash).opacity(dark ? 0.08 : 0.25), .clear],
                center: .bottomLeading,
                startRadius: 0,
                endRadius: 340
            )
            .ignoresSafeArea()
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        if !workspaceHeaderIsPresented { header }
                        if !workspaceHeaderIsPresented { dealsIntro.padding(.top, 20) }
                        results.padding(.top, 18)
                    }
                    .frame(maxWidth: CosignTheme.workspaceContentMaxWidth, alignment: .leading)
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, CosignTheme.mobileContentInset)
                    .padding(.top, 20)
                    .padding(.bottom, 30)
                }
                .scrollIndicators(.hidden)
                .refreshable { await refresh() }
                .onChange(of: items.map(\.id)) { _, dealIDs in
                    focusInitialOutreachDeal(using: proxy, availableDealIDs: dealIDs)
                }
            }
        }
        .toolbar(.hidden, for: .navigationBar)
        .onAppear {
            guard let analyticsOwnerID = ProductAnalyticsService.currentAuthenticatedActorID else { return }
            Task { await ProductAnalyticsService.recordPageView(.creatorDeals, expectedActorID: analyticsOwnerID) }
        }
        .task(id: realtimeTaskKey) { await refreshWhileActive() }
        .task { await watchAuthChanges() }
        .onDisappear {
            realtimeDebounceTask?.cancel()
            realtimeDebounceTask = nil
            realtimeRefreshPending = false
        }
    }

    private var header: some View {
        HStack(spacing: 14) {
            CosignWordmarkArtwork(isDark: dark, width: 116)
            Spacer()
            if notificationsReady {
                InAppNotificationBellLink(role: .creator, onOpen: onOpenNotifications)
                    .foregroundStyle(ink)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 42, alignment: .leading)
    }

    private var dealsIntro: some View {
        CosignWorkspacePageHeading(title: "Deals", detail: nil, isDark: dark)
    }

    @ViewBuilder private var results: some View {
        if loading && items.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                if initialOutreachLoadFailed { initialOutreachFailureNotice }
                statePanel("Loading your deals…", symbol: "briefcase", isLoading: true)
            }
        } else if failed && items.isEmpty {
            VStack(spacing: 14) {
                if initialOutreachLoadFailed { initialOutreachFailureNotice }
                statePanel("Your deals couldn't load.", symbol: "exclamationmark.triangle.fill")
                Button("Try again") { Task { await refresh() } }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(dark ? CosignTheme.darkCanvas : .white)
                    .frame(maxWidth: .infinity, minHeight: 50)
                    .background(dark ? CosignTheme.darkAppearanceAccent : CosignTheme.purple, in: Capsule())
                    .overlay(Capsule().strokeBorder(dark ? .white.opacity(0.2) : .white.opacity(0.42), lineWidth: 1))
                    .disabled(loading)
                    .accessibilityLabel(loading ? "Loading deals" : "Try loading deals again")
                    .accessibilityHint("Reloads your deals")
            }
        } else if items.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                if initialOutreachLoadFailed { initialOutreachFailureNotice }
                emptyState
            }
        } else {
            VStack(alignment: .leading, spacing: 12) {
                if initialOutreachLoadFailed { initialOutreachFailureNotice }
                LazyVStack(spacing: 0) {
                    if refreshFailed {
                        refreshFailureNotice
                            .padding(.horizontal, 14)
                            .padding(.vertical, 10)
                    }
                    ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                        dealRow(item)
                            .id(item.id)
                        if index < items.count - 1 {
                            Rectangle()
                                .fill((dark ? CosignTheme.darkSoftBorder : CosignTheme.softBorder)
                                    .opacity(dark ? 0.82 : 0.75))
                                .frame(height: 1)
                                .padding(.horizontal, 15)
                                .accessibilityHidden(true)
                        }
                    }
                    if cursor != nil {
                        Button {
                            Task { await loadMore() }
                        } label: {
                            HStack(spacing: 8) {
                                if loadingMore {
                                    ProgressView().tint(accent).accessibilityHidden(true)
                                }
                                Text(loadingMore ? "Loading more…" :
                                     moreFailed ? "Retry loading more" : "Load more")
                            }
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(accent)
                            .frame(maxWidth: .infinity, minHeight: 48)
                            .background(CosignTheme.selectionSurface(isDark: dark), in: Capsule())
                            .overlay(Capsule().strokeBorder(CosignTheme.controlBorder(isDark: dark), lineWidth: 1))
                        }
                        .disabled(loading || loadingMore)
                        .accessibilityIdentifier("creator.deals.load-more")
                        .accessibilityLabel(CreatorDealsPaginationAccessibility.label(
                            isLoading: loadingMore, failed: moreFailed
                        ))
                        .accessibilityHint(CreatorDealsPaginationAccessibility.hint(
                            isLoading: loadingMore, failed: moreFailed
                        ))
                    }
                }
                .creatorDealsSurface(isDark: dark, radius: CosignTheme.cardRadius)
            }
        }
    }

    private var initialOutreachFailureNotice: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text("This invitation couldn’t be opened. Your other deals are still available.")
                .font(.footnote.weight(.medium))
                .foregroundStyle(muted)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 4)
            Button("Retry") { Task { await refresh() } }
                .font(.footnote.weight(.semibold))
                .foregroundStyle(accent)
                .disabled(loading)
        }
        .padding(CosignTheme.cardPadding)
        .background(CosignTheme.selectionSurface(isDark: dark), in: RoundedRectangle(cornerRadius: CosignTheme.cardRadius, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: CosignTheme.cardRadius, style: .continuous).strokeBorder(CosignTheme.controlBorder(isDark: dark), lineWidth: 1))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("creator.deals.outreach-load-retry")
    }

    private func focusInitialOutreachDeal(
        using proxy: ScrollViewProxy,
        availableDealIDs: [UUID]
    ) {
        guard !didFocusInitialOutreachDeal,
              let initialOutreachDealID,
              availableDealIDs.contains(initialOutreachDealID) else { return }
        didFocusInitialOutreachDeal = true
        withAnimation(.easeInOut(duration: 0.24)) {
            proxy.scrollTo(initialOutreachDealID, anchor: .top)
        }
    }

    private var refreshFailureNotice: some View {
        Button {
            Task { await refresh() }
        } label: {
            HStack(spacing: 9) {
                Image(systemName: "arrow.clockwise")
                    .font(.caption.weight(.semibold))
                    .accessibilityHidden(true)
                Text("Couldn’t refresh your deals.")
                    .font(.footnote.weight(.medium))
                Spacer(minLength: 4)
                Text("Retry")
                    .font(.footnote.weight(.semibold))
            }
            .foregroundStyle(dark ? CosignTheme.darkWarningInk : CosignTheme.warningInk)
            .padding(.horizontal, 14)
            .frame(maxWidth: .infinity, minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Couldn’t refresh your deals. Retry.")
        .accessibilityHint("Reloads the deal list")
    }

    private var emptyState: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("No deals yet")
                .font(.headline.weight(.semibold))
                .foregroundStyle(ink)
                .accessibilityAddTraits(.isHeader)
            Text("Accepted campaigns and invites appear here.")
                .font(.subheadline)
                .foregroundStyle(muted)
                .fixedSize(horizontal: false, vertical: true)

            if let onOpenBoard {
                Button(action: onOpenBoard) {
                    HStack(spacing: 9) {
                        Text("Browse campaigns")
                        Image(systemName: "arrow.up.right")
                            .font(.caption.weight(.bold))
                            .accessibilityHidden(true)
                    }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(dark ? CosignTheme.darkCanvas : .white)
                    .frame(maxWidth: .infinity, minHeight: 46)
                    .background(dark ? CosignTheme.darkAppearanceAccent : CosignTheme.purple, in: Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityHint("Opens the campaign board")
            }
        }
        .padding(18)
        .creatorDealsSurface(isDark: dark, radius: CosignTheme.featuredRadius)
    }

    private func statePanel(_ message: String, symbol: String, isLoading: Bool = false) -> some View {
        HStack(alignment: .center, spacing: 12) {
            if isLoading {
                ProgressView().tint(accent).accessibilityHidden(true)
            } else {
                Image(systemName: symbol)
                    .font(.body.weight(.semibold))
                    .foregroundStyle(dark ? CosignTheme.darkWarningInk : CosignTheme.warningInk)
                    .accessibilityHidden(true)
            }
            Group {
                if isLoading {
                    Text(message).accessibilityAddTraits(.updatesFrequently)
                } else {
                    Text(message)
                }
            }
            .font(.body.weight(.medium))
            .foregroundStyle(muted)
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .creatorDealsSurface(isDark: dark, radius: CosignTheme.featuredRadius)
    }

    private func dealRow(_ item: DealItem) -> some View {
        let card = item.card
        return VStack(alignment: .leading, spacing: 0) {
            if dynamicTypeSize.isAccessibilitySize {
                HStack(alignment: .top, spacing: 12) {
                    avatar(item)
                    VStack(alignment: .leading, spacing: 6) {
                        dealBrandAndDate(card)
                        dealStatus(card)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                if let title = card.title?.trimmingCharacters(in: .whitespacesAndNewlines),
                   !title.isEmpty {
                    dealTitle(title)
                        .padding(.top, 8)
                }
            } else {
                HStack(alignment: .top, spacing: 12) {
                    avatar(item)
                    VStack(alignment: .leading, spacing: 6) {
                        dealBrandAndDate(card)
                        if let title = card.title?.trimmingCharacters(in: .whitespacesAndNewlines),
                           !title.isEmpty {
                            dealTitle(title)
                        }
                        dealStatus(card)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }

            if card.deal_stage != .acceptedOrOutreach {
                dealOverview(card)
                    .padding(.leading, dynamicTypeSize.isAccessibilitySize ? 56 : 48)
                    .padding(.top, 7)
            }

            paymentDetail(card)
                .padding(.leading, dynamicTypeSize.isAccessibilitySize ? 56 : 48)

            outreachResponseCard(for: item)

            if workspaceReady {
                NavigationLink {
                    CreatorDealWorkspaceView(
                        dealID: card.deal_id,
                        expectedSnapshot: CreatorDealWorkspaceExpectedSnapshot(
                            campaignID: card.campaign_id,
                            campaignVersion: card.campaign_version,
                            campaignType: card.campaign_type.rawValue,
                            title: card.title,
                            dealOrigin: card.deal_origin.rawValue,
                            acceptedAt: card.accepted_at,
                            brandProfileID: card.brand_profile_id,
                            brandHandle: card.brand_handle,
                            brandDisplayName: card.brand_display_name
                        )
                    )
                        .onDisappear {
                            let ownerID = listOwnerID
                            Task {
                                await refreshAfterWorkspaceReturn(ownerID: ownerID)
                            }
                        }
                } label: {
                    HStack(spacing: 9) {
                        Text(dealActionLabel(for: card))
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                        Image(systemName: "arrow.up.right")
                            .font(.caption.weight(.bold))
                            .accessibilityHidden(true)
                    }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(card.deal_stage == .contractPending
                        ? (dark ? CosignTheme.darkMuted : CosignTheme.muted)
                        : (dark ? CosignTheme.darkAppearanceAccent : CosignTheme.appearanceAccent))
                    .padding(.horizontal, 16)
                    .frame(maxWidth: .infinity, minHeight: 48)
                    .background(dark ? CosignTheme.darkSurface : CosignTheme.surface, in: Capsule())
                    .overlay(Capsule().strokeBorder(
                        dark ? CosignTheme.darkSoftBorder : CosignTheme.softBorder,
                        lineWidth: 1
                    ))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(dealActionAccessibilityLabel(for: card))
                .accessibilityHint("Opens this deal")
                .padding(.top, 4)
            }
            // Keep direct links available during staged rollouts before the workspace ships.
            if !workspaceReady {
                directActions(for: card)
            }
        }
        .padding(.horizontal, 15)
        .padding(.vertical, 15)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
        .confirmationDialog(
            "Decline this invitation?",
            isPresented: Binding(
                get: { declineConfirmationID == card.deal_id },
                set: { if !$0 { declineConfirmationID = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("Decline invitation", role: .destructive) {
                declineConfirmationID = nil
                Task { await sendOutreachResponse(for: card, action: .decline) }
            }
            Button("Cancel", role: .cancel) { declineConfirmationID = nil }
        } message: {
            Text("The Brand invitation will be closed.")
        }
        .task(id: "\(card.deal_id.uuidString):\(overviewEpoch)") {
            await loadDealOverview(for: card, epoch: overviewEpoch)
        }
    }

    @ViewBuilder private func dealOverview(_ card: CreatorDealCard) -> some View {
        if let overview = overviewByDealID[card.deal_id] {
            VStack(alignment: .leading, spacing: 5) {
                if overview.signedFee != nil || (overview.workspaceAvailable && overview.dueAt != nil) {
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 7) {
                            if let fee = overview.signedFee {
                                signedFeeLabel(fee)
                            }
                            if overview.workspaceAvailable, overview.dueAt != nil {
                                if overview.signedFee != nil {
                                    Text("·").accessibilityHidden(true)
                                }
                                deadlineLabel(overview)
                            }
                        }
                        VStack(alignment: .leading, spacing: 3) {
                            if let fee = overview.signedFee {
                                signedFeeLabel(fee)
                            }
                            if overview.workspaceAvailable, overview.dueAt != nil {
                                deadlineLabel(overview)
                            }
                        }
                    }
                    .font(.caption.weight(.medium))
                    .foregroundStyle(muted)
                }

                if let deliverables = overview.deliverables, !deliverables.isEmpty {
                    Text(deliverablesSummary(deliverables))
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(deliverables.contains(where: { $0.state == .revisionRequested })
                                         ? (dark ? CosignTheme.darkWarningInk : CosignTheme.warningInk)
                                         : muted)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityLabel("Deliverables: \(deliverablesSummary(deliverables))")
                }

                if overview.workspaceFailed || overview.deliverablesFailed || overview.paymentFailed {
                    Button {
                        Task { await loadDealOverview(for: card, epoch: overviewEpoch, retry: true) }
                    } label: {
                        Text("Deal details unavailable. Retry")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(dark ? CosignTheme.darkWarningInk : CosignTheme.warningInk)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .buttonStyle(.plain)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
                    .accessibilityIdentifier("creator-deal-overview-retry")
                    .accessibilityHint("Reloads the latest deal details")
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .contain)
        }
    }

    @ViewBuilder
    private func dealBrandAndDate(_ card: CreatorDealCard) -> some View {
        if dynamicTypeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 2) {
                brandName(card)
                acceptedDate(card)
            }
        } else {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    brandName(card)
                    Spacer(minLength: 0)
                    acceptedDate(card)
                        .multilineTextAlignment(.trailing)
                }
                VStack(alignment: .leading, spacing: 2) {
                    brandName(card)
                    acceptedDate(card)
                }
            }
        }
    }

    private func dealTitle(_ title: String) -> some View {
        Text(title)
            .font(.system(.title3, design: .rounded, weight: .bold))
            .foregroundStyle(ink)
            .lineLimit(nil)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityAddTraits(.isHeader)
    }

    @ViewBuilder private func deadlineLabel(_ overview: DealOverviewSnapshot) -> some View {
        if overview.workspaceAvailable, let dueAt = overview.dueAt {
            if let date = CampaignDeadlinePresentation.label(dueAt) {
                Text("Due \(date)")
                    .accessibilityLabel("Deadline \(date)")
            } else {
                Text("Deadline unavailable")
            }
        }
    }

    private func signedFeeLabel(_ fee: SignedDealFee) -> some View {
        let formatter = NumberFormatter()
        formatter.numberStyle = .currency
        formatter.currencyCode = fee.currencyCode
        let divisor = NSDecimalNumber(
            mantissa: 1,
            exponent: Int16(formatter.maximumFractionDigits),
            isNegative: false
        )
        let amount = NSDecimalNumber(value: fee.amountMinor).dividing(by: divisor)
        let formatted = formatter.string(from: amount) ?? "Amount unavailable"
        return Text("Signed fee \(formatted)")
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(ink)
            .accessibilityLabel("Signed flat fee, \(formatted)")
    }

    private func deliverablesSummary(_ deliverables: [DealDeliverable]) -> String {
        guard !deliverables.isEmpty else { return "" }
        let approved = deliverables.filter { $0.state == .approved }.count
        let awaitingBrand = deliverables.filter {
            [.submitted, .replacedPreReview, .resubmitted].contains($0.state)
        }.count
        let inReview = deliverables.filter { $0.state == .inReview }.count
        let revisions = deliverables.filter { $0.state == .revisionRequested }.count
        let linksNeeded = deliverables.filter { $0.state == .notStarted }.count
        if approved == deliverables.count { return "All \(approved) approved" }

        var parts: [String] = []
        if approved > 0 { parts.append("\(approved) approved") }
        if awaitingBrand > 0 { parts.append("\(awaitingBrand) awaiting Brand") }
        if inReview > 0 { parts.append("\(inReview) in review") }
        if revisions > 0 { parts.append("\(revisions) revision\(revisions == 1 ? "" : "s") needed") }
        if linksNeeded > 0 { parts.append("\(linksNeeded) not started") }
        return parts.joined(separator: " · ")
    }

    private func fetchWorkspace(
        _ dealID: UUID, expectedOwnerID: UUID
    ) async -> Result<CreatorDealWorkspace?, Error> {
        guard workspaceReady else { return .success(nil) }
        do {
            return .success(try await CreatorDealWorkspaceService.load(
                dealID: dealID, expectedOwnerID: expectedOwnerID
            ))
        }
        catch { return .failure(error) }
    }

    private func fetchDeliverables(
        _ dealID: UUID, expectedOwnerID: UUID
    ) async -> Result<[DealDeliverable]?, Error> {
        guard workspaceReady, DealDeliverablesView.isEnabled(for: .creator) else { return .success(nil) }
        do {
            return .success(try await DealDeliverablesService.list(
                dealID: dealID, expectedUserID: expectedOwnerID
            ))
        }
        catch { return .failure(error) }
    }

    private func fetchSignedFee(
        for card: CreatorDealCard, expectedOwnerID: UUID
    ) async -> Result<DealPaymentPreflight?, Error> {
        switch card.deal_stage {
        case .signedPreStart, .inProgress, .creatorMarkedComplete, .brandDispute,
             .approved, .paymentDue, .paymentInProgress, .completed, .readOnlyArchive:
            do {
                return .success(try await DealPaymentsService.preflight(
                    dealID: card.deal_id, expectedOwnerID: expectedOwnerID
                ))
            }
            catch { return .failure(error) }
        case .acceptedOrOutreach, .contractPending:
            return .success(nil)
        }
    }

    @MainActor private func loadDealOverview(
        for card: CreatorDealCard, epoch: Int, retry: Bool = false
    ) async {
        guard let expectedOwnerID = listOwnerID,
              card.deal_stage != .acceptedOrOutreach,
              epoch == overviewEpoch else { return }
        if !retry, overviewByDealID[card.deal_id] != nil { return }
        guard overviewLoadingEpochs[card.deal_id] != epoch else { return }
        overviewLoadingEpochs[card.deal_id] = epoch
        async let workspaceResult = fetchWorkspace(card.deal_id, expectedOwnerID: expectedOwnerID)
        async let deliverablesResult = fetchDeliverables(card.deal_id, expectedOwnerID: expectedOwnerID)
        async let paymentResult = fetchSignedFee(for: card, expectedOwnerID: expectedOwnerID)
        let (workspace, deliverables, payment) = await (workspaceResult, deliverablesResult, paymentResult)
        guard epoch == overviewEpoch,
              items.contains(where: { $0.id == card.deal_id }) else {
            if overviewLoadingEpochs[card.deal_id] == epoch {
                overviewLoadingEpochs[card.deal_id] = nil
            }
            return
        }

        let workspaceValue: CreatorDealWorkspace?
        let workspaceFailed: Bool
        switch workspace {
        case .success(let value):
            workspaceValue = value
            workspaceFailed = false
        case .failure:
            workspaceValue = nil
            workspaceFailed = true
        }

        let deliverablesValue: [DealDeliverable]?
        let deliverablesFailed: Bool
        switch deliverables {
        case .success(let value):
            deliverablesValue = value
            deliverablesFailed = false
        case .failure:
            deliverablesValue = nil
            deliverablesFailed = true
        }
        let paymentValue: DealPaymentPreflight?
        let paymentFailed: Bool
        switch payment {
        case .success(let preflight):
            paymentValue = preflight
            paymentFailed = false
        case .failure:
            paymentValue = nil
            paymentFailed = true
        }
        let signedFee: SignedDealFee?
        if let preflight = paymentValue {
            if let amount = preflight.amount_minor,
               let currency = preflight.currency_code {
                signedFee = SignedDealFee(amountMinor: amount, currencyCode: currency)
            } else {
                signedFee = nil
            }
        } else {
            signedFee = nil
        }
        overviewByDealID[card.deal_id] = DealOverviewSnapshot(
            dueAt: workspaceValue?.due_at,
            workspaceAvailable: workspaceValue != nil,
            deliverables: deliverablesValue,
            workspaceFailed: workspaceFailed,
            deliverablesFailed: deliverablesFailed,
            payment: paymentValue,
            paymentFailed: paymentFailed,
            signedFee: signedFee
        )
        overviewLoadingEpochs[card.deal_id] = nil
    }

    @ViewBuilder private func outreachResponseCard(for item: DealItem) -> some View {
        let card = item.card
        let canRespond = card.creator_response == .pending && card.outreach_offer_state?.acceptsCreatorResponse == true
        if shouldShowOutreachResponseCard(for: card) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 7) {
                    Circle()
                        .fill(outreachResponseTint(card))
                        .frame(width: 6, height: 6)
                        .accessibilityHidden(true)
                    Text(outreachResponseTitle(card))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(outreachResponseTint(card))
                        .accessibilityAddTraits(.isHeader)
                }

                if let detail = outreachResponseDetail(card) {
                    Text(detail)
                        .font(.footnote)
                        .foregroundStyle(muted)
                        .fixedSize(horizontal: false, vertical: true)
                }

                if let attempt = responseAttempts[card.deal_id], canRespond || canReplayClosedResponse(card) {
                    outreachRetryButton(for: card, attempt: attempt, recoveringClosedResponse: !canRespond)
                } else if canRespond {
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 9) {
                            acceptOutreachButton(card)
                            declineOutreachButton(card)
                        }
                        VStack(spacing: 8) {
                            acceptOutreachButton(card)
                            declineOutreachButton(card)
                        }
                    }
                    .disabled(responseBusyIDs.contains(card.deal_id) || responseStoreUnavailable)
                }

                if let attempt = responseAttempts[card.deal_id] {
                    Button("Check saved response") {
                        Task { await checkSavedOutreachResponse(attempt) }
                    }
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(accent)
                    .frame(minHeight: 44)
                    .disabled(responseBusyIDs.contains(card.deal_id))
                    .accessibilityIdentifier("creator-deals.check-saved-response")
                    .accessibilityHint("Looks up the original invitation response")

                    if !canRespond {
                        Button("Remove saved retry") {
                            Task { await clearTerminalOutreachAttempt(attempt) }
                        }
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(accent)
                        .frame(minHeight: 44)
                        .disabled(responseBusyIDs.contains(card.deal_id))
                        .accessibilityHint("Removes the saved retry from this device")
                    }
                }

                if let error = responseErrors[card.deal_id] {
                    Text(error)
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(dark ? CosignTheme.darkWarningInk : CosignTheme.warningInk)
                        .fixedSize(horizontal: false, vertical: true)
                } else if let response = checkedResponses[card.deal_id] {
                    Text(checkedResponseMessage(response))
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(muted)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityAddTraits(.updatesFrequently)
                } else if responseStoreUnavailable, canRespond {
                    Text("This response can’t be saved for a safe retry. Try again after refreshing.")
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(dark ? CosignTheme.darkWarningInk : CosignTheme.warningInk)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.top, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .overlay(alignment: .top) {
                Rectangle()
                    .fill((dark ? CosignTheme.darkSoftBorder : CosignTheme.softBorder).opacity(0.9))
                    .frame(height: 0.7)
                    .accessibilityHidden(true)
            }
            .accessibilityElement(children: .contain)
        }
    }

    private func acceptOutreachButton(_ card: CreatorDealCard) -> some View {
        Button {
            Task { await sendOutreachResponse(for: card, action: .accept) }
        } label: {
            HStack(spacing: 7) {
                if responseBusyIDs.contains(card.deal_id) {
                    ProgressView().tint(dark ? CosignTheme.darkCanvas : .white)
                        .accessibilityHidden(true)
                }
                Text("Accept invitation")
            }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(dark ? CosignTheme.darkCanvas : .white)
            .frame(maxWidth: .infinity, minHeight: 44)
            .background(dark ? CosignTheme.darkAppearanceAccent : CosignTheme.purple, in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityHint("Records interest only. It doesn’t sign terms or guarantee payment.")
    }

    private func declineOutreachButton(_ card: CreatorDealCard) -> some View {
        Button {
            declineConfirmationID = card.deal_id
        } label: {
            Text("Decline")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(ink)
                .frame(maxWidth: .infinity, minHeight: 44)
                .background(CosignTheme.selectionSurface(isDark: dark), in: Capsule())
                .overlay(Capsule().strokeBorder(CosignTheme.controlBorder(isDark: dark), lineWidth: 1))
        }
        .buttonStyle(.plain)
        .accessibilityHint("Closes this Brand invitation")
    }

    private func outreachResponseTitle(_ card: CreatorDealCard) -> String {
        switch effectiveOutreachResponse(card) {
        case .accepted: "Interest sent"
        case .declined: "Invitation declined"
        case .expired: "Invitation expired"
        case .pending:
            card.outreach_offer_state?.acceptsCreatorResponse == true
                ? "Brand invitation" : "Invitation unavailable"
        case nil: "Brand invitation"
        }
    }

    private func outreachResponseTint(_ card: CreatorDealCard) -> Color {
        switch effectiveOutreachResponse(card) {
        case .accepted: dark ? CosignTheme.darkSuccessInk : CosignTheme.successInk
        case .declined, .expired: muted
        case .pending, nil: accent
        }
    }

    private func outreachResponseDetail(_ card: CreatorDealCard) -> String? {
        switch effectiveOutreachResponse(card) {
        case .accepted, .declined, .expired:
            return nil
        case .pending:
            guard card.outreach_offer_state?.acceptsCreatorResponse == true else {
                return "This invitation can no longer be answered."
            }
            if outreachDeadlinePassed(card) {
                return "The reply deadline passed. Cosign will confirm its status when you respond."
            }
            if let expiresAt = card.outreach_expires_at {
                return "Reply by \(dateLabel(expiresAt)). Accepting records interest; it doesn’t sign terms or guarantee payment."
            }
            return "Accepting records interest. It doesn’t sign terms or guarantee payment."
        case nil:
            return nil
        }
    }

    private func effectiveOutreachResponse(_ card: CreatorDealCard) -> CreatorOutreachResponse? {
        guard card.deal_origin == .brandOutreach else { return nil }
        return card.creator_response
    }

    private func outreachDeadlinePassed(_ card: CreatorDealCard) -> Bool {
        guard let value = card.outreach_expires_at,
              let date = parsedDate(value) else { return false }
        return date <= Date()
    }

    private func retryLabel(_ action: CreatorOutreachResponseAction) -> String {
        switch action {
        case .accept: "Retry acceptance"
        case .decline: "Retry decline"
        }
    }

    private func checkedResponseMessage(_ response: CreatorOutreachResponse) -> String {
        switch response {
        case .accepted: "Cosign confirmed your acceptance."
        case .declined: "Cosign confirmed your decline."
        case .expired: "Cosign confirmed that the invitation expired."
        case .pending: "This invitation is awaiting a response."
        }
    }

    private func canReplayClosedResponse(_ card: CreatorDealCard) -> Bool {
        responseReceiptUnavailable && effectiveOutreachResponse(card)?.isRecordedTerminal(offerState: card.outreach_offer_state) == true
    }

    private func outreachRetryButton(
        for card: CreatorDealCard, attempt: CreatorOutreachResponseAttempt, recoveringClosedResponse: Bool
    ) -> some View {
        Button {
            Task {
                await retryOutreachResponse(for: card, attempt: attempt, recoveringClosedResponse: recoveringClosedResponse)
            }
        } label: {
            HStack(spacing: 8) {
                if responseBusyIDs.contains(card.deal_id) {
                    ProgressView().tint(dark ? CosignTheme.darkCanvas : .white)
                        .accessibilityHidden(true)
                }
                Text(recoveringClosedResponse ? "Recover saved response" : retryLabel(attempt.action))
            }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(dark ? CosignTheme.darkCanvas : .white)
            .frame(maxWidth: .infinity, minHeight: 44)
            .background(dark ? CosignTheme.darkAppearanceAccent : CosignTheme.purple, in: Capsule())
        }
        .buttonStyle(.plain)
        .disabled(responseBusyIDs.contains(card.deal_id))
        .accessibilityHint("Retries the same invitation response using its original request")
    }

    @MainActor private func retryOutreachResponse(
        for card: CreatorDealCard, attempt: CreatorOutreachResponseAttempt, recoveringClosedResponse: Bool
    ) async {
        guard attempt.dealID == card.deal_id,
              responseAttempts[card.deal_id] == attempt,
              !responseBusyIDs.contains(card.deal_id) else { return }
        await performOutreachResponse(attempt, for: card, recoveringClosedResponse: recoveringClosedResponse)
    }

    @MainActor private func sendOutreachResponse(
        for card: CreatorDealCard, action: CreatorOutreachResponseAction
    ) async {
        guard !responseBusyIDs.contains(card.deal_id),
              let expectedOwnerID = listOwnerID,
              let expectedState = card.outreach_offer_state,
              expectedState.acceptsCreatorResponse,
              card.creator_response == .pending else { return }

        responseBusyIDs.insert(card.deal_id)
        responseErrors[card.deal_id] = nil
        checkedResponses[card.deal_id] = nil
        do {
            let userID = try await CosignBackend.client.auth.session.user.id
            guard userID == expectedOwnerID,
                  await isCurrentOutreachResponse(ownerID: userID, dealID: card.deal_id) else {
                clearOutreachBusyIfOwned(by: expectedOwnerID, dealID: card.deal_id)
                return
            }
            let savedAttempts = try CreatorOutreachResponseAttemptStore.load(userID: userID)
            let attempt: CreatorOutreachResponseAttempt
            if let saved = savedAttempts[card.deal_id] {
                guard saved.expectedState == expectedState,
                      saved.action == action else {
                    responseAttempts[card.deal_id] = saved
                    responseErrors[card.deal_id] = "A previous response is awaiting confirmation. Retry that same response first."
                    responseBusyIDs.remove(card.deal_id)
                    await flushPendingRealtimeRefresh()
                    return
                }
                attempt = saved
            } else {
                attempt = CreatorOutreachResponseAttempt(
                    dealID: card.deal_id,
                    expectedState: expectedState,
                    action: action,
                    requestID: UUID()
                )
                try CreatorOutreachResponseAttemptStore.save(attempt, userID: userID)
            }
            responseAttempts[card.deal_id] = attempt
            await performOutreachResponse(attempt, for: card, userID: userID)
        } catch let responseError as CreatorOutreachResponseError {
            guard await isCurrentOutreachResponse(
                ownerID: expectedOwnerID, dealID: card.deal_id
            ) else {
                clearOutreachBusyIfOwned(by: expectedOwnerID, dealID: card.deal_id)
                return
            }
            responseErrors[card.deal_id] = responseError.userMessage
            if responseError.shouldDiscardAttempt {
                if let attempt = responseAttempts[card.deal_id] {
                    discardOutreachAttempt(attempt, userID: expectedOwnerID)
                }
                await refresh()
            }
        } catch {
            guard await isCurrentOutreachResponse(
                ownerID: expectedOwnerID, dealID: card.deal_id
            ) else {
                clearOutreachBusyIfOwned(by: expectedOwnerID, dealID: card.deal_id)
                return
            }
            responseStoreUnavailable = true
            responseErrors[card.deal_id] = "The response couldn’t be safely saved for retry. Refresh and try again."
        }
        guard await isCurrentOutreachResponse(
            ownerID: expectedOwnerID, dealID: card.deal_id
        ) else {
            clearOutreachBusyIfOwned(by: expectedOwnerID, dealID: card.deal_id)
            return
        }
        responseBusyIDs.remove(card.deal_id)
        await flushPendingRealtimeRefresh()
    }

    @MainActor private func performOutreachResponse(
        _ attempt: CreatorOutreachResponseAttempt,
        for card: CreatorDealCard,
        userID suppliedUserID: UUID? = nil,
        recoveringClosedResponse: Bool = false
    ) async {
        let expectedOwnerID = suppliedUserID ?? listOwnerID
        responseBusyIDs.insert(card.deal_id)
        responseErrors[card.deal_id] = nil
        let userID: UUID
        if let suppliedUserID {
            userID = suppliedUserID
        } else {
            do {
                userID = try await CosignBackend.client.auth.session.user.id
            } catch {
                guard let expectedOwnerID, listOwnerID == expectedOwnerID,
                      items.contains(where: { $0.id == card.deal_id }) else { return }
                responseErrors[card.deal_id] = "Sign in again to confirm this response safely."
                responseBusyIDs.remove(card.deal_id)
                await flushPendingRealtimeRefresh()
                return
            }
        }
        guard let expectedOwnerID, userID == expectedOwnerID,
              await isCurrentOutreachResponse(ownerID: userID, dealID: card.deal_id) else {
            if let expectedOwnerID, listOwnerID == expectedOwnerID {
                responseBusyIDs.remove(card.deal_id)
            }
            return
        }
        do {
            if recoveringClosedResponse {
                let currentCard = try await CreatorDealsService.card(dealID: attempt.dealID, expectedOwnerID: userID)
                guard canReplayClosedResponse(currentCard),
                      await isCurrentOutreachResponse(ownerID: userID, dealID: attempt.dealID),
                      responseAttempts[attempt.dealID] == attempt else {
                    throw CreatorOutreachResponseError.stale
                }
            }
            let result = try await CreatorDealsService.respondToOutreach(
                attempt, expectedOwnerID: userID
            )
            guard await isCurrentOutreachResponse(ownerID: userID, dealID: card.deal_id) else {
                await clearOutreachBusyIfCurrentOwner(ownerID: userID, dealID: card.deal_id)
                return
            }
            if discardOutreachAttempt(attempt, userID: userID), recoveringClosedResponse {
                checkedResponses[card.deal_id] = result.creator_response
            }
            if !recoveringClosedResponse, let index = items.firstIndex(where: { $0.id == card.deal_id }) {
                items[index].card.creator_response = result.creator_response
                if result.creator_response == .declined || result.creator_response == .expired {
                    items[index].card.deal_stage = .readOnlyArchive
                    items[index].card.outreach_offer_state = .withdrawnPreStart
                }
            }
            await refresh()
        } catch let responseError as CreatorOutreachResponseError {
            guard await isCurrentOutreachResponse(ownerID: userID, dealID: card.deal_id) else {
                await clearOutreachBusyIfCurrentOwner(ownerID: userID, dealID: card.deal_id)
                return
            }
            responseErrors[card.deal_id] = responseError.userMessage
            if responseError.shouldDiscardAttempt && !recoveringClosedResponse {
                discardOutreachAttempt(attempt, userID: userID)
                await refresh()
            }
        } catch {
            guard await isCurrentOutreachResponse(ownerID: userID, dealID: card.deal_id) else {
                await clearOutreachBusyIfCurrentOwner(ownerID: userID, dealID: card.deal_id)
                return
            }
            responseErrors[card.deal_id] = "Cosign couldn’t confirm the response. Retry the same action to check its status."
        }
        guard await isCurrentOutreachResponse(ownerID: userID, dealID: card.deal_id) else {
            await clearOutreachBusyIfCurrentOwner(ownerID: userID, dealID: card.deal_id)
            return
        }
        responseBusyIDs.remove(card.deal_id)
        await flushPendingRealtimeRefresh()
    }

    @MainActor @discardableResult private func discardOutreachAttempt(
        _ attempt: CreatorOutreachResponseAttempt, userID: UUID
    ) -> Bool {
        do {
            guard responseAttempts[attempt.dealID] == attempt,
                  try CreatorOutreachResponseAttemptStore.clear(attempt, userID: userID) else { return false }
            responseAttempts[attempt.dealID] = nil
            return true
        } catch {
            responseErrors[attempt.dealID] = "The saved response couldn’t be cleared. Try again when storage is available."
            return false
        }
    }

    @MainActor private func clearTerminalOutreachAttempt(_ attempt: CreatorOutreachResponseAttempt) async {
        guard let ownerID = listOwnerID,
              await isCurrentOutreachResponse(ownerID: ownerID, dealID: attempt.dealID),
              !responseBusyIDs.contains(attempt.dealID),
              let card = items.first(where: { $0.id == attempt.dealID })?.card,
              card.creator_response != .pending ||
                card.outreach_offer_state?.acceptsCreatorResponse != true else { return }
        if discardOutreachAttempt(attempt, userID: ownerID) { responseErrors[attempt.dealID] = nil }
    }

    @MainActor private func checkSavedOutreachResponse(_ attempt: CreatorOutreachResponseAttempt) async {
        let dealID = attempt.dealID
        guard let ownerID = listOwnerID, !responseBusyIDs.contains(dealID),
              responseAttempts[dealID] == attempt else { return }
        responseBusyIDs.insert(dealID)
        responseErrors[dealID] = nil
        defer {
            clearOutreachBusyIfOwned(by: ownerID, dealID: dealID)
            Task { await flushPendingRealtimeRefresh() }
        }
        do {
            let receipt = try await CreatorDealsService.checkOutreachResponse(attempt, expectedOwnerID: ownerID)
            guard !Task.isCancelled, await isCurrentOutreachResponse(ownerID: ownerID, dealID: dealID),
                  responseAttempts[dealID] == attempt else { return }
            switch receipt {
            case .confirmed(let response):
                responseReceiptUnavailable = false
                if discardOutreachAttempt(attempt, userID: ownerID) {
                    checkedResponses[dealID] = response
                    await refresh()
                }
            case .unrecorded:
                responseReceiptUnavailable = false
                responseErrors[dealID] = "Cosign has no record of this exact response yet."
            case .backendUnavailable:
                responseReceiptUnavailable = true
                responseErrors[dealID] = "Checking saved responses is unavailable on this server."
            }
        } catch {
            guard !Task.isCancelled, await isCurrentOutreachResponse(ownerID: ownerID, dealID: dealID),
                  responseAttempts[dealID] == attempt else { return }
            responseErrors[dealID] = "Couldn’t check the saved response. Try again."
        }
    }

    @MainActor private func isCurrentOutreachResponse(ownerID: UUID, dealID: UUID) async -> Bool {
        let currentOwnerID = (try? CosignBackend.client.auth.currentSession?.user.id) ?? nil
        return CreatorDealsRequestContext.acceptsOutreachResponse(
            ownerID: ownerID,
            currentOwnerID: currentOwnerID,
            listOwnerID: listOwnerID,
            dealID: dealID,
            visibleDealIDs: Set(items.map(\.id))
        )
    }

    @MainActor private func clearOutreachBusyIfCurrentOwner(
        ownerID: UUID, dealID: UUID
    ) async {
        let currentOwnerID = try? await CosignBackend.client.auth.session.user.id
        guard CreatorDealsRequestContext.acceptsOutreachCompletionCleanup(
            ownerID: ownerID,
            currentOwnerID: currentOwnerID,
            listOwnerID: listOwnerID
        ) else { return }
        responseBusyIDs.remove(dealID)
        await flushPendingRealtimeRefresh()
    }

    @MainActor private func clearOutreachBusyIfOwned(by ownerID: UUID, dealID: UUID) {
        guard listOwnerID == ownerID else { return }
        responseBusyIDs.remove(dealID)
    }

    @ViewBuilder private func dealStatus(_ card: CreatorDealCard) -> some View {
        if shouldShowOutreachResponseCard(for: card) {
            // The invitation panel already carries the response status.
            campaignTypeLabel(card.campaign_type)
                .font(.caption.weight(.medium))
        } else {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 5) {
                    statusMark(card)
                    campaignTypeLabel(card.campaign_type)
                        .font(.caption.weight(.medium))
                }
            } else {
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .firstTextBaseline, spacing: 9) {
                        statusMark(card)
                        Text("·")
                            .foregroundStyle(muted.opacity(0.75))
                            .accessibilityHidden(true)
                        campaignTypeLabel(card.campaign_type)
                    }
                    .font(.caption.weight(.medium))
                    VStack(alignment: .leading, spacing: 5) {
                        statusMark(card)
                        campaignTypeLabel(card.campaign_type)
                            .font(.caption.weight(.medium))
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private func shouldShowOutreachResponseCard(for card: CreatorDealCard) -> Bool {
        guard card.deal_origin == .brandOutreach else { return false }
        return card.creator_response == .pending || card.creator_response == nil ||
            responseAttempts[card.deal_id] != nil || responseErrors[card.deal_id] != nil || checkedResponses[card.deal_id] != nil ||
            (responseStoreUnavailable && card.outreach_offer_state?.acceptsCreatorResponse == true)
    }

    private func campaignTypeLabel(_ kind: CosignCampaignType) -> some View {
        Text(kindLabel(kind))
            .foregroundStyle(muted)
            .accessibilityLabel("Campaign type: \(kindLabel(kind))")
    }

    @ViewBuilder private func statusMark(_ card: CreatorDealCard) -> some View {
        let tint = statusTint(card)
        let title = statusLabel(card)
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Circle()
                        .fill(tint)
                        .frame(width: 6, height: 6)
                        .accessibilityHidden(true)
                    Text(title)
                        .foregroundStyle(tint)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .font(.caption.weight(.semibold))
            } else {
                HStack(spacing: 6) {
                    Circle()
                        .fill(tint)
                        .frame(width: 6, height: 6)
                        .accessibilityHidden(true)
                    Text(title)
                        .foregroundStyle(tint)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .font(.caption.weight(.semibold))
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
                .background(tint.opacity(dark ? 0.2 : 0.1), in: Capsule())
                .overlay {
                    Capsule().strokeBorder(tint.opacity(dark ? 0.34 : 0.2), lineWidth: 0.8)
                }
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Deal status: \(title)")
    }

    @ViewBuilder private func paymentDetail(_ card: CreatorDealCard) -> some View {
        if let overview = overviewByDealID[card.deal_id],
           card.deal_stage != .creatorMarkedComplete,
           let message = CreatorDealsPaymentPresentation.message(
               stage: card.deal_stage,
               payment: overview.payment,
               isLoading: false,
               failed: overview.paymentFailed
           ) {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: paymentStatusSymbol(overview.payment, failed: overview.paymentFailed))
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(paymentStatusTint(overview.payment, failed: overview.paymentFailed))
                    .accessibilityHidden(true)
                    .padding(.top, 2)
                Text(message)
                    .font(.footnote.weight(.medium))
                    .fixedSize(horizontal: false, vertical: true)
                    .foregroundStyle(overview.paymentFailed
                                     ? (dark ? CosignTheme.darkWarningInk : CosignTheme.warningInk)
                                     : muted)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 6)
            .accessibilityElement(children: .combine)
        }
    }

    private func paymentStatusSymbol(_ payment: DealPaymentPreflight?, failed: Bool) -> String {
        if failed { return "exclamationmark.triangle" }
        return switch payment?.funding_status {
        case .some(.received): "arrow.down.circle"
        case .some(.cleared): "checkmark.seal.fill"
        case .some(.returned): "arrow.uturn.backward.circle"
        case .some(.notReceived):
            payment?.submission_status == .brandReportedSent ? "clock" : "creditcard"
        case nil: "creditcard"
        }
    }

    private func paymentStatusTint(_ payment: DealPaymentPreflight?, failed: Bool) -> Color {
        if failed { return dark ? CosignTheme.darkWarningInk : CosignTheme.warningInk }
        return switch payment?.funding_status {
        case .some(.received), .some(.cleared):
            dark ? CosignTheme.darkSuccessInk : CosignTheme.successInk
        case .some(.returned):
            dark ? CosignTheme.darkWarningInk : CosignTheme.warningInk
        case .some(.notReceived):
            payment?.submission_status == .brandReportedSent || payment?.submission_status == .brandReportedCancelled
                ? (dark ? CosignTheme.darkWarningInk : CosignTheme.warningInk)
                : muted
        case nil:
            accent
        }
    }

    private func brandName(_ card: CreatorDealCard) -> some View {
        Text(card.brand_display_name)
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(ink)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func acceptedDate(_ card: CreatorDealCard) -> some View {
        Text(dateLabel(card.accepted_at))
            .font(.caption)
            .foregroundStyle(muted)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityLabel(
                "\(card.deal_origin == .brandOutreach ? "Received" : "Accepted") \(dateLabel(card.accepted_at))"
            )
    }

    @ViewBuilder private func directActions(for card: CreatorDealCard) -> some View {
        if chatReady || roomReady {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    if chatReady { conversationLink(for: card) }
                    if roomReady { campaignRoomLink(for: card) }
                }
                VStack(spacing: 8) {
                    if chatReady { conversationLink(for: card) }
                    if roomReady { campaignRoomLink(for: card) }
                }
            }
            .padding(.top, 8)
        }
    }

    private func conversationLink(for card: CreatorDealCard) -> some View {
        NavigationLink {
            DealConversationView(
                dealID: card.deal_id,
                counterpartyName: card.brand_display_name,
                campaignTitle: card.title ?? "Campaign",
                deliverablesRole: .creator
            )
        } label: {
            secondaryActionLabel("Conversation", icon: "bubble.left.and.bubble.right")
        }
        .buttonStyle(.plain)
        .accessibilityHint("Opens the deal conversation")
    }

    private func campaignRoomLink(for card: CreatorDealCard) -> some View {
        NavigationLink {
            CampaignRoomView(
                campaignID: card.campaign_id,
                workspaceID: nil,
                dealID: card.deal_id
            )
        } label: {
            secondaryActionLabel("Campaign room", icon: "rectangle.3.group")
        }
        .buttonStyle(.plain)
        .accessibilityHint("Opens the campaign room")
    }

    private func statusTint(_ card: CreatorDealCard) -> Color {
        switch effectiveOutreachResponse(card) {
        case .declined, .expired: return muted
        case .accepted: return accent
        case .pending, nil: break
        }
        return switch card.deal_stage {
        case .brandDispute, .paymentDue:
            dark ? CosignTheme.darkWarningInk : CosignTheme.warningInk
        case .completed:
            dark ? CosignTheme.darkSuccessInk : CosignTheme.successInk
        case .readOnlyArchive:
            muted
        default:
            accent
        }
    }

    private func statusLabel(_ card: CreatorDealCard) -> String {
        if card.deal_origin == .brandOutreach {
            switch effectiveOutreachResponse(card) {
            case .accepted:
                if card.deal_stage == .acceptedOrOutreach { return "Interest sent" }
            case .declined: return "Invitation declined"
            case .expired: return "Invitation expired"
            case .pending, nil:
                if card.deal_stage == .acceptedOrOutreach { return "Brand invite" }
            }
        }
        return switch card.deal_stage {
        case .acceptedOrOutreach: "Accepted"
        case .contractPending: "Contract pending"
        case .signedPreStart: "Terms signed"
        case .inProgress: "Work in progress"
        case .creatorMarkedComplete: "Awaiting Brand review"
        case .brandDispute: "Under review"
        case .approved: "Completion approved"
        case .paymentDue: "Payment due"
        case .paymentInProgress: "Payment in progress"
        case .completed: "Complete"
        case .readOnlyArchive: "Archived"
        }
    }

    private func secondaryActionLabel(_ title: String, icon: String) -> some View {
        HStack(spacing: 9) {
            Image(systemName: icon)
                .font(.caption.weight(.semibold))
                .accessibilityHidden(true)
            Text(title).font(.footnote.weight(.semibold))
            Spacer(minLength: 0)
            Image(systemName: "chevron.right")
                .font(.caption2.weight(.bold))
                .accessibilityHidden(true)
        }
        .foregroundStyle(accent)
        .frame(maxWidth: .infinity, minHeight: 44)
        .contentShape(Rectangle())
    }

    private func avatar(_ item: DealItem) -> some View {
        ZStack {
            Circle().fill(CosignTheme.selectionSurface(isDark: dark))
            if let url = item.avatarURL {
                AsyncImage(url: url) { image in
                    image.resizable().scaledToFill()
                } placeholder: {
                    Text(String(item.card.brand_display_name.prefix(1)).uppercased())
                }
            } else {
                Text(String(item.card.brand_display_name.prefix(1)).uppercased())
            }
        }
        .frame(
            width: dynamicTypeSize.isAccessibilitySize ? 44 : 36,
            height: dynamicTypeSize.isAccessibilitySize ? 44 : 36
        )
        .clipShape(Circle())
        .foregroundStyle(accent)
        .accessibilityHidden(true)
    }

    private var navigationBar: some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(minimum: 0), spacing: 6), count: 3), spacing: 6) {
                    workspaceNavItem("Desk", icon: "desk", action: onOpenDesk, accessibilityGrid: true)
                    workspaceNavItem("Board", icon: "board", action: onOpenBoard, accessibilityGrid: true)
                    workspaceNavItem("Community", icon: "community", action: onOpenCommunity, accessibilityGrid: true)
                    navItem("Deals", icon: "deals", selected: true, accessibilityGrid: true)
                    CreatorTrainingLockedNavigationItem(isDark: dark, onSelect: onOpenTraining ?? {}, accessibilityGrid: true)
                    workspaceNavItem("Office", icon: "office", action: onOpenOffice, accessibilityGrid: true)
                }
                .accessibilityElement(children: .contain)
                .accessibilityLabel("Creator destinations")
            } else {
                HStack(spacing: 0) {
                    workspaceNavItem("Desk", icon: "desk", action: onOpenDesk)
                    workspaceNavItem("Board", icon: "board", action: onOpenBoard)
                    workspaceNavItem("Community", icon: "community", action: onOpenCommunity)
                    navItem("Deals", icon: "deals", selected: true)
                    CreatorTrainingLockedNavigationItem(isDark: dark, onSelect: onOpenTraining ?? {})
                    workspaceNavItem("Office", icon: "office", action: onOpenOffice)
                }
            }
        }
        .cosignFloatingNavigationSurface(isDark: dark)
    }

    @ViewBuilder private func workspaceNavItem(_ title: String, icon: String,
                                                action: (() -> Void)?,
                                                accessibilityGrid: Bool = false) -> some View {
        if let action {
            Button(action: action) {
                navItem(title, icon: icon, accessibilityGrid: accessibilityGrid)
            }
            .buttonStyle(.plain)
        } else {
            navItem(title, icon: icon, disabled: true, accessibilityGrid: accessibilityGrid)
        }
    }

    private func navItem(_ title: String, icon: String, selected: Bool = false,
                         disabled: Bool = false, accessibilityGrid: Bool = false) -> some View {
        CosignWorkspaceNavigationTab(title: title, glyph: icon, selected: selected, disabled: disabled,
                                     isDark: dark, accessibilityGrid: accessibilityGrid)
    }

    @MainActor private func refreshWhileActive() async {
        defer {
            realtimeDebounceTask?.cancel()
            realtimeDebounceTask = nil
            realtimeRefreshPending = false
        }
        guard CreatorDealsRealtimeRefreshPolicy.shouldListen(
            isSceneActive: scenePhase == .active,
            isCancelled: Task.isCancelled
        ) else { return }

        await refresh()
        while CreatorDealsRealtimeRefreshPolicy.shouldListen(
            isSceneActive: scenePhase == .active,
            isCancelled: Task.isCancelled
        ) {
            guard let ownerID = listOwnerID else {
                guard await waitForRealtimeRetry() else { return }
                await refresh()
                continue
            }

            do {
                let client = try CosignBackend.client
                let currentOwnerID = try await client.auth.session.user.id
                guard currentOwnerID == ownerID else {
                    await refresh()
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
                        guard CreatorDealsRealtimeRefreshPolicy.shouldListen(
                            isSceneActive: scenePhase == .active,
                            isCancelled: Task.isCancelled
                        ) else { break }
                        if case .subscribed = status {
                            if hasSubscribed {
                                let authenticatedOwnerID = try? await client.auth.session.user.id
                                guard authenticatedOwnerID == ownerID,
                                      listOwnerID == ownerID else {
                                    await refresh()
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
                                nanoseconds: CreatorDealsRealtimeRefreshPolicy.reconnectGraceNanoseconds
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
                        guard CreatorDealsRealtimeRefreshPolicy.shouldReplaceUnsubscribedChannel(
                            hasSubscribed: hasSubscribed,
                            isStillUnsubscribed: stillUnsubscribed,
                            isSceneActive: scenePhase == .active,
                            isCancelled: Task.isCancelled
                        ), listOwnerID == ownerID,
                           let currentOwnerID = try? await client.auth.session.user.id,
                           currentOwnerID == ownerID else { continue }

                        await client.removeChannel(channel)
                        realtimeConnectionGeneration += 1
                        return
                    }
                }

                do {
                    try await channel.subscribeWithError()
                    guard CreatorDealsRealtimeRefreshPolicy.shouldListen(
                        isSceneActive: scenePhase == .active,
                        isCancelled: Task.isCancelled
                    ) else {
                        reconnectTask.cancel()
                        await client.removeChannel(channel)
                        return
                    }

                    // Re-read after joining to close the gap between the first
                    // list request and the authenticated Broadcast subscription.
                    await refresh()

                    let fallbackRefreshTask = Task { @MainActor in
                        while CreatorDealsRealtimeRefreshPolicy.shouldListen(
                            isSceneActive: scenePhase == .active,
                            isCancelled: Task.isCancelled
                        ) {
                            do {
                                try await Task.sleep(
                                    nanoseconds: CreatorDealsRealtimeRefreshPolicy
                                        .fallbackRefreshIntervalNanoseconds
                                )
                            } catch {
                                return
                            }
                            guard CreatorDealsRealtimeRefreshPolicy.shouldListen(
                                isSceneActive: scenePhase == .active,
                                isCancelled: Task.isCancelled
                            ), listOwnerID == ownerID,
                               let authenticatedOwnerID = try? await client.auth.session.user.id,
                               authenticatedOwnerID == ownerID,
                               listOwnerID == ownerID else { return }
                            scheduleRealtimeRefresh()
                        }
                    }
                    await withTaskCancellationHandler {
                        for await _ in updates {
                            guard CreatorDealsRealtimeRefreshPolicy.shouldListen(
                                isSceneActive: scenePhase == .active,
                                isCancelled: Task.isCancelled
                            ) else { break }

                            let authenticatedOwnerID = try? await client.auth.session.user.id
                            guard authenticatedOwnerID == ownerID,
                                  listOwnerID == ownerID else {
                                await refresh()
                                break
                            }
                            scheduleRealtimeRefresh()
                        }
                    } onCancel: {
                        fallbackRefreshTask.cancel()
                    }
                    fallbackRefreshTask.cancel()
                } catch {
                    // Pull-to-refresh and the periodic retry keep the list usable
                    // if Broadcast cannot connect.
                }
                reconnectTask.cancel()
                await client.removeChannel(channel)
            } catch {
                // Authentication or the Realtime connection may recover later.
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
                    nanoseconds: CreatorDealsRealtimeRefreshPolicy.invalidationDebounceNanoseconds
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
              scenePhase == .active,
              CreatorDealsRealtimeRefreshPolicy.canRefresh(
                  isLoading: loading,
                  isLoadingMore: loadingMore,
                  hasPendingResponse: !responseBusyIDs.isEmpty
              ) else { return }

        realtimeRefreshPending = false
        realtimeDebounceTask = nil
        await refresh()
    }

    @MainActor private func watchAuthChanges() async {
        guard let client = try? CosignBackend.client else { return }
        for await (event, session) in client.auth.authStateChanges {
            guard !Task.isCancelled, event != .initialSession else { continue }
            guard session?.user.id != listOwnerID else { continue }

            generation += 1
            clearAccountScopedListState()
            listOwnerID = nil
            loading = session != nil
            failed = false
            refreshFailed = false
            loadingMore = false
            moreFailed = false
            realtimeDebounceTask?.cancel()
            realtimeDebounceTask = nil
            realtimeRefreshPending = false
            realtimeConnectionGeneration += 1
        }
    }

    @MainActor private func waitForRealtimeRetry() async -> Bool {
        do {
            try await Task.sleep(
                nanoseconds: InAppNotificationRefreshPolicy.activeRefreshIntervalNanoseconds
            )
        } catch {
            return false
        }
        return CreatorDealsRealtimeRefreshPolicy.shouldListen(
            isSceneActive: scenePhase == .active,
            isCancelled: Task.isCancelled
        )
    }

    @MainActor private func refresh() async {
        generation += 1
        let request = generation
        initialOutreachLoadFailed = false
        loading = true
        failed = false
        refreshFailed = false
        loadingMore = false
        moreFailed = false
        defer {
            if request == generation { loading = false }
        }
        do {
            let userID = try await CosignBackend.client.auth.session.user.id
            guard request == generation, !Task.isCancelled else { return }
            if listOwnerID != userID {
                clearAccountScopedListState()
                listOwnerID = userID
                loading = true
            }
            let page = try await CreatorDealPageRules.refreshedSnapshot(through: loadedPageBoundary) { before in
                let page = try await CreatorDealsService.list(before: before, expectedOwnerID: userID)
                guard await isCurrentListRequest(ownerID: userID, request: request) else {
                    throw CreatorDealsError.accountChanged
                }
                return page
            }
            guard request == generation, !Task.isCancelled else { return }
            var displayedDeals = page.deals
            if let initialOutreachDealID,
               !page.deals.contains(where: { $0.deal_id == initialOutreachDealID }) {
                do {
                    let focusedDeal = try await CreatorDealsService.card(
                        dealID: initialOutreachDealID,
                        expectedOwnerID: userID
                    )
                    guard request == generation else { return }
                    guard await isCurrentListRequest(ownerID: userID, request: request) else {
                        discardStaleListRequest(request)
                        return
                    }
                    guard focusedDeal.deal_origin == .brandOutreach else {
                        throw CreatorDealsError.unavailable
                    }
                    displayedDeals.insert(focusedDeal, at: 0)
                } catch {
                    guard request == generation else { return }
                    guard await isCurrentListRequest(ownerID: userID, request: request) else {
                        discardStaleListRequest(request)
                        return
                    }
                    initialOutreachLoadFailed = true
                }
            }
            overviewEpoch += 1
            overviewByDealID = [:]
            items = displayedDeals.map { DealItem(card: $0) }
            do {
                responseAttempts = try CreatorOutreachResponseAttemptStore.load(userID: userID)
                responseStoreUnavailable = false
            } catch {
                responseAttempts = [:]
                responseStoreUnavailable = true
            }
            cursor = page.nextCursor
            loadedPageBoundary = page.oldestDealCursor
            loading = false
            await considerReviewRequest()
            await loadAvatars(for: displayedDeals, generation: request, ownerID: userID)
        } catch {
            guard request == generation, !Task.isCancelled else { return }
            if let userID = listOwnerID,
               !(await isCurrentListRequest(ownerID: userID, request: request)) {
                discardStaleListRequest(request)
                return
            }
            refreshFailed = !items.isEmpty
            failed = !refreshFailed
            loading = false
        }
        await flushPendingRealtimeRefresh()
    }

    @MainActor private func loadMore() async {
        guard let cursor, !loading, !loadingMore else { return }
        let request = generation
        guard let ownerID = listOwnerID else { return }
        loadingMore = true
        moreFailed = false
        defer {
            if request == generation { loadingMore = false }
        }
        do {
            guard await isCurrentListRequest(ownerID: ownerID, request: request) else {
                discardStaleListRequest(request)
                return
            }
            let page = try await CreatorDealsService.list(
                before: cursor, expectedOwnerID: ownerID
            )
            guard request == generation else { return }
            guard await isCurrentListRequest(ownerID: ownerID, request: request) else {
                discardStaleListRequest(request)
                return
            }
            let seen = Set(items.map(\.id))
            let fresh = page.deals.filter { !seen.contains($0.id) }
            items += fresh.map { DealItem(card: $0) }
            do {
                responseAttempts = try CreatorOutreachResponseAttemptStore.load(userID: ownerID)
                responseStoreUnavailable = false
            } catch {
                // Keep response controls disabled until a refresh can verify
                // whether this page has a saved, uncertain response attempt.
                responseStoreUnavailable = true
            }
            self.cursor = page.nextCursor
            loadedPageBoundary = page.oldestDealCursor ?? loadedPageBoundary
            loadingMore = false
            moreFailed = false
            await considerReviewRequest()
            await loadAvatars(for: fresh, generation: request, ownerID: ownerID)
        } catch {
            if request == generation {
                if !(await isCurrentListRequest(ownerID: ownerID, request: request)) {
                    discardStaleListRequest(request)
                    return
                }
                moreFailed = true
                loadingMore = false
            }
        }
        await flushPendingRealtimeRefresh()
    }

    @MainActor private func refreshAfterWorkspaceReturn(ownerID: UUID?) async {
        guard scenePhase == .active, let ownerID, listOwnerID == ownerID else { return }
        await refresh()
    }

    @MainActor private func isCurrentListRequest(ownerID: UUID, request: Int) async -> Bool {
        guard request == generation, listOwnerID == ownerID, !Task.isCancelled,
              let currentOwnerID = try? await CosignBackend.client.auth.session.user.id else {
            return false
        }
        return request == generation && !Task.isCancelled && CreatorDealsRequestContext.accepts(
            ownerID: ownerID,
            currentOwnerID: currentOwnerID,
            listOwnerID: listOwnerID
        )
    }

    @MainActor private func discardStaleListRequest(_ request: Int) {
        guard request == generation, !Task.isCancelled else { return }
        generation += 1
        clearAccountScopedListState()
        listOwnerID = nil
        loading = false
        failed = true
        refreshFailed = false
        loadingMore = false
        moreFailed = false
    }

    @MainActor private func clearAccountScopedListState() {
        items = []
        cursor = nil
        loadedPageBoundary = nil
        initialOutreachLoadFailed = false
        responseAttempts = [:]
        responseErrors = [:]
        checkedResponses = [:]
        responseReceiptUnavailable = false
        responseBusyIDs = []
        responseStoreUnavailable = false
        declineConfirmationID = nil
        overviewEpoch += 1
        overviewByDealID = [:]
        overviewLoadingEpochs = [:]
    }

    @MainActor private func loadAvatars(
        for cards: [CreatorDealCard], generation request: Int, ownerID: UUID
    ) async {
        var loaded: [(dealID: UUID, url: URL?)] = []
        for card in cards {
            let url = await CreatorDealsService.brandAvatarURL(for: card)
            guard request == generation else { return }
            loaded.append((dealID: card.deal_id, url: url))
        }
        guard await isCurrentListRequest(ownerID: ownerID, request: request) else {
            discardStaleListRequest(request)
            return
        }
        for avatar in loaded {
            if let index = items.firstIndex(where: { $0.id == avatar.dealID }) {
                items[index].avatarURL = avatar.url
            }
        }
    }

    private func kindLabel(_ kind: CosignCampaignType) -> String {
        switch kind {
        case .tiktokShop: "TikTok Shop"
        case .ugc: "UGC"
        case .metaAds: "Meta Ads"
        }
    }

    private func dealActionLabel(for card: CreatorDealCard) -> String {
        if CosignBackend.isProduction {
            return CosignBackend.creatorWorkroomEnabled ? "Open workroom" : "View deal brief"
        }
        if card.deal_origin == .brandOutreach,
           card.deal_stage == .acceptedOrOutreach,
           card.creator_response == .pending {
            return card.outreach_offer_state?.acceptsCreatorResponse == true
                ? "Review invitation" : "View invitation status"
        }
        return switch card.deal_stage {
        case .acceptedOrOutreach: "Review deal"
        case .contractPending: "Check contract status"
        case .signedPreStart: "View signed terms"
        case .inProgress: "Continue work"
        case .creatorMarkedComplete: "Check review status"
        case .brandDispute: "View review details"
        case .approved, .paymentDue, .paymentInProgress: "View payment status"
        case .completed, .readOnlyArchive: "View deal history"
        }
    }

    private func dealActionAccessibilityLabel(for card: CreatorDealCard) -> String {
        let brand = card.brand_display_name.trimmingCharacters(in: .whitespacesAndNewlines)
        let campaign = card.title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let campaignSuffix = campaign.isEmpty ? "" : " — \(campaign)"
        return "\(dealActionLabel(for: card)) for \(brand)\(campaignSuffix)"
    }

    @MainActor private func considerReviewRequest() async {
        guard !loading, !failed, !loadingMore, !moreFailed, cursor == nil else { return }
        let request = generation
        let userID: UUID
        do {
            userID = try await CosignBackend.client.auth.session.user.id
        } catch {
            return
        }
        guard !loading, !failed, !loadingMore, !moreFailed, cursor == nil,
              await isCurrentListRequest(ownerID: userID, request: request) else { return }

        let hasActiveDeal = items.contains { item in
            item.card.deal_stage != .completed && item.card.deal_stage != .readOnlyArchive
        }
        let completedCount = items.filter { $0.card.deal_stage == .completed }.count
        let defaultsKey = "cosign.reviewPrompt.lastRequested.\(userID.uuidString)"
        let lastRequestAt = UserDefaults.standard.object(forKey: defaultsKey) as? Date
        let now = Date()
        guard ReviewPromptPolicy.mayRequest(
            completedDealCount: completedCount,
            hasActiveDeal: hasActiveDeal,
            hasMorePages: cursor != nil,
            lastRequestAt: lastRequestAt,
            now: now
        ) else { return }

        // Record before asking; the system may choose not to display the prompt.
        UserDefaults.standard.set(now, forKey: defaultsKey)
        requestReview()
    }

    private func dateLabel(_ value: String) -> String {
        let date = parsedDate(value)
        return date?.formatted(date: .abbreviated, time: .omitted) ?? "Date unavailable"
    }

    private func parsedDate(_ value: String) -> Date? {
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return fractional.date(from: value) ?? ISO8601DateFormatter().date(from: value)
    }
}
