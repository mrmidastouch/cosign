import SwiftUI

private struct CreatorDiscoveryCategory: Identifiable {
    let id: String
    let kind: CosignCampaignType?
    let title: String
}

// REF-038/BR-006 discovery list. It stays behind a default-off preview until
// migration thirty-six and real Brand/Creator accounts are verified on host.
struct BrandCreatorDiscoveryView: View {
    let workspaceID: UUID
    let brandName: String
    let onOpenDesk: (() -> Void)?
    let onOpenCampaigns: (() -> Void)?
    let onOpenContracts: (() -> Void)?
    let onOpenInbox: (() -> Void)?

    init(
        workspaceID: UUID,
        brandName: String,
        onOpenDesk: (() -> Void)? = nil,
        onOpenCampaigns: (() -> Void)? = nil,
        onOpenContracts: (() -> Void)? = nil,
        onOpenInbox: (() -> Void)? = nil
    ) {
        self.workspaceID = workspaceID
        self.brandName = brandName
        self.onOpenDesk = onOpenDesk
        self.onOpenCampaigns = onOpenCampaigns
        self.onOpenContracts = onOpenContracts
        self.onOpenInbox = onOpenInbox
    }

    @Environment(\.colorScheme) private var colorScheme
    @State private var searchText = ""
    @State private var search = ""
    @State private var selectedKind: CosignCampaignType?
    @State private var creators: [BrandDiscoverableCreator] = []
    @State private var portraits: [UUID: URL] = [:]
    @State private var cursor: BrandCreatorDiscoveryCursor?
    @State private var loading = true
    @State private var failed = false
    @State private var loadingMore = false
    @State private var moreFailed = false
    @State private var generation = 0
    @State private var outreachCreator: BrandDiscoverableCreator?

