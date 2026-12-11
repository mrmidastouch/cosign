import Foundation
import SafariServices
import Supabase
import SwiftUI

struct CreatorStripeConnectStatus: Decodable, Equatable {
    let state: String
    let details_submitted: Bool?
    let payouts_enabled: Bool?
    let transfers_active: Bool?
    let currently_due_count: Int?
    let last_checked_at: String?

    var isValid: Bool {
        let allowedStates: Set<String> = [
            "not_started", "setup_started", "action_required", "under_review", "verified"
        ]
        guard allowedStates.contains(state),
              details_submitted != nil,
              payouts_enabled != nil,
              transfers_active != nil,
              let dueCount = currently_due_count,
              (0...500).contains(dueCount),
              (last_checked_at.map { DealPaymentTimestamp.date(from: $0) != nil } ?? true) else {
            return false
        }
        if state == "verified" {
            return details_submitted == true && payouts_enabled == true
                && transfers_active == true && dueCount == 0
        }
        return true
    }
}

private struct CreatorStripeConnectRequest: Encodable {
    let action: String
}

private struct CreatorStripeConnectEnvelope: Decodable {
    let ok: Bool?
    let mode: String?
    let url: String?
    let expires_at: String?
    let handoff_id: UUID?
    let status: CreatorStripeConnectStatus?
    let error: String?
}

private struct CreatorStripeConnectFunctionError: Decodable {
    let error: String
}

enum CreatorStripeConnectError: LocalizedError {
    case unavailable
    case statusUnavailable
    case setupPermissionRequired
    case setupFailed
    case invalidResponse
    case accountChanged
    case signInRequired

    var errorDescription: String? {
        switch self {
        case .unavailable:
            "Payout setup isn’t available in this build."
        case .statusUnavailable:
            "Cosign couldn’t refresh Stripe payout status. Try again in a moment."
        case .setupPermissionRequired:
            "Payout setup is waiting on a Stripe account permission. Try again after Cosign restores access."
        case .setupFailed:
            "Stripe couldn’t start payout setup. Your balance has not changed; try again."
        case .invalidResponse:
            "Cosign couldn’t confirm Stripe’s response. Refresh the payout status before continuing."
        case .accountChanged:
            "The signed-in account changed. Reload payout setup for the current account."
        case .signInRequired:
            "Sign in to the Creator account that owns this payout setup."
        }
    }
}

enum CreatorStripeConnectStatusRefreshPolicy {
    static func shouldPreserveCachedStatus(
        expectedOwnerID: UUID?,
        cachedOwnerID: UUID?,
        activeOwnerID: UUID?,
        isAuthenticationFailure: Bool
    ) -> Bool {
        guard !isAuthenticationFailure,
              let expectedOwnerID,
              cachedOwnerID == expectedOwnerID,
              activeOwnerID == expectedOwnerID else {
            return false
        }
        return true
    }
}

enum CreatorStripeConnectReturn {
    static let notification = Notification.Name("CosignCreatorStripeConnectReturn")

    static func handoffID(from url: URL) -> UUID? {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              components.scheme == "com.join-cosign.ios",
              components.host == "stripe-payout",
              components.percentEncodedPath == "/setup-return",
              components.user == nil, components.password == nil,
              components.port == nil, components.fragment == nil,
              let query = components.queryItems, query.count == 1,
              query[0].name == "handoff_id", let value = query[0].value else { return nil }
        return UUID(uuidString: value)
    }

    static func matches(
        handoffID: UUID, activeHandoffID: UUID?, handoffOwnerID: UUID,
        activeOwnerID: UUID?
    ) -> Bool {
        handoffID == activeHandoffID && handoffOwnerID == activeOwnerID
    }
}

enum CreatorStripeConnectMode: String {
    case test, live

    var functionName: String {
        switch self {
        case .test: "stripe-test-connect-onboarding"
        case .live: "stripe-live-connect-onboarding"
        }
    }

    func acceptsResponseMode(_ responseMode: String?) -> Bool {
        responseMode == rawValue || (self == .test && responseMode == nil)
    }
}

enum CreatorStripeConnectBuildGate {
    static func isEnabled(info: [String: Any] = Bundle.main.infoDictionary ?? [:]) -> Bool {
        mode(info: info) != nil
    }

