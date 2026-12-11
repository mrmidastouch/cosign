import SwiftUI

private struct CreatorDiscoveryCategory: Identifiable {
    let id: String
    let kind: CosignCampaignType?
    let title: String
}

private struct CreatorDiscoveryCriteria: Equatable {
    let search: String
    let campaignType: CosignCampaignType?
    let fitRanking: BrandCreatorDiscoveryFitRanking?
}

private struct CreatorCampaignFitScore {
    private static let experienceStopWords: Set<String> = [
        "a", "about", "and", "are", "as", "at", "be", "been", "being", "by", "can", "content",
        "creator", "creating", "for", "from", "have", "has", "in", "into", "is", "it", "my", "of",
        "on", "or", "our", "social", "the", "their", "to", "with", "work", "year", "years"
    ]

    var total: Int? {
        guard missingInputs.isEmpty else { return nil }
        return typePoints + nichePoints + experiencePoints
    }
    let campaignTypeMatches: Bool
    let campaignTypeAvailable: Bool
    let campaignTextCriteriaAvailable: Bool
    let matchedNiches: [String]
    let nicheCount: Int
    let nichePoints: Int
    let matchedExperienceTerms: [String]
    let experienceTermCount: Int
    let experiencePoints: Int

    var typePoints: Int { campaignTypeMatches ? 50 : 0 }
    var missingInputs: [String] {
        var missing: [String] = []
        if !campaignTypeAvailable { missing.append("campaign types") }
        if !campaignTextCriteriaAvailable { missing.append("written brief criteria") }
        if nicheCount == 0 { missing.append("creator niches") }
        if experienceTermCount == 0 { missing.append("creator experience details") }
        return missing
    }

    var accessibleBreakdown: String {
        let type = campaignTypeAvailable
            ? (campaignTypeMatches ? "campaign type matches, 50 of 50 points" : "campaign type does not match, 0 of 50 points")
            : "campaign type is unavailable because no types are saved"
        let niche: String
        if nicheCount == 0 {
            niche = "niche fit is unavailable because no niches are saved"
        } else if !campaignTextCriteriaAvailable {
            niche = "niche fit is unavailable because the brief has no written criteria"
        } else {
            niche = "\(matchedNiches.count) of \(nicheCount) saved niches match the campaign details, \(nichePoints) of 35 points"
        }
        let experience: String
        if experienceTermCount == 0 {
            experience = "experience fit is unavailable because no matchable experience terms are saved"
        } else if !campaignTextCriteriaAvailable {
            experience = "experience fit is unavailable because the brief has no written criteria"
        } else {
            experience = "\(matchedExperienceTerms.count) of \(experienceTermCount) experience terms match the campaign details, \(experiencePoints) of 15 points"
        }
        let summary = total.map { "Estimated profile-to-brief fit: \($0) of 100 points." }
            ?? "Fit estimate unavailable. Missing \(missingInputs.joined(separator: ", "))."
        return "\(summary) Verified performance is not included. \(type). \(niche). \(experience)."
    }

    static func calculate(
        campaign: CampaignSnapshot,
        creator: BrandDiscoverableCreator
    ) -> CreatorCampaignFitScore {
        let text = criteriaText(in: campaign)
        let normalizedCriteria = normalizedWords(text)
        let paddedCriteria = " \(normalizedCriteria) "
        let criteriaTerms = Set(normalizedCriteria.split(separator: " ").map(String.init))
        let niches = uniqueValues(creator.creator_niches)
        let matchedNiches = niches.filter { niche in
            let phrase = normalizedWords(niche)
            return !phrase.isEmpty && paddedCriteria.contains(" \(phrase) ")
        }
        let experienceTerms = Set(normalizedWords(creator.creator_experience)
            .split(separator: " ")
            .map(String.init)
            .filter { $0.count >= 4 && !experienceStopWords.contains($0) })
        let matchedExperienceTerms = experienceTerms.intersection(criteriaTerms).sorted()
        let typeAvailable = !creator.creator_campaign_types.isEmpty
        let typeMatches = creator.creator_campaign_types.contains(campaign.campaign.kind)
        let nichePoints = niches.isEmpty
            ? 0
            : Int((35 * Double(matchedNiches.count) / Double(niches.count)).rounded())
        let experiencePoints = experienceTerms.isEmpty
            ? 0
            : Int((15 * Double(matchedExperienceTerms.count) / Double(experienceTerms.count)).rounded())

        return CreatorCampaignFitScore(
            campaignTypeMatches: typeMatches,
            campaignTypeAvailable: typeAvailable,
            campaignTextCriteriaAvailable: !normalizedCriteria.isEmpty,
            matchedNiches: matchedNiches,
            nicheCount: niches.count,
            nichePoints: nichePoints,
            matchedExperienceTerms: matchedExperienceTerms,
            experienceTermCount: experienceTerms.count,
            experiencePoints: experiencePoints
        )
    }

    static func hasTextCriteria(in campaign: CampaignSnapshot) -> Bool {
        !normalizedWords(criteriaText(in: campaign)).isEmpty
    }

    static func criteriaText(in campaign: CampaignSnapshot) -> String {
        [campaign.version.brief, campaign.version.requirements,
         campaign.version.deliverables_summary, campaign.version.account_requirements]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }

    private static func normalizedWords(_ value: String) -> String {
        value.lowercased(with: Locale(identifier: "en_US_POSIX"))
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }

    private static func uniqueValues(_ values: [String]) -> [String] {
        var seen = Set<String>()
        return values.filter { value in
            let key = normalizedWords(value)
            return !key.isEmpty && seen.insert(key).inserted
        }
    }
}

private struct CreatorFitDetails: Identifiable {
    let id = UUID()
    let creatorName: String
    let campaignTitle: String
    let score: CreatorCampaignFitScore
}

// REF-038/BR-006 published Creator discovery.
struct BrandCreatorDiscoveryView: View {
    let workspaceID: UUID
    let brandName: String
    let usesWorkspaceDock: Bool
    let onOpenDesk: (() -> Void)?
    let onOpenCampaigns: (() -> Void)?
    let onOpenContracts: (() -> Void)?
    let onOpenInbox: (() -> Void)?

