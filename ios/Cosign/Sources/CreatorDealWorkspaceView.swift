import SwiftUI
import Supabase

private struct CreatorDealNextStep {
    let title: String
    let detail: String
    let symbol: String
    let actionTitle: String
    let sectionID: String
}

enum CreatorDealWorkspaceStatePolicy {
    static func usesDeliverablesSection(
        isEnabled: Bool,
        hasStructuredDeliverables: Bool
    ) -> Bool {
        isEnabled && hasStructuredDeliverables
    }

    static func shouldRefreshOnForeground(wasActive: Bool, isActive: Bool) -> Bool {
        !wasActive && isActive
    }

    static func accountChanged(loadedUserID: UUID?, activeUserID: UUID?) -> Bool {
        loadedUserID != activeUserID
    }

    static func acceptsResponse(
        requestGeneration: Int,
        activeGeneration: Int,
        requestedDealID: UUID,
        activeDealID: UUID?,
        requestedUserID: UUID,
        activeUserID: UUID?
    ) -> Bool {
        requestGeneration == activeGeneration &&
            requestedDealID == activeDealID &&
            requestedUserID == activeUserID
    }

    static func acceptsStageChange(
        requestedDealID: UUID,
        currentDealID: UUID?,
        requestedUserID: UUID?,
        activeUserID: UUID?
    ) -> Bool {
        requestedDealID == currentDealID &&
            requestedUserID != nil &&
            requestedUserID == activeUserID
    }
}

enum CreatorDealWorkspaceInitialSection: Equatable {
    case agreement
    case completionReview
    case deliverables

    var scrollTargetID: String {
        switch self {
        case .agreement: "deal-agreement"
        case .completionReview: "payment-status"
        case .deliverables: "deal-deliverables"
        }
    }

    func resolvedScrollTargetID(completionPanelEnabled: Bool, deliverablesEnabled: Bool) -> String {
        switch self {
        case .completionReview where completionPanelEnabled: "completion-review"
        case .deliverables where !deliverablesEnabled: "campaign-brief"
        default: scrollTargetID
        }
    }
}

struct CreatorDealWorkspaceView: View {
    let dealID: UUID
    var initialSection: CreatorDealWorkspaceInitialSection? = nil
    var expectedSnapshot: CreatorDealWorkspaceExpectedSnapshot? = nil
    var expectedOwnerID: UUID? = nil

    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @State private var workspace: CreatorDealWorkspace?
    @State private var media = CreatorDealWorkspaceMedia.empty
    @State private var shopPhotoRetries: [Int: (id: UUID, inProgress: Bool)] = [:]
    @State private var loading = true
    @State private var refreshing = false
    @State private var unavailable = false
    @State private var failed = false
    @State private var sessionUnavailable = false
    @State private var generation = 0
    @State private var stageRevision = 0
    @State private var stateDealID: UUID?
    @State private var loadedUserID: UUID?
    @State private var requestedUserID: UUID?
    @State private var didScrollToInitialSection = false
    @State private var postTrackingRoute: CreatorCampaignPostTrackingRoute?

    private var dark: Bool { colorScheme == .dark }
    private var ink: Color { dark ? CosignTheme.darkInk : CosignTheme.ink }
    private var muted: Color { dark ? CosignTheme.darkMuted : CosignTheme.muted }
    private var chatReady: Bool {
        CosignBackend.dealCommunicationEnabled(.creatorConversation)
    }
    private var roomReady: Bool {
        CosignBackend.dealCommunicationEnabled(.creatorRoom)
    }
    private var deliverablesReady: Bool {
        DealDeliverablesView.isEnabled(for: .creator)
    }
    private var currentActorID: UUID? {
        guard let ownerID = try? CosignBackend.client.auth.currentSession?.user.id,
              expectedOwnerID == nil || expectedOwnerID == ownerID else { return nil }
        return ownerID
    }

