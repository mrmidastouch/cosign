import SwiftUI
import Supabase

private enum DeskRouteState {
    case checking
    case failed
    case onboarding
    case staff
    case creator
    case brand(UUID, String)
    case chooseBrand([BrandWorkspaceOption])
}

struct AuthenticatedWorkspaceRouterView: View {
    @State private var route: DeskRouteState = .checking
    @State private var appearance: CosignAppearance = .system
    @State private var retryBrandWorkspaceID: UUID?

    private var creatorDeskEnabled: Bool {
        Self.flag("COSIGN_ENABLE_CREATOR_DESK_PREVIEW")
    }
    private var brandDeskEnabled: Bool {
        Self.flag("COSIGN_ENABLE_BRAND_DESK_PREVIEW")
    }

    var body: some View {
        Group {
            switch route {
            case .checking:
                status("Checking your workspace…")
            case .failed:
                VStack(spacing: 14) {
                    status("Your workspace could not load.")
                    Button("Try again") {
                        let selectedID = retryBrandWorkspaceID
                        Task {
                            if let selectedID { await selectBrandWorkspace(selectedID) }
                            else { await loadWorkspace() }
                        }
                    }
                        .buttonStyle(.borderedProminent).tint(CosignTheme.purple)
                        .frame(minHeight: 44)
                }
            case .onboarding:
                OnboardingStartView(actions: .live)
            case .staff:
                StaffWorkspaceSwitchView(appearance: appearance)
            case .creator:
                if creatorDeskEnabled {
                    CreatorDeskView(appearance: appearance, onAppearanceChanged: { appearance = $0 })
                } else {
                    unavailableDesk("Creator")
                }
            case .brand(let workspaceID, let brandName):
                if brandDeskEnabled {
                    BrandDeskView(workspaceID: workspaceID, brandName: brandName,
                                  appearance: appearance,
                                  onAppearanceChanged: { appearance = $0 })
                } else {
                    unavailableDesk("Brand")
                }
            case .chooseBrand(let workspaces):
                BrandWorkspaceChoiceView(
                    appearance: appearance,
                    workspaces: workspaces,
                    onChoose: { workspaceID in
                        Task { await selectBrandWorkspace(workspaceID) }
                    },
                    onBack: { route = .onboarding }
                )
            }
        }
        .preferredColorScheme(colorScheme(for: appearance))
        .task { await loadWorkspace() }
    }

    @MainActor
    private func loadWorkspace() async {
        retryBrandWorkspaceID = nil
        route = .checking
        do {
            appearance = (try? await AppearancePreferenceService.load()) ?? .system
            let identities = try await IdentityService.loadAccountSignupIdentities()
            if identities.role == .creator, identities.creator != nil {
                switch try await OnboardingResumeService.creator() {
                case .ready: route = .creator
                case .identityRequired, .draft: route = .onboarding
                }
                return
            }
            if identities.role == .brand, !identities.brands.isEmpty {
                switch try await OnboardingResumeService.brand() {
                case .ready(let workspaceID, _, let name): route = .brand(workspaceID, name)
                case .chooseWorkspace(let workspaces): route = .chooseBrand(workspaces)
                case .identityRequired, .draft: route = .onboarding
                }
                return
            }
            if identities.role == .staff {
                route = .staff
                return
            }
            // New accounts use the shared role route; conflicting assignments
            // are handled by onboarding's support state.
            route = .onboarding
        } catch {
            route = .failed
        }
    }

    @MainActor
    private func selectBrandWorkspace(_ workspaceID: UUID) async {
        retryBrandWorkspaceID = workspaceID
        route = .checking
        do {
            switch try await OnboardingResumeService.brand(selectedWorkspaceID: workspaceID) {
            case .ready(let selectedID, _, let name):
                retryBrandWorkspaceID = nil
                route = .brand(selectedID, name)
            case .chooseWorkspace(let workspaces):
                retryBrandWorkspaceID = nil
                route = .chooseBrand(workspaces)
            case .identityRequired, .draft:
                retryBrandWorkspaceID = nil
                route = .onboarding
            }
        } catch {
            route = .failed
        }
    }