    static func mode(info: [String: Any] = Bundle.main.infoDictionary ?? [:]) -> CreatorStripeConnectMode? {
        guard info["CFBundleIdentifier"] as? String == "com.join-cosign.ios" else { return nil }
        if info["COSIGN_ENABLE_STRIPE_LIVE_CONNECT"] as? String == "YES",
           NativeWorkspaceAvailability.productionEnabled(info: info, backendConfigured: true) {
            return .live
        }
        guard info["COSIGN_ENABLE_STRIPE_TEST_CONNECT_PREVIEW"] as? String == "YES",
              info["COSIGN_BACKEND_ENVIRONMENT"] as? String == "staging",
              let rawURL = info["COSIGN_SUPABASE_URL"] as? String,
              let components = URLComponents(string: rawURL),
              components.scheme == "https",
              let host = components.host,
              SupabaseBackendHostPolicy.isStagingHost(host),
              components.user == nil,
              components.password == nil,
              components.port == nil,
              components.path.isEmpty || components.path == "/",
              components.query == nil,
              components.fragment == nil else { return nil }
        return .test
    }

    static func acceptsOnboardingURL(_ rawValue: String) -> URL? {
        guard let url = URL(string: rawValue),
              let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              components.scheme == "https",
              components.host == "connect.stripe.com",
              components.user == nil,
              components.password == nil,
              components.port == nil,
              components.fragment == nil else { return nil }
        return url
    }
}

enum CreatorStripeConnectService {
    struct HostedLink {
        let url: URL
        let handoffID: UUID?
        let liveSession: EmailRecoverySessionPolicy.Identity?

        var matchesActiveSession: Bool {
            guard let liveSession else { return true }
            return EmailAuthService.activeRecoveryIdentity == liveSession
        }
    }

    private struct OwnerRequestContext {
        let authClient: SupabaseClient
        let requestClient: SupabaseClient
        let ownerID: UUID
        let liveSession: EmailRecoverySessionPolicy.Identity?
    }

    static func status(expectedOwnerID: UUID) async throws -> CreatorStripeConnectStatus {
        guard let mode = CreatorStripeConnectBuildGate.mode() else { throw CreatorStripeConnectError.unavailable }
        let context = try await ownerRequestContext(expectedOwnerID: expectedOwnerID, mode: mode)
        let envelope: CreatorStripeConnectEnvelope
        do {
            envelope = try await context.requestClient.functions.invoke(
                mode.functionName,
                options: .init(body: CreatorStripeConnectRequest(action: "status"))
            )
        } catch let FunctionsError.httpError(_, data) {
            throw mappedFunctionError(data, fallback: .statusUnavailable)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            // Avoid surfacing transport or SDK details in the customer UI.
            // The HTTP path above preserves the one actionable permission error.
            throw CreatorStripeConnectError.statusUnavailable
        }
        try await verifyOwner(context)
        guard envelope.ok == true, mode.acceptsResponseMode(envelope.mode),
              let status = envelope.status, status.isValid else {
            if envelope.error == "auth_required" { throw CreatorStripeConnectError.signInRequired }
            if envelope.error == "payout_setup_unavailable"
                || envelope.error == "payout_setup_not_configured" {
                throw CreatorStripeConnectError.unavailable
            }
            if envelope.error == "payout_status_unavailable" {
                throw CreatorStripeConnectError.statusUnavailable
            }
            throw CreatorStripeConnectError.invalidResponse
        }
        return status
    }

