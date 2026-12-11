import SwiftUI
import Supabase

enum CreatorYouTubeConnectionStatusRetentionPolicy {
    static func shouldPreserveAfterFailure(
        loadedOwnerID: UUID?,
        expectedOwnerID: UUID?,
        activeOwnerID: UUID?,
        isAccountChange: Bool
    ) -> Bool {
        guard !isAccountChange, let expectedOwnerID else { return false }
        return loadedOwnerID == expectedOwnerID && activeOwnerID == expectedOwnerID
    }
}

enum CreatorInstagramPerformanceConnectionStatusPolicy {
    static func shouldPreserveAfterFailure(
        loadedOwnerID: UUID?,
        expectedOwnerID: UUID?,
        activeOwnerID: UUID?,
        isAccountChange: Bool
    ) -> Bool {
        guard !isAccountChange, let expectedOwnerID else { return false }
        return loadedOwnerID == expectedOwnerID && activeOwnerID == expectedOwnerID
    }
}

enum CreatorTikTokPerformanceConnectionStatusPolicy {
    static func shouldPreserveAfterFailure(
        loadedOwnerID: UUID?,
        expectedOwnerID: UUID?,
        activeOwnerID: UUID?,
        isAccountChange: Bool
    ) -> Bool {
        guard !isAccountChange, let expectedOwnerID else { return false }
        return loadedOwnerID == expectedOwnerID && activeOwnerID == expectedOwnerID
    }
}

enum CreatorTikTokPerformancePermissionPolicy {
    static func shouldOfferPermissionForEmptyReport(
        states: [CosignSocialConnectionState],
        performanceConfigured: Bool
    ) -> Bool {
        performanceConfigured
            && states.contains { [.connected, .healthy, .permissionLimited].contains($0) }
    }
}

struct CreatorInstagramPerformanceConnection: Identifiable, Equatable {
    let id: UUID
    let displayHandle: String
}

enum CreatorInstagramPerformanceConnectionPolicy {
    static func refreshableConnection(
        id: UUID,
        displayHandle: String?,
        platform: String,
        state: String
    ) -> CreatorInstagramPerformanceConnection? {
        guard platform == "instagram",
              ["connected", "healthy"].contains(state) else {
            return nil
        }
        let handle = displayHandle?.trimmingCharacters(in: .whitespacesAndNewlines)
        return CreatorInstagramPerformanceConnection(
            id: id,
            displayHandle: handle.flatMap { $0.isEmpty ? nil : $0 } ?? "Connected Instagram account"
        )
    }
}

private struct CreatorPerformanceAccountHeader<Identity: View, Action: View>: View {
    let isAccessibilitySize: Bool
    let compactSpacing: CGFloat
    let minimumSpacer: CGFloat
    let identity: Identity
    let action: Action

    init(
        isAccessibilitySize: Bool,
        compactSpacing: CGFloat,
        minimumSpacer: CGFloat,
        @ViewBuilder identity: () -> Identity,
        @ViewBuilder action: () -> Action
    ) {
        self.isAccessibilitySize = isAccessibilitySize
        self.compactSpacing = compactSpacing
        self.minimumSpacer = minimumSpacer
        self.identity = identity()
        self.action = action()
    }

    var body: some View {
        Group {
            if isAccessibilitySize {
                VStack(alignment: .leading, spacing: 8) {
                    identity.frame(maxWidth: .infinity, alignment: .leading)
                    action.frame(maxWidth: .infinity, minHeight: 44)
                        .contentShape(Rectangle())
                }
            } else {
                HStack(alignment: .top, spacing: compactSpacing) {
                    identity
                    Spacer(minLength: minimumSpacer)
                    action
                }
            }
        }
    }
}

private func creatorPerformanceMetricColumns(isAccessibilitySize: Bool) -> [GridItem] {
    let count = isAccessibilitySize ? 1 : 2
    return Array(repeating: GridItem(.flexible()), count: count)
}