    private func status(_ title: String) -> some View {
        ZStack {
            CosignTheme.canvas.ignoresSafeArea()
            Text(title).font(.headline).foregroundStyle(CosignTheme.ink)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func unavailableDesk(_ role: String) -> some View {
        ZStack {
            (appearance == .dark ? CosignTheme.darkCanvas : CosignTheme.canvas).ignoresSafeArea()
            VStack(alignment: .leading, spacing: 12) {
                CosignCenteredWordmark(isDark: appearance == .dark)
                Text("Your setup is complete.")
                    .font(.title2.weight(.bold))
                    .foregroundStyle(appearance == .dark ? CosignTheme.darkInk : CosignTheme.ink)
                Text("Your information is saved. The \(role) Desk will open after its account and screen checks are complete.")
                    .font(.subheadline)
                    .foregroundStyle(appearance == .dark ? CosignTheme.darkMuted : CosignTheme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: 540, alignment: .leading)
            .padding(24)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
        }
    }

    private static func flag(_ key: String) -> Bool {
        let value = Bundle.main.object(forInfoDictionaryKey: key)
        return value as? String == "YES" || value as? Bool == true
    }

    private func colorScheme(for appearance: CosignAppearance) -> ColorScheme? {
        switch appearance {
        case .light: .light
        case .dark: .dark
        case .system: nil
        }
    }
}

private enum SelectedDeskEntryRoute {
    case checking
    case unavailable
    case failed
    case onboarding
    case creator
    case brand(UUID, String)
    case chooseBrand([BrandWorkspaceOption])
}

/// Resolves the completed onboarding state to the signed-in user's own Desk.
/// The release gate stays closed until the matching account flow is verified.
struct SelectedRoleDeskEntryView: View {
    let role: SignupRole
    @State private var appearance: CosignAppearance

    @State private var route: SelectedDeskEntryRoute = .checking
    @State private var retryBrandWorkspaceID: UUID?

    init(role: SignupRole, appearance: CosignAppearance) {
        self.role = role
        _appearance = State(initialValue: appearance)
    }

    private var previewEnabled: Bool {
        let key = role == .creator
            ? "COSIGN_ENABLE_CREATOR_DESK_PREVIEW"
            : "COSIGN_ENABLE_BRAND_DESK_PREVIEW"
        let value = Bundle.main.object(forInfoDictionaryKey: key)
        return value as? String == "YES" || value as? Bool == true
    }

    var body: some View {
        Group {
            switch route {
            case .checking:
                entryStatus(title: "Opening your \(roleName) Desk…", detail: nil)
            case .unavailable:
                entryStatus(
                    title: "Your setup is complete.",
                    detail: "Your information is saved. The \(roleName) Desk will open when this preview has passed its account and screen checks."
                )
            case .failed:
                VStack(spacing: 14) {
                    entryStatus(
                        title: "We couldn’t open your \(roleName) Desk.",
                        detail: "Your saved setup is still on your account. Check your connection and try again."
                    )
                    Button("Try again") {
                        let selectedID = retryBrandWorkspaceID
                        Task {
                            if let selectedID { await selectBrand(selectedID) }
                            else { await loadDesk() }
                        }
                    }
                        .buttonStyle(.borderedProminent).tint(CosignTheme.purple)
                        .frame(minHeight: 44)
                }
            case .onboarding:
                OnboardingStartView(actions: .live)
            case .creator:
                CreatorDeskView(appearance: appearance, onAppearanceChanged: { appearance = $0 })
            case .brand(let workspaceID, let brandName):
                BrandDeskView(workspaceID: workspaceID, brandName: brandName,
                              appearance: appearance,
                              onAppearanceChanged: { appearance = $0 })
            case .chooseBrand(let workspaces):
                BrandWorkspaceChoiceView(
                    appearance: appearance,
                    workspaces: workspaces,
                    onChoose: { workspaceID in Task { await selectBrand(workspaceID) } },
                    onBack: { route = .onboarding }
                )
            }
        }
        .preferredColorScheme(colorScheme(for: appearance))
        .task { await loadDesk() }
    }

    private var roleName: String { role == .creator ? "Creator" : "Brand" }

    @MainActor
    private func loadDesk() async {
        retryBrandWorkspaceID = nil
        route = .checking
        do {
            if role == .creator {
                switch try await OnboardingResumeService.creator() {
                case .ready: route = previewEnabled ? .creator : .unavailable
                case .identityRequired, .draft: route = .onboarding
                }
            } else {
                switch try await OnboardingResumeService.brand() {
                case .ready(let workspaceID, _, let brandName):
                    route = previewEnabled ? .brand(workspaceID, brandName) : .unavailable
                case .chooseWorkspace(let workspaces):
                    route = .chooseBrand(workspaces)
                case .identityRequired, .draft: route = .onboarding
                }
            }
        } catch {
            route = .failed
        }
    }

    @MainActor
    private func selectBrand(_ workspaceID: UUID) async {
        retryBrandWorkspaceID = workspaceID
        route = .checking
        do {
            switch try await OnboardingResumeService.brand(selectedWorkspaceID: workspaceID) {
            case .ready(let selectedID, _, let name):
                retryBrandWorkspaceID = nil
                route = previewEnabled ? .brand(selectedID, name) : .unavailable
            case .chooseWorkspace(let workspaces):
                retryBrandWorkspaceID = nil
                route = .chooseBrand(workspaces)
            case .identityRequired, .draft:
                retryBrandWorkspaceID = nil
                route = .onboarding
            }
        } catch {
            route = .failed
        }
    }

    private func entryStatus(title: String, detail: String?) -> some View {
        ZStack {
            CosignTheme.canvas.ignoresSafeArea()
            VStack(alignment: .leading, spacing: 12) {
                Image("CosignWordmark").resizable().scaledToFit().frame(width: 132)
                    .accessibilityLabel("Cosign")
                Text(title).font(.title2.weight(.bold)).foregroundStyle(CosignTheme.ink)
                    .accessibilityAddTraits(.isHeader)
                if let detail {
                    Text(detail).font(.subheadline).foregroundStyle(CosignTheme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: 540, alignment: .leading)
            .padding(24)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
        }
    }

    private func colorScheme(for appearance: CosignAppearance) -> ColorScheme? {
        switch appearance {
        case .light: .light
        case .dark: .dark
        case .system: nil
        }
    }
}

private struct DeskProfile: Decodable, Sendable {
    let id: UUID
    let display_name: String
}

private func loadCreatorDeskProfile(id profileID: UUID) async throws -> DeskProfile {
    try await CosignBackend.client
        .from("profiles").select("id, display_name")
        .eq("id", value: profileID.uuidString).single().execute().value
}

private struct DeskDiscordSupportCard: View {
    let dark: Bool
    let ink: Color
    let muted: Color
    let surface: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Need support?")
                .font(.headline).foregroundStyle(ink)
            Text("Join Cosign on Discord for support. Do not post passwords, payment details, private messages, or confidential campaign information in public channels.")
                .font(.footnote).foregroundStyle(muted)
                .fixedSize(horizontal: false, vertical: true)
            Link(destination: CosignSupportLinks.discordInviteURL) {
                Label("Join Cosign on Discord", systemImage: "bubble.left.and.bubble.right")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(dark ? CosignTheme.darkAppearanceAccent : CosignTheme.appearanceAccent)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .accessibilityHint("Opens the public Cosign Discord invite")
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(surface, in: RoundedRectangle(cornerRadius: 18))
        .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(
            dark ? Color.white.opacity(0.12) : CosignTheme.lavenderWash, lineWidth: 1
        ))
    }
}

struct CreatorDeskView: View {
    @State private var appearance: CosignAppearance
    let onAppearanceChanged: (CosignAppearance) -> Void

    init(appearance: CosignAppearance,
         onAppearanceChanged: @escaping (CosignAppearance) -> Void = { _ in }) {
        _appearance = State(initialValue: appearance)
        self.onAppearanceChanged = onAppearanceChanged
    }

    private enum Destination: Hashable {
        case board
        case community
        case deals
        case training
        case office
        case wallet
        case profile
    }

    @Environment(\.colorScheme) private var colorScheme
    @State private var path: [Destination] = []
    @State private var creatorName = "Creator"
    @State private var deals: [CreatorDealCard] = []
    @State private var campaigns: [PublicCampaignCard] = []
    @State private var unreadCount: Int?
    @State private var loading = true
    @State private var profileFailed = false
    @State private var dealsFailed = false
    @State private var campaignsFailed = false
    @State private var notificationsFailed = false
    @State private var generation = 0

    private var dark: Bool { colorScheme == .dark }
    private var ink: Color { dark ? CosignTheme.darkInk : CosignTheme.ink }
    private var muted: Color { dark ? CosignTheme.darkMuted : CosignTheme.muted }
    private var surface: Color { dark ? CosignTheme.darkSurface : .white }
    private var boardReady: Bool { Self.flag("COSIGN_ENABLE_BOARD_PREVIEW") }
    private var dealsReady: Bool { Self.flag("COSIGN_ENABLE_CREATOR_DEALS_PREVIEW") }
    private var communityReady: Bool { Self.flag("COSIGN_ENABLE_CREATOR_COMMUNITY_PREVIEW") }
    private var workspaceReady: Bool {
        dealsReady && Self.flag("COSIGN_ENABLE_CREATOR_DEAL_WORKSPACE_PREVIEW")
    }
    private var notificationsReady: Bool {
        Self.flag("COSIGN_ENABLE_NOTIFICATIONS_PREVIEW")
            && Self.flag("COSIGN_ENABLE_DEAL_CHAT_PREVIEW")
            && Self.flag("COSIGN_ENABLE_CREATOR_ROOM_PREVIEW")
    }
    private var rankPathReady: Bool {
        Self.flag("COSIGN_ENABLE_CREATOR_RANK_PATH_PREVIEW")
            && Self.flag("COSIGN_ENABLE_CREATOR_DESK_PREVIEW")
    }
    private var openDeals: [CreatorDealCard] {
        deals.filter { $0.deal_stage != .completed && $0.deal_stage != .readOnlyArchive }
    }
    private var timeGreeting: String {
        let hour = Calendar.current.component(.hour, from: .now)
        if hour < 12 { return "Good morning" }
        if hour < 17 { return "Good afternoon" }
        return "Good evening"
    }

    var body: some View {
        NavigationStack(path: $path) {
            ZStack {
                (dark ? CosignTheme.darkCanvas : CosignTheme.canvas).ignoresSafeArea()
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        header
                        Text(Date.now.formatted(.dateTime.weekday(.wide).month(.wide).day()))
                            .font(.caption).foregroundStyle(muted).padding(.top, 26)
                        Text("\(timeGreeting), \(creatorName).")
                            .font(.system(size: 31, weight: .bold)).tracking(-0.8)
                            .foregroundStyle(ink).accessibilityAddTraits(.isHeader)
                            .padding(.top, 4)
                        earningsCard.padding(.top, 19)
                        nextSmallWin.padding(.top, 14)
                        sectionHeading("Open work", eyebrow: "Your current priorities")
                            .padding(.top, 28)
                        openWorkSection.padding(.top, 12)
                        sectionHeading("Open postings", eyebrow: "TikTok Shop · UGC · Meta Ads")
                            .padding(.top, 28)
                        campaignsSection.padding(.top, 12)
                        unavailablePanel(
                            title: "Wallet and verified analytics are not connected yet.",
                            detail: "Cosign has not connected a payment processor or social analytics providers. No earnings or performance totals are shown until records can be verified."
                        ).padding(.top, 27)
                        DeskDiscordSupportCard(dark: dark, ink: ink, muted: muted, surface: surface)
                            .padding(.top, 16)
                    }
                    .frame(maxWidth: 620, alignment: .leading)
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, 18).padding(.top, 20).padding(.bottom, 32)
                }
                .scrollIndicators(.hidden)
            }
            .safeAreaInset(edge: .bottom, spacing: 0) { navigationBar }
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(for: Destination.self) { destination in
                switch destination {
                case .board:
                    CreatorBoardView(
                        onOpenDesk: { path.removeAll() },
                        onOpenDeals: dealsReady ? { path = [.deals] } : nil,
                        onOpenTraining: { path = [.training] }
                    ).preferredColorScheme(colorScheme(for: appearance))
                case .community:
                    CreatorCommunityView()
                        .preferredColorScheme(colorScheme(for: appearance))
                case .deals:
                    CreatorDealsView(
                        onOpenDesk: { path.removeAll() },
                        onOpenBoard: boardReady ? { path = [.board] } : nil,
                        onOpenTraining: { path = [.training] }
                    ).preferredColorScheme(colorScheme(for: appearance))
                case .training:
                    CreatorTrainingView(
                        onOpenDesk: { path.removeAll() },
                        onOpenBoard: boardReady ? { path = [.board] } : nil,
                        onOpenCommunity: communityReady ? { path = [.community] } : nil,
                        onOpenDeals: dealsReady ? { path = [.deals] } : nil
                    ).preferredColorScheme(colorScheme(for: appearance))
                case .office:
                    CreatorOfficeView(
                        creatorName: creatorName,
                        appearance: appearance,
                        dealsReady: dealsReady,
                        boardReady: boardReady,
                        communityReady: communityReady,
                        supportReady: Self.flag("COSIGN_ENABLE_SUPPORT_TICKETS_PREVIEW"),
                        rankPathReady: rankPathReady,
                        onAppearanceChanged: { value in
                            appearance = value
                            onAppearanceChanged(value)
                        },
                        onOpenDesk: { path.removeAll() },
                        onOpenBoard: { path = [.board] },
                        onOpenCommunity: { path = [.community] },
                        onOpenDeals: { path = [.deals] },
                        onOpenTraining: { path = [.training] },
                        onOpenWallet: { path.append(.wallet) }
                    ).preferredColorScheme(colorScheme(for: appearance))
                case .wallet:
                    CreatorWalletView(
                        appearance: appearance,
                        boardReady: boardReady,
                        communityReady: communityReady,
                        dealsReady: dealsReady,
                        onOpenDesk: { path.removeAll() },
                        onOpenBoard: { path = [.board] },
                        onOpenCommunity: { path = [.community] },
                        onOpenDeals: { path = [.deals] },
                        onOpenTraining: { path = [.training] },
                        onOpenOffice: { path = [.office] }
                    ).preferredColorScheme(colorScheme(for: appearance))
                case .profile:
                    CreatorProfileEditorView(appearance: appearance, onAppearanceChanged: { value in
                        appearance = value
                        onAppearanceChanged(value)
                    })
                        .preferredColorScheme(colorScheme(for: appearance))
                }
            }
        }
        .preferredColorScheme(colorScheme(for: appearance))
        .task { await refresh() }
    }

    private var header: some View {
        HStack {
            Image("CosignWordmark").renderingMode(dark ? .template : .original)
                .resizable().scaledToFit().frame(width: 126).foregroundStyle(ink)
                .accessibilityLabel("Cosign")
            Spacer()
            if notificationsReady {
                if notificationsFailed {
                    Image(systemName: "bell.badge")
                        .foregroundStyle(muted).accessibilityLabel("Notifications unavailable")
                } else {
                    InAppNotificationBellLink(role: .creator)
                        .overlay(alignment: .topTrailing) {
                            if let unreadCount, unreadCount > 0 {
                                Text(unreadCount > 99 ? "99+" : "\(unreadCount)")
                                    .font(.system(size: 9, weight: .bold))
                                    .foregroundStyle(.white).padding(4)
                                    .background(CosignTheme.purple, in: Circle())
                                    .offset(x: 3, y: -4)
                            }
                        }
                }
            }
            Text("Creator").font(.caption.weight(.semibold)).foregroundStyle(muted)
            NavigationLink(value: Destination.profile) {
                Image(systemName: "person.crop.circle")
                    .font(.system(size: 22)).frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Edit Creator profile")
        }
        .frame(height: 44)
    }

    private var earningsCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    microLabel("Creator overview")
                    Text("Earnings").font(.title3.weight(.bold)).foregroundStyle(ink)
                }
                Spacer()
                Text("NOT CONNECTED").font(.system(size: 9, weight: .bold))
                    .tracking(0.7).foregroundStyle(muted)
                    .padding(.horizontal, 8).padding(.vertical, 5)
                    .overlay(RoundedRectangle(cornerRadius: 4).stroke(muted.opacity(0.25)))
            }
            Text("Not available yet").font(.system(size: 25, weight: .bold))
                .foregroundStyle(CosignTheme.purple).padding(.top, 17)
            Text("Wallet and payout records will appear here when payment services are ready.")
                .font(.footnote).foregroundStyle(muted).fixedSize(horizontal: false, vertical: true)
                .padding(.top, 4)
            HStack(spacing: 16) {
                metric("\(openDeals.count)", label: "Open deals shown")
                metric(campaignsFailed ? "—" : "\(campaigns.count)", label: "Recent opportunities")
            }
            .padding(.top, 16).padding(.top, 13)
            .overlay(alignment: .top) { Divider().padding(.top, 8) }
        }
        .padding(19).background(surface, in: RoundedRectangle(cornerRadius: 19))
        .overlay(RoundedRectangle(cornerRadius: 19).strokeBorder(
            dark ? Color.white.opacity(0.1) : CosignTheme.lavenderWash, lineWidth: 1
        ))
    }

    private var nextSmallWin: some View {
        let deal = nextDeal
        return HStack(spacing: 13) {
            Image(systemName: "sparkle").font(.system(size: 19, weight: .medium))
                .foregroundStyle(CosignTheme.purple).frame(width: 38, height: 38)
                .background(CosignTheme.lavenderWash, in: RoundedRectangle(cornerRadius: 12))
            VStack(alignment: .leading, spacing: 4) {
                microLabel("Your next small win")
                Text(nextTitle(for: deal)).font(.subheadline.weight(.bold)).foregroundStyle(ink)
                    .fixedSize(horizontal: false, vertical: true)
                Text(nextDetail(for: deal)).font(.caption).foregroundStyle(muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            if let deal, workspaceReady {
                NavigationLink {
                    CreatorDealWorkspaceView(dealID: deal.deal_id)
                        .preferredColorScheme(colorScheme(for: appearance))
                } label: {
                    Image(systemName: "chevron.right").foregroundStyle(CosignTheme.purple)
                        .frame(width: 44, height: 44)
                }
                .accessibilityLabel("Open \(deal.title ?? "campaign")")
            } else if deal == nil && boardReady {
                Button { path = [.board] } label: {
                    Image(systemName: "chevron.right").foregroundStyle(CosignTheme.purple)
                        .frame(width: 44, height: 44)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Browse campaigns")
            }
        }
        .padding(15).background(surface, in: RoundedRectangle(cornerRadius: 17))
        .overlay(RoundedRectangle(cornerRadius: 17).strokeBorder(
            dark ? Color.white.opacity(0.1) : CosignTheme.lavenderWash, lineWidth: 1
        ))
    }

    private var openWorkSection: some View {
        Group {
            if loading { statePanel("Loading your work…") }
            else if dealsFailed {
                VStack(spacing: 9) {
                    statePanel("Your work could not load.")
                    retryButton
                }
            } else if openDeals.isEmpty {
                emptyPanel(title: "No open deals yet",
                          detail: "When a Brand accepts your application or reaches out, your work will appear here.")
            } else {
                LazyVStack(spacing: 11) {
                    ForEach(openDeals.prefix(3)) { deal in
                        dealCard(deal)
                    }
                }
            }
        }
    }

    private var campaignsSection: some View {
        Group {
            if loading { statePanel("Loading current postings…") }
            else if campaignsFailed {
                VStack(spacing: 9) {
                    statePanel("Current campaign postings could not load.")
                    retryButton
                }
            } else if campaigns.isEmpty {
                emptyPanel(title: "No current postings",
                          detail: "New public opportunities will appear here when Brands publish them.")
            } else {
                LazyVStack(spacing: 11) {
                    ForEach(Array(campaigns.prefix(3).enumerated()), id: \.offset) { _, campaign in
                        campaignCard(campaign)
                    }
                }
            }
        }
    }

    private func dealCard(_ deal: CreatorDealCard) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text(typeLabel(deal.campaign_type)).font(.caption2.weight(.bold))
                    .foregroundStyle(CosignTheme.purple).padding(.horizontal, 9).padding(.vertical, 6)
                    .background(CosignTheme.lavenderWash, in: Capsule())
                Spacer()
                Text(stageLabel(deal.deal_stage)).font(.caption.weight(.semibold)).foregroundStyle(muted)
            }
            Text(deal.title ?? "Campaign").font(.headline).foregroundStyle(ink)
            Text("With \(deal.brand_display_name)").font(.footnote).foregroundStyle(muted)
            if workspaceReady {
                NavigationLink {
                    CreatorDealWorkspaceView(dealID: deal.deal_id)
                        .preferredColorScheme(colorScheme(for: appearance))
                } label: {
                    Label("Continue work", systemImage: "arrow.right")
                        .font(.footnote.weight(.semibold)).foregroundStyle(CosignTheme.purple)
                        .frame(minHeight: 44)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading).padding(16)
        .background(surface, in: RoundedRectangle(cornerRadius: 17))
        .overlay(RoundedRectangle(cornerRadius: 17).strokeBorder(
            dark ? Color.white.opacity(0.1) : CosignTheme.lavenderWash, lineWidth: 1
        ))
    }

    private func campaignCard(_ campaign: PublicCampaignCard) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text(campaign.brand_display_name).font(.subheadline.weight(.semibold)).foregroundStyle(ink)
                    .lineLimit(1)
                Spacer(minLength: 4)
                Text(typeLabel(campaign.campaign_type)).font(.caption2.weight(.bold))
                    .foregroundStyle(CosignTheme.purple).padding(.horizontal, 8).padding(.vertical, 5)
                    .background(CosignTheme.lavenderWash, in: Capsule())
            }
            Text(campaign.title ?? "Campaign").font(.headline).foregroundStyle(ink)
                .fixedSize(horizontal: false, vertical: true)
            if let summary = campaign.deliverables_summary, !summary.isEmpty {
                Text(summary).font(.footnote).foregroundStyle(muted).lineLimit(3)
            }
            if boardReady {
                NavigationLink {
                    PublicCampaignDetailView(campaignID: campaign.campaign_id)
                        .preferredColorScheme(colorScheme(for: appearance))
                } label: {
                    Label("View posting", systemImage: "arrow.right")
                        .font(.footnote.weight(.semibold)).foregroundStyle(CosignTheme.purple)
                        .frame(minHeight: 44)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading).padding(16)
        .background(surface, in: RoundedRectangle(cornerRadius: 17))
        .overlay(RoundedRectangle(cornerRadius: 17).strokeBorder(
            dark ? Color.white.opacity(0.1) : CosignTheme.lavenderWash, lineWidth: 1
        ))
    }

    private var navigationBar: some View {
        HStack(spacing: 0) {
            navItem("Desk", icon: "house", selected: true)
            if boardReady {
                NavigationLink(value: Destination.board) {
                    navItem("Board", icon: "rectangle.stack")
                }.buttonStyle(.plain)
            } else { navItem("Board", icon: "rectangle.stack", disabled: true) }
            if communityReady {
                NavigationLink(value: Destination.community) {
                    navItem("Community", icon: "person.2")
                }.buttonStyle(.plain)
            } else { navItem("Community", icon: "person.2", disabled: true) }
            if dealsReady {
                NavigationLink(value: Destination.deals) {
                    navItem("Deals", icon: "briefcase")
                }.buttonStyle(.plain)
            } else { navItem("Deals", icon: "briefcase", disabled: true) }
            NavigationLink(value: Destination.training) {
                navItem("Training", icon: "book.closed")
            }.buttonStyle(.plain)
            NavigationLink(value: Destination.office) {
                navItem("Office", icon: "person.crop.circle")
            }.buttonStyle(.plain)
        }
        .padding(6).background(surface, in: RoundedRectangle(cornerRadius: 21))
        .overlay(RoundedRectangle(cornerRadius: 21).strokeBorder(
            dark ? Color.white.opacity(0.1) : CosignTheme.lavenderWash, lineWidth: 1
        ))
        .padding(.horizontal, 10).padding(.bottom, 5)
    }

    private func navItem(_ title: String, icon: String, selected: Bool = false,
                         disabled: Bool = false) -> some View {
        VStack(spacing: 4) {
            Image(systemName: icon).font(.system(size: 19))
            Text(title).font(.system(size: 9, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.8)
        }
        .foregroundStyle(selected ? CosignTheme.purple : muted.opacity(disabled ? 0.55 : 1))
        .frame(maxWidth: .infinity, minHeight: 56)
        .background(selected ? CosignTheme.lavenderWash : Color.clear,
                    in: RoundedRectangle(cornerRadius: 15))
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityHint(disabled ? "Not available yet" : "")
    }

    private var retryButton: some View {
        Button("Try again") { Task { await refresh() } }
            .buttonStyle(.borderedProminent).tint(CosignTheme.purple).frame(minHeight: 44)
    }

    private func refresh() async {
        generation += 1
        let request = generation
        loading = true
        profileFailed = false
        dealsFailed = false
        campaignsFailed = false
        notificationsFailed = false
        do {
            guard case .ready(let profileID) = try await OnboardingResumeService.creator() else {
                throw OnboardingResumeError.inconsistentState
            }
            let profile = try await loadCreatorDeskProfile(id: profileID)
            guard profile.id == profileID, request == generation else { return }
            creatorName = profile.display_name
        } catch {
            guard request == generation else { return }
            profileFailed = true
            loading = false
            return
        }

        do { deals = try await CreatorDealsService.list(limit: 20).deals }
        catch { deals = []; dealsFailed = true }
        do { campaigns = try await PublicCampaignCardsService.list(limit: 20).cards }
        catch { campaigns = []; campaignsFailed = true }
        if notificationsReady {
            do { unreadCount = try await InAppNotificationsService.unreadCount(role: .creator) }
            catch { unreadCount = nil; notificationsFailed = true }
        }
        guard request == generation else { return }
        loading = false
    }

    private var nextDeal: CreatorDealCard? {
        let priorities: [CosignDealStage: Int] = [
            .inProgress: 0, .signedPreStart: 1, .acceptedOrOutreach: 2,
            .contractPending: 3, .brandDispute: 4, .creatorMarkedComplete: 5,
            .paymentDue: 6, .paymentInProgress: 7, .approved: 8, .completed: 9,
            .readOnlyArchive: 10,
        ]
        return deals.filter { $0.deal_stage != .readOnlyArchive }
            .sorted { (priorities[$0.deal_stage] ?? 20) < (priorities[$1.deal_stage] ?? 20) }
            .first
    }

    private func nextTitle(for deal: CreatorDealCard?) -> String {
        guard let deal else {
            return boardReady ? "Find your next campaign" : "Your next small win will appear here"
        }
        return switch deal.deal_stage {
        case .inProgress: "Continue \(deal.title ?? "your campaign")"
        case .signedPreStart: "Get ready for \(deal.title ?? "your campaign")"
        case .acceptedOrOutreach: "Keep \(deal.title ?? "your campaign") in view"
        case .contractPending: "Your contract is being prepared"
        case .creatorMarkedComplete: "Your work is awaiting Brand review"
        case .brandDispute: "A completion review is underway"
        case .approved: "Your work was approved"
        case .paymentDue, .paymentInProgress: "Payment update for \(deal.title ?? "your campaign")"
        case .completed: "Your work with \(deal.brand_display_name) is complete"
        case .readOnlyArchive: "Your next small win will appear here"
        }
    }

    private func nextDetail(for deal: CreatorDealCard?) -> String {
        guard let deal else {
            return boardReady
                ? "Explore published TikTok Shop, UGC, and Meta Ads opportunities."
                : "Open work and eligible campaigns will show up when available."
        }
        return switch deal.deal_stage {
        case .inProgress: "Your work with \(deal.brand_display_name) is in progress."
        case .signedPreStart: "Your agreement is signed; the work has not started yet."
        case .acceptedOrOutreach, .contractPending: "The next step is contract setup."
        case .creatorMarkedComplete: "The Brand’s review is the next step."
        case .brandDispute: "The Brand has asked to review completion."
        case .approved: "Payment updates will appear when payment services are available."
        case .paymentDue, .paymentInProgress: "Open work to review the status recorded for this campaign."
        case .completed: "Browse current campaigns when you’re ready for your next project."
        case .readOnlyArchive: "Open work and eligible campaigns will show up when available."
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
        case .paymentDue: "Payment update"
        case .paymentInProgress: "Payment in progress"
        case .completed: "Completed"
        case .readOnlyArchive: "Archived"
        }
    }

    private func typeLabel(_ type: CosignCampaignType) -> String {
        switch type {
        case .tiktokShop: "TikTok Shop"
        case .ugc: "UGC"
        case .metaAds: "Meta Ads"
        }
    }

    private func sectionHeading(_ title: String, eyebrow: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            microLabel(eyebrow)
            Text(title).font(.title3.weight(.bold)).foregroundStyle(ink)
                .accessibilityAddTraits(.isHeader)
        }
    }

    private func microLabel(_ value: String) -> some View {
        Text(value.uppercased()).font(.system(size: 10, weight: .bold))
            .tracking(0.8).foregroundStyle(dark ? CosignTheme.darkMuted : CosignTheme.muted)
    }

    private func metric(_ value: String, label: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(value).font(.headline).foregroundStyle(ink)
            Text(label).font(.caption2).foregroundStyle(muted)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private func statePanel(_ value: String) -> some View {
        Text(value).font(.subheadline).foregroundStyle(muted)
            .frame(maxWidth: .infinity, minHeight: 115)
            .background(surface, in: RoundedRectangle(cornerRadius: 16))
            .multilineTextAlignment(.center)
    }

    private func emptyPanel(title: String, detail: String) -> some View {
        VStack(spacing: 7) {
            Text(title).font(.headline).foregroundStyle(ink)
            Text(detail).font(.footnote).foregroundStyle(muted).multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity, minHeight: 118).padding(14)
        .background(surface, in: RoundedRectangle(cornerRadius: 16))
    }

    private func unavailablePanel(title: String, detail: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.subheadline.weight(.bold)).foregroundStyle(ink)
            Text(detail).font(.footnote).foregroundStyle(muted).fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading).padding(16)
        .background(surface.opacity(dark ? 0.8 : 0.74), in: RoundedRectangle(cornerRadius: 16))
    }

    private func colorScheme(for value: CosignAppearance) -> ColorScheme? {
        switch value {
        case .light: .light
        case .dark: .dark
        case .system: nil
        }
    }

    private static func flag(_ key: String) -> Bool {
        let value = Bundle.main.object(forInfoDictionaryKey: key)
        return value as? String == "YES" || value as? Bool == true
    }
}

