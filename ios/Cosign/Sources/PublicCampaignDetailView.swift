import SwiftUI
import Supabase

enum CampaignApplicationEntryPolicy {
    static func shouldOpenAutomatically(
        intakeOpen: Bool,
        hasConfirmedReceipt: Bool,
        loadedCurrentVersionAfterMismatch: Bool,
        applicationStatusFailed: Bool = false
    ) -> Bool {
        intakeOpen && !hasConfirmedReceipt && !loadedCurrentVersionAfterMismatch
            && !applicationStatusFailed
    }
}

enum CampaignApplicationStatusRetryPolicy {
    static func canBegin(isChecking: Bool) -> Bool {
        !isChecking
    }

    static func matches(
        requestedCampaignID: UUID,
        activeCampaignID: UUID?,
        requestedPublishedVersion: Int,
        activePublishedVersion: Int?,
        requestedCreatorID: UUID,
        activeCreatorID: UUID?
    ) -> Bool {
        requestedCampaignID == activeCampaignID &&
            requestedPublishedVersion == activePublishedVersion &&
            requestedCreatorID == activeCreatorID
    }
}

enum CampaignApplicationForegroundStatusRefreshPolicy {
    static func shouldRefresh(
        wasActive: Bool,
        isActive: Bool,
        hasCampaign: Bool,
        hasSignedInCreator: Bool,
        isLoading: Bool,
        isChecking: Bool,
        isWithdrawing: Bool,
        applicationFlowPresented: Bool
    ) -> Bool {
        !wasActive && isActive && hasCampaign && hasSignedInCreator
            && !isLoading && !isChecking && !isWithdrawing && !applicationFlowPresented
    }
}

enum CampaignApplicationDetailRealtimePolicy {
    static let invalidationDebounceNanoseconds: UInt64 = 300_000_000
    static let fallbackRefreshIntervalNanoseconds: UInt64 = 15_000_000_000
    static let reconnectIntervalNanoseconds: UInt64 = 15_000_000_000
    static let reconnectGraceNanoseconds: UInt64 = 5_000_000_000

    static func shouldListen(
        isSceneActive: Bool,
        isCancelled: Bool,
        hasSignedInCreator: Bool
    ) -> Bool {
        isSceneActive && !isCancelled && hasSignedInCreator
    }

    static func shouldReplaceUnsubscribedChannel(
        hasSubscribed: Bool,
        isStillUnsubscribed: Bool,
        isSceneActive: Bool,
        isCancelled: Bool,
        hasSignedInCreator: Bool
    ) -> Bool {
        hasSubscribed && isStillUnsubscribed && shouldListen(
            isSceneActive: isSceneActive,
            isCancelled: isCancelled,
            hasSignedInCreator: hasSignedInCreator
        )
    }

    static func canRefresh(
        isSceneActive: Bool,
        isCancelled: Bool,
        hasSignedInCreator: Bool,
        isChecking: Bool,
        isWithdrawing: Bool,
        applicationFlowPresented: Bool
    ) -> Bool {
        shouldListen(
            isSceneActive: isSceneActive,
            isCancelled: isCancelled,
            hasSignedInCreator: hasSignedInCreator
        ) && !isChecking && !isWithdrawing && !applicationFlowPresented
    }
}

// REF-007/011/013/069 published brief and gated Creator application sheet.
struct PublicCampaignDetailView: View {
    private enum PublicLinkAccess {
        case checking, signedOut, browseOnly, creator, failed
    }

    let campaignID: UUID
    let expectedPublishedVersion: Int?
    let startsWithApplication: Bool
    let onPublicLinkSignIn: (() -> Void)?

