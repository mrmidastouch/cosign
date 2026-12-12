import PhotosUI
import SwiftUI
import UIKit

enum CreatorAccountsStepPresentation {
    static let onboardingAccountLimitPerPlatform = 2

    static let verifiedAccountRequirement =
        "Profile publishing requires one connected, verified social account."

    static func connectionStatus(_ state: CosignSocialConnectionState) -> String {
        switch state {
        case .connected: "Connected"
        case .healthy: "Connected and synced"
        case .syncPending: "Sync pending"
        case .permissionLimited: "Limited provider permissions"
        case .disconnected: "Disconnected"
        case .revoked: "Provider access revoked"
        case .providerUnavailable: "Provider unavailable"
        case .authorizationPending: "Authorization pending"
        }
    }

    static func isOwnershipVerified(_ connection: CreatorSocialConnection) -> Bool {
        NativeTikTokConnectionPolicy.isVerifiedTimestamp(connection.ownership_verified_at)
    }

    static func ownershipStatus(_ connection: CreatorSocialConnection) -> String {
        isOwnershipVerified(connection) ? "Verified" : "Not verified"
    }

    static func displayAccountName(_ connection: CreatorSocialConnection) -> String {
        NativeTikTokConnectionPolicy.displayIdentity(
            handle: connection.display_handle,
            providerDisplayName: connection.provider_display_name
        ) ?? "Account handle unavailable"
    }

    static func accountAccessibilityLabel(
        platform: String,
        connection: CreatorSocialConnection
    ) -> String {
        "\(platform), \(displayAccountName(connection)), connection \(connectionStatus(connection.state)), ownership \(ownershipStatus(connection))"
    }

    static func connectionsOwnedBy(
        _ ownerID: UUID,
        from connections: [CreatorSocialConnection]
    ) -> [CreatorSocialConnection] {
        connections.filter { $0.creator_user_id == ownerID }
    }

    static func hasEligibleConnection(_ connections: [CreatorSocialConnection]) -> Bool {
        eligibleConnectionCount(connections) > 0
    }

    static func eligibleConnectionCount(_ connections: [CreatorSocialConnection]) -> Int {
        connections.filter {
            isOwnershipVerified($0) && [
                .connected, .syncPending, .healthy, .permissionLimited
            ].contains($0.state)
        }.count
    }

    static func setupGuidance(_ connections: [CreatorSocialConnection]) -> String? {
        guard !hasEligibleConnection(connections) else { return nil }
        guard !connections.isEmpty else {
            return "You can connect a social account now or later in Profile → Social accounts before applying to campaigns or withdrawing."
        }
        if connections.contains(where: { $0.state == .providerUnavailable }) {
            return "This social provider is unavailable right now, so the account can’t be used on your profile or for applications."
        }
        if connections.contains(where: { [.disconnected, .revoked].contains($0.state) }) {
            if connections.contains(where: {
                [.tiktok, .instagram].contains($0.platform)
                    && [.disconnected, .revoked].contains($0.state)
            }) {
                return "Reconnect with the provider below before using this account on your profile or for applications."
            }
            return "Reconnect this account before using it. Reconnection isn’t available for this provider yet."
        }
        if connections.contains(where: { $0.state == .authorizationPending }) {
            return "This account is waiting on provider authorization. Social account linking isn’t available yet."
        }
        if connections.contains(where: { !isOwnershipVerified($0) }) {
            return "The account needs provider-verified ownership before it can appear on your profile or be selected for a campaign."
        }
        return verifiedAccountRequirement
    }

    static func onboardingAccountCount(
        for platform: CosignSocialPlatform,
        connections: [CreatorSocialConnection]
    ) -> Int {
        connections.filter { connection in
            connection.platform == platform && [
                .authorizationPending, .connected, .syncPending, .healthy,
                .permissionLimited, .providerUnavailable
            ].contains(connection.state)
        }.count
    }

    static func canAddOnboardingAccount(
        for platform: CosignSocialPlatform,
        connections: [CreatorSocialConnection]
    ) -> Bool {
        onboardingAccountCount(for: platform, connections: connections)
            < onboardingAccountLimitPerPlatform
    }

    static func shouldStartConnectionRefresh(
        isRefreshing: Bool,
        isBusy: Bool,
        afterSuccessfulConnection: Bool = false
    ) -> Bool {
        afterSuccessfulConnection || (!isRefreshing && !isBusy)
    }

    static func onboardingAccountLimitMessage(for platform: String) -> String {
        "You’ve connected \(onboardingAccountLimitPerPlatform) \(platform) accounts. You can add more from Profile after setup."
    }

    static func onboardingAccountLimitAccessibilityLabel(for platform: String) -> String {
        "\(numberWord(onboardingAccountLimitPerPlatform)) \(platform) accounts connected during setup. More can be added from Profile after setup."
    }

    private static func numberWord(_ value: Int) -> String {
        switch value {
        case 2: "Two"
        default: String(value)
        }
    }
}