private struct CreatorOfficeView: View {
    let creatorName: String
    let appearance: CosignAppearance
    let dealsReady: Bool
    let boardReady: Bool
    let communityReady: Bool
    let supportReady: Bool
    let rankPathReady: Bool
    let onAppearanceChanged: (CosignAppearance) -> Void
    let onOpenDesk: () -> Void
    let onOpenBoard: () -> Void
    let onOpenCommunity: () -> Void
    let onOpenDeals: () -> Void
    let onOpenTraining: () -> Void
    let onOpenWallet: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var progression: CreatorProgressionSnapshot?
    @State private var progressionLoaded = false
    @State private var progressionLoadFailed = false
    @State private var showRankPath = false
    @State private var showQuestList = false

    private var dark: Bool { colorScheme == .dark }
    private var ink: Color { dark ? CosignTheme.darkInk : CosignTheme.ink }
    private var muted: Color { dark ? CosignTheme.darkMuted : CosignTheme.muted }
    private var surface: Color { dark ? CosignTheme.darkSurface : .white }
    private var canvas: Color { dark ? CosignTheme.darkCanvas : CosignTheme.canvas }

    var body: some View {
        ZStack {
            canvas.ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Button(action: onOpenDesk) {
                        Label("Back to Desk", systemImage: "chevron.left")
                            .font(.subheadline.weight(.semibold)).frame(minHeight: 44)
                    }
                    .buttonStyle(.plain).foregroundStyle(CosignTheme.purple)

                    Text("Your Office")
                        .font(.system(size: 32, weight: .bold)).tracking(-0.9)
                        .foregroundStyle(ink).accessibilityAddTraits(.isHeader)
                    profileCard

                    sectionTitle("Creator progression", title: "Rank, credits, and quests")
                    if let progression {
                        progressionCard(progression)
                        if rankPathReady {
                            Button { showRankPath = true } label: {
                                actionRow("Review progress", detail: "See configured Cosign ranks and unlocks.", icon: "chart.line.uptrend.xyaxis")
                            }
                            .buttonStyle(.plain)
                            .background(surface, in: RoundedRectangle(cornerRadius: 15))
                            .overlay(RoundedRectangle(cornerRadius: 15).strokeBorder(
                                dark ? Color.white.opacity(0.12) : CosignTheme.lavenderWash, lineWidth: 1
                            ))
                            .accessibilityHint("Opens your configured Creator rank path")
                        }
                        unavailableCard(
                            title: "Daily quests are not live yet.",
                            detail: "This balance includes only credits recorded by Cosign’s verified server ledger. Quest progress and rewards will appear after the quest system launches."
                        )
                    } else if progressionLoadFailed {
                        VStack(alignment: .leading, spacing: 10) {
                            unavailableCard(
                                title: "Verified progress couldn't load.",
                                detail: "Your credits and rank could not be checked right now. No balance or progress is estimated."
                            )
                            Button("Try again") { Task { await loadProgression() } }
                                .buttonStyle(.borderedProminent)
                                .tint(CosignTheme.purple)
                                .frame(minHeight: 44)
                        }
                    } else if progressionLoaded {
                        unavailableCard(
                            title: "Progress tracking is not active yet.",
                            detail: "Credits and rank progress will appear when the verified server ledger is available. Daily quests are not live yet. No progress or rewards are estimated here."
                        )
                    } else {
                        ProgressView("Loading verified progress…")
                            .font(.footnote).foregroundStyle(muted)
                            .frame(maxWidth: .infinity, minHeight: 56, alignment: .leading)
                    }
                    Button { showQuestList = true } label: {
                        actionRow("Quest status", detail: "See whether daily quests and awards are available.", icon: "checklist")
                    }
                    .buttonStyle(.plain)
                    .background(surface, in: RoundedRectangle(cornerRadius: 15))
                    .overlay(RoundedRectangle(cornerRadius: 15).strokeBorder(
                        dark ? Color.white.opacity(0.12) : CosignTheme.lavenderWash, lineWidth: 1
                    ))
                    .accessibilityHint("Opens the current availability status for daily quests")

                    sectionTitle("Payments", title: "Wallet")
                    unavailableCard(
                        title: "Payment services are not connected.",
                        detail: "There is no available balance or payout destination to show. Wallet activity will appear after the payment processor and operating model are approved and verified."
                    )
                    Button(action: onOpenWallet) {
                        actionRow("Open wallet", detail: "Review payment availability and payout history.", icon: "creditcard")
                    }
                    .buttonStyle(.plain)
                    .background(surface, in: RoundedRectangle(cornerRadius: 15))
                    .overlay(RoundedRectangle(cornerRadius: 15).strokeBorder(
                        dark ? Color.white.opacity(0.12) : CosignTheme.lavenderWash, lineWidth: 1
                    ))
                    .accessibilityHint("Opens Wallet and explains which payment details are not available yet")

                    sectionTitle("Your account", title: "Profile and settings")
                    VStack(spacing: 0) {
                        NavigationLink {
                            CreatorProfileEditorView(appearance: appearance,
                                                     onAppearanceChanged: onAppearanceChanged)
                        } label: {
                            actionRow("Edit profile", detail: "Update your saved Creator profile.", icon: "person.crop.circle")
                        }
                        Divider().padding(.leading, 58)
                        NavigationLink {
                            CreatorProfileAccountsView(appearance: appearance)
                        } label: {
                            actionRow("Featured accounts", detail: "Choose which verified accounts appear publicly.", icon: "link")
                        }
                        Divider().padding(.leading, 58)
                        NavigationLink {
                            AppearanceSettingsView(onApplied: onAppearanceChanged)
                        } label: {
                            actionRow("Appearance", detail: "Choose light, dark, or system appearance.", icon: "circle.lefthalf.filled")
                        }
                        Divider().padding(.leading, 58)
                        NavigationLink {
                            AccountLifecycleView(appearance: appearance)
                        } label: {
                            actionRow("Account and data", detail: "Review account deletion and data export availability.", icon: "lock.shield")
                        }
                        Divider().padding(.leading, 58)
                        Button(action: onOpenTraining) {
                            actionRow("Training", detail: "Lessons remain locked until curriculum is ready.", icon: "book.closed")
                        }
                        .buttonStyle(.plain)
                        if dealsReady {
                            Divider().padding(.leading, 58)
                            Button(action: onOpenDeals) {
                                actionRow("Work history", detail: "Review your recorded campaigns and deliverables.", icon: "briefcase")
                            }
                            .buttonStyle(.plain)
                        }
                        Divider().padding(.leading, 58)
                        Link(destination: CosignSupportLinks.discordInviteURL) {
                            actionRow("Discord support", detail: "Join Cosign’s public support community.", icon: "bubble.left.and.bubble.right")
                        }
                        .accessibilityHint("Opens the public Cosign Discord invite")
                        if supportReady {
                            Divider().padding(.leading, 58)
                            NavigationLink {
                                SupportTicketsView(appearance: appearance)
                            } label: {
                                actionRow("Contact support", detail: "Send a private support ticket and check replies.", icon: "questionmark.circle")
                            }
                        }
                    }
                    .background(surface, in: RoundedRectangle(cornerRadius: 18))
                    .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(
                        dark ? Color.white.opacity(0.12) : CosignTheme.lavenderWash, lineWidth: 1
                    ))
                }
                .frame(maxWidth: 620, alignment: .leading).frame(maxWidth: .infinity)
                .padding(.horizontal, 18).padding(.top, 20).padding(.bottom, 34)
            }
            .scrollIndicators(.hidden)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { navigationBar }
        .navigationBarBackButtonHidden(true)
        .preferredColorScheme(colorScheme(for: appearance))
        .sheet(isPresented: $showRankPath) {
            CreatorRankPathView(appearance: appearance)
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $showQuestList) {
            CreatorQuestListView(appearance: appearance)
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
        }
        .task { await loadProgression() }
    }

    private func loadProgression() async {
        progression = nil
        progressionLoaded = false
        progressionLoadFailed = false
        do {
            let snapshot = try await CreatorProgressionService.load()
            guard !Task.isCancelled else { return }
            progression = snapshot
            progressionLoaded = true
        } catch {
            guard !Task.isCancelled else { return }
            progressionLoadFailed = true
            progressionLoaded = true
        }
    }

    private func progressionCard(_ snapshot: CreatorProgressionSnapshot) -> some View {
        let start = snapshot.current_rank_credits ?? 0
        let span = snapshot.next_rank_credits.map { max(1, $0 - start) } ?? 0
        let progress = span == 0 ? 1 : min(1, max(0,
            Double(snapshot.credits_balance - start) / Double(span)
        ))

        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Text("Cosign Credits")
                    .font(.subheadline.weight(.bold)).foregroundStyle(Color.white.opacity(0.9))
                Spacer(minLength: 0)
                if let rank = snapshot.current_rank_name {
                    Text(rank).font(.caption.weight(.bold))
                        .lineLimit(1).padding(.horizontal, 10).padding(.vertical, 6)
                        .background(Color.white.opacity(0.14), in: Capsule())
                        .overlay(Capsule().strokeBorder(Color.white.opacity(0.32), lineWidth: 1))
                }
            }
            Text(snapshot.credits_balance.formatted())
                .font(.system(size: 48, weight: .bold, design: .rounded))
                .tracking(-1.5).foregroundStyle(.white)
            Text("Earned from verified activity")
                .font(.caption).foregroundStyle(Color.white.opacity(0.82))

            if snapshot.rank_configured {
                VStack(alignment: .leading, spacing: 9) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(snapshot.current_rank_name ?? "Not ranked yet")
                            .font(.subheadline.weight(.bold)).foregroundStyle(.white)
                        Spacer(minLength: 8)
                        if let nextRank = snapshot.next_rank_name,
                           let remaining = snapshot.credits_to_next_rank {
                            Text("\(remaining.formatted()) to \(nextRank)")
                                .font(.caption).foregroundStyle(Color.white.opacity(0.85))
                        } else {
                            Text("Highest configured rank reached")
                                .font(.caption).foregroundStyle(Color.white.opacity(0.85))
                        }
                    }
                    GeometryReader { geometry in
                        ZStack(alignment: .leading) {
                            Capsule().fill(Color.white.opacity(0.22))
                            Capsule().fill(Color.white)
                                .frame(width: geometry.size.width * progress)
                        }
                    }
                    .frame(height: 8)
                    .accessibilityElement()
                    .accessibilityLabel("Progress to next Creator rank")
                    .accessibilityValue("\(Int(progress * 100)) percent")
                    Text("\(snapshot.milestones_completed) of \(snapshot.milestones_total) rank milestones completed")
                        .font(.caption).foregroundStyle(Color.white.opacity(0.82))
                    if snapshot.private_campaign_access {
                        Text("Private campaign access unlocked")
                            .font(.caption.weight(.bold)).foregroundStyle(.white)
                            .padding(.horizontal, 10).padding(.vertical, 6)
                            .background(Color.white.opacity(0.14), in: Capsule())
                    }
                }
                .padding(.top, 12)
            } else {
                Text("The rank path and award rules are not configured yet.")
                    .font(.caption).foregroundStyle(Color.white.opacity(0.82))
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 8)
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(LinearGradient(
            colors: [Color(red: 64.0 / 255.0, green: 38.0 / 255.0, blue: 115.0 / 255.0),
                     Color(red: 97.0 / 255.0, green: 70.0 / 255.0, blue: 158.0 / 255.0)],
            startPoint: .topLeading, endPoint: .bottomTrailing
        ), in: RoundedRectangle(cornerRadius: 19))
        .overlay(RoundedRectangle(cornerRadius: 19).strokeBorder(Color.white.opacity(0.22), lineWidth: 1))
    }

    private var navigationBar: some View {
        HStack(spacing: 0) {
            Button(action: onOpenDesk) { navItem("Desk", icon: "house") }
                .buttonStyle(.plain)
            if boardReady {
                Button(action: onOpenBoard) { navItem("Board", icon: "rectangle.stack") }
                    .buttonStyle(.plain)
            } else { navItem("Board", icon: "rectangle.stack", disabled: true) }
            if communityReady {
                Button(action: onOpenCommunity) { navItem("Community", icon: "person.2") }
                    .buttonStyle(.plain)
            } else { navItem("Community", icon: "person.2", disabled: true) }
            if dealsReady {
                Button(action: onOpenDeals) { navItem("Deals", icon: "briefcase") }
                    .buttonStyle(.plain)
            } else { navItem("Deals", icon: "briefcase", disabled: true) }
            Button(action: onOpenTraining) { navItem("Training", icon: "book.closed") }
                .buttonStyle(.plain)
            navItem("Office", icon: "person.crop.circle", selected: true)
        }
        .padding(6).background(surface, in: RoundedRectangle(cornerRadius: 21))
        .overlay(RoundedRectangle(cornerRadius: 21).strokeBorder(
            dark ? Color.white.opacity(0.1) : CosignTheme.lavenderWash, lineWidth: 1
        ))
        .padding(.horizontal, 10).padding(.bottom, 5)
    }

    private func navItem(_ title: String, icon: String, selected: Bool = false,
                         disabled: Bool = false) -> some View {
        VStack(spacing: 4) {
            Image(systemName: icon).font(.system(size: 19))
            Text(title).font(.system(size: 9, weight: .semibold))
                .lineLimit(1).minimumScaleFactor(0.8)
        }
        .foregroundStyle(selected ? CosignTheme.purple : muted.opacity(disabled ? 0.55 : 1))
        .frame(maxWidth: .infinity, minHeight: 56)
        .background(selected ? CosignTheme.lavenderWash : Color.clear,
                    in: RoundedRectangle(cornerRadius: 15))
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityHint(disabled ? "Not available yet" : "")
    }

    private var profileCard: some View {
        HStack(spacing: 14) {
            Text(creatorName.trimmingCharacters(in: .whitespacesAndNewlines).first.map(String.init)?.uppercased() ?? "C")
                .font(.title2.weight(.bold)).foregroundStyle(CosignTheme.purple)
                .frame(width: 58, height: 58).background(CosignTheme.lavenderWash, in: Circle())
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(creatorName.isEmpty ? "Creator" : creatorName)
                    .font(.headline).foregroundStyle(ink).accessibilityAddTraits(.isHeader)
                Text("Creator account").font(.caption).foregroundStyle(muted)
            }
            Spacer(minLength: 0)
            NavigationLink {
                CreatorProfileEditorView(appearance: appearance,
                                         onAppearanceChanged: onAppearanceChanged)
            } label: {
                Text("Edit").font(.caption.weight(.bold)).frame(minWidth: 44, minHeight: 44)
            }
            .accessibilityLabel("Edit Creator profile")
        }
        .padding(15).background(surface, in: RoundedRectangle(cornerRadius: 18))
        .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(
            dark ? Color.white.opacity(0.12) : CosignTheme.lavenderWash, lineWidth: 1
        ))
    }

    private func sectionTitle(_ eyebrow: String, title: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(eyebrow.uppercased()).font(.system(size: 10, weight: .bold))
                .tracking(0.8).foregroundStyle(CosignTheme.purple)
            Text(title).font(.title3.weight(.bold)).foregroundStyle(ink)
                .accessibilityAddTraits(.isHeader)
        }
        .padding(.top, 8)
    }

    private func unavailableCard(title: String, detail: String) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(ink)
            Text(detail).font(.footnote).foregroundStyle(muted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading).padding(16)
        .background(surface, in: RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(
            dark ? Color.white.opacity(0.12) : CosignTheme.lavenderWash, lineWidth: 1
        ))
    }

    private func actionRow(_ title: String, detail: String, icon: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon).font(.system(size: 18, weight: .medium))
                .foregroundStyle(CosignTheme.purple).frame(width: 34, height: 36)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(ink)
                Text(detail).font(.caption).foregroundStyle(muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 3)
            Image(systemName: "chevron.right").font(.caption.weight(.bold))
                .foregroundStyle(muted).accessibilityHidden(true)
        }
        .frame(maxWidth: .infinity, minHeight: 60, alignment: .leading)
        .contentShape(Rectangle()).padding(.horizontal, 14)
    }

    private func colorScheme(for appearance: CosignAppearance) -> ColorScheme? {
        switch appearance {
        case .light: .light
        case .dark: .dark
        case .system: nil
        }
    }
}