    static func start(expectedOwnerID: UUID) async throws -> HostedLink {
        guard let mode = CreatorStripeConnectBuildGate.mode() else { throw CreatorStripeConnectError.unavailable }
        let context = try await ownerRequestContext(expectedOwnerID: expectedOwnerID, mode: mode)
        let envelope: CreatorStripeConnectEnvelope
        do {
            envelope = try await context.requestClient.functions.invoke(
                mode.functionName,
                options: .init(body: CreatorStripeConnectRequest(action: "start"))
            )
        } catch let FunctionsError.httpError(_, data) {
            throw mappedFunctionError(data, fallback: .setupFailed)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            // Keep non-HTTP failures actionable without exposing SDK internals.
            throw CreatorStripeConnectError.setupFailed
        }
        try await verifyOwner(context)
        guard envelope.ok == true, mode.acceptsResponseMode(envelope.mode),
              mode == .test || envelope.handoff_id != nil,
              let rawURL = envelope.url,
              let expiresAt = envelope.expires_at,
              let expiration = DealPaymentTimestamp.date(from: expiresAt),
              expiration > Date(), expiration.timeIntervalSinceNow <= 60 * 60,
              let url = CreatorStripeConnectBuildGate.acceptsOnboardingURL(rawURL) else {
            if envelope.error == "auth_required" { throw CreatorStripeConnectError.signInRequired }
            if envelope.error == "payout_setup_unavailable"
                || envelope.error == "payout_setup_not_configured" {
                throw CreatorStripeConnectError.unavailable
            }
            if envelope.error == "payout_setup_failed" {
                throw CreatorStripeConnectError.setupFailed
            }
            if envelope.error == "payout_setup_permission_required" {
                throw CreatorStripeConnectError.setupPermissionRequired
            }
            throw CreatorStripeConnectError.invalidResponse
        }
        return HostedLink(url: url, handoffID: envelope.handoff_id, liveSession: context.liveSession)
    }

    private static func ownerRequestContext(
        expectedOwnerID: UUID, mode: CreatorStripeConnectMode
    ) async throws -> OwnerRequestContext {
        let authClient = try CosignBackend.client
        let session = try await authClient.auth.session
        guard session.user.id == expectedOwnerID else {
            throw CreatorStripeConnectError.accountChanged
        }
        let liveSession = mode == .live ? EmailRecoverySessionPolicy.identity(
            ownerID: session.user.id, accessToken: session.accessToken
        ) : nil
        if mode == .live && liveSession?.sessionID == nil {
            throw CreatorStripeConnectError.signInRequired
        }
        return OwnerRequestContext(
            authClient: authClient,
            requestClient: try CosignBackend.client(accessToken: session.accessToken),
            ownerID: session.user.id,
            liveSession: liveSession
        )
    }

    private static func verifyOwner(_ context: OwnerRequestContext) async throws {
        // The request client is pinned to the session captured before the RPC.
        // Use the auth client's local session state for the post-request identity
        // check instead of issuing an extra /auth/v1/user request.
        guard context.authClient.auth.currentSession?.user.id == context.ownerID,
              context.liveSession == nil || EmailAuthService.activeRecoveryIdentity == context.liveSession else {
            throw CreatorStripeConnectError.accountChanged
        }
    }

    private static func mappedFunctionError(
        _ data: Data,
        fallback: CreatorStripeConnectError
    ) -> CreatorStripeConnectError {
        guard let body = try? JSONDecoder().decode(CreatorStripeConnectFunctionError.self, from: data) else {
            return fallback
        }
        return switch body.error {
        case "auth_required": .signInRequired
        case "payout_setup_unavailable", "payout_setup_not_configured": .unavailable
        case "payout_status_unavailable": .statusUnavailable
        case "payout_setup_permission_required": .setupPermissionRequired
        case "payout_setup_failed": .setupFailed
        default: fallback
        }
    }
}

struct CreatorStripePayoutSetupView: View {
    private enum RetryAction {
        case status
        case setup
    }

