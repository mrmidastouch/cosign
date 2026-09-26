import SwiftUI

// Reusable public surface for Board, Brand discovery, and campaign-detail
// navigation. It reads only server-published data through PublishedProfileService.
struct PublishedProfileView: View {
    let handle: String

    private struct CampaignSelection: Identifiable {
        let id: UUID
    }

    @Environment(\.colorScheme) private var colorScheme
    @State private var profile: PublishedProfile?
    @State private var avatarURL: URL?
    @State private var loading = true
    @State private var failed = false
    @State private var brandCampaigns: [PublicCampaignCard] = []
    @State private var brandCampaignShopImages: [UUID: URL] = [:]
    @State private var brandCampaignCursor: PublicCampaignCursor?
    @State private var brandCampaignsLoading = false
    @State private var brandCampaignsFailed = false
    @State private var brandCampaignsLoadingMore = false
    @State private var brandCampaignsMoreFailed = false
    @State private var brandCampaignsRequestID = UUID()
    @State private var selectedCampaign: CampaignSelection?

    private var dark: Bool { colorScheme == .dark }
    private var ink: Color { dark ? CosignTheme.darkInk : CosignTheme.ink }
    private var muted: Color { dark ? CosignTheme.darkMuted : CosignTheme.muted }
    private var surface: Color { dark ? CosignTheme.darkSurface : .white }