private struct CreatorWalletView: View {
    let appearance: CosignAppearance
    let boardReady: Bool
    let communityReady: Bool
    let dealsReady: Bool
    let onOpenDesk: () -> Void
    let onOpenBoard: () -> Void
    let onOpenCommunity: () -> Void
    let onOpenDeals: () -> Void
    let onOpenTraining: () -> Void
    let onOpenOffice: () -> Void

    @Environment(\.colorScheme) private var colorScheme

    private var dark: Bool { colorScheme == .dark }
    private var ink: Color { dark ? CosignTheme.darkInk : CosignTheme.ink }
    private var muted: Color { dark ? CosignTheme.darkMuted : CosignTheme.muted }
    private var canvas: Color { dark ? CosignTheme.darkCanvas : CosignTheme.canvas }
    private var surface: Color { dark ? CosignTheme.darkSurface : .white }

    var body: some View {
        ZStack {
            canvas.ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Button(action: onOpenOffice) {
                        Label("Back to Office", systemImage: "chevron.left")
                            .font(.subheadline.weight(.semibold)).frame(minHeight: 44)
                    }
                    .buttonStyle(.plain).foregroundStyle(CosignTheme.purple)

                    VStack(alignment: .leading, spacing: 5) {
                        Text("PAYMENTS").font(.system(size: 10, weight: .bold))
                            .tracking(0.8).foregroundStyle(CosignTheme.purple)
                        Text("Wallet").font(.system(size: 32, weight: .bold)).tracking(-0.9)
                            .foregroundStyle(ink).accessibilityAddTraits(.isHeader)
                    }

                    Text("Payment records will appear here when Cosign’s payment service is approved and connected.")
                        .font(.subheadline).foregroundStyle(muted)
                        .fixedSize(horizontal: false, vertical: true)

                    VStack(alignment: .leading, spacing: 9) {
                        Text("Available to withdraw").font(.subheadline.weight(.semibold))
                            .foregroundStyle(Color.white.opacity(0.9))
                        Text("Not available").font(.system(size: 32, weight: .bold)).tracking(-0.8)
                            .foregroundStyle(.white).accessibilityAddTraits(.isHeader)
                        Text("No verified balance is available to show.")
                            .font(.caption).foregroundStyle(Color.white.opacity(0.84))
                        Button {} label: {
                            Text("Withdraw to bank").font(.subheadline.weight(.bold))
                                .frame(minWidth: 44, minHeight: 46).padding(.horizontal, 13)
                        }
                        .disabled(true)
                        .buttonStyle(.plain)
                        .foregroundStyle(CosignTheme.ink)
                        .background(CosignTheme.lavenderWash, in: Capsule())
                        .accessibilityHint("Withdrawals are unavailable until payment and payout services are ready")
                        Text("Withdrawals are unavailable until payment and payout services are ready.")
                            .font(.caption2).foregroundStyle(Color.white.opacity(0.84))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading).padding(20)
                    .background(LinearGradient(
                        colors: [Color(red: 64.0 / 255, green: 38.0 / 255, blue: 115.0 / 255),
                                 Color(red: 97.0 / 255, green: 70.0 / 255, blue: 158.0 / 255)],
                        startPoint: .topLeading, endPoint: .bottomTrailing
                    ), in: RoundedRectangle(cornerRadius: 19))
                    .overlay(RoundedRectangle(cornerRadius: 19).strokeBorder(Color.white.opacity(0.22), lineWidth: 1))

                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                        walletMeasure("Pending", detail: "Not available")
                        walletMeasure("Lifetime earnings", detail: "Not available")
                    }

                    sectionTitle("Earnings", title: "By category")
                    VStack(spacing: 0) {
                        walletCategory("TikTok Shop")
                        Divider().padding(.leading, 15)
                        walletCategory("UGC")
                        Divider().padding(.leading, 15)
                        walletCategory("Meta Ads")
                    }
                    .background(surface, in: RoundedRectangle(cornerRadius: 16))
                    .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(
                        dark ? Color.white.opacity(0.12) : CosignTheme.lavenderWash, lineWidth: 1
                    ))
                    Text("Category totals will be shown only when they can be verified from real payment records.")
                        .font(.caption).foregroundStyle(muted).fixedSize(horizontal: false, vertical: true)

