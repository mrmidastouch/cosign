import SwiftUI

// Reusable REF-004/068 Board surface. Release routing waits for the hosted
// Board migration, real campaign publication, and completed Creator entry.
struct CreatorBoardView: View {
    let onOpenDesk: (() -> Void)?
    let onOpenDeals: (() -> Void)?
    let onOpenTraining: (() -> Void)?

    init(onOpenDesk: (() -> Void)? = nil, onOpenDeals: (() -> Void)? = nil,
         onOpenTraining: (() -> Void)? = nil) {
        self.onOpenDesk = onOpenDesk
        self.onOpenDeals = onOpenDeals
        self.onOpenTraining = onOpenTraining
    }

    private struct CardItem: Identifiable {
        let card: PublicCampaignCard
        var brandAvatarURL: URL?
        var shopImageURL: URL?
        var id: UUID { card.campaign_id }
    }

    private struct CampaignSelection: Identifiable {
        let id: UUID
    }

    @Environment(\.colorScheme) private var colorScheme
    @State private var searchDraft = ""
    @State private var submittedSearch = ""
    @State private var searchError: String?
    @State private var selectedKind: CosignCampaignType?
    @State private var cards: [CardItem] = []
    @State private var cursor: PublicCampaignCursor?
    @State private var loading = true
    @State private var failed = false
    @State private var loadingMore = false
    @State private var moreFailed = false
    @State private var generation = 0
    @State private var selectedCampaign: CampaignSelection?

    private var dark: Bool { colorScheme == .dark }
    private var ink: Color { dark ? CosignTheme.darkInk : CosignTheme.ink }
    private var muted: Color { dark ? CosignTheme.darkMuted : CosignTheme.muted }
    private var surface: Color { dark ? CosignTheme.darkSurface : .white }