struct CreatorPerformanceView: View {
    let appearance: CosignAppearance

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.cosignWorkspaceHeaderIsPresented) private var workspaceHeaderIsPresented
    @State private var accounts: [CreatorPerformanceAccount] = []
    @State private var loading = true
    @State private var loadFailed = false
    @State private var busyConnectionID: UUID?
    @State private var connecting = false
    @State private var message: String?
    @State private var messageIsError = false
    @State private var ownerID: UUID?
    @State private var tikTokConnectionStatus: CreatorSocialConnectionStatus = .unavailable
    @State private var tikTokConnections: [CreatorSocialConnection] = []
    @State private var loadRequestID = UUID()
    @State private var operationID = UUID()
    @State private var expandedTikTokVideoAccountIDs = Set<UUID>()
    @State private var pendingTikTokSession: EmailRecoverySessionPolicy.Identity?

    private var dark: Bool { appearance == .dark || (appearance == .system && colorScheme == .dark) }
    private var ink: Color { dark ? CosignTheme.darkInk : CosignTheme.ink }
    private var muted: Color { dark ? CosignTheme.darkMuted : CosignTheme.muted }
    private var surface: Color { dark ? CosignTheme.darkSurface : CosignTheme.softSurface }
    private var line: Color { dark ? CosignTheme.darkSoftBorder : CosignTheme.softBorder }
    private var tikTokPerformanceConfigured: Bool { NativeTikTokConnectionService.isPerformanceConfigured }
    private var hasPendingTikTokSetup: Bool {
        pendingTikTokSession != nil && pendingTikTokSession == EmailAuthService.activeRecoveryIdentity
    }
    private var eligibleAccounts: [CreatorPerformanceAccount] {
        accounts.filter(\.hasVideoListScope)
    }

    var body: some View {
        ZStack {
            CosignWorkspaceBackground(isDark: dark)
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if !workspaceHeaderIsPresented {
                        CosignWorkspacePageHeading(
                            title: "Performance",
                            detail: "Review the performance each connected platform reports for your content.",
                            isDark: dark
                        )
                    }

                    if let message {
                        Label(message, systemImage: messageIsError ? "exclamationmark.circle.fill" : "checkmark.circle.fill")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(messageIsError ? (dark ? CosignTheme.darkErrorInk : CosignTheme.errorInk) : (dark ? CosignTheme.darkSuccessInk : CosignTheme.successInk))
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(14)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(surface, in: RoundedRectangle(cornerRadius: 14))
                            .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(line, lineWidth: 1))
                            .accessibilityAddTraits(.updatesFrequently)
                    }

                    if hasPendingTikTokSetup {
                        stateCard(
                            title: "Saved TikTok setup",
                            detail: "Check whether Cosign saved the video permission."
                        ) {
                            Button("Check TikTok access") { Task { await checkSavedTikTokSetup() } }
                                .buttonStyle(.bordered)
                                .disabled(connecting || busyConnectionID != nil)
                            Button("Discard saved TikTok setup", action: discardSavedTikTokSetup)
                                .buttonStyle(.bordered)
                                .disabled(connecting || busyConnectionID != nil)
                        }
                    }

                    if loadFailed && !accounts.isEmpty {
                        stateCard(
                            title: "Performance data couldn’t refresh.",
                            detail: "Your last confirmed metrics are still shown. Try again when the connection is available."
                        ) {
                            Button("Try again") { Task { await reload(expectedOwnerID: ownerID) } }
                                .buttonStyle(.borderedProminent)
                                .tint(dark ? CosignTheme.darkAppearanceAccent : CosignTheme.purple)
                                .accessibilityIdentifier("creator-performance-retry-refresh")
                        }
                    }

                    if loading {
                        ProgressView("Loading performance…")
                            .font(.footnote)
                            .foregroundStyle(muted)
                            .frame(maxWidth: .infinity, minHeight: 64, alignment: .leading)
                    } else if loadFailed && accounts.isEmpty {
                        stateCard(
                            title: "Performance data couldn’t load.",
                            detail: "Your social accounts and stored metrics haven’t been changed."
                        ) {
                            Button("Try again") { Task { await reload() } }
                                .buttonStyle(.borderedProminent)
                                .tint(dark ? CosignTheme.darkAppearanceAccent : CosignTheme.purple)
                        }
                        if tikTokConnectionStatus.isConnected {
                            stateCard(
                                title: "TikTok connected",
                                detail: "Your account connection was confirmed, but performance metrics couldn’t load."
                            ) { EmptyView() }
                        }
                        ForEach(pendingTikTokConnections, id: \.id) { connection in
                            pendingTikTokConnectionCard(connection)
                        }
                    } else if accounts.isEmpty {
                        switch tikTokConnectionStatus {
                        case .connected:
                            if performanceEligibleTikTokConnections.isEmpty && pendingTikTokConnections.isEmpty {
                                stateCard(
                                    title: "TikTok connected",
                                    detail: tikTokPerformanceConfigured
                                        ? "Your account is linked. Performance access can be enabled for the selected TikTok account."
                                        : "Your account is linked. Read-only video metrics aren’t configured for this environment."
                                ) { EmptyView() }
                            } else {
                                ForEach(performanceEligibleTikTokConnections, id: \.id) { connection in
                                    performancePermissionCard(connection)
                                }
                                ForEach(pendingTikTokConnections, id: \.id) { connection in
                                    pendingTikTokConnectionCard(connection)
                                }
                            }
                        case .disconnected:
                            if tikTokPerformanceConfigured {
                                stateCard(
                                    title: "Connect TikTok to see performance.",
                                    detail: "Allow TikTok’s read-only video-list access to show views, likes, comments, and shares for up to 100 of your latest public videos. Cosign can’t upload or change videos."
                                ) {
                                    connectButton(title: "Connect TikTok and enable metrics")
                                }
                            } else {
                                stateCard(
                                    title: "TikTok performance access isn’t enabled yet.",
                                    detail: "Cosign can link a TikTok profile with basic access. Read-only video access for performance data isn’t configured for this environment yet."
                                ) {
                                    EmptyView()
                                }
                            }
                        case .checking:
                            stateCard(
                                title: "Checking TikTok account status…",
                                detail: "Cosign is checking for a saved TikTok connection before offering a connect action."
                            ) {
                                Button("Check again") { Task { await reload() } }
                                    .buttonStyle(.borderedProminent)
                                    .tint(dark ? CosignTheme.darkAppearanceAccent : CosignTheme.purple)
                            }
                            .accessibilityIdentifier("creator-performance-tiktok-pending")
                        case .unavailable:
                            stateCard(
                                title: "TikTok account status unavailable.",
                                detail: "Refresh account status before connecting or requesting performance data."
                            ) {
                                Button("Retry") { Task { await reload() } }
                                    .buttonStyle(.borderedProminent)
                                    .tint(dark ? CosignTheme.darkAppearanceAccent : CosignTheme.purple)
                            }
                        }
                    } else {
                        ForEach(accounts) { account in
                            if account.hasVideoListScope {
                                accountCard(account)
                            } else if tikTokPerformanceConfigured {
                                stateCard(
                                    title: account.displayName,
                                    detail: "Performance sharing is off. Allow TikTok’s read-only video-list access before Cosign retrieves views, likes, comments, and shares. Cosign can’t upload or change videos."
                                ) {
                                    connectButton(title: "Allow performance data", targetConnectionID: account.id)
                                }
                            } else {
                                stateCard(
                                    title: "TikTok performance access isn’t enabled yet.",
                                    detail: "This account is linked with basic access. Performance metrics will be available once read-only video access is configured for this environment."
                                ) {
                                    EmptyView()
                                }
                            }
                        }
                        ForEach(pendingTikTokConnections.filter { pending in
                            !accounts.contains(where: { $0.id == pending.id })
                        }, id: \.id) { connection in
                            pendingTikTokConnectionCard(connection)
                        }
                    }

                    CreatorYouTubePerformanceSection(appearance: appearance)
                        .id(ownerID)

                    CreatorInstagramPerformanceSection(appearance: appearance)
                        .id(ownerID)

                    Text("TikTok shows lifetime counts for recent videos, YouTube shows a 28-day report, and Instagram shows the latest verified follower and post counts. Each platform’s reporting window is different.")
                        .font(.caption)
                        .foregroundStyle(muted)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 4)
                }
                .frame(maxWidth: CosignTheme.workspaceContentMaxWidth, alignment: .leading)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, CosignTheme.mobileContentInset)
                .padding(.top, 20)
                .padding(.bottom, 32)
            }
            .scrollIndicators(.hidden)
            .refreshable { await reload() }
        }
        .task { await reload() }
        .task(id: ownerID) { await checkSavedTikTokSetup() }
        .task { await watchAuthChanges() }
    }

    @ViewBuilder
    private func connectButton(title: String, targetConnectionID: UUID? = nil) -> some View {
        Button {
            Task { await connectForMetrics(targetConnectionID: targetConnectionID) }
        } label: {
            HStack(spacing: 8) {
                if connecting { ProgressView().controlSize(.small) }
                Text(connecting ? "Opening TikTok…" : title)
                Spacer(minLength: 8)
                Image(systemName: "arrow.up.right")
            }
            .font(.footnote.weight(.semibold))
            .foregroundStyle(dark ? CosignTheme.darkInk : .white)
            .padding(.horizontal, 15)
            .frame(minHeight: 48)
            .background(dark ? CosignTheme.darkAppearanceAccent : CosignTheme.purple,
                        in: RoundedRectangle(cornerRadius: 14))
        }
        .buttonStyle(.plain)
        .disabled(connecting || busyConnectionID != nil || !tikTokPerformanceConfigured || hasPendingTikTokSetup)
        .accessibilityIdentifier(targetConnectionID.map {
            "creator-performance-enable-tiktok-\($0.uuidString)"
        } ?? "creator-performance-enable-tiktok")
    }

    private func stateCard<Actions: View>(title: String, detail: String,
                                           @ViewBuilder actions: () -> Actions) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(.headline.weight(.semibold)).foregroundStyle(ink)
            Text(detail).font(.footnote).foregroundStyle(muted).fixedSize(horizontal: false, vertical: true)
            actions()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(surface, in: RoundedRectangle(cornerRadius: 17))
        .overlay(RoundedRectangle(cornerRadius: 17).strokeBorder(line, lineWidth: 1))
    }

    private var pendingTikTokConnections: [CreatorSocialConnection] {
        tikTokConnections.filter { $0.state == .syncPending }
    }

    private var performanceEligibleTikTokConnections: [CreatorSocialConnection] {
        tikTokConnections.filter { [.connected, .healthy, .permissionLimited].contains($0.state) }
    }

    private func performancePermissionCard(_ connection: CreatorSocialConnection) -> some View {
        stateCard(
            title: connection.displayIdentity.map { "\($0) · TikTok" } ?? "TikTok account connected",
            detail: tikTokPerformanceConfigured
                ? "Allow separate read-only video access for this account to request performance metrics. Cosign can’t upload or change videos."
                : "Read-only TikTok video metrics aren’t configured for this environment."
        ) {
            if CreatorTikTokPerformancePermissionPolicy.shouldOfferPermissionForEmptyReport(
                states: [connection.state],
                performanceConfigured: tikTokPerformanceConfigured
            ) {
                connectButton(title: "Allow performance data", targetConnectionID: connection.id)
            } else {
                EmptyView()
            }
        }
        .accessibilityIdentifier("creator-performance-tiktok-permission-\(connection.id.uuidString)")
    }

    private func pendingTikTokConnectionCard(_ connection: CreatorSocialConnection) -> some View {
        stateCard(
            title: connection.displayIdentity.map { "\($0) is still syncing" }
                ?? "TikTok connection is still syncing",
            detail: "Check this connection’s status again before requesting separate read-only video access."
        ) {
            Button("Check status") { Task { await reload() } }
                .buttonStyle(.borderedProminent)
                .tint(dark ? CosignTheme.darkAppearanceAccent : CosignTheme.purple)
                .accessibilityIdentifier("creator-performance-tiktok-sync-retry-\(connection.id.uuidString)")
        }
        .accessibilityIdentifier("creator-performance-tiktok-syncing-\(connection.id.uuidString)")
    }

    private func accountCard(_ account: CreatorPerformanceAccount) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            CreatorPerformanceAccountHeader(
                isAccessibilitySize: dynamicTypeSize.isAccessibilitySize,
                compactSpacing: 12,
                minimumSpacer: 8
            ) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("TikTok · lifetime snapshots")
                        .font(.caption.weight(.bold))
                        .tracking(0.7)
                        .foregroundStyle(dark ? CosignTheme.darkAppearanceAccent : CosignTheme.purple)
                    Text(account.displayName).font(.headline.weight(.semibold)).foregroundStyle(ink)
                        .fixedSize(horizontal: false, vertical: true)
                    Text("Last updated \(account.lastSuccessAt?.formatted(date: .abbreviated, time: .shortened) ?? "not yet")")
                        .font(.caption).foregroundStyle(muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } action: {
                Button {
                    Task { await refresh(account) }
                } label: {
                    if busyConnectionID == account.id {
                        ProgressView().controlSize(.small)
                    } else {
                        Label("Refresh", systemImage: "arrow.clockwise")
                            .labelStyle(.titleAndIcon)
                            .font(.caption.weight(.semibold))
                    }
                }
                .buttonStyle(.bordered)
                .tint(dark ? CosignTheme.darkAppearanceAccent : CosignTheme.purple)
                .disabled(busyConnectionID != nil || connecting || !tikTokPerformanceConfigured)
                .accessibilityHint(tikTokPerformanceConfigured
                    ? "Refresh verified metrics from TikTok."
                    : "Refresh is unavailable until TikTok app setup and review are complete.")
                .accessibilityIdentifier("creator-performance-refresh-\(account.id.uuidString)")
            }

            if account.videos.isEmpty {
                Text(tikTokPerformanceConfigured
                    ? "No video metrics returned yet. Refresh to ask TikTok for your latest public videos."
                    : "TikTok read-only video access isn’t configured for this environment. No performance data has been requested.")
                    .font(.footnote).foregroundStyle(muted).fixedSize(horizontal: false, vertical: true)
            } else {
                LazyVGrid(columns: creatorPerformanceMetricColumns(
                    isAccessibilitySize: dynamicTypeSize.isAccessibilitySize
                ), spacing: 9) {
                    metric("Views", value: account.views)
                    metric("Likes", value: account.likes)
                    metric("Comments", value: account.comments)
                    metric("Shares", value: account.shares)
                }
                VStack(alignment: .leading, spacing: 0) {
                    HStack {
                        Text("Recent videos").font(.subheadline.weight(.semibold)).foregroundStyle(ink)
                        Spacer()
                        Text("\(account.videos.count) of up to 100").font(.caption).foregroundStyle(muted)
                    }
                    .padding(.bottom, 6)
                    if account.syncState == "partial" {
                        Text("TikTok returned more posts than this feed window contains. Totals use only the latest 100 returned posts.")
                            .font(.caption).foregroundStyle(muted)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.bottom, 4)
                    }
                    ForEach(Array(account.videos.prefix(
                        expandedTikTokVideoAccountIDs.contains(account.id) ? account.videos.count : 8
                    ))) { video in
                        Link(destination: video.url) {
                            HStack(spacing: 10) {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(video.createdAt.formatted(date: .abbreviated, time: .omitted))
                                        .font(.footnote.weight(.semibold)).foregroundStyle(ink)
                                    Text("\(formatCount(video.views)) views · \(formatCount(video.likes)) likes")
                                        .font(.caption).foregroundStyle(muted)
                                }
                                Spacer(minLength: 8)
                                Image(systemName: "arrow.up.right").font(.caption).foregroundStyle(muted)
                            }
                            .padding(.vertical, 10)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .overlay(alignment: .bottom) { Rectangle().fill(line).frame(height: 1) }
                    }
                    if account.videos.count > 8 {
                        Button {
                            if expandedTikTokVideoAccountIDs.contains(account.id) {
                                expandedTikTokVideoAccountIDs.remove(account.id)
                            } else {
                                expandedTikTokVideoAccountIDs.insert(account.id)
                            }
                        } label: {
                            Text(expandedTikTokVideoAccountIDs.contains(account.id)
                                 ? "Show fewer videos"
                                 : "Show all \(account.videos.count) videos")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(dark ? CosignTheme.darkAppearanceAccent : CosignTheme.purple)
                                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .padding(.top, 9)
                        .accessibilityIdentifier("creator-performance-expand-tiktok-\(account.id.uuidString)")
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(surface, in: RoundedRectangle(cornerRadius: 17))
        .overlay(RoundedRectangle(cornerRadius: 17).strokeBorder(line, lineWidth: 1))
    }

    private func metric(_ title: String, value: Int64) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(.caption).foregroundStyle(muted)
            Text(formatCount(value)).font(.title3.weight(.bold).monospacedDigit()).foregroundStyle(ink)
                .minimumScaleFactor(0.75)
                .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, minHeight: 66, alignment: .leading)
        .padding(.horizontal, 12)
        .background(dark ? CosignTheme.darkSoftSurface : CosignTheme.contentGlassWash,
                    in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(line.opacity(0.8), lineWidth: 1))
    }

    private func formatCount(_ value: Int64) -> String {
        NumberFormatter.localizedString(from: NSNumber(value: value), number: .decimal)
    }

    @MainActor
    private func reload(expectedOwnerID: UUID? = nil) async {
        let requestID = UUID()
        loadRequestID = requestID
        loading = accounts.isEmpty
        defer { if requestID == loadRequestID { loading = false } }
        loadFailed = false
        message = nil
        messageIsError = false
        var expectedOwner: UUID?
        var requestSession: EmailRecoverySessionPolicy.Identity?
        var authClient: SupabaseClient?
        var connectionStatusOwnerID: UUID?
        tikTokConnectionStatus = .checking
        do {
            let client = try CosignBackend.client
            authClient = client
            let session = try await client.auth.session
            let identity = EmailAuthService.recoveryIdentity(session)
            requestSession = identity
            let activeOwner = session.user.id
            expectedOwner = activeOwner
            guard requestID == loadRequestID else { return }
            guard expectedOwnerID == nil || expectedOwnerID == activeOwner else {
                throw CreatorPerformanceServiceError.accountChanged
            }
            if ownerID != activeOwner {
                accounts = []
                tikTokConnectionStatus = .unavailable
                tikTokConnections = []
                expandedTikTokVideoAccountIDs = []
                message = nil
                busyConnectionID = nil
                operationID = UUID()
                connecting = false
                pendingTikTokSession = nil
            }
            ownerID = activeOwner
            let connections = try await CampaignApplicationService.listCreatorConnections(
                creatorUserID: activeOwner
            )
            guard requestID == loadRequestID,
                  EmailAuthService.activeRecoveryIdentity == identity else {
                throw CreatorPerformanceServiceError.accountChanged
            }
            tikTokConnections = connections.filter { $0.platform == .tiktok }
            tikTokConnectionStatus = CreatorSocialConnectionStatus.resolve(
                hasSnapshot: true,
                isLoading: false,
                states: tikTokConnections.map(\.state)
            )
            connectionStatusOwnerID = activeOwner
            let loadedAccounts = try await CreatorPerformanceService.load(expectedOwnerID: activeOwner)
            guard requestID == loadRequestID, ownerID == activeOwner,
                  EmailAuthService.activeRecoveryIdentity == identity else { return }
            accounts = loadedAccounts
            loadFailed = false
        } catch {
            guard requestID == loadRequestID,
                  requestSession == nil || EmailAuthService.activeRecoveryIdentity == requestSession else { return }
            let activeOwner: UUID?
            if let authClient {
                activeOwner = authClient.auth.currentSession?.user.id
            } else {
                activeOwner = nil
            }
            let isAccountChange: Bool
            if let performanceError = error as? CreatorPerformanceServiceError,
               case .accountChanged = performanceError {
                isAccountChange = true
            } else {
                isAccountChange = false
            }
            let preserveConnectionStatus = CreatorTikTokPerformanceConnectionStatusPolicy.shouldPreserveAfterFailure(
                loadedOwnerID: connectionStatusOwnerID,
                expectedOwnerID: expectedOwner,
                activeOwnerID: activeOwner,
                isAccountChange: isAccountChange
            )
            if !preserveConnectionStatus {
                tikTokConnectionStatus = .unavailable
                tikTokConnections = []
            }
            let preserveCachedAccounts = CreatorPerformanceCachedAccountsRefreshPolicy.shouldPreserve(
                hasCachedAccounts: !accounts.isEmpty,
                expectedOwnerID: expectedOwner,
                cachedOwnerID: ownerID,
                activeOwnerID: activeOwner,
                isAccountChange: isAccountChange
            )
            if !preserveCachedAccounts {
                ownerID = nil
                accounts = []
                expandedTikTokVideoAccountIDs = []
            }
            loadFailed = true
        }
    }

    @MainActor
    private func watchAuthChanges() async {
        guard let client = try? CosignBackend.client else { return }
        for await (_, session) in client.auth.authStateChanges {
            guard !Task.isCancelled else { return }
            let nextOwnerID = session?.user.id
            guard nextOwnerID != ownerID else { continue }

            // Performance metrics belong to a single Creator. Remove the old
            // account's values before starting any read for the new session.
            loadRequestID = UUID()
            operationID = UUID()
            ownerID = nextOwnerID
            accounts = []
            tikTokConnectionStatus = nextOwnerID == nil ? .unavailable : .checking
            tikTokConnections = []
            expandedTikTokVideoAccountIDs = []
            busyConnectionID = nil
            connecting = false
            pendingTikTokSession = nil
            message = nil
            loadFailed = nextOwnerID == nil
            loading = nextOwnerID != nil

            if let nextOwnerID {
                await reload(expectedOwnerID: nextOwnerID)
            }
        }
    }

    @MainActor
    private func checkSavedTikTokSetup() async {
        guard tikTokPerformanceConfigured, !connecting, busyConnectionID == nil,
              let identity = EmailAuthService.activeRecoveryIdentity, identity.ownerID == ownerID,
              identity.sessionID != nil else { return }
        let request = UUID()
        operationID = request
        connecting = true
        defer { if operationID == request { connecting = false } }
        let result = await NativeTikTokConnectionService.resumeSavedSetup(scope: .performance, expectedOwnerID: identity.ownerID)
        guard !Task.isCancelled, operationID == request, ownerID == identity.ownerID,
              EmailAuthService.activeRecoveryIdentity == identity else { return }
        pendingTikTokSession = result == .completionUnconfirmed ? identity : nil
        if case .recoveredConnection = result {
            await reload(expectedOwnerID: identity.ownerID)
            guard !Task.isCancelled, operationID == request, EmailAuthService.activeRecoveryIdentity == identity else { return }
            message = "TikTok access was confirmed. Refresh performance when you’re ready."
            messageIsError = false
        }
    }

    @MainActor
    private func discardSavedTikTokSetup() {
        guard !connecting, let identity = pendingTikTokSession,
              EmailAuthService.activeRecoveryIdentity == identity, ownerID == identity.ownerID,
              NativeTikTokConnectionService.discardSavedSetup(scope: .performance, expectedOwnerID: identity.ownerID)
        else { return }
        pendingTikTokSession = nil
        message = nil
    }

    @MainActor
    private func connectForMetrics(targetConnectionID: UUID? = nil) async {
        guard !connecting, busyConnectionID == nil, !hasPendingTikTokSetup,
              let expectedOwnerID = ownerID, let identity = EmailAuthService.activeRecoveryIdentity,
              identity.ownerID == expectedOwnerID else { return }
        guard tikTokPerformanceConfigured else {
            message = "TikTok read-only video access isn’t configured for this environment. No provider request was made."
            messageIsError = false
            return
        }
        let requestID = UUID()
        operationID = requestID
        connecting = true
        message = nil
        defer {
            if operationID == requestID { connecting = false }
        }
        let result = await NativeTikTokConnectionService.connectForPerformance(
            targetConnectionID: targetConnectionID, expectedOwnerID: expectedOwnerID
        )
        guard operationID == requestID, ownerID == expectedOwnerID,
              EmailAuthService.activeRecoveryIdentity == identity else { return }
        switch result {
        case let .connected(connectionID):
            await reload(expectedOwnerID: expectedOwnerID)
            guard operationID == requestID, ownerID == expectedOwnerID,
                  EmailAuthService.activeRecoveryIdentity == identity else { return }
            if let account = eligibleAccounts.first(where: { $0.id == connectionID }) {
                do {
                    let count = try await CreatorPerformanceService.refresh(
                        connectionID: account.id, expectedSession: identity
                    )
                    guard operationID == requestID, ownerID == expectedOwnerID,
                          EmailAuthService.activeRecoveryIdentity == identity else { return }
                    await reload(expectedOwnerID: expectedOwnerID)
                    guard operationID == requestID, ownerID == expectedOwnerID,
                          EmailAuthService.activeRecoveryIdentity == identity else { return }
                    message = "Updated lifetime metrics for \(count) recent TikTok videos."
                    messageIsError = false
                } catch {
                    guard operationID == requestID, ownerID == expectedOwnerID,
                          EmailAuthService.activeRecoveryIdentity == identity else { return }
                    if let serviceError = error as? CreatorPerformanceServiceError {
                        await handleRefreshFailure(
                            serviceError, connectionID: account.id, requestID: requestID, identity: identity
                        )
                    } else {
                        message = "TikTok is connected. Refresh performance data when it’s ready."
                        messageIsError = true
                    }
                }
            } else {
                message = "TikTok is connected. Refresh performance data to get started."
                messageIsError = false
            }
        case .recoveredConnection:
            await reload(expectedOwnerID: expectedOwnerID)
            guard operationID == requestID, ownerID == expectedOwnerID,
                  EmailAuthService.activeRecoveryIdentity == identity else { return }
            message = "TikTok access was confirmed. Refresh performance when you’re ready."
            messageIsError = false
        case .cancelled:
            message = "TikTok setup was cancelled. No account settings were changed."
            messageIsError = false
        case .signInRequired:
            message = "Sign in again before connecting performance data."
            messageIsError = true
        case .unavailable:
            message = "TikTok performance access isn’t available here yet."
            messageIsError = true
        case .accountMismatch:
            message = "TikTok signed in as a different account. No connection was changed; select the linked account and try again."
            messageIsError = true
        case .completionUnconfirmed:
            await reload(expectedOwnerID: expectedOwnerID)
            guard operationID == requestID, ownerID == expectedOwnerID,
                  EmailAuthService.activeRecoveryIdentity == identity else { return }
            pendingTikTokSession = identity
            message = "TikTok sign-in returned. Check your connected accounts and video permissions before trying again."
            messageIsError = false
        case .failed:
            message = "TikTok couldn’t complete the performance permission request. Try again."
            messageIsError = true
        }
    }

    @MainActor
    private func refresh(_ account: CreatorPerformanceAccount) async {
        guard let ownerID, busyConnectionID == nil, !connecting,
              let identity = EmailAuthService.activeRecoveryIdentity,
              identity.ownerID == ownerID else { return }
        guard tikTokPerformanceConfigured else {
            message = "TikTok read-only video access isn’t configured for this environment. No provider request was made."
            messageIsError = false
            return
        }
        let requestID = UUID()
        operationID = requestID
        busyConnectionID = account.id
        message = nil
        defer {
            if operationID == requestID { busyConnectionID = nil }
        }
        do {
            let count = try await CreatorPerformanceService.refresh(
                connectionID: account.id, expectedSession: identity
            )
            guard operationID == requestID, self.ownerID == ownerID,
                  EmailAuthService.activeRecoveryIdentity == identity else { return }
            await reload(expectedOwnerID: ownerID)
            guard operationID == requestID, self.ownerID == ownerID,
                  EmailAuthService.activeRecoveryIdentity == identity else { return }
            message = "Updated lifetime metrics for \(count) recent TikTok videos."
            messageIsError = false
        } catch {
            guard operationID == requestID, self.ownerID == ownerID,
                  EmailAuthService.activeRecoveryIdentity == identity else { return }
            if let serviceError = error as? CreatorPerformanceServiceError {
                await handleRefreshFailure(
                    serviceError, connectionID: account.id, requestID: requestID, identity: identity
                )
            } else {
                message = "TikTok performance data couldn’t refresh. Check permission and try again."
                messageIsError = true
            }
        }
    }

    @MainActor
    private func handleRefreshFailure(
        _ serviceError: CreatorPerformanceServiceError,
        connectionID: UUID,
        requestID: UUID,
        identity: EmailRecoverySessionPolicy.Identity
    ) async {
        if serviceError.confirmsAuthorizationLoss {
            accounts.removeAll { $0.id == connectionID }
            expandedTikTokVideoAccountIDs.remove(connectionID)
            await reload(expectedOwnerID: identity.ownerID)
        }
        guard operationID == requestID, ownerID == identity.ownerID,
              EmailAuthService.activeRecoveryIdentity == identity else { return }
        message = serviceError.recoveryMessage(context: .performance)
        messageIsError = true
    }
}

