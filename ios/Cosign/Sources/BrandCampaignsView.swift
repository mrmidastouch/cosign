import SwiftUI
import Supabase

private struct BrandCampaignCreateAttempt {
    let kind: CosignCampaignType
    let requestID: UUID
}

// REF-039/040/057/060 Brand Campaigns preview. Release routing waits for
// real-account verification and screenshot parity review.
struct BrandCampaignsView: View {
    let workspaceID: UUID
    let brandName: String
    let onOpenDesk: (() -> Void)?
    let onOpenCreators: (() -> Void)?
    let onOpenContracts: (() -> Void)?
    let onOpenInbox: (() -> Void)?

    init(
        workspaceID: UUID,
        brandName: String,
        onOpenDesk: (() -> Void)? = nil,
        onOpenCreators: (() -> Void)? = nil,
        onOpenContracts: (() -> Void)? = nil,
        onOpenInbox: (() -> Void)? = nil
    ) {
        self.workspaceID = workspaceID
        self.brandName = brandName
        self.onOpenDesk = onOpenDesk
        self.onOpenCreators = onOpenCreators
        self.onOpenContracts = onOpenContracts
        self.onOpenInbox = onOpenInbox
    }

    @Environment(\.colorScheme) private var colorScheme
    @State private var campaigns: [BrandCampaignSummary] = []
    @State private var cursor: BrandCampaignCursor?
    @State private var loading = true
    @State private var failed = false
    @State private var loadingMore = false
    @State private var moreFailed = false
    @State private var generation = 0
    @State private var selected: BrandCampaignSummary?
    @State private var editingCampaignID: UUID?
    @State private var reviewingCampaignID: UUID?
    @State private var createdCampaignID: UUID?
    @State private var pendingCreate: BrandCampaignCreateAttempt?
    @State private var creating = false
    @State private var createError: String?

    private var dark: Bool { colorScheme == .dark }
    private var ink: Color { dark ? CosignTheme.darkInk : CosignTheme.ink }
    private var muted: Color { dark ? CosignTheme.darkMuted : CosignTheme.muted }
    private var surface: Color { dark ? CosignTheme.darkSurface : .white }
    private var inboxReady: Bool {
        let flag = Bundle.main.object(forInfoDictionaryKey: "COSIGN_ENABLE_BRAND_INBOX_PREVIEW")
        return flag as? String == "YES" || flag as? Bool == true
    }
    private var creatorDiscoveryReady: Bool {
        let flag = Bundle.main.object(forInfoDictionaryKey: "COSIGN_ENABLE_BRAND_CREATORS_PREVIEW")
        return flag as? String == "YES" || flag as? Bool == true
    }
    private var contractsReady: Bool {
        let flag = Bundle.main.object(forInfoDictionaryKey: "COSIGN_ENABLE_BRAND_CONTRACTS_PREVIEW")
        return (flag as? String == "YES" || flag as? Bool == true) && inboxReady
    }

