import SwiftUI
import StoreKit

// Reusable REF-015 Creator Deals preview. Release routing waits for the
// hosted reader migration, real Auth testing, and missing reference imagery.
struct CreatorDealsView: View {
    let onOpenDesk: (() -> Void)?
    let onOpenBoard: (() -> Void)?
    let onOpenTraining: (() -> Void)?

    init(onOpenDesk: (() -> Void)? = nil, onOpenBoard: (() -> Void)? = nil,
         onOpenTraining: (() -> Void)? = nil) {
        self.onOpenDesk = onOpenDesk
        self.onOpenBoard = onOpenBoard
        self.onOpenTraining = onOpenTraining
    }

    private struct DealItem: Identifiable {
        let card: CreatorDealCard
        var avatarURL: URL?
        var id: UUID { card.deal_id }
    }

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.requestReview) private var requestReview
    @State private var items: [DealItem] = []
    @State private var cursor: CreatorDealCursor?
    @State private var loading = true
    @State private var failed = false
    @State private var loadingMore = false
    @State private var moreFailed = false
    @State private var generation = 0
    @State private var contractsExpanded = false
    @State private var pastExpanded = false

    private var dark: Bool { colorScheme == .dark }
    private var ink: Color { dark ? CosignTheme.darkInk : CosignTheme.ink }
    private var muted: Color { dark ? CosignTheme.darkMuted : CosignTheme.muted }
    private var surface: Color { dark ? CosignTheme.darkSurface : .white }
    private var chatReady: Bool {
        let flag = Bundle.main.object(forInfoDictionaryKey: "COSIGN_ENABLE_DEAL_CHAT_PREVIEW")
        return flag as? String == "YES" || flag as? Bool == true
    }
    private var roomReady: Bool {
        let flag = Bundle.main.object(forInfoDictionaryKey: "COSIGN_ENABLE_CREATOR_ROOM_PREVIEW")
        return flag as? String == "YES" || flag as? Bool == true
    }
    private var notificationsReady: Bool {
        let flag = Bundle.main.object(forInfoDictionaryKey: "COSIGN_ENABLE_NOTIFICATIONS_PREVIEW")
        return (flag as? String == "YES" || flag as? Bool == true) &&
            chatReady && roomReady
    }
    private var workspaceReady: Bool {
        let flag = Bundle.main.object(forInfoDictionaryKey: "COSIGN_ENABLE_CREATOR_DEAL_WORKSPACE_PREVIEW")
        let dealsFlag = Bundle.main.object(forInfoDictionaryKey: "COSIGN_ENABLE_CREATOR_DEALS_PREVIEW")
        return (flag as? String == "YES" || flag as? Bool == true)
            && (dealsFlag as? String == "YES" || dealsFlag as? Bool == true)
    }

    var body: some View {
        NavigationStack {
            ZStack {
                (dark ? CosignTheme.darkCanvas : CosignTheme.canvas).ignoresSafeArea()
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        header
                        Text("My deals")
                            .font(.system(size: 32, weight: .bold))
                            .tracking(-0.8).foregroundStyle(ink)
                            .accessibilityAddTraits(.isHeader)
                            .padding(.top, 27)
                        results.padding(.top, 17)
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
            if notificationsReady {
                InAppNotificationBellLink(role: .creator)
                    .foregroundStyle(ink)
            }
            Text("Creator")
                .font(.caption.weight(.semibold)).foregroundStyle(muted)
        }
        .frame(height: 44)
    }

    @ViewBuilder private var results: some View {
        if loading {
            statePanel("Loading your deals…")
        } else if failed {
            VStack(spacing: 14) {
                statePanel("Your deals couldn't load.")
                Button("Try again") { Task { await refresh() } }
                    .buttonStyle(.borderedProminent)
                    .tint(CosignTheme.purple)
                    .frame(minHeight: 44)
            }
        } else if items.isEmpty {
            emptyState
        } else {
            LazyVStack(spacing: 12) {
                ForEach(items) { item in dealCard(item) }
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

    private var emptyState: some View {
        VStack(alignment: .leading, spacing: 9) {
            DisclosureGroup("Contracts", isExpanded: $contractsExpanded) {
                Text("No contracts to review yet.")
                    .font(.footnote).foregroundStyle(muted)
                    .padding(.top, 7)
            }
            .padding(15)
            .background(surface, in: RoundedRectangle(cornerRadius: 12))
            DisclosureGroup("Past deals", isExpanded: $pastExpanded) {
                Text("No completed deals yet.")
                    .font(.footnote).foregroundStyle(muted)
                    .padding(.top, 7)
            }
            .padding(15)
            .background(surface, in: RoundedRectangle(cornerRadius: 12))
            VStack(spacing: 8) {
                Text("No campaigns yet")
                    .font(.headline).foregroundStyle(ink)
                Text("Accepted campaigns will appear here.")
                    .font(.footnote).foregroundStyle(muted)
            }
            .frame(maxWidth: .infinity, minHeight: 310)
            .multilineTextAlignment(.center)
        }
    }

    private func statePanel(_ message: String) -> some View {
        Text(message).font(.subheadline).foregroundStyle(muted)
            .frame(maxWidth: .infinity, minHeight: 145)
            .background(surface, in: RoundedRectangle(cornerRadius: 18))
    }

    private func dealCard(_ item: DealItem) -> some View {
        let card = item.card
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                avatar(item)
                Text(card.brand_display_name)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(ink).lineLimit(1)
                Spacer(minLength: 5)
                Text(kindLabel(card.campaign_type))
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(CosignTheme.purple)
                    .padding(.horizontal, 9).padding(.vertical, 6)
                    .background(CosignTheme.lavenderWash, in: Capsule())
            }
            Text(card.title ?? "Campaign")
                .font(.title3.weight(.bold)).foregroundStyle(ink)
                .padding(.top, 15)
            Text(card.deal_origin == .brandOutreach
                 ? "Brand reached out" : stageLabel(card.deal_stage))
                .font(.footnote.weight(.semibold))
                .foregroundStyle(CosignTheme.purple)
                .padding(.top, 7)
            if card.deal_stage == .contractPending {
                Text("Commercial terms are being prepared. No contract has been sent.")
                    .font(.footnote).foregroundStyle(muted)
                    .padding(.top, 7)
            }
            if workspaceReady {
                NavigationLink {
                    CreatorDealWorkspaceView(dealID: card.deal_id)
                } label: {
                    Text("Continue work")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(CosignTheme.purple)
                        .frame(minHeight: 44)
                }
                .padding(.top, 7)
            }
            if chatReady {
                NavigationLink {
                DealConversationView(
                    dealID: card.deal_id,
                    counterpartyName: card.brand_display_name,
                    campaignTitle: card.title ?? "Campaign",
                    deliverablesRole: .creator
                )
                } label: {
                    Text("Open conversation")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(CosignTheme.purple)
                        .frame(minHeight: 44)
                }
                .padding(.top, 7)
            }
            if roomReady {
                NavigationLink {
                    CampaignRoomView(
                        campaignID: card.campaign_id,
                        workspaceID: nil,
                        dealID: card.deal_id
                    )
                } label: {
                    Text("Open campaign room")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(CosignTheme.purple)
                        .frame(minHeight: 44)
                }
                .padding(.top, 7)
            }
            Divider().padding(.top, 15)
            Text("\(card.deal_origin == .brandOutreach ? "Received" : "Accepted") \(dateLabel(card.accepted_at))")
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

    private func avatar(_ item: DealItem) -> some View {
        ZStack {
            Circle().fill(CosignTheme.lavenderWash)
            if let url = item.avatarURL {
                AsyncImage(url: url) { image in
                    image.resizable().scaledToFill()
                } placeholder: {
                    Text(String(item.card.brand_display_name.prefix(1)).uppercased())
                }
            } else {
                Text(String(item.card.brand_display_name.prefix(1)).uppercased())
            }
        }
        .frame(width: 36, height: 36).clipShape(Circle())
        .foregroundStyle(CosignTheme.purple)
        .accessibilityHidden(true)
    }

    private var navigationBar: some View {
        HStack(spacing: 0) {
            if let onOpenDesk {
                Button(action: onOpenDesk) { navItem("Desk", icon: "house") }
                    .buttonStyle(.plain)
            } else { navItem("Desk", icon: "house", disabled: true) }
            if let onOpenBoard {
                Button(action: onOpenBoard) { navItem("Board", icon: "rectangle.stack") }
                    .buttonStyle(.plain)
            } else { navItem("Board", icon: "rectangle.stack", disabled: true) }
            navItem("Community", icon: "person.2", disabled: true)
            navItem("Deals", icon: "briefcase", selected: true)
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
        .padding(.horizontal, 10).padding(.bottom, 5)
    }

    private func navItem(_ title: String, icon: String, selected: Bool = false,
                         disabled: Bool = false) -> some View {
        VStack(spacing: 4) {
            Image(systemName: icon).font(.system(size: 20))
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

    @MainActor private func refresh() async {
        generation += 1
        let request = generation
        loading = true
        failed = false
        loadingMore = false
        moreFailed = false
        items = []
        cursor = nil
        do {
            let page = try await CreatorDealsService.list()
            guard request == generation else { return }
            items = page.deals.map { DealItem(card: $0) }
            cursor = page.nextCursor
            loading = false
            await considerReviewRequest()
            await loadAvatars(for: page.deals, generation: request)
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
            let page = try await CreatorDealsService.list(before: cursor)
            guard request == generation else { return }
            let seen = Set(items.map(\.id))
            let fresh = page.deals.filter { !seen.contains($0.id) }
            items += fresh.map { DealItem(card: $0) }
            self.cursor = page.nextCursor
            loadingMore = false
            moreFailed = false
            await considerReviewRequest()
            await loadAvatars(for: fresh, generation: request)
        } catch {
            if request == generation {
                moreFailed = true
                loadingMore = false
            }
        }
    }

    @MainActor private func loadAvatars(
        for cards: [CreatorDealCard], generation request: Int
    ) async {
        for card in cards {
            let url = await CreatorDealsService.brandAvatarURL(for: card)
            guard request == generation else { return }
            if let index = items.firstIndex(where: { $0.id == card.id }) {
                items[index].avatarURL = url
            }
        }
    }

    private func kindLabel(_ kind: CosignCampaignType) -> String {
        switch kind {
        case .tiktokShop: "TikTok Shop"
        case .ugc: "UGC"
        case .metaAds: "Meta Ads"
        }
    }

    private func stageLabel(_ stage: CosignDealStage) -> String {
        switch stage {
        case .acceptedOrOutreach: "Accepted"
        case .contractPending: "Contract being prepared"
        case .signedPreStart: "Signed · Before start"
        case .inProgress: "In progress"
        case .creatorMarkedComplete: "Awaiting Brand review"
        case .brandDispute: "Completion under review"
        case .approved: "Approved"
        case .paymentDue: "Payment due"
        case .paymentInProgress: "Payment in progress"
        case .completed: "Completed"
        case .readOnlyArchive: "Archived"
        }
    }

    @MainActor private func considerReviewRequest() async {
        guard !loading, !failed, !loadingMore, !moreFailed, cursor == nil else { return }
        let userID: UUID
        do {
            userID = try await CosignBackend.client.auth.user().id
        } catch {
            return
        }
        guard !loading, !failed, !loadingMore, !moreFailed, cursor == nil else { return }

        let hasActiveDeal = items.contains { item in
            item.card.deal_stage != .completed && item.card.deal_stage != .readOnlyArchive
        }
        let completedCount = items.filter { $0.card.deal_stage == .completed }.count
        let defaultsKey = "cosign.reviewPrompt.lastRequested.\(userID.uuidString)"
        let lastRequestAt = UserDefaults.standard.object(forKey: defaultsKey) as? Date
        let now = Date()
        guard ReviewPromptPolicy.mayRequest(
            completedDealCount: completedCount,
            hasActiveDeal: hasActiveDeal,
            hasMorePages: cursor != nil,
            lastRequestAt: lastRequestAt,
            now: now
        ) else { return }

        // Record before asking; the system may choose not to display the prompt.
        UserDefaults.standard.set(now, forKey: defaultsKey)
        requestReview()
    }

    private func dateLabel(_ value: String) -> String {
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let date = fractional.date(from: value) ??
            ISO8601DateFormatter().date(from: value)
        return date?.formatted(date: .abbreviated, time: .omitted) ?? value
    }
}
