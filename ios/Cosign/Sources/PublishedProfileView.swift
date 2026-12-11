import SwiftUI

// Reusable public surface for Board, Brand discovery, and campaign-detail
// navigation. It reads only server-published data through PublishedProfileService.
struct PublishedProfileView: View {
    let handle: String
    var onReachOut: (() -> Void)?

    init(handle: String, onReachOut: (() -> Void)? = nil) {
        self.handle = handle
        self.onReachOut = onReachOut
    }

    private struct CampaignSelection: Identifiable {
        let id: UUID
        let publishedVersion: Int
    }

    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.scenePhase) private var scenePhase
    @State private var profile: PublishedProfile?
    @State private var avatarURL: URL?
    @State private var loading = true
    @State private var refreshing = false
    @State private var failed = false
    @State private var refreshFailed = false
    @State private var failureTitle = "Profile couldn't load"
    @State private var failureMessage = "Check your connection and try again."
    @State private var brandCampaigns: [PublicCampaignCard] = []
    @State private var brandCampaignShopImages: [UUID: URL] = [:]
    @State private var brandCampaignCursor: PublicCampaignCursor?
    @State private var brandCampaignsLoading = false
    @State private var brandCampaignsFailed = false
    @State private var brandCampaignsLoadingMore = false
    @State private var brandCampaignsMoreFailed = false
    @State private var brandCampaignsRequestID = UUID()
    @State private var profileRequestID = UUID()
    @State private var selectedCampaign: CampaignSelection?

    private var dark: Bool { colorScheme == .dark }
    private var ink: Color { dark ? CosignTheme.darkInk : CosignTheme.ink }
    private var muted: Color { dark ? CosignTheme.darkMuted : CosignTheme.muted }
    private var accent: Color {
        dark ? CosignTheme.darkAppearanceAccent : CosignTheme.appearanceAccent
    }

    var body: some View {
        ZStack {
            CosignWorkspaceBackground(isDark: dark)
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    profileHeader

                    if loading && profile == nil {
                        VStack(spacing: 12) {
                            ProgressView()
                                .tint(accent)
                                .accessibilityHidden(true)
                            Text("Loading public profile…")
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(muted)
                        }
                        .frame(maxWidth: .infinity, minHeight: 150)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("Loading public profile")
                    } else if failed && profile == nil {
                        statePanel(
                            title: failureTitle,
                            message: failureMessage,
                            actionTitle: "Retry"
                        ) {
                            Task { await refresh() }
                        }
                    } else if let profile {
                        VStack(alignment: .leading, spacing: 14) {
                            if refreshing {
                                HStack(spacing: 9) {
                                    ProgressView()
                                        .controlSize(.small)
                                        .tint(accent)
                                        .accessibilityHidden(true)
                                    Text("Updating profile")
                                        .font(.caption.weight(.medium))
                                        .foregroundStyle(muted)
                                }
                                .accessibilityElement(children: .ignore)
                                .accessibilityLabel("Updating public profile")
                            }
                            if refreshFailed {
                                refreshFailureNotice
                            }
                            profileContent(profile)
                        }
                    } else {
                        statePanel(
                            title: "Profile unavailable",
                            message: "This profile isn’t public, or the link may have changed."
                        )
                    }
                }
                .frame(maxWidth: CosignTheme.workspaceContentMaxWidth, alignment: .leading)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, CosignTheme.mobileContentInset)
                .padding(.bottom, 36)
            }
            .scrollIndicators(.hidden)
            .accessibilityIdentifier("public-profile.scroll")
            .refreshable { await refresh(preservingContent: true) }
            // Keep scrolled section headings below the sheet's native grabber.
            // Putting this inset on the viewport (instead of the scroll content)
            // keeps the grabber area clear throughout the scroll.
            .padding(.top, 28)
        }
        .task(id: handle) { await refresh() }
        .onChange(of: scenePhase) { _, nextPhase in
            guard nextPhase == .active, profile != nil else { return }
            Task { await refresh(preservingContent: true) }
        }
        .toolbar(.hidden, for: .navigationBar)
        .sheet(item: $selectedCampaign) { selection in
            PublicCampaignDetailView(campaignID: selection.id,
                                     expectedPublishedVersion: selection.publishedVersion)
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
                .presentationCornerRadius(26)
        }
    }

    @MainActor
    private func refresh(preservingContent: Bool = false) async {
        let requestID = UUID()
        profileRequestID = requestID
        let keepCurrentProfile = preservingContent && profile?.identity.handle == handle
        loading = !keepCurrentProfile
        refreshing = keepCurrentProfile
        failed = false
        refreshFailed = false
        failureTitle = "Profile couldn't load"
        failureMessage = "Check your connection and try again."
        brandCampaignsRequestID = UUID()
        brandCampaignsLoading = false
        brandCampaignsLoadingMore = false
        if !keepCurrentProfile {
            profile = nil
            avatarURL = nil
            brandCampaigns = []
            brandCampaignShopImages = [:]
            brandCampaignCursor = nil
            brandCampaignsFailed = false
            brandCampaignsMoreFailed = false
        }
        do {
            let loaded = try await PublishedProfileService.load(handle: handle)
            guard !Task.isCancelled, profileRequestID == requestID else { return }
            let previousProfileID = profile?.identity.id
            profile = loaded
            if let loaded {
                if previousProfileID != loaded.identity.id {
                    avatarURL = nil
                }
                let signedURL = await PublishedProfileService.avatarURL(for: loaded)
                guard !Task.isCancelled, profileRequestID == requestID else { return }
                avatarURL = signedURL
                if case .brand = loaded.details,
                   PublicBrandCampaignCardsAvailability.previewReady {
                    await loadBrandCampaigns(
                        handle: loaded.identity.handle,
                        before: nil,
                        replacing: true,
                        requestID: brandCampaignsRequestID
                    )
                } else {
                    brandCampaigns = []
                    brandCampaignShopImages = [:]
                    brandCampaignCursor = nil
                    brandCampaignsFailed = false
                    brandCampaignsMoreFailed = false
                }
            } else {
                profile = nil
                avatarURL = nil
                brandCampaigns = []
                brandCampaignShopImages = [:]
                brandCampaignCursor = nil
                brandCampaignsFailed = false
                brandCampaignsMoreFailed = false
            }
        } catch {
            guard !Task.isCancelled, profileRequestID == requestID else { return }
            if let profileError = error as? PublishedProfileError {
                switch profileError {
                case .missingFinalDetails:
                    failureTitle = "Profile details unavailable"
                    failureMessage = "This published profile is missing required details. Try again later."
                }
            }
            if keepCurrentProfile {
                refreshFailed = true
            } else {
                failed = true
            }
        }
        if profileRequestID == requestID {
            loading = false
            refreshing = false
        }
    }

    private var refreshFailureNotice: some View {
        HStack(alignment: .center, spacing: 12) {
            Text("Couldn’t update. Showing the last loaded profile.")
                .font(.caption.weight(.medium))
                .foregroundStyle(muted)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 4)
            Button("Retry") {
                Task { await refresh(preservingContent: true) }
            }
            .font(.caption.weight(.semibold))
            .foregroundStyle(accent)
            .frame(minHeight: 44)
            .accessibilityHint("Reload this public profile")
        }
        .padding(.horizontal, 13)
        .padding(.vertical, 11)
        .background(
            (dark ? CosignTheme.darkSoftSurface : CosignTheme.softSurface),
            in: RoundedRectangle(cornerRadius: 13, style: .continuous)
        )
        .accessibilityElement(children: .contain)
    }

    private func profileContent(_ profile: PublishedProfile) -> some View {
        VStack(alignment: .leading, spacing: 15) {
            profileHero(profile)
            PublicContentSafetyReportButton(content: .profile(profile.identity.id))

            switch profile.details {
            case .creator(let details):
                if let reviewSummary = profile.reviewSummary {
                    creatorReviewSummary(reviewSummary)
                }
                if onReachOut != nil {
                    reachOutButton(for: profile)
                }
                creatorSections(details)
                if !hasPublicCreatorDetails(details)
                    && profile.featuredAccounts.isEmpty
                    && !profile.featuredAccountsUnavailable {
                    creatorEmptyState
                }
                if !profile.featuredAccounts.isEmpty {
                    featuredAccounts(profile.featuredAccounts)
                } else if profile.featuredAccountsUnavailable {
                    featuredAccountsUnavailable
                }
            case .brand(let details):
                if PublicBrandCampaignCardsAvailability.previewReady {
                    publicBrandCampaignsSection()
                }
                brandSections(details)
            }
        }
    }

    private func creatorReviewSummary(_ summary: PublishedReviewSummary) -> some View {
        let ratingDetails = VStack(alignment: .leading, spacing: 3) {
            Text(summary.average_rating ?? 0, format: .number.precision(.fractionLength(1)))
                .font(.headline.weight(.bold))
                .foregroundStyle(ink)
            Text("From \(summary.rating_count) completed campaign\(summary.rating_count == 1 ? "" : "s")")
                .font(.caption.weight(.medium))
                .foregroundStyle(muted)
                .fixedSize(horizontal: false, vertical: true)
        }

        return Group {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(alignment: .top, spacing: 12) {
                        Image(systemName: "star.fill")
                            .font(.system(size: 18, weight: .semibold))
                            .foregroundStyle(accent)
                            .accessibilityHidden(true)
                        ratingDetails
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    Text("Brand ratings")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(muted)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                HStack(alignment: .center, spacing: 12) {
                    Image(systemName: "star.fill")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(accent)
                        .accessibilityHidden(true)
                    ratingDetails
                    Spacer(minLength: 0)
                    Text("Brand ratings")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(muted)
                }
            }
        }
        .padding(.horizontal, 15)
        .padding(.vertical, 13)
        .background(
            (dark ? CosignTheme.darkSoftSurface : CosignTheme.softSurface),
            in: RoundedRectangle(cornerRadius: 15, style: .continuous)
        )
        .overlay(RoundedRectangle(cornerRadius: 15, style: .continuous).strokeBorder(
            dark ? Color.white.opacity(0.11) : CosignTheme.softBorder.opacity(0.88), lineWidth: 1
        ))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Brand rating \(summary.average_rating ?? 0, format: .number.precision(.fractionLength(1))) out of 5 from \(summary.rating_count) completed campaigns")
    }

    private var profileHeader: some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(spacing: 10) {
                    HStack {
                        CosignBackButton(title: "Back", isDark: dark) { dismiss() }
                        Spacer(minLength: 0)
                        shareProfileLink
                    }
                    CosignCenteredWordmark(isDark: dark, width: 112)
                }
            } else {
                ZStack {
                    CosignCenteredWordmark(isDark: dark, width: 112)
                    HStack {
                        CosignBackButton(title: "Back", isDark: dark) { dismiss() }
                        Spacer(minLength: 0)
                        shareProfileLink
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, minHeight: 44)
    }

    @ViewBuilder
    private var shareProfileLink: some View {
        if profile != nil, let url = NativePublicProfileLink.url(for: handle) {
            ShareLink(item: url) {
                Image(systemName: "square.and.arrow.up")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(accent)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Share public profile")
            .accessibilityHint("Shares this public Cosign profile link")
            .accessibilityIdentifier("profile.share-link")
        } else {
            Color.clear.frame(width: 44, height: 44).accessibilityHidden(true)
        }
    }

    private func reachOutButton(for profile: PublishedProfile) -> some View {
        Button { onReachOut?() } label: {
            HStack(spacing: 10) {
                Image(systemName: "paperplane.fill")
                    .font(.subheadline.weight(.semibold))
                    .accessibilityHidden(true)
                Text("Reach out")
                    .font(.headline.weight(.semibold))
                Spacer(minLength: 8)
                Image(systemName: "arrow.right")
                    .font(.subheadline.weight(.bold))
                    .accessibilityHidden(true)
            }
            .foregroundStyle(dark ? CosignTheme.ink : .white)
            .padding(.horizontal, 17)
            .frame(maxWidth: .infinity, minHeight: 54)
            .background(
                LinearGradient(
                    colors: dark
                        ? [CosignTheme.darkAppearanceAccent, CosignTheme.darkAppearanceAccent.opacity(0.82)]
                        : [CosignTheme.purple, CosignTheme.appearanceAccent],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                ),
                in: RoundedRectangle(cornerRadius: 17, style: .continuous)
            )
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Reach out to \(profile.identity.display_name)")
        .accessibilityHint("Choose a published campaign and send a private invitation")
    }

    private func profileHero(_ profile: PublishedProfile) -> some View {
        let bio = profile.identity.bio?.trimmingCharacters(in: .whitespacesAndNewlines)
        return VStack(alignment: .leading, spacing: 14) {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 12) {
                    avatar(profile.identity.display_name, size: 86)
                    profileIdentity(profile)
                }
            } else {
                HStack(alignment: .center, spacing: 15) {
                    avatar(profile.identity.display_name, size: 76)
                    profileIdentity(profile)
                }
            }
            if let bio, !bio.isEmpty {
                Text(bio)
                    .font(.body)
                    .foregroundStyle(muted)
                    .lineSpacing(2)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 2)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 4)
    }

    private func profileIdentity(_ profile: PublishedProfile) -> some View {
        let roleTitle = profile.identity.kind == .creator ? "Creator" : "Brand"
        return VStack(alignment: .leading, spacing: 5) {
            Text(profile.identity.display_name)
                .font(.system(.title, design: .rounded, weight: .bold))
                .tracking(-0.45)
                .foregroundStyle(ink)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            HStack(spacing: 6) {
                Text("@\(profile.identity.handle)")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(accent)
                    .textSelection(.enabled)
                Text("·")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(muted)
                    .accessibilityHidden(true)
                Text(roleTitle)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(muted)
                    .accessibilityLabel(profile.identity.kind == .creator ? "Public Creator profile" : "Public Brand profile")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func publicBrandCampaignsSection() -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Public campaigns")
                .font(.system(.title3, design: .rounded, weight: .bold))
                .foregroundStyle(ink)
                .accessibilityAddTraits(.isHeader)

            if !PublicBrandCampaignCardsAvailability.previewReady {
                Text("Public campaigns are not available right now.")
                    .foregroundStyle(muted)
            } else if brandCampaignsLoading && brandCampaigns.isEmpty {
                ProgressView("Loading public campaigns…")
                    .frame(maxWidth: .infinity, minHeight: 80)
                    .tint(accent)
            } else if brandCampaignsFailed && brandCampaigns.isEmpty {
                Text("Public campaigns couldn't load.")
                    .foregroundStyle(muted)
                Button {
                    Task {
                        await loadBrandCampaigns(
                            handle: handle,
                            before: nil,
                            replacing: true,
                            requestID: brandCampaignsRequestID
                        )
                    }
                } label: {
                    Label("Retry", systemImage: "arrow.clockwise")
                        .font(.subheadline.weight(.semibold))
                        .frame(minHeight: 44)
                }
                .buttonStyle(.plain)
                .foregroundStyle(accent)
                .accessibilityLabel("Retry loading public campaigns")
                .accessibilityHint("Reloads the public campaign list.")
            } else if brandCampaigns.isEmpty {
                Text("No campaigns are published.")
                    .foregroundStyle(muted)
            } else {
                if brandCampaignsLoading {
                    HStack(spacing: 8) {
                        ProgressView()
                            .controlSize(.small)
                            .tint(accent)
                            .accessibilityHidden(true)
                        Text("Updating campaigns")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(muted)
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("Updating public campaigns")
                } else if brandCampaignsFailed {
                    HStack(spacing: 10) {
                        Text("Couldn’t update campaigns. Showing the last loaded list.")
                            .font(.caption)
                            .foregroundStyle(muted)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 4)
                        Button("Retry") {
                            Task {
                                await loadBrandCampaigns(
                                    handle: handle,
                                    before: nil,
                                    replacing: true,
                                    requestID: brandCampaignsRequestID
                                )
                            }
                        }
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(accent)
                        .frame(minHeight: 44)
                    }
                }
                ForEach(brandCampaigns, id: \.campaign_id) { card in
                    publicCampaignCard(card)
                }
                if brandCampaignCursor != nil {
                    Button(brandCampaignsLoadingMore
                           ? "Loading more…"
                           : brandCampaignsMoreFailed
                                ? "Retry loading more campaigns"
                                : "Load more campaigns") {
                        Task { await loadMoreBrandCampaigns() }
                    }
                    .disabled(brandCampaignsLoadingMore)
                    .frame(maxWidth: .infinity, minHeight: 48)
                    .buttonStyle(.bordered)
                    .tint(accent)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .id("public-brand-campaigns")
    }

    private func publicCampaignCard(_ card: PublicCampaignCard) -> some View {
        let displayedTitle: String
        if let title = card.title?.trimmingCharacters(in: .whitespacesAndNewlines),
           !title.isEmpty {
            displayedTitle = title
        } else {
            displayedTitle = "Untitled campaign"
        }
        return VStack(alignment: .leading, spacing: 13) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    campaignTypeBadge(card.campaign_type)
                    Spacer(minLength: 8)
                    intakeBadge(card)
                }
                VStack(alignment: .leading, spacing: 8) {
                    campaignTypeBadge(card.campaign_type)
                    intakeBadge(card)
                }
            }
            if let imageURL = brandCampaignShopImages[card.campaign_id] {
                AsyncImage(url: imageURL) { image in
                    image.resizable().scaledToFill()
                } placeholder: {
                    CosignTheme.selectionSurface(isDark: dark)
                }
                .frame(maxWidth: .infinity)
                .aspectRatio(1.7, contentMode: .fit)
                .clipped()
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .accessibilityLabel("Campaign product image")
            }
            Text(displayedTitle)
                .font(.headline)
                .foregroundStyle(ink)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            Text(campaignPaySummary(card))
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(ink)
                .fixedSize(horizontal: false, vertical: true)
            if let summary = PublishedProfileDisplayRules.text(card.deliverables_summary) {
                Text(summary)
                    .font(.subheadline)
                    .foregroundStyle(muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let close = CampaignIntakePresentation.futureDeadline(card.applications_close_at) {
                Text("Applications close \(close.formatted(date: .abbreviated, time: .omitted))")
                    .font(.caption).foregroundStyle(muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Button {
                selectedCampaign = CampaignSelection(
                    id: card.campaign_id, publishedVersion: card.published_version
                )
            } label: {
                Label("View campaign", systemImage: "arrow.up.right")
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity, minHeight: 46)
            }
            .buttonStyle(.bordered)
            .tint(accent)
            .accessibilityLabel("View campaign, \(displayedTitle)")
            .accessibilityHint("Opens details for this published campaign.")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .cosignBrandCard(isDark: dark, padding: 14, cornerRadius: 18)
    }

    private func campaignTypeBadge(_ type: CosignCampaignType) -> some View {
        Text(campaignLabel(type.rawValue))
            .font(.caption.weight(.bold))
            .foregroundStyle(campaignAccent(type))
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(campaignAccent(type).opacity(dark ? 0.18 : 0.1), in: Capsule())
            .accessibilityElement(children: .combine)
    }

    private func intakeBadge(_ card: PublicCampaignCard) -> some View {
        Text(CampaignIntakePresentation.label(
            card.application_intake, closesAt: card.applications_close_at
        ))
        .font(.caption.weight(.semibold))
        .foregroundStyle(muted)
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(dark ? CosignTheme.darkSoftSurface : CosignTheme.softSurface, in: Capsule())
        .accessibilityElement(children: .combine)
    }

    @MainActor
    private func loadBrandCampaigns(
        handle: String,
        before: PublicCampaignCursor?,
        replacing: Bool,
        requestID: UUID
    ) async {
        if replacing {
            guard !brandCampaignsLoading else { return }
            brandCampaignsLoading = true
            brandCampaignsFailed = false
        } else {
            guard !brandCampaignsLoadingMore else { return }
            brandCampaignsLoadingMore = true
            brandCampaignsMoreFailed = false
        }
        defer {
            if brandCampaignsRequestID == requestID {
                if replacing { brandCampaignsLoading = false }
                else { brandCampaignsLoadingMore = false }
            }
        }
        do {
            let page = try await PublicBrandCampaignCardsService.list(
                brandHandle: handle, before: before
            )
            guard !Task.isCancelled, brandCampaignsRequestID == requestID else { return }
            let imageURLs = await signedShopImages(for: page.cards)
            guard !Task.isCancelled, brandCampaignsRequestID == requestID else { return }
            if replacing {
                brandCampaigns = page.cards
                brandCampaignShopImages = imageURLs
            } else {
                brandCampaigns.append(contentsOf: page.cards)
                brandCampaignShopImages.merge(imageURLs) { _, new in new }
            }
            brandCampaignCursor = page.nextCursor
        } catch {
            guard brandCampaignsRequestID == requestID else { return }
            if replacing { brandCampaignsFailed = true }
            else { brandCampaignsMoreFailed = true }
        }
    }

    @MainActor
    private func loadMoreBrandCampaigns() async {
        guard let cursor = brandCampaignCursor, !brandCampaignsLoadingMore else { return }
        await loadBrandCampaigns(
            handle: handle,
            before: cursor,
            replacing: false,
            requestID: brandCampaignsRequestID
        )
    }

    private func signedShopImages(for cards: [PublicCampaignCard]) async -> [UUID: URL] {
        await withTaskGroup(of: (UUID, URL?).self) { group in
            for card in cards where card.campaign_type == .tiktokShop {
                group.addTask {
                    let media = await PublicCampaignCardsService.media(
                        for: card, includeBrandAvatar: false
                    )
                    return (card.campaign_id, media.shopImageURL)
                }
            }
            var urls: [UUID: URL] = [:]
            for await (campaignID, url) in group {
                if let url { urls[campaignID] = url }
            }
            return urls
        }
    }

    private func campaignAccent(_ type: CosignCampaignType) -> Color {
        switch type {
        case .tiktokShop: CosignTheme.purple
        case .ugc: Color(red: 0.61, green: 0.28, blue: 0.49)
        case .metaAds: Color(red: 0.21, green: 0.42, blue: 0.53)
        }
    }

    private func campaignPaySummary(_ card: PublicCampaignCard) -> String {
        var parts: [String] = []
        if let minor = card.flat_pay_minor, minor >= 0,
           let currency = card.currency_code, currency.count == 3 {
            let formatter = NumberFormatter()
            formatter.numberStyle = .currency
            formatter.currencyCode = currency
            let divisor = pow(10.0, Double(formatter.maximumFractionDigits))
            if let formatted = formatter.string(from: NSNumber(value: Double(minor) / divisor)) {
                parts.append("\(formatted) flat")
            }
        }
        for term in [card.commission_terms, card.product_terms, card.reimbursement_terms] {
            if let term, !term.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                parts.append(term)
            }
        }
        return parts.isEmpty ? "Compensation details in the campaign brief." : parts.joined(separator: " · ")
    }

    private func avatar(_ name: String, size: CGFloat) -> some View {
        ZStack {
            Circle().fill(CosignTheme.selectionSurface(isDark: dark))
            if let avatarURL {
                AsyncImage(url: avatarURL) { image in
                    image.resizable().scaledToFill()
                } placeholder: {
                    initial(name, size: size)
                }
                .frame(width: size, height: size).clipShape(Circle())
            } else {
                initial(name, size: size)
            }
        }
        .frame(width: size, height: size)
        .overlay(Circle().strokeBorder(accent.opacity(0.2), lineWidth: 1))
        .accessibilityHidden(true)
    }

    private func initial(_ name: String, size: CGFloat) -> some View {
        Text(String(name.prefix(1)).uppercased())
            .font(.system(size: size * 0.42, weight: .bold, design: .rounded))
            .foregroundStyle(accent)
    }

    private func creatorSections(_ details: PublishedCreatorDetails) -> some View {
        let signature = PublishedProfileDisplayRules.values(details.creative_signature)
        let niches = PublishedProfileDisplayRules.values(details.niches)
        let campaignTypes = PublishedProfileDisplayRules.values(details.campaign_types.map(campaignLabel))
        let experience = PublishedProfileDisplayRules.text(details.experience) ?? ""
        let workLinks = details.work_example_urls.compactMap { safeExternalURL($0) }

        return VStack(spacing: 12) {
            if !workLinks.isEmpty {
                profileSection("Selected work") {
                    ForEach(Array(workLinks.enumerated()), id: \.offset) { index, url in
                        let host = url.host ?? url.absoluteString
                        if index > 0 {
                            Divider().accessibilityHidden(true)
                        }
                        Link(destination: url) {
                            HStack {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text("Work example \(index + 1)")
                                        .font(.subheadline.weight(.semibold))
                                    Text(url.host ?? url.absoluteString)
                                        .font(.caption).foregroundStyle(muted)
                                        .textSelection(.enabled)
                                }
                                Spacer()
                                Image(systemName: "arrow.up.right")
                                    .foregroundStyle(accent)
                                    .accessibilityHidden(true)
                            }
                            .frame(maxWidth: .infinity, minHeight: 50)
                        }
                        .foregroundStyle(ink)
                        .accessibilityLabel("Work example \(index + 1) on \(host), opens in browser")
                    }
                }
            }
            if !experience.isEmpty || !signature.isEmpty || !niches.isEmpty || !campaignTypes.isEmpty {
                profileSection("Creator details") {
                    if !experience.isEmpty {
                        fact("Experience", experience)
                    }
                    if !signature.isEmpty {
                        detailGroup("Creative signature", values: signature)
                    }
                    if !niches.isEmpty {
                        detailGroup("Niches", values: niches)
                    }
                    if !campaignTypes.isEmpty {
                        detailGroup("Campaign interests", values: campaignTypes)
                    }
                }
            }
        }
    }

    private var creatorEmptyState: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text("Profile details")
                .font(.system(.title3, design: .rounded, weight: .bold))
                .foregroundStyle(ink)
                .accessibilityAddTraits(.isHeader)
            Text("No additional public details are listed.")
                .font(.body)
                .foregroundStyle(muted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, 16)
        .overlay(alignment: .top) {
            Rectangle()
                .fill(dark ? CosignTheme.darkSoftBorder : CosignTheme.softBorder)
                .frame(height: 1)
                .accessibilityHidden(true)
        }
    }

    private func hasPublicCreatorDetails(_ details: PublishedCreatorDetails) -> Bool {
        let experience = details.experience.trimmingCharacters(in: .whitespacesAndNewlines)
        let hasSignature = details.creative_signature.contains {
            !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        let hasNiches = details.niches.contains {
            !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        let hasCampaignTypes = details.campaign_types.contains {
            !campaignLabel($0).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        let hasWorkLinks = details.work_example_urls.contains {
            safeExternalURL($0) != nil
        }
        return !experience.isEmpty || hasSignature || hasNiches || hasCampaignTypes || hasWorkLinks
    }

    private func brandSections(_ details: PublishedBrandDetails) -> some View {
        let about = PublishedProfileDisplayRules.text(details.about)
        let industry = PublishedProfileDisplayRules.text(details.industry)
        let website = safeExternalURL(details.website)
        let campaignTypes = PublishedProfileDisplayRules.values(details.campaign_types.map(campaignLabel))
        let goal = PublishedProfileDisplayRules.text(details.partnership_goal)
        let hasAdditionalDetails = about != nil || industry != nil || website != nil
            || !campaignTypes.isEmpty || goal != nil || details.years_in_business >= 0

        return profileSection("About the brand") {
            if let about {
                Text(about).foregroundStyle(muted)
            }
            if let industry {
                fact("Industry", industry)
            }
            if details.years_in_business >= 0 {
                fact("Years in business", String(details.years_in_business))
            }
            if let website {
                Link("Visit website", destination: website)
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(CosignTheme.purple)
                    .frame(minHeight: 44)
                    .accessibilityLabel("Visit website, opens in browser")
            }
            if !campaignTypes.isEmpty || goal != nil {
                Rectangle()
                    .fill(dark ? CosignTheme.darkSoftBorder : CosignTheme.softBorder)
                    .frame(height: 1)
                    .padding(.vertical, 2)
                    .accessibilityHidden(true)
            }
            if !campaignTypes.isEmpty {
                detailGroup("Campaign interests", values: campaignTypes)
            }
            if let goal {
                VStack(alignment: .leading, spacing: 5) {
                    Text("Partnership goal")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(ink)
                    Text(goal).foregroundStyle(muted)
                }
            }
            if !hasAdditionalDetails {
                Text("No additional public details are available.")
                    .foregroundStyle(muted)
            }
        }
    }

    private func detailGroup(_ title: String, values: [String]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(ink)
            chips(values)
        }
    }

    private func featuredAccounts(_ accounts: [PublishedFeaturedSocialAccount]) -> some View {
        profileSection("Verified social accounts") {
            ForEach(Array(accounts.enumerated()), id: \.offset) { index, account in
                if index > 0 {
                    Divider().accessibilityHidden(true)
                }
                verifiedAccountRow(account)
            }
        }
    }

    private var featuredAccountsUnavailable: some View {
        profileSection("Verified social accounts") {
            Text("Verified account details couldn't load.")
                .foregroundStyle(muted)
            Button {
                Task { await refresh() }
            } label: {
                Label("Retry", systemImage: "arrow.clockwise")
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(.bordered)
            .tint(accent)
            .accessibilityHint("Reloads this public profile and its verified accounts")
        }
    }

    private func verifiedAccountRow(_ account: PublishedFeaturedSocialAccount) -> some View {
        let handle = account.display_handle?.trimmingCharacters(in: .whitespacesAndNewlines)
        let providerName = account.provider_display_name?.trimmingCharacters(in: .whitespacesAndNewlines)
        let accountDescription = handle.flatMap { $0.isEmpty ? nil : $0 }
            ?? providerName.flatMap { $0.isEmpty ? nil : "Display name · \($0)" }
            ?? "Handle not listed"
        let verifiedColor = dark ? CosignTheme.darkSuccessInk : CosignTheme.successInk
        return ViewThatFits(in: .horizontal) {
            HStack(alignment: .center, spacing: 12) {
                accountIdentity(account.platformName, description: accountDescription)
                Spacer(minLength: 4)
                Text("Verified")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(verifiedColor)
            }
            VStack(alignment: .leading, spacing: 6) {
                accountIdentity(account.platformName, description: accountDescription)
                Text("Ownership verified")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(verifiedColor)
            }
        }
        .padding(.vertical, 9)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(account.platformName) account, \(accountDescription), ownership verified")
    }

    private func accountIdentity(_ platform: String, description: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(platform)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(ink)
            Text(description)
                .font(.footnote)
                .foregroundStyle(muted)
                .textSelection(.enabled)
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private func fact(_ title: String, _ value: String) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .top, spacing: 12) {
                Text(title).foregroundStyle(muted)
                Spacer(minLength: 8)
                Text(value).fontWeight(.semibold).foregroundStyle(ink)
                    .multilineTextAlignment(.trailing)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(title).foregroundStyle(muted)
                Text(value).fontWeight(.semibold).foregroundStyle(ink)
            }
        }
        .font(.subheadline)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func profileSection<Content: View>(
        _ title: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 13) {
            Text(title)
                .font(.system(.title3, design: .rounded, weight: .bold))
                .foregroundStyle(ink)
                .accessibilityAddTraits(.isHeader)
            content()
                .font(.body)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, 16)
        .overlay(alignment: .top) {
            Rectangle()
                .fill(dark ? CosignTheme.darkSoftBorder : CosignTheme.softBorder)
                .frame(height: 1)
                .accessibilityHidden(true)
        }
    }

    private func chips(_ values: [String]) -> some View {
        Text(values.joined(separator: " · "))
            .font(.subheadline)
            .foregroundStyle(muted)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func statePanel(
        title: String,
        message: String,
        actionTitle: String? = nil,
        action: (() -> Void)? = nil
    ) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(.system(.title3, design: .rounded, weight: .bold))
                .foregroundStyle(ink)
                .accessibilityAddTraits(.isHeader)
            Text(message)
                .font(.body)
                .foregroundStyle(muted)
                .lineSpacing(2)
                .fixedSize(horizontal: false, vertical: true)
            if let actionTitle, let action {
                Button(action: action) {
                    Text(actionTitle)
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 46)
                }
                .buttonStyle(.borderedProminent)
                .tint(accent)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .cosignBrandCard(isDark: dark, padding: 19, cornerRadius: 20)
    }

    private func campaignLabel(_ value: String) -> String {
        switch value {
        case "tiktok_shop": "TikTok Shop"
        case "ugc": "UGC"
        case "meta_ads": "Meta Ads"
        default: value
        }
    }

    private func safeExternalURL(_ value: String?) -> URL? {
        PublishedProfileDisplayRules.externalURL(value)
    }
}