    var body: some View {
        NavigationStack {
            ZStack {
                (dark ? CosignTheme.darkCanvas : CosignTheme.canvas).ignoresSafeArea()
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        header
                        searchField.padding(.top, 22)
                        if let searchError {
                            Text(searchError)
                                .font(.footnote).foregroundStyle(.red)
                                .padding(.top, 6)
                        }
                        Text("Browse campaigns")
                            .font(.system(size: 27, weight: .bold))
                            .tracking(-0.8)
                            .foregroundStyle(ink)
                            .accessibilityAddTraits(.isHeader)
                            .padding(.top, 28)
                        filters.padding(.top, 16)
                        results.padding(.top, 14)
                    }
                    .frame(maxWidth: 620, alignment: .leading)
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, 18)
                    .padding(.top, 20)
                    .padding(.bottom, 30)
                }
                .scrollIndicators(.hidden)
            }
            .safeAreaInset(edge: .bottom, spacing: 0) { navigationBar }
            .toolbar(.hidden, for: .navigationBar)
        }
        .sheet(item: $selectedCampaign) { selection in
            PublicCampaignDetailView(campaignID: selection.id)
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
                .presentationCornerRadius(26)
        }
        .task { await refresh() }
    }

    private var header: some View {
        HStack {
            Image("CosignWordmark")
                .renderingMode(dark ? .template : .original)
                .resizable().scaledToFit().frame(width: 126)
                .foregroundStyle(ink)
                .accessibilityLabel("Cosign")
            Spacer()
            Text("Creator")
                .font(.caption.weight(.semibold))
                .foregroundStyle(muted)
        }
        .frame(height: 44)
    }

    private var searchField: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(muted)
                .accessibilityHidden(true)
            TextField("Search campaigns or brands", text: $searchDraft)
                .font(.subheadline)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.search)
                .onSubmit { Task { await submitSearch() } }
                .accessibilityLabel("Search campaigns or brands")
            if !searchDraft.isEmpty {
                Button {
                    searchDraft = ""
                    Task { await submitSearch() }
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(muted)
                }
                .accessibilityLabel("Clear search")
            }
        }
        .padding(.horizontal, 14)
        .frame(minHeight: 48)
        .background(surface, in: RoundedRectangle(cornerRadius: 13))
        .overlay(RoundedRectangle(cornerRadius: 13).strokeBorder(
            CosignTheme.lavenderWash, lineWidth: 1
        ))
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
        .accessibilityLabel("Campaign category")
    }

    private func filter(_ title: String, kind: CosignCampaignType?) -> some View {
        Button {
            guard selectedKind != kind else { return }
            selectedKind = kind
            Task { await refresh() }
        } label: {
            Text(title)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(selectedKind == kind ? .white : muted)
                .padding(.horizontal, 15)
                .frame(minHeight: 44)
                .background(selectedKind == kind ? ink : surface, in: Capsule())
                .overlay(Capsule().strokeBorder(
                    selectedKind == kind ? Color.clear : CosignTheme.lavenderWash,
                    lineWidth: 1
                ))
        }
        .accessibilityAddTraits(selectedKind == kind ? .isSelected : [])
    }

    @ViewBuilder private var results: some View {
        if loading {
            statePanel("Loading campaigns…")
        } else if failed {
            VStack(spacing: 14) {
                statePanel("Campaigns couldn't load.")
                Button("Try again") { Task { await refresh() } }
                    .buttonStyle(.borderedProminent)
                    .tint(CosignTheme.purple)
                    .frame(minHeight: 44)
            }
        } else if cards.isEmpty {
            statePanel(submittedSearch.isEmpty && selectedKind == nil
                ? "No published campaigns yet."
                : "No published campaigns match these filters.")
        } else {
            LazyVStack(spacing: 12) {
                ForEach(cards) { item in campaignCard(item) }
                if cursor != nil {
                    Button(loadingMore ? "Loading more…" : moreFailed ? "Retry loading more" : "Load more") {
                        Task { await loadMore() }
                    }
                    .disabled(loadingMore)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(CosignTheme.purple)
                    .frame(maxWidth: .infinity, minHeight: 48)
                    .background(surface, in: Capsule())
                }
            }
        }
    }

    private func statePanel(_ message: String) -> some View {
        Text(message)
            .font(.subheadline)
            .foregroundStyle(muted)
            .frame(maxWidth: .infinity, minHeight: 145)
            .background(surface, in: RoundedRectangle(cornerRadius: 18))
            .accessibilityAddTraits(.updatesFrequently)
    }

    private func campaignCard(_ item: CardItem) -> some View {
        let card = item.card
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                NavigationLink {
                    PublishedProfileView(handle: card.brand_handle)
                } label: {
                    HStack(spacing: 10) {
                        avatar(item)
                        Text(card.brand_display_name)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(ink)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 5)
                Text(label(for: card.campaign_type))
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(accent(for: card.campaign_type))
                    .padding(.horizontal, 9).padding(.vertical, 6)
                    .background(accent(for: card.campaign_type).opacity(0.12), in: Capsule())
            }
            if let imageURL = item.shopImageURL {
                AsyncImage(url: imageURL) { image in
                    image.resizable().scaledToFill()
                } placeholder: {
                    CosignTheme.lavenderWash
                }
                .frame(height: 185)
                .frame(maxWidth: .infinity)
                .clipped()
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .accessibilityLabel("Campaign product image")
                .padding(.top, 14)
            }
            Button {
                selectedCampaign = CampaignSelection(id: card.campaign_id)
            } label: {
                Text(card.title ?? "Campaign")
                    .font(.title3.weight(.bold)).foregroundStyle(ink)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .accessibilityLabel("Open \(card.title ?? "campaign") details")
            .padding(.top, 15)
            Text(paySummary(card))
                .font(.subheadline.weight(.semibold)).foregroundStyle(ink)
                .padding(.top, 6)
            if let summary = card.deliverables_summary, !summary.isEmpty {
                Text(summary)
                    .font(.footnote).foregroundStyle(muted)
                    .padding(.top, 8)
            }
            Divider().padding(.top, 15)
            HStack {
                Text(CampaignIntakePresentation.label(
                    card.application_intake, closesAt: card.applications_close_at
                ))
                Spacer()
                if let close = CampaignIntakePresentation.futureDeadline(card.applications_close_at) {
                    Text("Closes \(close.formatted(date: .abbreviated, time: .omitted))")
                }
            }
            .font(.caption).foregroundStyle(muted)
            .padding(.top, 11)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(17)
        .background(surface, in: RoundedRectangle(cornerRadius: 18))
        .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(
            dark ? Color.white.opacity(0.1) : CosignTheme.lavenderWash,
            lineWidth: 1
        ))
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

    private var navigationBar: some View {
        HStack(spacing: 0) {
            if let onOpenDesk {
                Button(action: onOpenDesk) { navItem("Desk", icon: "house") }
                    .buttonStyle(.plain)
            } else { navItem("Desk", icon: "house", disabled: true) }
            navItem("Board", icon: "rectangle.stack", selected: true)
            navItem("Community", icon: "person.2", disabled: true)
            if let onOpenDeals {
                Button(action: onOpenDeals) { navItem("Deals", icon: "briefcase") }
                    .buttonStyle(.plain)
            } else { navItem("Deals", icon: "briefcase", disabled: true) }
            if let onOpenTraining {
                Button(action: onOpenTraining) { navItem("Training", icon: "book.closed") }
                    .buttonStyle(.plain)
            } else { navItem("Training", icon: "book.closed", disabled: true) }
            navItem("Office", icon: "person.crop.circle", disabled: true)
        }
        .padding(6)
        .background(surface, in: RoundedRectangle(cornerRadius: 21))
        .overlay(RoundedRectangle(cornerRadius: 21).strokeBorder(
            dark ? Color.white.opacity(0.1) : CosignTheme.lavenderWash,
            lineWidth: 1
        ))
        .padding(.horizontal, 10)
        .padding(.bottom, 5)
    }

    private func navItem(_ title: String, icon: String, selected: Bool = false,
                         disabled: Bool = false) -> some View {
        VStack(spacing: 4) {
            Image(systemName: icon).font(.system(size: 20, weight: .regular))
            Text(title).font(.system(size: 10, weight: .semibold)).lineLimit(1)
        }
        .foregroundStyle(selected ? CosignTheme.purple : muted.opacity(disabled ? 0.55 : 1))
        .frame(maxWidth: .infinity, minHeight: 56)
        .background(selected ? CosignTheme.lavenderWash : Color.clear,
                    in: RoundedRectangle(cornerRadius: 15))
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityHint(disabled ? "Not available yet" : "")
    }

    @MainActor private func submitSearch() async {
        let value = searchDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard value.count <= 80 else {
            searchError = "Search must be 80 characters or fewer."
            return
        }
        searchError = nil
        submittedSearch = value
        await refresh()
    }

    @MainActor private func refresh() async {
        generation += 1
        let request = generation
        loading = true
        failed = false
        loadingMore = false
        moreFailed = false
        cards = []
        cursor = nil
        do {
            let page = try await PublicCampaignCardsService.list(
                kind: selectedKind, search: submittedSearch
            )
            guard request == generation else { return }
            cards = page.cards.map { CardItem(card: $0) }
            cursor = page.nextCursor
            loading = false
            await loadMedia(for: page.cards, generation: request)
        } catch {
            guard request == generation else { return }
            loading = false
            failed = true
        }
    }

    @MainActor private func loadMore() async {
        guard let cursor, !loadingMore else { return }
        let request = generation
        loadingMore = true
        moreFailed = false
        do {
            let page = try await PublicCampaignCardsService.list(
                kind: selectedKind, search: submittedSearch, before: cursor
            )
            guard request == generation else { return }
            cards += page.cards.map { CardItem(card: $0) }
            self.cursor = page.nextCursor
            loadingMore = false
            await loadMedia(for: page.cards, generation: request)
        } catch {
            guard request == generation else { return }
            loadingMore = false
            moreFailed = true
        }
    }

    @MainActor private func loadMedia(for newCards: [PublicCampaignCard], generation request: Int) async {
        for card in newCards {
            let media = await PublicCampaignCardsService.media(for: card)
            guard request == generation else { return }
            guard let index = cards.firstIndex(where: { $0.id == card.campaign_id }) else { continue }
            cards[index].brandAvatarURL = media.brandAvatarURL
            cards[index].shopImageURL = media.shopImageURL
        }
    }

    private func label(for kind: CosignCampaignType) -> String {
        switch kind {
        case .tiktokShop: "TikTok Shop"
        case .ugc: "UGC"
        case .metaAds: "Meta Ads"
        }
    }

    private func accent(for kind: CosignCampaignType) -> Color {
        switch kind {
        case .tiktokShop: CosignTheme.purple
        case .ugc: Color(red: 0.61, green: 0.28, blue: 0.49)
        case .metaAds: Color(red: 0.21, green: 0.42, blue: 0.53)
        }
    }

    private func paySummary(_ card: PublicCampaignCard) -> String {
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
        return parts.isEmpty ? "Compensation details in the brief" : parts.joined(separator: " · ")
    }
}