    private let categories: [CreatorDiscoveryCategory] = [
        .init(id: "all", kind: nil, title: "All"),
        .init(id: "shop", kind: .tiktokShop, title: "TikTok Shop"),
        .init(id: "ugc", kind: .ugc, title: "UGC"),
        .init(id: "meta", kind: .metaAds, title: "Meta Ads")
    ]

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
                        Text("Creators")
                            .font(.system(size: 30, weight: .bold))
                            .tracking(-0.9).foregroundStyle(ink)
                            .accessibilityAddTraits(.isHeader)
                            .padding(.top, 26)
                        Text("Explore published Creator profiles.")
                            .font(.subheadline).foregroundStyle(muted)
                            .padding(.top, 7)
                        searchControl.padding(.top, 24)
                        filters.padding(.top, 17)
                        content.padding(.top, 18)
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
        .task(id: workspaceID) { await refresh() }
        .sheet(item: $outreachCreator) { creator in
            BrandOutreachComposerView(workspaceID: workspaceID, creator: creator)
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
        }
    }

    private var header: some View {
        HStack {
            Image("CosignWordmark")
                .renderingMode(dark ? .template : .original)
                .resizable().scaledToFit().frame(width: 126)
                .foregroundStyle(ink).accessibilityLabel("Cosign")
            Spacer()
            Text(brandName).font(.caption.weight(.semibold))
                .foregroundStyle(muted).lineLimit(1)
        }
        .frame(height: 44)
    }

    private var searchControl: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Search Creators")
                .font(.footnote.weight(.semibold)).foregroundStyle(ink)
            HStack(spacing: 9) {
                TextField("Name, handle, or niche", text: $searchText)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.search)
                    .onSubmit { applySearch() }
                    .padding(.horizontal, 14)
                    .frame(minHeight: 48)
                    .background(surface, in: RoundedRectangle(cornerRadius: 14))
                Button("Search") { applySearch() }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 17)
                    .frame(minHeight: 48)
                    .background(CosignTheme.purple, in: RoundedRectangle(cornerRadius: 14))
            }
        }
    }

    private var filters: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                ForEach(categories) { category in
                    Button(category.title) {
                        selectedKind = category.kind
                        Task { await refresh() }
                    }
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(selectedKind == category.kind ? CosignTheme.purple : muted)
                    .padding(.horizontal, 15)
                    .frame(minHeight: 44)
                    .background(selectedKind == category.kind
                                ? CosignTheme.lavenderWash : surface, in: Capsule())
                    .accessibilityAddTraits(selectedKind == category.kind ? .isSelected : [])
                }
            }
        }
        .scrollIndicators(.hidden)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Filter Creators by campaign type")
    }

    @ViewBuilder private var content: some View {
        if loading {
            statePanel("Loading Creators…")
        } else if failed {
            VStack(alignment: .leading, spacing: 12) {
                statePanel("Creators couldn't load.")
                Button("Try again") { Task { await refresh() } }
                    .buttonStyle(.borderedProminent).tint(CosignTheme.purple)
                    .frame(minHeight: 44)
            }
        } else if creators.isEmpty {
            statePanel("No published Creators match these filters.")
        } else {
            LazyVStack(spacing: 9) {
                ForEach(creators) { creator in creatorRow(creator) }
                if cursor != nil {
                    Button(loadingMore ? "Loading more…" :
                           moreFailed ? "Retry loading more" : "Load more") {
                        Task { await loadMore() }
                    }
                    .disabled(loadingMore)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(CosignTheme.purple)
                    .frame(maxWidth: .infinity, minHeight: 48)
                    .background(surface, in: Capsule())
                    .padding(.top, 12)
                }
            }
        }
    }

    private func creatorRow(_ creator: BrandDiscoverableCreator) -> some View {
        VStack(spacing: 0) {
            NavigationLink {
                PublishedProfileView(handle: creator.creator_handle)
            } label: {
                HStack(spacing: 12) {
                    portrait(creator)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(creator.creator_display_name)
                            .font(.subheadline.weight(.bold)).foregroundStyle(ink)
                            .lineLimit(1)
                        Text("@\(creator.creator_handle)")
                            .font(.caption).foregroundStyle(muted).lineLimit(1)
                        Text(creator.creator_niches.prefix(3).joined(separator: " · "))
                            .font(.caption2).foregroundStyle(muted).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                    Text("View")
                        .font(.footnote.weight(.bold))
                        .foregroundStyle(CosignTheme.purple)
                }
                .padding(13)
                .frame(minHeight: 86)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("View \(creator.creator_display_name)'s profile")
            if outreachEnabled {
                Button {
                    outreachCreator = creator
                } label: {
                    Text("Reach out")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(CosignTheme.purple)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background(CosignTheme.lavenderWash,
                                    in: RoundedRectangle(cornerRadius: 12))
                }
                .buttonStyle(.plain)
                .padding(.horizontal, 12).padding(.bottom, 10)
            }
        }
        .background(surface, in: RoundedRectangle(cornerRadius: 17))
        .overlay(RoundedRectangle(cornerRadius: 17).strokeBorder(
            CosignTheme.lavenderWash, lineWidth: 1))
    }

    private func portrait(_ creator: BrandDiscoverableCreator) -> some View {
        Group {
            if let url = portraits[creator.id] {
                AsyncImage(url: url) { phase in
                    if let image = phase.image {
                        image.resizable().scaledToFill()
                    } else {
                        portraitInitial(creator)
                    }
                }
            } else {
                portraitInitial(creator)
            }
        }
        .frame(width: 52, height: 52)
        .clipShape(Circle())
        .accessibilityHidden(true)
    }

    private func portraitInitial(_ creator: BrandDiscoverableCreator) -> some View {
        Text(String(creator.creator_display_name.prefix(1)).uppercased())
            .font(.headline.weight(.bold))
            .foregroundStyle(CosignTheme.purple)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(CosignTheme.lavenderWash)
    }

    private func statePanel(_ message: String) -> some View {
        Text(message)
            .font(.subheadline).foregroundStyle(muted)
            .frame(maxWidth: .infinity, minHeight: 140, alignment: .center)
            .multilineTextAlignment(.center)
    }

    private var navigationBar: some View {
        HStack(spacing: 2) {
            if let onOpenDesk {
                Button(action: onOpenDesk) { navItem("Desk", icon: "house") }
                    .buttonStyle(.plain)
            } else { navItem("Desk", icon: "house", disabled: true) }
            if let onOpenCampaigns {
                Button(action: onOpenCampaigns) {
                    navItem("Campaigns", icon: "rectangle.stack")
                }.buttonStyle(.plain)
            } else if previewEnabled("COSIGN_ENABLE_BRAND_CAMPAIGNS_PREVIEW") {
                NavigationLink {
                    BrandCampaignsView(workspaceID: workspaceID, brandName: brandName)
                } label: { navItem("Campaigns", icon: "rectangle.stack") }
                    .buttonStyle(.plain)
            } else { navItem("Campaigns", icon: "rectangle.stack", disabled: true) }
            navItem("Creators", icon: "person.2", selected: true)
            if let onOpenContracts {
                Button(action: onOpenContracts) { navItem("Contracts", icon: "doc.text") }
                    .buttonStyle(.plain)
            } else if previewEnabled("COSIGN_ENABLE_BRAND_CONTRACTS_PREVIEW") &&
                        previewEnabled("COSIGN_ENABLE_BRAND_INBOX_PREVIEW") {
                NavigationLink {
                    BrandContractsView(workspaceID: workspaceID, brandName: brandName)
                } label: { navItem("Contracts", icon: "doc.text") }
                    .buttonStyle(.plain)
            } else {
                navItem("Contracts", icon: "doc.text", disabled: true)
            }
            if let onOpenInbox {
                Button(action: onOpenInbox) { navItem("Inbox", icon: "tray") }
                    .buttonStyle(.plain)
            } else if previewEnabled("COSIGN_ENABLE_BRAND_INBOX_PREVIEW") {
                NavigationLink {
                    BrandPrivateInboxView(workspaceID: workspaceID, brandName: brandName)
                } label: { navItem("Inbox", icon: "tray") }
                    .buttonStyle(.plain)
            } else { navItem("Inbox", icon: "tray", disabled: true) }
        }
        .padding(6)
        .background(surface, in: RoundedRectangle(cornerRadius: 21))
        .overlay(RoundedRectangle(cornerRadius: 21).strokeBorder(
            CosignTheme.lavenderWash, lineWidth: 1))
        .padding(.horizontal, 10)
        .padding(.bottom, 8)
    }

    private func navItem(_ title: String, icon: String,
                         selected: Bool = false, disabled: Bool = false) -> some View {
        VStack(spacing: 4) {
            Image(systemName: icon).font(.system(size: 19))
            Text(title).font(.system(size: 9, weight: .semibold))
                .lineLimit(1).minimumScaleFactor(0.8)
        }
        .foregroundStyle(selected ? CosignTheme.purple : muted.opacity(disabled ? 0.55 : 1))
        .frame(maxWidth: .infinity, minHeight: 52)
        .background(selected ? CosignTheme.lavenderWash : Color.clear,
                    in: RoundedRectangle(cornerRadius: 15))
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityHint(disabled ? "Not available yet" : "")
    }

    private func previewEnabled(_ key: String) -> Bool {
        let value = Bundle.main.object(forInfoDictionaryKey: key)
        return value as? String == "YES" || value as? Bool == true
    }

    private var outreachEnabled: Bool {
        previewEnabled("COSIGN_ENABLE_BRAND_OUTREACH_PREVIEW")
            && previewEnabled("COSIGN_ENABLE_BRAND_CREATORS_PREVIEW")
            && previewEnabled("COSIGN_ENABLE_BRAND_CAMPAIGNS_PREVIEW")
            && previewEnabled("COSIGN_ENABLE_BRAND_INBOX_PREVIEW")
    }

    private func applySearch() {
        let query = String(searchText.trimmingCharacters(in: .whitespacesAndNewlines).prefix(80))
        search = query
        Task { await refresh() }
    }

    @MainActor private func refresh() async {
        generation += 1
        let request = generation
        loading = true
        failed = false
        moreFailed = false
        creators = []
        portraits = [:]
        cursor = nil
        do {
            let page = try await BrandCreatorDiscoveryService.list(
                workspaceID: workspaceID, search: search,
                campaignType: selectedKind
            )
            guard !Task.isCancelled, request == generation else { return }
            creators = page.creators
            cursor = page.nextCursor
            loading = false
            await loadPortraits(page.creators, request: request)
        } catch {
            guard !Task.isCancelled, request == generation else { return }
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
            let page = try await BrandCreatorDiscoveryService.list(
                workspaceID: workspaceID, search: search,
                campaignType: selectedKind, before: cursor
            )
            guard !Task.isCancelled, request == generation else { return }
            let existing = Set(creators.map(\.id))
            let additional = page.creators.filter { !existing.contains($0.id) }
            creators.append(contentsOf: additional)
            self.cursor = page.nextCursor
            loadingMore = false
            await loadPortraits(additional, request: request)
        } catch {
            guard !Task.isCancelled, request == generation else { return }
            loadingMore = false
            moreFailed = true
        }
    }

    @MainActor private func loadPortraits(
        _ rows: [BrandDiscoverableCreator], request: Int
    ) async {
        for creator in rows {
            guard !Task.isCancelled, request == generation else { return }
            if let url = await BrandCreatorDiscoveryService.portraitURL(for: creator) {
                guard !Task.isCancelled, request == generation else { return }
                portraits[creator.id] = url
            }
        }
    }
}