    private struct OnboardingPage: Identifiable {
        let id = UUID()
        let link: CreatorStripeConnectService.HostedLink
        let ownerID: UUID
    }

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.scenePhase) private var scenePhase
    @State private var status: CreatorStripeConnectStatus?
    @State private var ownerID: UUID?
    @State private var isLoading = true
    @State private var isStarting = false
    @State private var errorMessage: String?
    @State private var onboardingPage: OnboardingPage?
    @State private var retryAction: RetryAction = .status
    @State private var generation = 0
    @State private var operationGeneration = 0
    @State private var isVisible = false

    private var isDark: Bool { colorScheme == .dark }
    private var ink: Color { isDark ? CosignTheme.darkInk : CosignTheme.ink }
    private var muted: Color { isDark ? CosignTheme.darkMuted : CosignTheme.muted }
    private var accent: Color { CosignTheme.selectionAccent(isDark: isDark) }
    private var surface: Color { isDark ? CosignTheme.darkSoftSurface : CosignTheme.softSurface }

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            payoutHeader

            if let status, status.currently_due_count ?? 0 > 0 {
                Label("Stripe needs a few more details before payout verification can finish.", systemImage: "exclamationmark.circle")
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(muted)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if let statusLastCheckedLabel {
                Text(statusLastCheckedLabel)
                    .font(.caption)
                    .foregroundStyle(muted)
            }

            payoutAction

            Text(CreatorStripeConnectBuildGate.mode() == .test
                ? "Stripe collects identity and bank details. Cosign receives verification status only. This Staging setup does not send money."
                : "Stripe collects identity and bank details and shares your verification status with Cosign.")
                .font(.footnote)
                .foregroundStyle(muted)
                .fixedSize(horizontal: false, vertical: true)

            if let errorMessage {
                Group {
                    if dynamicTypeSize.isAccessibilitySize {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(errorMessage)
                                .font(.footnote.weight(.medium))
                                .foregroundStyle(Color.red)
                                .fixedSize(horizontal: false, vertical: true)
                            Button("Retry", action: retryFailedAction)
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(accent)
                                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                                .contentShape(Rectangle())
                                .disabled(isLoading || isStarting)
                        }
                    } else {
                        HStack(alignment: .top, spacing: 8) {
                            Text(errorMessage)
                                .font(.footnote.weight(.medium))
                                .foregroundStyle(Color.red)
                                .fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: 4)
                            Button("Retry", action: retryFailedAction)
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(accent)
                                .frame(minWidth: 44, minHeight: 44)
                                .contentShape(Rectangle())
                                .disabled(isLoading || isStarting)
                        }
                    }
                }
                .accessibilityIdentifier("creator.wallet.stripe-connect.error")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(
            isDark ? Color.white.opacity(0.12) : CosignTheme.softBorder, lineWidth: 1
        ))
        .accessibilityIdentifier("creator.wallet.stripe-connect")
        .task { await reload() }
        .task { await watchAuthChanges() }
        .onAppear { isVisible = true }
        .onDisappear {
            isVisible = false
            operationGeneration += 1
            generation += 1
            onboardingPage = nil
            isStarting = false
        }
        .onChange(of: scenePhase) { _, phase in
            handleScenePhaseChange(phase)
        }
        .onReceive(NotificationCenter.default.publisher(for: CreatorStripeConnectReturn.notification)) { event in
            guard let handoffID = event.object as? UUID else { return }
            handleHostedReturn(handoffID)
        }
        .sheet(item: $onboardingPage, onDismiss: reloadAfterHostedPage) { page in
            StripeHostedOnboardingSheet(url: page.link.url)
                .ignoresSafeArea()
        }
    }

    private var payoutHeader: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .top, spacing: 12) {
                payoutIdentity(compact: true)
                Spacer(minLength: 4)
                statusBadge
            }

            VStack(alignment: .leading, spacing: 8) {
                payoutIdentity(compact: false)
                    .frame(maxWidth: .infinity, alignment: .leading)
                statusBadge
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func payoutIdentity(compact: Bool) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "building.columns.fill")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(accent)
                .frame(width: 38, height: 38)
                .background(accent.opacity(isDark ? 0.2 : 0.11), in: Circle())
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text("Payout setup")
                    .font(.headline.weight(.bold))
                    .foregroundStyle(ink)
                    .accessibilityAddTraits(.isHeader)
                Text(statusDetail)
                    .font(.subheadline)
                    .foregroundStyle(muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .fixedSize(horizontal: compact, vertical: false)
    }

    private var state: String { status?.state ?? "not_started" }

    @ViewBuilder
    private var payoutAction: some View {
        if CreatorStripeConnectBuildGate.isEnabled() {
            payoutSetupButton
        } else {
            Label("Payouts aren’t available in this build.", systemImage: "lock.fill")
                .font(.footnote.weight(.medium))
                .foregroundStyle(muted)
        }
    }

    private var payoutSetupButton: some View {
        Button(action: startOrRefresh) {
            payoutSetupButtonLabel
        }
        .buttonStyle(.plain)
        .disabled(isLoading || isStarting || ownerID == nil || status?.state == "verified")
        .accessibilityIdentifier("creator.wallet.stripe-connect.start")
    }

    private var payoutSetupButtonLabel: some View {
        HStack(spacing: 9) {
            if isStarting { ProgressView().controlSize(.small).tint(isDark ? ink : .white) }
            Text(actionTitle)
            Spacer(minLength: 4)
            if !isStarting { Image(systemName: actionSymbol).font(.system(size: 13, weight: .bold)) }
        }
        .font(.subheadline.weight(.bold))
        .foregroundStyle(isDark ? CosignTheme.ink : .white)
        .padding(.horizontal, 16)
        .frame(maxWidth: .infinity, minHeight: 46)
        .background(accent, in: Capsule())
    }

    @MainActor
    private func handleScenePhaseChange(_ phase: ScenePhase) {
        guard phase == .active, isVisible, onboardingPage == nil, !isStarting, !isLoading else { return }
        Task { await reload() }
    }

    @MainActor
    private func handleHostedReturn(_ handoffID: UUID) {
        guard CreatorStripeConnectBuildGate.isEnabled(), isVisible,
              let page = onboardingPage, page.ownerID == ownerID, page.link.matchesActiveSession,
              CreatorStripeConnectReturn.matches(
                handoffID: handoffID, activeHandoffID: page.link.handoffID,
                handoffOwnerID: page.ownerID,
                activeOwnerID: (try? CosignBackend.client.auth.currentSession?.user.id)
              ) else { return }
        onboardingPage = nil
    }

    @MainActor
    private func reloadAfterHostedPage() {
        Task {
            guard isVisible, !isLoading else { return }
            await reload()
        }
    }

    private var statusTitle: String {
        switch state {
        case "setup_started": "Setup started"
        case "action_required": "More details needed"
        case "under_review": "Under review"
        case "verified": CreatorStripeConnectBuildGate.mode() == .test ? "Ready in test mode" : "Stripe verified"
        default: isLoading ? "Checking" : "Not connected"
        }
    }

    private var statusDetail: String {
        switch state {
        case "setup_started": "Continue Stripe’s secure payout setup."
        case "action_required": "Finish the details Stripe requested."
        case "under_review": "Stripe is reviewing payout eligibility."
        case "verified": CreatorStripeConnectBuildGate.mode() == .test
            ? "Stripe accepted this test account’s payout details." : "Stripe verified your payout details."
        default: "Connect a Stripe Express account to prepare Creator payouts."
        }
    }

    private var statusLastCheckedLabel: String? {
        guard let rawTimestamp = status?.last_checked_at,
              let timestamp = DealPaymentTimestamp.date(from: rawTimestamp) else {
            return nil
        }
        let time = DateFormatter.localizedString(from: timestamp, dateStyle: .none, timeStyle: .medium)
        return "Status checked at \(time)"
    }

    private var actionTitle: String {
        switch state {
        case "setup_started": "Continue setup"
        case "action_required": "Finish verification"
        case "under_review": "Refresh payout status"
        default: "Set up Stripe payouts"
        }
    }

    private var actionSymbol: String {
        state == "under_review" ? "arrow.clockwise" : "arrow.up.right"
    }

    @ViewBuilder private var statusBadge: some View {
        if isLoading && status == nil {
            ProgressView().controlSize(.small).tint(accent)
                .accessibilityLabel("Checking payout status")
        } else {
            Text(statusTitle)
                .font(.caption.weight(.semibold))
                .foregroundStyle(state == "verified" ? Color.green : accent)
                .multilineTextAlignment(.trailing)
                .fixedSize(horizontal: !dynamicTypeSize.isAccessibilitySize, vertical: true)
                .frame(
                    maxWidth: dynamicTypeSize.isAccessibilitySize ? .infinity : nil,
                    alignment: .trailing
                )
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(statusTitle)
                .accessibilityIdentifier("creator.wallet.stripe-connect.status")
                .accessibilityValue(status?.last_checked_at ?? "")
        }
    }

    @MainActor
    private func startOrRefresh() {
        guard let ownerID, isVisible, scenePhase == .active,
              !isLoading, !isStarting, status?.state != "verified" else { return }
        if state == "under_review" {
            Task { await reload() }
            return
        }
        operationGeneration += 1
        let request = operationGeneration
        isStarting = true
        errorMessage = nil
        retryAction = .setup
        Task {
            defer {
                if operationGeneration == request { isStarting = false }
            }
            do {
                let link = try await CreatorStripeConnectService.start(expectedOwnerID: ownerID)
                guard operationGeneration == request, self.ownerID == ownerID,
                      isVisible, scenePhase == .active, link.matchesActiveSession,
                      (try? CosignBackend.client.auth.currentSession?.user.id) == ownerID else { return }
                retryAction = .status
                onboardingPage = OnboardingPage(link: link, ownerID: ownerID)
            } catch {
                guard operationGeneration == request, self.ownerID == ownerID else { return }
                errorMessage = (error as? CreatorStripeConnectError)?.localizedDescription
                    ?? CreatorStripeConnectError.setupFailed.localizedDescription
            }
        }
    }

    @MainActor
    private func watchAuthChanges() async {
        guard let client = try? CosignBackend.client else { return }
        for await (event, session) in client.auth.authStateChanges {
            guard !Task.isCancelled, event != .initialSession else { continue }
            let nextOwnerID = session?.user.id
            guard nextOwnerID != ownerID || onboardingPage?.link.matchesActiveSession == false else { continue }
            operationGeneration += 1
            generation += 1
            ownerID = nextOwnerID
            status = nil
            errorMessage = nil
            onboardingPage = nil
            retryAction = .status
            isStarting = false
            isLoading = nextOwnerID != nil
            if nextOwnerID != nil {
                await reload()
            } else {
                isLoading = false
            }
        }
    }

    @MainActor
    private func reload() async {
        generation += 1
        let request = generation
        guard CreatorStripeConnectBuildGate.isEnabled() else {
            ownerID = nil
            status = nil
            errorMessage = nil
            retryAction = .status
            isLoading = false
            return
        }
        isLoading = true
        errorMessage = nil
        retryAction = .status
        var expectedOwnerID: UUID?
        var authClient: SupabaseClient?
        do {
            let client = try CosignBackend.client
            authClient = client
            let currentOwnerID = try await client.auth.session.user.id
            expectedOwnerID = currentOwnerID
            guard generation == request else { return }
            if ownerID != currentOwnerID {
                ownerID = currentOwnerID
                status = nil
            }
            let next = try await CreatorStripeConnectService.status(expectedOwnerID: currentOwnerID)
            guard generation == request, ownerID == currentOwnerID else { return }
            status = next
            retryAction = .status
        } catch {
            guard generation == request else { return }
            let activeOwnerID: UUID?
            if let authClient {
                activeOwnerID = authClient.auth.currentSession?.user.id
            } else {
                activeOwnerID = nil
            }
            let authenticationFailure: Bool
            if let connectError = error as? CreatorStripeConnectError {
                switch connectError {
                case .accountChanged, .signInRequired:
                    authenticationFailure = true
                default:
                    authenticationFailure = false
                }
            } else {
                authenticationFailure = false
            }
            let preserveCachedStatus = CreatorStripeConnectStatusRefreshPolicy.shouldPreserveCachedStatus(
                expectedOwnerID: expectedOwnerID,
                cachedOwnerID: ownerID,
                activeOwnerID: activeOwnerID,
                isAuthenticationFailure: authenticationFailure
            )
            if !preserveCachedStatus {
                ownerID = nil
                status = nil
            }
            if CreatorStripeConnectBuildGate.isEnabled() {
                if preserveCachedStatus {
                    errorMessage = "Stripe status couldn’t refresh. Your last confirmed status is still shown; try again."
                } else if let connectError = error as? CreatorStripeConnectError {
                    errorMessage = connectError.localizedDescription
                } else {
                    errorMessage = CreatorStripeConnectError.statusUnavailable.localizedDescription
                }
                retryAction = .status
            }
        }
        if generation == request { isLoading = false }
    }

    private func retryFailedAction() {
        switch retryAction {
        case .setup:
            startOrRefresh()
        case .status:
            Task { await reload() }
        }
    }
}

private struct StripeHostedOnboardingSheet: UIViewControllerRepresentable {
    let url: URL

    func makeUIViewController(context: Context) -> SFSafariViewController {
        let viewController = SFSafariViewController(url: url)
        viewController.dismissButtonStyle = .done
        return viewController
    }

    func updateUIViewController(_ controller: SFSafariViewController, context: Context) {}
}