    var body: some View {
        NavigationStack {
            ZStack {
                (dark ? CosignTheme.darkCanvas : CosignTheme.canvas).ignoresSafeArea()
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        header
                        Text("Campaigns")
                            .font(.system(size: 30, weight: .bold))
                            .tracking(-0.9)
                            .foregroundStyle(ink)
                            .accessibilityAddTraits(.isHeader)
                            .padding(.top, 26)
                        Text("Manage your TikTok Shop, UGC, and Meta Ads listings.")
                            .font(.subheadline).foregroundStyle(muted)
                            .padding(.top, 7)
                        createControls.padding(.top, 19)
                        content.padding(.top, 22)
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
            .navigationDestination(item: $createdCampaignID) { id in
                BrandCampaignDraftEditorView(campaignID: id, workspaceID: workspaceID) {
                    Task { await refresh() }
                }
            }
        }
        .sheet(item: $selected) { summary in
            summarySheet(summary)
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
                .presentationCornerRadius(26)
        }
        .task(id: workspaceID) { await refresh() }
    }

    private var header: some View {
        HStack {
            Image("CosignWordmark")
                .renderingMode(dark ? .template : .original)
                .resizable().scaledToFit().frame(width: 126)
                .foregroundStyle(ink)
                .accessibilityLabel("Cosign")
            Spacer()
            Text(brandName)
                .font(.caption.weight(.semibold)).foregroundStyle(muted)
                .lineLimit(1)
        }
        .frame(height: 44)
    }

    private var createControls: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text("New campaign draft").font(.footnote.weight(.semibold))
                .foregroundStyle(ink)
            ViewThatFits(in: .horizontal) {
                createButtons
                VStack(alignment: .leading, spacing: 8) {
                    createButton(.tiktokShop, "TikTok Shop")
                    createButton(.ugc, "UGC")
                    createButton(.metaAds, "Meta Ads")
                }
            }
            if let createError {
                Text(createError).font(.footnote).foregroundStyle(.red)
            }
            if pendingCreate != nil {
                Button(creating ? "Checking creation…" : "Retry original creation") {
                    Task { await sendCreate() }
                }
                .disabled(creating)
                .buttonStyle(.bordered)
                .frame(minHeight: 44)
            }
        }
    }

    private var createButtons: some View {
        HStack(spacing: 8) {
            createButton(.tiktokShop, "TikTok Shop")
            createButton(.ugc, "UGC")
            createButton(.metaAds, "Meta Ads")
        }
    }

    private func createButton(_ kind: CosignCampaignType, _ label: String) -> some View {
        Button("New \(label)") { Task { await beginCreate(kind) } }
            .disabled(creating || pendingCreate != nil)
            .font(.caption.weight(.semibold))
            .foregroundStyle(CosignTheme.purple)
            .padding(.horizontal, 9)
            .frame(minHeight: 44)
            .background(surface, in: Capsule())
    }

    @ViewBuilder private var content: some View {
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
        } else {
            VStack(alignment: .leading, spacing: 24) {
                if cursor == nil {
                    let count = activePublicCategoryCount
                    Text(count == 3 ? "All categories filled" :
                         "\(count) of 3 public categories active")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity, minHeight: 51)
                        .background(CosignTheme.purple, in: Capsule())
                }
                if campaigns.isEmpty {
                    statePanel("No campaigns yet.")
                }
                categorySection(.tiktokShop, "TikTok Shop")
                categorySection(.ugc, "UGC")
                categorySection(.metaAds, "Meta Ads")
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
                }
            }
        }
    }

    @ViewBuilder private func categorySection(
        _ kind: CosignCampaignType, _ title: String
    ) -> some View {
        let entries = campaigns.filter { $0.campaign_type == kind }
        if !entries.isEmpty {
            VStack(alignment: .leading, spacing: 11) {
                Text(title).font(.headline).foregroundStyle(ink)
                    .accessibilityAddTraits(.isHeader)
                ForEach(entries) { summary in campaignCard(summary, kind: kind) }
            }
        }
    }

    private func campaignCard(
        _ summary: BrandCampaignSummary, kind: CosignCampaignType
    ) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(summary.visibility == .inviteOnly ? "Invite-only" : kindLabel(kind))
                Spacer()
                Text(stateLabel(summary.campaign_state))
            }
            .font(.caption2.weight(.bold))
            .foregroundStyle(accent(kind))
            .padding(.horizontal, 16).padding(.vertical, 11)
            .background(accent(kind).opacity(0.12))

            VStack(alignment: .leading, spacing: 8) {
                Text(nonempty(summary.title) ?? "Untitled draft")
                    .font(.title3.weight(.bold)).foregroundStyle(ink)
                if let published = summary.published_version,
                   summary.latest_version > published {
                    Text(draftNote(summary))
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(CosignTheme.purple)
                }
                Text(compensation(summary))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(ink)
                if let deliverables = nonempty(summary.deliverables_summary) {
                    Text(deliverables)
                        .font(.footnote).foregroundStyle(muted)
                }
                Divider().padding(.top, 4)
                HStack(spacing: 11) {
                    Text("\(summary.applicant_count) applicants")
                    Text("\(summary.pending_review_count) to review")
                    Spacer(minLength: 4)
                    Button("Manage") { selected = summary }
                        .font(.footnote.weight(.bold))
                        .foregroundStyle(CosignTheme.purple)
                        .frame(minHeight: 44)
                }
                .font(.caption).foregroundStyle(muted)
            }
            .padding(16)
        }
        .background(surface, in: RoundedRectangle(cornerRadius: 18))
        .clipShape(RoundedRectangle(cornerRadius: 18))
        .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(
            dark ? Color.white.opacity(0.1) : CosignTheme.lavenderWash,
            lineWidth: 1
        ))
    }

    private func summarySheet(_ summary: BrandCampaignSummary) -> some View {
        NavigationStack {
            ZStack {
                surface.ignoresSafeArea()
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        HStack {
                            Spacer()
                            Button { selected = nil } label: {
                                Image(systemName: "xmark")
                                    .font(.subheadline.weight(.bold))
                                    .foregroundStyle(muted)
                                    .frame(width: 44, height: 44)
                                    .background(CosignTheme.lavenderWash, in: Circle())
                            }
                            .accessibilityLabel("Close campaign summary")
                        }
                        Text(kindLabel(summary.campaign_type))
                            .font(.caption.weight(.bold))
                            .foregroundStyle(CosignTheme.purple)
                        Text(nonempty(summary.title) ?? "Untitled draft")
                            .font(.largeTitle.weight(.bold))
                            .foregroundStyle(ink)
                            .accessibilityAddTraits(.isHeader)
                        Text(compensation(summary))
                            .font(.headline).foregroundStyle(ink)
                        HStack(spacing: 8) {
                            tile(stateLabel(summary.campaign_state), "Listing")
                            tile("\(summary.applicant_count)", "Applicants")
                            tile("\(summary.pending_review_count)", "To review")
                        }
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Deliverables").font(.headline).foregroundStyle(ink)
                            Text(nonempty(summary.deliverables_summary) ??
                                 "Not set in this draft.")
                                .font(.subheadline).foregroundStyle(muted)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(16)
                        .background(surface, in: RoundedRectangle(cornerRadius: 16))
                        .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(
                            CosignTheme.lavenderWash, lineWidth: 1
                        ))
                        if summary.published_version == nil {
                            Text("Applicants will appear after this campaign is published.")
                                .font(.footnote).foregroundStyle(muted)
                        }
                        HStack(spacing: 10) {
                            Button("Edit listing") { editingCampaignID = summary.campaign_id }
                            Button("See applicants") {
                                reviewingCampaignID = summary.campaign_id
                            }
                            .disabled(summary.published_version == nil)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(CosignTheme.purple)
                        .frame(maxWidth: .infinity)
                    }
                    .frame(maxWidth: 620, alignment: .leading)
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, 18)
                    .padding(.top, 20)
                    .padding(.bottom, 30)
                }
            }
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(item: $editingCampaignID) { id in
                BrandCampaignDraftEditorView(campaignID: id, workspaceID: workspaceID) {
                    Task { await refresh() }
                }
            }
            .navigationDestination(item: $reviewingCampaignID) { id in
                BrandApplicantsView(
                    campaignID: id,
                    version: summary.published_version ?? 0,
                    title: summary.title ?? "Untitled campaign",
                    kind: summary.campaign_type
                )
            }
        }
    }

    private func tile(_ value: String, _ label: String) -> some View {
        VStack(spacing: 4) {
            Text(value).font(.subheadline.weight(.bold)).foregroundStyle(ink)
            Text(label).font(.caption2).foregroundStyle(muted)
        }
        .frame(maxWidth: .infinity, minHeight: 70)
        .background(surface, in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(
            CosignTheme.lavenderWash, lineWidth: 1
        ))
    }

    private func statePanel(_ message: String) -> some View {
        Text(message)
            .font(.subheadline).foregroundStyle(muted)
            .frame(maxWidth: .infinity, minHeight: 145)
            .background(surface, in: RoundedRectangle(cornerRadius: 18))
    }

    private var activePublicCategoryCount: Int {
        Set(campaigns.filter { $0.visibility == .public &&
            ($0.campaign_state == .published || $0.campaign_state == .paused)
        }.map(\.campaign_type)).count
    }

    private func kindLabel(_ kind: CosignCampaignType) -> String {
        switch kind {
        case .tiktokShop: "TikTok Shop"
        case .ugc: "UGC"
        case .metaAds: "Meta Ads"
        }
    }

    private func accent(_ kind: CosignCampaignType) -> Color {
        switch kind {
        case .tiktokShop: CosignTheme.purple
        case .ugc: Color(red: 0.61, green: 0.28, blue: 0.49)
        case .metaAds: Color(red: 0.21, green: 0.42, blue: 0.53)
        }
    }

    private func stateLabel(_ state: BrandCampaignState) -> String {
        switch state {
        case .draft: "Draft"
        case .pendingChecks: "Pending checks"
        case .published: "Published"
        case .paused: "Paused"
        case .filledOrClosed: "Filled or closed"
        case .archived: "Archived"
        case .removed: "Removed"
        }
    }

    private func nonempty(_ value: String?) -> String? {
        guard let value = value?.trimmingCharacters(in: .whitespacesAndNewlines),
              !value.isEmpty else { return nil }
        return value
    }

    private func draftNote(_ summary: BrandCampaignSummary) -> String {
        if let draftTitle = nonempty(summary.latest_draft_title),
           draftTitle != summary.title {
            return "Unpublished changes saved: \(draftTitle)"
        }
        return "Unpublished changes saved"
    }

    private func compensation(_ summary: BrandCampaignSummary) -> String {
        var parts: [String] = []
        if let minor = summary.flat_pay_minor, minor >= 0,
           let currency = summary.currency_code, currency.count == 3 {
            let formatter = NumberFormatter()
            formatter.numberStyle = .currency
            formatter.currencyCode = currency
            let divisor = pow(10.0, Double(formatter.maximumFractionDigits))
            if let amount = formatter.string(from: NSNumber(value: Double(minor) / divisor)) {
                parts.append("\(amount) flat")
            }
        }
        for value in [summary.commission_terms, summary.product_terms,
                      summary.reimbursement_terms] {
            if let value = nonempty(value) { parts.append(value) }
        }
        return parts.isEmpty ? "Compensation not set" : parts.joined(separator: " · ")
    }

    private var navigationBar: some View {
        HStack(spacing: 2) {
            if let onOpenDesk {
                Button(action: onOpenDesk) { navItem("Desk", icon: "house") }
                    .buttonStyle(.plain)
            } else { navItem("Desk", icon: "house", disabled: true) }
            navItem("Campaigns", icon: "rectangle.stack", selected: true)
            if let onOpenCreators {
                Button(action: onOpenCreators) { navItem("Creators", icon: "person.2") }
                    .buttonStyle(.plain)
            } else if creatorDiscoveryReady {
                NavigationLink {
                    BrandCreatorDiscoveryView(
                        workspaceID: workspaceID, brandName: brandName
                    )
                } label: {
                    navItem("Creators", icon: "person.2")
                }
                .buttonStyle(.plain)
            } else {
                navItem("Creators", icon: "person.2", disabled: true)
            }
            if let onOpenContracts {
                Button(action: onOpenContracts) { navItem("Contracts", icon: "doc.text") }
                    .buttonStyle(.plain)
            } else if contractsReady {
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
            } else if inboxReady {
                NavigationLink {
                    BrandPrivateInboxView(
                        workspaceID: workspaceID, brandName: brandName
                    )
                } label: {
                    navItem("Inbox", icon: "tray")
                }
                .buttonStyle(.plain)
            } else {
                navItem("Inbox", icon: "tray", disabled: true)
            }
        }
        .padding(6)
        .background(surface, in: RoundedRectangle(cornerRadius: 21))
        .overlay(RoundedRectangle(cornerRadius: 21).strokeBorder(
            CosignTheme.lavenderWash, lineWidth: 1
        ))
        .padding(.horizontal, 10)
        .padding(.bottom, 8)
    }

    private func navItem(
        _ title: String, icon: String, selected: Bool = false, disabled: Bool = false
    ) -> some View {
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

    @MainActor private func refresh() async {
        generation += 1
        let request = generation
        loading = true
        failed = false
        moreFailed = false
        campaigns = []
        cursor = nil
        do {
            let page = try await BrandCampaignSummariesService.list(workspaceID: workspaceID)
            guard !Task.isCancelled, request == generation else { return }
            campaigns = page.campaigns
            cursor = page.nextCursor
            loading = false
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
            let page = try await BrandCampaignSummariesService.list(
                workspaceID: workspaceID, before: cursor
            )
            guard !Task.isCancelled, request == generation else { return }
            let known = Set(campaigns.map(\.campaign_id))
            campaigns.append(contentsOf: page.campaigns.filter {
                !known.contains($0.campaign_id)
            })
            self.cursor = page.nextCursor
            loadingMore = false
        } catch {
            guard !Task.isCancelled, request == generation else { return }
            loadingMore = false
            moreFailed = true
        }
    }

    @MainActor private func beginCreate(_ kind: CosignCampaignType) async {
        guard !creating, pendingCreate == nil else { return }
        pendingCreate = BrandCampaignCreateAttempt(kind: kind, requestID: UUID())
        await sendCreate()
    }

    @MainActor private func sendCreate() async {
        guard let attempt = pendingCreate, !creating else { return }
        creating = true
        createError = nil
        do {
            let id = try await CampaignDraftService.create(
                workspaceID: workspaceID, kind: attempt.kind,
                visibility: .public, requestID: attempt.requestID
            )
            pendingCreate = nil
            createdCampaignID = id
            Task { await refresh() }
        } catch let error as PostgrestError {
            if ["22023", "23505", "42501", "28000"].contains(error.code) {
                pendingCreate = nil
                createError = "The server rejected this draft creation. Check your access and try again."
            } else {
                createError = "Creation may have succeeded. Retry the original request before creating another."
            }
        } catch {
            createError = "Creation may have succeeded. Retry the original request before creating another."
        }
        creating = false
    }
}