                    sectionTitle("Activity", title: "Transactions")
                    emptyCard(
                        title: "Payment history isn’t available yet.",
                        detail: "No transaction or withdrawal records are shown until Cosign can verify them."
                    )

                    sectionTitle("Payouts", title: "Payout destination")
                    emptyCard(
                        title: "No payout destination is connected.",
                        detail: "Cosign will show a destination here after a supported payout service is approved and set up."
                    )
                    Text("The minimum withdrawal is $15 once withdrawals become available.")
                        .font(.caption).foregroundStyle(muted).fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: 620, alignment: .leading).frame(maxWidth: .infinity)
                .padding(.horizontal, 18).padding(.top, 20).padding(.bottom, 24)
            }
            .scrollIndicators(.hidden)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { navigationBar }
        .toolbar(.hidden, for: .navigationBar)
        .navigationBarBackButtonHidden(true)
        .preferredColorScheme(colorScheme(for: appearance))
    }

    private var navigationBar: some View {
        HStack(spacing: 0) {
            Button(action: onOpenDesk) { navItem("Desk", icon: "house") }.buttonStyle(.plain)
            if boardReady {
                Button(action: onOpenBoard) { navItem("Board", icon: "rectangle.stack") }.buttonStyle(.plain)
            } else { navItem("Board", icon: "rectangle.stack", disabled: true) }
            if communityReady {
                Button(action: onOpenCommunity) { navItem("Community", icon: "person.2") }.buttonStyle(.plain)
            } else { navItem("Community", icon: "person.2", disabled: true) }
            if dealsReady {
                Button(action: onOpenDeals) { navItem("Deals", icon: "briefcase") }.buttonStyle(.plain)
            } else { navItem("Deals", icon: "briefcase", disabled: true) }
            Button(action: onOpenTraining) { navItem("Training", icon: "book.closed") }.buttonStyle(.plain)
            Button(action: onOpenOffice) { navItem("Office", icon: "person.crop.circle", selected: true) }.buttonStyle(.plain)
        }
        .padding(6).background(surface, in: RoundedRectangle(cornerRadius: 21))
        .overlay(RoundedRectangle(cornerRadius: 21).strokeBorder(
            dark ? Color.white.opacity(0.1) : CosignTheme.lavenderWash, lineWidth: 1
        ))
        .padding(.horizontal, 10).padding(.bottom, 5)
    }

    private func navItem(_ title: String, icon: String, selected: Bool = false,
                         disabled: Bool = false) -> some View {
        VStack(spacing: 4) {
            Image(systemName: icon).font(.system(size: 19))
            Text(title).font(.system(size: 9, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.8)
        }
        .foregroundStyle(selected ? CosignTheme.purple : muted.opacity(disabled ? 0.55 : 1))
        .frame(maxWidth: .infinity, minHeight: 56)
        .background(selected ? CosignTheme.lavenderWash : Color.clear, in: RoundedRectangle(cornerRadius: 15))
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityHint(disabled ? "Not available yet" : "")
    }

    private func walletMeasure(_ title: String, detail: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.caption.weight(.semibold)).foregroundStyle(muted)
            Text(detail).font(.subheadline.weight(.bold)).foregroundStyle(ink)
        }
        .frame(maxWidth: .infinity, minHeight: 72, alignment: .leading).padding(14)
        .background(surface, in: RoundedRectangle(cornerRadius: 15))
        .overlay(RoundedRectangle(cornerRadius: 15).strokeBorder(
            dark ? Color.white.opacity(0.12) : CosignTheme.lavenderWash, lineWidth: 1
        ))
    }

    private func walletCategory(_ title: String) -> some View {
        HStack(spacing: 12) {
            Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(ink)
            Spacer(minLength: 8)
            Text("Not available").font(.caption.weight(.semibold)).foregroundStyle(muted)
        }
        .frame(minHeight: 52).padding(.horizontal, 15)
    }

    private func sectionTitle(_ eyebrow: String, title: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(eyebrow.uppercased()).font(.system(size: 10, weight: .bold))
                .tracking(0.8).foregroundStyle(CosignTheme.purple)
            Text(title).font(.title3.weight(.bold)).foregroundStyle(ink)
                .accessibilityAddTraits(.isHeader)
        }
        .padding(.top, 8)
    }

    private func emptyCard(title: String, detail: String) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(ink)
            Text(detail).font(.footnote).foregroundStyle(muted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading).padding(16)
        .background(surface, in: RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(
            dark ? Color.white.opacity(0.12) : CosignTheme.lavenderWash, lineWidth: 1
        ))
    }

    private func colorScheme(for appearance: CosignAppearance) -> ColorScheme? {
        switch appearance {
        case .light: .light
        case .dark: .dark
        case .system: nil
        }
    }
}

