import SwiftUI

// REF-045 preview: one room per campaign and private accepted-deal
// conversations are grouped by category and campaign.
struct BrandPrivateInboxView: View {
    let workspaceID: UUID
    let brandName: String
    let onOpenDesk: (() -> Void)? = nil
    let onOpenCampaigns: (() -> Void)? = nil
    let onOpenCreators: (() -> Void)? = nil
    let onOpenContracts: (() -> Void)? = nil

    init(
        workspaceID: UUID,
        brandName: String,
        onOpenDesk: (() -> Void)? = nil,
        onOpenCampaigns: (() -> Void)? = nil,
        onOpenCreators: (() -> Void)? = nil,
        onOpenContracts: (() -> Void)? = nil
    ) {
        self.workspaceID = workspaceID
        self.brandName = brandName
        self.onOpenDesk = onOpenDesk
        self.onOpenCampaigns = onOpenCampaigns
        self.onOpenCreators = onOpenCreators
        self.onOpenContracts = onOpenContracts
    }

    @Environment(\.colorScheme) private var colorScheme
    @State private var rows: [BrandPrivateInboxRow] = []
    @State private var rooms: [BrandCampaignSummary] = []
    @State private var roomCursor: BrandCampaignCursor?
    @State private var cursor: BrandInboxCursor?
    @State private var loading = true
    @State private var failed = false
    @State private var loadingMore = false
    @State private var moreFailed = false
    @State private var loadingMoreRooms = false
    @State private var roomsMoreFailed = false
    @State private var generation = 0

    private var dark: Bool { colorScheme == .dark }
    private var ink: Color { dark ? CosignTheme.darkInk : CosignTheme.ink }
    private var muted: Color { dark ? CosignTheme.darkMuted : CosignTheme.muted }
    private var surface: Color { dark ? CosignTheme.darkSurface : .white }
    private var roomReady: Bool {
        let flag = Bundle.main.object(forInfoDictionaryKey: "COSIGN_ENABLE_CAMPAIGN_ROOM_PREVIEW")
        return flag as? String == "YES" || flag as? Bool == true
    }
    private var contractsReady: Bool {
        let contracts = Bundle.main.object(forInfoDictionaryKey: "COSIGN_ENABLE_BRAND_CONTRACTS_PREVIEW")
        let campaigns = Bundle.main.object(forInfoDictionaryKey: "COSIGN_ENABLE_BRAND_CAMPAIGNS_PREVIEW")
        let inbox = Bundle.main.object(forInfoDictionaryKey: "COSIGN_ENABLE_BRAND_INBOX_PREVIEW")
        return (contracts as? String == "YES" || contracts as? Bool == true) &&
            (campaigns as? String == "YES" || campaigns as? Bool == true) &&
            (inbox as? String == "YES" || inbox as? Bool == true)
    }
    private var notificationsReady: Bool {
        let flag = Bundle.main.object(forInfoDictionaryKey: "COSIGN_ENABLE_NOTIFICATIONS_PREVIEW")
        let inbox = Bundle.main.object(forInfoDictionaryKey: "COSIGN_ENABLE_BRAND_INBOX_PREVIEW")
        let applicants = Bundle.main.object(
            forInfoDictionaryKey: "COSIGN_ENABLE_BRAND_APPLICANT_DEEPLINK_PREVIEW"
        )
        return (flag as? String == "YES" || flag as? Bool == true) &&
            (inbox as? String == "YES" || inbox as? Bool == true) &&
            (applicants as? String == "YES" || applicants as? Bool == true) &&
            roomReady
    }