    init(
        campaignID: UUID,
        expectedPublishedVersion: Int? = nil,
        startsWithApplication: Bool = false,
        onPublicLinkSignIn: (() -> Void)? = nil
    ) {
        self.campaignID = campaignID
        self.expectedPublishedVersion = expectedPublishedVersion
        self.startsWithApplication = startsWithApplication
        self.onPublicLinkSignIn = onPublicLinkSignIn
    }

    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.scenePhase) private var scenePhase
    @State private var detail: PublicCampaignDetail?
    @State private var media = PublicCampaignDetailMedia(
        brandAvatarURL: nil, shopImageURLs: []
    )
    @State private var loading = true
    @State private var failed = false
    @State private var requestGeneration = 0
    @State private var showingApplication = false
    @State private var applicationReceipt: UUID?
    @State private var applicationReceiptVersion: Int?
    @State private var applicationReceiptCreatorID: UUID?
    @State private var applicationState: CosignApplicationState?
    @State private var checkingApplicationStatus = false
    @State private var applicationStatusFailed = false
    @State private var withdrawalAttempt: CampaignApplicationWithdrawalAttempt?
    @State private var showingWithdrawalConfirmation = false
    @State private var withdrawingApplication = false
    @State private var withdrawalFailed = false
    @State private var withdrawalStorageFailed = false
    @State private var hasUpdatedSinceOpen = false
    @State private var handledApplicationEntryKey: String?
    @State private var loadedCreatorID: UUID?
    @State private var currentCreatorID: UUID?
    @State private var realtimeStatusRefreshPending = false
    @State private var realtimeStatusDebounceTask: Task<Void, Never>?
    @State private var applicationStatusRealtimeGeneration = 0
    @State private var publicLinkAccess = PublicLinkAccess.checking
    @State private var publicLinkAccessGeneration = 0

    private var loadTaskKey: String {
        "\(campaignID.uuidString):\(expectedPublishedVersion.map(String.init) ?? "latest"):\(startsWithApplication):\(currentCreatorID?.uuidString ?? "signed-out")"
    }

    private var applicationStatusRealtimeTaskKey: String {
        "\(scenePhase == .active ? "active" : "inactive")-\(currentCreatorID?.uuidString ?? "signed-out")-\(applicationStatusRealtimeGeneration)"
    }

    private var dark: Bool { colorScheme == .dark }
    private var ink: Color { dark ? CosignTheme.darkInk : CosignTheme.ink }
    private var muted: Color { dark ? CosignTheme.darkMuted : CosignTheme.muted }
    private var canShowApplicationFooter: Bool {
        guard onPublicLinkSignIn != nil else { return true }
        guard let currentCreatorID, publicLinkAccess == .creator, loadedCreatorID == currentCreatorID else { return false }
        return (try? CosignBackend.client.auth.currentSession?.user.id) == currentCreatorID
    }
    private var hasConfirmedReceiptForCurrentCreator: Bool {
        guard let detail else { return false }
        return CampaignApplicationReceiptContext.matches(
            receiptID: applicationReceipt,
            receiptVersion: applicationReceiptVersion,
            receiptCreatorID: applicationReceiptCreatorID,
            campaignVersion: detail.published_version,
            currentCreatorID: currentCreatorID
        )
    }

    var body: some View {
        if CosignBackend.marketplaceEnabled(.publicCampaignLink) {
            campaignContent
        } else {
            NavigationStack {
                VStack(alignment: .leading, spacing: 16) {
                    sheetHeader
                    statePanel("Campaigns aren’t available in this build.", symbol: "doc.text.magnifyingglass")
                    Spacer(minLength: 0)
                }
                .padding(CosignTheme.mobileContentInset)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background { CosignWorkspaceBackground(isDark: dark) }
                .toolbar(.hidden, for: .navigationBar)
            }
        }
    }

    private var campaignContent: some View {
        NavigationStack {
            ZStack {
                CosignWorkspaceBackground(isDark: dark)
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        sheetHeader
                        if loading {
                            statePanel("Loading brief…", symbol: "sparkles")
                        } else if failed {
                            statePanel(
                                "Campaign details couldn’t load.",
                                symbol: "wifi.slash"
                            )
                            Button { Task { await refresh() } } label: {
                                Label("Try again", systemImage: "arrow.clockwise")
                                    .font(.headline)
                                    .frame(maxWidth: .infinity, minHeight: 52)
                            }
                            .buttonStyle(.plain)
                            .foregroundStyle(CosignTheme.primaryActionForeground(isEnabled: true, isDark: dark))
                            .background(CosignTheme.purple, in: Capsule())
                            .accessibilityLabel("Retry loading campaign details")
                            .accessibilityHint("Reloads the latest published campaign brief.")
                            .accessibilityIdentifier("campaign.detail.retry")
                        } else if let detail {
                            detailContent(detail)
                        } else {
                            statePanel(expectedPublishedVersion == nil
                                       ? "This campaign is no longer available."
                                       : "This listing changed.",
                                       detail: expectedPublishedVersion == nil
                                       ? nil
                                       : "Load the latest published brief before applying.",
                                       symbol: "doc.text.magnifyingglass")
                            if expectedPublishedVersion != nil {
                                Button { Task { await refresh() } } label: {
                                    Label("Load current brief", systemImage: "arrow.clockwise")
                                        .font(.headline)
                                        .frame(maxWidth: .infinity, minHeight: 52)
                                }
                                .buttonStyle(.borderedProminent)
                                .tint(CosignTheme.purple)
                                .accessibilityLabel("Load the current published brief")
                                .accessibilityHint("Shows the latest version before you apply.")
                                .accessibilityIdentifier("campaign.detail.load-current")
                            }
                        }
                    }
                    .frame(maxWidth: 680, alignment: .leading)
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, CosignTheme.mobileContentInset)
                    .padding(.top, 10)
                    .padding(.bottom, 30)
                }
                .scrollIndicators(.hidden)
                .refreshable { await refresh() }
                .accessibilityIdentifier("campaign-detail-scroll-view")
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if detail != nil && !loading && !failed {
                    if canShowApplicationFooter {
                        TimelineView(.periodic(from: .now, by: 30)) { timeline in
                            applyFooter(now: timeline.date)
                        }
                    } else if let detail, let onPublicLinkSignIn {
                        publicLinkFooter(detail, onSignIn: onPublicLinkSignIn)
                    }
                }
            }
            .toolbar(.hidden, for: .navigationBar)
        }
        .onAppear { recordBriefPageView() }
        .task(id: loadTaskKey) { await refresh() }
        .task(id: applicationStatusRealtimeTaskKey) {
            await refreshApplicationStatusWhileActive()
        }
        .task { await watchAuthChanges() }
        .onChange(of: scenePhase) { previousPhase, nextPhase in
            guard CampaignApplicationForegroundStatusRefreshPolicy.shouldRefresh(
                wasActive: previousPhase == .active,
                isActive: nextPhase == .active,
                hasCampaign: detail != nil,
                hasSignedInCreator: currentCreatorID != nil,
                isLoading: loading,
                isChecking: checkingApplicationStatus,
                isWithdrawing: withdrawingApplication,
                applicationFlowPresented: showingApplication || showingWithdrawalConfirmation
            ) else { return }
            // Revalidate the published brief as well as the private receipt.
            // A Brand may publish new terms or close intake while this screen
            // is backgrounded; refreshing only the receipt would leave Apply
            // pointing at an obsolete campaign version.
            Task { await refresh() }
        }
        .sheet(isPresented: $showingApplication, onDismiss: {
            Task {
                await refresh()
                await flushPendingRealtimeStatusRefresh()
            }
        }) {
            if let detail {
                CampaignApplicationView(detail: detail) { confirmed, status, creatorID in
                    guard creatorID == currentCreatorID,
                          (try? CosignBackend.client.auth.currentSession?.user.id) == creatorID,
                          self.detail?.campaign_id == detail.campaign_id,
                          self.detail?.published_version == detail.published_version else { return }
                    applicationReceipt = confirmed
                    applicationReceiptVersion = detail.published_version
                    applicationReceiptCreatorID = creatorID
                    applicationState = status
                    checkingApplicationStatus = false
                    applicationStatusFailed = status == nil
                }
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
                .presentationCornerRadius(26)
            }
        }
        .confirmationDialog(
            "Withdraw this application?",
            isPresented: $showingWithdrawalConfirmation,
            titleVisibility: .visible
        ) {
            Button("Withdraw application", role: .destructive) {
                Task { await withdrawApplication(retrying: false) }
            }
            Button("Cancel", role: .cancel) {
                Task { await flushPendingRealtimeStatusRefresh() }
            }
        } message: {
            Text("The Brand will be notified. You can’t reopen this application.")
        }
        .onDisappear {
            realtimeStatusDebounceTask?.cancel()
            realtimeStatusDebounceTask = nil
            realtimeStatusRefreshPending = false
        }
    }

    private var sheetHeader: some View {
        HStack {
            Spacer()
            Button { dismiss() } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(muted)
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
                        CosignTheme.contentBorderStyle(isDark: dark), lineWidth: 1
                    ))
            }
            .accessibilityLabel("Close campaign detail")
        }
    }

    private func detailContent(_ detail: PublicCampaignDetail) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            header(detail)
            if hasUpdatedSinceOpen {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: "arrow.clockwise")
                        .font(.footnote.weight(.semibold))
                        .accessibilityHidden(true)
                    Text("This brief has changed. Review the latest terms before applying.")
                        .font(.subheadline)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .foregroundStyle(dark ? CosignTheme.darkAppearanceAccent : CosignTheme.appearanceAccent)
                .padding(.vertical, 13)
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.updatesFrequently)
                .accessibilityIdentifier("campaign.detail.updated")
            }
            briefSection(detail)
            campaignGoalSection(detail)
            eligibilitySection(detail)
            compensationSection(detail)
            deliverablesSection(detail)
            if detail.campaign_type == .tiktokShop {
                shopSection(detail)
            }
            usageRightsSection(detail)
            if let ugc = detail.ugc { ugcSection(ugc) }
            if let meta = detail.meta_ads { metaSection(meta) }
            examplesSection(detail.examples)
        }
    }

    private func header(_ detail: PublicCampaignDetail) -> some View {
        let accent = typeAccent(detail.campaign_type)
        let applicationDeadline = CampaignIntakePresentation.futureDeadline(
            detail.applications_close_at
        )

        return VStack(alignment: .leading, spacing: 13) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) {
                    campaignTypeLabel(detail.campaign_type, accent: accent)
                    Spacer(minLength: 6)
                    intakeLabel(detail)
                }
                VStack(alignment: .leading, spacing: 7) {
                    campaignTypeLabel(detail.campaign_type, accent: accent)
                    intakeLabel(detail)
                }
            }
            Text(nonempty(detail.title) ?? "Campaign brief")
                .font(.system(.largeTitle, design: .rounded, weight: .bold))
                .tracking(dynamicTypeSize.isAccessibilitySize ? 0 : -0.7)
                .foregroundStyle(ink)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("campaign.detail.title")
            HStack(spacing: 11) {
                NavigationLink {
                    PublishedProfileView(handle: detail.brand_handle)
                } label: {
                    HStack(spacing: 9) {
                        avatar(detail)
                        Text(detail.brand_display_name)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(ink)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .buttonStyle(.plain)
                Spacer(minLength: 0)
            }
            if applicationDeadline != nil || nonempty(detail.due_at) != nil {
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .top, spacing: 24) {
                        if let applicationDeadline {
                            campaignDate(label: "Apply by", date: applicationDeadline)
                        }
                        if let due = dateLabel(detail.due_at) {
                            campaignDate(label: "Deliver by", value: due)
                        }
                    }
                    VStack(alignment: .leading, spacing: 10) {
                        if let applicationDeadline {
                            campaignDate(label: "Apply by", date: applicationDeadline)
                        }
                        if let due = dateLabel(detail.due_at) {
                            campaignDate(label: "Deliver by", value: due)
                        }
                    }
                }
            }
            PublicContentSafetyReportButton(
                content: .campaign(detail.campaign_id, version: detail.published_version)
            )
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        // Keep the campaign identity in the page flow. A large filled hero
        // made the brief read like a gray dialog placed over another page.
        // The surrounding detail already has section dividers and the sticky
        // action surface, so this header stays open in both appearances.
        .padding(.horizontal, 2)
        .padding(.vertical, 14)
    }

    private func campaignDate(label: String, date: Date) -> some View {
        campaignDate(label: label, value: date.formatted(date: .abbreviated, time: .shortened))
    }

    private func campaignDate(label: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label)
                .font(.caption.weight(.medium))
                .foregroundStyle(muted)
            Text(value)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(ink)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }

    private func avatar(_ detail: PublicCampaignDetail) -> some View {
        ZStack {
            Circle().fill(CosignTheme.lavenderWash)
            if let url = media.brandAvatarURL {
                AsyncImage(url: url) { image in
                    image.resizable().scaledToFill()
                } placeholder: {
                    Text(String(detail.brand_display_name.prefix(1)).uppercased())
                }
            } else {
                Text(String(detail.brand_display_name.prefix(1)).uppercased())
            }
        }
        .frame(width: 44, height: 44)
        .clipShape(Circle())
        .foregroundStyle(CosignTheme.purple)
        .overlay(Circle().strokeBorder(
            dark ? CosignTheme.darkSoftBorder : CosignTheme.softBorder, lineWidth: 1
        ))
        .accessibilityHidden(true)
    }

    @ViewBuilder private func shopSection(_ detail: PublicCampaignDetail) -> some View {
        if let shop = detail.shop {
            let name = nonempty(shop.product_name)
            let productURL = safeExternalURL(shop.shop_product_url)
            let videoURL = safeExternalURL(shop.product_video_url)
            if name != nil || !media.shopImageURLs.isEmpty || productURL != nil || videoURL != nil {
                panel("Product") {
                    if let name {
                        Text(name).font(.title3.weight(.semibold)).foregroundStyle(ink)
                    }
                    if !media.shopImageURLs.isEmpty {
                        ScrollView(.horizontal) {
                            HStack(spacing: 12) {
                                ForEach(Array(media.shopImageURLs.enumerated()), id: \.offset) { index, url in
                                            AsyncImage(url: url) { phase in
                                                ZStack {
                                                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                                                        .fill(dark ? CosignTheme.darkSoftSurface : CosignTheme.lavenderWash)
                                                    switch phase {
                                                    case .success(let image):
                                                        image.resizable().scaledToFill()
                                                    case .failure:
                                                        Image(systemName: "photo")
                                                            .font(.system(size: 28, weight: .regular))
                                                            .foregroundStyle(dark ? CosignTheme.darkMuted : CosignTheme.muted)
                                                            .accessibilityHidden(true)
                                                    case .empty:
                                                        ProgressView()
                                                            .tint(dark ? CosignTheme.darkMuted : CosignTheme.purple)
                                                            .accessibilityHidden(true)
                                                    @unknown default:
                                                        Image(systemName: "photo")
                                                            .font(.system(size: 28, weight: .regular))
                                                            .foregroundStyle(dark ? CosignTheme.darkMuted : CosignTheme.muted)
                                                            .accessibilityHidden(true)
                                                    }
                                                }
                                                .frame(width: 222, height: 174)
                                                .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                                                .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous)
                                                    .strokeBorder(dark ? CosignTheme.darkSoftBorder : CosignTheme.softBorder, lineWidth: 1))
                                                .accessibilityElement(children: .ignore)
                                                .accessibilityLabel(shopImageAccessibilityLabel(
                                                    phase, index: index, count: media.shopImageURLs.count
                                                ))
                                            }
                                }
                            }
                        }
                        .scrollIndicators(.hidden)
                    }
                    if let productURL {
                        Link("View product", destination: productURL)
                            .foregroundStyle(CosignTheme.purple)
                            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                            .contentShape(Rectangle())
                            .accessibilityLabel("View product, opens in browser")
                    }
                    if let videoURL {
                        Link("View product video", destination: videoURL)
                            .foregroundStyle(CosignTheme.purple)
                            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                            .contentShape(Rectangle())
                            .accessibilityLabel("View product video, opens in browser")
                    }
                }
            }
        }
    }

    private func shopImageAccessibilityLabel(
        _ phase: AsyncImagePhase, index: Int, count: Int
    ) -> String {
        switch phase {
        case .success:
            "Product image \(index + 1) of \(count)"
        case .empty:
            "Loading product image \(index + 1) of \(count)"
        case .failure:
            "Product image \(index + 1) unavailable"
        @unknown default:
            "Product image \(index + 1) unavailable"
        }
    }

    private func compensationSection(_ detail: PublicCampaignDetail) -> some View {
        panel("Compensation") {
            if let flat = money(detail.flat_pay_minor, detail.currency_code) {
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .firstTextBaseline, spacing: 9) {
                        Capsule()
                            .fill(typeAccent(detail.campaign_type))
                            .frame(width: 4, height: 34)
                            .accessibilityHidden(true)
                        Text(flat)
                            .font(.system(.title, design: .rounded, weight: .bold))
                            .tracking(dynamicTypeSize.isAccessibilitySize ? 0 : -0.5)
                            .foregroundStyle(ink)
                            .fixedSize(horizontal: false, vertical: true)
                        Text("flat fee")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(muted)
                    }
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Flat fee")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(muted)
                        Text(flat)
                            .font(.system(.title, design: .rounded, weight: .bold))
                            .tracking(dynamicTypeSize.isAccessibilitySize ? 0 : -0.5)
                            .foregroundStyle(ink)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(.vertical, 4)
                .accessibilityElement(children: .combine)
                .accessibilityLabel("Flat fee: \(flat)")
            }
            fact("Commission", detail.commission_terms)
            fact("Product", detail.product_terms)
            fact("Reimbursement", detail.reimbursement_terms)
            if money(detail.flat_pay_minor, detail.currency_code) == nil &&
                [detail.commission_terms, detail.product_terms,
                 detail.reimbursement_terms].allSatisfy({ nonempty($0) == nil }) {
                Text("No compensation terms are listed in this brief.")
                    .font(.subheadline).foregroundStyle(muted)
            }
        }
    }

    @ViewBuilder private func deliverablesSection(_ detail: PublicCampaignDetail) -> some View {
        let summary = nonempty(detail.deliverables_summary)
        if summary != nil || !detail.deliverable_items.isEmpty {
            panel("Deliverables") {
                if let summary {
                    Text(summary)
                        .font(.subheadline)
                        .foregroundStyle(muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if !detail.deliverable_items.isEmpty {
                    VStack(spacing: 0) {
                        ForEach(Array(detail.deliverable_items.enumerated()), id: \.element.id) { index, item in
                            deliverableRow(item, index: index, accent: typeAccent(detail.campaign_type))
                            if index < detail.deliverable_items.count - 1 {
                                Rectangle()
                                    .fill(dark ? CosignTheme.darkSoftBorder : CosignTheme.softBorder)
                                    .frame(height: 1)
                                    .padding(.leading, 43)
                                    .accessibilityHidden(true)
                            }
                        }
                    }
                    .padding(.horizontal, 2)
                }
            }
        }
    }

    private func deliverableRow(
        _ item: PublicCampaignDeliverable, index: Int, accent: Color
    ) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Text(String(format: "%02d", index + 1))
                .font(.caption.monospacedDigit().weight(.bold))
                .foregroundStyle(accent)
                .fixedSize()
                .frame(minWidth: 30, minHeight: 30)
                .background(accent.opacity(dark ? 0.19 : 0.11), in: Circle())
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(item.title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(ink)
                    .fixedSize(horizontal: false, vertical: true)
                if let instructions = nonempty(item.instructions) {
                    Text(instructions)
                        .font(.footnote)
                        .foregroundStyle(muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, 13)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private func briefSection(_ detail: PublicCampaignDetail) -> some View {
        if let brief = nonempty(detail.brief) {
            panel("Campaign brief") {
                Text(brief)
                    .font(.body)
                    .foregroundStyle(ink)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    @ViewBuilder private func campaignGoalSection(_ detail: PublicCampaignDetail) -> some View {
        if detail.campaign_type == .metaAds,
           let goal = nonempty(detail.requirements) {
            panel("Campaign goal") {
                Text(goal)
                    .font(.body)
                    .foregroundStyle(ink)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    @ViewBuilder private func eligibilitySection(_ detail: PublicCampaignDetail) -> some View {
        let requiredPlatforms = detail.required_two_account_platforms ?? []
        let campaignRequirements = detail.campaign_type == .metaAds ? nil : detail.requirements
        if nonempty(campaignRequirements) != nil || nonempty(detail.account_requirements) != nil
            || !requiredPlatforms.isEmpty {
            panel("Eligibility") {
                fact("Requirements", campaignRequirements)
                fact(detail.campaign_type == .metaAds ? "Account requirements" : "Accounts", detail.account_requirements)
                if !requiredPlatforms.isEmpty {
                    let platformRequirements = requiredPlatforms.map {
                        "two verified \(socialPlatformLabel($0)) accounts"
                    }.joined(separator: " and ")
                    fact("Verified accounts", "\(platformRequirements) are required.")
                }
            }
        }
    }

    @ViewBuilder private func usageRightsSection(_ detail: PublicCampaignDetail) -> some View {
        let rights = nonempty(detail.rights_summary)
        let ugcUsage = nonempty(detail.ugc?.usage_terms)
        let adsUsage = nonempty(detail.meta_ads?.usage_terms)
        if rights != nil || ugcUsage != nil || adsUsage != nil {
            panel("Usage rights") {
                fact("Campaign", rights)
                if ugcUsage != rights {
                    fact("UGC", ugcUsage)
                }
                if adsUsage != rights && adsUsage != ugcUsage {
                    fact("Meta Ads", adsUsage)
                }
            }
        }
    }

    private func ugcSection(_ detail: PublicCampaignUGCDetail) -> some View {
        panel("UGC details") {
            fact("Posting model", detail.posting_model)
            fact("Platform", detail.required_platform)
            fact("Creator account", creatorAccountSetupLabel(detail.creator_account_setup))
            if let followers = detail.follower_minimum {
                fact("Minimum followers", NumberFormatter.localizedString(
                    from: NSNumber(value: followers), number: .decimal
                ))
            }
            fact("Minimum account age", accountAgeLabel(detail.account_age_minimum))
            if let rounds = detail.revision_rounds {
                fact("Revisions", "\(rounds) revision rounds")
            }
        }
    }

    private func creatorAccountSetupLabel(_ value: String?) -> String? {
        switch value {
        case "new_account": "Creator makes a new account for this campaign"
        case "existing_account": "Creator uses an existing account"
        default: nil
        }
    }

    private func accountAgeLabel(_ value: String?) -> String? {
        switch value {
        case "none": "No minimum"
        case "3_months": "3 months"
        case "6_months": "6 months"
        case "1_year": "1 year"
        default: nil
        }
    }

    private func metaSection(_ detail: PublicCampaignMetaAdsDetail) -> some View {
        panel("Meta Ads details") {
            fact("Creative scope", detail.creative_scope)
            fact("Planned ad budget", money(
                detail.planned_ad_budget_minor, detail.ad_budget_currency_code
            ))
        }
    }

    @ViewBuilder private func examplesSection(_ examples: [PublicCampaignDetailExample]) -> some View {
        let safe = examples.compactMap { example -> (Int, String?, URL)? in
            guard let url = safeExternalURL(example.reference_url) else { return nil }
            return (example.position, example.note, url)
        }
        if !safe.isEmpty {
            panel("Examples") {
                ForEach(safe, id: \.0) { position, note, url in
                    VStack(alignment: .leading, spacing: 3) {
                        Link("Example \(position)", destination: url)
                            .foregroundStyle(CosignTheme.purple)
                            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                            .contentShape(Rectangle())
                            .accessibilityLabel("Example \(position), opens in browser")
                        if let note = nonempty(note) {
                            Text(note).font(.footnote).foregroundStyle(muted)
                        }
                    }
                }
            }
        }
    }

    private func panel<Content: View>(
        _ title: String, @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 11) {
            Text(title)
                .font(.headline.weight(.semibold))
                .foregroundStyle(ink)
                .accessibilityAddTraits(.isHeader)
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 15)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(dark ? CosignTheme.darkSoftBorder : CosignTheme.softBorder)
                .frame(height: 1)
                .accessibilityHidden(true)
        }
    }

    @ViewBuilder private func fact(_ label: String, _ value: String?) -> some View {
        if let value = nonempty(value) {
            VStack(alignment: .leading, spacing: 3) {
                Text(label).font(.caption.weight(.semibold)).foregroundStyle(ink)
                Text(value)
                    .font(.subheadline)
                    .foregroundStyle(muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func statePanel(
        _ message: String, detail: String? = nil, symbol: String
    ) -> some View {
        HStack(alignment: .top, spacing: 15) {
            ZStack {
                RoundedRectangle(cornerRadius: 17, style: .continuous)
                    .fill(CosignTheme.selectionSurface(isDark: dark))
                if loading {
                    ProgressView()
                        .tint(CosignTheme.purple)
                        .accessibilityLabel("Loading")
                } else {
                    Image(systemName: symbol)
                        .font(.system(size: 19, weight: .semibold))
                        .foregroundStyle(dark ? CosignTheme.darkAppearanceAccent : CosignTheme.appearanceAccent)
                        .accessibilityHidden(true)
                }
            }
            .frame(width: 48, height: 48)
            VStack(alignment: .leading, spacing: 7) {
                Text(message)
                    .font(.headline)
                    .foregroundStyle(ink)
                    .accessibilityAddTraits(.isHeader)
                if let detail {
                    Text(detail)
                        .font(.subheadline)
                        .foregroundStyle(muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.top, 3)
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(18)
        .background {
            let shape = RoundedRectangle(cornerRadius: 23, style: .continuous)
            if dark {
                shape.fill(.ultraThinMaterial)
            } else {
                shape.fill(CosignTheme.contentGlassWash)
                }
        }
        .overlay {
            let shape = RoundedRectangle(cornerRadius: 23, style: .continuous)
            if dark {
                shape.strokeBorder(CosignTheme.darkSoftBorder, lineWidth: 1)
                    .allowsHitTesting(false)
            } else {
                shape.strokeBorder(CosignTheme.contentGlassBorder, lineWidth: 1)
                    .allowsHitTesting(false)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel([message, detail].compactMap { $0 }.joined(separator: ". "))
        .accessibilityAddTraits(.updatesFrequently)
        .accessibilityIdentifier("campaign.detail.state")
    }

    private func applyFooter(now: Date) -> some View {
        VStack(spacing: 9) {
            if checkingApplicationStatus {
                HStack(spacing: 9) {
                    ProgressView()
                        .tint(CosignTheme.selectionAccent(isDark: dark))
                        .accessibilityHidden(true)
                    Text("Checking application status…")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(muted)
                        .accessibilityAddTraits(.updatesFrequently)
                }
                .frame(maxWidth: .infinity, minHeight: 54, alignment: .center)
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("campaign.detail.checking-status")
            } else if withdrawingApplication {
                HStack(spacing: 9) {
                    ProgressView()
                        .tint(CosignTheme.selectionAccent(isDark: dark))
                        .accessibilityHidden(true)
                    Text("Withdrawing application…")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(muted)
                        .accessibilityAddTraits(.updatesFrequently)
                }
                .frame(maxWidth: .infinity, minHeight: 54, alignment: .center)
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("campaign.detail.withdrawing")
            } else if applicationStatusFailed {
                VStack(spacing: 5) {
                    Text(withdrawalStorageFailed
                         ? "A saved withdrawal couldn’t be recovered. Check status before trying again."
                         : "Application status couldn’t be checked.")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(muted)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityAddTraits(.updatesFrequently)
                    if withdrawalAttemptMatchesCurrentContext {
                        Button("Retry withdrawal") {
                            Task { await withdrawApplication(retrying: true) }
                        }
                        .font(.headline)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .accessibilityHint("Safely retries the saved request with the same server request ID.")
                        .accessibilityIdentifier("campaign.detail.retry-withdrawal")
                    }
                    Button("Check application status") {
                        Task { await checkApplicationStatus() }
                    }
                    .font(.headline)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .accessibilityHint("Checks for an existing application without opening the application form.")
                    .accessibilityIdentifier("campaign.detail.check-status")
                }
            } else if hasConfirmedReceiptForCurrentCreator,
                      let applicationState {
                Label(
                    CreatorApplicationStatusPresentation.title(for: applicationState),
                    systemImage: CreatorApplicationStatusPresentation.symbol(for: applicationState)
                )
                .font(.headline)
                .foregroundStyle(applicationStatusTint(for: applicationState))
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.updatesFrequently)
                .accessibilityIdentifier("campaign.detail.receipt")
                Text(CreatorApplicationStatusPresentation.detail(for: applicationState))
                    .font(.caption).foregroundStyle(muted)
                    .accessibilityAddTraits(.updatesFrequently)
                if CampaignApplicationWithdrawalPolicy.canWithdraw(applicationState) {
                    if withdrawalAttemptMatchesCurrentContext {
                        Text(withdrawalFailed
                             ? "The result wasn’t confirmed. Retrying is safe."
                             : "A previous withdrawal is awaiting confirmation.")
                            .font(.caption)
                            .foregroundStyle(muted)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityAddTraits(.updatesFrequently)
                        Button("Retry withdrawal") {
                            Task { await withdrawApplication(retrying: true) }
                        }
                        .font(.headline)
                        .frame(maxWidth: .infinity, minHeight: 48)
                        .accessibilityHint("Retries with the same request ID and expected application status.")
                        .accessibilityIdentifier("campaign.detail.retry-withdrawal")
                        Button("Check status") {
                            Task { await checkApplicationStatus() }
                        }
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .contentShape(Rectangle())
                        .accessibilityIdentifier("campaign.detail.refresh-withdrawal-status")
                    } else {
                        if withdrawalStorageFailed {
                            Text("This device couldn’t save a safe retry. Try again when Keychain is available.")
                                .font(.caption)
                                .foregroundStyle(muted)
                                .fixedSize(horizontal: false, vertical: true)
                        } else if withdrawalFailed {
                            Text("The withdrawal couldn’t be confirmed. Check the status and try again.")
                                .font(.caption)
                                .foregroundStyle(muted)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Button("Withdraw application") {
                            showingWithdrawalConfirmation = true
                        }
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .accessibilityHint("Withdraws your pending application after confirmation.")
                        .accessibilityIdentifier("campaign.detail.withdraw")
                    }
                }
                if applicationState == .accepted {
                    NavigationLink {
                        NavigationStack {
                            CreatorDealsView()
                        }
                    } label: {
                        Text("View your deals")
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity, minHeight: 48)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(CosignTheme.selectionAccent(isDark: dark))
                    .accessibilityLabel("View your deals")
                    .accessibilityIdentifier("campaign.detail.open-deals")
                }
            } else if let detail {
                let open = CampaignIntakePresentation.isOpen(
                    detail.application_intake, closesAt: detail.applications_close_at, now: now
                )
                Button { showingApplication = true } label: {
                    Text(open ? "Apply" : CampaignIntakePresentation.label(
                        detail.application_intake, closesAt: detail.applications_close_at, now: now
                    ))
                    .font(.headline)
                    .frame(maxWidth: .infinity, minHeight: 54)
                }
                .buttonStyle(.plain)
                .disabled(!open)
                .foregroundStyle(CosignTheme.primaryActionForeground(isEnabled: open, isDark: dark))
                .background(CosignTheme.purple.opacity(open ? 1 : 0.52), in: Capsule())
                .accessibilityLabel(open ? "Apply to campaign" : CampaignIntakePresentation.label(
                    detail.application_intake, closesAt: detail.applications_close_at, now: now
                ))
                .accessibilityHint(open
                    ? "Opens the form to review requirements, sign in if needed, and apply."
                    : "Applications are not open")
                .accessibilityIdentifier("campaign.detail.apply")
            }
        }
        .padding(.horizontal, CosignTheme.mobileContentInset)
        .padding(.top, 13)
        .padding(.bottom, 11)
        .frame(maxWidth: 720)
        .frame(maxWidth: .infinity)
        .cosignStickyActionBarSurface(isDark: dark)
    }

    private func applicationStatusTint(for state: CosignApplicationState) -> Color {
        switch state {
        case .submitted, .underReview:
            CosignTheme.selectionAccent(isDark: dark)
        case .accepted:
            dark ? CosignTheme.darkSuccessInk : CosignTheme.successInk
        case .passed, .withdrawnByCreator, .campaignClosed:
            muted
        }
    }

    private var withdrawalAttemptMatchesCurrentContext: Bool {
        guard let detail, let applicationReceipt,
              let creatorID = currentCreatorID,
              let applicationState,
              CampaignApplicationWithdrawalPolicy.canWithdraw(applicationState),
              let withdrawalAttempt else { return false }
        return CampaignApplicationWithdrawalPolicy.matches(
            withdrawalAttempt,
            campaignID: detail.campaign_id,
            applicationID: applicationReceipt,
            campaignVersion: detail.published_version,
            creatorID: creatorID
        )
    }

    @MainActor private func restoreWithdrawalAttempt(
        campaignID: UUID, campaignVersion: Int, creatorID: UUID
    ) {
        do {
            withdrawalAttempt = try CampaignApplicationWithdrawalAttemptStore.load(
                campaignID: campaignID, creatorID: creatorID, version: campaignVersion
            )
            withdrawalStorageFailed = false
        } catch {
            withdrawalAttempt = nil
            withdrawalStorageFailed = true
        }
    }

    @MainActor private func reconcileWithdrawalAttempt(
        with status: CreatorApplicationStatus?,
        campaignID: UUID,
        campaignVersion: Int,
        creatorID: UUID
    ) {
        guard let attempt = withdrawalAttempt,
              attempt.campaignID == campaignID,
              attempt.creatorID == creatorID,
              attempt.campaignVersion == campaignVersion else { return }

        // An authoritative status response either confirms the withdrawal or
        // proves that the old expected state no longer applies. In both cases
        // the saved idempotency key is no longer needed.
        guard CampaignApplicationWithdrawalPolicy.shouldKeepPendingAttempt(
            attempt,
            status: status,
            campaignID: campaignID,
            campaignVersion: campaignVersion,
            creatorID: creatorID
        ) else {
            do {
                try CampaignApplicationWithdrawalAttemptStore.clear(attempt)
                withdrawalAttempt = nil
                withdrawalStorageFailed = false
                withdrawalFailed = false
            } catch {
                withdrawalStorageFailed = true
            }
            return
        }
    }

    @MainActor private func withdrawApplication(retrying: Bool) async {
        guard let detail, let creatorID = currentCreatorID,
              let applicationID = applicationReceipt,
              let currentState = applicationState,
              CampaignApplicationWithdrawalPolicy.canWithdraw(currentState),
              !withdrawingApplication else { return }

        let attempt: CampaignApplicationWithdrawalAttempt
        if retrying {
            guard let saved = withdrawalAttempt,
                  CampaignApplicationWithdrawalPolicy.matches(
                    saved,
                    campaignID: detail.campaign_id,
                    applicationID: applicationID,
                    campaignVersion: detail.published_version,
                    creatorID: creatorID
                  ) else {
                withdrawalFailed = true
                return
            }
            attempt = saved
        } else {
            guard withdrawalAttempt == nil else { return }
            attempt = CampaignApplicationWithdrawalAttempt(
                campaignID: detail.campaign_id,
                applicationID: applicationID,
                campaignVersion: detail.published_version,
                creatorID: creatorID,
                expectedState: currentState
            )
        }

        do {
            try CampaignApplicationWithdrawalAttemptStore.save(attempt)
        } catch {
            withdrawalStorageFailed = true
            withdrawalFailed = true
            return
        }
        withdrawalAttempt = attempt
        withdrawalStorageFailed = false
        withdrawalFailed = false
        withdrawingApplication = true
        defer {
            withdrawingApplication = false
            scheduleRealtimeRefreshAfterStatusCheck()
        }
        let request = requestGeneration

        do {
            let state = try await CampaignApplicationService.withdraw(
                attempt, expectedCreatorID: creatorID
            )
            guard !Task.isCancelled, request == requestGeneration,
                  currentCreatorID == creatorID,
                  CampaignApplicationStatusRetryPolicy.matches(
                    requestedCampaignID: detail.campaign_id,
                    activeCampaignID: self.detail?.campaign_id,
                    requestedPublishedVersion: detail.published_version,
                    activePublishedVersion: self.detail?.published_version,
                    requestedCreatorID: creatorID,
                    activeCreatorID: currentCreatorID
                  ) else { return }
            applicationState = state
            withdrawalFailed = false
            do {
                try CampaignApplicationWithdrawalAttemptStore.clear(attempt)
                withdrawalAttempt = nil
            } catch {
                // The server has confirmed the terminal state. A later status
                // refresh will safely reconcile a key that Keychain retained.
                withdrawalStorageFailed = true
            }
        } catch {
            guard !Task.isCancelled, request == requestGeneration else { return }
            withdrawalFailed = true
        }
    }

    private func safeExternalURL(_ value: String?) -> URL? {
        guard let value, let components = URLComponents(string: value),
              let scheme = components.scheme?.lowercased(),
              ["http", "https"].contains(scheme),
              let host = components.host, !host.isEmpty,
              components.user == nil, components.password == nil,
              let url = components.url else { return nil }
        return url
    }

    private func nonempty(_ value: String?) -> String? {
        guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty else { return nil }
        return trimmed
    }

    private func money(_ minor: Int?, _ code: String?) -> String? {
        guard let minor, minor >= 0, let code, code.count == 3 else { return nil }
        let formatter = NumberFormatter()
        formatter.numberStyle = .currency
        formatter.currencyCode = code
        let divisor = pow(10.0, Double(formatter.maximumFractionDigits))
        return formatter.string(from: NSNumber(value: Double(minor) / divisor))
    }

    private func dateLabel(_ value: String?) -> String? {
        CampaignDeadlinePresentation.label(value)
    }

    private func typeLabel(_ type: CosignCampaignType) -> String {
        switch type {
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

    private func campaignTypeLabel(_ type: CosignCampaignType, accent: Color) -> some View {
        Text(typeLabel(type))
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(accent)
    }

    private func intakeLabel(_ detail: PublicCampaignDetail) -> some View {
        TimelineView(.periodic(from: .now, by: 30)) { timeline in
            let now = timeline.date
            let isOpen = CampaignIntakePresentation.isOpen(
                detail.application_intake, closesAt: detail.applications_close_at, now: now
            )
            Label(
                isOpen ? "Applications open" : CampaignIntakePresentation.label(
                    detail.application_intake, closesAt: detail.applications_close_at, now: now
                ),
                systemImage: intakeSymbol(detail, now: now)
            )
            .font(.subheadline.weight(.semibold))
            .fixedSize(horizontal: false, vertical: true)
            .foregroundStyle(intakeColor(detail, now: now))
        }
    }

    private func typeAccent(_ type: CosignCampaignType) -> Color {
        switch type {
        case .tiktokShop: CosignTheme.purple
        case .ugc: Color(red: 0.61, green: 0.28, blue: 0.49)
        case .metaAds: Color(red: 0.21, green: 0.42, blue: 0.53)
        }
    }

    private func intakeSymbol(_ detail: PublicCampaignDetail, now: Date = Date()) -> String {
        CampaignIntakePresentation.isOpen(
            detail.application_intake, closesAt: detail.applications_close_at, now: now
        ) ? "person.2.fill" : "pause.circle.fill"
    }

    private func intakeColor(_ detail: PublicCampaignDetail, now: Date = Date()) -> Color {
        CampaignIntakePresentation.isOpen(
            detail.application_intake, closesAt: detail.applications_close_at, now: now
        ) ? (dark ? CosignTheme.darkAppearanceAccent : CosignTheme.appearanceAccent) : muted
    }

    @MainActor private func refresh() async {
        requestGeneration += 1
        let request = requestGeneration
        let creatorID = currentCreatorID
        if loadedCreatorID != creatorID {
            applicationReceipt = nil
            applicationReceiptVersion = nil
            applicationReceiptCreatorID = nil
            applicationState = nil
            withdrawalAttempt = nil
            showingWithdrawalConfirmation = false
            withdrawalFailed = false
            withdrawalStorageFailed = false
        }
        loadedCreatorID = creatorID
        loading = true
        failed = false
        detail = nil
        checkingApplicationStatus = false
        applicationStatusFailed = false
        hasUpdatedSinceOpen = false
        media = PublicCampaignDetailMedia(brandAvatarURL: nil, shopImageURLs: [])
        do {
            var loaded = try await PublicCampaignDetailService.load(
                campaignID: campaignID,
                expectedPublishedVersion: expectedPublishedVersion
            )
            var didLoadUpdatedVersion = false
            if loaded == nil, expectedPublishedVersion != nil {
                loaded = try await PublicCampaignDetailService.load(campaignID: campaignID)
                didLoadUpdatedVersion = loaded != nil
            }
            guard !Task.isCancelled, request == requestGeneration else { return }
            guard creatorID == currentCreatorID else { return }
            let hasMatchingReceipt = loaded.map { loadedDetail in
                CampaignApplicationReceiptContext.matches(
                    receiptID: applicationReceipt,
                    receiptVersion: applicationReceiptVersion,
                    receiptCreatorID: applicationReceiptCreatorID,
                    campaignVersion: loadedDetail.published_version,
                    currentCreatorID: creatorID
                )
            } ?? false
            if !hasMatchingReceipt {
                applicationReceipt = nil
                applicationReceiptVersion = nil
                applicationReceiptCreatorID = nil
                applicationState = nil
            }
            detail = loaded
            loading = false
            hasUpdatedSinceOpen = didLoadUpdatedVersion
            if let loaded {
                let shouldCheckStatus = creatorID != nil
                if let creatorID {
                    restoreWithdrawalAttempt(
                        campaignID: loaded.campaign_id,
                        campaignVersion: loaded.published_version,
                        creatorID: creatorID
                    )
                }
                checkingApplicationStatus = shouldCheckStatus
                if shouldCheckStatus, let creatorID {
                    do {
                        let status = try await CampaignApplicationService.applicationStatus(
                            campaignID: loaded.campaign_id,
                            campaignVersion: loaded.published_version,
                            expectedCreatorID: creatorID
                        )
                        guard !Task.isCancelled, request == requestGeneration else { return }
                        guard currentCreatorID == creatorID else {
                            checkingApplicationStatus = false
                            applicationStatusFailed = true
                            return
                        }
                        applicationReceipt = status?.application_id
                        applicationState = status?.application_state
                        applicationReceiptVersion = status == nil ? nil : loaded.published_version
                        applicationReceiptCreatorID = status == nil ? nil : creatorID
                        reconcileWithdrawalAttempt(
                            with: status,
                            campaignID: loaded.campaign_id,
                            campaignVersion: loaded.published_version,
                            creatorID: creatorID
                        )
                    } catch {
                        guard !Task.isCancelled, request == requestGeneration else { return }
                        guard currentCreatorID == creatorID else {
                            checkingApplicationStatus = false
                            applicationStatusFailed = true
                            return
                        }
                        if let attempt = withdrawalAttempt,
                           attempt.campaignID == loaded.campaign_id,
                           attempt.campaignVersion == loaded.published_version,
                           attempt.creatorID == creatorID {
                            applicationReceipt = attempt.applicationID
                            applicationState = attempt.expectedState
                            applicationReceiptVersion = attempt.campaignVersion
                            applicationReceiptCreatorID = creatorID
                        }
                        applicationStatusFailed = true
                    }
                    checkingApplicationStatus = false
                    scheduleRealtimeRefreshAfterStatusCheck()
                }
                if startsWithApplication, handledApplicationEntryKey != loadTaskKey {
                    handledApplicationEntryKey = loadTaskKey
                    let intakeOpen = CampaignIntakePresentation.isOpen(
                        loaded.application_intake,
                        closesAt: loaded.applications_close_at
                    )
                    if CampaignApplicationEntryPolicy.shouldOpenAutomatically(
                        intakeOpen: intakeOpen,
                        hasConfirmedReceipt: hasConfirmedReceiptForCurrentCreator,
                        loadedCurrentVersionAfterMismatch: didLoadUpdatedVersion,
                        applicationStatusFailed: applicationStatusFailed
                    ) {
                        showingApplication = true
                    }
                }
                let signed = await PublicCampaignDetailService.media(for: loaded)
                guard !Task.isCancelled, request == requestGeneration else { return }
                media = signed
            }
            if creatorID == nil {
                applicationReceipt = nil
                applicationReceiptVersion = nil
                applicationReceiptCreatorID = nil
                applicationState = nil
                withdrawalAttempt = nil
            }
        } catch {
            guard !Task.isCancelled, request == requestGeneration else { return }
            loading = false
            failed = true
        }
    }

    @MainActor private func watchAuthChanges() async {
        guard let client = try? CosignBackend.client else {
            if onPublicLinkSignIn != nil { publicLinkAccess = .signedOut }
            return
        }
        var checkedLinkedOwner = false
        var lastLinkedOwnerID: UUID?
        for await (_, session) in client.auth.authStateChanges {
            guard !Task.isCancelled else { return }
            let nextCreatorID = session?.user.id
            if onPublicLinkSignIn != nil {
                guard !checkedLinkedOwner || lastLinkedOwnerID != nextCreatorID else { continue }
                checkedLinkedOwner = true
                lastLinkedOwnerID = nextCreatorID
                await checkPublicLinkAccess(ownerID: nextCreatorID)
                continue
            }
            guard nextCreatorID != currentCreatorID else { continue }
            currentCreatorID = nextCreatorID
            // The identity-backed task key reloads the public brief and
            // owner-authorized receipt without a synchronous Keychain lookup
            // during SwiftUI rendering.
        }
    }

    @ViewBuilder private func publicLinkFooter(_ detail: PublicCampaignDetail, onSignIn: @escaping () -> Void) -> some View {
        if CampaignIntakePresentation.isOpen(detail.application_intake, closesAt: detail.applications_close_at, now: .now) {
            switch publicLinkAccess {
            case .signedOut:
                Button("Sign in to apply", action: onSignIn)
                    .buttonStyle(.borderedProminent).tint(CosignTheme.purple)
                    .frame(maxWidth: .infinity, minHeight: 60)
                    .cosignStickyActionBarSurface(isDark: dark)
            case .failed:
                Button("Check application access again") {
                    let ownerID = try? CosignBackend.client.auth.currentSession?.user.id
                    Task { await checkPublicLinkAccess(ownerID: ownerID) }
                }
                .buttonStyle(.bordered).tint(CosignTheme.selectionAccent(isDark: dark))
                .frame(maxWidth: .infinity, minHeight: 60)
                .cosignStickyActionBarSurface(isDark: dark)
            case .checking, .browseOnly, .creator:
                EmptyView()
            }
        }
    }

    @MainActor private func checkPublicLinkAccess(ownerID: UUID?) async {
        publicLinkAccessGeneration += 1
        let generation = publicLinkAccessGeneration
        currentCreatorID = nil
        showingApplication = false
        showingWithdrawalConfirmation = false
        guard let ownerID else { publicLinkAccess = .signedOut; return }
        publicLinkAccess = .checking
        do {
            let identities = try await IdentityService.loadAccountSignupIdentities()
            guard identities.ownerUserID == ownerID else { return }
            let canApply: Bool
            if identities.role == .creator,
               case .ready = try await OnboardingResumeService.creator(knownIdentities: identities) {
                canApply = true
            } else {
                canApply = false
            }
            guard !Task.isCancelled, generation == publicLinkAccessGeneration,
                  (try? CosignBackend.client.auth.currentSession?.user.id) == ownerID else { return }
            publicLinkAccess = canApply ? .creator : .browseOnly
            if canApply {
                currentCreatorID = ownerID
                recordBriefPageView()
            }
        } catch {
            guard !Task.isCancelled, generation == publicLinkAccessGeneration,
                  (try? CosignBackend.client.auth.currentSession?.user.id) == ownerID else { return }
            publicLinkAccess = .failed
        }
    }

    @MainActor private func recordBriefPageView() {
        guard let analyticsOwnerID = ProductAnalyticsService.currentAuthenticatedActorID,
              onPublicLinkSignIn == nil || analyticsOwnerID == currentCreatorID else { return }
        Task { await ProductAnalyticsService.recordPageView(.creatorCampaignDetail, expectedActorID: analyticsOwnerID) }
    }

    @MainActor private func refreshApplicationStatusWhileActive() async {
        defer {
            realtimeStatusDebounceTask?.cancel()
            realtimeStatusDebounceTask = nil
            realtimeStatusRefreshPending = false
        }
        guard CampaignApplicationDetailRealtimePolicy.shouldListen(
            isSceneActive: scenePhase == .active,
            isCancelled: Task.isCancelled,
            hasSignedInCreator: currentCreatorID != nil
        ) else { return }

        while CampaignApplicationDetailRealtimePolicy.shouldListen(
            isSceneActive: scenePhase == .active,
            isCancelled: Task.isCancelled,
            hasSignedInCreator: currentCreatorID != nil
        ) {
            do {
                let client = try CosignBackend.client
                guard let ownerID = client.auth.currentSession?.user.id else { return }
                guard currentCreatorID == ownerID else { return }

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
                        guard CampaignApplicationDetailRealtimePolicy.shouldListen(
                            isSceneActive: scenePhase == .active,
                            isCancelled: Task.isCancelled,
                            hasSignedInCreator: currentCreatorID != nil
                        ) else { break }
                        if case .subscribed = status {
                            if hasSubscribed {
                                let activeOwnerID = client.auth.currentSession?.user.id
                                guard activeOwnerID == ownerID,
                                      currentCreatorID == ownerID else { break }
                                scheduleRealtimeStatusRefresh()
                            } else {
                                hasSubscribed = true
                            }
                            continue
                        }

                        guard case .unsubscribed = status, hasSubscribed else { continue }
                        do {
                            try await Task.sleep(
                                nanoseconds: CampaignApplicationDetailRealtimePolicy.reconnectGraceNanoseconds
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
                        guard CampaignApplicationDetailRealtimePolicy.shouldReplaceUnsubscribedChannel(
                            hasSubscribed: hasSubscribed,
                            isStillUnsubscribed: stillUnsubscribed,
                            isSceneActive: scenePhase == .active,
                            isCancelled: Task.isCancelled,
                            hasSignedInCreator: currentCreatorID != nil
                        ), currentCreatorID == ownerID else { continue }
                        let activeOwnerID = client.auth.currentSession?.user.id
                        guard activeOwnerID == ownerID else { break }

                        await client.removeChannel(channel)
                        applicationStatusRealtimeGeneration += 1
                        return
                    }
                }

                do {
                    try await channel.subscribeWithError()
                    let activeOwnerID = client.auth.currentSession?.user.id
                    guard CampaignApplicationDetailRealtimePolicy.shouldListen(
                        isSceneActive: scenePhase == .active,
                        isCancelled: Task.isCancelled,
                        hasSignedInCreator: currentCreatorID != nil
                    ), activeOwnerID == ownerID, currentCreatorID == ownerID else {
                        reconnectTask.cancel()
                        await client.removeChannel(channel)
                        return
                    }
                    if detail != nil,
                       CampaignApplicationDetailRealtimePolicy.canRefresh(
                        isSceneActive: scenePhase == .active,
                        isCancelled: Task.isCancelled,
                        hasSignedInCreator: currentCreatorID != nil,
                        isChecking: checkingApplicationStatus,
                        isWithdrawing: withdrawingApplication,
                        applicationFlowPresented: showingApplication || showingWithdrawalConfirmation
                       ) {
                        await checkApplicationStatus()
                    }

                    let fallbackRefreshTask = Task { @MainActor in
                        while CampaignApplicationDetailRealtimePolicy.shouldListen(
                            isSceneActive: scenePhase == .active,
                            isCancelled: Task.isCancelled,
                            hasSignedInCreator: currentCreatorID != nil
                        ) {
                            do {
                                try await Task.sleep(
                                    nanoseconds: CampaignApplicationDetailRealtimePolicy.fallbackRefreshIntervalNanoseconds
                                )
                            } catch {
                                return
                            }
                            guard !Task.isCancelled else { return }
                            let activeOwnerID = client.auth.currentSession?.user.id
                            guard activeOwnerID == ownerID,
                                  currentCreatorID == ownerID else { return }
                            scheduleRealtimeStatusRefresh()
                        }
                    }

                    for await _ in updates {
                        guard CampaignApplicationDetailRealtimePolicy.shouldListen(
                            isSceneActive: scenePhase == .active,
                            isCancelled: Task.isCancelled,
                            hasSignedInCreator: currentCreatorID != nil
                        ) else { break }
                        let activeOwnerID = client.auth.currentSession?.user.id
                        guard activeOwnerID == ownerID,
                              currentCreatorID == ownerID else { break }
                        scheduleRealtimeStatusRefresh()
                    }
                    fallbackRefreshTask.cancel()
                } catch {
                    // Keep the brief usable if Realtime is temporarily unavailable.
                }
                reconnectTask.cancel()
                await client.removeChannel(channel)
            } catch {
                // Reconnection below retries transient auth or channel failures.
            }

            guard await waitForRealtimeStatusRetry() else { return }
            if detail != nil,
               CampaignApplicationDetailRealtimePolicy.canRefresh(
                isSceneActive: scenePhase == .active,
                isCancelled: Task.isCancelled,
                hasSignedInCreator: currentCreatorID != nil,
                isChecking: checkingApplicationStatus,
                isWithdrawing: withdrawingApplication,
                applicationFlowPresented: showingApplication || showingWithdrawalConfirmation
               ) {
                await checkApplicationStatus()
            }
        }
    }

    @MainActor private func scheduleRealtimeStatusRefresh() {
        realtimeStatusRefreshPending = true
        realtimeStatusDebounceTask?.cancel()
        realtimeStatusDebounceTask = Task { @MainActor in
            do {
                try await Task.sleep(
                    nanoseconds: CampaignApplicationDetailRealtimePolicy.invalidationDebounceNanoseconds
                )
            } catch {
                return
            }
            guard !Task.isCancelled else { return }
            await flushPendingRealtimeStatusRefresh()
        }
    }

    @MainActor private func flushPendingRealtimeStatusRefresh() async {
        guard realtimeStatusRefreshPending,
              detail != nil,
              CampaignApplicationDetailRealtimePolicy.canRefresh(
                isSceneActive: scenePhase == .active,
                isCancelled: Task.isCancelled,
                hasSignedInCreator: currentCreatorID != nil,
                isChecking: checkingApplicationStatus,
                isWithdrawing: withdrawingApplication,
                applicationFlowPresented: showingApplication || showingWithdrawalConfirmation
              ) else { return }
        realtimeStatusRefreshPending = false
        realtimeStatusDebounceTask = nil
        await checkApplicationStatus()
    }

    @MainActor private func waitForRealtimeStatusRetry() async -> Bool {
        do {
            try await Task.sleep(
                nanoseconds: CampaignApplicationDetailRealtimePolicy.reconnectIntervalNanoseconds
            )
        } catch {
            return false
        }
        return CampaignApplicationDetailRealtimePolicy.shouldListen(
            isSceneActive: scenePhase == .active,
            isCancelled: Task.isCancelled,
            hasSignedInCreator: currentCreatorID != nil
        )
    }

    @MainActor private func checkApplicationStatus() async {
        // Reserve the read before the first await so fast repeated taps or
        // overlapping refresh triggers cannot race two receipt snapshots.
        guard CampaignApplicationStatusRetryPolicy.canBegin(
            isChecking: checkingApplicationStatus
        ) else { return }
        guard let requestedDetail = detail, let creatorID = currentCreatorID else {
            applicationStatusFailed = true
            return
        }

        let request = requestGeneration
        checkingApplicationStatus = true
        applicationStatusFailed = false

        do {
            let status = try await CampaignApplicationService.applicationStatus(
                campaignID: requestedDetail.campaign_id,
                campaignVersion: requestedDetail.published_version,
                expectedCreatorID: creatorID
            )
            guard !Task.isCancelled, request == requestGeneration else { return }
            guard CampaignApplicationStatusRetryPolicy.matches(
                requestedCampaignID: requestedDetail.campaign_id,
                activeCampaignID: detail?.campaign_id,
                requestedPublishedVersion: requestedDetail.published_version,
                activePublishedVersion: detail?.published_version,
                requestedCreatorID: creatorID,
                activeCreatorID: currentCreatorID
            ) else {
                checkingApplicationStatus = false
                applicationStatusFailed = true
                scheduleRealtimeRefreshAfterStatusCheck()
                return
            }

            applicationReceipt = status?.application_id
            applicationState = status?.application_state
            applicationReceiptVersion = status == nil ? nil : requestedDetail.published_version
            applicationReceiptCreatorID = status == nil ? nil : creatorID
            reconcileWithdrawalAttempt(
                with: status,
                campaignID: requestedDetail.campaign_id,
                campaignVersion: requestedDetail.published_version,
                creatorID: creatorID
            )
            checkingApplicationStatus = false
            scheduleRealtimeRefreshAfterStatusCheck()
        } catch {
            guard !Task.isCancelled, request == requestGeneration else { return }
            checkingApplicationStatus = false
            applicationStatusFailed = true
            scheduleRealtimeRefreshAfterStatusCheck()
        }
    }

    @MainActor private func scheduleRealtimeRefreshAfterStatusCheck() {
        guard realtimeStatusRefreshPending,
              !withdrawingApplication,
              !showingApplication,
              !showingWithdrawalConfirmation else { return }
        scheduleRealtimeStatusRefresh()
    }
}