    init(
        workspaceID: UUID,
        brandName: String,
        usesWorkspaceDock: Bool = false,
        onOpenDesk: (() -> Void)? = nil,
        onOpenCampaigns: (() -> Void)? = nil,
        onOpenContracts: (() -> Void)? = nil,
        onOpenInbox: (() -> Void)? = nil
    ) {
        self.workspaceID = workspaceID
        self.brandName = brandName
        self.usesWorkspaceDock = usesWorkspaceDock
        self.onOpenDesk = onOpenDesk
        self.onOpenCampaigns = onOpenCampaigns
        self.onOpenContracts = onOpenContracts
        self.onOpenInbox = onOpenInbox
    }

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.cosignWorkspaceHeaderIsPresented) private var workspaceHeaderIsPresented
    @State private var searchText = ""
    @State private var search = ""
    @State private var selectedKind: CosignCampaignType?
    @State private var creators: [BrandDiscoverableCreator] = []
    @State private var portraits: [UUID: URL] = [:]
    @State private var cursor: BrandCreatorDiscoveryCursor?
    @State private var loading = true
    @State private var failed = false
    @State private var accessUnavailable = false
    @State private var refreshFailed = false
    @State private var loadingMore = false
    @State private var moreFailed = false
    @State private var generation = 0
    @State private var displayedOwnerID: UUID?
    @State private var displayedWorkspaceID: UUID?
    @State private var displayedCriteria: CreatorDiscoveryCriteria?
    @State private var outreachCreator: BrandDiscoverableCreator?
    @State private var fitCampaigns: [BrandCampaignSummary] = []
    @State private var fitCampaignsWorkspaceID: UUID?
    @State private var fitCampaignsOwnerID: UUID?
    @State private var fitGeneration = 0
    @State private var selectedFitCampaignID: UUID?
    @State private var fitCampaignSnapshot: CampaignSnapshot?
    @State private var fitCampaignsLoading = false
    @State private var fitCampaignsFailed = false
    @State private var fitCampaignAccessUnavailable = false
    @State private var fitSnapshotLoading = false
    @State private var fitSnapshotFailed = false
    @State private var fitDetails: CreatorFitDetails?
    @State private var showFitMethod = false
    @State private var openCampaignsWhenOutreachCloses = false
    @State private var showCampaignsAfterOutreach = false

    private let categories: [CreatorDiscoveryCategory] = [
        .init(id: "all", kind: nil, title: "All"),
        .init(id: "shop", kind: .tiktokShop, title: "TikTok Shop"),
        .init(id: "ugc", kind: .ugc, title: "UGC"),
        .init(id: "meta", kind: .metaAds, title: "Meta Ads")
    ]

    private var dark: Bool { colorScheme == .dark }
    private var ink: Color { dark ? CosignTheme.darkInk : CosignTheme.ink }
    private var muted: Color { dark ? CosignTheme.darkMuted : CosignTheme.muted }
    private var surface: Color { dark ? CosignTheme.darkSurface : CosignTheme.softSurface }
    private var border: Color { dark ? CosignTheme.darkSoftBorder : CosignTheme.softBorder }
    private var stacksCreatorRows: Bool {
        dynamicTypeSize.isAccessibilitySize || horizontalSizeClass == .compact
    }
    private var fitCampaignsAreCurrent: Bool { fitCampaignsWorkspaceID == workspaceID }
    private var activeFitCampaign: BrandCampaignSummary? {
        guard fitCampaignsAreCurrent, let selectedFitCampaignID else { return nil }
        return fitCampaign(for: selectedFitCampaignID)
    }
    private var activeFitSnapshot: CampaignSnapshot? {
        fitCampaignsAreCurrent ? fitCampaignSnapshot : nil
    }
    private var fitRankingEnabled: Bool {
        CosignBackend.brandCreatorRankingEnabled
    }
    private var fitCampaignsEnabled: Bool { CosignBackend.marketplaceEnabled(.brandCampaigns) }
    private var activeFitRanking: BrandCreatorDiscoveryFitRanking? {
        guard fitRankingEnabled,
              let activeFitSnapshot,
              CreatorCampaignFitScore.hasTextCriteria(in: activeFitSnapshot) else { return nil }
        return BrandCreatorDiscoveryFitRanking(campaign: activeFitSnapshot)
    }
    private var discoveryCriteria: CreatorDiscoveryCriteria {
        CreatorDiscoveryCriteria(search: search, campaignType: selectedKind, fitRanking: activeFitRanking)
    }

    var body: some View {
        if CosignBackend.isProduction && !CosignBackend.marketplaceEnabled(.brandCreators) {
            ContentUnavailableView("Creator discovery unavailable", systemImage: "person.2")
        } else {
            discoveryContent
        }
    }

    private var discoveryContent: some View {
        Group {
            if workspaceHeaderIsPresented {
                creatorNavigationContent
            } else {
                NavigationStack { creatorNavigationContent }
            }
        }
        .onAppear {
            guard let analyticsOwnerID = ProductAnalyticsService.currentAuthenticatedActorID else { return }
            Task { await ProductAnalyticsService.recordPageView(.brandCreators, expectedActorID: analyticsOwnerID) }
        }
        .task(id: workspaceID) {
            async let discoveryRefresh: Void = refresh()
            async let campaignRefresh: Void = loadFitCampaigns()
            _ = await (discoveryRefresh, campaignRefresh)
        }
        .task { await watchAuthChanges() }
        .onChange(of: workspaceID) { _, _ in fitDetails = nil }
        .onChange(of: activeFitRanking) { _, _ in Task { await refresh() } }
        .sheet(item: $outreachCreator, onDismiss: {
            guard openCampaignsWhenOutreachCloses else { return }
            openCampaignsWhenOutreachCloses = false
            if let onOpenCampaigns {
                onOpenCampaigns()
            } else {
                showCampaignsAfterOutreach = true
            }
        }) { creator in
            BrandOutreachComposerView(
                workspaceID: workspaceID,
                creator: creator,
                onViewCampaigns: {
                    openCampaignsWhenOutreachCloses = true
                    outreachCreator = nil
                }
            )
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
        }
        .sheet(item: $fitDetails) { details in
            fitDetailsSheet(details)
        }
        .confirmationDialog("Fit estimate", isPresented: $showFitMethod, titleVisibility: .visible) {
            Button("Done", role: .cancel) { }
        } message: {
            Text(fitMethodCopy)
        }
    }

    private var creatorNavigationContent: some View {
        ZStack {
            CosignWorkspaceBackground(isDark: dark)
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    if !workspaceHeaderIsPresented {
                        header
                        intro.padding(.top, 14)
                    }
                    searchPanel.padding(.top, 18)
                    resultsHeader.padding(.top, 18)
                    content.padding(.top, 10)
                }
                .frame(maxWidth: CosignTheme.workspaceContentMaxWidth, alignment: .leading)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, CosignTheme.mobileContentInset)
                .padding(.top, 20)
                .padding(.bottom, 30)
            }
            .scrollIndicators(.hidden)
            .scrollDismissesKeyboard(.interactively)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if !usesWorkspaceDock {
                navigationBar
            }
        }
        .toolbar(.hidden, for: .navigationBar)
        .navigationDestination(isPresented: $showCampaignsAfterOutreach) {
            BrandCampaignsView(workspaceID: workspaceID, brandName: brandName)
        }
    }

    private var header: some View {
        let isAccessibilitySize = dynamicTypeSize.isAccessibilitySize
        return HStack(alignment: isAccessibilitySize ? .top : .center, spacing: 8) {
            CosignWordmarkArtwork(isDark: dark, width: 126)
            Spacer(minLength: 0)
            Text(brandName).font(.caption.weight(.semibold))
                .foregroundStyle(muted)
                .lineLimit(isAccessibilitySize ? nil : 1)
                .fixedSize(horizontal: false, vertical: true)
                .multilineTextAlignment(.trailing)
                .layoutPriority(1)
        }
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .center)
    }

    private var intro: some View {
        CosignWorkspacePageHeading(title: "Find creators", detail: nil, isDark: dark)
    }

    private var fitMethodCopy: String {
        let ranking = fitRankingEnabled
            ? "Complete estimates rank first; equally scored profiles rotate daily."
            : "Brief-fit ordering stays off until its Staging migration is deployed and accepted."
        return "Brief fit compares saved Creator profile details with the published campaign: campaign type (50 points), niches (35), and experience (15). Verified performance, follower counts, and paid placement are not included. \(ranking)"
    }

    private var searchPanel: some View {
        VStack(alignment: .leading, spacing: 11) {
            searchControl
            filters
        }
    }

    private var resultsHeader: some View {
        HStack(alignment: .center, spacing: 10) {
            Text("Creator profiles")
                .font(.headline.weight(.bold))
                .foregroundStyle(ink)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 6)
            if loading && displayedCriteria == discoveryCriteria && !creators.isEmpty {
                HStack(spacing: 8) {
                    ProgressView()
                        .controlSize(.small)
                        .tint(dark ? CosignTheme.darkAppearanceAccent : CosignTheme.purple)
                        .accessibilityHidden(true)
                    Text("Updating results")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(muted)
                }
                .accessibilityElement(children: .combine)
            }
            if !loading && !failed && displayedCriteria == discoveryCriteria && !creators.isEmpty {
                Text(creators.count == 1 ? "1 profile" : "\(creators.count) profiles")
                    .font(.subheadline.weight(.medium).monospacedDigit())
                    .foregroundStyle(muted)
                    .accessibilityLabel("\(creators.count) creator profiles shown")
            }
        }
    }

    private var searchControl: some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(spacing: 9) {
                    searchField
                    searchButton.frame(maxWidth: .infinity)
                }
            } else {
                HStack(spacing: 9) {
                    searchField
                    searchButton
                }
            }
        }
    }

    private var searchField: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(muted)
                .accessibilityHidden(true)
            TextField("Name, handle, niche", text: $searchText)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.search)
                .onSubmit { applySearch() }
                .accessibilityLabel("Search creators by name, handle, or niche")
                .accessibilityIdentifier("brand.creator-discovery.search-field")
            if !searchText.isEmpty {
                Button {
                    searchText = ""
                    applySearch()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 17, weight: .medium))
                        .foregroundStyle(muted)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear search")
            }
        }
        .padding(.horizontal, 15)
        .frame(maxWidth: .infinity, minHeight: 52)
        .background(searchFieldSurface)
        .overlay(RoundedRectangle(cornerRadius: 17, style: .continuous)
            .strokeBorder(border, lineWidth: 1))
    }

    @ViewBuilder private var searchFieldSurface: some View {
        let shape = RoundedRectangle(cornerRadius: 17, style: .continuous)
        if dark {
            if #available(iOS 26.0, *) {
                shape.glassEffect(.regular.tint(CosignTheme.darkAppearanceAccent.opacity(0.12)), in: shape)
            } else {
                shape.fill(.ultraThinMaterial)
                    .overlay { shape.fill(CosignTheme.darkSurface.opacity(0.55)) }
            }
        } else {
            shape.fill(CosignTheme.contentGlassWash)
        }
    }

    private var searchButton: some View {
        Button(action: applySearch) {
            Group {
                if dynamicTypeSize.isAccessibilitySize {
                    Label("Search", systemImage: "magnifyingglass")
                        .font(.subheadline.weight(.bold))
                        .frame(maxWidth: .infinity, minHeight: 48)
                } else {
                    Label("Search", systemImage: "magnifyingglass")
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 13)
                        .frame(minHeight: 48)
                }
            }
            .foregroundStyle(CosignTheme.selectionAccent(isDark: dark))
            .background(searchButtonSurface)
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(CosignTheme.selectionAccent(isDark: dark).opacity(dark ? 0.25 : 0.18), lineWidth: 1))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Search published creator profiles")
        .accessibilityIdentifier("brand.creator-discovery.search")
    }

    @ViewBuilder private var searchButtonSurface: some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        if dark, #available(iOS 26.0, *) {
            shape.glassEffect(
                .regular.tint(CosignTheme.selectionAccent(isDark: dark).opacity(dark ? 0.18 : 0.12)).interactive(),
                in: shape
            )
        } else {
            shape.fill(CosignTheme.selectionSurface(isDark: dark))
        }
    }

    private var filters: some View {
        VStack(alignment: .leading, spacing: 12) {
            if fitCampaignsEnabled {
                if dynamicTypeSize.isAccessibilitySize {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text("Compare with a brief")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(muted)
                            Spacer(minLength: 8)
                            fitMethodInfoButton
                        }
                        fitCampaignPicker
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                } else {
                    HStack(alignment: .center, spacing: 8) {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Compare with a brief")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(muted)
                            fitCampaignPicker
                        }
                        Spacer(minLength: 8)
                        fitMethodInfoButton
                    }
                }
                fitCampaignStatus
            }

            VStack(alignment: .leading, spacing: 7) {
                Text("Campaign type")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(muted)
                ScrollView(.horizontal) {
                    filterChips
                }
                .scrollIndicators(.hidden)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Creator discovery filters")
    }

    private var fitMethodInfoButton: some View {
        Button {
            showFitMethod = true
        } label: {
            Image(systemName: "info.circle")
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(muted)
                .frame(width: 40, height: 40)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("About the profile fit estimate")
    }

    @ViewBuilder private var fitCampaignPicker: some View {
        let isAccessibilitySize = dynamicTypeSize.isAccessibilitySize
        Menu {
            if selectedFitCampaignID != nil {
                Button("Clear campaign", systemImage: "xmark.circle") {
                    fitGeneration += 1
                    selectedFitCampaignID = nil
                    fitCampaignSnapshot = nil
                    fitSnapshotLoading = false
                    fitSnapshotFailed = false
                }
            }
            if !fitCampaigns.isEmpty {
                ForEach(fitCampaigns) { campaign in
                    Button {
                        selectFitCampaign(campaign)
                    } label: {
                        if selectedFitCampaignID == campaign.id {
                            Label(campaignFitTitle(campaign), systemImage: "checkmark")
                        } else {
                            Text(campaignFitTitle(campaign))
                        }
                    }
                }
            }
        } label: {
            HStack(spacing: 6) {
                Text(activeFitCampaign.map(campaignFitTitle)
                     ?? (fitCampaignsLoading ? "Loading…" : "Choose a campaign"))
                    .fixedSize(horizontal: false, vertical: true)
                    .layoutPriority(1)
                Image(systemName: "chevron.down")
                    .font(.system(size: 10, weight: .bold))
                    .accessibilityHidden(true)
            }
            .font(.caption.weight(.semibold))
            .foregroundStyle(CosignTheme.selectionAccent(isDark: dark))
            .padding(.horizontal, 10)
            .frame(maxWidth: isAccessibilitySize ? .infinity : nil,
                   minHeight: isAccessibilitySize ? 44 : 34,
                   alignment: .leading)
            .background(cardSurface(cornerRadius: 12, tint: CosignTheme.selectionAccent(isDark: dark)))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(border, lineWidth: 1))
        }
        .disabled(!fitCampaignsAreCurrent || fitCampaignsLoading || fitCampaigns.isEmpty)
        .accessibilityLabel("Select a published campaign for profile comparison")
    }

    @ViewBuilder private var fitCampaignStatus: some View {
        if fitCampaignsEnabled {
            if !fitCampaignsAreCurrent || fitCampaignsLoading {
                HStack(spacing: 7) {
                    ProgressView().controlSize(.small).accessibilityHidden(true)
                    Text("Loading campaigns…").font(.caption).foregroundStyle(muted)
                }
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.updatesFrequently)
            } else if fitSnapshotLoading {
                HStack(spacing: 7) {
                    ProgressView().controlSize(.small).accessibilityHidden(true)
                    Text("Loading campaign brief…").font(.caption).foregroundStyle(muted)
                }
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.updatesFrequently)
            } else if fitCampaignsFailed {
                fitRetryMessage("Campaigns couldn’t load.", identifier: "brand.creator-discovery.fit-campaigns-retry") {
                    Task { await loadFitCampaigns() }
                }
            } else if fitCampaignAccessUnavailable {
                fitRetryMessage(
                    "Campaign access changed. Ask the workspace owner to confirm your access.",
                    identifier: "brand.creator-discovery.fit-campaigns-retry"
                ) {
                    Task { await loadFitCampaigns() }
                }
            } else if fitCampaigns.isEmpty {
                Text("No published campaigns are available to compare.")
                    .font(.caption).foregroundStyle(muted)
            } else if fitSnapshotFailed {
                fitRetryMessage("The campaign brief couldn’t load.", identifier: "brand.creator-discovery.fit-brief-retry") {
                    if let selectedFitCampaignID, let campaign = fitCampaign(for: selectedFitCampaignID) {
                        selectFitCampaign(campaign)
                    }
                }
            } else if let activeFitSnapshot {
                Text(fitStatusDescription(activeFitSnapshot))
                    .font(.caption)
                    .foregroundStyle(muted)
                    .fixedSize(horizontal: false, vertical: true)
            } else if selectedFitCampaignID == nil {
                Text("Select a campaign to see fit estimates.")
                    .font(.caption).foregroundStyle(muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func fitStatusDescription(_ snapshot: CampaignSnapshot) -> String {
        guard hasFitTextCriteria(snapshot) else { return "Add written campaign criteria to compare niches and experience." }
        guard fitRankingEnabled else {
            return "The estimate compares saved profile details with this published brief. It does not include verified performance."
        }
        if loading || displayedCriteria != discoveryCriteria { return "Ranking profiles for this brief…" }
        if failed || refreshFailed { return "The ranking for this brief couldn’t load." }
        return "Profiles are ranked by this brief’s fit estimate. Equal-fit profiles rotate daily; performance and follower counts are excluded."
    }

    @ViewBuilder private func fitRetryMessage(
        _ message: String, identifier: String, action: @escaping () -> Void
    ) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 7) {
                Text(message)
                    .font(.caption)
                    .foregroundStyle(muted)
                    .fixedSize(horizontal: false, vertical: true)
                Button("Retry", action: action)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(CosignTheme.selectionAccent(isDark: dark))
                    .frame(minHeight: 44)
                    .accessibilityIdentifier(identifier)
            }
            VStack(alignment: .leading, spacing: 5) {
                Text(message)
                    .font(.caption)
                    .foregroundStyle(muted)
                    .fixedSize(horizontal: false, vertical: true)
                Button("Retry", action: action)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(CosignTheme.selectionAccent(isDark: dark))
                    .frame(minHeight: 44)
                    .accessibilityIdentifier(identifier)
            }
        }
    }

    @ViewBuilder private var filterChips: some View {
        if #available(iOS 26.0, *) {
            GlassEffectContainer(spacing: 8) { filterChipRow }
        } else {
            filterChipRow
        }
    }

    private var filterChipRow: some View {
        HStack(spacing: 8) {
            ForEach(categories) { category in
                let selected = selectedKind == category.kind
                Button {
                    guard selectedKind != category.kind else { return }
                    selectedKind = category.kind
                    Task { await refresh() }
                } label: {
                    Text(category.title)
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(selected ? CosignTheme.selectionAccent(isDark: dark) : muted)
                        .padding(.horizontal, 15)
                        .frame(minHeight: 42)
                        .background(filterSurface(selected: selected))
                        .overlay(Capsule().strokeBorder(selected ? Color.clear : border, lineWidth: 1))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Campaign type: \(category.title)")
                .accessibilityValue(selected ? "Selected" : "Not selected")
                .accessibilityHint(selected ? "Current campaign type filter" : "Filters creator profiles by this campaign type")
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
    }

    @ViewBuilder private func filterSurface(selected: Bool) -> some View {
        let shape = Capsule()
        if #available(iOS 26.0, *), dark {
            shape.glassEffect(
                .regular.tint(CosignTheme.darkAppearanceAccent.opacity(selected ? 0.24 : 0.07))
                    .interactive(),
                in: shape
            )
        } else {
            if selected {
                shape.fill(CosignTheme.selectionSurface(isDark: dark))
            } else if dark {
                shape.fill(.ultraThinMaterial)
                    .overlay { shape.fill(CosignTheme.darkSurface.opacity(0.45)) }
            } else {
                shape.fill(CosignTheme.contentGlassWash)
            }
        }
    }

    @ViewBuilder private var content: some View {
        if (loading && creators.isEmpty) || (displayedCriteria != nil && displayedCriteria != discoveryCriteria) {
            statePanel("Loading creator profiles…", isLoading: true)
        } else if failed && creators.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                statePanel(accessUnavailable
                    ? "Creator directory access is unavailable. Ask a workspace owner to grant Creator directory access."
                    : "Creator profiles couldn’t load.")
                Button("Try again") { Task { await refresh() } }
                    .buttonStyle(.borderedProminent).tint(CosignTheme.purple)
                    .frame(minHeight: 44)
                    .accessibilityIdentifier("brand.creator-discovery.initial-retry")
            }
        } else if creators.isEmpty {
            emptyState
        } else {
            VStack(alignment: .leading, spacing: 10) {
                if refreshFailed {
                    HStack(spacing: 9) {
                        Text("Couldn’t refresh. Showing the last results.")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(muted)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 4)
                        Button("Retry") { Task { await refresh() } }
                            .font(.caption.weight(.bold))
                            .foregroundStyle(CosignTheme.selectionAccent(isDark: dark))
                            .frame(minHeight: 44)
                            .accessibilityHint("Retry loading creator profiles")
                            .accessibilityIdentifier("brand.creator-discovery.refresh-retry")
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .accessibilityElement(children: .contain)
                }
                LazyVStack(spacing: 0) {
                    ForEach(creators.indices, id: \.self) { index in
                        creatorRow(creators[index])
                        if index < creators.count - 1 {
                            Rectangle()
                                .fill(border.opacity(dark ? 0.8 : 0.65))
                                .frame(height: 1)
                                .padding(.leading, stacksCreatorRows ? 14 : 64)
                        }
                    }
                }
                if cursor != nil {
                    if moreFailed {
                        Text("More profiles didn’t load.")
                            .font(.caption)
                            .foregroundStyle(muted)
                            .accessibilityAddTraits(.updatesFrequently)
                    }
                    Button {
                        Task { await loadMore() }
                    } label: {
                        HStack(spacing: 8) {
                            if loadingMore {
                                ProgressView().controlSize(.small).tint(.white).accessibilityHidden(true)
                            }
                            Text(loadingMore ? "Loading…" : moreFailed
                                 ? "Retry profiles" : "Load more profiles")
                        }
                        .frame(maxWidth: .infinity, minHeight: 48)
                    }
                    .disabled(loadingMore)
                    .buttonStyle(.borderedProminent)
                    .tint(CosignTheme.purple)
                    .padding(.top, 3)
                    .accessibilityLabel(loadingMore ? "Loading more profiles" : moreFailed
                                        ? "Retry loading more profiles" : "Load more profiles")
                    .accessibilityHint(moreFailed ? "Retries loading more creator profiles" : "Loads more creator profiles")
                    .accessibilityIdentifier("brand.creator-discovery.load-more")
                }
            }
        }
    }

    private var emptyState: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("No creators found")
                .font(.headline.weight(.semibold)).foregroundStyle(ink)
            Text(emptyStateMessage)
                .font(.subheadline).foregroundStyle(muted)
                .fixedSize(horizontal: false, vertical: true)
            if !search.isEmpty || selectedKind != nil {
                Button("Clear search and filters") {
                    searchText = ""
                    search = ""
                    selectedKind = nil
                    Task { await refresh() }
                }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(CosignTheme.selectionAccent(isDark: dark))
                .frame(minHeight: 44, alignment: .leading)
                .accessibilityHint("Show all published creator profiles")
            }
        }
        .frame(maxWidth: .infinity, minHeight: 132, alignment: .leading)
        .padding(16)
        .background(contentCardSurface(cornerRadius: 20, tint: CosignTheme.selectionAccent(isDark: dark)))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(border, lineWidth: 1))
    }

    private var emptyStateMessage: String {
        if !search.isEmpty && selectedKind != nil {
            return "Try another search or campaign type."
        }
        if !search.isEmpty {
            return "Try a different name, handle, or niche."
        }
        if selectedKind != nil {
            return "Try another campaign type."
        }
        return "No published creator profiles are available right now."
    }

    @ViewBuilder private func creatorRow(_ creator: BrandDiscoverableCreator) -> some View {
        let score = activeFitSnapshot.map {
            CreatorCampaignFitScore.calculate(campaign: $0, creator: creator)
        }
        Group {
            if stacksCreatorRows {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(alignment: .center, spacing: 10) {
                        creatorProfileLink(creator)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        if let score { fitIndicator(score, for: creator) }
                    }
                    if outreachEnabled {
                        outreachButton(for: creator)
                            .frame(maxWidth: .infinity)
                    }
                }
                .padding(14)
            } else {
                HStack(alignment: .center, spacing: 12) {
                    creatorProfileLink(creator)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if let score { fitIndicator(score, for: creator) }
                    if outreachEnabled {
                        outreachButton(for: creator)
                    }
                }
                .padding(.horizontal, 13)
                .padding(.vertical, 12)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private func fitIndicator(_ score: CreatorCampaignFitScore, for creator: BrandDiscoverableCreator) -> some View {
        if displayedCriteria?.fitRanking != nil, creator.creator_brief_fit_score != score.total {
            Text(creator.creator_brief_fit_score.map { "Brief fit: \($0) of 100" } ?? "Brief fit unavailable")
                .font(.caption.weight(.semibold))
                .foregroundStyle(muted)
                .fixedSize(horizontal: false, vertical: true)
        } else {
            fitButton(score, for: creator)
        }
    }

    private func fitButton(_ score: CreatorCampaignFitScore, for creator: BrandDiscoverableCreator) -> some View {
        Button {
            let snapshotTitle = activeFitSnapshot?.version.title?.trimmingCharacters(in: .whitespacesAndNewlines)
            let title = snapshotTitle.flatMap { $0.isEmpty ? nil : $0 }
                ?? activeFitCampaign.map(campaignFitTitle)
                ?? "Published campaign"
            fitDetails = CreatorFitDetails(creatorName: creator.creator_display_name,
                                           campaignTitle: title, score: score)
        } label: {
            VStack(spacing: 2) {
                fitScoreChart(
                    score,
                    size: dynamicTypeSize.isAccessibilitySize ? 68 : 52,
                    lineWidth: dynamicTypeSize.isAccessibilitySize ? 4.5 : 3.5
                )
                Text(score.total == nil ? "Unavailable" : "Brief fit")
                    .font(dynamicTypeSize.isAccessibilitySize ? .caption.weight(.semibold) : .caption2.weight(.semibold))
                    .foregroundStyle(score.total == nil ? muted : CosignTheme.selectionAccent(isDark: dark))
            }
            .frame(width: dynamicTypeSize.isAccessibilitySize ? 82 : 64)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(score.accessibleBreakdown)
        .accessibilityHint("Opens the estimated fit breakdown from the published brief and saved Creator profile")
    }

    private func fitDetailsSheet(_ detail: CreatorFitDetails) -> some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    fitDetailsHeader(detail)
                    VStack(spacing: 0) {
                        fitDetailRow(
                            "Campaign type",
                            detail.score.campaignTypeAvailable
                                ? (detail.score.campaignTypeMatches ? "Match · 50 / 50" : "No match · 0 / 50")
                                : "No saved campaign types",
                            tint: CosignFitChartPalette.campaignType(isDark: dark),
                            points: detail.score.typePoints,
                            maximum: 50,
                            available: detail.score.campaignTypeAvailable
                        )
                        Divider().overlay(border)
                        fitDetailRow(
                            "Niche phrases",
                            detail.score.nicheCount == 0
                                ? "No saved niches"
                                : !detail.score.campaignTextCriteriaAvailable
                                    ? "No brief criteria"
                                    : "\(detail.score.matchedNiches.count) / \(detail.score.nicheCount) · \(detail.score.nichePoints) / 35",
                            tint: CosignFitChartPalette.niches(isDark: dark),
                            points: detail.score.nichePoints,
                            maximum: 35,
                            available: detail.score.nicheCount > 0 && detail.score.campaignTextCriteriaAvailable
                        )
                        Divider().overlay(border)
                        fitDetailRow(
                            "Experience terms",
                            detail.score.experienceTermCount == 0
                                ? "No matchable experience terms"
                                : !detail.score.campaignTextCriteriaAvailable
                                    ? "No brief criteria"
                                    : "\(detail.score.matchedExperienceTerms.count) / \(detail.score.experienceTermCount) · \(detail.score.experiencePoints) / 15",
                            tint: CosignFitChartPalette.experience(isDark: dark),
                            points: detail.score.experiencePoints,
                            maximum: 15,
                            available: detail.score.experienceTermCount > 0 && detail.score.campaignTextCriteriaAvailable
                        )
                    }
                    .padding(.horizontal, 14)
                    .background(contentCardSurface(cornerRadius: 18, tint: CosignTheme.selectionAccent(isDark: dark)))
                    .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .strokeBorder(border, lineWidth: 1))
                    Text(detail.score.total == nil
                        ? "Missing \(detail.score.missingInputs.joined(separator: ", ")). These categories remain unavailable and are not scored as zero."
                        : "This estimate compares saved Creator profile details with the published brief. It does not include verified performance.")
                        .font(.footnote)
                        .foregroundStyle(muted)
                        .fixedSize(horizontal: false, vertical: true)
                    if !detail.score.campaignTextCriteriaAvailable {
                        Text("Add written campaign criteria to compare niches and experience.")
                            .font(.footnote.weight(.medium))
                            .foregroundStyle(ink)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if !detail.score.matchedNiches.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Matched niches")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(muted)
                            ViewThatFits(in: .horizontal) {
                                nichePhraseCloud(detail.score.matchedNiches)
                                VStack(alignment: .leading, spacing: 8) {
                                    ForEach(detail.score.matchedNiches, id: \.self) { phrase in
                                        nichePhrase(phrase)
                                    }
                                }
                            }
                        }
                    }
                    if !detail.score.matchedExperienceTerms.isEmpty {
                        Text("Matched experience terms: \(detail.score.matchedExperienceTerms.joined(separator: ", "))")
                            .font(.footnote.weight(.medium))
                            .foregroundStyle(ink)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(dynamicTypeSize.isAccessibilitySize ? 14 : 20)
                .frame(maxWidth: 560, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
            .background(CosignWorkspaceBackground(isDark: dark))
            .navigationTitle(detail.score.total == nil ? "Fit unavailable" : "Brief fit")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { fitDetails = nil }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }

    private func fitDetailRow(
        _ title: String,
        _ value: String,
        tint: Color,
        points: Int,
        maximum: Int,
        available: Bool
    ) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) {
                    fitDetailHeading(title, tint: tint)
                    Spacer(minLength: 8)
                    Text(value)
                        .fontWeight(.semibold)
                        .foregroundStyle(ink)
                        .multilineTextAlignment(.trailing)
                        .fixedSize(horizontal: false, vertical: true)
                        .layoutPriority(1)
                }
                VStack(alignment: .leading, spacing: 4) {
                    fitDetailHeading(title, tint: tint)
                    Text(value).fontWeight(.semibold).foregroundStyle(ink)
                }
            }
            GeometryReader { geometry in
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(tint.opacity(dark ? 0.2 : 0.14))
                    if available {
                        Capsule()
                            .fill(tint)
                            .frame(width: points > 0
                                ? max(3, geometry.size.width * min(1, max(0, CGFloat(points) / CGFloat(maximum))))
                                : 0)
                    } else {
                        Capsule()
                            .strokeBorder(
                                tint.opacity(dark ? 0.55 : 0.48),
                                style: StrokeStyle(lineWidth: 1, dash: [2, 2])
                            )
                    }
                }
            }
            .frame(height: 5)
            .accessibilityHidden(true)
        }
        .font(.subheadline)
        .padding(.vertical, 12)
    }

    private func fitDetailHeading(_ title: String, tint: Color) -> some View {
        HStack(spacing: 8) {
            Circle().fill(tint).frame(width: 8, height: 8).accessibilityHidden(true)
            Text(title).foregroundStyle(muted)
        }
    }

    private func fitDetailsIdentity(_ detail: CreatorFitDetails) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(detail.creatorName)
                .font(.title3.weight(.bold)).foregroundStyle(ink)
                .fixedSize(horizontal: false, vertical: true)
            Text(detail.campaignTitle)
                .font(.subheadline).foregroundStyle(muted)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder
    private func fitDetailsHeader(_ detail: CreatorFitDetails) -> some View {
        if dynamicTypeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 12) {
                fitScoreChart(detail.score, size: 88, lineWidth: 6)
                fitDetailsIdentity(detail)
            }
        } else {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .center, spacing: 16) {
                    fitScoreChart(detail.score, size: 82, lineWidth: 6)
                    fitDetailsIdentity(detail)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                VStack(alignment: .leading, spacing: 12) {
                    fitScoreChart(detail.score, size: 82, lineWidth: 6)
                    fitDetailsIdentity(detail)
                }
            }
        }
    }

    private func fitScoreChart(
        _ score: CreatorCampaignFitScore,
        size: CGFloat,
        lineWidth: CGFloat
    ) -> some View {
        CosignCreatorFitChart(
            total: score.total,
            campaignTypePoints: score.typePoints,
            campaignTypeAvailable: score.campaignTypeAvailable,
            nichePoints: score.nichePoints,
            nicheAvailable: score.nicheCount > 0 && score.campaignTextCriteriaAvailable,
            experiencePoints: score.experiencePoints,
            experienceAvailable: score.experienceTermCount > 0 && score.campaignTextCriteriaAvailable,
            size: size,
            lineWidth: lineWidth,
            isDark: dark
        )
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(score.accessibleBreakdown)
    }

    private func nichePhraseCloud(_ phrases: [String]) -> some View {
        HStack(spacing: 7) {
            ForEach(phrases, id: \.self) { phrase in nichePhrase(phrase) }
        }
    }

    private func nichePhrase(_ phrase: String) -> some View {
        Text(phrase)
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(CosignTheme.selectionAccent(isDark: dark))
            .padding(.horizontal, 11)
            .padding(.vertical, 7)
            .background(CosignTheme.selectionSurface(isDark: dark), in: Capsule())
            .overlay(Capsule().strokeBorder(border, lineWidth: 1))
    }

    private func creatorProfileLink(_ creator: BrandDiscoverableCreator) -> some View {
        NavigationLink {
            PublishedProfileView(
                handle: creator.creator_handle,
                onReachOut: outreachEnabled ? { outreachCreator = creator } : nil
            )
        } label: {
            Group {
                if stacksCreatorRows {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack(spacing: 13) {
                            portrait(creator)
                            VStack(alignment: .leading, spacing: 5) {
                                Text(creator.creator_display_name)
                                    .font(.title3.weight(.bold)).foregroundStyle(ink)
                                    .fixedSize(horizontal: false, vertical: true)
                                Text("@\(creator.creator_handle)")
                                    .font(.subheadline.weight(.medium)).foregroundStyle(muted)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            Spacer(minLength: 0)
                        }
                        if !creator.creator_niches.isEmpty {
                            Text(creator.creator_niches.prefix(3).joined(separator: " · "))
                                .font(.subheadline).foregroundStyle(muted)
                                .fixedSize(horizontal: false, vertical: true)
                        }
            Label("View profile", systemImage: "chevron.right")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(CosignTheme.selectionAccent(isDark: dark))
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .padding(15)
                } else {
                    HStack(spacing: 11) {
                        portrait(creator)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(creator.creator_display_name)
                                .font(.headline.weight(.bold)).foregroundStyle(ink)
                                .fixedSize(horizontal: false, vertical: true)
                            HStack(spacing: 5) {
                                Text("@\(creator.creator_handle)")
                                    .font(.subheadline).foregroundStyle(muted)
                                    .fixedSize(horizontal: false, vertical: true)
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 10, weight: .bold))
                                    .foregroundStyle(CosignTheme.selectionAccent(isDark: dark))
                                    .accessibilityHidden(true)
                            }
                            if !creator.creator_niches.isEmpty {
                                Text(creator.creator_niches.prefix(3).joined(separator: " · "))
                                    .font(.caption.weight(.medium)).foregroundStyle(muted)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        Spacer(minLength: 0)
                    }
                    .frame(minHeight: 70)
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(creatorProfileAccessibilityLabel(creator))
        .accessibilityHint("Open the published creator profile")
    }

    private func creatorProfileAccessibilityLabel(_ creator: BrandDiscoverableCreator) -> String {
        var details = [
            "View \(creator.creator_display_name)'s profile",
            "handle @\(creator.creator_handle)"
        ]
        let visibleNiches = creator.creator_niches
            .compactMap { value -> String? in
                let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
                return trimmed.isEmpty ? nil : trimmed
            }
            .prefix(3)
        if !visibleNiches.isEmpty {
            details.append("niches \(visibleNiches.joined(separator: ", "))")
        }
        return details.joined(separator: ". ")
    }

    private func outreachButton(for creator: BrandDiscoverableCreator) -> some View {
        Button {
            outreachCreator = creator
        } label: {
            Text("Reach out")
                .font(.subheadline.weight(.bold))
                .foregroundStyle(.white)
                .padding(.horizontal, 14)
                .frame(minHeight: 44)
                .background(
                    LinearGradient(
                        colors: [CosignTheme.purple, CosignTheme.appearanceAccent],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    in: Capsule()
                )
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Reach out to \(creator.creator_display_name)")
        .accessibilityHint("Choose a published campaign and send a private invitation")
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
        .frame(width: dynamicTypeSize.isAccessibilitySize ? 64 : 52,
               height: dynamicTypeSize.isAccessibilitySize ? 64 : 52)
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

    private func statePanel(_ message: String, isLoading: Bool = false) -> some View {
        VStack(spacing: 10) {
            if isLoading {
                ProgressView().tint(dark ? CosignTheme.darkAppearanceAccent : CosignTheme.purple)
                    .accessibilityHidden(true)
            }
            Text(message)
                .font(.subheadline.weight(.medium)).foregroundStyle(muted)
                .fixedSize(horizontal: false, vertical: true)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity, minHeight: 140)
        .padding(18)
        .background(contentCardSurface(cornerRadius: 20, tint: CosignTheme.selectionAccent(isDark: dark)))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(border, lineWidth: 1))
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isLoading ? .updatesFrequently : [])
        .accessibilityIdentifier("brand.creator-discovery.state")
    }

    @ViewBuilder private func cardSurface(cornerRadius: CGFloat, tint: Color) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        if dark {
            if #available(iOS 26.0, *) {
                shape.glassEffect(.regular.tint(tint.opacity(0.1)), in: shape)
            } else {
                shape.fill(.ultraThinMaterial)
                    .overlay { shape.fill(CosignTheme.darkSurface.opacity(0.58)) }
            }
        } else {
            shape.fill(CosignTheme.contentGlassWash)
        }
    }

    @ViewBuilder private func contentCardSurface(cornerRadius: CGFloat, tint: Color) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        if dark {
            if #available(iOS 26.0, *) {
                shape.glassEffect(.regular.tint(tint.opacity(0.1)), in: shape)
            } else {
                shape.fill(.ultraThinMaterial)
                    .overlay(shape.fill(surface.opacity(0.58)))
            }
        } else {
            shape.fill(CosignTheme.contentGlassWash)
        }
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
        if let onOpenCampaigns {
            Button(action: onOpenCampaigns) {
                navItem("Campaigns", glyph: "campaigns", accessibilityGrid: accessibilityGrid)
            }
            .buttonStyle(.plain)
        } else if previewEnabled("COSIGN_ENABLE_BRAND_CAMPAIGNS_PREVIEW") {
            NavigationLink {
                BrandCampaignsView(workspaceID: workspaceID, brandName: brandName)
            } label: {
                navItem("Campaigns", glyph: "campaigns", accessibilityGrid: accessibilityGrid)
            }
            .buttonStyle(.plain)
        } else {
            navItem("Campaigns", glyph: "campaigns", disabled: true, accessibilityGrid: accessibilityGrid)
        }
        navItem("Creators", glyph: "creators", selected: true, accessibilityGrid: accessibilityGrid)
        if let onOpenContracts {
            Button(action: onOpenContracts) {
                navItem("Contracts", glyph: "contracts", accessibilityGrid: accessibilityGrid)
            }
            .buttonStyle(.plain)
        } else if previewEnabled("COSIGN_ENABLE_BRAND_CONTRACTS_PREVIEW") &&
                    previewEnabled("COSIGN_ENABLE_BRAND_CAMPAIGNS_PREVIEW") &&
                    previewEnabled("COSIGN_ENABLE_BRAND_INBOX_PREVIEW") {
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
        } else if previewEnabled("COSIGN_ENABLE_BRAND_INBOX_PREVIEW") {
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

    private func navItem(_ title: String, glyph: String,
                         selected: Bool = false, disabled: Bool = false,
                         accessibilityGrid: Bool = false) -> some View {
        CosignWorkspaceNavigationTab(title: title, glyph: glyph, selected: selected,
                                     disabled: disabled, isDark: dark, accessibilityGrid: accessibilityGrid)
    }

    private func previewEnabled(_ key: String) -> Bool {
        let value = Bundle.main.object(forInfoDictionaryKey: key)
        return value as? String == "YES" || value as? Bool == true
    }

    private var outreachEnabled: Bool {
        if CosignBackend.isProduction {
            return CosignBackend.marketplaceEnabled(.brandCreators)
                && CosignBackend.dealCommunicationEnabled(.brandInbox)
        }
        return previewEnabled("COSIGN_ENABLE_BRAND_OUTREACH_PREVIEW")
            && previewEnabled("COSIGN_ENABLE_BRAND_CREATORS_PREVIEW")
            && previewEnabled("COSIGN_ENABLE_BRAND_CAMPAIGNS_PREVIEW")
            && previewEnabled("COSIGN_ENABLE_BRAND_INBOX_PREVIEW")
    }

    private func applySearch() {
        let query = String(searchText.trimmingCharacters(in: .whitespacesAndNewlines).prefix(80))
        search = query
        Task { await refresh() }
    }

    private func fitCampaign(for id: UUID) -> BrandCampaignSummary? {
        fitCampaigns.first { $0.id == id }
    }

    private func campaignFitTitle(_ campaign: BrandCampaignSummary) -> String {
        let title = campaign.title?.trimmingCharacters(in: .whitespacesAndNewlines)
        return (title?.isEmpty == false ? title! : campaignTypeTitle(campaign.campaign_type))
    }

    private func campaignTypeTitle(_ type: CosignCampaignType) -> String {
        switch type {
        case .tiktokShop: "TikTok Shop"
        case .ugc: "UGC"
        case .metaAds: "Meta Ads"
        }
    }

    private func hasFitTextCriteria(_ snapshot: CampaignSnapshot) -> Bool {
        CreatorCampaignFitScore.hasTextCriteria(in: snapshot)
    }

    @MainActor private func selectFitCampaign(_ campaign: BrandCampaignSummary) {
        guard fitCampaignsAreCurrent, let expectedOwnerID = fitCampaignsOwnerID else { return }
        fitGeneration += 1
        let request = fitGeneration
        let requestWorkspaceID = workspaceID
        selectedFitCampaignID = campaign.id
        fitCampaignSnapshot = nil
        fitSnapshotFailed = false
        fitSnapshotLoading = true
        Task {
            await loadFitSnapshot(
                campaign, request: request, workspaceID: requestWorkspaceID,
                expectedOwnerID: expectedOwnerID
            )
        }
    }

    @MainActor private func loadFitCampaigns() async {
        guard fitCampaignsEnabled else { return }
        if fitCampaignsWorkspaceID != workspaceID {
            fitCampaignsWorkspaceID = workspaceID
            fitCampaignsOwnerID = nil
            fitCampaigns = []
            selectedFitCampaignID = nil
            fitCampaignSnapshot = nil
            fitCampaignAccessUnavailable = false
            fitSnapshotLoading = false
            fitSnapshotFailed = false
        }
        fitGeneration += 1
        let request = fitGeneration
        let requestWorkspaceID = workspaceID
        fitCampaignsLoading = true
        fitCampaignsFailed = false
        fitCampaignAccessUnavailable = false
        var requestOwnerID: UUID?
        do {
            let ownerID = try await CosignBackend.client.auth.session.user.id
            requestOwnerID = ownerID
            let options = try await CampaignOutreachService.publicCampaigns(
                workspaceID: requestWorkspaceID, ownerID: ownerID
            )
            let confirmedOwnerID = await activeOwnerID()
            guard !Task.isCancelled, request == fitGeneration,
                  fitCampaignsWorkspaceID == requestWorkspaceID else { return }
            guard confirmedOwnerID == ownerID else {
                await transitionToOwner(confirmedOwnerID)
                return
            }
            fitCampaignsOwnerID = ownerID
            fitCampaigns = options
            if let selectedFitCampaignID,
               !options.contains(where: { $0.id == selectedFitCampaignID }) {
                self.selectedFitCampaignID = nil
                fitCampaignSnapshot = nil
                fitSnapshotLoading = false
                fitSnapshotFailed = false
            }
            fitCampaignsLoading = false
        } catch {
            let confirmedOwnerID = await activeOwnerID()
            guard !Task.isCancelled, request == fitGeneration,
                  fitCampaignsWorkspaceID == requestWorkspaceID else { return }
            if let requestOwnerID, confirmedOwnerID != requestOwnerID {
                await transitionToOwner(confirmedOwnerID)
                return
            }
            fitCampaignsLoading = false
            if BrandCreatorDiscoveryService.isWorkspaceAccessDenied(error) {
                fitCampaignsFailed = false
                fitCampaigns = []
                fitCampaignsOwnerID = nil
                selectedFitCampaignID = nil
                fitCampaignSnapshot = nil
                fitCampaignAccessUnavailable = true
                fitSnapshotLoading = false
                fitSnapshotFailed = false
            } else {
                fitCampaignsFailed = true
            }
        }
    }

    @MainActor private func loadFitSnapshot(
        _ campaign: BrandCampaignSummary,
        request: Int,
        workspaceID requestWorkspaceID: UUID,
        expectedOwnerID: UUID
    ) async {
        do {
            let snapshot = try await CampaignSnapshotService.loadPublished(
                campaignID: campaign.id,
                expectedActorID: expectedOwnerID
            )
            let confirmedOwnerID = await activeOwnerID()
            guard !Task.isCancelled, request == fitGeneration,
                  fitCampaignsWorkspaceID == requestWorkspaceID,
                  selectedFitCampaignID == campaign.id else { return }
            guard confirmedOwnerID == expectedOwnerID else {
                await transitionToOwner(confirmedOwnerID)
                return
            }
            guard let snapshot else {
                invalidateFitCampaignSelectionAndReload()
                return
            }
            fitCampaignSnapshot = snapshot
            fitSnapshotLoading = false
        } catch {
            let confirmedOwnerID = await activeOwnerID()
            guard !Task.isCancelled, request == fitGeneration,
                  fitCampaignsWorkspaceID == requestWorkspaceID,
                  selectedFitCampaignID == campaign.id else { return }
            guard confirmedOwnerID == expectedOwnerID else {
                await transitionToOwner(confirmedOwnerID)
                return
            }
            if BrandCreatorDiscoveryService.isWorkspaceAccessDenied(error) ||
                BrandCreatorDiscoveryService.isCampaignUnavailable(error) {
                invalidateFitCampaignSelectionAndReload()
                return
            }
            fitSnapshotLoading = false
            fitSnapshotFailed = true
        }
    }

    @MainActor private func invalidateFitCampaignSelectionAndReload() {
        fitGeneration += 1
        fitCampaigns = []
        fitCampaignsOwnerID = nil
        selectedFitCampaignID = nil
        fitCampaignSnapshot = nil
        fitCampaignsLoading = true
        fitCampaignsFailed = false
        fitCampaignAccessUnavailable = false
        fitSnapshotLoading = false
        fitSnapshotFailed = false
        fitDetails = nil
        Task { await loadFitCampaigns() }
    }

    @MainActor private func refresh() async {
        generation += 1
        let request = generation
        loading = true
        failed = false
        accessUnavailable = false
        refreshFailed = false
        moreFailed = false
        loadingMore = false
        cursor = nil

        guard let ownerID = await activeOwnerID() else {
            guard !Task.isCancelled, request == generation else { return }
            if displayedOwnerID != nil {
                await transitionToOwner(nil)
            } else {
                loading = false
                failed = true
            }
            return
        }
        guard !Task.isCancelled, request == generation else { return }
        if displayedOwnerID != ownerID {
            fitGeneration += 1
            resetForOwner(ownerID)
            Task { await loadFitCampaigns() }
        }
        let criteria = discoveryCriteria
        if displayedWorkspaceID != workspaceID || displayedCriteria != criteria {
            creators = []
            portraits = [:]
            displayedWorkspaceID = workspaceID
            displayedCriteria = criteria
        }
        displayedOwnerID = ownerID
        do {
            let page = try await BrandCreatorDiscoveryService.list(
                expectedOwnerID: ownerID,
                workspaceID: workspaceID, search: criteria.search,
                campaignType: criteria.campaignType,
                fitRanking: criteria.fitRanking
            )
            let confirmedOwnerID = await activeOwnerID()
            guard !Task.isCancelled, request == generation,
                  displayedOwnerID == ownerID, discoveryCriteria == criteria else { return }
            guard confirmedOwnerID == ownerID else {
                await transitionToOwner(confirmedOwnerID)
                return
            }
            creators = page.creators
            cursor = page.nextCursor
            loading = false
            refreshFailed = false
            await loadPortraits(page.creators, request: request)
        } catch {
            guard !Task.isCancelled, request == generation, discoveryCriteria == criteria else { return }
            let activeOwnerID = await activeOwnerID()
            guard !Task.isCancelled, request == generation, discoveryCriteria == criteria else { return }
            if activeOwnerID != ownerID {
                await transitionToOwner(activeOwnerID)
                return
            }
            loading = false
            if criteria.fitRanking != nil,
               BrandCreatorDiscoveryService.isWorkspaceAccessDenied(error) ||
               BrandCreatorDiscoveryService.isCampaignUnavailable(error) {
                invalidateFitCampaignSelectionAndReload()
                return
            }
            if BrandCreatorDiscoveryService.isWorkspaceAccessDenied(error) {
                creators = []
                portraits = [:]
                self.cursor = nil
                outreachCreator = nil
                failed = true
                accessUnavailable = true
                refreshFailed = false
                moreFailed = false
                invalidateFitCampaignSelectionAndReload()
            } else {
                failed = creators.isEmpty
                refreshFailed = !creators.isEmpty
            }
        }
    }

    @MainActor private func loadMore() async {
        guard let cursor, let ownerID = displayedOwnerID, !loadingMore,
              let criteria = displayedCriteria, discoveryCriteria == criteria else { return }
        let request = generation
        loadingMore = true
        moreFailed = false
        do {
            let page = try await BrandCreatorDiscoveryService.list(
                expectedOwnerID: ownerID,
                workspaceID: workspaceID, search: criteria.search,
                campaignType: criteria.campaignType, fitRanking: criteria.fitRanking,
                before: cursor
            )
            let confirmedOwnerID = await activeOwnerID()
            guard !Task.isCancelled, request == generation,
                  displayedOwnerID == ownerID, discoveryCriteria == criteria else { return }
            guard confirmedOwnerID == ownerID else {
                await transitionToOwner(confirmedOwnerID)
                return
            }
            let existing = Set(creators.map(\.id))
            let additional = page.creators.filter { !existing.contains($0.id) }
            creators.append(contentsOf: additional)
            self.cursor = page.nextCursor
            loadingMore = false
            await loadPortraits(additional, request: request)
        } catch {
            guard !Task.isCancelled, request == generation, discoveryCriteria == criteria else { return }
            let activeOwnerID = await activeOwnerID()
            guard !Task.isCancelled, request == generation, discoveryCriteria == criteria else { return }
            if activeOwnerID != ownerID {
                await transitionToOwner(activeOwnerID)
                return
            }
            loadingMore = false
            if criteria.fitRanking != nil,
               BrandCreatorDiscoveryService.isWorkspaceAccessDenied(error) ||
               BrandCreatorDiscoveryService.isCampaignUnavailable(error) {
                invalidateFitCampaignSelectionAndReload()
                return
            }
            if BrandCreatorDiscoveryService.isWorkspaceAccessDenied(error) {
                creators = []
                portraits = [:]
                self.cursor = nil
                outreachCreator = nil
                failed = true
                accessUnavailable = true
                refreshFailed = false
                moreFailed = false
                invalidateFitCampaignSelectionAndReload()
            } else {
                moreFailed = true
            }
        }
    }

    @MainActor private func watchAuthChanges() async {
        guard let client = try? CosignBackend.client else { return }
        for await (event, session) in client.auth.authStateChanges {
            guard !Task.isCancelled, event != .initialSession else { continue }
            let nextOwnerID = session?.user.id
            guard nextOwnerID != displayedOwnerID else { continue }
            await transitionToOwner(nextOwnerID)
        }
    }

    @MainActor private func transitionToOwner(_ ownerID: UUID?) async {
        guard displayedOwnerID != ownerID else { return }
        generation += 1
        fitGeneration += 1
        resetForOwner(ownerID)
        guard ownerID != nil else { return }
        async let discoveryRefresh: Void = refresh()
        async let campaignRefresh: Void = loadFitCampaigns()
        _ = await (discoveryRefresh, campaignRefresh)
    }

    @MainActor private func resetForOwner(_ ownerID: UUID?) {
        displayedOwnerID = ownerID
        creators = []
        portraits = [:]
        cursor = nil
        displayedWorkspaceID = nil
        displayedCriteria = nil
        loading = ownerID != nil
        failed = ownerID == nil
        accessUnavailable = false
        refreshFailed = false
        loadingMore = false
        moreFailed = false
        outreachCreator = nil
        fitCampaigns = []
        fitCampaignsOwnerID = nil
        fitCampaignsWorkspaceID = nil
        selectedFitCampaignID = nil
        fitCampaignSnapshot = nil
        fitCampaignsLoading = false
        fitCampaignsFailed = false
        fitCampaignAccessUnavailable = false
        fitSnapshotLoading = false
        fitSnapshotFailed = false
        fitDetails = nil
    }

    @MainActor private func activeOwnerID() async -> UUID? {
        guard let client = try? CosignBackend.client else { return nil }
        return try? await client.auth.session.user.id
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

private struct CosignFitChartSegment: Identifiable {
    let id: Int
    let startAngle: CGFloat
    let sweepAngle: CGFloat
    let progress: CGFloat
    let color: Color
    let available: Bool
}

private enum CosignFitChartPalette {
    static func campaignType(isDark: Bool) -> Color {
        isDark ? CosignTheme.darkAppearanceAccent : CosignTheme.appearanceAccent
    }

    static func niches(isDark: Bool) -> Color {
        isDark
            ? Color(red: 168.0 / 255, green: 143.0 / 255, blue: 255.0 / 255)
            : CosignTheme.purple
    }

    static func experience(isDark: Bool) -> Color {
        isDark
            ? Color(red: 133.0 / 255, green: 115.0 / 255, blue: 226.0 / 255)
            : Color(red: 141.0 / 255, green: 102.0 / 255, blue: 210.0 / 255)
    }
}

/// A weighted circular fit chart. Arc length reflects each category's 50/35/15
/// scoring weight, filled arc shows the profile-to-brief match, and dashed
/// tracks mark categories without enough saved profile or brief detail.
private struct CosignCreatorFitChart: View {
    let total: Int?
    let campaignTypePoints: Int
    let campaignTypeAvailable: Bool
    let nichePoints: Int
    let nicheAvailable: Bool
    let experiencePoints: Int
    let experienceAvailable: Bool
    let size: CGFloat
    let lineWidth: CGFloat
    let isDark: Bool

    private var segments: [CosignFitChartSegment] {
        let sources: [(weight: CGFloat, maximum: Int, points: Int, available: Bool, color: Color)] = [
            (0.50, 50, campaignTypePoints, campaignTypeAvailable, CosignFitChartPalette.campaignType(isDark: isDark)),
            (0.35, 35, nichePoints, nicheAvailable, CosignFitChartPalette.niches(isDark: isDark)),
            (0.15, 15, experiencePoints, experienceAvailable, CosignFitChartPalette.experience(isDark: isDark)),
        ]
        let fullSweep = 2 * CGFloat.pi
        let gap: CGFloat = 0.09
        var cursor = -CGFloat.pi / 2
        return sources.enumerated().map { index, source in
            let completion = source.maximum == 0
                ? 0
                : min(1, max(0, CGFloat(source.points) / CGFloat(source.maximum)))
            let segmentSweep = fullSweep * source.weight
            let segment = CosignFitChartSegment(
                id: index,
                startAngle: cursor + gap / 2,
                sweepAngle: max(0, segmentSweep - gap),
                progress: completion,
                color: source.color,
                available: source.available
            )
            cursor += segmentSweep
            return segment
        }
    }

    var body: some View {
        ZStack {
            Canvas { context, canvasSize in
                let center = CGPoint(x: canvasSize.width / 2, y: canvasSize.height / 2)
                let radius = max(0, min(canvasSize.width, canvasSize.height) * 0.39)
                let guide = isDark ? CosignTheme.darkSoftBorder : CosignTheme.softBorder

                // The expanded breakdown chart gets a quiet 0–100 point scale.
                // Keep the compact list chart clear of tiny marks.
                if size >= 72 {
                    for tick in 0..<10 {
                        let angle = -CGFloat.pi / 2 + 2 * CGFloat.pi * CGFloat(tick) / 10
                        let major = tick == 0 || tick == 5
                        let inner = radius + lineWidth * (major ? 0.88 : 0.98)
                        let outer = radius + lineWidth * (major ? 1.32 : 1.18)
                        let tickPath = Path { path in
                            path.move(to: CGPoint(
                                x: center.x + cos(angle) * inner,
                                y: center.y + sin(angle) * inner
                            ))
                            path.addLine(to: CGPoint(
                                x: center.x + cos(angle) * outer,
                                y: center.y + sin(angle) * outer
                            ))
                        }
                        context.stroke(
                            tickPath,
                            with: .color(guide.opacity(major ? 0.9 : 0.5)),
                            style: StrokeStyle(
                                lineWidth: major ? max(1, lineWidth * 0.2) : max(0.7, lineWidth * 0.12),
                                lineCap: .round
                            )
                        )
                    }
                }

                for segment in segments {
                    let trackPath = Path { path in
                        path.addArc(
                            center: center,
                            radius: radius,
                            startAngle: .radians(Double(segment.startAngle)),
                            endAngle: .radians(Double(segment.startAngle + segment.sweepAngle)),
                            clockwise: true
                        )
                    }
                    context.stroke(
                        trackPath,
                        with: .color(segment.available
                            ? segment.color.opacity(isDark ? 0.34 : 0.26)
                            : guide.opacity(0.95)),
                        style: StrokeStyle(
                            lineWidth: lineWidth,
                            // Keep contribution strokes inside their weighted sectors; endpoint
                            // markers still show where earned points stop.
                            lineCap: .butt,
                            dash: segment.available ? [] : [max(1, lineWidth * 0.75), max(1, lineWidth * 0.8)]
                        )
                    )

                    guard segment.available, segment.progress > 0 else { continue }
                    let earnedSweep = segment.sweepAngle * segment.progress
                    let earnedPath = Path { path in
                        path.addArc(
                            center: center,
                            radius: radius,
                            startAngle: .radians(Double(segment.startAngle)),
                            endAngle: .radians(Double(segment.startAngle + earnedSweep)),
                            clockwise: true
                        )
                    }
                    context.stroke(
                        earnedPath,
                        with: .color(segment.color),
                        style: StrokeStyle(lineWidth: lineWidth, lineCap: .butt)
                    )
                    let endAngle = segment.startAngle + earnedSweep
                    let endpoint = CGPoint(
                        x: center.x + cos(endAngle) * radius,
                        y: center.y + sin(endAngle) * radius
                    )
                    let markerSize = max(2.8, lineWidth * 1.05)
                    let marker = Path(ellipseIn: CGRect(
                        x: endpoint.x - markerSize / 2,
                        y: endpoint.y - markerSize / 2,
                        width: markerSize,
                        height: markerSize
                    ))
                    context.fill(marker, with: .color(segment.color))
                    context.stroke(
                        marker,
                        with: .color(isDark ? CosignTheme.darkSurface : .white),
                        lineWidth: max(0.8, lineWidth * 0.18)
                    )
                }
            }

            Group {
                if isDark {
                    Circle().fill(CosignTheme.darkSurface)
                } else {
                    Circle().fill(CosignTheme.contentGlassWash)
                }
            }
                .frame(width: size * 0.52, height: size * 0.52)
                .overlay {
                    let centerBorderWidth = max(0.7, lineWidth * 0.17)
                    if isDark {
                        Circle().strokeBorder(
                            CosignTheme.darkSoftBorder.opacity(0.88),
                            lineWidth: centerBorderWidth
                        )
                    } else {
                        Circle().strokeBorder(
                            CosignTheme.contentGlassBorder,
                            lineWidth: centerBorderWidth
                        )
                    }
                }

            VStack(spacing: -1) {
                Text(total.map { String($0) } ?? "—")
                    .font(.system(size: size * 0.28, weight: .bold, design: .rounded).monospacedDigit())
                Text(total == nil ? "N/A" : "/100")
                    .font(.system(size: max(8, size * 0.11), weight: .bold, design: .rounded))
                    .tracking(max(0.2, size * 0.005))
                    .foregroundStyle(isDark ? CosignTheme.darkMuted : CosignTheme.muted)
            }
            .foregroundStyle(isDark ? CosignTheme.darkInk : CosignTheme.ink)
            .monospacedDigit()
            .minimumScaleFactor(0.75)
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}
