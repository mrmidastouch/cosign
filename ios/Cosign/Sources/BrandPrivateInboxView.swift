import SwiftUI

// REF-045 preview: private accepted-deal conversations are grouped by
// campaign category and campaign. Rooms and announcements remain separate.
struct BrandPrivateInboxView: View {
    let workspaceID: UUID
    let brandName: String

    @Environment(\.colorScheme) private var colorScheme
    @State private var rows: [BrandPrivateInboxRow] = []
    @State private var cursor: BrandInboxCursor?
    @State private var loading = true
    @State private var failed = false
    @State private var loadingMore = false
    @State private var moreFailed = false
    @State private var generation = 0

    private var dark: Bool { colorScheme == .dark }
    private var ink: Color { dark ? CosignTheme.darkInk : CosignTheme.ink }
    private var muted: Color { dark ? CosignTheme.darkMuted : CosignTheme.muted }
    private var surface: Color { dark ? CosignTheme.darkSurface : .white }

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
                        Text(brandName).font(.caption.weight(.semibold))
                            .foregroundStyle(muted).lineLimit(1)
                    }
                    .frame(height: 42)
                    Text("Inbox")
                        .font(.system(size: 30, weight: .bold))
                        .foregroundStyle(ink)
                        .accessibilityAddTraits(.isHeader)
                        .padding(.top, 26)
                    Text("Private conversations from accepted campaign deals.")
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
        .navigationTitle("Inbox")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .task(id: workspaceID) { await refresh() }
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
                if rows.isEmpty {
                    statePanel("No private conversations yet. They appear here after an application is accepted.")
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
        _ kind: CosignCampaignType, _ label: String
    ) -> some View {
        let entries = rows.filter { $0.campaign_type == kind }
        if !entries.isEmpty {
            let campaignIDs = entries.reduce(into: [UUID]()) { result, row in
                if !result.contains(row.campaign_id) {
                    result.append(row.campaign_id)
                }
            }
            VStack(alignment: .leading, spacing: 14) {
                Text(label).font(.headline).foregroundStyle(ink)
                    .accessibilityAddTraits(.isHeader)
                ForEach(campaignIDs, id: \.self) { campaignID in
                    VStack(alignment: .leading, spacing: 9) {
                        Text(entries.first(where: {
                            $0.campaign_id == campaignID
                        })?.campaign_title ?? "Campaign")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(muted)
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
                campaignTitle: row.campaign_title ?? "Campaign"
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
            guard request == generation else { return }
            rows = page.conversations
            cursor = page.nextCursor
            loading = false
        } catch {
            guard request == generation else { return }
            failed = true
            loading = false
        }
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