struct CreatorAccountsStepView: View {
    let appearance: CosignAppearance
    let displayName: String
    let handle: String
    let connections: [CreatorSocialConnection]
    let draft: CreatorOnboardingDraft
    let onUploadPhoto: (Data, ProfileMediaUploadPlan, UUID) async throws -> String
    let onSave: (CreatorOnboardingDraft, CreatorOnboardingDraftFields) async throws -> CreatorOnboardingDraft
    let onSaved: (CreatorOnboardingDraft, [CreatorSocialConnection]) -> Void
    let onBack: () -> Void

    private static let platforms: [(String, [CosignSocialPlatform])] = [
        ("TikTok", [.tiktok]), ("TikTok Shop", [.tiktokShop]), ("Instagram", [.instagram]),
        ("YouTube", [.youtube]), ("Facebook", [.facebook])
    ]

    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @StateObject private var autosave: CreatorDraftAutosave
    @State private var selectedPhoto: PhotosPickerItem?
    @State private var avatarPath: String?
    @State private var avatarPreview: UIImage?
    @State private var pendingPhotoData: Data?
    @State private var pendingPhotoPlan: ProfileMediaUploadPlan?
    @State private var pendingPhotoImage: UIImage?
    @State private var registeredPhotoPlan: ProfileMediaUploadPlan?
    @State private var registeredPhotoPath: String?
    @State private var mediaActorID: UUID?
    @State private var mediaGeneration = 0
    @State private var activeMediaProfileID: UUID?
    @State private var activeMediaOwnerID: UUID?
    @State private var mediaBusyGeneration: Int?
    @State private var photoRecoveryFinished = false
    @State private var photoRecoveryFailed = false
    @State private var checkedPhotoProfileID: UUID?
    @State private var errorMessage: String?
    @State private var connectionRefreshError: String?
    @State private var displayedConnections: [CreatorSocialConnection]
    @State private var refreshingConnections = false
    @State private var connectionRefreshGeneration = 0
    @State private var busy = false

    init(
        appearance: CosignAppearance,
        displayName: String,
        handle: String,
        connections: [CreatorSocialConnection],
        draft: CreatorOnboardingDraft,
        onUploadPhoto: @escaping (Data, ProfileMediaUploadPlan, UUID) async throws -> String,
        onSave: @escaping (CreatorOnboardingDraft, CreatorOnboardingDraftFields) async throws -> CreatorOnboardingDraft,
        onSaved: @escaping (CreatorOnboardingDraft, [CreatorSocialConnection]) -> Void,
        onBack: @escaping () -> Void
    ) {
        self.appearance = appearance
        self.displayName = displayName
        self.handle = handle
        self.connections = connections
        self.draft = draft
        self.onUploadPhoto = onUploadPhoto
        self.onSave = onSave
        self.onSaved = onSaved
        self.onBack = onBack
        _displayedConnections = State(initialValue: CreatorAccountsStepPresentation.connectionsOwnedBy(
            draft.owner_user_id, from: connections
        ))
        _autosave = StateObject(wrappedValue: CreatorDraftAutosave(
            draft: draft,
            fields: Self.initialFields(draft),
            reload: {
                try await OnboardingDraftService.loadCreator(
                    profileID: $0.profile_id, expectedOwnerID: $0.owner_user_id
                )
            },
            rebase: { fields, latest in
                CreatorOnboardingDraftFields(
                    currentScreen: fields.currentScreen,
                    avatarPath: fields.avatarPath,
                    experience: latest.experience,
                    campaignTypes: latest.campaign_types,
                    bio: latest.bio,
                    niches: latest.niches,
                    creativeSignature: latest.creative_signature,
                    workExampleURLs: latest.work_example_urls
                )
            },
            save: onSave
        ))
        _avatarPath = State(initialValue: draft.avatar_path)
        _activeMediaProfileID = State(initialValue: draft.profile_id)
        _activeMediaOwnerID = State(initialValue: draft.owner_user_id)
    }

    private var dark: Bool { appearance == .dark }
    private var mediaContextKey: String {
        "\(draft.profile_id.uuidString):\(draft.owner_user_id.uuidString)"
    }
    private var ink: Color { dark ? CosignTheme.darkInk : CosignTheme.ink }
    private var muted: Color { dark ? CosignTheme.darkMuted : CosignTheme.muted }
    private var surface: Color { dark ? CosignTheme.darkSurface : CosignTheme.softSurface }
    private var initials: String {
        let parts = displayName.split(whereSeparator: \.isWhitespace)
        let letters = parts.prefix(2).compactMap(\.first)
        return letters.isEmpty ? "C" : String(letters).uppercased()
    }
    private var photoStatusText: String {
        if busy { return "Uploading photo…" }
        if pendingPhotoPlan != nil { return "Photo upload needs confirmation" }
        if registeredPhotoPath != nil { return "Saving photo to your profile…" }
        if !photoRecoveryFinished { return "Checking previous photo upload…" }
        return avatarPath == nil ? "JPEG, PNG or WebP (max 5 MB)" : "Photo added"
    }

    private static func initialFields(_ draft: CreatorOnboardingDraft) -> CreatorOnboardingDraftFields {
        CreatorOnboardingDraftFields(
            currentScreen: "CON-ONB-001", avatarPath: draft.avatar_path,
            experience: draft.experience, campaignTypes: draft.campaign_types,
            bio: draft.bio, niches: draft.niches,
            creativeSignature: draft.creative_signature,
            workExampleURLs: draft.work_example_urls
        )
    }