struct BrandDeskView: View {
    let workspaceID: UUID
    let brandName: String
    @State private var appearance: CosignAppearance
    let onAppearanceChanged: (CosignAppearance) -> Void

    init(workspaceID: UUID, brandName: String, appearance: CosignAppearance,
         onAppearanceChanged: @escaping (CosignAppearance) -> Void = { _ in }) {
        self.workspaceID = workspaceID
        self.brandName = brandName
        _appearance = State(initialValue: appearance)
        self.onAppearanceChanged = onAppearanceChanged
    }

    private enum Destination: Hashable {
        case campaigns
        case creators
        case contracts
        case inbox
        case profile
    }

    @Environment(\.colorScheme) private var colorScheme
    @State private var path: [Destination] = []
    @State private var campaigns: [BrandCampaignSummary] = []
    @State private var creatorPreviewRows: [BrandDiscoverableCreator] = []
    @State private var creatorPortraits: [UUID: URL] = [:]
    @State private var creatorsLoading = true
    @State private var creatorsFailed = false
    @State private var creatorGeneration = 0
    @State private var loading = true
    @State private var failed = false
    @State private var unreadCount: Int?
    @State private var notificationsFailed = false
    @State private var generation = 0

    private var dark: Bool { colorScheme == .dark }
    private var ink: Color { dark ? CosignTheme.darkInk : CosignTheme.ink }
    private var muted: Color { dark ? CosignTheme.darkMuted : CosignTheme.muted }
    private var surface: Color { dark ? CosignTheme.darkSurface : .white }
    private var campaignManagementReady: Bool { Self.flag("COSIGN_ENABLE_BRAND_CAMPAIGNS_PREVIEW") }
    private var creatorsReady: Bool { Self.flag("COSIGN_ENABLE_BRAND_CREATORS_PREVIEW") }
    private var inboxReady: Bool { Self.flag("COSIGN_ENABLE_BRAND_INBOX_PREVIEW") }
    private var contractsReady: Bool {
        Self.flag("COSIGN_ENABLE_BRAND_CONTRACTS_PREVIEW") && campaignManagementReady && inboxReady
    }
    private var notificationsReady: Bool {
        Self.flag("COSIGN_ENABLE_NOTIFICATIONS_PREVIEW") && inboxReady &&
        Self.flag("COSIGN_ENABLE_CAMPAIGN_ROOM_PREVIEW") &&
        Self.flag("COSIGN_ENABLE_BRAND_APPLICANT_DEEPLINK_PREVIEW")
    }

    private var openCount: Int {
        campaigns.filter { $0.campaign_state == .published || $0.campaign_state == .paused }.count
    }
    private var reviewCount: Int { campaigns.reduce(0) { $0 + $1.pending_review_count } }

