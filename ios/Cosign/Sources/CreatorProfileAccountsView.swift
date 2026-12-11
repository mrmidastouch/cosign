import SwiftUI
import Supabase
import Security

private struct CreatorAccountSettingsReadParameters: Encodable {
    let p_profile_id: UUID
}

private struct SetFeaturedCreatorAccountsParameters: Encodable {
    let p_profile_id: UUID
    let p_expected_revision: Int64
    let p_request_id: UUID
    let p_connection_ids: [UUID]
}

struct CreatorAccountSettingsSnapshot: Decodable {
    var profile_revision: Int64?
    var connections: [CreatorAccountSettingsConnection]

    func connection(matching account: CreatorAccountSettingsConnection) -> CreatorAccountSettingsConnection? {
        connections.first { $0.connection_id == account.connection_id && $0.platform == account.platform }
    }
}

struct CreatorAccountSettingsConnection: Decodable, Identifiable, Equatable {
    let connection_id: UUID
    let platform: CosignSocialPlatform
    let display_handle: String?
    let provider_display_name: String?
    let state: CosignSocialConnectionState
    let ownership_verified_at: String?
    let last_synced_at: String?
    var is_featured: Bool

    var id: UUID { connection_id }

    var isOwnershipVerified: Bool {
        NativeTikTokConnectionPolicy.isVerifiedTimestamp(ownership_verified_at)
    }

    var canBeFeatured: Bool {
        isOwnershipVerified && [
            .connected, .syncPending, .healthy, .permissionLimited,
        ].contains(state)
    }

    var canReconnectYouTube: Bool {
        platform == .youtube && isOwnershipVerified && [.revoked, .disconnected, .permissionLimited].contains(state)
    }

    var platformName: String {
        switch platform {
        case .tiktok: "TikTok"
        case .tiktokShop: "TikTok Shop"
        case .instagram: "Instagram"
        case .facebook: "Facebook"
        case .youtube: "YouTube"
        }
    }

    var disconnectionConfirmationMessage: String {
        switch platform {
        case .instagram:
            "This removes Cosign’s stored Instagram token and profile eligibility. To revoke authorization at Instagram, remove Cosign from your Instagram connected apps."
        case .youtube:
            "This removes your YouTube connection, stored token, and performance snapshots from Cosign, then asks Google to revoke access. If Google can’t revoke it, remove Cosign from your Google Account settings."
        case .tiktok:
            "This removes the account from profile eligibility and asks TikTok to revoke Cosign’s access. The account stays disconnected if TikTok can’t complete revocation yet."
        case .tiktokShop, .facebook:
            "This removes the account from profile eligibility."
        }
    }

    var stateDescription: String {
        switch state {
        case .authorizationPending: "Authorization pending"
        case .connected: "Connected"
        case .syncPending: "Sync pending"
        case .healthy: "Connected and synced"
        case .permissionLimited: "Limited provider permissions"
        case .disconnected: "Disconnected"
        case .revoked: "Provider access revoked"
        case .providerUnavailable: "Provider unavailable"
        }
    }

    var ownershipDescription: String {
        isOwnershipVerified ? "Ownership verified" : "Ownership not verified"
    }

    var publicAvailabilityDescription: String? {
        guard !canBeFeatured else { return nil }
        switch state {
        case .authorizationPending:
            return "Not shown publicly while authorization is pending."
        case .disconnected, .revoked:
            if platform == .tiktok {
                return "Not shown publicly. Reconnect with TikTok to verify ownership again."
            }
            if platform == .instagram {
                return "Not shown publicly. Reconnect with Instagram to verify ownership again."
            }
            if platform == .youtube {
                return "Not shown publicly while this YouTube channel is disconnected."
            }
            return "Not shown publicly. Reconnection isn’t available yet."
        case .providerUnavailable:
            return "Not shown publicly while the provider is unavailable."
        case .connected, .syncPending, .healthy, .permissionLimited:
            return isOwnershipVerified
                ? "Not shown publicly until the connection is active."
                : "Not shown publicly until ownership is verified."
        }
    }

    static func publiclyFeaturedIDs(
        in connections: [CreatorAccountSettingsConnection]
    ) -> Set<UUID> {
        Set(connections.filter { $0.is_featured && $0.canBeFeatured }
            .map(\.connection_id))
    }

    static func selectableFeaturedIDs(
        in connections: [CreatorAccountSettingsConnection],
        preserving selection: Set<UUID>? = nil
    ) -> Set<UUID> {
        let eligibleIDs = Set(connections.filter(\.canBeFeatured).map(\.connection_id))
        return selection.map { $0.intersection(eligibleIDs) }
            ?? publiclyFeaturedIDs(in: connections)
    }

    var statusSymbol: String {
        switch state {
        case .authorizationPending: "hourglass"
        case .connected: "checkmark.seal"
        case .syncPending: "arrow.triangle.2.circlepath"
        case .healthy: "checkmark.seal.fill"
        case .permissionLimited: "exclamationmark.triangle"
        case .disconnected: "link.slash"
        case .revoked: "xmark.seal"
        case .providerUnavailable: "icloud.slash"
        }
    }
}

enum CreatorAccountSettingsRequestContext {
    static func accepts(
        requestGeneration: Int,
        currentGeneration: Int,
        requestSession: EmailRecoverySessionPolicy.Identity,
        currentSession: EmailRecoverySessionPolicy.Identity?,
        displayedSession: EmailRecoverySessionPolicy.Identity?
    ) -> Bool {
        requestGeneration == currentGeneration &&
            CreatorAccountSettingsSessionPolicy.matches(expected: requestSession, active: currentSession) &&
            requestSession == displayedSession
    }
}

enum CreatorAccountDisconnectionState: Equatable {
    case disconnected
    case connected
    case unconfirmed

    static func resolve(
        connection: CreatorAccountSettingsConnection, in snapshot: CreatorAccountSettingsSnapshot?
    ) -> Self {
        guard let match = snapshot?.connection(matching: connection) else { return .unconfirmed }
        switch match.state {
        case .disconnected, .revoked: return .disconnected
        case .connected, .healthy, .syncPending, .permissionLimited: return .connected
        case .authorizationPending, .providerUnavailable: return .unconfirmed
        }
    }

    static func matchesAcknowledgment(
        connection: CreatorAccountSettingsConnection, state: CosignSocialConnectionState,
        in snapshot: CreatorAccountSettingsSnapshot?
    ) -> Bool {
        guard let match = snapshot?.connection(matching: connection) else { return false }
        return match.state == state && match.ownership_verified_at == connection.ownership_verified_at
    }
}

enum CreatorAccountSettingsSessionTransitionAction: Equatable {
    case unchanged
    case clearAndReload
    case clearAndRequireSignIn
}

enum CreatorAccountSettingsSessionTransition {
    static func action(
        displayed: EmailRecoverySessionPolicy.Identity?, next: EmailRecoverySessionPolicy.Identity?
    ) -> CreatorAccountSettingsSessionTransitionAction {
        guard displayed != next else { return .unchanged }
        return next?.sessionID == nil ? .clearAndRequireSignIn : .clearAndReload
    }
}

enum CreatorAccountPanelOutcomePolicy {
    static func shouldClearConnectedOutcome(
        previouslyConnected: Bool,
        currentlyConnected: Bool,
        hasSuccessfulConnectedOutcome: Bool = false
    ) -> Bool {
        !currentlyConnected && (previouslyConnected || hasSuccessfulConnectedOutcome)
    }
}

