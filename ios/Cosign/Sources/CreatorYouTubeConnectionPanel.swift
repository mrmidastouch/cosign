import SwiftUI

enum CreatorSocialConnectionStatus: Equatable {
    case checking
    case unavailable
    case disconnected
    case connected

    static func resolve(
        hasSnapshot: Bool,
        isLoading: Bool,
        states: [CosignSocialConnectionState]
    ) -> Self {
        if states.contains(where: { [
            .connected, .syncPending, .healthy, .permissionLimited,
        ].contains($0) }) {
            return .connected
        }
        if states.contains(.authorizationPending) { return .checking }
        if states.contains(.providerUnavailable) { return .unavailable }
        guard hasSnapshot else { return isLoading ? .checking : .unavailable }
        return .disconnected
    }

    var isConnected: Bool { self == .connected }

    var isResolved: Bool { self == .connected || self == .disconnected }
}

struct CreatorYouTubeConnectionPanel: View {
    let appearance: CosignAppearance
    var connectionStatus: CreatorSocialConnectionStatus = .unavailable
    let expectedOwnerID: UUID?
    let refreshConnections: @MainActor (NativeYouTubeConnectionOutcome, _ allowProviderRefresh: Bool) async -> Void

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.scenePhase) private var scenePhase
    @State private var connecting = false
    @State private var recovering = false
    @State private var displayedSession: EmailRecoverySessionPolicy.Identity?
    @State private var outcome: NativeYouTubeConnectionOutcome?
    @State private var channelSelection: NativeYouTubePendingChannelSelection?

    private var dark: Bool {
        appearance == .dark || (appearance == .system && colorScheme == .dark)
    }
    private var ink: Color { dark ? CosignTheme.darkInk : CosignTheme.ink }
    private var muted: Color { dark ? CosignTheme.darkMuted : CosignTheme.muted }
    private var accent: Color { dark ? CosignTheme.darkAppearanceAccent : CosignTheme.appearanceAccent }
    private var configured: Bool { NativeYouTubeConnectionService.isConfigured }
    private var hasConnectedAccount: Bool {
        connectionStatus.isConnected || outcome?.confirmedConnectionID != nil
    }
    private var statusNeedsConfirmation: Bool {
        !connectionStatus.isResolved && outcome?.confirmedConnectionID == nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Image(systemName: hasConnectedAccount ? "checkmark.circle.fill" : "play.rectangle")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(accent)
                    .frame(width: 36, height: 36)
                    .background(accent.opacity(dark ? 0.2 : 0.1), in: RoundedRectangle(cornerRadius: 12))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(headingTitle)
                        .font(.subheadline.weight(.semibold)).foregroundStyle(ink)
                    if connectionStatus == .disconnected && !hasConnectedAccount {
                        Text("Verify your channel and share its recent performance.")
                            .font(.footnote).foregroundStyle(muted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 8)
            }

            Text("Cosign can read your channel name and video views, likes, comments, shares, and watch time for a recent 28-day period. It can’t upload or change videos.")
                .font(.caption).foregroundStyle(muted)
                .fixedSize(horizontal: false, vertical: true)

            if connectionStatus == .disconnected && !hasConnectedAccount {
                Text("Use a Google account that owns or manages a YouTube channel.")
                    .font(.caption).foregroundStyle(muted)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("creator.youtube.channel-access-requirement")
            }

            actionControl
                .disabled(expectedOwnerID == nil)

            if configured && awaitingRecovery && channelSelection == nil {
                Button("Discard saved YouTube setup") { Task { await discardRecovery() } }
                    .font(.footnote.weight(.semibold))
                    .frame(minHeight: 44)
                    .disabled(connecting || recovering)
                    .accessibilityIdentifier("creator.youtube.discard-setup")
            }

            if let statusMessage {
                Text(statusMessage)
                    .font(.caption)
                    .foregroundStyle(statusIsError ? (dark ? CosignTheme.darkErrorInk : CosignTheme.errorInk) : muted)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.updatesFrequently)
            }
        }
        .padding(14)
        .background(dark ? CosignTheme.darkSurface : CosignTheme.softSurface,
                    in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(CosignTheme.contentBorderStyle(isDark: dark), lineWidth: 1)
        }
        .sheet(item: $channelSelection) { selection in
            CreatorYouTubeChannelPickerSheet(
                selection: selection,
                appearance: appearance,
                onSelectionResolved: { result in
                    guard selectionIsCurrent(selection) else { return }
                    outcome = result
                    if result.confirmedConnectionID != nil || result == .selectionMismatch {
                        await refreshConnections(result, true)
                    }
                    channelSelection = nil
                },
                onClose: { hadUnconfirmedSelection in
                    guard selectionIsCurrent(selection) else { return }
                    outcome = hadUnconfirmedSelection ? .selectionUnconfirmed : .cancelled
                    if hadUnconfirmedSelection { await refreshConnections(.selectionUnconfirmed, false) }
                    channelSelection = nil
                }
            )
        }
        .task(id: expectedOwnerID) {
            guard let expectedOwnerID, let client = try? CosignBackend.client else { return }
            for await _ in client.auth.authStateChanges {
                guard !Task.isCancelled else { return }
                let identity = EmailAuthService.activeRecoveryIdentity
                let current = identity?.ownerID == expectedOwnerID ? identity : nil
                guard current != displayedSession else { continue }
                displayedSession = current
                channelSelection = nil
                outcome = nil
                await restoreAuthorization()
            }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { Task { await restoreAuthorization() } }
        }
        .onChange(of: connectionStatus) { wasConnected, connectionStatus in
            guard CreatorAccountPanelOutcomePolicy.shouldClearConnectedOutcome(
                previouslyConnected: wasConnected == .connected,
                currentlyConnected: connectionStatus == .connected,
                hasSuccessfulConnectedOutcome: outcome?.confirmedConnectionID != nil
            ) else { return }
            outcome = nil
        }
    }

    private var awaitingRecovery: Bool {
        outcome == .completionUnconfirmed || outcome == .selectionUnconfirmed
    }

    private var headingTitle: String {
        if hasConnectedAccount { return "YouTube connected" }
        switch connectionStatus {
        case .checking: return "Checking YouTube status…"
        case .unavailable: return "YouTube status unavailable"
        case .disconnected: return "Connect YouTube"
        case .connected: return "YouTube connected"
        }
    }

    @ViewBuilder
    private var actionControl: some View {
        if configured && (awaitingRecovery || recovering) {
            Button { Task { await restoreAuthorization() } } label: {
                Label(recovering ? "Checking saved YouTube setup…" : "Check previous YouTube setup",
                      systemImage: "arrow.clockwise")
                    .font(.footnote.weight(.semibold))
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .padding(.horizontal, 14)
            }
            .buttonStyle(.plain)
            .foregroundStyle(accent)
            .disabled(connecting || recovering)
            .accessibilityIdentifier("creator.youtube.recover-setup")
        } else if statusNeedsConfirmation {
            actionLabel
                .foregroundStyle(muted)
                .background(dark ? CosignTheme.darkSoftSurface : CosignTheme.softSurface,
                            in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(dark ? CosignTheme.darkSoftBorder : CosignTheme.softBorder, lineWidth: 1)
                }
                .accessibilityElement(children: .combine)
                .accessibilityHint(connectionStatus == .checking
                    ? "Wait for Cosign to check your saved YouTube connection."
                    : "Refresh account settings before connecting another YouTube channel.")
        } else if configured {
            Button {
                Task { await connect() }
            } label: {
                actionLabel
            }
            .buttonStyle(.plain)
            .foregroundStyle(.white)
            .background(accent, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .disabled(connecting)
            .accessibilityHint(outcome == .providerSetupRequired
                ? "Retries YouTube setup. This environment must have YouTube provider access enabled first."
                : hasConnectedAccount
                    ? "Opens Google to connect another YouTube channel. Your current connection remains available."
                    : "Opens Google to authorize read-only access to your YouTube channel and Analytics.")
        } else {
            actionLabel
                .foregroundStyle(ink)
                .background(dark ? CosignTheme.darkSoftSurface : CosignTheme.softSurface,
                            in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(dark ? CosignTheme.darkSoftBorder : CosignTheme.softBorder, lineWidth: 1)
                }
                .accessibilityElement(children: .combine)
                .accessibilityHint("YouTube connection is not enabled in this build. It will use a Google authorization separate from your Cosign sign-in.")
        }
    }

    private var actionLabel: some View {
        HStack(spacing: 9) {
            if connecting {
                ProgressView().controlSize(.small).tint(.white)
            } else if connectionStatus == .checking {
                ProgressView().controlSize(.small).tint(muted)
            } else if connectionStatus == .unavailable && outcome?.confirmedConnectionID == nil {
                Image(systemName: "exclamationmark.circle").accessibilityHidden(true)
            } else if !configured {
                Image(systemName: hasConnectedAccount ? "checkmark.circle.fill" : "lock.fill")
                    .accessibilityHidden(true)
            } else {
                Image(systemName: "link.badge.plus").accessibilityHidden(true)
            }
            Text(connecting ? "Opening Google…"
                 : statusNeedsConfirmation
                    ? (connectionStatus == .checking
                        ? "Checking account status…"
                        : "Refresh account status to connect")
                 : !configured ? (hasConnectedAccount ? "Adding channels is off" : "YouTube sign-in is off")
                 : outcome == .providerSetupRequired ? "Retry YouTube connection"
                 : hasConnectedAccount ? "Add another channel"
                 : "Connect YouTube")
                .font(.footnote.weight(.semibold))
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            if configured && !connecting && !statusNeedsConfirmation {
                Image(systemName: "arrow.up.right").font(.caption.weight(.bold)).accessibilityHidden(true)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 44)
        .padding(.horizontal, 14)
        .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private var statusMessage: String? {
        guard let outcome else {
            guard !hasConnectedAccount else { return nil }
            switch connectionStatus {
            case .checking:
                return "Checking Cosign for an existing YouTube channel."
            case .unavailable:
                return "YouTube status couldn’t be confirmed. Refresh account settings before connecting."
            case .connected:
                return nil
            case .disconnected:
                break
            }
            return configured
                ? "Google will show the exact read-only permissions before you approve them."
                : "YouTube connection is not enabled yet. It will use a separate Google authorization from your Cosign sign-in."
        }
        return switch outcome {
        case .connected: nil
        case .selectionMismatch: "Google confirmed a different channel. Review your connected accounts."
        case .selectionUnconfirmed: "The saved channel is awaiting confirmation."
        case .cancelled: "Google sign-in was cancelled. Your existing connections are unchanged."
        case .chooseChannel: "Choose which YouTube channel to connect. Cosign won’t connect a channel until you select it."
        case .channelRequired: "This Google account doesn’t have a YouTube channel yet. Create or access one, then try again."
        case .selectedChannelUnavailable: "This Google account doesn’t manage the YouTube channel selected for this campaign."
        case .completionUnconfirmed: "This YouTube setup is awaiting confirmation."
        case .signInRequired: "Sign in again before connecting YouTube."
        case .providerSetupRequired: "YouTube connection is unavailable until provider setup is complete."
        case .unavailable: "YouTube connection is currently unavailable. Your Cosign sign-in is unchanged."
        case .failed: "YouTube couldn’t be connected. Try again."
        }
    }

    private var statusIsError: Bool {
        if connectionStatus == .unavailable && outcome == nil { return true }
        guard let outcome else { return false }
        return switch outcome {
        case .channelRequired, .selectedChannelUnavailable, .completionUnconfirmed, .selectionMismatch, .selectionUnconfirmed,
             .signInRequired, .providerSetupRequired, .unavailable, .failed: true
        case .connected, .cancelled, .chooseChannel: false
        }
    }

    @MainActor
    private func connect() async {
        guard !connecting, !recovering, configured, let expectedOwnerID,
              let identity = EmailAuthService.activeRecoveryIdentity,
              identity.ownerID == expectedOwnerID else { return }
        connecting = true
        outcome = nil
        defer { connecting = false }
        let result = await NativeYouTubeConnectionService.connect(expectedOwnerID: expectedOwnerID)
        guard isCurrent(identity) else { return }
        outcome = result
        if case .chooseChannel(let selection) = result {
            channelSelection = selection
        } else if result.confirmedConnectionID != nil || result == .completionUnconfirmed {
            await refreshConnections(result, true)
        }
    }

    @MainActor
    private func restoreAuthorization() async {
        guard !recovering, !connecting, channelSelection == nil, configured, let expectedOwnerID,
              let identity = EmailAuthService.activeRecoveryIdentity,
              identity.ownerID == expectedOwnerID, identity.sessionID != nil else { return }
        recovering = true
        defer { recovering = false }
        let result = await NativeYouTubeConnectionService.resumeStandardAuthorization(expectedOwnerID: expectedOwnerID)
        guard isCurrent(identity) else { return }
        guard let result else {
            if awaitingRecovery { outcome = nil }
            return
        }
        outcome = result
        if case .chooseChannel(let selection) = result {
            channelSelection = selection
        } else if result.confirmedConnectionID != nil || result == .selectionMismatch {
            await refreshConnections(result, false)
        }
    }

    @MainActor
    private func discardRecovery() async {
        guard !recovering, !connecting, let expectedOwnerID,
              let identity = EmailAuthService.activeRecoveryIdentity, identity.ownerID == expectedOwnerID else { return }
        recovering = true
        defer { recovering = false }
        let discarded = await NativeYouTubeConnectionService.discardStandardAuthorization(expectedOwnerID: expectedOwnerID)
        guard isCurrent(identity), discarded else { return }
        outcome = nil
        await refreshConnections(.completionUnconfirmed, false)
    }

    private func isCurrent(_ identity: EmailRecoverySessionPolicy.Identity) -> Bool {
        !Task.isCancelled && identity.ownerID == expectedOwnerID && EmailAuthService.activeRecoveryIdentity == identity
    }

    private func selectionIsCurrent(_ selection: NativeYouTubePendingChannelSelection) -> Bool {
        guard let identity = EmailAuthService.activeRecoveryIdentity, identity.ownerID == selection.ownerID,
              identity.sessionID == selection.savedAuthorization?.sessionID else { return false }
        return isCurrent(identity)
    }
}

struct CreatorYouTubeChannelPickerSheet: View {
    let selection: NativeYouTubePendingChannelSelection
    let appearance: CosignAppearance
    let onSelectionResolved: @MainActor (NativeYouTubeConnectionOutcome) async -> Void
    let onClose: @MainActor (_ hadUnconfirmedSelection: Bool) async -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var selectedChannelID: String?
    @State private var working = false
    @State private var selectionUnconfirmed = false

    init(
        selection: NativeYouTubePendingChannelSelection,
        appearance: CosignAppearance,
        onSelectionResolved: @escaping @MainActor (NativeYouTubeConnectionOutcome) async -> Void,
        onClose: @escaping @MainActor (Bool) async -> Void
    ) {
        self.selection = selection
        self.appearance = appearance
        self.onSelectionResolved = onSelectionResolved
        self.onClose = onClose
        let choice = selection.savedAuthorization?.choice
        _selectedChannelID = State(initialValue: choice?.channel_id)
        _selectionUnconfirmed = State(initialValue: choice != nil)
    }

    private var dark: Bool {
        appearance == .dark || (appearance == .system && colorScheme == .dark)
    }
    private var ink: Color { dark ? CosignTheme.darkInk : CosignTheme.ink }
    private var muted: Color { dark ? CosignTheme.darkMuted : CosignTheme.muted }
    private var accent: Color { dark ? CosignTheme.darkAppearanceAccent : CosignTheme.appearanceAccent }

    var body: some View {
        NavigationStack {
            List(selection.channels) { channel in
                Button {
                    guard !working, selectedChannelID == nil || selectedChannelID == channel.id else { return }
                    selectedChannelID = channel.id
                    working = true
                    Task {
                        let result = await NativeYouTubeConnectionService.selectChannel(channel, in: selection)
                        if result == .selectionUnconfirmed
                            || (selection.savedAuthorization != nil && result == .providerSetupRequired) {
                            selectionUnconfirmed = true
                            working = false
                            return
                        }
                        await onSelectionResolved(result)
                        dismiss()
                    }
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "play.rectangle.fill")
                            .font(.system(size: 17, weight: .semibold))
                            .foregroundStyle(accent)
                            .frame(width: 40, height: 40)
                            .background(accent.opacity(dark ? 0.2 : 0.1), in: RoundedRectangle(cornerRadius: 12))
                        VStack(alignment: .leading, spacing: 3) {
                            Text(channel.display_name)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(ink)
                                .fixedSize(horizontal: false, vertical: true)
                            Text("Channel ID · \(channel.channel_id)")
                                .font(.caption2.monospaced())
                                .foregroundStyle(muted)
                                .fixedSize(horizontal: false, vertical: true)
                                .textSelection(.enabled)
                        }
                        Spacer(minLength: 8)
                        if working && selectedChannelID == channel.id {
                            ProgressView().controlSize(.small)
                        } else {
                            Image(systemName: "chevron.right")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(muted)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(working || selectedChannelID.map { $0 != channel.id } == true)
                .listRowBackground(Color.clear)
                .accessibilityLabel(
                    "\(channel.display_name), YouTube channel ID \(channel.channel_id)"
                )
                .accessibilityHint("Connects this channel to your Cosign account.")
                .accessibilityIdentifier("youtube-channel-\(channel.channel_id)")
            }
            .scrollContentBackground(.hidden)
            .background(dark ? CosignTheme.darkCanvas : CosignTheme.canvas)
            .navigationTitle("Choose a channel")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button(selectionUnconfirmed ? "Close" : "Cancel") {
                        guard !working else { return }
                        working = true
                        Task {
                            let canCancel = !selectionUnconfirmed || selection.savedAuthorization == nil
                            let cancelled = canCancel ? await NativeYouTubeConnectionService.cancelChannelSelection(selection) : false
                            await onClose(selectionUnconfirmed || !cancelled)
                            dismiss()
                        }
                    }
                    .disabled(working)
                }
            }
            .safeAreaInset(edge: .bottom) {
                Text(selectionUnconfirmed
                     ? "Cosign couldn’t confirm the connection. Tap the same channel to retry."
                     : "Only channels managed by the Google account you just authorized are listed.")
                    .font(.footnote)
                    .foregroundStyle(muted)
                    .accessibilityAddTraits(.updatesFrequently)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 20)
                    .padding(.vertical, 12)
                    .background(dark ? CosignTheme.darkCanvas : CosignTheme.canvas)
            }
            .preferredColorScheme(dark ? .dark : .light)
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .interactiveDismissDisabled(true)
    }
}