    var body: some View {
        ZStack {
            (dark ? CosignTheme.darkCanvas : CosignTheme.canvas).ignoresSafeArea()
            ScrollViewReader { campaignProxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        Image("CosignWordmark")
                            .renderingMode(dark ? .template : .original)
                            .resizable().scaledToFit().frame(width: 132)
                            .foregroundStyle(ink).accessibilityLabel("Cosign")
                            .padding(.bottom, 14)

                        if loading {
                            ProgressView("Loading profile…")
                                .frame(maxWidth: .infinity, minHeight: 220)
                        } else if failed {
                            statePanel(
                                title: "Profile couldn't load",
                                message: "Check your connection and try again."
                            )
                            Button("Retry") { Task { await refresh() } }
                                .font(.headline).foregroundStyle(.white)
                                .frame(maxWidth: .infinity, minHeight: 52)
                                .background(CosignTheme.purple, in: Capsule())
                        } else if let profile {
                            profileContent(profile, campaignProxy: campaignProxy)
                        } else {
                            statePanel(
                                title: "Profile unavailable",
                                message: "This profile isn't published or the link may have changed."
                            )
                        }
                    }
                    .frame(maxWidth: 620, alignment: .leading)
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, 20).padding(.top, 34).padding(.bottom, 70)
                }
                .scrollIndicators(.hidden)
            }
        }
        .task(id: handle) { await refresh() }
        .sheet(item: $selectedCampaign) { selection in
            PublicCampaignDetailView(campaignID: selection.id)
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
                .presentationCornerRadius(26)
        }
    }

    @MainActor
    private func refresh() async {
        loading = true
        failed = false
        profile = nil
        avatarURL = nil
        brandCampaignsRequestID = UUID()
        brandCampaigns = []
        brandCampaignShopImages = [:]
        brandCampaignCursor = nil
        brandCampaignsLoading = false
        brandCampaignsFailed = false
        brandCampaignsLoadingMore = false
        brandCampaignsMoreFailed = false
        do {
            let loaded = try await PublishedProfileService.load(handle: handle)
            guard !Task.isCancelled else { return }
            profile = loaded
            if let loaded {
                let signedURL = await PublishedProfileService.avatarURL(for: loaded)
                guard !Task.isCancelled else { return }
                avatarURL = signedURL
                loading = false
                if case .brand = loaded.details,
                   PublicBrandCampaignCardsAvailability.previewReady {
                    await loadBrandCampaigns(
                        handle: loaded.identity.handle,
                        before: nil,
                        replacing: true,
                        requestID: brandCampaignsRequestID
                    )
                }
            }
        } catch {
            guard !Task.isCancelled else { return }
            failed = true
        }
        loading = false
    }

    private func profileContent(
        _ profile: PublishedProfile,
        campaignProxy: ScrollViewProxy
    ) -> some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 12) {
                avatar(profile.identity.display_name)
                Text(profile.identity.kind == .creator ? "Creator profile" : "Brand profile")
                    .font(.caption.weight(.bold)).textCase(.uppercase)
                    .tracking(1.4).foregroundStyle(CosignTheme.purple)
                Text(profile.identity.display_name)
                    .font(.largeTitle.weight(.bold)).tracking(-1)
                    .foregroundStyle(ink).accessibilityAddTraits(.isHeader)
                Text("@\(profile.identity.handle)")
                    .font(.subheadline.weight(.semibold)).foregroundStyle(CosignTheme.purple)
                if let bio = profile.identity.bio, !bio.isEmpty {
                    Text(bio).font(.body).foregroundStyle(muted)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(24)
            .background(surface, in: RoundedRectangle(cornerRadius: 24))

            switch profile.details {
            case .creator(let details):
                creatorSections(details)
                if !profile.featuredAccounts.isEmpty {
                    featuredAccounts(profile.featuredAccounts)
                }
            case .brand(let details):
                if PublicBrandCampaignCardsAvailability.previewReady,
                   !brandCampaigns.isEmpty {
                    Button("View campaigns") {
                        withAnimation {
                            campaignProxy.scrollTo("public-brand-campaigns", anchor: .top)
                        }
                    }
                    .font(.headline)
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity, minHeight: 48)
                    .background(CosignTheme.purple, in: Capsule())
                }
                brandSections(details)
                publicBrandCampaignsSection()
                panel("Feedback & trust") {
                    Text("Verified Brand feedback is not available in Cosign yet, so no rating is shown.")
                        .foregroundStyle(muted)
                }
            }
        }
    }

    private func publicBrandCampaignsSection() -> some View {
        panel("Public campaigns") {
            if !PublicBrandCampaignCardsAvailability.previewReady {
                Text("Public campaign listings aren't available in this preview yet.")
                    .foregroundStyle(muted)
            } else if brandCampaignsLoading {
                ProgressView("Loading public campaigns…")
                    .frame(maxWidth: .infinity, minHeight: 80)
            } else if brandCampaignsFailed {
                Text("Public campaigns couldn't load. Check your connection and try again.")
                    .foregroundStyle(muted)
                Button("Retry public campaigns") {
                    Task {
                        await loadBrandCampaigns(
                            handle: handle,
                            before: nil,
                            replacing: true,
                            requestID: brandCampaignsRequestID
                        )
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 44)
                .buttonStyle(.borderedProminent)
                .tint(CosignTheme.purple)
            } else if brandCampaigns.isEmpty {
                Text("This Brand has no published public campaigns yet.")
                    .foregroundStyle(muted)
            } else {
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
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .buttonStyle(.bordered)
                    .tint(CosignTheme.purple)
                }
            }
        }
        .id("public-brand-campaigns")
    }

    private func publicCampaignCard(_ card: PublicCampaignCard) -> some View {
        let displayedTitle: String
        if let title = card.title?.trimmingCharacters(in: .whitespacesAndNewlines),
           !title.isEmpty {
            displayedTitle = title
        } else {
            displayedTitle = "Campaign"
        }
        return VStack(alignment: .leading, spacing: 11) {
            HStack {
                Text(campaignLabel(card.campaign_type.rawValue))
                    .font(.caption.weight(.bold))
                    .foregroundStyle(campaignAccent(card.campaign_type))
                Spacer()
                Text(CampaignIntakePresentation.label(
                    card.application_intake, closesAt: card.applications_close_at
                ))
                .font(.caption)
                .foregroundStyle(muted)
            }
            if let imageURL = brandCampaignShopImages[card.campaign_id] {
                AsyncImage(url: imageURL) { image in
                    image.resizable().scaledToFill()
                } placeholder: {
                    CosignTheme.lavenderWash
                }
                .frame(height: 150).frame(maxWidth: .infinity).clipped()
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .accessibilityLabel("Campaign product image")
            }
            Button {
                selectedCampaign = CampaignSelection(id: card.campaign_id)
            } label: {
                Text(displayedTitle)
                    .font(.headline)
                    .foregroundStyle(ink)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .frame(minHeight: 44)
            .accessibilityLabel("View campaign: \(displayedTitle)")
            Text(campaignPaySummary(card))
                .font(.subheadline.weight(.semibold)).foregroundStyle(ink)
            if let summary = card.deliverables_summary, !summary.isEmpty {
                Text(summary).font(.footnote).foregroundStyle(muted)
            }
            if let close = CampaignIntakePresentation.futureDeadline(card.applications_close_at) {
                Text("Applications close \(close.formatted(date: .abbreviated, time: .omitted))")
                    .font(.caption).foregroundStyle(muted)
            }
            Button("View campaign") {
                selectedCampaign = CampaignSelection(id: card.campaign_id)
            }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(CosignTheme.purple)
            .frame(maxWidth: .infinity, minHeight: 44)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(dark ? CosignTheme.darkCanvas : CosignTheme.canvas,
                    in: RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(
            dark ? Color.white.opacity(0.1) : CosignTheme.lavenderWash,
            lineWidth: 1
        ))
    }

    @MainActor
    private func loadBrandCampaigns(
        handle: String,
        before: PublicCampaignCursor?,
        replacing: Bool,
        requestID: UUID
    ) async {
        if replacing {
            brandCampaignsLoading = true
            brandCampaignsFailed = false
        } else {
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

    private func avatar(_ name: String) -> some View {
        ZStack {
            Circle().fill(CosignTheme.lavenderWash)
            if let avatarURL {
                AsyncImage(url: avatarURL) { image in
                    image.resizable().scaledToFill()
                } placeholder: {
                    initial(name)
                }
                .frame(width: 98, height: 98).clipShape(Circle())
            } else {
                initial(name)
            }
        }
        .frame(width: 98, height: 98)
        .accessibilityHidden(true)
    }

    private func initial(_ name: String) -> some View {
        Text(String(name.prefix(1)).uppercased())
            .font(.largeTitle.weight(.bold)).foregroundStyle(CosignTheme.purple)
    }

    private func creatorSections(_ details: PublishedCreatorDetails) -> some View {
        VStack(spacing: 18) {
            panel("Selected work") {
                let links = details.work_example_urls.compactMap { value -> URL? in
                    safeExternalURL(value)
                }
                if links.isEmpty {
                    Text("No public work links yet.").foregroundStyle(muted)
                } else {
                    ForEach(Array(links.enumerated()), id: \.offset) { index, url in
                        Link(destination: url) {
                            HStack {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text("Work example \(index + 1)").fontWeight(.semibold)
                                    Text(url.host ?? url.absoluteString)
                                        .font(.footnote).foregroundStyle(muted)
                                }
                                Spacer()
                                Image(systemName: "arrow.up.right")
                            }
                            .frame(maxWidth: .infinity, minHeight: 58)
                        }
                        .foregroundStyle(ink)
                        .accessibilityLabel("Work example \(index + 1), opens in browser")
                    }
                }
            }
            panel("Creative Signature") { chips(details.creative_signature) }
            panel("Niches & campaigns") {
                chips(details.niches)
                Text("Interested in")
                    .font(.subheadline.weight(.semibold)).foregroundStyle(ink)
                    .padding(.top, 12)
                chips(details.campaign_types.map(campaignLabel))
            }
        }
    }

    private func brandSections(_ details: PublishedBrandDetails) -> some View {
        VStack(spacing: 18) {
            panel("About the brand") {
                if let about = details.about, !about.isEmpty {
                    Text(about).foregroundStyle(muted)
                }
                fact("Industry", details.industry)
                fact("Years in business", String(details.years_in_business))
                if let website = safeExternalURL(details.website) {
                    Link("Visit website", destination: website)
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(CosignTheme.purple)
                        .frame(minHeight: 44)
                        .accessibilityLabel("Visit website, opens in browser")
                }
            }
            panel("Campaign interests") {
                chips(details.campaign_types.map(campaignLabel))
                if let goal = details.partnership_goal, !goal.isEmpty {
                    Text(goal).foregroundStyle(muted).padding(.top, 12)
                }
            }
        }
    }

    private func featuredAccounts(_ accounts: [PublishedFeaturedSocialAccount]) -> some View {
        panel("Featured social accounts") {
            ForEach(Array(accounts.enumerated()), id: \.offset) { _, account in
                HStack(spacing: 12) {
                    Image(systemName: "checkmark.seal.fill")
                        .foregroundStyle(CosignTheme.purple)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(account.platformName).font(.subheadline.weight(.semibold)).foregroundStyle(ink)
                        Text(account.display_handle ?? "Verified account")
                            .font(.footnote).foregroundStyle(muted).textSelection(.enabled)
                    }
                    Spacer()
                }
                .frame(minHeight: 48)
            }
        }
    }

    private func fact(_ title: String, _ value: String) -> some View {
        HStack(alignment: .top) {
            Text(title).foregroundStyle(muted)
            Spacer()
            Text(value).fontWeight(.semibold).foregroundStyle(ink)
        }
        .font(.subheadline)
    }

    private func panel<Content: View>(
        _ title: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(title).font(.title2.weight(.bold)).foregroundStyle(ink)
                .accessibilityAddTraits(.isHeader)
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(24)
        .background(surface, in: RoundedRectangle(cornerRadius: 22))
    }

    private func chips(_ values: [String]) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 105), spacing: 8)], spacing: 8) {
            ForEach(values, id: \.self) { value in
                Text(value)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(dark ? CosignTheme.darkInk : CosignTheme.purple)
                    .frame(maxWidth: .infinity, minHeight: 38)
                    .padding(.horizontal, 8)
                    .background(dark ? Color(red: 52/255, green: 42/255, blue: 77/255)
                                : CosignTheme.lavenderWash, in: Capsule())
            }
        }
    }

    private func statePanel(title: String, message: String) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(.title2.weight(.bold)).foregroundStyle(ink)
                .accessibilityAddTraits(.isHeader)
            Text(message).foregroundStyle(muted)
        }
        .frame(maxWidth: .infinity, minHeight: 150, alignment: .leading)
        .padding(24)
        .background(surface, in: RoundedRectangle(cornerRadius: 22))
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
        guard let value, let url = URL(string: value),
              ["http", "https"].contains(url.scheme?.lowercased() ?? ""),
              url.host != nil else { return nil }
        return url
    }
}