enum CreatorAccountSettingsSocialStatusPolicy {
    static func resolve(
        hasSnapshot: Bool,
        isLoading: Bool,
        hasFailed: Bool,
        states: [CosignSocialConnectionState]
    ) -> CreatorSocialConnectionStatus {
        let retainedStates = hasFailed
            ? states.filter { [
                .connected, .syncPending, .healthy, .permissionLimited,
            ].contains($0) }
            : states
        return CreatorSocialConnectionStatus.resolve(
            hasSnapshot: hasSnapshot && !isLoading && !hasFailed,
            isLoading: isLoading,
            states: retainedStates
        )
    }
}

struct PendingFeaturedAccountsSave: Codable, Equatable {
    let revision: Int64
    let requestID: UUID
    let connectionIDs: [UUID]
}

private enum FeaturedAccountsAttemptStoreError: Error {
    case unavailable(OSStatus)
    case invalidSavedAttempt
    case differentAttemptPending
}

private enum FeaturedAccountsAttemptStore {
    private static let service = "com.cosign.featured-accounts-attempt"

    private static func query(userID: UUID, profileID: UUID) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String:
                "\(userID.uuidString.lowercased()):\(profileID.uuidString.lowercased())"
        ]
    }

    static func load(userID: UUID, profileID: UUID) throws -> PendingFeaturedAccountsSave? {
        var request = query(userID: userID, profileID: profileID)
        request[kSecReturnData as String] = true
        request[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(request as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else {
            throw FeaturedAccountsAttemptStoreError.unavailable(status)
        }
        guard let data = result as? Data,
              let attempt = try? JSONDecoder().decode(PendingFeaturedAccountsSave.self, from: data),
              attempt.revision > 0,
              Set(attempt.connectionIDs).count == attempt.connectionIDs.count else {
            throw FeaturedAccountsAttemptStoreError.invalidSavedAttempt
        }
        return attempt
    }

    static func save(
        _ attempt: PendingFeaturedAccountsSave, userID: UUID, profileID: UUID
    ) throws {
        if let saved = try load(userID: userID, profileID: profileID), saved != attempt {
            throw FeaturedAccountsAttemptStoreError.differentAttemptPending
        }
        let base = query(userID: userID, profileID: profileID)
        let data = try JSONEncoder().encode(attempt)
        let update = SecItemUpdate(base as CFDictionary,
                                   [kSecValueData as String: data] as CFDictionary)
        if update == errSecSuccess { return }
        guard update == errSecItemNotFound else {
            throw FeaturedAccountsAttemptStoreError.unavailable(update)
        }
        var add = base
        add[kSecValueData as String] = data
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let status = SecItemAdd(add as CFDictionary, nil)
        guard status == errSecSuccess else {
            throw FeaturedAccountsAttemptStoreError.unavailable(status)
        }
    }

    static func clear(
        _ attempt: PendingFeaturedAccountsSave, userID: UUID, profileID: UUID
    ) throws {
        if let saved = try load(userID: userID, profileID: profileID),
           saved.requestID != attempt.requestID {
            throw FeaturedAccountsAttemptStoreError.differentAttemptPending
        }
        let status = SecItemDelete(query(userID: userID, profileID: profileID) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw FeaturedAccountsAttemptStoreError.unavailable(status)
        }
    }
}

enum CreatorAccountSettingsSessionPolicy {
    static func matches(expected: EmailRecoverySessionPolicy.Identity, active: EmailRecoverySessionPolicy.Identity?) -> Bool {
        expected.sessionID != nil && active == expected
    }
}

enum CreatorAccountSettingsService {
    private static let requestSession: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 12
        configuration.timeoutIntervalForResource = 15
        configuration.waitsForConnectivity = false
        return URLSession(configuration: configuration)
    }()

    static func load(
        profileID: UUID,
        expectedSession: EmailRecoverySessionPolicy.Identity
    ) async throws -> CreatorAccountSettingsSnapshot {
        let (authClient, requestClient) = try sessionPinnedClients(
            expectedSession: expectedSession
        )
        let snapshot: CreatorAccountSettingsSnapshot = try await requestClient
            .rpc("get_my_creator_account_settings", params:
                CreatorAccountSettingsReadParameters(p_profile_id: profileID))
            .execute().value
        try confirmSession(expectedSession, authClient: authClient)
        guard let revision = snapshot.profile_revision, revision > 0,
              Set(snapshot.connections.map(\.connection_id)).count == snapshot.connections.count else {
            throw CreatorAccountSettingsServiceError.unavailable
        }
        return snapshot
    }

    static func loadDeletionConnections(
        expectedSession: EmailRecoverySessionPolicy.Identity
    ) async throws -> CreatorAccountSettingsSnapshot {
        let authClient = try CosignBackend.client
        try confirmSession(expectedSession, authClient: authClient)
        let connections = try await CampaignApplicationService.listCreatorConnections(creatorUserID: expectedSession.ownerID)
        try confirmSession(expectedSession, authClient: authClient)
        return CreatorAccountSettingsSnapshot(profile_revision: nil, connections: connections.map { connection in
            CreatorAccountSettingsConnection(
                connection_id: connection.id, platform: connection.platform,
                display_handle: connection.display_handle, provider_display_name: connection.provider_display_name,
                state: connection.state, ownership_verified_at: connection.ownership_verified_at,
                last_synced_at: connection.last_synced_at, is_featured: false
            )
        })
    }

    static func save(
        profileID: UUID,
        expectedSession: EmailRecoverySessionPolicy.Identity,
        attempt: PendingFeaturedAccountsSave
    ) async throws -> Int64 {
        let (authClient, requestClient) = try sessionPinnedClients(
            expectedSession: expectedSession
        )
        let revision: Int64 = try await requestClient.rpc("set_my_creator_featured_accounts", params:
            SetFeaturedCreatorAccountsParameters(
                p_profile_id: profileID,
                p_expected_revision: attempt.revision,
                p_request_id: attempt.requestID,
                p_connection_ids: attempt.connectionIDs.sorted { $0.uuidString < $1.uuidString }
            )).execute().value
        try confirmSession(expectedSession, authClient: authClient)
        return revision
    }

    private static func sessionPinnedClients(
        expectedSession: EmailRecoverySessionPolicy.Identity
    ) throws -> (auth: SupabaseClient, request: SupabaseClient) {
        let authClient = try CosignBackend.client
        guard !Task.isCancelled, let session = authClient.auth.currentSession,
              CreatorAccountSettingsSessionPolicy.matches(
                expected: expectedSession, active: EmailAuthService.recoveryIdentity(session)
              ) else {
            throw CreatorAccountSettingsServiceError.ownerChanged
        }
        let requestClient = try CosignBackend.client(
            accessToken: session.accessToken,
            session: requestSession
        )
        try confirmSession(expectedSession, authClient: authClient)
        return (authClient, requestClient)
    }

    private static func confirmSession(
        _ expectedSession: EmailRecoverySessionPolicy.Identity,
        authClient: SupabaseClient
    ) throws {
        let activeSession = authClient.auth.currentSession.map(EmailAuthService.recoveryIdentity)
        guard !Task.isCancelled, CreatorAccountSettingsSessionPolicy.matches(
            expected: expectedSession, active: activeSession
        ) else {
            throw CreatorAccountSettingsServiceError.ownerChanged
        }
    }

    static func listPublic(handle: String) async throws -> [PublishedFeaturedSocialAccount] {
        let client = try CosignBackend.publicClient
        // Propagate missing-RPC and request failures so PublishedProfileService
        // can report verified accounts as unavailable instead of falsely claiming
        // that the Creator has no public accounts.
        let rows: [PublishedFeaturedSocialAccount] = try await client
            .rpc("list_public_creator_featured_accounts", params:
                PublishedFeaturedAccountsParameters(p_handle: handle))
            .execute().value
        return rows
    }
}

private enum CreatorAccountSettingsServiceError: Error {
    case unavailable
    case ownerChanged
}