private struct CreatorYouTubePerformanceSection: View {
    let appearance: CosignAppearance

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var accounts: [CreatorYouTubePerformanceAccount] = []
    @State private var hasConnectedYouTubeAccount = false
    @State private var loading = true
    @State private var failed = false
    @State private var ownerID: UUID?
    @State private var loadRequestID = UUID()
    @State private var operationID = UUID()
    @State private var busyConnectionID: UUID?
    @State private var message: String?
    @State private var messageIsError = false
    @State private var expandedAccountIDs = Set<UUID>()

    private var dark: Bool { appearance == .dark || (appearance == .system && colorScheme == .dark) }
    private var ink: Color { dark ? CosignTheme.darkInk : CosignTheme.ink }
    private var muted: Color { dark ? CosignTheme.darkMuted : CosignTheme.muted }
    private var surface: Color { dark ? CosignTheme.darkSurface : CosignTheme.softSurface }
    private var line: Color { dark ? CosignTheme.darkSoftBorder : CosignTheme.softBorder }
    private var accent: Color { dark ? CosignTheme.darkAppearanceAccent : CosignTheme.purple }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text("YouTube analytics")
                    .font(.headline.weight(.semibold)).foregroundStyle(ink)
                Text(NativeYouTubeConnectionService.isPerformanceConfigured
                    ? "Read-only video metrics from a recent 28-day reporting window. Reports refresh when you open this page if they’re more than six hours old."
                    : "Read-only video metrics from a recent 28-day reporting window. Existing reports remain visible, but refresh is off in this build.")
                    .font(.footnote).foregroundStyle(muted)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if let message {
                Label(message, systemImage: messageIsError ? "exclamationmark.circle.fill" : "checkmark.circle.fill")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(messageIsError ? (dark ? CosignTheme.darkErrorInk : CosignTheme.errorInk) : (dark ? CosignTheme.darkSuccessInk : CosignTheme.successInk))
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(13)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(surface, in: RoundedRectangle(cornerRadius: 14))
                    .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(line, lineWidth: 1))
                    .accessibilityAddTraits(.updatesFrequently)
            }

            if failed && !accounts.isEmpty {
                stateCard(
                    title: "YouTube analytics couldn’t refresh.",
                    detail: "Your last confirmed report is still shown. Try again when the connection is available."
                ) {
                    Button("Try again") { Task { await reload() } }
                        .buttonStyle(.borderedProminent).tint(accent)
                        .accessibilityIdentifier("creator-performance-youtube-retry-refresh")
                }
            }

            if loading {
                ProgressView("Loading YouTube analytics…")
                    .font(.footnote).foregroundStyle(muted)
                    .frame(maxWidth: .infinity, minHeight: 58, alignment: .leading)
            } else if failed && accounts.isEmpty {
                stateCard(title: "YouTube analytics couldn’t load.", detail: "Your connected account and saved report haven’t been changed.") {
                    Button("Try again") { Task { await reload() } }
                        .buttonStyle(.borderedProminent).tint(accent)
                }
            } else if accounts.isEmpty {
                CreatorYouTubeConnectionPanel(
                    appearance: appearance,
                    connectionStatus: hasConnectedYouTubeAccount ? .connected : .disconnected,
                    expectedOwnerID: ownerID
                ) { result, allowProviderRefresh in
                    guard let expectedOwner = ownerID else { return }
                    await reload(expectedOwnerID: expectedOwner)
                    guard ownerID == expectedOwner else { return }
                    message = result.selectionRecoveryMessage
                    messageIsError = message != nil
                    if allowProviderRefresh, let connectionID = result.confirmedConnectionID,
                       let account = accounts.first(where: { $0.id == connectionID }) {
                        await refresh(account)
                    }
                }
                .id(ownerID)
            } else {
                ForEach(accounts) { account in accountCard(account) }
            }

            Text("Each YouTube value is for that video and reporting window. The list includes up to 200 videos; it is not a channel-wide total.")
                .font(.caption).foregroundStyle(muted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(surface, in: RoundedRectangle(cornerRadius: 18))
        .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(line, lineWidth: 1))
        .task { await loadAndRefreshStaleReports() }
    }

    private func accountCard(_ account: CreatorYouTubePerformanceAccount) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            CreatorPerformanceAccountHeader(
                isAccessibilitySize: dynamicTypeSize.isAccessibilitySize,
                compactSpacing: 10,
                minimumSpacer: 4
            ) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("YouTube · 28-day report")
                        .font(.caption.weight(.bold)).tracking(0.6).foregroundStyle(accent)
                    Text(account.displayName).font(.subheadline.weight(.semibold)).foregroundStyle(ink)
                        .fixedSize(horizontal: false, vertical: true)
                    if let lastSuccess = account.lastSuccessAt {
                        Text("Updated \(lastSuccess.formatted(date: .abbreviated, time: .shortened))")
                            .font(.caption).foregroundStyle(muted)
                            .fixedSize(horizontal: false, vertical: true)
                    } else {
                        Text("Not refreshed yet").font(.caption).foregroundStyle(muted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            } action: {
                Button {
                    Task { await refresh(account) }
                } label: {
                    if busyConnectionID == account.id {
                        ProgressView().controlSize(.small)
                    } else {
                        Label("Refresh", systemImage: "arrow.clockwise")
                            .font(.caption.weight(.semibold))
                    }
                }
                .buttonStyle(.bordered)
                .tint(accent)
                .disabled(busyConnectionID != nil || !NativeYouTubeConnectionService.isPerformanceConfigured)
                .accessibilityHint(NativeYouTubeConnectionService.isPerformanceConfigured
                    ? "Refresh the YouTube reporting window."
                    : "YouTube reporting is off in this build. Existing verified reports remain visible.")
                .accessibilityIdentifier("creator-performance-youtube-refresh-\(account.id.uuidString)")
            }

            if let start = account.periodStart, let end = account.periodEnd {
                Text("Reporting \(start.formatted(date: .abbreviated, time: .omitted)) – \(end.formatted(date: .abbreviated, time: .omitted))")
                    .font(.caption).foregroundStyle(muted)
            }

            if account.videos.isEmpty {
                Text(!NativeYouTubeConnectionService.isPerformanceConfigured
                    ? "YouTube refresh is off in this build. No new report has been requested."
                    : account.syncState == "unavailable"
                        ? "The latest report isn’t available. Reconnect or refresh after checking YouTube permissions."
                        : "YouTube hasn’t returned video-level metrics for this period yet.")
                    .font(.footnote).foregroundStyle(muted)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(account.videos.prefix(
                        expandedAccountIDs.contains(account.id) ? account.videos.count : 8
                    ))) { video in
                        Link(destination: video.url) {
                            VStack(alignment: .leading, spacing: 6) {
                                HStack {
                                    Text("Video \(video.id.suffix(5))")
                                        .font(.footnote.weight(.semibold)).foregroundStyle(ink)
                                    Spacer(minLength: 8)
                                    Image(systemName: "arrow.up.right").font(.caption).foregroundStyle(muted)
                                }
                                Text("\(formatCount(video.views)) views · \(formatCount(video.likes)) net likes · \(formatCount(video.comments)) comments · \(formatCount(video.shares)) shares")
                                    .font(.caption).foregroundStyle(muted)
                                    Text("\(formatCount(video.estimatedMinutesWatched)) minutes watched")
                                        .font(.caption2).foregroundStyle(muted)
                            }
                            .padding(.vertical, 11)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .overlay(alignment: .bottom) { Rectangle().fill(line).frame(height: 1) }
                    }
                    if account.videos.count > 8 {
                        Button {
                            if expandedAccountIDs.contains(account.id) {
                                expandedAccountIDs.remove(account.id)
                            } else {
                                expandedAccountIDs.insert(account.id)
                            }
                        } label: {
                            Text(expandedAccountIDs.contains(account.id)
                                 ? "Show fewer videos"
                                 : "Show all \(account.videos.count) videos")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(accent)
                                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .padding(.top, 9)
                        .accessibilityIdentifier("creator-performance-expand-youtube-\(account.id.uuidString)")
                    }
                    Text("\(account.videos.count) of up to 200 videos returned")
                        .font(.caption2).foregroundStyle(muted).padding(.top, 9)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(dark ? CosignTheme.darkSoftSurface : CosignTheme.contentGlassWash,
                    in: RoundedRectangle(cornerRadius: 15))
        .overlay(RoundedRectangle(cornerRadius: 15).strokeBorder(line, lineWidth: 1))
    }

    private func stateCard<Actions: View>(
        title: String,
        detail: String,
        @ViewBuilder actions: () -> Actions
    ) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(ink)
            Text(detail).font(.footnote).foregroundStyle(muted).fixedSize(horizontal: false, vertical: true)
            actions()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(surface, in: RoundedRectangle(cornerRadius: 15))
        .overlay(RoundedRectangle(cornerRadius: 15).strokeBorder(line, lineWidth: 1))
    }

    private func formatCount(_ value: Int64) -> String {
        NumberFormatter.localizedString(from: NSNumber(value: value), number: .decimal)
    }

    @MainActor
    private func loadAndRefreshStaleReports() async {
        await reload()
        guard !failed, NativeYouTubeConnectionService.isPerformanceConfigured else { return }

        let staleConnectionIDs = accounts.compactMap { account in
            CreatorYouTubePerformanceRefreshPolicy.shouldRefreshAutomatically(
                syncState: account.syncState,
                lastSuccessAt: account.lastSuccessAt
            ) ? account.id : nil
        }
        for connectionID in staleConnectionIDs {
            guard !Task.isCancelled,
                  let account = accounts.first(where: { $0.id == connectionID }) else { continue }
            await refresh(account)
        }
    }

    @MainActor
    private func reload(expectedOwnerID: UUID? = nil) async {
        let requestID = UUID()
        loadRequestID = requestID
        loading = accounts.isEmpty
        failed = false
        var expectedOwner: UUID?
        var authClient: SupabaseClient?
        var connectionStatusOwnerID: UUID?
        do {
            let client = try CosignBackend.client
            authClient = client
            let session = try await client.auth.session
            let currentOwner = session.user.id
            expectedOwner = currentOwner
            guard requestID == loadRequestID else { return }
            guard expectedOwnerID == nil || expectedOwnerID == currentOwner else {
                throw CreatorYouTubePerformanceServiceError.accountChanged
            }
            if ownerID != currentOwner {
                accounts = []
                hasConnectedYouTubeAccount = false
                expandedAccountIDs = []
                busyConnectionID = nil
                operationID = UUID()
                message = nil
            }
            ownerID = currentOwner
            let connections = try await CampaignApplicationService.listCreatorConnections(
                creatorUserID: currentOwner
            )
            guard requestID == loadRequestID, ownerID == currentOwner else { return }
            hasConnectedYouTubeAccount = connections.contains { connection in
                CreatorYouTubeConnectionStatusPolicy.isConnected(
                    platform: connection.platform.rawValue,
                    state: connection.state.rawValue
                )
            }
            connectionStatusOwnerID = currentOwner
            let loadedAccounts = try await CreatorYouTubePerformanceService.load(expectedOwnerID: currentOwner)
            guard requestID == loadRequestID, ownerID == currentOwner else { return }
            accounts = loadedAccounts
            failed = false
        } catch {
            guard requestID == loadRequestID else { return }
            let activeOwner: UUID?
            if let authClient {
                activeOwner = authClient.auth.currentSession?.user.id
            } else {
                activeOwner = nil
            }
            let isAccountChange: Bool
            if let performanceError = error as? CreatorYouTubePerformanceServiceError,
               case .accountChanged = performanceError {
                isAccountChange = true
            } else {
                isAccountChange = false
            }
            let preserveConnectionStatus = CreatorYouTubeConnectionStatusRetentionPolicy.shouldPreserveAfterFailure(
                loadedOwnerID: connectionStatusOwnerID,
                expectedOwnerID: expectedOwner,
                activeOwnerID: activeOwner,
                isAccountChange: isAccountChange
            )
            let preserveCachedAccounts = CreatorPerformanceCachedAccountsRefreshPolicy.shouldPreserve(
                hasCachedAccounts: !accounts.isEmpty,
                expectedOwnerID: expectedOwner,
                cachedOwnerID: ownerID,
                activeOwnerID: activeOwner,
                isAccountChange: isAccountChange
            )
            if !preserveCachedAccounts {
                ownerID = nil
                accounts = []
                if !preserveConnectionStatus {
                    hasConnectedYouTubeAccount = false
                }
                expandedAccountIDs = []
            } else if !preserveConnectionStatus {
                hasConnectedYouTubeAccount = false
            }
            failed = true
        }
        guard requestID == loadRequestID else { return }
        loading = false
    }

    @MainActor
    private func refresh(_ account: CreatorYouTubePerformanceAccount) async {
        guard let ownerID, busyConnectionID == nil else { return }
        guard NativeYouTubeConnectionService.isPerformanceConfigured else {
            message = "YouTube analytics refresh is off in this build. No new report was requested."
            messageIsError = false
            return
        }
        let requestID = UUID()
        operationID = requestID
        busyConnectionID = account.id
        message = nil
        defer {
            if operationID == requestID { busyConnectionID = nil }
        }
        do {
            let count = try await CreatorYouTubePerformanceService.refresh(
                connectionID: account.id, expectedOwnerID: ownerID
            )
            guard operationID == requestID, self.ownerID == ownerID else { return }
            await reload(expectedOwnerID: ownerID)
            guard operationID == requestID, self.ownerID == ownerID else { return }
            message = "Updated the 28-day report for \(count) YouTube videos."
            messageIsError = false
        } catch {
            guard operationID == requestID, self.ownerID == ownerID else { return }
            let failure = error as? CreatorYouTubePerformanceServiceError ?? .invalidResponse
            message = failure.refreshMessage
            messageIsError = true
            if failure.clearsCachedReport {
                accounts.removeAll { $0.id == account.id }
                expandedAccountIDs.remove(account.id)
            }
            if failure.clearsCachedReport || failure == .connectionUnavailable || failure == .accountChanged {
                await reload(expectedOwnerID: ownerID)
            }
        }
    }
}

