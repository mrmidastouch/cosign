import SwiftUI

struct CreatorTikTokConnectionPanel: View {
    private struct Operation {
        enum Kind { case connect, check }

        let kind: Kind
        let id = UUID()
    }

    let appearance: CosignAppearance
    var connectionStatus: CreatorSocialConnectionStatus = .unavailable
    let expectedOwnerID: UUID?
    let onConnected: @MainActor () async -> Void

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.scenePhase) private var scenePhase
    @State private var displayedSession: EmailRecoverySessionPolicy.Identity?
    @State private var operation: Operation?
    @State private var outcome: NativeTikTokConnectionOutcome?
    @State private var discardFailed = false

    private var dark: Bool {
        appearance == .dark || (appearance == .system && colorScheme == .dark)
    }
    private var ink: Color { dark ? CosignTheme.darkInk : CosignTheme.ink }
    private var muted: Color { dark ? CosignTheme.darkMuted : CosignTheme.muted }
    private var accent: Color { dark ? CosignTheme.darkAppearanceAccent : CosignTheme.appearanceAccent }
    private var configured: Bool { NativeTikTokConnectionService.isConfigured }
    private var connecting: Bool { operation?.kind == .connect }
    private var checkingSavedSetup: Bool { operation?.kind == .check }
    private var awaitingRecovery: Bool { outcome == .completionUnconfirmed }
    private var connectedInCurrentAttempt: Bool {
        switch outcome {
        case .connected?, .recoveredConnection?: true
        default: false
        }
    }
    private var hasConnectedAccount: Bool { connectionStatus.isConnected || connectedInCurrentAttempt }
    private var statusNeedsConfirmation: Bool { !connectionStatus.isResolved }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Image(systemName: hasConnectedAccount ? "checkmark.circle.fill" : "link")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(accent)
                    .frame(width: 36, height: 36)
                    .background(accent.opacity(dark ? 0.2 : 0.1), in: RoundedRectangle(cornerRadius: 12))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(headingTitle)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(ink)
                    if connectionStatus == .disconnected && !hasConnectedAccount {
                        Text("Verify ownership with TikTok’s official sign-in.")
                            .font(.footnote)
                            .foregroundStyle(muted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 8)
            }

            actionControl
                .disabled(displayedSession == nil)

            if awaitingRecovery {
                Button("Discard saved setup") { discardSavedSetup() }
                    .font(.footnote.weight(.semibold))
                    .frame(minHeight: 44)
                    .disabled(operation != nil || displayedSession == nil)
                    .accessibilityHint("Clears the pending TikTok setup on this device.")
                    .accessibilityIdentifier("creator.tiktok.discard-setup")
            }

            if let statusMessage {
                Text(statusMessage)
                    .font(.caption)
                    .foregroundStyle(discardFailed || outcome == .failed
                        ? (dark ? CosignTheme.darkErrorInk : CosignTheme.errorInk) : muted)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.updatesFrequently)
            }

            Text("This verifies your TikTok identity only. Performance metrics and video matching require a separate read-only permission.")
                .font(.caption2)
                .foregroundStyle(muted)
                .fixedSize(horizontal: false, vertical: true)

            Text("Facebook and TikTok Shop connections aren’t available yet.")
                .font(.caption2)
                .foregroundStyle(muted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(14)
        .background(
            dark ? CosignTheme.darkSurface : CosignTheme.softSurface,
            in: RoundedRectangle(cornerRadius: 18, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(CosignTheme.contentBorderStyle(isDark: dark), lineWidth: 1)
        }
        .task(id: expectedOwnerID) { await watchSession() }
        .task(id: scenePhase == .active ? displayedSession : nil) {
            guard scenePhase == .active, displayedSession != nil else { return }
            await checkSavedSetup()
        }
        .onChange(of: connectionStatus) { _, status in
            guard status == .disconnected, !awaitingRecovery else { return }
            outcome = nil
        }
    }

    private var headingTitle: String {
        if hasConnectedAccount { return "TikTok connected" }
        switch connectionStatus {
        case .checking: return "Checking TikTok status…"
        case .unavailable: return "TikTok status unavailable"
        case .disconnected: return "Connect TikTok"
        case .connected: return "TikTok connected"
        }
    }

    @ViewBuilder
    private var actionControl: some View {
        if awaitingRecovery || checkingSavedSetup {
            Button { Task { await checkSavedSetup() } } label: {
                Label(checkingSavedSetup ? "Checking saved TikTok setup…" : "Check TikTok connection",
                      systemImage: "arrow.clockwise")
                    .font(.footnote.weight(.semibold))
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .padding(.horizontal, 14)
            }
            .buttonStyle(.plain)
            .foregroundStyle(accent)
            .disabled(operation != nil)
            .accessibilityHint("Checks the saved setup in Cosign without opening TikTok.")
            .accessibilityIdentifier("creator.tiktok.check-connection")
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
                    ? "Wait for Cosign to check your saved TikTok connection."
                    : "Refresh account settings before connecting another TikTok account.")
        } else if configured {
            Button {
                Task { await connect() }
            } label: {
                actionLabel
            }
            .buttonStyle(.plain)
            .foregroundStyle(.white)
            .background(accent, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .disabled(operation != nil)
            .accessibilityHint(hasConnectedAccount
                ? "Opens TikTok to connect another account."
                : "Opens TikTok to verify ownership of your account.")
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
                .accessibilityHint("TikTok linking is unavailable until app and provider setup is complete.")
        }
    }

    private var actionLabel: some View {
        HStack(spacing: 9) {
            if connecting {
                ProgressView().controlSize(.small).tint(.white)
            } else if connectionStatus == .checking {
                ProgressView().controlSize(.small).tint(muted)
            } else if connectionStatus == .unavailable && !connectedInCurrentAttempt {
                Image(systemName: "exclamationmark.circle").accessibilityHidden(true)
            } else if !configured {
                Image(systemName: hasConnectedAccount ? "checkmark.circle.fill" : "lock.fill")
                    .accessibilityHidden(true)
            } else {
                Image(systemName: "link.badge.plus").accessibilityHidden(true)
            }
            Text(connecting ? "Opening TikTok…"
                 : statusNeedsConfirmation
                    ? (connectionStatus == .checking
                        ? "Checking account status…"
                        : "Refresh account status to connect")
                 : !configured ? (hasConnectedAccount ? "Adding accounts is off" : "TikTok sign-in is off")
                 : hasConnectedAccount ? "Add another account"
                 : "Connect TikTok")
                .font(.footnote.weight(.semibold))
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            if configured && !connecting && !statusNeedsConfirmation {
                Image(systemName: "arrow.up.right")
                    .font(.caption.weight(.bold)).accessibilityHidden(true)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 44)
        .padding(.horizontal, 14)
        .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private var statusMessage: String? {
        if discardFailed { return "Couldn’t discard the saved setup. Try again." }
        if let outcome {
            return switch outcome {
            case .connected, .recoveredConnection: nil
            case .cancelled: "TikTok sign-in was cancelled. Your accounts are unchanged."
            case .signInRequired: "Sign in again before connecting TikTok."
            case .unavailable: "TikTok linking is unavailable until app and provider setup are complete."
            case .accountMismatch: "TikTok verified a different account. Your saved connection is unchanged."
            case .completionUnconfirmed: "Your saved TikTok setup is awaiting confirmation."
            case .failed: "TikTok couldn’t be connected. Try again."
            }
        }
        if hasConnectedAccount { return nil }
        switch connectionStatus {
        case .checking:
            return "Checking Cosign for an existing TikTok account."
        case .unavailable:
            return "TikTok status couldn’t be confirmed. Refresh account settings before connecting."
        case .connected:
            return nil
        case .disconnected:
            break
        }
        if configured { return "Only the basic profile identity permission is requested." }
        return "TikTok linking is pending app and provider setup."
    }

    @MainActor
    private func connect() async {
        guard operation == nil, scenePhase == .active, configured, !awaitingRecovery,
              !statusNeedsConfirmation, let identity = displayedSession, isCurrent(identity) else { return }
        let attempt = Operation(kind: .connect)
        operation = attempt
        outcome = nil
        discardFailed = false
        defer { finish(attempt) }

        let result = await NativeTikTokConnectionService.connect(expectedOwnerID: identity.ownerID)
        guard isCurrent(identity), operation?.id == attempt.id else { return }
        outcome = result
        switch result {
        case .connected, .recoveredConnection, .completionUnconfirmed:
            await onConnected()
        default:
            break
        }
    }

    @MainActor
    private func checkSavedSetup() async {
        guard operation == nil, scenePhase == .active, configured,
              let identity = displayedSession, isCurrent(identity) else { return }
        let attempt = Operation(kind: .check)
        operation = attempt
        discardFailed = false
        defer { finish(attempt) }

        let result = await NativeTikTokConnectionService.resumeSavedSetup(
            scope: .profile, expectedOwnerID: identity.ownerID
        )
        guard isCurrent(identity), operation?.id == attempt.id else { return }
        guard let result else {
            if awaitingRecovery { outcome = nil }
            return
        }
        outcome = result
        if case .recoveredConnection = result { await onConnected() }
    }

    @MainActor
    private func discardSavedSetup() {
        guard awaitingRecovery, operation == nil, scenePhase == .active,
              let identity = displayedSession, isCurrent(identity) else { return }
        discardFailed = !NativeTikTokConnectionService.discardSavedSetup(
            scope: .profile, expectedOwnerID: identity.ownerID
        )
        if !discardFailed { outcome = nil }
    }

    @MainActor
    private func watchSession() async {
        guard !Task.isCancelled else { return }
        updateDisplayedSession()
        guard expectedOwnerID != nil, let client = try? CosignBackend.client else { return }
        for await _ in client.auth.authStateChanges {
            guard !Task.isCancelled else { return }
            updateDisplayedSession()
        }
    }

    @MainActor
    private func updateDisplayedSession() {
        let identity = EmailAuthService.activeRecoveryIdentity
        let next = identity?.ownerID == expectedOwnerID && identity?.sessionID != nil ? identity : nil
        guard next != displayedSession else { return }
        displayedSession = next
        operation = nil
        outcome = nil
        discardFailed = false
    }

    private func isCurrent(_ identity: EmailRecoverySessionPolicy.Identity) -> Bool {
        !Task.isCancelled && identity.ownerID == expectedOwnerID
            && displayedSession == identity && EmailAuthService.activeRecoveryIdentity == identity
    }

    @MainActor
    private func finish(_ attempt: Operation) {
        if operation?.id == attempt.id { operation = nil }
    }
}