    var body: some View {
        NavigationStack(path: $path) {
            ZStack {
                (dark ? CosignTheme.darkCanvas : CosignTheme.canvas).ignoresSafeArea()
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        header
                        microLabel("Brand overview").padding(.top, 27)
                        Text(brandName).font(.system(size: 31, weight: .bold)).tracking(-0.8)
                            .foregroundStyle(ink).lineLimit(2).accessibilityAddTraits(.isHeader)
                            .padding(.top, 4)
                        performanceCard.padding(.top, 20)
                        sectionHeading("Current priorities", eyebrow: "Brand overview")
                            .padding(.top, 28)
                        priorities.padding(.top, 12)
                        sectionHeading("Campaigns", eyebrow: "Latest activity").padding(.top, 28)
                        campaignList.padding(.top, 12)
                        if creatorsReady {
                            sectionHeading("Creators to explore", eyebrow: "Published profiles")
                                .padding(.top, 28)
                            creatorPreview.padding(.top, 12)
                        }
                        if contractsReady {
                            NavigationLink(value: Destination.contracts) {
                                HStack(spacing: 12) {
                                    Image(systemName: "doc.text").font(.title3)
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text("Unsent contract drafts").font(.headline)
                                        Text("Prepare private terms for accepted work.")
                                            .font(.footnote).foregroundStyle(muted)
                                    }
                                    Spacer()
                                    Image(systemName: "arrow.right").foregroundStyle(CosignTheme.purple)
                                }
                                .padding(15).background(surface, in: RoundedRectangle(cornerRadius: 16))
                            }
                            .buttonStyle(.plain).padding(.top, 27)
                        }
                        unavailablePanel(
                            title: "Payouts and verified analytics are not available yet.",
                            detail: "Cosign has not connected a payment processor or social analytics providers."
                        ).padding(.top, 27)
                        DeskDiscordSupportCard(dark: dark, ink: ink, muted: muted, surface: surface)
                            .padding(.top, 16)
                    }
                    .frame(maxWidth: 620, alignment: .leading).frame(maxWidth: .infinity)
                    .padding(.horizontal, 18).padding(.top, 20).padding(.bottom, 32)
                }
                .scrollIndicators(.hidden)
            }
            .safeAreaInset(edge: .bottom, spacing: 0) { navigationBar }
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(for: Destination.self) { destination in
                switch destination {
                case .campaigns:
                    BrandCampaignsView(
                        workspaceID: workspaceID,
                        brandName: brandName,
                        onOpenDesk: { path.removeAll() },
                        onOpenCreators: creatorsReady ? { path = [.creators] } : nil,
                        onOpenContracts: contractsReady ? { path = [.contracts] } : nil,
                        onOpenInbox: inboxReady ? { path = [.inbox] } : nil
                    ).preferredColorScheme(colorScheme(for: appearance))
                case .creators:
                    BrandCreatorDiscoveryView(
                        workspaceID: workspaceID,
                        brandName: brandName,
                        onOpenDesk: { path.removeAll() },
                        onOpenCampaigns: campaignManagementReady ? { path = [.campaigns] } : nil,
                        onOpenContracts: contractsReady ? { path = [.contracts] } : nil,
                        onOpenInbox: inboxReady ? { path = [.inbox] } : nil
                    ).preferredColorScheme(colorScheme(for: appearance))
                case .contracts:
                    BrandContractsView(
                        workspaceID: workspaceID,
                        brandName: brandName,
                        onOpenDesk: { path.removeAll() },
                        onOpenCampaigns: campaignManagementReady ? { path = [.campaigns] } : nil,
                        onOpenCreators: creatorsReady ? { path = [.creators] } : nil,
                        onOpenInbox: inboxReady ? { path = [.inbox] } : nil
                    ).preferredColorScheme(colorScheme(for: appearance))
                case .inbox:
                    BrandPrivateInboxView(
                        workspaceID: workspaceID,
                        brandName: brandName,
                        onOpenDesk: { path.removeAll() },
                        onOpenCampaigns: campaignManagementReady ? { path = [.campaigns] } : nil,
                        onOpenCreators: creatorsReady ? { path = [.creators] } : nil,
                        onOpenContracts: contractsReady ? { path = [.contracts] } : nil
                    )
                        .preferredColorScheme(colorScheme(for: appearance))
                case .profile:
                    BrandProfileEditorView(
                        workspaceID: workspaceID,
                        appearance: appearance,
                        onAppearanceChanged: { value in
                            appearance = value
                            onAppearanceChanged(value)
                        }
                    )
                        .preferredColorScheme(colorScheme(for: appearance))
                }
            }
        }
        .preferredColorScheme(colorScheme(for: appearance))
        .task(id: workspaceID) { await refresh() }
        .task(id: workspaceID) {
            if creatorsReady { await refreshCreatorPreview() }
        }
    }

    private var header: some View {
        HStack {
            Image("CosignWordmark").renderingMode(dark ? .template : .original)
                .resizable().scaledToFit().frame(width: 126).foregroundStyle(ink)
                .accessibilityLabel("Cosign")
            Spacer()
            if notificationsReady {
                if notificationsFailed {
                    Image(systemName: "bell.badge").foregroundStyle(muted)
                        .accessibilityLabel("Notifications unavailable")
                } else {
                    InAppNotificationBellLink(role: .brand)
                        .overlay(alignment: .topTrailing) {
                            if let unreadCount, unreadCount > 0 {
                                Text(unreadCount > 99 ? "99+" : "\(unreadCount)")
                                    .font(.system(size: 9, weight: .bold)).foregroundStyle(.white)
                                    .padding(4).background(CosignTheme.purple, in: Circle())
                                    .offset(x: 3, y: -4)
                            }
                        }
                }
            }
            Text(brandName).font(.caption.weight(.semibold)).foregroundStyle(muted).lineLimit(1)
            NavigationLink(value: Destination.profile) {
                Image(systemName: "person.crop.circle")
                    .font(.system(size: 22)).frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Edit Brand profile")
        }
        .frame(height: 44)
    }

    private var performanceCard: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack {
                sectionHeading("Performance by deal type", eyebrow: "Campaign portfolio")
                Spacer(minLength: 0)
                if campaignManagementReady {
                    NavigationLink(value: Destination.campaigns) {
                        Text("Manage").font(.caption.weight(.bold)).foregroundStyle(CosignTheme.purple)
                    }
                }
            }
            HStack(spacing: 8) {
                categoryCount(.tiktokShop, label: "TikTok Shop")
                categoryCount(.ugc, label: "UGC")
                categoryCount(.metaAds, label: "Meta Ads")
            }
            if !loading && !failed {
                Text("Counts use the \(campaigns.count) most recently updated campaigns available to this workspace.")
                    .font(.caption2).foregroundStyle(muted)
            }
            unavailablePanel(
                title: "Sales and creator performance metrics are not connected yet.",
                detail: "GMV, videos, and ROAS will appear only when approved providers supply verified data."
            )
        }
        .padding(16).background(surface, in: RoundedRectangle(cornerRadius: 18))
        .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(
            dark ? Color.white.opacity(0.1) : CosignTheme.lavenderWash, lineWidth: 1
        ))
    }

    private var priorities: some View {
        Group {
            if loading { statePanel("Loading campaign priorities…") }
            else if failed {
                VStack(spacing: 9) { statePanel("Campaign summaries could not load."); retryButton }
            } else if priorityCampaigns.isEmpty {
                emptyPanel(title: "Nothing needs attention right now",
                          detail: "New applications and campaign setup tasks will appear here.")
            } else {
                LazyVStack(spacing: 11) {
                    ForEach(priorityCampaigns) { campaign in
                        campaignCard(campaign, priority: true)
                    }
                }
            }
        }
    }

    private var campaignList: some View {
        Group {
            if loading { statePanel("Loading campaigns…") }
            else if failed { EmptyView() }
            else if campaigns.isEmpty {
                emptyPanel(title: "Your workspace is ready",
                          detail: "Create your first TikTok Shop, UGC, or Meta Ads campaign when campaign management is available.")
            } else {
                LazyVStack(spacing: 11) {
                    ForEach(Array(campaigns.prefix(5))) { campaign in campaignCard(campaign, priority: false) }
                }
            }
        }
    }

    @ViewBuilder private var creatorPreview: some View {
        if creatorsLoading {
            statePanel("Loading published Creators…")
        } else if creatorsFailed {
            VStack(spacing: 9) {
                statePanel("Creators couldn't load for this workspace.")
                Button("Try again") { Task { await refreshCreatorPreview() } }
                    .buttonStyle(.borderedProminent).tint(CosignTheme.purple)
                    .frame(minHeight: 44)
            }
        } else if creatorPreviewRows.isEmpty {
            emptyPanel(
                title: "No published Creators to show yet",
                detail: "Creator profiles will appear here when people publish them and discovery is available."
            )
        } else {
            VStack(spacing: 0) {
                ForEach(creatorPreviewRows) { creator in
                    NavigationLink {
                        PublishedProfileView(handle: creator.creator_handle)
                            .preferredColorScheme(colorScheme(for: appearance))
                    } label: {
                        HStack(spacing: 12) {
                            creatorPreviewPortrait(creator)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(creator.creator_display_name)
                                    .font(.subheadline.weight(.semibold)).foregroundStyle(ink)
                                    .lineLimit(1)
                                Text("@\(creator.creator_handle)")
                                    .font(.caption).foregroundStyle(muted).lineLimit(1)
                                if let detail = creatorPreviewDetail(creator) {
                                    Text(detail)
                                        .font(.caption2).foregroundStyle(muted).lineLimit(1)
                                }
                            }
                            Spacer(minLength: 8)
                            Text("View")
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(CosignTheme.purple)
                        }
                        .padding(.horizontal, 14)
                        .frame(minHeight: 74)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("View \(creator.creator_display_name)'s profile")
                    if creator.id != creatorPreviewRows.last?.id {
                        Divider().padding(.leading, 70)
                    }
                }
            }
            .background(surface, in: RoundedRectangle(cornerRadius: 18))
            .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(
                dark ? Color.white.opacity(0.1) : CosignTheme.lavenderWash, lineWidth: 1
            ))
            NavigationLink(value: Destination.creators) {
                Label("Explore more Creators", systemImage: "arrow.right")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(CosignTheme.purple)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            }
            .padding(.top, 6)
        }
    }

    private func creatorPreviewPortrait(_ creator: BrandDiscoverableCreator) -> some View {
        Group {
            if let url = creatorPortraits[creator.id] {
                AsyncImage(url: url) { phase in
                    if let image = phase.image { image.resizable().scaledToFill() }
                    else { creatorPreviewInitial(creator) }
                }
            } else {
                creatorPreviewInitial(creator)
            }
        }
        .frame(width: 44, height: 44)
        .clipShape(Circle())
        .accessibilityHidden(true)
    }

    private func creatorPreviewInitial(_ creator: BrandDiscoverableCreator) -> some View {
        Text(String(creator.creator_display_name.prefix(1)).uppercased())
            .font(.headline.weight(.bold))
            .foregroundStyle(CosignTheme.purple)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(CosignTheme.lavenderWash)
    }

    private func creatorPreviewDetail(_ creator: BrandDiscoverableCreator) -> String? {
        let niches = creator.creator_niches.prefix(2).joined(separator: " · ")
        if !niches.isEmpty { return niches }
        let campaignTypes = creator.creator_campaign_types.prefix(2).map(typeLabel)
            .joined(separator: " · ")
        return campaignTypes.isEmpty ? nil : campaignTypes
    }

    private var priorityCampaigns: [BrandCampaignSummary] {
        campaigns.filter { $0.pending_review_count > 0 || $0.campaign_state == .draft || $0.campaign_state == .pendingChecks }
            .sorted { left, right in
                if left.pending_review_count != right.pending_review_count {
                    return left.pending_review_count > right.pending_review_count
                }
                return left.updated_at > right.updated_at
            }
            .prefix(5).map { $0 }
    }

    private func categoryCount(_ type: CosignCampaignType, label: String) -> some View {
        let count = failed ? nil : campaigns.filter { $0.campaign_type == type }.count
        return VStack(alignment: .leading, spacing: 7) {
            Text(label).font(.system(size: 10, weight: .semibold)).foregroundStyle(muted)
                .lineLimit(2).fixedSize(horizontal: false, vertical: true)
            if loading { ProgressView().controlSize(.small) }
            else { Text(failed ? "—" : "\(count ?? 0)").font(.title3.weight(.bold)).foregroundStyle(ink) }
        }
        .frame(maxWidth: .infinity, minHeight: 60, alignment: .leading)
        .padding(10).background(dark ? CosignTheme.darkCanvas : CosignTheme.canvas,
                               in: RoundedRectangle(cornerRadius: 12))
        .accessibilityElement(children: .combine)
    }

    private func campaignCard(_ campaign: BrandCampaignSummary, priority: Bool) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text(typeLabel(campaign.campaign_type)).font(.caption2.weight(.bold))
                    .foregroundStyle(CosignTheme.purple).padding(.horizontal, 8).padding(.vertical, 5)
                    .background(CosignTheme.lavenderWash, in: Capsule())
                Spacer()
                Text(stateLabel(campaign.campaign_state)).font(.caption.weight(.semibold)).foregroundStyle(muted)
            }
            Text(nonempty(campaign.title) ?? nonempty(campaign.latest_draft_title) ?? "Untitled campaign")
                .font(.headline).foregroundStyle(ink).fixedSize(horizontal: false, vertical: true)
            Text(priority && campaign.pending_review_count > 0
                 ? "\(campaign.pending_review_count) application\(campaign.pending_review_count == 1 ? "" : "s") need review"
                 : "\(campaign.pending_review_count) awaiting review · \(campaign.applicant_count) applicants")
                .font(.footnote).foregroundStyle(muted)
            if campaignManagementReady {
                NavigationLink(value: Destination.campaigns) {
                    Label(priority ? "Open campaign" : "Manage campaign", systemImage: "arrow.right")
                        .font(.footnote.weight(.semibold)).foregroundStyle(CosignTheme.purple)
                        .frame(minHeight: 44)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading).padding(15)
        .background(surface, in: RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(
            dark ? Color.white.opacity(0.1) : CosignTheme.lavenderWash, lineWidth: 1
        ))
    }

    private var navigationBar: some View {
        HStack(spacing: 2) {
            navItem("Desk", icon: "house", selected: true)
            if campaignManagementReady {
                NavigationLink(value: Destination.campaigns) {
                    navItem("Campaigns", icon: "rectangle.stack")
                }.buttonStyle(.plain)
            } else { navItem("Campaigns", icon: "rectangle.stack", disabled: true) }
            if creatorsReady {
                NavigationLink(value: Destination.creators) {
                    navItem("Creators", icon: "person.2")
                }.buttonStyle(.plain)
            } else { navItem("Creators", icon: "person.2", disabled: true) }
            if contractsReady {
                NavigationLink(value: Destination.contracts) {
                    navItem("Contracts", icon: "doc.text")
                }.buttonStyle(.plain)
            } else { navItem("Contracts", icon: "doc.text", disabled: true) }
            if inboxReady {
                NavigationLink(value: Destination.inbox) {
                    navItem("Inbox", icon: "tray")
                }.buttonStyle(.plain)
            } else { navItem("Inbox", icon: "tray", disabled: true) }
        }
        .padding(6).background(surface, in: RoundedRectangle(cornerRadius: 21))
        .overlay(RoundedRectangle(cornerRadius: 21).strokeBorder(
            dark ? Color.white.opacity(0.1) : CosignTheme.lavenderWash, lineWidth: 1
        ))
        .padding(.horizontal, 10).padding(.bottom, 7)
    }

    private func navItem(_ title: String, icon: String, selected: Bool = false,
                         disabled: Bool = false) -> some View {
        VStack(spacing: 4) {
            Image(systemName: icon).font(.system(size: 19))
            Text(title).font(.system(size: 9, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.8)
        }
        .foregroundStyle(selected ? CosignTheme.purple : muted.opacity(disabled ? 0.55 : 1))
        .frame(maxWidth: .infinity, minHeight: 52)
        .background(selected ? CosignTheme.lavenderWash : Color.clear,
                    in: RoundedRectangle(cornerRadius: 15))
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityHint(disabled ? "Not available yet" : "")
    }

    private var retryButton: some View {
        Button("Try again") { Task { await refresh() } }
            .buttonStyle(.borderedProminent).tint(CosignTheme.purple).frame(minHeight: 44)
    }

    @MainActor private func refreshCreatorPreview() async {
        creatorGeneration += 1
        let request = creatorGeneration
        creatorsLoading = true
        creatorsFailed = false
        creatorPreviewRows = []
        creatorPortraits = [:]
        do {
            guard case .ready(let resolvedID, _, _) = try await OnboardingResumeService.brand(
                selectedWorkspaceID: workspaceID
            ), resolvedID == workspaceID else {
                throw OnboardingResumeError.workspaceUnavailable
            }
            let page = try await BrandCreatorDiscoveryService.list(
                workspaceID: workspaceID, limit: 4
            )
            guard !Task.isCancelled, request == creatorGeneration else { return }
            creatorPreviewRows = page.creators
            creatorsLoading = false
            for creator in page.creators {
                guard !Task.isCancelled, request == creatorGeneration else { return }
                if let url = await BrandCreatorDiscoveryService.portraitURL(for: creator) {
                    guard !Task.isCancelled, request == creatorGeneration else { return }
                    creatorPortraits[creator.id] = url
                }
            }
        } catch {
            guard !Task.isCancelled, request == creatorGeneration else { return }
            creatorsLoading = false
            creatorsFailed = true
        }
    }

    private func refresh() async {
        generation += 1
        let request = generation
        loading = true; failed = false; notificationsFailed = false
        do {
            guard case .ready(let resolvedID, _, _) = try await OnboardingResumeService.brand(
                selectedWorkspaceID: workspaceID
            ), resolvedID == workspaceID else {
                throw OnboardingResumeError.workspaceUnavailable
            }
            campaigns = try await BrandCampaignSummariesService.list(workspaceID: workspaceID, limit: 20).campaigns
            if notificationsReady {
                do { unreadCount = try await InAppNotificationsService.unreadCount(role: .brand) }
                catch { unreadCount = nil; notificationsFailed = true }
            }
            guard request == generation else { return }
            loading = false
        } catch {
            guard request == generation else { return }
            failed = true; loading = false; campaigns = []
        }
    }

    private func sectionHeading(_ title: String, eyebrow: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            microLabel(eyebrow)
            Text(title).font(.title3.weight(.bold)).foregroundStyle(ink)
                .accessibilityAddTraits(.isHeader)
        }
    }

    private func microLabel(_ value: String) -> some View {
        Text(value.uppercased()).font(.system(size: 10, weight: .bold))
            .tracking(0.8).foregroundStyle(dark ? CosignTheme.darkMuted : CosignTheme.muted)
    }

    private func statePanel(_ value: String) -> some View {
        Text(value).font(.subheadline).foregroundStyle(muted)
            .frame(maxWidth: .infinity, minHeight: 110)
            .background(surface, in: RoundedRectangle(cornerRadius: 16))
    }

    private func emptyPanel(title: String, detail: String) -> some View {
        VStack(spacing: 7) {
            Text(title).font(.headline).foregroundStyle(ink)
            Text(detail).font(.footnote).foregroundStyle(muted).multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity, minHeight: 118).padding(14)
        .background(surface, in: RoundedRectangle(cornerRadius: 16))
    }

    private func unavailablePanel(title: String, detail: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.subheadline.weight(.bold)).foregroundStyle(ink)
            Text(detail).font(.footnote).foregroundStyle(muted).fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading).padding(16)
        .background(surface.opacity(dark ? 0.8 : 0.74), in: RoundedRectangle(cornerRadius: 16))
    }

    private func typeLabel(_ type: CosignCampaignType) -> String {
        switch type { case .tiktokShop: "TikTok Shop"; case .ugc: "UGC"; case .metaAds: "Meta Ads" }
    }

    private func stateLabel(_ state: BrandCampaignState) -> String {
        switch state {
        case .draft: "Draft"; case .pendingChecks: "Pending checks"; case .published: "Published"
        case .paused: "Paused"; case .filledOrClosed: "Filled or closed"; case .archived: "Archived"
        case .removed: "Removed"
        }
    }

    private func nonempty(_ value: String?) -> String? {
        guard let value else { return nil }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private func colorScheme(for value: CosignAppearance) -> ColorScheme? {
        switch value { case .light: .light; case .dark: .dark; case .system: nil }
    }

    private static func flag(_ key: String) -> Bool {
        let value = Bundle.main.object(forInfoDictionaryKey: key)
        return value as? String == "YES" || value as? Bool == true
    }
}