private struct CreatorInstagramPerformanceSection: View {
    let appearance: CosignAppearance

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var accounts: [CreatorInstagramPerformanceAccount] = []
    @State private var refreshableConnections: [CreatorInstagramPerformanceConnection] = []
    @State private var connectionStatus: CreatorSocialConnectionStatus = .unavailable
    @State private var loading = true
    @State private var failed = false
    @State private var ownerID: UUID?
    @State private var connectionStatusOwnerID: UUID?
    @State private var busyConnectionID: UUID?
    @State private var message: String?
    @State private var messageIsError = false

    private var dark: Bool { appearance == .dark || (appearance == .system && colorScheme == .dark) }
    private var ink: Color { dark ? CosignTheme.darkInk : CosignTheme.ink }
    private var muted: Color { dark ? CosignTheme.darkMuted : CosignTheme.muted }
    private var surface: Color { dark ? CosignTheme.darkSurface : CosignTheme.softSurface }
    private var line: Color { dark ? CosignTheme.darkSoftBorder : CosignTheme.softBorder }
    private var accent: Color { dark ? CosignTheme.darkAppearanceAccent : CosignTheme.appearanceAccent }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Instagram account metrics")
                    .font(.headline.weight(.semibold)).foregroundStyle(ink)
                Text("Read-only follower and post counts for your connected professional account.")
                    .font(.footnote).foregroundStyle(muted)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if let message {
                Label(message, systemImage: messageIsError ? "exclamationmark.circle.fill" : "checkmark.circle.fill")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(messageIsError
                        ? (dark ? CosignTheme.darkErrorInk : CosignTheme.errorInk)
                        : (dark ? CosignTheme.darkSuccessInk : CosignTheme.successInk))
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(13)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(surface, in: RoundedRectangle(cornerRadius: 14))
                    .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(line, lineWidth: 1))
                    .accessibilityAddTraits(.updatesFrequently)
            }

            if failed && !accounts.isEmpty {
                stateCard(
                    title: "Instagram metrics couldn’t refresh.",
                    detail: "Your last verified profile snapshot is still shown. Try again when the connection is available."
                ) {
                    Button("Try again") { Task { await reload() } }
                        .buttonStyle(.borderedProminent).tint(accent)
                        .accessibilityIdentifier("creator-performance-instagram-retry-refresh")
                }
            }

            if loading {
                ProgressView("Loading Instagram metrics…")
                    .font(.footnote).foregroundStyle(muted)
                    .frame(maxWidth: .infinity, minHeight: 58, alignment: .leading)
            } else if failed && accounts.isEmpty {
                stateCard(
                    title: "Instagram metrics couldn’t load.",
                    detail: "Your account settings and saved metrics haven’t been changed."
                ) {
                    Button("Try again") { Task { await reload() } }
                        .buttonStyle(.borderedProminent).tint(accent)
                }
                emptyConnectionState(allowsRefresh: connectionStatusOwnerID != nil)
            } else if accounts.isEmpty {
                emptyConnectionState(allowsRefresh: true)
            } else {
                ForEach(accounts) { account in accountCard(account) }
            }

            Text("These are current profile counters, not historical reach, views, or engagement analytics.")
                .font(.caption).foregroundStyle(muted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(surface, in: RoundedRectangle(cornerRadius: 18))
        .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(line, lineWidth: 1))
        .task { await reload() }
    }

    @ViewBuilder
    private func emptyConnectionState(allowsRefresh: Bool) -> some View {
        if connectionStatus.isConnected {
            if refreshableConnections.isEmpty {
                stateCard(
                    title: "Instagram connected",
                    detail: "Your account is linked, but its permission isn’t ready for a profile-metrics refresh yet. Check Social accounts for the latest connection status."
                ) { EmptyView() }
            } else {
                ForEach(refreshableConnections) { connection in
                    stateCard(
                        title: connection.displayHandle == "Connected Instagram account"
                            ? "Instagram connected"
                            : "Instagram · @\(connection.displayHandle)",
                        detail: allowsRefresh
                            ? "Your account is linked. No verified profile snapshot is available yet."
                            : "Your Instagram connection is confirmed, but its metrics could not load."
                    ) {
                        if allowsRefresh && NativeInstagramConnectionService.isConfigured {
                            Button("Refresh profile counts") {
                                Task { await refresh(connectionID: connection.id) }
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(accent)
                            .frame(minHeight: 44, alignment: .leading)
                            .accessibilityIdentifier(
                                "creator-performance-instagram-empty-refresh-\(connection.id.uuidString)"
                            )
                        } else if allowsRefresh {
                            Text("Refresh is unavailable until Meta app review and provider setup are complete.")
                                .font(.caption)
                                .foregroundStyle(muted)
                                .fixedSize(horizontal: false, vertical: true)
                        } else {
                            EmptyView()
                        }
                    }
                }
            }
        } else {
            CreatorInstagramConnectionPanel(
                appearance: appearance,
                connectionStatus: connectionStatus,
                expectedOwnerID: connectionStatusOwnerID
            ) { allowProviderRefresh in
                guard let expectedOwnerID = connectionStatusOwnerID else { return }
                await reload(expectedOwnerID: expectedOwnerID)
                guard allowProviderRefresh, connectionStatusOwnerID == expectedOwnerID else { return }
                if let account = accounts.first {
                    await refresh(connectionID: account.id)
                } else if let connection = refreshableConnections.first {
                    await refresh(connectionID: connection.id)
                }
            }
            .id(ownerID)
        }
    }

    private func accountCard(_ account: CreatorInstagramPerformanceAccount) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            CreatorPerformanceAccountHeader(
                isAccessibilitySize: dynamicTypeSize.isAccessibilitySize,
                compactSpacing: 10,
                minimumSpacer: 4
            ) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Instagram · current profile snapshot")
                        .font(.caption.weight(.bold)).tracking(0.6).foregroundStyle(accent)
                    Text("@\(account.displayHandle)")
                        .font(.subheadline.weight(.semibold)).foregroundStyle(ink)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(account.retrievedAt.map {
                        "Updated \($0.formatted(date: .abbreviated, time: .shortened))"
                    } ?? "Not refreshed yet")
                        .font(.caption).foregroundStyle(muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } action: {
                Button {
                    Task { await refresh(account) }
                } label: {
                    if busyConnectionID == account.id {
                        ProgressView().controlSize(.small)
                    } else {
                        Label("Refresh", systemImage: "arrow.clockwise")
                            .font(.caption.weight(.semibold))
                    }
                }
                .buttonStyle(.bordered)
                .tint(accent)
                .disabled(busyConnectionID != nil
                    || connectionStatusOwnerID == nil
                    || !refreshableConnections.contains { $0.id == account.id }
                    || !NativeInstagramConnectionService.isConfigured)
                .accessibilityHint(!NativeInstagramConnectionService.isConfigured
                    ? "Refresh is unavailable until Meta app review and provider setup are complete."
                    : connectionStatusOwnerID == nil
                        ? "Refresh account status before requesting a profile update."
                        : "Refresh the current Instagram profile snapshot.")
                .accessibilityIdentifier("creator-performance-instagram-refresh-\(account.id.uuidString)")
            }

            if account.hasVerifiedSnapshot,
               let followerCount = account.followerCount,
               let mediaCount = account.mediaCount {
                LazyVGrid(columns: creatorPerformanceMetricColumns(
                    isAccessibilitySize: dynamicTypeSize.isAccessibilitySize
                ), spacing: 9) {
                    metric("Followers", value: followerCount)
                    metric("Posts", value: mediaCount)
                }
                if !NativeInstagramConnectionService.isConfigured {
                    Text("This is the last verified snapshot. Refresh will be available after Meta app review and provider setup.")
                        .font(.caption).foregroundStyle(muted)
                        .fixedSize(horizontal: false, vertical: true)
                } else if account.syncState == "unavailable" {
                    Text(account.requiresReconnect
                        ? "Reconnect Instagram in Profile → Social accounts to keep this snapshot up to date."
                        : "The last verified snapshot is shown. Instagram couldn’t provide a newer one.")
                        .font(.caption).foregroundStyle(muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } else {
                Text(!NativeInstagramConnectionService.isConfigured
                    ? "A verified profile snapshot will appear after Meta app review and provider setup are complete."
                    : account.requiresReconnect
                        ? "Reconnect Instagram in Profile → Social accounts to restore access."
                        : account.syncState == "unavailable"
                            ? "Instagram hasn’t returned a verified profile snapshot. Check access and try refreshing again."
                            : "No verified profile snapshot yet. Refresh to request the current account counts.")
                    .font(.footnote).foregroundStyle(muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(dark ? CosignTheme.darkSoftSurface : CosignTheme.contentGlassWash,
                    in: RoundedRectangle(cornerRadius: 15))
        .overlay(RoundedRectangle(cornerRadius: 15).strokeBorder(line, lineWidth: 1))
    }

    private func metric(_ title: String, value: Int64) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(.caption).foregroundStyle(muted)
            Text(NumberFormatter.localizedString(from: NSNumber(value: value), number: .decimal))
                .font(.title3.weight(.bold).monospacedDigit()).foregroundStyle(ink)
                .minimumScaleFactor(0.75)
                .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, minHeight: 66, alignment: .leading)
        .padding(.horizontal, 12)
        .background(dark ? CosignTheme.darkSoftSurface : CosignTheme.contentGlassWash,
                    in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(line.opacity(0.8), lineWidth: 1))
    }

    private func stateCard<Actions: View>(
        title: String, detail: String, @ViewBuilder actions: () -> Actions
    ) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(ink)
            Text(detail).font(.footnote).foregroundStyle(muted).fixedSize(horizontal: false, vertical: true)
            actions()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(dark ? CosignTheme.darkSoftSurface : CosignTheme.contentGlassWash,
                    in: RoundedRectangle(cornerRadius: 15))
        .overlay(RoundedRectangle(cornerRadius: 15).strokeBorder(line, lineWidth: 1))
    }

    @MainActor
    private func reload(expectedOwnerID: UUID? = nil) async {
        loading = accounts.isEmpty
        failed = false
        var expectedOwner: UUID?
        var authClient: SupabaseClient?
        connectionStatusOwnerID = nil
        connectionStatus = .checking
        do {
            let client = try CosignBackend.client
            authClient = client
            let session = try await client.auth.session
            let currentOwner = session.user.id
            expectedOwner = currentOwner
            guard expectedOwnerID == nil || expectedOwnerID == currentOwner else {
                throw CreatorInstagramPerformanceServiceError.accountChanged
            }
            if ownerID != currentOwner {
                accounts = []
                refreshableConnections = []
                connectionStatusOwnerID = nil
                connectionStatus = .unavailable
                busyConnectionID = nil
                message = nil
            }
            ownerID = currentOwner
            let connections = try await CampaignApplicationService.listCreatorConnections(
                creatorUserID: currentOwner
            )
            guard client.auth.currentSession?.user.id == currentOwner else {
                throw CreatorInstagramPerformanceServiceError.accountChanged
            }
            refreshableConnections = connections.compactMap { connection in
                CreatorInstagramPerformanceConnectionPolicy.refreshableConnection(
                    id: connection.id,
                    displayHandle: connection.display_handle,
                    platform: connection.platform.rawValue,
                    state: connection.state.rawValue
                )
            }
            connectionStatus = CreatorSocialConnectionStatus.resolve(
                hasSnapshot: true,
                isLoading: false,
                states: connections
                    .filter { $0.platform == .instagram }
                    .map(\.state)
            )
            connectionStatusOwnerID = currentOwner
            accounts = try await CreatorInstagramPerformanceService.load(expectedOwnerID: currentOwner)
        } catch {
            let activeOwner: UUID?
            if let authClient {
                activeOwner = authClient.auth.currentSession?.user.id
            } else {
                activeOwner = nil
            }
            let isAccountChange: Bool
            if let performanceError = error as? CreatorInstagramPerformanceServiceError,
               case .accountChanged = performanceError {
                isAccountChange = true
            } else {
                isAccountChange = false
            }
            let preserveConnectionStatus = CreatorInstagramPerformanceConnectionStatusPolicy.shouldPreserveAfterFailure(
                loadedOwnerID: connectionStatusOwnerID,
                expectedOwnerID: expectedOwner,
                activeOwnerID: activeOwner,
                isAccountChange: isAccountChange
            )
            if !preserveConnectionStatus {
                connectionStatus = .unavailable
                refreshableConnections = []
                connectionStatusOwnerID = nil
            }
            let preserveCachedAccounts = CreatorPerformanceCachedAccountsRefreshPolicy.shouldPreserve(
                hasCachedAccounts: !accounts.isEmpty,
                expectedOwnerID: expectedOwner,
                cachedOwnerID: ownerID,
                activeOwnerID: activeOwner,
                isAccountChange: isAccountChange
            )
            if !preserveCachedAccounts {
                ownerID = nil
                accounts = []
            }
            failed = true
        }
        loading = false
    }

    @MainActor
    private func refresh(connectionID: UUID) async {
        guard let expectedOwnerID = connectionStatusOwnerID,
              busyConnectionID == nil,
              refreshableConnections.contains(where: { $0.id == connectionID }) else { return }
        guard NativeInstagramConnectionService.isConfigured else {
            message = "Instagram metrics refresh is unavailable until Meta app review and provider setup are complete."
            messageIsError = false
            return
        }
        busyConnectionID = connectionID
        message = nil
        defer { busyConnectionID = nil }
        do {
            try await CreatorInstagramPerformanceService.refresh(
                connectionID: connectionID, expectedOwnerID: expectedOwnerID
            )
            await reload(expectedOwnerID: expectedOwnerID)
            guard connectionStatusOwnerID == expectedOwnerID else { return }
            message = "Instagram profile counts were updated."
            messageIsError = false
        } catch {
            guard connectionStatusOwnerID == expectedOwnerID else { return }
            let failure = error as? CreatorInstagramPerformanceServiceError ?? .invalidResponse
            if failure == .reconnectRequired {
                accounts.removeAll { $0.id == connectionID }
                refreshableConnections.removeAll { $0.id == connectionID }
            }
            message = failure.refreshMessage
            messageIsError = true
            if failure == .accountChanged || failure == .reconnectRequired || failure == .connectionUnavailable {
                await reload(expectedOwnerID: expectedOwnerID)
            }
        }
    }

    @MainActor
    private func refresh(_ account: CreatorInstagramPerformanceAccount) async {
        await refresh(connectionID: account.id)
    }
}