    var body: some View {
        ZStack {
            (dark ? CosignTheme.darkCanvas : CosignTheme.canvas).ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    HStack {
                        Image("CosignWordmark")
                            .renderingMode(dark ? .template : .original)
                            .resizable().scaledToFit().frame(width: 126)
                            .foregroundStyle(ink)
                            .accessibilityLabel("Cosign")
                        Spacer()
                        if notificationsReady {
                            InAppNotificationBellLink(role: .brand)
                                .foregroundStyle(ink)
                        }
                        Text(brandName).font(.caption.weight(.semibold))
                            .foregroundStyle(muted).lineLimit(1)
                    }
                    .frame(height: 44)
                    Text("Inbox")
                        .font(.system(size: 30, weight: .bold))
                        .foregroundStyle(ink)
                        .accessibilityAddTraits(.isHeader)
                        .padding(.top, 26)
                    Text(roomReady ? "Campaign rooms and private conversations for your deals." :
                         "Private conversations for your campaign deals.")
                        .font(.subheadline).foregroundStyle(muted)
                        .padding(.top, 7)
                    content.padding(.top, 22)
                }
                .frame(maxWidth: 620, alignment: .leading)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 18)
                .padding(.top, 20)
                .padding(.bottom, 35)
            }
            .scrollIndicators(.hidden)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { navigationBar }
        .navigationTitle("Inbox")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .task(id: workspaceID) { await refresh() }
    }

    private var navigationBar: some View {
        HStack(spacing: 2) {
            if let onOpenDesk {
                Button(action: onOpenDesk) { navItem("Desk", icon: "house") }
                    .buttonStyle(.plain)
            } else { navItem("Desk", icon: "house", disabled: true) }
            navigationItem("Campaigns", icon: "rectangle.stack",
                           ready: flag("COSIGN_ENABLE_BRAND_CAMPAIGNS_PREVIEW"),
                           action: onOpenCampaigns) {
                BrandCampaignsView(workspaceID: workspaceID, brandName: brandName)
            }
            navigationItem("Creators", icon: "person.2",
                           ready: flag("COSIGN_ENABLE_BRAND_CREATORS_PREVIEW"),
                           action: onOpenCreators) {
                BrandCreatorDiscoveryView(workspaceID: workspaceID, brandName: brandName)
            }
            if let onOpenContracts {
                Button(action: onOpenContracts) { navItem("Contracts", icon: "doc.text") }
                    .buttonStyle(.plain)
            } else if contractsReady {
                NavigationLink {
                    BrandContractsView(workspaceID: workspaceID, brandName: brandName)
                } label: { navItem("Contracts", icon: "doc.text") }
                    .buttonStyle(.plain)
            } else { navItem("Contracts", icon: "doc.text", disabled: true) }
            navItem("Inbox", icon: "tray", selected: true)
        }
        .padding(6).background(surface, in: RoundedRectangle(cornerRadius: 21))
        .overlay(RoundedRectangle(cornerRadius: 21).strokeBorder(
            dark ? Color.white.opacity(0.1) : CosignTheme.lavenderWash, lineWidth: 1
        ))
        .padding(.horizontal, 10).padding(.bottom, 7)
    }

    @ViewBuilder private func navigationItem<Destination: View>(
        _ title: String, icon: String, ready: Bool, action: (() -> Void)?,
        @ViewBuilder destination: () -> Destination
    ) -> some View {
        if let action {
            Button(action: action) { navItem(title, icon: icon) }.buttonStyle(.plain)
        } else if ready {
            NavigationLink(destination: destination()) {
                navItem(title, icon: icon)
            }.buttonStyle(.plain)
        } else {
            navItem(title, icon: icon, disabled: true)
        }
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
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityHint(disabled ? "Not available yet" : "")
    }

    private func flag(_ key: String) -> Bool {
        let value = Bundle.main.object(forInfoDictionaryKey: key)
        return value as? String == "YES" || value as? Bool == true
    }

    @ViewBuilder private var content: some View {
        if loading {
            statePanel("Loading conversations…")
        } else if failed {
            VStack(spacing: 13) {
                statePanel("Your conversations couldn't load.")
                Button("Try again") { Task { await refresh() } }
                    .buttonStyle(.borderedProminent)
                    .tint(CosignTheme.purple)
            }
        } else {
            VStack(alignment: .leading, spacing: 24) {
                if rows.isEmpty && rooms.isEmpty {
                    statePanel("No conversations yet. Private conversations appear after an application is accepted or your team reaches out.")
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
                if roomReady && roomCursor != nil {
                    Button(loadingMoreRooms ? "Loading rooms…" :
                           roomsMoreFailed ? "Retry loading rooms" :
                           "Load more campaign rooms") {
                        Task { await loadMoreRooms() }
                    }
                    .disabled(loadingMoreRooms)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(CosignTheme.purple)
                    .frame(maxWidth: .infinity, minHeight: 48)
                    .background(surface, in: Capsule())
                }
            }
        }
    }

    @ViewBuilder private func categorySection(
        _ kind: CosignCampaignType, _ label: String
    ) -> some View {
        let entries = rows.filter { $0.campaign_type == kind }
        let kindRooms = roomReady ? rooms.filter { $0.campaign_type == kind } : []
        if !entries.isEmpty || !kindRooms.isEmpty {
            let campaignIDs = entries.reduce(into: kindRooms.map(\.campaign_id)) { result, row in
                if !result.contains(row.campaign_id) {
                    result.append(row.campaign_id)
                }
            }
            VStack(alignment: .leading, spacing: 14) {
                Text(label).font(.headline).foregroundStyle(ink)
                    .accessibilityAddTraits(.isHeader)
                ForEach(campaignIDs, id: \.self) { campaignID in
                    VStack(alignment: .leading, spacing: 9) {
                        Text(kindRooms.first(where: {
                            $0.campaign_id == campaignID
                        })?.title ?? entries.first(where: {
                            $0.campaign_id == campaignID
                        })?.campaign_title ?? "Campaign")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(muted)
                        if roomReady {
                            NavigationLink {
                                CampaignRoomView(
                                    campaignID: campaignID,
                                    workspaceID: workspaceID,
                                    dealID: nil
                                )
                            } label: {
                                HStack(spacing: 12) {
                                    Image(systemName: "number")
                                        .foregroundStyle(accent(kind))
                                        .frame(width: 42, height: 42)
                                        .background(accent(kind).opacity(0.13),
                                                    in: RoundedRectangle(cornerRadius: 13))
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text("Announcements & Main chat")
                                            .font(.subheadline.weight(.semibold))
                                            .foregroundStyle(ink)
                                        Text("Brief and shared campaign conversation")
                                            .font(.caption).foregroundStyle(muted)
                                    }
                                    Spacer()
                                }
                                .padding(14)
                                .background(surface, in: RoundedRectangle(cornerRadius: 16))
                            }
                            .buttonStyle(.plain)
                        }
                        ForEach(entries.filter { $0.campaign_id == campaignID }) {
                            row in conversationRow(row, kind: kind)
                        }
                    }
                }
            }
        }
    }

    private func conversationRow(
        _ row: BrandPrivateInboxRow, kind: CosignCampaignType
    ) -> some View {
        NavigationLink {
            DealConversationView(
                dealID: row.deal_id,
                counterpartyName: row.creator_display_name,
                campaignTitle: row.campaign_title ?? "Campaign",
                deliverablesRole: .brand
            )
        } label: {
            HStack(spacing: 12) {
                Text(String(row.creator_display_name.prefix(1)).uppercased())
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(accent(kind))
                    .frame(width: 42, height: 42)
                    .background(accent(kind).opacity(0.13),
                                in: RoundedRectangle(cornerRadius: 13))
                VStack(alignment: .leading, spacing: 4) {
                    Text(row.creator_display_name)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(ink).lineLimit(1)
                    Text(row.deal_origin == .brandOutreach
                         ? "Outreach sent" : "Application accepted")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(accent(kind))
                    Text(row.last_message_preview.map {
                        (row.last_message_sender_role == .brand ? "Brand: " : "") + $0
                    } ?? "Start your private conversation")
                        .font(.caption).foregroundStyle(muted)
                        .lineLimit(1)
                }
                Spacer(minLength: 3)
                Text(dateLabel(row.activity_at))
                    .font(.caption2).foregroundStyle(muted)
                    .lineLimit(1)
            }
            .padding(14)
            .background(surface, in: RoundedRectangle(cornerRadius: 16))
            .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(
                dark ? Color.white.opacity(0.1) : CosignTheme.lavenderWash,
                lineWidth: 1
            ))
        }
        .buttonStyle(.plain)
    }

    private func accent(_ kind: CosignCampaignType) -> Color {
        switch kind {
        case .tiktokShop: CosignTheme.purple
        case .ugc: Color(red: 0.61, green: 0.28, blue: 0.49)
        case .metaAds: Color(red: 0.21, green: 0.42, blue: 0.53)
        }
    }

    private func statePanel(_ text: String) -> some View {
        Text(text).font(.subheadline).foregroundStyle(muted)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity, minHeight: 145)
            .padding(.horizontal, 15)
            .background(surface, in: RoundedRectangle(cornerRadius: 18))
    }

    @MainActor private func refresh() async {
        generation += 1
        let request = generation
        loading = true
        failed = false
        do {
            let page = try await BrandPrivateInboxService.list(
                workspaceID: workspaceID
            )
            let roomPage = roomReady ? try await BrandCampaignSummariesService.list(
                workspaceID: workspaceID
            ) : nil
            guard request == generation else { return }
            rows = page.conversations
            cursor = page.nextCursor
            rooms = roomPage?.campaigns ?? []
            roomCursor = roomPage?.nextCursor
            loading = false
        } catch {
            guard request == generation else { return }
            failed = true
            loading = false
        }
    }

    @MainActor private func loadMoreRooms() async {
        guard let roomCursor, !loadingMoreRooms else { return }
        let request = generation
        loadingMoreRooms = true
        roomsMoreFailed = false
        do {
            let page = try await BrandCampaignSummariesService.list(
                workspaceID: workspaceID, before: roomCursor
            )
            guard request == generation else { return }
            let seen = Set(rooms.map(\.campaign_id))
            rooms += page.campaigns.filter { !seen.contains($0.campaign_id) }
            self.roomCursor = page.nextCursor
        } catch {
            if request == generation { roomsMoreFailed = true }
        }
        if request == generation { loadingMoreRooms = false }
    }

    @MainActor private func loadMore() async {
        guard let cursor, !loadingMore else { return }
        let request = generation
        loadingMore = true
        moreFailed = false
        do {
            let page = try await BrandPrivateInboxService.list(
                workspaceID: workspaceID, before: cursor
            )
            guard request == generation else { return }
            let seen = Set(rows.map(\.deal_id))
            rows += page.conversations.filter { !seen.contains($0.deal_id) }
            self.cursor = page.nextCursor
        } catch {
            if request == generation { moreFailed = true }
        }
        if request == generation { loadingMore = false }
    }

    private func dateLabel(_ value: String) -> String {
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let date = fractional.date(from: value) ??
            ISO8601DateFormatter().date(from: value)
        return date?.formatted(date: .abbreviated, time: .omitted) ?? value
    }
}