private struct PublishedFeaturedAccountsParameters: Encodable {
    let p_handle: String
}

private enum CreatorAccountSettingsPhase: Equatable {
    case loading, ready, saving, uncertain, conflict, failed
}

private typealias CreatorAccountDisconnectionAcknowledgment = (
    state: CosignSocialConnectionState, message: String, isError: Bool
)

private struct CreatorAccountDisconnectionIntent {
    let connection: CreatorAccountSettingsConnection
    let session: EmailRecoverySessionPolicy.Identity
    let profileID: UUID?
}

private struct CreatorAccountConnectionMutation {
    let intent: CreatorAccountDisconnectionIntent
    let generation: Int
}

private struct CreatorAccountDisconnectionCheck {
    let connection: CreatorAccountSettingsConnection
    let session: EmailRecoverySessionPolicy.Identity
    let profileID: UUID?
    let nextReadGeneration: Int
    let acknowledgment: CreatorAccountDisconnectionAcknowledgment?
}

struct CreatorProfileAccountsView: View {
    let appearance: CosignAppearance
    private let initialProfileID: UUID?
    private let deletionHoldOwnerID: UUID?

    init(appearance: CosignAppearance, profileID: UUID? = nil) {
        self.appearance = appearance
        initialProfileID = profileID
        deletionHoldOwnerID = nil
    }