    private func currentFields(screen: String) -> CreatorOnboardingDraftFields {
        CreatorOnboardingDraftFields(
            currentScreen: screen, avatarPath: avatarPath,
            experience: draft.experience, campaignTypes: draft.campaign_types,
            bio: draft.bio, niches: draft.niches,
            creativeSignature: draft.creative_signature,
            workExampleURLs: draft.work_example_urls
        )
    }

    var body: some View {
        ZStack {
            CosignOnboardingBackground(isDark: dark)
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    CosignOnboardingStepHeader(
                        role: "Creator setup", step: 1, total: 5,
                        title: "Your profile",
                        detail: "Add a photo and check your connected accounts.",
                        isDark: dark, backDisabled: busy,
                        onBack: { Task { await goBack() } }
                    )
                    .padding(.bottom, 18)

                    VStack(alignment: .leading, spacing: 16) {
                        profileIdentityRow

                        Rectangle().fill(CosignTheme.controlBorder(isDark: dark)).frame(height: 1)

                        profilePhotoRow
                        if pendingPhotoPlan != nil {
                            Button("Retry photo upload") { Task { await retryPhotoUpload() } }
                                .font(.footnote.weight(.semibold))
                                .frame(minHeight: 44)
                                .disabled(busy)
                        } else if registeredPhotoPlan != nil && photoRecoveryFailed {
                            Button("Retry photo confirmation") {
                                confirmRegisteredPhotoIfSaved(autosave.draft)
                            }
                            .font(.footnote.weight(.semibold))
                            .frame(minHeight: 44)
                        } else if photoRecoveryFailed {
                            Button("Retry photo check") { Task { await recoverPendingPhoto() } }
                                .font(.footnote.weight(.semibold))
                                .frame(minHeight: 44)
                        }
                    }
                    .onboardingPanel(isDark: dark, padding: 16, cornerRadius: 22)
                    .padding(.bottom, 22)

                    HStack(alignment: .firstTextBaseline) {
                        Text("Social accounts")
                            .font(.headline.weight(.semibold))
                            .foregroundStyle(ink)
                        Spacer(minLength: 8)
                        Text("\(displayedConnections.count)")
                            .font(.caption.weight(.semibold).monospacedDigit())
                            .foregroundStyle(muted)
                            .accessibilityLabel("\(displayedConnections.count) social accounts")
                    }
                    .padding(.top, 2)
                    .padding(.bottom, 8)
                    VStack(spacing: 9) {
                        ForEach(Self.platforms, id: \.0) { platform in
                            let accounts = displayedConnections.filter { platform.1.contains($0.platform) }
                            if !accounts.isEmpty {
                                VStack(alignment: .leading, spacing: 7) {
                                    Text(platform.0)
                                        .font(.subheadline.weight(.semibold)).foregroundStyle(ink)
                                    ForEach(accounts, id: \.id) { account in
                                        VStack(alignment: .leading, spacing: 3) {
                                            Text(CreatorAccountsStepPresentation.displayAccountName(account))
                                                .font(.caption.weight(.medium)).foregroundStyle(ink)
                                                .textSelection(.enabled)
                                            Text("Connection: \(CreatorAccountsStepPresentation.connectionStatus(account.state))")
                                                .font(.caption).foregroundStyle(connectionColor(account.state))
                                                .fixedSize(horizontal: false, vertical: true)
                                            Text("Ownership: \(CreatorAccountsStepPresentation.ownershipStatus(account))")
                                                .font(.caption)
                                                .foregroundStyle(!CreatorAccountsStepPresentation.isOwnershipVerified(account)
                                                                 ? (dark ? CosignTheme.darkWarningInk : CosignTheme.warningInk)
                                                                 : (dark ? CosignTheme.darkSuccessInk : CosignTheme.successInk))
                                                .fixedSize(horizontal: false, vertical: true)
                                        }
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        .accessibilityElement(children: .ignore)
                                        .accessibilityLabel(CreatorAccountsStepPresentation.accountAccessibilityLabel(
                                            platform: platform.0,
                                            connection: account
                                        ))
                                    }
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.vertical, 7)
                                Rectangle().fill(CosignTheme.controlBorder(isDark: dark))
                                    .frame(height: 1)
                            }
                        }
                        if displayedConnections.isEmpty {
                            Text("No social accounts connected.")
                                .font(.subheadline.weight(.medium)).foregroundStyle(muted)
                                .frame(maxWidth: .infinity, minHeight: 40, alignment: .leading)
                        }
                        Button {
                            Task { await refreshConnections() }
                        } label: {
                            HStack(spacing: 8) {
                                if refreshingConnections {
                                    ProgressView().controlSize(.small).accessibilityHidden(true)
                                } else {
                                    Image(systemName: "arrow.clockwise").accessibilityHidden(true)
                                }
                                Text(refreshingConnections ? "Checking account status…" : "Refresh account status")
                                    .font(.footnote.weight(.semibold))
                                Spacer(minLength: 0)
                            }
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(CosignTheme.purple)
                        .disabled(refreshingConnections || busy)
                        .accessibilityHint("Reloads the current provider connection status for your account.")
                    }
                    .onboardingPanel(isDark: dark, padding: 14, cornerRadius: 18)
                    if CreatorAccountsStepPresentation.canAddOnboardingAccount(
                        for: .tiktok, connections: displayedConnections
                    ) {
                        CreatorTikTokConnectionPanel(
                            appearance: appearance,
                            connectionStatus: socialConnectionStatus(for: .tiktok),
                            expectedOwnerID: draft.owner_user_id
                        ) {
                            await refreshConnections(afterSuccessfulConnection: true)
                        }
                        .id(draft.owner_user_id)
                    } else {
                        onboardingAccountLimitMessage("TikTok")
                    }
                    if CreatorAccountsStepPresentation.canAddOnboardingAccount(
                        for: .instagram, connections: displayedConnections
                    ) {
                        CreatorInstagramConnectionPanel(
                            appearance: appearance,
                            connectionStatus: socialConnectionStatus(for: .instagram),
                            expectedOwnerID: draft.owner_user_id
                        ) { _ in
                            await refreshConnections(afterSuccessfulConnection: true)
                        }
                        .id(draft.owner_user_id)
                    } else {
                        onboardingAccountLimitMessage("Instagram")
                    }
                    if CreatorAccountsStepPresentation.canAddOnboardingAccount(
                        for: .youtube, connections: displayedConnections
                    ) {
                        CreatorYouTubeConnectionPanel(
                            appearance: appearance,
                            connectionStatus: socialConnectionStatus(for: .youtube),
                            expectedOwnerID: draft.owner_user_id
                        ) { result, _ in
                            await refreshConnections(afterSuccessfulConnection: result.confirmedConnectionID != nil)
                            if connectionRefreshError == nil {
                                connectionRefreshError = result.selectionRecoveryMessage
                            }
                        }
                        .id(draft.owner_user_id)
                    } else {
                        onboardingAccountLimitMessage("YouTube")
                    }
                    if let connectionRefreshError {
                        Text(connectionRefreshError)
                            .font(.footnote.weight(.medium))
                            .foregroundStyle(dark ? CosignTheme.darkErrorInk : CosignTheme.errorInk)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.top, 8)
                            .accessibilityAddTraits(.updatesFrequently)
                    }
                    if let setupGuidance = CreatorAccountsStepPresentation.setupGuidance(displayedConnections) {
                        Text(setupGuidance)
                            .font(.footnote).foregroundStyle(muted)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.top, 8)
                    }

                }
                .frame(maxWidth: 540, alignment: .leading).frame(maxWidth: .infinity)
                .padding(.horizontal, CosignTheme.mobileContentInset).padding(.top, 14).padding(.bottom, 24)
            }
            .scrollIndicators(.hidden)
            .scrollDismissesKeyboard(.interactively)
            .refreshable { await refreshConnections() }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { continueDock }
        .preferredColorScheme(dark ? .dark : .light)
        .task(id: mediaContextKey) {
            if activeMediaProfileID != draft.profile_id || activeMediaOwnerID != draft.owner_user_id {
                resetMediaContext()
            }
            await recoverPendingPhoto()
        }
        .onAppear {
            if draft.current_screen != "CON-ONB-001" {
                autosave.update(currentFields(screen: "CON-ONB-001"), delay: .zero)
            }
        }
        .onChange(of: currentFields(screen: "CON-ONB-001")) { _, fields in
            autosave.update(fields)
            errorMessage = nil
        }
        .onChange(of: autosave.status) { _, status in
            guard status == .saved else { return }
            confirmRegisteredPhotoIfSaved(autosave.draft)
        }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { Task { try? await autosave.flush() } }
        }
        .onDisappear {
            mediaGeneration += 1
            if mediaBusyGeneration != nil {
                mediaBusyGeneration = nil
                busy = false
            }
            connectionRefreshGeneration += 1
            refreshingConnections = false
            autosave.dispose()
        }
    }

    @ViewBuilder
    private var profileIdentityRow: some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 12) {
                    profileAvatar
                    profileIdentityText
                }
            } else {
                HStack(spacing: 14) {
                    profileAvatar
                    profileIdentityText
                    Spacer(minLength: 0)
                }
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Creator profile: \(displayName), @\(handle)")
    }

    private var profileAvatar: some View {
        Group {
            if let avatarPreview {
                Image(uiImage: avatarPreview)
                    .resizable()
                    .scaledToFill()
            } else {
                Text(initials)
                    .font(.title3.weight(.bold))
                    .foregroundStyle(CosignTheme.purple)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(CosignTheme.purple.opacity(dark ? 0.18 : 0.1))
            }
        }
        .frame(width: 64, height: 64)
        .clipShape(Circle())
        .overlay(Circle().strokeBorder(CosignTheme.purple.opacity(0.22), lineWidth: 1))
        .accessibilityHidden(true)
    }

    private var profileIdentityText: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(displayName)
                .font(.title3.weight(.bold))
                .foregroundStyle(ink)
                .fixedSize(horizontal: false, vertical: true)
            Text("@\(handle)")
                .font(.subheadline)
                .foregroundStyle(muted)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder
    private var profilePhotoRow: some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 8) {
                    profilePhotoDetails
                    profilePhotoPicker
                }
            } else {
                HStack(alignment: .center, spacing: 12) {
                    profilePhotoDetails
                    Spacer(minLength: 0)
                    profilePhotoPicker
                }
            }
        }
    }

    private var profilePhotoDetails: some View {
        VStack(alignment: .leading, spacing: 5) {
            fieldLabel("Profile photo", optional: true)
            Text(photoStatusText)
                .font(.footnote)
                .foregroundStyle(muted)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var profilePhotoPicker: some View {
        let photoButtonTitle = avatarPath == nil ? "Add photo" : "Change"
        return PhotosPicker(selection: $selectedPhoto, matching: .images) {
            Label(photoButtonTitle, systemImage: "photo")
                .font(.subheadline.weight(.semibold))
                .padding(.horizontal, 15)
                .frame(minHeight: 44)
                .foregroundStyle(CosignTheme.purple)
        }
        .buttonStyle(.plain)
        .disabled(busy || !photoRecoveryFinished || photoRecoveryFailed ||
                  pendingPhotoPlan != nil || registeredPhotoPlan != nil)
        .background(CosignTheme.purple.opacity(dark ? 0.17 : 0.09), in: Capsule())
        .accessibilityLabel("Choose or change profile photo")
        .onChange(of: selectedPhoto) { _, photo in
            if let photo { Task { await uploadPhoto(photo) } }
        }
    }

    private func onboardingAccountLimitMessage(_ platform: String) -> some View {
        Text(CreatorAccountsStepPresentation.onboardingAccountLimitMessage(for: platform))
            .font(.footnote.weight(.medium))
            .foregroundStyle(muted)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .background(surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .accessibilityLabel(CreatorAccountsStepPresentation.onboardingAccountLimitAccessibilityLabel(for: platform))
    }

    private func connectionColor(_ state: CosignSocialConnectionState) -> Color {
        switch state {
        case .connected, .healthy:
            dark ? CosignTheme.darkSuccessInk : CosignTheme.successInk
        case .disconnected, .revoked:
            dark ? CosignTheme.darkErrorInk : CosignTheme.errorInk
        case .authorizationPending, .syncPending, .permissionLimited, .providerUnavailable:
            dark ? CosignTheme.darkWarningInk : CosignTheme.warningInk
        }
    }

    private func socialConnectionStatus(
        for platform: CosignSocialPlatform
    ) -> CreatorSocialConnectionStatus {
        CreatorSocialConnectionStatus.resolve(
            hasSnapshot: !refreshingConnections && connectionRefreshError == nil,
            isLoading: refreshingConnections,
            states: displayedConnections
                .filter { $0.platform == platform }
                .map(\.state)
        )
    }

    @MainActor private func refreshConnections(
        afterSuccessfulConnection: Bool = false
    ) async {
        guard CreatorAccountsStepPresentation.shouldStartConnectionRefresh(
            isRefreshing: refreshingConnections,
            isBusy: busy,
            afterSuccessfulConnection: afterSuccessfulConnection
        ) else { return }
        connectionRefreshGeneration += 1
        let request = connectionRefreshGeneration
        refreshingConnections = true
        connectionRefreshError = nil
        defer {
            if request == connectionRefreshGeneration { refreshingConnections = false }
        }

        do {
            let client = try CosignBackend.client
            let session = try await client.auth.session
            let ownerID = session.user.id
            guard ownerID == draft.owner_user_id else {
                guard request == connectionRefreshGeneration else { return }
                displayedConnections = []
                connectionRefreshError = "Your signed-in account changed. Reopen the matching Creator setup to continue."
                return
            }
            let latest = try await CampaignApplicationService.listCreatorConnections(
                creatorUserID: draft.owner_user_id
            )
            guard request == connectionRefreshGeneration, !Task.isCancelled else { return }
            let currentOwnerID = client.auth.currentSession?.user.id
            guard request == connectionRefreshGeneration,
                  currentOwnerID == draft.owner_user_id else {
                displayedConnections = []
                connectionRefreshError = "Your signed-in account changed. Reopen the matching Creator setup to continue."
                return
            }
            displayedConnections = CreatorAccountsStepPresentation.connectionsOwnedBy(
                draft.owner_user_id, from: latest
            )
        } catch {
            guard request == connectionRefreshGeneration else { return }
            let activeOwnerID: UUID?
            if let client = try? CosignBackend.client {
                activeOwnerID = client.auth.currentSession?.user.id
            } else {
                activeOwnerID = nil
            }
            if activeOwnerID != draft.owner_user_id {
                displayedConnections = []
                connectionRefreshError = "Your signed-in account changed. Reopen the matching Creator setup to continue."
            } else {
                connectionRefreshError = "Couldn’t refresh social accounts. Check your connection and try again."
            }
        }
    }

    private var saveStatusText: String {
        switch autosave.status {
        case .saved: "Saved"
        case .unsaved: "Unsaved changes"
        case .saving: "Saving…"
        case .error: "Draft not saved"
        case .conflict: "Draft changed elsewhere"
        }
    }

    private var continueDock: some View {
        VStack(spacing: 9) {
            if let errorMessage {
                Text(errorMessage)
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(dark ? CosignTheme.darkErrorInk : CosignTheme.errorInk)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.updatesFrequently)
            }
            saveStatusRow
            Button { Task { await save() } } label: {
                HStack(spacing: 9) {
                    Text(busy ? "Saving…" : "Continue")
                    if busy { ProgressView().tint(.white).accessibilityHidden(true) }
                    else { Image(systemName: "arrow.right").accessibilityHidden(true) }
                }
                .font(.headline.weight(.semibold))
                .frame(maxWidth: .infinity, minHeight: 54)
                .foregroundStyle(.white)
                .background(CosignTheme.purple,
                            in: RoundedRectangle(cornerRadius: 17, style: .continuous))
            }
            .buttonStyle(.plain).disabled(busy)
        }
        .frame(maxWidth: 540)
        .padding(.horizontal, CosignTheme.mobileContentInset)
        .padding(.top, 11).padding(.bottom, 8)
        .frame(maxWidth: .infinity)
        .cosignStickyActionBarSurface(isDark: dark)
    }

    @ViewBuilder private var saveStatusRow: some View {
        if autosave.status != .saved, dynamicTypeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 5) {
                Text(saveStatusText).font(.footnote)
                    .foregroundStyle([.error, .conflict].contains(autosave.status) ? CosignTheme.errorColor(isDark: dark) : muted)
                    .accessibilityAddTraits(.updatesFrequently)
                if autosave.status == .error || autosave.status == .conflict {
                    Button(autosave.status == .conflict ? "Apply my changes" : "Retry save") {
                        Task { await retryDraftSave() }
                    }
                        .font(.footnote.weight(.semibold))
                        .frame(minHeight: 44)
                        .disabled(busy)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } else if autosave.status != .saved {
            HStack(spacing: 12) {
                Text(saveStatusText).font(.footnote)
                    .foregroundStyle([.error, .conflict].contains(autosave.status) ? CosignTheme.errorColor(isDark: dark) : muted)
                    .lineLimit(2).accessibilityAddTraits(.updatesFrequently)
                Spacer(minLength: 0)
                if autosave.status == .error || autosave.status == .conflict {
                    Button(autosave.status == .conflict ? "Apply my changes" : "Retry save") {
                        Task { await retryDraftSave() }
                    }
                        .font(.footnote.weight(.semibold))
                        .frame(minHeight: 44)
                        .disabled(busy)
                }
            }
        }
    }

    private func fieldLabel(_ title: String, optional: Bool = false) -> some View {
        HStack(spacing: 6) {
            Text(title).font(.subheadline.weight(.semibold))
            if optional { Text("Optional").font(.caption).foregroundStyle(muted) }
        }
        .foregroundStyle(ink).padding(.bottom, 9)
    }

    @MainActor private func mediaContextIsCurrent(
        generation: Int, profileID: UUID, ownerID: UUID
    ) -> Bool {
        generation == mediaGeneration &&
            profileID == activeMediaProfileID && ownerID == activeMediaOwnerID
    }

    @MainActor private func mediaResponseIsCurrent(
        generation: Int, profileID: UUID, ownerID: UUID,
        authenticatedOwnerID: UUID, requestID: UUID? = nil, currentRequestID: UUID? = nil
    ) -> Bool {
        ProfileMediaRequestPolicy.responseBelongsToCurrentContext(
            requestGeneration: generation,
            currentGeneration: mediaGeneration,
            requestProfileID: profileID,
            currentProfileID: activeMediaProfileID,
            requestActorID: ownerID,
            currentActorID: activeMediaOwnerID,
            authenticatedActorID: authenticatedOwnerID,
            requestID: requestID,
            currentRequestID: currentRequestID
        )
    }

    @MainActor private func resetMediaContext() {
        mediaGeneration += 1
        activeMediaProfileID = draft.profile_id
        activeMediaOwnerID = draft.owner_user_id
        if mediaBusyGeneration != nil {
            mediaBusyGeneration = nil
            busy = false
        }
        selectedPhoto = nil
        avatarPath = draft.avatar_path
        avatarPreview = nil
        pendingPhotoData = nil
        pendingPhotoPlan = nil
        pendingPhotoImage = nil
        registeredPhotoPlan = nil
        registeredPhotoPath = nil
        mediaActorID = nil
        photoRecoveryFinished = false
        photoRecoveryFailed = false
        checkedPhotoProfileID = nil
        errorMessage = nil
    }

    @MainActor private func uploadPhoto(_ photo: PhotosPickerItem) async {
        guard !busy, photoRecoveryFinished, !photoRecoveryFailed,
              pendingPhotoPlan == nil, registeredPhotoPlan == nil else { return }
        mediaGeneration += 1
        let generation = mediaGeneration
        let profileID = draft.profile_id
        let ownerID = draft.owner_user_id
        mediaBusyGeneration = generation
        busy = true
        errorMessage = nil
        defer {
            if mediaBusyGeneration == generation {
                mediaBusyGeneration = nil
                busy = false
            }
            if mediaContextIsCurrent(generation: generation, profileID: profileID, ownerID: ownerID) {
                selectedPhoto = nil
            }
        }
        do {
            guard let original = try await photo.loadTransferable(type: Data.self),
                  let image = UIImage(data: original) else { throw ProfileMediaError.invalidImage }
            guard mediaContextIsCurrent(generation: generation, profileID: profileID, ownerID: ownerID) else {
                return
            }
            let data: Data
            let contentType: String
            if original.starts(with: [0x89, 0x50, 0x4E, 0x47]) {
                data = original; contentType = "image/png"
            } else if original.starts(with: [0xFF, 0xD8]) {
                data = original; contentType = "image/jpeg"
            } else if original.count >= 12,
                      String(data: original[0..<4], encoding: .ascii) == "RIFF",
                      String(data: original[8..<12], encoding: .ascii) == "WEBP" {
                data = original; contentType = "image/webp"
            } else {
                guard let jpeg = image.jpegData(compressionQuality: 0.85) else {
                    throw ProfileMediaError.invalidImage
                }
                data = jpeg; contentType = "image/jpeg"
            }
            let plan = try ProfileMediaService.makePlan(
                profileID: draft.profile_id, kind: .creator,
                contentType: contentType, byteCount: data.count
            )
            let session = try await CosignBackend.client.auth.session
            let user = session.user
            guard user.id == mediaActorID,
                  mediaResponseIsCurrent(
                generation: generation, profileID: profileID, ownerID: ownerID,
                authenticatedOwnerID: user.id
            ) else {
                throw ProfileMediaError.accountChanged
            }
            mediaActorID = user.id
            try ProfileMediaService.savePendingUpload(
                data: data, plan: plan, actorID: user.id, kind: .creator
            )
            pendingPhotoData = data
            pendingPhotoPlan = plan
            pendingPhotoImage = image
            let path = try await onUploadPhoto(data, plan, ownerID)
            guard mediaResponseIsCurrent(
                generation: generation, profileID: profileID, ownerID: ownerID,
                authenticatedOwnerID: user.id,
                requestID: plan.requestID, currentRequestID: pendingPhotoPlan?.requestID
            ) else {
                return
            }
            avatarPath = path
            avatarPreview = image
            registeredPhotoPlan = plan
            registeredPhotoPath = path
            pendingPhotoData = nil
            pendingPhotoPlan = nil
            pendingPhotoImage = nil
        } catch ProfileMediaError.invalidImage {
            if mediaContextIsCurrent(generation: generation, profileID: profileID, ownerID: ownerID) {
                errorMessage = "Choose a JPEG, PNG, or WebP image under 5 MB."
            }
        } catch ProfileMediaError.accountChanged {
            if mediaContextIsCurrent(generation: generation, profileID: profileID, ownerID: ownerID) {
                photoRecoveryFailed = true
                checkedPhotoProfileID = nil
                errorMessage = "The signed-in account changed. Reopen setup before uploading this photo."
            }
        } catch {
            if mediaContextIsCurrent(generation: generation, profileID: profileID, ownerID: ownerID) {
                errorMessage = pendingPhotoPlan == nil
                    ? "Couldn’t save photo retry details on this device. No upload was sent."
                    : "Couldn’t upload the photo. Retry the same image."
            }
        }
    }

    @MainActor private func retryPhotoUpload() async {
        guard !busy, let data = pendingPhotoData,
              let plan = pendingPhotoPlan, let mediaActorID else { return }
        mediaGeneration += 1
        let generation = mediaGeneration
        let profileID = draft.profile_id
        let ownerID = draft.owner_user_id
        let requestID = plan.requestID
        mediaBusyGeneration = generation
        busy = true
        errorMessage = nil
        defer {
            if mediaBusyGeneration == generation {
                mediaBusyGeneration = nil
                busy = false
            }
        }
        do {
            let session = try await CosignBackend.client.auth.session
            let user = session.user
            guard user.id == mediaActorID,
                  mediaResponseIsCurrent(
                    generation: generation, profileID: profileID, ownerID: ownerID,
                    authenticatedOwnerID: user.id,
                    requestID: requestID, currentRequestID: pendingPhotoPlan?.requestID
                  ) else {
                throw ProfileMediaError.accountChanged
            }
            let path = try await onUploadPhoto(data, plan, ownerID)
            guard mediaResponseIsCurrent(
                generation: generation, profileID: profileID, ownerID: ownerID,
                authenticatedOwnerID: user.id,
                requestID: requestID, currentRequestID: pendingPhotoPlan?.requestID
            ) else {
                return
            }
            avatarPath = path
            avatarPreview = pendingPhotoImage
            registeredPhotoPlan = plan
            registeredPhotoPath = path
            pendingPhotoData = nil
            pendingPhotoPlan = nil
            pendingPhotoImage = nil
        } catch ProfileMediaError.accountChanged {
            if mediaContextIsCurrent(generation: generation, profileID: profileID, ownerID: ownerID) {
                photoRecoveryFailed = true
                checkedPhotoProfileID = nil
                errorMessage = "The signed-in account changed. Reopen setup before retrying this photo."
            }
        } catch {
            if mediaContextIsCurrent(generation: generation, profileID: profileID, ownerID: ownerID) {
                errorMessage = "Couldn’t upload the photo. Retry the same image."
            }
        }
    }

    @MainActor private func recoverPendingPhoto() async {
        guard checkedPhotoProfileID != draft.profile_id, !busy else { return }
        mediaGeneration += 1
        let generation = mediaGeneration
        let profileID = draft.profile_id
        let ownerID = draft.owner_user_id
        photoRecoveryFinished = false
        photoRecoveryFailed = false
        errorMessage = nil
        do {
            let session = try await CosignBackend.client.auth.session
            let user = session.user
            guard mediaResponseIsCurrent(
                generation: generation, profileID: profileID, ownerID: ownerID,
                authenticatedOwnerID: user.id
            ) else { throw ProfileMediaError.accountChanged }
            mediaActorID = user.id
            guard let recovered = try ProfileMediaService.loadPendingUpload(
                profileID: profileID, actorID: user.id, kind: .creator
            ) else {
                guard mediaResponseIsCurrent(
                    generation: generation, profileID: profileID, ownerID: ownerID,
                    authenticatedOwnerID: user.id
                ) else { return }
                checkedPhotoProfileID = profileID
                photoRecoveryFinished = true
                return
            }
            guard mediaResponseIsCurrent(
                generation: generation, profileID: profileID, ownerID: ownerID,
                authenticatedOwnerID: user.id
            ) else { return }
            let image = UIImage(data: recovered.data)
            avatarPreview = image
            if draft.avatar_path == recovered.plan.storagePath {
                registeredPhotoPlan = recovered.plan
                registeredPhotoPath = recovered.plan.storagePath
                avatarPath = recovered.plan.storagePath
                checkedPhotoProfileID = profileID
                photoRecoveryFinished = true
                confirmRegisteredPhotoIfSaved(draft)
            } else {
                pendingPhotoData = recovered.data
                pendingPhotoPlan = recovered.plan
                pendingPhotoImage = image
                checkedPhotoProfileID = profileID
                photoRecoveryFinished = true
                errorMessage = "A previous photo upload is unconfirmed. Retry the same upload to finish it."
            }
        } catch ProfileMediaError.accountChanged {
            if mediaContextIsCurrent(generation: generation, profileID: profileID, ownerID: ownerID) {
                photoRecoveryFailed = true
                errorMessage = "This photo belongs to a different signed-in account. Reopen the matching Creator setup to continue."
            }
        } catch {
            if mediaContextIsCurrent(generation: generation, profileID: profileID, ownerID: ownerID) {
                photoRecoveryFailed = true
                errorMessage = "A previous photo upload couldn’t be checked. Retry the check before choosing another."
            }
        }
    }

    @MainActor private func confirmRegisteredPhotoIfSaved(_ saved: CreatorOnboardingDraft) {
        guard let plan = registeredPhotoPlan, let path = registeredPhotoPath,
              saved.avatar_path == path, let mediaActorID else { return }
        do {
            try ProfileMediaService.clearPendingUpload(
                plan: plan, actorID: mediaActorID, kind: .creator
            )
            registeredPhotoPlan = nil
            registeredPhotoPath = nil
            photoRecoveryFailed = false
            errorMessage = nil
        } catch {
            photoRecoveryFailed = true
            errorMessage = "Photo saved. This device couldn’t finish confirmation; retry it before changing the photo."
        }
    }

    @MainActor private func save() async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        do {
            autosave.update(currentFields(screen: "CON-ONB-002"), delay: .zero)
            let saved = try await autosave.flush()
            guard saved.current_screen == "CON-ONB-002" else { throw OnboardingDraftError.unconfirmed }
            confirmRegisteredPhotoIfSaved(saved)
            // Refresh can discover a newly verified account. Carry that latest
            // provider state into the review step instead of retaining the
            // snapshot captured before the Creator began setup.
            onSaved(saved, displayedConnections)
        } catch {
            errorMessage = "Couldn’t save. Try again."
        }
    }

    @MainActor private func goBack() async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        do {
            let saved = try await autosave.flush()
            confirmRegisteredPhotoIfSaved(saved)
            onBack()
        } catch {
            errorMessage = "Couldn’t save your changes. Retry before leaving."
        }
    }

    @MainActor private func retryDraftSave() async {
        do {
            if autosave.status == .conflict { _ = try await autosave.applyChangesToLatestDraft() }
            else { _ = try await autosave.flush() }
            errorMessage = nil
        }
        catch { errorMessage = "Save failed. Try again." }
    }
}

private struct CreatorFieldStyle: ViewModifier {
    let dark: Bool

    func body(content: Content) -> some View {
        content.font(.body)
            .foregroundStyle(dark ? CosignTheme.darkInk : CosignTheme.ink)
            .padding(.horizontal, 18).frame(minHeight: 54)
            .background(dark ? CosignTheme.darkSurface : CosignTheme.surface,
                        in: RoundedRectangle(cornerRadius: 15))
            .overlay {
                RoundedRectangle(cornerRadius: 15)
                    .stroke(CosignTheme.controlBorder(isDark: dark), lineWidth: 1)
            }
    }
}

private extension View {
    func creatorField(dark: Bool) -> some View { modifier(CreatorFieldStyle(dark: dark)) }
}