    var body: some View {
        let actorID = currentActorID
        let actorMatchesWorkspace = loadedUserID != nil && loadedUserID == actorID
        let currentWorkspace = workspace.flatMap {
            $0.deal_id == dealID && actorMatchesWorkspace ? $0 : nil
        }
        let stateMatchesDeal = stateDealID == dealID

        ScrollViewReader { proxy in
            ZStack {
                (dark ? CosignTheme.darkCanvas : CosignTheme.canvas).ignoresSafeArea()
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        header
                        if sessionUnavailable {
                            statePanel("Sign in again to view this deal.", symbol: "lock")
                            Button("Back to my deals") { dismiss() }
                                .buttonStyle(.bordered)
                                .tint(CosignTheme.selectionAccent(isDark: dark))
                                .frame(maxWidth: .infinity, minHeight: 48)
                        } else if !stateMatchesDeal || (!actorMatchesWorkspace && !failed) ||
                            (loading && currentWorkspace == nil) {
                            statePanel("Loading this deal…", symbol: "briefcase", isLoading: true)
                                .accessibilityAddTraits(.updatesFrequently)
                        } else if unavailable {
                            statePanel("This deal isn’t available for this account.", symbol: "lock.slash")
                            Button("Back to my deals") { dismiss() }
                                .buttonStyle(.bordered)
                                .tint(CosignTheme.selectionAccent(isDark: dark))
                                .frame(maxWidth: .infinity, minHeight: 48)
                        } else if let workspace = currentWorkspace {
                            if refreshing {
                                refreshStatusNotice
                            } else if failed {
                                refreshFailureNotice
                            }
                            if CosignBackend.isProduction {
                                if CosignBackend.dealAgreementsEnabled {
                                    agreementSection(workspace, proxy: proxy, actorID: actorID)
                                } else {
                                    dealHeader(workspace, proxy: proxy, agreementStep: nil)
                                }
                            } else {
                                dealWorkflow(workspace, proxy: proxy, actorID: actorID)
                            }
                            if CosignBackend.dealPaymentRecordsEnabled, let actorID {
                                DealPaymentRecordsView(dealID: workspace.deal_id, expectedOwnerID: actorID)
                                    .id("payment-status")
                            }
                            briefSection(workspace)
                                .id("campaign-brief")
                            if let actorID, let platform = workspace.campaignPostTrackingPlatform {
                                Button {
                                    guard currentActorID == actorID,
                                          let session = EmailAuthService.activeRecoveryIdentity,
                                          session.sessionID != nil, session.ownerID == actorID else { return }
                                    postTrackingRoute = CreatorCampaignPostTrackingRoute(
                                        dealID: workspace.deal_id, platform: platform, session: session
                                    )
                                } label: {
                                    Label("Match \(CreatorCampaignPostPlatform.displayName(platform)) posts", systemImage: "link")
                                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                                }
                                .buttonStyle(.bordered)
                                .tint(CosignTheme.selectionAccent(isDark: dark))
                                .accessibilityIdentifier("creator-deal-match-posts")
                            }
                            if CosignBackend.isProduction && deliverablesReady {
                                dealDeliverables(workspace, proxy: proxy, actorID: actorID)
                            }
                            if DealCompletionDisputeAvailability.participantReady, let actorID,
                               DealCompletionWorkspaceView.isRelevant(workspace.deal_stage) {
                                DealCompletionWorkspaceView(
                                    dealID: workspace.deal_id, workspaceID: nil, expectedOwnerID: actorID,
                                    observedStage: workspace.deal_stage,
                                    onStageChange: { updatedStage in
                                        applyStageChange(updatedStage, for: workspace.deal_id, ownerID: actorID)
                                    }
                                )
                                .id("completion-review")
                            }
                            if chatReady || roomReady {
                                connectionSection(workspace)
                                    .id("deal-messages")
                            }
                        } else if failed {
                            stateActions
                        }
                    }
                    .frame(maxWidth: CosignTheme.workspaceContentMaxWidth, alignment: .leading)
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, CosignTheme.mobileContentInset)
                    .padding(.top, 12)
                    .padding(.bottom, 30)
                }
                .scrollIndicators(.hidden)
                .refreshable { await load(for: dealID) }
                .onChange(of: currentWorkspace?.deal_id) { _, updatedDealID in
                    guard let updatedDealID else {
                        didScrollToInitialSection = false
                        return
                    }
                    guard initialSection != .agreement,
                          !(initialSection == .deliverables && deliverablesReady) else { return }
                    Task { @MainActor in
                        // Let SwiftUI insert the authorized workspace sections
                        // before asking the scroll proxy to resolve the target.
                        await Task.yield()
                        scrollToInitialSection(using: proxy, requestedDealID: updatedDealID, ownerID: actorID)
                    }
                }
            }
        }
        .toolbar(.hidden, for: .navigationBar)
        .sheet(item: $postTrackingRoute) { route in
            if route.dealID == dealID && route.ownerID == currentActorID
                && EmailAuthService.activeRecoveryIdentity == route.session {
                CreatorCampaignPostTrackingSheet(route: route, appearance: .system, refreshOnOpen: false)
            }
        }
        .onChange(of: currentWorkspace?.campaignPostTrackingPlatform) { _, platform in
            if postTrackingRoute?.platform != platform { postTrackingRoute = nil }
        }
        .onAppear {
            guard let analyticsOwnerID = ProductAnalyticsService.currentAuthenticatedActorID else { return }
            Task { await ProductAnalyticsService.recordPageView(.creatorDealDetail, expectedActorID: analyticsOwnerID) }
        }
        .task(id: "\(dealID.uuidString):\(currentActorID?.uuidString ?? "signed-out")") {
            await load(for: dealID)
        }
        .onChange(of: dealID) { _, _ in
            didScrollToInitialSection = false
            postTrackingRoute = nil
        }
        .onChange(of: scenePhase) { oldPhase, newPhase in
            guard CreatorDealWorkspaceStatePolicy.shouldRefreshOnForeground(
                wasActive: oldPhase == .active,
                isActive: newPhase == .active
            ) else { return }
            Task { await load(for: dealID) }
        }
        .task { await watchAuthChanges() }
    }

    @ViewBuilder private func dealWorkflow(
        _ workspace: CreatorDealWorkspace, proxy: ScrollViewProxy, actorID: UUID?
    ) -> some View {
        agreementSection(workspace, proxy: proxy, actorID: actorID)
        if !CosignBackend.dealPaymentRecordsEnabled {
            DealPaymentStatusView(
                dealID: workspace.deal_id,
                role: .creator,
                stage: workspace.deal_stage,
                showsCompletionActions: !DealCompletionDisputeAvailability.participantReady,
                onStageChange: { updatedStage in
                    applyStageChange(updatedStage, for: workspace.deal_id, ownerID: actorID)
                }
            )
            .id("payment-status")
        }
        if DealReviewView.isEnabled(for: .creator) {
            DealReviewView(
                dealID: workspace.deal_id,
                role: .creator,
                completed: workspace.deal_stage == .completed
                    || workspace.deal_stage == .readOnlyArchive
            )
        }
        dealDeliverables(workspace, proxy: proxy, actorID: actorID)
    }

    private func agreementSection(
        _ workspace: CreatorDealWorkspace, proxy: ScrollViewProxy, actorID: UUID?
    ) -> some View {
        DealContractLifecycleView(
            dealID: workspace.deal_id,
            stage: workspace.deal_stage,
            expectedCampaignID: workspace.campaign_id,
            expectedCampaignVersion: workspace.campaign_version,
            expectedCampaignKind: workspace.campaign_type,
            onStageChange: { updatedStage in
                applyStageChange(updatedStage, for: workspace.deal_id, ownerID: actorID)
            },
            onPanelReady: {
                guard initialSection == .agreement else { return }
                await Task.yield()
                scrollToInitialSection(
                    using: proxy,
                    requestedDealID: workspace.deal_id,
                    ownerID: actorID
                )
            }
        ) { agreementStep in
            dealHeader(workspace, proxy: proxy, agreementStep: agreementStep)
        }
    }

    private func dealDeliverables(
        _ workspace: CreatorDealWorkspace, proxy: ScrollViewProxy, actorID: UUID?
    ) -> some View {
        DealDeliverablesView(
            dealID: workspace.deal_id,
            role: .creator,
            expectedOwnerID: expectedOwnerID,
            dealStage: workspace.deal_stage,
            onStageChange: { updatedStage in
                applyStageChange(updatedStage, for: workspace.deal_id, ownerID: actorID)
            },
            onPanelReady: {
                guard initialSection == .deliverables else { return }
                scrollToInitialSection(using: proxy, requestedDealID: workspace.deal_id, ownerID: actorID)
            }
        )
        .id("deal-deliverables")
    }

    @MainActor private func scrollToInitialSection(
        using proxy: ScrollViewProxy,
        requestedDealID: UUID,
        ownerID: UUID?
    ) {
        guard let initialSection,
              !Task.isCancelled,
              dealID == requestedDealID,
              workspace?.deal_id == requestedDealID,
              ownerID != nil, ownerID == loadedUserID,
              loadedUserID == currentActorID,
              !didScrollToInitialSection else { return }
        let sectionID = initialSection.resolvedScrollTargetID(
            completionPanelEnabled: DealCompletionDisputeAvailability.participantReady,
            deliverablesEnabled: deliverablesReady
        )
        if reduceMotion {
            proxy.scrollTo(sectionID, anchor: .top)
        } else {
            withAnimation(.easeInOut(duration: 0.3)) {
                proxy.scrollTo(sectionID, anchor: .top)
            }
        }
        didScrollToInitialSection = true
    }

    private var header: some View {
        HStack(spacing: 12) {
            Button { dismiss() } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 17, weight: .semibold))
                    .frame(width: 44, height: 44)
                    .background {
                        let shape = Circle()
                        if dark {
                            shape.fill(.ultraThinMaterial)
                        } else {
                            shape.fill(CosignTheme.contentGlassWash)
                        }
                    }
                    .overlay(Circle().strokeBorder(
                        CosignTheme.contentBorderStyle(isDark: dark),
                        lineWidth: 1
                    ))
            }
            .accessibilityLabel("Back to my deals")
            .buttonStyle(.plain)
            .foregroundStyle(CosignTheme.selectionAccent(isDark: dark))
            Text("Deal details")
                .font(.headline.weight(.semibold))
                .foregroundStyle(ink)
            Spacer()
        }
    }

    @ViewBuilder private var stateActions: some View {
        statePanel("This deal workspace couldn’t load.", symbol: "wifi.slash")
        Button {
            Task { await load(for: dealID) }
        } label: {
            Label("Try again", systemImage: "arrow.clockwise")
                .font(.subheadline.weight(.semibold))
                .frame(maxWidth: .infinity, minHeight: 48)
        }
        .buttonStyle(.borderedProminent)
        .tint(CosignTheme.selectionAccent(isDark: dark))
    }

    private var refreshFailureNotice: some View {
        Button {
            Task { await load(for: dealID) }
        } label: {
            HStack(spacing: 9) {
                Image(systemName: "arrow.clockwise")
                    .font(.caption.weight(.semibold))
                    .accessibilityHidden(true)
                Text("Couldn’t refresh this deal.")
                    .font(.footnote.weight(.medium))
                Spacer(minLength: 4)
                Text("Retry")
                    .font(.footnote.weight(.semibold))
            }
            .foregroundStyle(dark ? CosignTheme.darkWarningInk : CosignTheme.warningInk)
            .padding(.horizontal, 14)
            .frame(maxWidth: .infinity, minHeight: 44)
            .background(workspaceStatusSurface(cornerRadius: 13))
            .contentShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityHint("Reloads the deal")
    }

    private var refreshStatusNotice: some View {
        HStack(spacing: 9) {
            ProgressView()
                .controlSize(.small)
                .accessibilityHidden(true)
            Text("Refreshing this deal…")
                .font(.footnote.weight(.medium))
                .accessibilityAddTraits(.updatesFrequently)
            Spacer(minLength: 0)
        }
        .foregroundStyle(muted)
        .padding(.horizontal, 14)
        .frame(maxWidth: .infinity, minHeight: 44)
        .background(workspaceStatusSurface(cornerRadius: 13))
        .accessibilityElement(children: .combine)
    }

    private func dealHeader(
        _ workspace: CreatorDealWorkspace,
        proxy: ScrollViewProxy,
        agreementStep: CreatorDealAgreementStep?
    ) -> some View {
        VStack(alignment: .leading, spacing: 15) {
            identity(workspace)

            VStack(alignment: .leading, spacing: 10) {
                Text(nonempty(workspace.title) ?? "Campaign")
                    .font(dynamicTypeSize.isAccessibilitySize
                          ? .largeTitle.weight(.bold)
                          : .system(size: 29, weight: .bold, design: .rounded))
                    .tracking(dynamicTypeSize.isAccessibilitySize ? 0 : -0.7)
                    .foregroundStyle(ink)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)

                campaignTypeBadge(workspace.campaign_type)

                Label("\(workspace.deal_origin == .brandOutreach ? "Brand invitation" : "Application accepted") · \(CreatorDealWorkspaceService.dateLabel(workspace.accepted_at) ?? "Date unavailable")", systemImage: "calendar")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(muted)
                    .fixedSize(horizontal: false, vertical: true)

                DealWorkflowProgressView(
                    stage: workspace.deal_stage,
                    audience: .creator,
                    origin: workspace.deal_origin,
                    agreementStep: agreementStep
                )

                if !CosignBackend.isProduction || agreementStep != nil {
                    nextStepNotice(workspace, proxy: proxy, agreementStep: agreementStep)
                }
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(workspaceGlassSurface(cornerRadius: 20, emphasized: true))
    }

    private func identity(_ workspace: CreatorDealWorkspace) -> some View {
        HStack(alignment: .center, spacing: 12) {
            ZStack {
                Circle().fill(CosignTheme.selectionSurface(isDark: dark))
                if let url = media.brandAvatarURL {
                    AsyncImage(url: url) { image in image.resizable().scaledToFill() }
                    placeholder: { Text(initial(workspace.brand_display_name)) }
                } else {
                    Text(initial(workspace.brand_display_name))
                        .font(.subheadline.weight(.bold)).foregroundStyle(CosignTheme.purple)
                }
            }
            .frame(width: 48, height: 48).clipShape(Circle())
            .overlay(Circle().strokeBorder(dark ? .white.opacity(0.14) : .white.opacity(0.9), lineWidth: 2))
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(workspace.brand_display_name)
                    .font(.headline.weight(.semibold)).foregroundStyle(ink)
                    .fixedSize(horizontal: false, vertical: true)
                if let handle = nonempty(workspace.brand_handle) {
                    Text("@\(handle)")
                        .font(.caption).foregroundStyle(muted)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func campaignTypeBadge(_ type: CosignCampaignType) -> some View {
        Label(campaignTypeLabel(type), systemImage: campaignTypeSymbol(type))
            .font(.caption.weight(.medium))
            .foregroundStyle(muted)
            .padding(.horizontal, 9)
            .frame(minHeight: 30)
            .background(dark ? CosignTheme.darkSoftSurface : CosignTheme.softSurface, in: Capsule())
            .fixedSize(horizontal: false, vertical: true)
    }

    private func campaignTypeSymbol(_ type: CosignCampaignType) -> String {
        switch type {
        case .tiktokShop: "bag"
        case .ugc: "video"
        case .metaAds: "chart.line.uptrend.xyaxis"
        }
    }

    private func nextStepNotice(
        _ workspace: CreatorDealWorkspace,
        proxy: ScrollViewProxy,
        agreementStep: CreatorDealAgreementStep?
    ) -> some View {
        return Group {
            if let step = nextStep(workspace, agreementStep: agreementStep),
               step.sectionID != "payment-status" || !CosignBackend.isProduction || CosignBackend.dealPaymentRecordsEnabled {
                VStack(alignment: .leading, spacing: 12) {
                    ViewThatFits(in: .horizontal) {
                        HStack(alignment: .center, spacing: 10) {
                            nextStepMark(step)
                            nextStepCopy(step)
                            nextStepButton(step, proxy: proxy, fullWidth: false)
                        }
                        VStack(alignment: .leading, spacing: 10) {
                            HStack(alignment: .top, spacing: 10) {
                                nextStepMark(step)
                                nextStepCopy(step)
                            }
                            nextStepButton(step, proxy: proxy, fullWidth: true)
                        }
                    }
                }
                .padding(.top, 14)
                .overlay(alignment: .top) {
                    Capsule()
                        .fill(dark ? .white.opacity(0.13) : CosignTheme.softBorder)
                        .frame(height: 1)
                }
            }
        }
    }

    private func nextStepMark(_ step: CreatorDealNextStep) -> some View {
        Image(systemName: step.symbol)
            .font(.system(size: 16, weight: .semibold))
            .foregroundStyle(CosignTheme.selectionAccent(isDark: dark))
            .frame(width: 38, height: 38)
            .background(
                CosignTheme.selectionSurface(isDark: dark),
                in: RoundedRectangle(cornerRadius: 13, style: .continuous)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .strokeBorder(dark ? .white.opacity(0.12) : .white.opacity(0.9), lineWidth: 1)
            }
            .accessibilityHidden(true)
    }

    private func nextStepCopy(_ step: CreatorDealNextStep) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text("Next")
                .font(.caption.weight(.semibold))
                .foregroundStyle(CosignTheme.selectionAccent(isDark: dark))
            Text(step.title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(ink)
                .fixedSize(horizontal: false, vertical: true)
            Text(step.detail)
                .font(.caption)
                .foregroundStyle(muted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private func nextStepButton(_ step: CreatorDealNextStep,
                                proxy: ScrollViewProxy,
                                fullWidth: Bool) -> some View {
        Button {
            if reduceMotion {
                proxy.scrollTo(step.sectionID, anchor: .top)
            } else {
                withAnimation(.easeInOut(duration: 0.32)) {
                    proxy.scrollTo(step.sectionID, anchor: .top)
                }
            }
        } label: {
            HStack(spacing: 8) {
                Text(step.actionTitle)
                    .font(.footnote.weight(.semibold))
                Image(systemName: "arrow.down")
                    .font(.caption.weight(.bold))
                    .accessibilityHidden(true)
            }
            .foregroundStyle(CosignTheme.selectionAccent(isDark: dark))
            .padding(.horizontal, fullWidth ? 14 : 11)
            .frame(minHeight: 44)
            .frame(maxWidth: fullWidth ? .infinity : nil)
            .background(workspaceGlassControl())
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("creator.deal.next-step")
        .accessibilityHint("Scrolls to the related deal section")
    }

    private func briefSection(_ workspace: CreatorDealWorkspace) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            briefHeading(workspace)
            if let brief = nonempty(workspace.brief) { textBlock(brief) }
            if let requirements = nonempty(workspace.requirements) {
                labeled("Requirements", value: requirements)
            }
            if let flatFee = money(workspace.flat_pay_minor, workspace.currency_code) {
                labeled("Flat fee", value: flatFee)
            }
            if let terms = nonempty(workspace.commission_terms) {
                labeled("Commission", value: terms)
            }
            if let terms = nonempty(workspace.product_terms) {
                labeled("Product terms", value: terms)
            }
            if let terms = nonempty(workspace.reimbursement_terms) {
                labeled("Reimbursement", value: terms)
            }
            if let shop = workspace.shop_details {
                if let name = nonempty(shop.product_name) {
                    labeled("Product", value: name)
                }
                if let url = CreatorDealWorkspaceService.safeHTTPSURL(shop.shop_product_url) {
                    Link("View product", destination: url)
                        .foregroundStyle(CosignTheme.purple)
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .contentShape(Rectangle())
                        .accessibilityLabel("View product, opens in browser")
                }
                if let url = CreatorDealWorkspaceService.safeHTTPSURL(shop.product_video_url) {
                    Link("View product video", destination: url)
                        .foregroundStyle(CosignTheme.purple)
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .contentShape(Rectangle())
                        .accessibilityLabel("View product video, opens in browser")
                }
            }
            if let metaAds = workspace.meta_ads_details {
                if let scope = nonempty(metaAds.creative_scope) {
                    labeled("Creative scope", value: scope)
                }
                if let budget = money(
                    metaAds.planned_ad_budget_minor,
                    metaAds.ad_budget_currency_code
                ) {
                    labeled("Planned ad budget", value: budget)
                }
                if let terms = nonempty(metaAds.usage_terms) {
                    labeled("Meta Ads usage terms", value: terms)
                }
            }
            if let ugc = workspace.ugc_details {
                VStack(alignment: .leading, spacing: 9) {
                    Text("UGC requirements")
                        .font(.subheadline.weight(.semibold)).foregroundStyle(ink)
                    if let accountSetup = nonempty(ugc.creator_account_setup) {
                        labeled("Creator account", value: creatorAccountSetupLabel(accountSetup))
                    }
                    if let followers = ugc.follower_minimum {
                        labeled("Minimum followers", value: NumberFormatter.localizedString(
                            from: NSNumber(value: followers), number: .decimal
                        ))
                    }
                    if let accountAge = nonempty(ugc.account_age_minimum) {
                        labeled("Minimum account age", value: accountAgeLabel(accountAge))
                    }
                    if let postingModel = nonempty(ugc.posting_model) {
                        labeled("Posting model", value: postingModel)
                    }
                    if let platform = nonempty(ugc.required_platform) {
                        labeled("Platform", value: platform)
                    }
                    if let revisions = ugc.revision_rounds {
                        labeled("Revision rounds", value: String(revisions))
                    }
                    if let usageTerms = nonempty(ugc.usage_terms) {
                        labeled("Usage terms", value: usageTerms)
                    }
                }
            }
            if let deliverables = nonempty(workspace.deliverables_summary) {
                labeled("Deliverables overview", value: deliverables)
            }
            // The deliverables panel below is the actionable, current version.
            // Keep the brief checklist only when that panel is unavailable.
            if !deliverablesReady, !workspace.deliverable_items.isEmpty {
                VStack(alignment: .leading, spacing: 9) {
                    Text("Deliverable checklist")
                        .font(.subheadline.weight(.semibold)).foregroundStyle(ink)
                    ForEach(Array(workspace.deliverable_items.enumerated()), id: \.element.id) { index, item in
                        HStack(alignment: .top, spacing: 10) {
                            Text("\(index + 1)")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(CosignTheme.purple)
                                .frame(width: 27, height: 27)
                                .background(CosignTheme.selectionSurface(isDark: dark),
                                            in: Circle())
                                .accessibilityHidden(true)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(item.title)
                                    .font(.subheadline.weight(.semibold)).foregroundStyle(ink)
                                if let instructions = nonempty(item.instructions) {
                                    textBlock(instructions)
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .padding(.vertical, 4)
                    }
                }
            }
            if let rights = nonempty(workspace.rights_summary) {
                labeled("Usage and rights", value: rights)
            }
            if let accounts = nonempty(workspace.account_requirements) {
                labeled("Account requirements", value: accounts)
            }
            if let platforms = workspace.required_two_account_platforms,
               !platforms.isEmpty {
                labeled("Required verified accounts", value:
                    "Two accounts each on " + platforms.map(socialPlatformLabel).joined(separator: ", ") + ".")
            }
            if let dueAt = workspace.due_at,
               let date = CampaignDeadlinePresentation.label(dueAt) {
                labeled("Campaign due date", value: date)
            }
            if workspace.campaign_type == .tiktokShop {
                ForEach(workspace.shop_images.sorted { $0.position < $1.position }) { photo in
                    shopPhoto(position: photo.position)
                }
            }
            let visibleExamples = workspace.examples.filter { example in
                nonempty(example.note) != nil ||
                    CreatorDealWorkspaceService.safeHTTPSURL(example.reference_url) != nil
            }
            if !visibleExamples.isEmpty {
                VStack(alignment: .leading, spacing: 9) {
                    Text("Brand references").font(.subheadline.weight(.semibold)).foregroundStyle(ink)
                    ForEach(visibleExamples) { example in
                        VStack(alignment: .leading, spacing: 4) {
                            if let url = CreatorDealWorkspaceService.safeHTTPSURL(example.reference_url) {
                                Link("Open reference \(example.position)", destination: url)
                                    .font(.footnote.weight(.semibold))
                                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                                    .contentShape(Rectangle())
                                    .accessibilityLabel("Open reference \(example.position), opens in browser")
                            }
                            if let note = nonempty(example.note) { textBlock(note) }
                        }
                    }
                }
            }
            if !hasBriefDetails(workspace) {
                Text("No brief details are available yet.")
                    .font(.footnote).foregroundStyle(muted)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(workspaceGlassSurface(cornerRadius: CosignTheme.featuredRadius))
    }

    @ViewBuilder private func shopPhoto(position: Int) -> some View {
        Group {
            if shopPhotoRetries[position]?.inProgress == true || media.shopImageURLs == nil {
                shopPhotoLoading(position: position)
            } else if let url = media.shopImageURLs?[position] {
                AsyncImage(url: url) { phase in
                    switch phase {
                    case .success(let image):
                        image.resizable().scaledToFit()
                            .frame(maxWidth: .infinity, maxHeight: 240)
                            .accessibilityLabel("Campaign product \(position)")
                    case .empty:
                        shopPhotoLoading(position: position)
                    default:
                        shopPhotoFailure(position: position)
                    }
                }
                .id(shopPhotoRetries[position]?.id)
            } else {
                shopPhotoFailure(position: position)
            }
        }
        .frame(maxWidth: .infinity)
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .accessibilityIdentifier("creator-deal.shop-photo.\(position)")
    }

    private func shopPhotoLoading(position: Int) -> some View {
        ProgressView().frame(maxWidth: .infinity, minHeight: 112)
            .accessibilityLabel("Loading product image \(position)")
    }

    private func shopPhotoFailure(position: Int) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            Label("Product image \(position) couldn’t load", systemImage: "photo")
                .font(.footnote).foregroundStyle(muted)
                .fixedSize(horizontal: false, vertical: true)
            Button("Retry image") { Task { await retryShopPhoto(position: position) } }
                .font(.footnote.weight(.semibold))
                .foregroundStyle(CosignTheme.selectionAccent(isDark: dark))
                .frame(minHeight: 44)
                .disabled(refreshing)
                .accessibilityLabel("Retry product image \(position)")
        }
        .frame(maxWidth: .infinity, minHeight: 112, alignment: .leading)
        .padding(14)
    }

    @MainActor private func retryShopPhoto(position: Int) async {
        guard !refreshing, shopPhotoRetries[position]?.inProgress != true,
              let workspace, workspace.deal_id == dealID, workspace.campaign_type == .tiktokShop,
              let ownerID = loadedUserID, ownerID == currentActorID,
              let photo = workspace.shop_images.first(where: { $0.position == position }) else { return }
        let request = generation
        let retryID = UUID()
        shopPhotoRetries[position] = (retryID, true)
        defer {
            if shopPhotoRetries[position]?.id == retryID {
                shopPhotoRetries[position] = (retryID, false)
            }
        }
        let urls = await CreatorDealWorkspaceService.shopImageURLs(
            for: [photo], campaignID: workspace.campaign_id, expectedOwnerID: ownerID
        )
        guard !Task.isCancelled, shopPhotoRetries[position]?.id == retryID,
              CreatorDealWorkspaceStatePolicy.acceptsResponse(
                requestGeneration: request, activeGeneration: generation,
                requestedDealID: workspace.deal_id, activeDealID: stateDealID,
                requestedUserID: ownerID, activeUserID: currentActorID
              ) else { return }
        media.shopImageURLs?[position] = urls[position]
    }

    private func briefHeading(_ workspace: CreatorDealWorkspace) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 9) {
                briefIcon
                Text("Campaign brief")
                    .font(.title3.weight(.bold))
                    .foregroundStyle(ink)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 8)
                versionBadge(workspace.campaign_version)
            }
            VStack(alignment: .leading, spacing: 9) {
                HStack(spacing: 9) {
                    briefIcon
                    Text("Campaign brief")
                        .font(.title3.weight(.bold))
                        .foregroundStyle(ink)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityAddTraits(.isHeader)
                }
                versionBadge(workspace.campaign_version)
            }
        }
    }

    private var briefIcon: some View {
        Image(systemName: "doc.text")
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(CosignTheme.selectionAccent(isDark: dark))
            .frame(width: 38, height: 38)
            .background(CosignTheme.selectionSurface(isDark: dark),
                        in: RoundedRectangle(cornerRadius: 13, style: .continuous))
            .accessibilityHidden(true)
    }

    private func versionBadge(_ version: Int) -> some View {
        Text("Version \(version)")
            .font(.caption.weight(.semibold))
            .foregroundStyle(muted)
            .padding(.horizontal, 10)
            .frame(minHeight: 32)
            .background(dark ? CosignTheme.darkSoftSurface : CosignTheme.softSurface,
                        in: Capsule())
            .accessibilityLabel("Campaign brief version \(version)")
    }

    private func connectionSection(_ workspace: CreatorDealWorkspace) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            Text("Messages")
                .font(.title3.weight(.bold))
                .foregroundStyle(ink)
                .accessibilityAddTraits(.isHeader)
            ViewThatFits(in: .horizontal) {
                connectionLinks(workspace, vertical: false)
                connectionLinks(workspace, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(15)
        .background(workspaceGlassSurface(cornerRadius: 17))
    }

    @ViewBuilder private func connectionLinks(_ workspace: CreatorDealWorkspace,
                                               vertical: Bool) -> some View {
        let links = Group {
            if chatReady {
                NavigationLink {
                    DealConversationView(dealID: workspace.deal_id,
                        counterpartyName: workspace.brand_display_name,
                        campaignTitle: workspace.title ?? "Campaign",
                        deliverablesRole: .creator)
                } label: {
                    connectionLink("Message brand", symbol: "bubble.left.and.bubble.right")
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Open conversation with \(workspace.brand_display_name)")
            }
            if roomReady {
                NavigationLink {
                    CampaignRoomView(campaignID: workspace.campaign_id,
                        workspaceID: nil, dealID: workspace.deal_id)
                } label: {
                    connectionLink("Campaign room", symbol: "rectangle.3.group")
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Open campaign room")
            }
        }
        if vertical {
            VStack(spacing: 8) { links }
        } else {
            HStack(spacing: 9) { links }
        }
    }

    private func connectionLink(_ title: String, symbol: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: symbol)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(CosignTheme.purple)
                .accessibilityHidden(true)
            Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(ink)
            Spacer(minLength: 0)
            Image(systemName: "arrow.up.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(muted)
                .accessibilityHidden(true)
        }
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .padding(.horizontal, 12)
        .background(CosignTheme.selectionSurface(isDark: dark),
                    in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func nextStep(
        _ workspace: CreatorDealWorkspace,
        agreementStep: CreatorDealAgreementStep?
    ) -> CreatorDealNextStep? {
        if let agreementStep {
            let sectionID = CreatorDealWorkspaceInitialSection.agreement.scrollTargetID
            switch agreementStep {
            case .checking:
                return nil
            case .preparing:
                return CreatorDealNextStep(
                    title: "Contract being prepared",
                    detail: "The Brand will send the agreement here when it’s ready.",
                    symbol: "doc.text", actionTitle: "View brief", sectionID: "campaign-brief"
                )
            case .review:
                return CreatorDealNextStep(
                    title: "Review the agreement",
                    detail: "Read the terms the Brand sent and confirm your review.",
                    symbol: "doc.text.magnifyingglass", actionTitle: "Review agreement", sectionID: sectionID
                )
            case .sign:
                return CreatorDealNextStep(
                    title: "Sign the agreement",
                    detail: "Review the consent statement before adding your signature.",
                    symbol: "signature", actionTitle: "View signature", sectionID: sectionID
                )
            case .start:
                return CreatorDealNextStep(
                    title: "Start work",
                    detail: "Both parties have signed. Start work to open submissions.",
                    symbol: "play.circle", actionTitle: "Go to start", sectionID: sectionID
                )
            case .details:
                return CreatorDealNextStep(
                    title: "Agreement status",
                    detail: "Open the agreement to check what’s needed.",
                    symbol: "doc.text", actionTitle: "View agreement", sectionID: sectionID
                )
            }
        }
        let hasCurrentStructuredDeliverables = CreatorDealWorkspaceStatePolicy.usesDeliverablesSection(
            isEnabled: deliverablesReady,
            hasStructuredDeliverables: hasStructuredDeliverables(workspace)
        )
        let workSectionID = hasCurrentStructuredDeliverables ? "deal-deliverables" : "campaign-brief"
        let workActionTitle = hasCurrentStructuredDeliverables ? "View deliverables" : "View brief"
        switch workspace.deal_stage {
        case .acceptedOrOutreach:
            return CreatorDealNextStep(
                title: "Review the campaign brief",
                detail: "Check the scope and deliverables before work starts.",
                symbol: "doc.text.magnifyingglass",
                actionTitle: "View brief",
                sectionID: "campaign-brief"
            )
        case .contractPending, .signedPreStart:
            return nil
        case .inProgress:
            if hasCurrentStructuredDeliverables {
                return CreatorDealNextStep(
                    title: "Submit or update a deliverable",
                    detail: "Add the next link or respond to the Brand’s requested changes.",
                    symbol: "arrow.up.doc",
                    actionTitle: "View deliverables",
                    sectionID: "deal-deliverables"
                )
            }
            return CreatorDealNextStep(
                title: "Review delivery instructions",
                detail: "Check the brief for the agreed way to submit your work.",
                symbol: "doc.text.magnifyingglass",
                actionTitle: "View brief",
                sectionID: "campaign-brief"
            )
        case .creatorMarkedComplete:
            return CreatorDealNextStep(
                title: "Waiting for Brand review",
                detail: "Check the submitted links for review updates.",
                symbol: "eye",
                actionTitle: workActionTitle,
                sectionID: workSectionID
            )
        case .brandDispute:
            return CreatorDealNextStep(
                title: "Completion is under review",
                detail: "Review the deliverable details below.",
                symbol: "exclamationmark.bubble",
                actionTitle: workActionTitle,
                sectionID: workSectionID
            )
        case .approved:
            return CreatorDealNextStep(
                title: "Completion approved",
                detail: "Check the signed obligation and payment status below.",
                symbol: "checkmark.seal",
                actionTitle: "View payment status",
                sectionID: "payment-status"
            )
        case .paymentDue:
            return CreatorDealNextStep(
                title: "Payment due",
                detail: "Review the signed obligation and receipt status below.",
                symbol: "creditcard",
                actionTitle: "View payment status",
                sectionID: "payment-status"
            )
        case .paymentInProgress:
            return CreatorDealNextStep(
                title: "Payment tracking",
                detail: "Only provider records confirm receipt.",
                symbol: "creditcard",
                actionTitle: "View payment status",
                sectionID: "payment-status"
            )
        case .completed, .readOnlyArchive:
            return nil
        }
    }

    @MainActor private func applyStageChange(
        _ stage: CosignDealStage, for requestedDealID: UUID, ownerID: UUID?
    ) {
        guard ownerID == loadedUserID,
              CreatorDealWorkspaceStatePolicy.acceptsStageChange(
            requestedDealID: requestedDealID,
            currentDealID: workspace?.deal_id,
            requestedUserID: ownerID,
            activeUserID: currentActorID
        ) else { return }
        stageRevision += 1
        workspace?.deal_stage = stage
    }

    private func hasBriefDetails(_ workspace: CreatorDealWorkspace) -> Bool {
        nonempty(workspace.brief) != nil ||
            nonempty(workspace.requirements) != nil ||
            nonempty(workspace.deliverables_summary) != nil ||
            money(workspace.flat_pay_minor, workspace.currency_code) != nil ||
            nonempty(workspace.commission_terms) != nil ||
            nonempty(workspace.product_terms) != nil ||
            nonempty(workspace.reimbursement_terms) != nil ||
            nonempty(workspace.ugc_details?.posting_model) != nil ||
            nonempty(workspace.ugc_details?.required_platform) != nil ||
            nonempty(workspace.ugc_details?.creator_account_setup) != nil ||
            workspace.ugc_details?.follower_minimum != nil ||
            nonempty(workspace.ugc_details?.account_age_minimum) != nil ||
            workspace.ugc_details?.revision_rounds != nil ||
            nonempty(workspace.ugc_details?.usage_terms) != nil ||
            nonempty(workspace.shop_details?.product_name) != nil ||
            CreatorDealWorkspaceService.safeHTTPSURL(workspace.shop_details?.shop_product_url) != nil ||
            CreatorDealWorkspaceService.safeHTTPSURL(workspace.shop_details?.product_video_url) != nil ||
            nonempty(workspace.meta_ads_details?.creative_scope) != nil ||
            money(
                workspace.meta_ads_details?.planned_ad_budget_minor,
                workspace.meta_ads_details?.ad_budget_currency_code
            ) != nil ||
            nonempty(workspace.meta_ads_details?.usage_terms) != nil ||
            (!deliverablesReady && !workspace.deliverable_items.isEmpty) ||
            nonempty(workspace.rights_summary) != nil ||
            nonempty(workspace.account_requirements) != nil ||
            !(workspace.required_two_account_platforms?.isEmpty ?? true) ||
            (workspace.due_at.flatMap { CreatorDealWorkspaceService.dateLabel($0) } != nil) ||
            (workspace.campaign_type == .tiktokShop && !workspace.shop_images.isEmpty) ||
            workspace.examples.contains {
                nonempty($0.note) != nil ||
                    CreatorDealWorkspaceService.safeHTTPSURL($0.reference_url) != nil
            }
    }

    private func hasStructuredDeliverables(_ workspace: CreatorDealWorkspace) -> Bool {
        deliverablesReady && !workspace.deliverable_items.isEmpty
    }

    private func statePanel(_ message: String, symbol: String, isLoading: Bool = false) -> some View {
        HStack(alignment: .center, spacing: 13) {
            Group {
                if isLoading {
                    ProgressView().tint(CosignTheme.selectionAccent(isDark: dark))
                } else {
                    Image(systemName: symbol)
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(CosignTheme.selectionAccent(isDark: dark))
                }
            }
            .frame(width: 44, height: 44)
            .background(CosignTheme.selectionSurface(isDark: dark), in: Circle())
            .accessibilityHidden(true)
            Text(message)
                .font(.body.weight(.medium))
                .foregroundStyle(muted)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxWidth: .infinity, minHeight: 78, alignment: .leading)
        .padding(18)
        .background(workspaceGlassSurface(cornerRadius: CosignTheme.featuredRadius))
    }

    private func labeled(_ title: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(ink)
            textBlock(value)
        }
    }

    private func textBlock(_ text: String) -> some View {
        Text(text).font(.footnote).foregroundStyle(muted)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func initial(_ value: String) -> String {
        String(value.prefix(1)).uppercased()
    }

    private func nonempty(_ value: String?) -> String? {
        guard let value = value?.trimmingCharacters(in: .whitespacesAndNewlines),
              !value.isEmpty else { return nil }
        return value
    }

    private func money(_ minorUnits: Int64?, _ currencyCode: String?) -> String? {
        guard let minorUnits, let currencyCode,
              DealPaymentCurrencyPresentation.fractionDigits(
                currencyCode: currencyCode
              ) != nil else { return nil }
        return DealPaymentCurrencyPresentation.amount(
            minorUnits, currencyCode: currencyCode
        )
    }

    @ViewBuilder
    private func workspaceGlassSurface(cornerRadius: CGFloat, emphasized: Bool = false) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        let accent = CosignTheme.selectionAccent(isDark: dark)
        Group {
            if dark {
                // Deal content needs a stable violet plate in every color
                // scheme. System glass/material adds a gray cast behind dense
                // copy, so reserve that treatment for the shared navigation.
                shape.fill(CosignTheme.darkSurface)
                    .overlay {
                        shape.fill(CosignTheme.darkAppearanceAccent.opacity(emphasized ? 0.12 : 0.08))
                    }
            } else {
                shape.fill(CosignTheme.contentGlassWash)
            }
        }
        .overlay {
            if dark {
                shape.strokeBorder(CosignTheme.darkSoftBorder, lineWidth: 1)
            } else {
                shape.strokeBorder(CosignTheme.contentGlassBorder, lineWidth: 0.9)
            }
        }
        .shadow(color: accent.opacity(dark ? 0.09 : 0.07), radius: emphasized ? 19 : 14, x: 0, y: emphasized ? 8 : 5)
    }

    @ViewBuilder
    private func workspaceStatusSurface(cornerRadius: CGFloat) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        if dark {
            shape.fill(CosignTheme.darkSurface)
                .overlay {
                    shape.fill(CosignTheme.darkAppearanceAccent.opacity(0.08))
                }
                .overlay { shape.strokeBorder(CosignTheme.darkSoftBorder, lineWidth: 1) }
        } else {
            shape
                .fill(CosignTheme.contentGlassWash)
                .overlay { shape.strokeBorder(CosignTheme.contentGlassBorder, lineWidth: 1) }
        }
    }

    @ViewBuilder
    private func workspaceGlassControl() -> some View {
        let shape = Capsule()
        if dark {
            shape.fill(CosignTheme.darkSurface)
                .overlay {
                    shape.fill(CosignTheme.darkAppearanceAccent.opacity(0.13))
                }
                .overlay(shape.strokeBorder(CosignTheme.darkSoftBorder, lineWidth: 1))
        } else {
            // This is a content action, not part of the approved navigation
            // glass. Keep its fill opaque and lilac so iOS 26's clear glass
            // doesn't refract the canvas into the gray-looking button seen in
            // the deal workspace capture.
            shape.fill(CosignTheme.contentGlassWash)
                .overlay(shape.strokeBorder(CosignTheme.contentGlassBorder, lineWidth: 1))
        }
    }

    private func campaignTypeLabel(_ type: CosignCampaignType) -> String {
        return switch type {
        case .tiktokShop: "TikTok Shop"
        case .ugc: "UGC"
        case .metaAds: "Meta Ads"
        }
    }

    private func socialPlatformLabel(_ platform: CosignSocialPlatform) -> String {
        switch platform {
        case .tiktok: "TikTok"
        case .tiktokShop: "TikTok Shop"
        case .instagram: "Instagram"
        case .facebook: "Facebook"
        case .youtube: "YouTube"
        }
    }

    private func creatorAccountSetupLabel(_ value: String) -> String {
        switch value {
        case "new_account": "Creator makes a new account for this campaign"
        case "existing_account": "Creator uses an existing account"
        default: value
        }
    }

    private func accountAgeLabel(_ value: String) -> String {
        switch value {
        case "none": "No minimum"
        case "3_months": "3 months"
        case "6_months": "6 months"
        case "1_year": "1 year"
        default: value
        }
    }

    @MainActor private func load(for requestedDealID: UUID) async {
        generation += 1
        let request = generation
        shopPhotoRetries = [:]
        defer {
            // A cancelled pull-to-refresh must not leave the same deal stuck
            // showing a refresh state. An older load cannot clear a newer one.
            if request == generation, stateDealID == requestedDealID {
                refreshing = false
                if media.shopImageURLs == nil {
                    media = CreatorDealWorkspaceMedia(brandAvatarURL: media.brandAvatarURL, shopImageURLs: [:])
                }
            }
        }
        let isSameDeal = stateDealID == requestedDealID &&
            workspace?.deal_id == requestedDealID &&
            loadedUserID != nil && loadedUserID == currentActorID
        stateDealID = requestedDealID
        if !isSameDeal {
            workspace = nil
            loadedUserID = nil
            requestedUserID = nil
            media = .empty
        }
        loading = !isSameDeal
        refreshing = isSameDeal
        failed = false
        unavailable = false
        sessionUnavailable = false
        var requestUserID: UUID?
        do {
            guard let actorID = currentActorID else {
                throw CreatorDealWorkspaceError.accountChanged
            }
            requestUserID = actorID
            requestedUserID = actorID
            guard CreatorDealWorkspaceStatePolicy.acceptsResponse(
                requestGeneration: request,
                activeGeneration: generation,
                requestedDealID: requestedDealID,
                activeDealID: stateDealID,
                requestedUserID: actorID,
                activeUserID: currentActorID
            ), !Task.isCancelled else { return }
            let requestStageRevision = stageRevision
            let result = try await CreatorDealWorkspaceService.load(
                dealID: requestedDealID,
                expectedOwnerID: actorID,
                expectedSnapshot: expectedSnapshot
            )
            guard CreatorDealWorkspaceStatePolicy.acceptsResponse(
                requestGeneration: request,
                activeGeneration: generation,
                requestedDealID: requestedDealID,
                activeDealID: stateDealID,
                requestedUserID: actorID,
                activeUserID: currentActorID
            ), !Task.isCancelled else { return }
            loadedUserID = actorID
            requestedUserID = nil
            guard var result else {
                workspace = nil
                media = .empty
                unavailable = true
                loading = false
                refreshing = false
                return
            }
            guard result.deal_id == requestedDealID else {
                failed = true
                loading = false
                refreshing = false
                return
            }
            if workspace?.campaign_version != result.campaign_version
                || workspace?.shop_images != result.shop_images {
                media = CreatorDealWorkspaceMedia(brandAvatarURL: media.brandAvatarURL, shopImageURLs: nil)
            }
            if requestStageRevision != stageRevision, let latestStage = workspace?.deal_stage {
                result.deal_stage = latestStage
            }
            workspace = result
            loading = false
            let loadedMedia = await CreatorDealWorkspaceService.media(for: result, expectedOwnerID: actorID)
            guard CreatorDealWorkspaceStatePolicy.acceptsResponse(
                requestGeneration: request,
                activeGeneration: generation,
                requestedDealID: requestedDealID,
                activeDealID: stateDealID,
                requestedUserID: actorID,
                activeUserID: currentActorID
            ), !Task.isCancelled else { return }
            media = loadedMedia
        } catch {
            guard request == generation, stateDealID == requestedDealID, !Task.isCancelled else { return }
            if let requestUserID, requestUserID != currentActorID { return }
            if requestUserID == nil, currentActorID == nil {
                requestedUserID = nil
                sessionUnavailable = true
                loading = false
                refreshing = false
                failed = false
                return
            }
            requestedUserID = nil
            failed = true
            loading = false
            refreshing = false
        }
    }

    @MainActor private func watchAuthChanges() async {
        guard let client = try? CosignBackend.client else { return }
        for await (event, session) in client.auth.authStateChanges {
            guard !Task.isCancelled, event != .initialSession else { continue }
            let sessionUserID = session?.user.id
            let activeUserID = expectedOwnerID == nil || expectedOwnerID == sessionUserID ? sessionUserID : nil
            let priorUserID = loadedUserID ?? requestedUserID ?? currentActorID
            guard CreatorDealWorkspaceStatePolicy.accountChanged(
                loadedUserID: priorUserID,
                activeUserID: activeUserID
            ) else { continue }

            generation += 1
            workspace = nil
            postTrackingRoute = nil
            loadedUserID = nil
            requestedUserID = nil
            media = .empty
            shopPhotoRetries = [:]
            stateDealID = dealID
            unavailable = false
            failed = false
            refreshing = false
            sessionUnavailable = activeUserID == nil
            loading = activeUserID != nil

            if activeUserID != nil {
                await load(for: dealID)
            }
        }
    }
}

struct DealWorkflowProgressView: View {
    enum Audience: Equatable {
        case creator
        case brand
    }

    let stage: CosignDealStage
    let audience: Audience
    var origin: CosignDealOrigin? = nil
    var agreementStep: CreatorDealAgreementStep? = nil

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private var dark: Bool { colorScheme == .dark }
    private var accent: Color { CosignTheme.selectionAccent(isDark: dark) }
    private var ink: Color { dark ? CosignTheme.darkInk : CosignTheme.ink }
    private var muted: Color { dark ? CosignTheme.darkMuted : CosignTheme.muted }

    private var milestones: [String] {
        switch audience {
        case .creator:
            ["Brief", "Contract", "Creation", "Brand review", "Payment status", "Complete"]
        case .brand:
            ["Agreement", "Creator work", "Your review", "Payment status", "Complete"]
        }
    }

    private var currentIndex: Int {
        switch stage {
        case .acceptedOrOutreach:
            0
        case .contractPending:
            audience == .creator ? 1 : 0
        case .signedPreStart:
            1
        case .inProgress:
            audience == .creator ? 2 : 1
        case .creatorMarkedComplete, .brandDispute:
            audience == .creator ? 3 : 2
        case .approved, .paymentDue, .paymentInProgress:
            audience == .creator ? 4 : 3
        case .completed, .readOnlyArchive:
            milestones.count - 1
        }
    }

    private var currentStageLabel: String {
        if audience == .creator, let agreementStep {
            return agreementStep.progressTitle
        }
        return switch stage {
        case .acceptedOrOutreach:
            if audience == .creator && origin == .brandOutreach {
                "Brand reached out"
            } else {
                audience == .creator ? "Brief accepted" : "Agreement started"
            }
        case .contractPending:
            audience == .creator ? "Agreement" : "Preparing the agreement"
        case .signedPreStart:
            "Agreement signed"
        case .inProgress:
            audience == .creator ? "Work in progress" : "Creator work in progress"
        case .creatorMarkedComplete:
            audience == .creator ? "Awaiting Brand review" : "Ready for your review"
        case .brandDispute:
            audience == .creator ? "Completion under review" : "Review in progress"
        case .approved:
            "Work approved"
        case .paymentDue:
            "Payment due"
        case .paymentInProgress:
            "Payment reported"
        case .completed:
            "Completed"
        case .readOnlyArchive:
            "Archived"
        }
    }

    private var isClosed: Bool {
        stage == .completed
    }

    private var isArchived: Bool {
        stage == .readOnlyArchive
    }

    private var nextMilestoneLabel: String {
        guard !isArchived else { return "Stage history unavailable" }
        guard !isClosed, currentIndex + 1 < milestones.count else { return "All steps complete" }
        return "Next: \(milestones[currentIndex + 1])"
    }

    private var progressFraction: Double {
        guard !isArchived, !milestones.isEmpty else { return 0 }
        return isClosed ? 1 : Double(currentIndex + 1) / Double(milestones.count)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Group {
                if dynamicTypeSize.isAccessibilitySize {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(currentStageLabel)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(ink)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityAddTraits(.isHeader)

                        Text(isArchived ? "Archived" : "Step \(currentIndex + 1) of \(milestones.count)")
                            .font(.caption.weight(.medium).monospacedDigit())
                            .foregroundStyle(muted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                } else {
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Text(currentStageLabel)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(ink)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityAddTraits(.isHeader)

                        Spacer(minLength: 8)

                        Text(isArchived ? "Archived" : "Step \(currentIndex + 1) of \(milestones.count)")
                            .font(.caption.weight(.medium).monospacedDigit())
                            .foregroundStyle(muted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }

            if !isArchived {
                CosignProgressTrack(progress: progressFraction, tint: accent, isDark: dark)
                    .accessibilityHidden(true)
            }

            Text(nextMilestoneLabel)
                .font(.caption)
                .foregroundStyle(muted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(audience == .creator ? "Creator campaign progress" : "Brand campaign progress")
        .accessibilityValue(accessibilitySummary)
    }

    private var accessibilitySummary: String {
        if isArchived { return "Archived. Stage history is unavailable." }
        let position = "Step \(currentIndex + 1) of \(milestones.count)."
        if !isClosed, currentIndex + 1 < milestones.count {
            return "\(currentStageLabel). \(position) Next milestone: \(milestones[currentIndex + 1])."
        }
        return "\(currentStageLabel). \(position)"
    }
}