    init(appearance: CosignAppearance, deletionHoldOwnerID: UUID) {
        self.appearance = appearance
        initialProfileID = nil
        self.deletionHoldOwnerID = deletionHoldOwnerID
    }

    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.scenePhase) private var scenePhase
    @State private var profileID: UUID?
    @State private var actorSession: EmailRecoverySessionPolicy.Identity?
    @State private var snapshot: CreatorAccountSettingsSnapshot?
    @State private var featuredIDs: Set<UUID> = []
    @State private var savedFeaturedIDs: Set<UUID> = []
    @State private var pendingSave: PendingFeaturedAccountsSave?
    @State private var phase: CreatorAccountSettingsPhase = .loading
    @State private var message: String?
    @State private var socialConnectionMessage: String?
    @State private var socialConnectionMessageIsError = false
    @State private var disconnectionCheck: CreatorAccountDisconnectionCheck?
    @State private var pendingAccountDisconnection: CreatorAccountDisconnectionIntent?
    @State private var disconnectionSession: EmailRecoverySessionPolicy.Identity?
    @State private var showingDisconnectConfirmation = false
    @State private var disconnectingConnectionID: UUID?
    @State private var reconnectingYouTubeConnectionID: UUID?
    @State private var youtubeReconnectSession: EmailRecoverySessionPolicy.Identity?
    @State private var connectionMutationGeneration = 0
    @State private var requestGeneration = 0

    private var actorUserID: UUID? { actorSession?.ownerID }
    private var dark: Bool { colorScheme == .dark }
    private var ink: Color { dark ? CosignTheme.darkInk : CosignTheme.ink }
    private var muted: Color { dark ? CosignTheme.darkMuted : CosignTheme.muted }
    private var surface: Color { dark ? CosignTheme.darkSurface : CosignTheme.softSurface }
    private var border: Color { dark ? Color.white.opacity(0.16) : CosignTheme.lavenderWash }
    private var accent: Color { dark ? CosignTheme.darkAppearanceAccent : CosignTheme.appearanceAccent }

    private func contentCardSurface(cornerRadius: CGFloat) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        return Group {
            if dark {
                if #available(iOS 26.0, *) {
                    shape.glassEffect(.regular.tint(accent.opacity(0.12)), in: shape)
                } else {
                    shape.fill(.ultraThinMaterial)
                        .overlay { shape.fill(surface.opacity(0.78)) }
                }
            } else {
                shape.fill(CosignTheme.contentGlassWash)
            }
        }
        .overlay {
            if dark {
                shape.strokeBorder(CosignTheme.darkSoftBorder, lineWidth: 1)
            } else {
                shape.strokeBorder(CosignTheme.contentGlassBorder, lineWidth: 1)
            }
        }
    }
    private var successInk: Color { dark ? CosignTheme.darkSuccessInk : CosignTheme.successInk }
    private var warningInk: Color { dark ? CosignTheme.darkWarningInk : CosignTheme.warningInk }
    private var errorInk: Color { dark ? CosignTheme.darkErrorInk : CosignTheme.errorInk }
    private var stacksForLargeText: Bool {
        dynamicTypeSize.isAccessibilitySize || dynamicTypeSize == .xxxLarge
    }
    private var didSave: Bool { message == "Featured accounts saved." }
    private var connectionMutationInProgress: Bool {
        disconnectingConnectionID != nil || reconnectingYouTubeConnectionID != nil
    }
    private var locked: Bool {
        connectionMutationInProgress || [.loading, .saving, .uncertain, .conflict, .failed].contains(phase)
    }
    private var dirty: Bool { featuredIDs != savedFeaturedIDs }
    private var canSave: Bool {
        deletionHoldOwnerID == nil && !connectionMutationInProgress
            && [.ready, .uncertain].contains(phase) && (phase == .uncertain || dirty)
    }
    private func socialConnectionStatus(
        for platform: CosignSocialPlatform
    ) -> CreatorSocialConnectionStatus {
        CreatorAccountSettingsSocialStatusPolicy.resolve(
            hasSnapshot: snapshot != nil && phase != .loading && phase != .failed,
            isLoading: phase == .loading,
            hasFailed: phase == .failed,
            states: snapshot?.connections
                .filter { $0.platform == platform }
                .map(\.state) ?? []
        )
    }

    private var socialConnectionFeedback: (message: String, isError: Bool)? {
        if let disconnectionSession, EmailAuthService.activeRecoveryIdentity != disconnectionSession {
            return nil
        }
        guard let check = disconnectionCheck else {
            return socialConnectionMessage.map { ($0, socialConnectionMessageIsError) }
        }
        guard phase != .loading, requestGeneration >= check.nextReadGeneration,
              actorUserID == check.session.ownerID, profileID == check.profileID,
              EmailAuthService.activeRecoveryIdentity == check.session else { return nil }
        let platformName = check.connection.platformName
        let loaded = phase == .failed ? nil : snapshot
        switch CreatorAccountDisconnectionState.resolve(connection: check.connection, in: loaded) {
        case .disconnected:
            if requestGeneration == check.nextReadGeneration, let acknowledgment = check.acknowledgment,
               CreatorAccountDisconnectionState.matchesAcknowledgment(
                   connection: check.connection, state: acknowledgment.state, in: loaded
               ) {
                return (acknowledgment.message, acknowledgment.isError)
            }
            return ("\(platformName) is disconnected from Cosign. Provider revocation couldn’t be confirmed.", true)
        case .connected:
            return ("\(platformName) is currently connected to Cosign.", true)
        case .unconfirmed:
            return ("\(platformName)’s current connection status couldn’t be confirmed. Reload account settings.", true)
        }
    }

    var body: some View {
        ZStack {
            CosignWorkspaceBackground(isDark: dark)
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    header
                    CosignWorkspacePageHeading(
                        title: "Social accounts",
                        detail: deletionHoldOwnerID == nil
                            ? "Only connected accounts with verified ownership can appear on your profile."
                            : "Disconnect linked accounts, then return to Account & data to check the hold.",
                        isDark: dark
                    )

                    if deletionHoldOwnerID == nil {
                        connectionPanels
                    }

                    if let feedback = socialConnectionFeedback {
                        Label(feedback.message,
                              systemImage: feedback.isError
                                ? "exclamationmark.circle.fill" : "checkmark.circle.fill")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(feedback.isError ? errorInk : successInk)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .accessibilityElement(children: .combine)
                            .accessibilityAddTraits(.updatesFrequently)
                    }

                    if phase == .loading {
                        ProgressView("Loading account settings…")
                            .frame(maxWidth: .infinity, minHeight: 100)
                            .tint(accent)
                    } else if phase == .failed {
                        failurePanel
                    } else if let snapshot {
                        if deletionHoldOwnerID != nil {
                            deletionConnectionsSection(snapshot.connections)
                        } else if snapshot.connections.isEmpty {
                            noConnectionsPanel
                        } else {
                            connectionSection(snapshot.connections)
                        }
                    }
                }
                .frame(maxWidth: CosignTheme.workspaceContentMaxWidth, alignment: .leading).frame(maxWidth: .infinity)
                .padding(.horizontal, CosignTheme.mobileContentInset).padding(.top, 18).padding(.bottom, 34)
            }
            .scrollIndicators(.hidden)
            .refreshable {
                guard phase == .ready else { return }
                await reloadLatestSettings()
            }
        }
        .navigationBarBackButtonHidden(true)
        .preferredColorScheme(colorScheme(for: appearance))
        .confirmationDialog(
            disconnectDialogTitle,
            isPresented: $showingDisconnectConfirmation,
            titleVisibility: .visible
        ) {
            Button(
                disconnectActionTitle,
                role: .destructive
            ) {
                guard let intent = pendingAccountDisconnection else { return }
                pendingAccountDisconnection = nil
                Task { await disconnectAccount(intent) }
            }
            Button("Cancel", role: .cancel) {
                pendingAccountDisconnection = nil
            }
        } message: {
            Text(disconnectDialogMessage)
        }
        .task { await load() }
        .task { await watchAuthChanges() }
        .onAppear {
            guard deletionHoldOwnerID == nil,
                  let analyticsOwnerID = ProductAnalyticsService.currentAuthenticatedActorID else { return }
            Task { await ProductAnalyticsService.recordPageView(.creatorSocialAccounts, expectedActorID: analyticsOwnerID) }
        }
        .onChange(of: scenePhase) { _, newPhase in
            guard newPhase == .active, phase != .loading, phase != .saving else { return }
            Task { await reloadLatestSettings() }
        }
    }

    private var connectionPanels: some View {
        Group {
            CreatorTikTokConnectionPanel(
                appearance: appearance,
                connectionStatus: socialConnectionStatus(for: .tiktok),
                expectedOwnerID: actorUserID
            ) {
                disconnectionCheck = nil
                await reloadLatestSettings()
            }
            CreatorInstagramConnectionPanel(
                appearance: appearance,
                connectionStatus: socialConnectionStatus(for: .instagram),
                needsReconnect: socialConnectionStatus(for: .instagram).isConnected
                    && (snapshot?.connections.contains {
                        $0.platform == .instagram && $0.state == .permissionLimited
                    } ?? false),
                expectedOwnerID: actorUserID
            ) { _ in
                disconnectionCheck = nil
                await reloadLatestSettings()
            }
            CreatorYouTubeConnectionPanel(
                appearance: appearance,
                connectionStatus: socialConnectionStatus(for: .youtube),
                expectedOwnerID: actorUserID
            ) { result, _ in
                let owner = actorUserID
                let session = EmailAuthService.activeRecoveryIdentity
                disconnectionCheck = nil
                await reloadLatestSettings()
                guard actorUserID == owner, EmailAuthService.activeRecoveryIdentity == session else { return }
                socialConnectionMessage = result.selectionRecoveryMessage
                socialConnectionMessageIsError = socialConnectionMessage != nil
            }
        }
        .id(actorSession)
        .disabled(connectionMutationInProgress)
    }

    private var header: some View {
        Group {
            if stacksForLargeText {
                VStack(alignment: .leading, spacing: 10) {
                    backButton
                    wordmark
                }
            } else {
                HStack {
                    backButton
                    Spacer()
                    wordmark
                }
            }
        }
    }

    private var disconnectDialogTitle: String {
        guard let account = pendingAccountDisconnection?.connection else { return "Disconnect account from Cosign?" }
        return "Disconnect \(account.platformName) from Cosign?"
    }

    private var disconnectActionTitle: String {
        guard let account = pendingAccountDisconnection?.connection else { return "Disconnect account" }
        if account.platform == .tiktok, account.state == .disconnected {
            return "Retry access revocation"
        }
        return "Disconnect \(account.platformName)"
    }

    private var disconnectDialogMessage: String {
        guard let account = pendingAccountDisconnection?.connection else {
            return "This removes the account from profile eligibility."
        }
        return account.disconnectionConfirmationMessage
    }

    private var backButton: some View {
        Button { dismiss() } label: {
            Label(deletionHoldOwnerID == nil ? "Back to profile" : "Back to Account & data", systemImage: "chevron.left")
                .font(.subheadline.weight(.semibold)).frame(minHeight: 44)
        }
        .tint(accent)
        .accessibilityHint(deletionHoldOwnerID == nil
                           ? "Returns to your Creator profile settings." : "Refreshes your deletion status.")
    }

    private var wordmark: some View {
        CosignWordmarkArtwork(isDark: dark, width: 95)
    }

    private func connectionSection(_ connections: [CreatorAccountSettingsConnection]) -> some View {
        let eligibleConnections = connections.filter(\.canBeFeatured)
        let ineligibleConnections = connections.filter { !$0.canBeFeatured }
        let eligibleIDs = Set(eligibleConnections.map(\.connection_id))
        let selectedEligibleCount = featuredIDs.intersection(eligibleIDs).count
        return section("Accounts") {
            ForEach(eligibleConnections) { account in accountRow(account) }
            if !ineligibleConnections.isEmpty {
                if !eligibleConnections.isEmpty {
                    Rectangle().fill(border).frame(height: 1)
                }
                Text("Not eligible for public display")
                    .font(.subheadline.weight(.semibold)).foregroundStyle(muted)
                    .accessibilityAddTraits(.isHeader)
                    .padding(.top, eligibleConnections.isEmpty ? 0 : 2)
                ForEach(ineligibleConnections) { account in accountRow(account) }
            }
            Rectangle().fill(border).frame(height: 1)

            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(eligibleIDs.isEmpty
                         ? "No eligible accounts are available to show."
                         : "\(selectedEligibleCount) of \(eligibleIDs.count) eligible accounts selected")
                        .font(.subheadline.weight(.semibold)).foregroundStyle(ink)
                    Text(selectionStatusText(selectedCount: selectedEligibleCount))
                        .font(.footnote).foregroundStyle(muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }

            if let message {
                HStack(alignment: .top, spacing: 9) {
                    Image(systemName: didSave
                          ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                        .foregroundStyle(didSave ? successInk : errorInk)
                        .accessibilityHidden(true)
                    Text(message).font(.footnote.weight(.semibold))
                        .foregroundStyle(didSave ? successInk : errorInk)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 5)
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.updatesFrequently)
            }
            if phase == .conflict {
                Button {
                    Task { await reloadLatestSettings() }
                } label: {
                    Label("Reload account settings", systemImage: "arrow.clockwise")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 46)
                }
                .buttonStyle(.bordered).tint(accent)
                .accessibilityHint("Reloads the latest account settings from your profile.")
            }
            Button(phase == .saving ? "Saving…" : phase == .uncertain ? "Retry save" : "Save changes") {
                Task { await save() }
            }
            .font(.subheadline.weight(.bold)).fixedSize(horizontal: false, vertical: true)
            .multilineTextAlignment(.center).frame(maxWidth: .infinity, minHeight: 50)
            .foregroundStyle(CosignTheme.primaryActionForeground(isEnabled: canSave, isDark: dark))
            .background(
                canSave ? CosignTheme.purple : (dark ? CosignTheme.darkSurface : CosignTheme.lightSelectionSurface),
                in: Capsule()
            )
            .overlay {
                if !canSave {
                    Capsule().strokeBorder(
                        dark ? CosignTheme.darkSoftBorder : CosignTheme.backButtonLightBorder.opacity(0.42),
                        lineWidth: 1
                    )
                }
            }
            .disabled(!canSave)
            .accessibilityHint(phase == .uncertain
                               ? "Retries the same saved account selection."
                               : "Saves which verified accounts appear on your profile.")
        }
    }

    private func deletionConnectionsSection(_ connections: [CreatorAccountSettingsConnection]) -> some View {
        section("Account connections") {
            if connections.isEmpty {
                Text("There are no saved connections to show. If the hold remains, contact support from Account & data.")
                    .font(.subheadline).foregroundStyle(muted)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                ForEach(connections) { account in accountRow(account) }
                if connections.contains(where: { !canDisconnectAccount($0) }) {
                    Text("For a connection without a Disconnect action, contact support from Account & data.")
                        .font(.footnote).foregroundStyle(muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private var noConnectionsPanel: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 13) {
                Image(systemName: "link.slash")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(warningInk)
                    .frame(width: 40, height: 40)
                    .background(warningInk.opacity(dark ? 0.16 : 0.09), in: Circle())
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 5) {
                    Text("No connected accounts")
                        .font(.headline.weight(.semibold)).foregroundStyle(ink)
                    Text("Only linked, provider-verified accounts can appear on your profile. Available connection options are shown above.")
                        .font(.subheadline).foregroundStyle(muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Button {
                Task { await reloadLatestSettings() }
            } label: {
                Label("Refresh account status", systemImage: "arrow.clockwise")
                    .font(.footnote.weight(.semibold))
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(accent)
            .accessibilityHint("Checks again for provider-verified accounts.")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(contentCardSurface(cornerRadius: 20))
        .accessibilityElement(children: .contain)
    }

    private func accountRow(_ account: CreatorAccountSettingsConnection) -> some View {
        let selected = featuredIDs.contains(account.connection_id)
        return VStack(alignment: .leading, spacing: 8) {
            Group {
                if deletionHoldOwnerID != nil || !account.canBeFeatured {
                    accountDetails(account)
                } else if stacksForLargeText {
                    stackedAccountRow(account, selected: selected)
                } else {
                    ViewThatFits(in: .horizontal) {
                        HStack(alignment: .center, spacing: 12) {
                            accountDetails(account)
                            Spacer(minLength: 4)
                            featureButton(account, selected: selected)
                        }
                        .fixedSize(horizontal: true, vertical: false)

                        stackedAccountRow(account, selected: selected)
                    }
                }
            }
            if deletionHoldOwnerID == nil, account.canReconnectYouTube, NativeYouTubeConnectionService.isConfigured {
                Button {
                    Task { await reconnectYouTubeAccount(account) }
                } label: {
                    Label(reconnectingYouTubeConnectionID == account.connection_id ? "Opening Google…" : "Reconnect YouTube",
                          systemImage: "arrow.clockwise")
                        .font(.footnote.weight(.semibold))
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(accent)
                .disabled(locked)
                .accessibilityIdentifier("creator-account-reconnect.\(account.connection_id.uuidString.lowercased())")
                .accessibilityHint("Opens Google to restore read-only access to this YouTube channel.")
            }
            if canDisconnectAccount(account) {
                Button {
                    guard let session = EmailAuthService.activeRecoveryIdentity,
                          session.sessionID != nil, session.ownerID == actorUserID else { return }
                    if let disconnectionSession, disconnectionSession != session {
                        clearDisconnectionState()
                    }
                    disconnectionSession = session
                    pendingAccountDisconnection = CreatorAccountDisconnectionIntent(
                        connection: account, session: session, profileID: profileID
                    )
                    showingDisconnectConfirmation = true
                } label: {
                    HStack(spacing: 7) {
                        if disconnectingConnectionID == account.connection_id {
                            ProgressView().controlSize(.small)
                        } else {
                            Image(systemName: "link.slash").accessibilityHidden(true)
                        }
                        Text(disconnectingConnectionID == account.connection_id
                             ? "Disconnecting…"
                             : disconnectButtonTitle(account))
                            .font(.footnote.weight(.semibold))
                    }
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(account.state == .disconnected ? warningInk : errorInk)
                .disabled(connectionMutationInProgress || phase == .saving)
                .accessibilityIdentifier("creator-account-disconnect.\(account.connection_id.uuidString.lowercased())")
                .accessibilityHint(disconnectButtonHint(account))
            }
        }
        .padding(.vertical, 11)
        .overlay(alignment: .top) { Rectangle().fill(border).frame(height: 1) }
    }

    @MainActor private func disconnectTikTok(
        _ currentConnection: CreatorAccountSettingsConnection, operation: CreatorAccountConnectionMutation
    ) async {
        let outcome = await NativeTikTokConnectionService.disconnect(
            currentConnection, expectedSession: operation.intent.session
        )
        guard isCurrentConnectionMutation(operation) else { return }
        switch outcome {
        case .disconnected:
            await checkDisconnection(currentConnection, operation: operation,
                                     acknowledgment: (.disconnected, "TikTok is disconnected from Cosign.", false))
        case .revocationPending:
            await checkDisconnection(currentConnection, operation: operation, acknowledgment: (
                .disconnected,
                "TikTok is disconnected from Cosign. Provider access revocation is pending. You can retry it from this account.",
                true
            ))
        case .revoked:
            await checkDisconnection(currentConnection, operation: operation, acknowledgment: (
                .revoked, "TikTok is disconnected and provider access has been revoked.", false
            ))
        case .signInRequired:
            socialConnectionMessage = "Sign in again before changing connected accounts."
            socialConnectionMessageIsError = true
        case .unavailable, .failed:
            await checkDisconnection(currentConnection, operation: operation)
        }
    }

    private func canDisconnectAccount(_ account: CreatorAccountSettingsConnection) -> Bool {
        NativeTikTokConnectionPolicy.canDisconnect(
            platform: account.platform.rawValue,
            state: account.state.rawValue
        ) || NativeInstagramConnectionPolicy.canDisconnect(
            platform: account.platform.rawValue,
            state: account.state.rawValue
        ) || (account.platform == .youtube
            && account.state != .disconnected
            && account.state != .revoked)
    }

    private func disconnectButtonTitle(_ account: CreatorAccountSettingsConnection) -> String {
        if account.platform == .tiktok, account.state == .disconnected {
            return "Retry access revocation"
        }
        return "Disconnect \(account.platformName)"
    }

    private func disconnectButtonHint(_ account: CreatorAccountSettingsConnection) -> String {
        if account.platform == .instagram {
            return "Removes the stored Instagram token from Cosign. Instagram authorization may also be removed from your connected apps in Instagram settings."
        }
        if account.platform == .youtube {
            return "Removes your YouTube token and performance snapshots from Cosign, then asks Google to revoke access."
        }
        if account.state == .disconnected {
            return "Retries TikTok access revocation for this disconnected account."
        }
        return "Disconnects TikTok from Cosign and requests provider access revocation."
    }

    @MainActor private func reconnectYouTubeAccount(_ account: CreatorAccountSettingsConnection) async {
        guard !locked, deletionHoldOwnerID == nil, NativeYouTubeConnectionService.isConfigured,
              let current = snapshot?.connection(matching: account), current.canReconnectYouTube,
              let session = EmailAuthService.activeRecoveryIdentity,
              session.sessionID != nil, session.ownerID == actorUserID else { return }
        clearDisconnectionState()
        reconnectingYouTubeConnectionID = current.connection_id
        youtubeReconnectSession = session
        defer {
            if youtubeReconnectSession == session, reconnectingYouTubeConnectionID == current.connection_id {
                clearYouTubeReconnect()
            }
        }

        let result = await NativeYouTubeConnectionService.reconnect(
            connectionID: current.connection_id, expectedSession: session
        )
        guard !Task.isCancelled, youtubeReconnectSession == session,
              reconnectingYouTubeConnectionID == current.connection_id,
              EmailAuthService.activeRecoveryIdentity == session else { return }
        if result.confirmedConnectionID == current.connection_id {
            await reloadLatestSettings()
            guard !Task.isCancelled, youtubeReconnectSession == session,
                  EmailAuthService.activeRecoveryIdentity == session else { return }
            socialConnectionMessage = "YouTube channel reconnected."
            socialConnectionMessageIsError = false
            return
        }

        socialConnectionMessage = switch result {
        case .cancelled: nil
        case .providerSetupRequired: "YouTube reconnect is unavailable in this environment."
        case .selectedChannelUnavailable, .channelRequired:
            "Choose the Google account that manages this YouTube channel."
        case .completionUnconfirmed, .selectionUnconfirmed, .selectionMismatch, .chooseChannel, .connected:
            "Cosign couldn’t confirm this reconnect. Tap Reconnect YouTube to check the previous attempt."
        case .signInRequired: "Sign in again to reconnect this YouTube channel."
        case .unavailable, .failed: "YouTube couldn’t reconnect this channel. Refresh account status and try again."
        }
        socialConnectionMessageIsError = socialConnectionMessage != nil
    }

    @MainActor private func clearYouTubeReconnect() {
        reconnectingYouTubeConnectionID = nil
        youtubeReconnectSession = nil
    }

    @MainActor private func disconnectAccount(
        _ intent: CreatorAccountDisconnectionIntent
    ) async {
        guard isCurrentDisconnectionIntent(intent) else { return }
        let connection = intent.connection
        guard let currentConnection = snapshot?.connections.first(where: {
                  $0.connection_id == connection.connection_id && $0.platform == connection.platform
              }),
              canDisconnectAccount(currentConnection) else {
            socialConnectionMessage = "This \(connection.platformName) connection is no longer available. Refresh account status and try again."
            socialConnectionMessageIsError = true
            return
        }
        guard let operation = beginConnectionMutation(intent) else { return }

        defer { finishConnectionMutation(operation) }
        switch currentConnection.platform {
        case .tiktok: await disconnectTikTok(currentConnection, operation: operation)
        case .instagram: await disconnectInstagram(currentConnection, operation: operation)
        case .youtube: await disconnectYouTube(currentConnection, operation: operation)
        default: break
        }
    }

    @MainActor private func disconnectInstagram(
        _ currentConnection: CreatorAccountSettingsConnection, operation: CreatorAccountConnectionMutation
    ) async {
        let outcome = await NativeInstagramConnectionService.disconnect(
            currentConnection, expectedSession: operation.intent.session
        )
        guard isCurrentConnectionMutation(operation) else { return }
        switch outcome {
        case .disconnected, .revoked:
            await checkDisconnection(currentConnection, operation: operation, acknowledgment: (
                outcome == .revoked ? .revoked : .disconnected,
                "Instagram is disconnected from Cosign. You can manage any remaining authorization in Instagram’s connected apps.",
                false
            ))
        case .signInRequired:
            socialConnectionMessage = "Sign in again before changing connected accounts."
            socialConnectionMessageIsError = true
        case .unavailable, .failed:
            await checkDisconnection(currentConnection, operation: operation)
        }
    }

    @MainActor private func disconnectYouTube(
        _ currentConnection: CreatorAccountSettingsConnection, operation: CreatorAccountConnectionMutation
    ) async {
        let outcome = await NativeYouTubeConnectionService.disconnect(
            currentConnection, expectedSession: operation.intent.session
        )
        guard isCurrentConnectionMutation(operation) else { return }
        switch outcome {
        case .revoked:
            await checkDisconnection(currentConnection, operation: operation, acknowledgment: (
                .disconnected, "YouTube is disconnected from Cosign and Google access was revoked.", false
            ))
        case .manualRevocation:
            await checkDisconnection(currentConnection, operation: operation, acknowledgment: (
                .disconnected, "YouTube is disconnected from Cosign. Revoke any remaining provider access in your Google Account settings.",
                false
            ))
        case .signInRequired:
            socialConnectionMessage = "Sign in again before changing connected accounts."
            socialConnectionMessageIsError = true
        case .unavailable, .failed:
            await checkDisconnection(currentConnection, operation: operation)
        }
    }

    @MainActor private func checkDisconnection(
        _ connection: CreatorAccountSettingsConnection,
        operation: CreatorAccountConnectionMutation,
        acknowledgment: CreatorAccountDisconnectionAcknowledgment? = nil
    ) async {
        guard isCurrentConnectionMutation(operation) else { return }
        disconnectionCheck = CreatorAccountDisconnectionCheck(
            connection: connection, session: operation.intent.session, profileID: operation.intent.profileID,
            nextReadGeneration: requestGeneration + 1, acknowledgment: acknowledgment
        )
        await reloadLatestSettings()
    }

    @MainActor private func beginConnectionMutation(
        _ intent: CreatorAccountDisconnectionIntent
    ) -> CreatorAccountConnectionMutation? {
        guard !connectionMutationInProgress,
              phase != .loading, phase != .failed, phase != .saving,
              profileID != nil || deletionHoldOwnerID == intent.session.ownerID else { return nil }
        connectionMutationGeneration += 1
        disconnectingConnectionID = intent.connection.connection_id
        disconnectionCheck = nil
        socialConnectionMessage = nil
        socialConnectionMessageIsError = false
        return CreatorAccountConnectionMutation(intent: intent, generation: connectionMutationGeneration)
    }

    @MainActor private func isCurrentDisconnectionIntent(_ intent: CreatorAccountDisconnectionIntent) -> Bool {
        !Task.isCancelled && disconnectionSession == intent.session
            && actorUserID == intent.session.ownerID && profileID == intent.profileID
            && EmailAuthService.activeRecoveryIdentity == intent.session
    }

    @MainActor private func isCurrentConnectionMutation(
        _ operation: CreatorAccountConnectionMutation
    ) -> Bool {
        operation.generation == connectionMutationGeneration && isCurrentDisconnectionIntent(operation.intent)
    }

    @MainActor private func finishConnectionMutation(
        _ operation: CreatorAccountConnectionMutation
    ) {
        guard operation.generation == connectionMutationGeneration else { return }
        disconnectingConnectionID = nil
    }

    private func stackedAccountRow(
        _ account: CreatorAccountSettingsConnection,
        selected: Bool
    ) -> some View {
        VStack(alignment: .leading, spacing: 11) {
            accountDetails(account)
            if account.canBeFeatured {
                featureButton(account, selected: selected)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private func accountDetails(_ account: CreatorAccountSettingsConnection) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(account.platformName).font(.subheadline.weight(.bold)).foregroundStyle(ink)
                .fixedSize(horizontal: false, vertical: true)
            Text(displayHandle(account))
                .font(.footnote).foregroundStyle(muted).textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
            Label("\(account.stateDescription) · \(account.ownershipDescription)",
                  systemImage: account.statusSymbol)
                .font(.caption).foregroundStyle(statusColor(account))
                .fixedSize(horizontal: false, vertical: true)
            if let availability = account.publicAvailabilityDescription {
                Label(availability, systemImage: "eye.slash")
                    .font(.caption).foregroundStyle(muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let lastSynced = account.last_synced_at {
                Text(syncLabel(lastSynced)).font(.caption2).foregroundStyle(muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(account.platformName), \(displayHandle(account))")
        .accessibilityValue(accountAccessibilityValue(account))
    }

    private func displayHandle(_ account: CreatorAccountSettingsConnection) -> String {
        guard let handle = account.display_handle?
            .trimmingCharacters(in: .whitespacesAndNewlines), !handle.isEmpty else {
            if let displayName = account.provider_display_name?
                .trimmingCharacters(in: .whitespacesAndNewlines), !displayName.isEmpty {
                return "Display name · \(displayName)"
            }
            return "Account handle unavailable"
        }
        return handle
    }

    private func accountAccessibilityValue(_ account: CreatorAccountSettingsConnection) -> String {
        let status = "\(account.stateDescription). \(account.ownershipDescription)."
        if let availability = account.publicAvailabilityDescription {
            return "\(status) \(availability)"
        }
        return "\(status) Eligible for your public profile."
    }

    private func featureButton(_ account: CreatorAccountSettingsConnection,
                               selected: Bool) -> some View {
        let saved = savedFeaturedIDs.contains(account.connection_id)
        let selection = Binding<Bool>(
            get: { featuredIDs.contains(account.connection_id) },
            set: { isSelected in
                if isSelected { featuredIDs.insert(account.connection_id) }
                else { featuredIDs.remove(account.connection_id) }
                message = nil
            }
        )
        let value: String
        if !account.canBeFeatured {
            value = "Unavailable"
        } else if phase == .saving || phase == .uncertain {
            value = selected ? "Selection pending confirmation"
                : saved ? "Removal pending confirmation" : "Not selected"
        } else if phase == .conflict {
            value = selected ? "Selection needs refresh"
                : saved ? "Removal needs refresh" : "Not selected"
        } else if selected != saved {
            value = selected ? "Selected; save to show on profile" : "Removal not saved"
        } else {
            value = selected ? "Shown on profile" : account.canBeFeatured ? "Not selected" : "Unavailable"
        }
        return Toggle(isOn: selection) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Show on profile")
                    .font(.footnote.weight(.semibold))
                if selected != saved {
                    Text(selected ? "Will appear after saving" : "Will be removed after saving")
                        .font(.caption2).foregroundStyle(muted)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .toggleStyle(.switch)
        .tint(CosignTheme.purple)
        .frame(minHeight: 44)
        .disabled(locked || !account.canBeFeatured)
        .accessibilityLabel("Show \(account.platformName) \(displayHandle(account)) on your public profile")
        .accessibilityValue(value)
        .accessibilityHint("Changes take effect after you save account settings.")
    }

    private func selectionStatusText(selectedCount: Int) -> String {
        switch phase {
        case .loading:
            return "Loading profile visibility…"
        case .ready:
            if dirty { return "Changes take effect after saving." }
            if selectedCount > 0 { return "Selected accounts appear on your public profile." }
            return "No accounts are currently shown on your public profile."
        case .saving:
            return "Saving profile visibility…"
        case .uncertain:
            return "Profile visibility isn’t confirmed. Retry the save to check it."
        case .conflict:
            return "Reload the latest settings before saving."
        case .failed:
            return "Profile visibility couldn’t load."
        }
    }

    private func statusColor(_ account: CreatorAccountSettingsConnection) -> Color {
        switch account.state {
        case .connected, .healthy:
            return account.isOwnershipVerified ? successInk : warningInk
        case .disconnected, .revoked:
            return errorInk
        case .authorizationPending, .syncPending, .permissionLimited, .providerUnavailable:
            return warningInk
        }
    }

    private var failurePanel: some View {
        let loadFailed = message == nil
        return VStack(alignment: .leading, spacing: 12) {
            Label(loadFailed ? "Account settings could not load" : "Account settings unavailable",
                  systemImage: "exclamationmark.circle.fill")
                .font(.headline).foregroundStyle(ink)
            Text(message ?? "Your selections are unchanged. Check your connection and retry.")
                .font(.subheadline).foregroundStyle(muted).fixedSize(horizontal: false, vertical: true)
            Button("Try again") { Task { await retryLoad() } }
                .buttonStyle(.borderedProminent).tint(CosignTheme.purple).frame(minHeight: 44)
                .accessibilityHint("Reloads your account settings.")
        }
        .padding(18).frame(maxWidth: .infinity, alignment: .leading)
        .background(contentCardSurface(cornerRadius: 18))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("creator-profile-accounts.load-error")
    }

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(.headline).foregroundStyle(ink).accessibilityAddTraits(.isHeader)
            content()
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading)
        .background(contentCardSurface(cornerRadius: 22))
        .shadow(color: accent.opacity(dark ? 0.06 : 0.035), radius: 14, x: 0, y: 6)
    }

    private func syncLabel(_ value: String) -> String {
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        guard let date = fractional.date(from: value) ?? ISO8601DateFormatter().date(from: value) else {
            return "Last synced earlier"
        }
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .short
        return "Last synced \(formatter.localizedString(for: date, relativeTo: .now))"
    }

    @MainActor private func reloadLatestSettings() async {
        let selection = actorSession != nil && EmailAuthService.activeRecoveryIdentity == actorSession ? featuredIDs : nil
        await load(preservingSelection: selection)
    }

    @MainActor private func retryLoad() async {
        if snapshot != nil { await reloadLatestSettings() }
        else { await load() }
    }

    @MainActor private func watchAuthChanges() async {
        guard let client = try? CosignBackend.client else { return }
        for await (event, _) in client.auth.authStateChanges {
            guard !Task.isCancelled, event != .initialSession else { continue }
            let nextSession = EmailAuthService.activeRecoveryIdentity
            switch CreatorAccountSettingsSessionTransition.action(
                displayed: actorSession,
                next: nextSession
            ) {
            case .unchanged:
                if let disconnectionSession, EmailAuthService.activeRecoveryIdentity != disconnectionSession {
                    clearDisconnectionState()
                }
                if let youtubeReconnectSession, EmailAuthService.activeRecoveryIdentity != youtubeReconnectSession {
                    clearYouTubeReconnect()
                    socialConnectionMessage = nil
                    socialConnectionMessageIsError = false
                }
            case .clearAndReload:
                clearAccountScopedSettings()
                await load()
            case .clearAndRequireSignIn:
                requestGeneration += 1
                clearAccountScopedSettings()
                phase = .failed
                message = "Sign in again to view connected account settings."
            }
        }
    }

    @MainActor private func load(preservingSelection: Set<UUID>? = nil) async {
        requestGeneration += 1
        let request = requestGeneration
        phase = .loading
        message = nil
        var requestedSession: EmailRecoverySessionPolicy.Identity?
        let timeoutTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 10_000_000_000)
            guard !Task.isCancelled, request == requestGeneration, phase == .loading else { return }
            phase = .failed
            message = "Account settings took too long to load. Check your connection and try again."
        }
        defer { timeoutTask.cancel() }
        do {
            guard let session = EmailAuthService.activeRecoveryIdentity, session.sessionID != nil else {
                throw CreatorAccountSettingsServiceError.ownerChanged
            }
            let ownerID = session.ownerID
            guard request == requestGeneration, !Task.isCancelled else { return }
            if let deletionHoldOwnerID, ownerID != deletionHoldOwnerID {
                clearAccountScopedSettings()
                throw CreatorAccountSettingsServiceError.ownerChanged
            }
            if actorSession != session {
                clearAccountScopedSettings()
                actorSession = session
            }
            requestedSession = session
            guard isCurrentSettingsRequest(request, session: session) else {
                discardStaleSettingsRequest(request)
                return
            }
            let id: UUID?
            let loaded: CreatorAccountSettingsSnapshot
            if deletionHoldOwnerID != nil {
                id = nil
                loaded = try await CreatorAccountSettingsService.loadDeletionConnections(expectedSession: session)
            } else {
                let resolvedID: UUID
                if let initialProfileID {
                    resolvedID = initialProfileID
                } else {
                    guard case .ready(let creatorProfileID) = try await OnboardingResumeService.creator() else {
                        throw CreatorAccountSettingsServiceError.unavailable
                    }
                    resolvedID = creatorProfileID
                }
                guard isCurrentSettingsRequest(request, session: session) else {
                    discardStaleSettingsRequest(request)
                    return
                }
                id = resolvedID
                loaded = try await CreatorAccountSettingsService.load(
                    profileID: resolvedID, expectedSession: session
                )
            }
            guard isCurrentSettingsRequest(request, session: session) else {
                discardStaleSettingsRequest(request)
                return
            }
            guard !Task.isCancelled else { return }
            let recoveredAttempt: PendingFeaturedAccountsSave?
            do {
                recoveredAttempt = try id.flatMap { try FeaturedAccountsAttemptStore.load(userID: ownerID, profileID: $0) }
            } catch {
                throw FeaturedAccountsAttemptStoreError.invalidSavedAttempt
            }
            profileID = id
            snapshot = loaded
            let ids = CreatorAccountSettingsConnection.publiclyFeaturedIDs(in: loaded.connections)
            savedFeaturedIDs = ids
            featuredIDs = CreatorAccountSettingsConnection.selectableFeaturedIDs(
                in: loaded.connections, preserving: preservingSelection
            )
            if let recoveredAttempt {
                pendingSave = recoveredAttempt
                featuredIDs = Set(recoveredAttempt.connectionIDs)
                phase = .uncertain
                message = "A previous save is not confirmed. Retry to finish it."
            } else {
                pendingSave = nil
                phase = .ready
            }
        } catch {
            guard request == requestGeneration else { return }
            if let requestedSession,
               !isCurrentSettingsRequest(request, session: requestedSession) {
                discardStaleSettingsRequest(request)
                return
            }
            if requestedSession == nil, actorSession != nil {
                clearAccountScopedSettings()
            }
            phase = .failed
            message = "Couldn’t load or confirm account settings. Check your connection and retry."
        }
    }

    @MainActor private func save() async {
        guard deletionHoldOwnerID == nil, !connectionMutationInProgress, let session = actorSession else { return }
        guard isCurrentSettingsRequest(requestGeneration, session: session) else {
            discardStaleSettingsRequest(requestGeneration)
            return
        }
        if phase == .uncertain, let pendingSave {
            await performSave(pendingSave, session: session)
            return
        }
        guard phase == .ready, let revision = snapshot?.profile_revision, let profileID else { return }
        let attempt = PendingFeaturedAccountsSave(
            revision: revision,
            requestID: UUID(),
            connectionIDs: featuredIDs.sorted { $0.uuidString < $1.uuidString }
        )
        do {
            try FeaturedAccountsAttemptStore.save(
                attempt, userID: session.ownerID, profileID: profileID
            )
        } catch {
            message = "Couldn’t prepare this save safely. Retry when device storage is available."
            return
        }
        pendingSave = attempt
        await performSave(attempt, session: session)
    }

    @MainActor private func performSave(
        _ attempt: PendingFeaturedAccountsSave, session: EmailRecoverySessionPolicy.Identity
    ) async {
        guard actorSession == session, pendingSave == attempt else { return }
        let request = requestGeneration
        guard isCurrentSettingsRequest(request, session: session) else {
            discardStaleSettingsRequest(request)
            return
        }
        guard let profileID else {
            phase = .failed
            message = "These account settings are unavailable to this account."
            return
        }
        phase = .saving
        message = nil
        do {
            let revision = try await CreatorAccountSettingsService.save(
                profileID: profileID, expectedSession: session, attempt: attempt
            )
            guard isCurrentSettingsRequest(request, session: session) else {
                discardStaleSettingsRequest(request)
                return
            }
            do {
                try FeaturedAccountsAttemptStore.clear(
                    attempt, userID: session.ownerID, profileID: profileID
                )
            } catch {
                pendingSave = attempt
                phase = .uncertain
                message = "Your account settings were saved. Retry once to finish confirming them."
                return
            }
            if let savedRevision = snapshot?.profile_revision, revision < savedRevision {
                let attemptedSelection = Set(attempt.connectionIDs)
                await load()
                guard isCurrentSettingsRequest(request + 1, session: session) else { return }
                guard phase == .ready else {
                    message = "A newer account update exists. Reload to see the latest settings."
                    return
                }
                featuredIDs = attemptedSelection
                message = "A newer profile update exists. Review your selection and save again."
                return
            }
            if var snapshot {
                snapshot.profile_revision = revision
                snapshot.connections = snapshot.connections.map { connection in
                    var updated = connection
                    updated.is_featured = attempt.connectionIDs.contains(connection.connection_id)
                    return updated
                }
                self.snapshot = snapshot
            }
            let saved = Set(attempt.connectionIDs)
            featuredIDs = saved
            savedFeaturedIDs = saved
            pendingSave = nil
            phase = .ready
            message = "Featured accounts saved."
        } catch let error as PostgrestError {
            guard isCurrentSettingsRequest(request, session: session) else {
                discardStaleSettingsRequest(request)
                return
            }
            guard ["40001", "42501", "22023"].contains(error.code) else {
                pendingSave = attempt
                phase = .uncertain
                message = "Save status is unclear. Retry to confirm."
                return
            }
            do {
                try FeaturedAccountsAttemptStore.clear(
                    attempt, userID: session.ownerID, profileID: profileID
                )
            } catch {
                pendingSave = attempt
                phase = .uncertain
                message = "The save could not be cleared safely. Retry to confirm before continuing."
                return
            }
            pendingSave = nil
            if error.code == "40001" {
                phase = .conflict
                message = "Your profile changed in another session. Reload the latest account settings."
            } else if error.code == "42501" {
                phase = .failed
                message = "These account settings are unavailable to this account."
            } else {
                phase = .ready
                message = "Only current, verified accounts can be featured."
            }
        } catch {
            guard isCurrentSettingsRequest(request, session: session) else {
                discardStaleSettingsRequest(request)
                return
            }
            pendingSave = attempt
            phase = .uncertain
            message = "Save status is unclear. Retry to confirm."
        }
    }

    @MainActor private func isCurrentSettingsRequest(
        _ request: Int, session: EmailRecoverySessionPolicy.Identity
    ) -> Bool {
        !Task.isCancelled && CreatorAccountSettingsRequestContext.accepts(
            requestGeneration: request,
            currentGeneration: requestGeneration,
            requestSession: session,
            currentSession: EmailAuthService.activeRecoveryIdentity,
            displayedSession: actorSession
        )
    }

    @MainActor private func discardStaleSettingsRequest(_ request: Int) {
        guard request == requestGeneration else { return }
        requestGeneration += 1
        clearAccountScopedSettings()
        phase = .failed
        message = "Your sign-in changed. Reload connected accounts to continue."
    }

    @MainActor private func clearAccountScopedSettings() {
        message = nil
        clearDisconnectionState()
        clearYouTubeReconnect()
        profileID = nil
        actorSession = nil
        snapshot = nil
        featuredIDs = []
        savedFeaturedIDs = []
        pendingSave = nil
    }

    @MainActor private func clearDisconnectionState() {
        connectionMutationGeneration += 1
        socialConnectionMessage = nil
        socialConnectionMessageIsError = false
        disconnectionCheck = nil
        pendingAccountDisconnection = nil
        disconnectionSession = nil
        showingDisconnectConfirmation = false
        disconnectingConnectionID = nil
    }


    private func colorScheme(for appearance: CosignAppearance) -> ColorScheme? {
        switch appearance { case .light: .light; case .dark: .dark; case .system: nil }
    }
}
