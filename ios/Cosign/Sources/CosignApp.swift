import AuthenticationServices
import SwiftUI
import UIKit
import UserNotifications

@main
struct CosignApp: App {
    @UIApplicationDelegateAdaptor(CosignAPNsAppDelegate.self) private var apnsDelegate

    private var usesAccessibilitySizeForUITests: Bool {
#if DEBUG
        ProcessInfo.processInfo.arguments.contains("-cosign.accessibilitySizeForUITests")
#else
        false
#endif
    }

    init() {
        // Keep native switches inside Cosign's lilac palette. UISwitch uses a
        // neutral system gray for its off track even when the surrounding
        // content surfaces and on tint are already styled.
        let lightOffTrack = UIColor(
            red: 232.0 / 255,
            green: 223.0 / 255,
            blue: 249.0 / 255,
            alpha: 1
        )
        let darkOffTrack = UIColor(
            red: 200.0 / 255,
            green: 185.0 / 255,
            blue: 255.0 / 255,
            alpha: 0.42
        )
        UISwitch.appearance().tintColor = UIColor { traits in
            traits.userInterfaceStyle == .dark ? darkOffTrack : lightOffTrack
        }
#if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-cosign.resetIntroForUITests") {
            UserDefaults.standard.removeObject(forKey: "cosign.onboardingIntro.completed.v1")
            if NativeUITestMotionOverride.isEnabled {
                // Most UI checks disable UIKit motion so XCTest can settle
                // quickly. The focused workspace-root route test opts out to
                // exercise normal destination-switch behavior.
                UIView.setAnimationsEnabled(false)
            }
        }
#endif
    }

    var body: some Scene {
        WindowGroup {
            AccountEntryGateView()
                .modifier(NativeUITestAccessibilitySizeOverride(enabled: usesAccessibilitySizeForUITests))
                .modifier(NativeTikTokCallbackForwarder())
                .modifier(NativeUITestMotionOverride())
        }
    }
}

private struct NativeUITestMotionOverride: ViewModifier {
#if DEBUG
    static var isEnabled: Bool {
        let arguments = ProcessInfo.processInfo.arguments
        return arguments.contains("-cosign.resetIntroForUITests")
            && !arguments.contains("-cosign.keepWorkspaceRootAnimationsForUITests")
    }

    // SwiftUI can apply transactions while rendering off the main actor.
    private nonisolated static func suppressAnimations(_ transaction: inout Transaction) {
        transaction.animation = nil
        transaction.disablesAnimations = true
    }
#endif

    @ViewBuilder
    func body(content: Content) -> some View {
#if DEBUG
        if Self.isEnabled {
            content.transaction(Self.suppressAnimations)
        } else {
            content
        }
#else
        content
#endif
    }
}

private struct NativeUITestAccessibilitySizeOverride: ViewModifier {
    let enabled: Bool

    @ViewBuilder
    func body(content: Content) -> some View {
        if enabled {
            content.environment(\.dynamicTypeSize, .accessibility5)
        } else {
            content
        }
    }
}

/// Receives APNs token rotation callbacks and hands token material to the
/// consent-checked, device-only Keychain registration coordinator.
@MainActor
final class CosignAPNsAppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        UNUserNotificationCenter.current().delegate = self
        Task { @MainActor in
            await NativePushRegistrationCoordinator.shared.start()
        }
        return true
    }

    func applicationDidBecomeActive(_ application: UIApplication) {
        Task { @MainActor in
            await NativePushRegistrationCoordinator.shared.reconcile()
        }
    }

    func application(
        _ application: UIApplication,
        didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data
    ) {
        Task { @MainActor in
            await NativePushRegistrationCoordinator.shared.didRegister(deviceToken: deviceToken)
        }
    }

    func application(
        _ application: UIApplication,
        didFailToRegisterForRemoteNotificationsWithError error: Error
    ) {
        Task { @MainActor in
            NativePushRegistrationCoordinator.shared.didFailRegistration()
        }
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .list, .sound, .badge])
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        let defaults = UserDefaults.standard
        // The most recent external tap owns the pending destination. Without
        // clearing a widget route here, its delayed profile load could replace
        // the notification screen after sign-in.
        defaults.removeObject(forKey: CosignCreatorWidgetSnapshotStore.pendingRouteDefaultsKey)
        if let notificationID = NativePushNotificationTapPolicy.notificationID(
            from: response.notification.request.content.userInfo
        ) {
            defaults.set(
                notificationID.uuidString.lowercased(),
                forKey: NativePushNotificationTapPolicy.pendingNotificationDefaultsKey
            )
        } else {
            defaults.removeObject(forKey: NativePushNotificationTapPolicy.pendingNotificationDefaultsKey)
        }
        completionHandler()
    }
}

private struct AccountEntryGateView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage("cosign.onboardingIntro.completed.v1") private var introCompleted = false
    @AppStorage(NativePushNotificationTapPolicy.pendingNotificationDefaultsKey)
    private var pendingPushNotificationIDValue = ""
    @AppStorage(CosignCreatorWidgetSnapshotStore.pendingRouteDefaultsKey)
    private var pendingWidgetRouteValue = ""
    @AppStorage("cosign.pendingWidgetCampaignID.v1")
    private var pendingWidgetCampaignIDValue = ""
    @AppStorage("cosign.pendingWidgetDealID.v1")
    private var pendingWidgetDealIDValue = ""
    @AppStorage("cosign.pendingPublicProfileHandle.v1")
    private var pendingPublicProfileHandleValue = ""
    @AppStorage(NativeReferralSignupIntent.defaultsKey)
    private var pendingReferralSignupValue = ""
    @AppStorage("cosign.emailRecoverySession.v1")
    private var emailRecoveryMarkerData = Data()
    @AppStorage(NativeEmailSignupConfirmationPolicy.defaultsKey)
    private var pendingSignupConfirmationScope = ""
    @State private var checked = false
    @State private var authenticated = false
    @State private var accountOwnerID: UUID?
    @State private var referralAttributionRetryOwnerID: UUID?
    @State private var accountCheckFailed = false
    @State private var recoveryIdentity: EmailRecoverySessionPolicy.Identity?
    @State private var recoveryInterrupted = false
    @State private var recoveryActionInProgress = false
    @State private var authCallbackInProgress = false
    @State private var brandWorkEmailVerificationInProgress = false
    @State private var brandWorkEmailStatusRefresh: BrandWorkEmailStatusRefresh?
    @State private var authCallbackEpoch = NativeAuthCallbackEpoch()
    @State private var showingSignOutConfirmation = false
    @State private var showingLocalSignOutConfirmation = false
    @State private var signingOut = false
    @State private var checkingAppleCredential = false
    @State private var showingAlert = false
    @State private var alertTitle = ""
    @State private var alertMessage = ""
    @State private var pendingWorkspaceLink: NativeWorkspaceLinkRequest?
    @State private var restoredPendingWorkspaceLink = false
    @State private var presentedWorkspaceLink: NativeWorkspaceLinkRequest?

    private var dark: Bool { colorScheme == .dark }
    private var ink: Color { dark ? CosignTheme.darkInk : CosignTheme.ink }
    private var recoveryRequired: Bool { recoveryIdentity != nil }

    private var verifiedWorkspaceLinkOwnerID: UUID? {
        guard authenticated, checked, !recoveryRequired, !authCallbackInProgress else { return nil }
        return accountOwnerID
    }

    var body: some View {
        Group {
            if authCallbackInProgress {
                accountLoadingView
            } else if let recoveryIdentity {
                EmailPasswordRecoveryView(
                    expectedRecovery: recoveryIdentity,
                    isInterrupted: recoveryInterrupted,
                    busy: $recoveryActionInProgress,
                    onCompleted: {
                        guard !authCallbackInProgress, !recoveryInterrupted,
                              self.recoveryIdentity == recoveryIdentity,
                              EmailAuthService.activeRecoveryIdentity == recoveryIdentity else { return }
                        storeRecoveryMarker(nil)
                        self.recoveryIdentity = nil
                        checked = true
                        authenticated = true
                    },
                    onCancelled: {
                        guard !authCallbackInProgress, self.recoveryIdentity == recoveryIdentity,
                              EmailAuthService.activeRecoveryIdentity == nil else { return }
                        storeRecoveryMarker(nil)
                        self.recoveryIdentity = nil
                        CreatorWidgetTimelineBridge.clear()
                        accountOwnerID = nil
                        checked = true
                        authenticated = false
                    }
                )
                .id(recoveryIdentity)
            } else if !checked {
                accountLoadingView
            } else if accountCheckFailed {
                accountCheckFailureView
            } else if authenticated {
                AuthenticatedWorkspaceRouterView(
                    onSignOutRequested: { showingSignOutConfirmation = true },
                    pendingPushNotificationID: NativePushNotificationTapPolicy
                        .storedNotificationID(from: pendingPushNotificationIDValue),
                    onPushNotificationRouted: consumePushNotification,
                    pendingCreatorProgressRoute: pendingWidgetRouteValue
                        == CosignCreatorWidgetSnapshotStore.creatorProgressRouteKey,
                    onCreatorProgressRouteRouted: consumeCreatorProgressRoute,
                    pendingCreatorBoardRoute: pendingWidgetRouteValue
                        == CosignCreatorCampaignWidgetSnapshotStore.boardRouteKey,
                    pendingCreatorBoardCampaignID: UUID(uuidString: pendingWidgetCampaignIDValue),
                    onCreatorBoardRouteRouted: consumeCreatorBoardRoute,
                    pendingCreatorCalendarRoute: pendingWidgetRouteValue
                        == CosignCreatorDeadlineWidgetSnapshotStore.calendarRouteKey,
                    pendingCreatorCalendarDealID: UUID(uuidString: pendingWidgetDealIDValue),
                    onCreatorCalendarRouteRouted: consumeCreatorCalendarRoute,
                    pendingPublicProfileHandle: pendingPublicProfileHandleValue.isEmpty
                        ? nil : pendingPublicProfileHandleValue,
                    onPublicProfileRouted: consumePublicProfileRoute
                )
                .environment(\.brandWorkEmailStatusRefresh, brandWorkEmailStatusRefresh)
                .environment(\.setCreatorWidgetSessionAccess, setCreatorWidgetSessionAccess)
            } else {
                if introCompleted {
                    EmailAuthPreviewView(
                        onAuthenticated: acceptAuthenticatedSession,
                        onBackToWelcome: {
                            replacePendingWorkspaceLink(nil)
                            introCompleted = false
                        },
                        referralCode: NativeReferralSignupIntent.pendingCode(
                            from: pendingReferralSignupValue
                        ),
                        onReferralCodeConsumed: consumePendingReferralSignup
                    )
                } else {
                    OnboardingIntroView(
                        onContinue: { introCompleted = true }
                    )
                }
            }
        }
        .onChange(of: authenticated) { _, signedIn in
            if signedIn { pendingSignupConfirmationScope = "" }
        }
        .confirmationDialog("Sign out?", isPresented: $showingSignOutConfirmation) {
            Button("Sign out", role: .destructive) { Task { await signOut() } }
        } message: {
            Text("Changes not yet saved on this screen may be lost.")
        }
        .confirmationDialog("Sign out on this device?", isPresented: $showingLocalSignOutConfirmation) {
            Button("Sign out on this device", role: .destructive) {
                Task { await signOutLocally() }
            }
        } message: {
            Text("Use this to switch accounts. Saved setup stays on your account.")
        }
        .alert(alertTitle, isPresented: $showingAlert) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(alertMessage)
        }
        .sheet(item: $presentedWorkspaceLink) { request in
            workspaceLinkView(request)
        }
        .onOpenURL { url in
            if StripePaymentSheetReturn.handle(url) { return }
            if let handoffID = CreatorStripeConnectReturn.handoffID(from: url) {
                if CreatorStripeConnectBuildGate.isEnabled() {
                    NotificationCenter.default.post(
                        name: CreatorStripeConnectReturn.notification, object: handoffID
                    )
                }
            } else if let link = NativeWorkspaceLink(url: url) {
                openWorkspaceLink(link)
            } else if CosignCreatorWidgetSnapshotStore.isCreatorProgressURL(url) {
                clearWorkspaceLinks()
                pendingPushNotificationIDValue = ""
                pendingWidgetRouteValue = CosignCreatorWidgetSnapshotStore.creatorProgressRouteKey
                pendingWidgetCampaignIDValue = ""
                pendingWidgetDealIDValue = ""
                pendingPublicProfileHandleValue = ""
            } else if CosignCreatorCampaignWidgetSnapshotStore.isBoardURL(url) {
                clearWorkspaceLinks()
                pendingPushNotificationIDValue = ""
                pendingWidgetRouteValue = CosignCreatorCampaignWidgetSnapshotStore.boardRouteKey
                pendingWidgetCampaignIDValue = CosignCreatorCampaignWidgetSnapshotStore
                    .campaignID(from: url)?.uuidString.lowercased() ?? ""
                pendingWidgetDealIDValue = ""
                pendingPublicProfileHandleValue = ""
            } else if CosignCreatorDeadlineWidgetSnapshotStore.isCalendarURL(url) {
                clearWorkspaceLinks()
                pendingPushNotificationIDValue = ""
                pendingWidgetRouteValue = CosignCreatorDeadlineWidgetSnapshotStore.calendarRouteKey
                pendingWidgetCampaignIDValue = ""
                pendingWidgetDealIDValue = CosignCreatorDeadlineWidgetSnapshotStore
                    .dealID(from: url)?.uuidString.lowercased() ?? ""
                pendingPublicProfileHandleValue = ""
            } else if let referralCode = NativeReferralSignupIntent.code(from: url) {
                clearWorkspaceLinks()
                pendingPushNotificationIDValue = ""
                pendingWidgetRouteValue = ""
                pendingWidgetCampaignIDValue = ""
                pendingWidgetDealIDValue = ""
                pendingPublicProfileHandleValue = ""
                if let client = try? CosignBackend.client,
                   client.auth.currentSession == nil,
                   let stored = NativeReferralSignupIntent.storedValue(for: referralCode) {
                    pendingReferralSignupValue = stored
                    introCompleted = true
                } else {
                    consumePendingReferralSignup()
                }
            } else if let token = NativeAuthCallbackURL.brandWorkEmailVerificationToken(
                for: url,
                bundleIdentifier: Bundle.main.bundleIdentifier
            ) {
                clearWorkspaceLinks()
                pendingPushNotificationIDValue = ""
                pendingWidgetRouteValue = ""
                pendingWidgetCampaignIDValue = ""
                pendingWidgetDealIDValue = ""
                pendingPublicProfileHandleValue = ""
                Task { await handleBrandWorkEmailVerification(token: token) }
            } else if let handle = NativePublicProfileLink.handle(from: url) {
                clearWorkspaceLinks()
                pendingPushNotificationIDValue = ""
                pendingWidgetRouteValue = ""
                pendingWidgetCampaignIDValue = ""
                pendingWidgetDealIDValue = ""
                pendingPublicProfileHandleValue = handle
            } else {
                pendingWidgetCampaignIDValue = ""
                pendingWidgetDealIDValue = ""
                Task { await handleEmailAuthURL(url) }
            }
        }
        .onChange(of: verifiedWorkspaceLinkOwnerID) { _, _ in resumeWorkspaceLinkIfReady() }
        .onChange(of: pendingPushNotificationIDValue) { _, value in
            if !value.isEmpty { clearWorkspaceLinks() }
        }
        .onReceive(NotificationCenter.default.publisher(for: ASAuthorizationAppleIDProvider.credentialRevokedNotification)) { _ in
            Task { await checkAppleCredential() }
        }
        .onChange(of: scenePhase) { _, nextPhase in
            if nextPhase == .active {
                retryPendingReferralAttributionForCurrentOwner()
                Task { await checkAppleCredential() }
            }
        }
        .task {
            restorePendingWorkspaceLink()
            // A force-quit may skip Account and data's onDisappear cleanup.
            // Prune only old Cosign-managed exports when a new app session starts.
            AccountDataExportFileStore.removeExpiredExports(
                olderThan: Date().addingTimeInterval(-24 * 60 * 60)
            )
            prunePendingReferralSignup()
            if !checked { await checkAccount() }
            await checkAppleCredential()
            resumeWorkspaceLinkIfReady()
        }
        .task { await watchAuthChanges() }
    }

    @ViewBuilder private func workspaceLinkView(_ request: NativeWorkspaceLinkRequest) -> some View {
        switch request.link {
        case .campaign(let id, let version):
            PublicCampaignDetailView(
                campaignID: id, expectedPublishedVersion: version,
                onPublicLinkSignIn: { signInForWorkspaceLink(request) }
            )
        case .support, .supportCase:
            NavigationStack {
                Group {
                    if case .supportCase(let ticketID) = request.link,
                       let ownerID = request.expectedOwnerID {
                        SupportTicketsView(appearance: .system, initialTicketID: ticketID, linkedOwnerID: ownerID)
                    } else if verifiedWorkspaceLinkOwnerID != nil, SupportTicketsAvailability.ready {
                        SupportTicketsView(appearance: .system)
                    } else {
                        publicSupportLinkView(request)
                    }
                }
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Close") {
                            if presentedWorkspaceLink?.id == request.id { presentedWorkspaceLink = nil }
                        }
                        .accessibilityIdentifier("workspace-link.close")
                    }
                }
            }
        }
    }

    private func publicSupportLinkView(_ request: NativeWorkspaceLinkRequest) -> some View {
        Form {
            Section("Community help") {
                Link("Open Cosign Discord", destination: URL(string: "https://discord.gg/GXcPAjk84h")!)
                Text("Discord posts are public. Keep account, campaign, and payment details private.")
            }
            Section("Account help") {
                if verifiedWorkspaceLinkOwnerID == nil {
                    Button("Sign in to view your cases") { signInForWorkspaceLink(request) }
                }
                Link("Email Cosign Support", destination: URL(string: "mailto:support@join-cosign.com")!)
            }
        }
        .navigationTitle("Support")
        .navigationBarTitleDisplayMode(.inline)
        .accessibilityIdentifier("workspace-link.public-support")
    }

    private func openWorkspaceLink(_ link: NativeWorkspaceLink) {
        clearPendingExternalDestinations()
        if case .supportCase = link {
            let ownerID = try? CosignBackend.client.auth.currentSession?.user.id
            replacePendingWorkspaceLink(
                NativeWorkspaceLinkRequest(link: link, expectedOwnerID: ownerID ?? accountOwnerID)
            )
            if ownerID == nil && accountOwnerID == nil { introCompleted = true }
            resumeWorkspaceLinkIfReady()
        } else {
            presentedWorkspaceLink = NativeWorkspaceLinkRequest(link: link, expectedOwnerID: nil)
        }
    }

    private func signInForWorkspaceLink(_ request: NativeWorkspaceLinkRequest) {
        guard presentedWorkspaceLink?.id == request.id else { return }
        replacePendingWorkspaceLink(request)
        presentedWorkspaceLink = nil
        introCompleted = true
        resumeWorkspaceLinkIfReady()
    }

    private func resumeWorkspaceLinkIfReady() {
        guard let request = pendingWorkspaceLink, let verifiedOwnerID = verifiedWorkspaceLinkOwnerID else { return }
        let activeOwnerID = try? CosignBackend.client.auth.currentSession?.user.id
        guard request.mayResume(verifiedOwnerID: verifiedOwnerID, activeOwnerID: activeOwnerID) else {
            if activeOwnerID == verifiedOwnerID { replacePendingWorkspaceLink(nil) }
            return
        }
        presentedWorkspaceLink = NativeWorkspaceLinkRequest(link: request.link, expectedOwnerID: verifiedOwnerID)
        replacePendingWorkspaceLink(nil)
    }

    private func restorePendingWorkspaceLink() {
        guard !restoredPendingWorkspaceLink else { return }
        restoredPendingWorkspaceLink = true
        guard let request = NativeWorkspaceLinkStore.load() else { return }
        pendingWorkspaceLink = request
        introCompleted = true
    }

    private func replacePendingWorkspaceLink(_ request: NativeWorkspaceLinkRequest?) {
        restoredPendingWorkspaceLink = true
        pendingWorkspaceLink = request
        NativeWorkspaceLinkStore.replace(request)
    }

    private func clearWorkspaceLinks(preserving request: NativeWorkspaceLinkRequest? = nil) {
        replacePendingWorkspaceLink(request)
        presentedWorkspaceLink = nil
    }

    private func consumePushNotification(_ notificationID: UUID) {
        guard NativePushNotificationTapPolicy.storedNotificationID(
            from: pendingPushNotificationIDValue
        ) == notificationID else { return }
        pendingPushNotificationIDValue = ""
    }

    private func consumeCreatorProgressRoute() {
        guard pendingWidgetRouteValue
            == CosignCreatorWidgetSnapshotStore.creatorProgressRouteKey else { return }
        pendingWidgetRouteValue = ""
    }

    private func consumeCreatorBoardRoute() {
        guard pendingWidgetRouteValue
            == CosignCreatorCampaignWidgetSnapshotStore.boardRouteKey else { return }
        pendingWidgetRouteValue = ""
        pendingWidgetCampaignIDValue = ""
    }

    private func consumeCreatorCalendarRoute() {
        guard pendingWidgetRouteValue
            == CosignCreatorDeadlineWidgetSnapshotStore.calendarRouteKey else { return }
        pendingWidgetRouteValue = ""
        pendingWidgetDealIDValue = ""
    }

    private func consumePublicProfileRoute(_ handle: String) {
        guard pendingPublicProfileHandleValue == handle else { return }
        pendingPublicProfileHandleValue = ""
    }

    private func consumePendingReferralSignup() {
        pendingReferralSignupValue = ""
    }

    private func prunePendingReferralSignup(now: Date = .now) {
        guard !pendingReferralSignupValue.isEmpty,
              NativeReferralSignupIntent.pendingCode(
                from: pendingReferralSignupValue,
                now: now
              ) == nil else { return }
        consumePendingReferralSignup()
    }

    @MainActor
    private func setCreatorWidgetSessionAccess(ownerID: UUID, allowed: Bool) {
        guard verifiedWorkspaceLinkOwnerID == ownerID,
              let identity = EmailAuthService.activeRecoveryIdentity,
              identity.ownerID == ownerID else { return }
        if allowed {
            CreatorWidgetTimelineBridge.activate(identity: identity)
        } else {
            CreatorWidgetTimelineBridge.clear()
        }
    }

    @MainActor
    private func acceptAuthenticatedSession(ownerID: UUID) {
        guard !authCallbackInProgress,
              let active = EmailAuthService.activeRecoveryIdentity, active.ownerID == ownerID,
              !restoreEmailRecovery(for: active) else { return }
        clearPendingExternalDestinationsIfOwnerChanged(from: accountOwnerID, to: ownerID)
        consumePendingReferralSignup()
        authCallbackEpoch.beginCallback()
        CreatorWidgetTimelineBridge.clearIfSessionChanged(to: active)
        accountOwnerID = ownerID
        authenticated = true
        accountCheckFailed = false
        storeRecoveryMarker(nil)
        recoveryIdentity = nil
        checked = true
        retryPendingReferralAttribution(for: ownerID)
    }

    @MainActor
    private func retryPendingReferralAttributionForCurrentOwner() {
        guard authenticated, let accountOwnerID else { return }
        retryPendingReferralAttribution(for: accountOwnerID)
    }

    @MainActor
    private func retryPendingReferralAttribution(for expectedOwnerID: UUID) {
        guard referralAttributionRetryOwnerID != expectedOwnerID,
              NativeReferralSignupAttribution.hasPendingRetry(ownerID: expectedOwnerID) else { return }
        referralAttributionRetryOwnerID = expectedOwnerID
        Task { @MainActor in
            defer {
                if referralAttributionRetryOwnerID == expectedOwnerID {
                    referralAttributionRetryOwnerID = nil
                }
            }
            guard let client = try? CosignBackend.client,
                  let session = try? await client.auth.session,
                  session.user.id == expectedOwnerID else { return }
            await NativeReferralSignupAttribution.retryPending(session: session)
        }
    }

    private func clearPendingExternalDestinations(
        preservingWorkspaceLink request: NativeWorkspaceLinkRequest? = nil
    ) {
        clearWorkspaceLinks(preserving: request)
        pendingPushNotificationIDValue = ""
        pendingWidgetRouteValue = ""
        pendingWidgetCampaignIDValue = ""
        pendingWidgetDealIDValue = ""
        pendingPublicProfileHandleValue = ""
    }

    private func clearPendingExternalDestinationsIfOwnerChanged(
        from previousOwnerID: UUID?,
        to nextOwnerID: UUID?
    ) {
        guard NativePushNotificationTapPolicy.shouldClearPendingDestination(
            previousOwnerID: previousOwnerID,
            nextOwnerID: nextOwnerID
        ) else { return }
        let nextOwnerLink = pendingWorkspaceLink.flatMap { request in
            request.expectedOwnerID == nextOwnerID && nextOwnerID != nil ? request : nil
        }
        brandWorkEmailStatusRefresh = nil
        clearPendingExternalDestinations(preservingWorkspaceLink: nextOwnerLink)
    }

    private var accountLoadingView: some View {
        ZStack {
            CosignOnboardingBackground(isDark: dark)
            VStack(spacing: 22) {
                CosignCenteredWordmark(isDark: dark, width: 128)
                VStack(spacing: 14) {
                    ProgressView()
                        .tint(dark ? CosignTheme.darkAppearanceAccent : CosignTheme.purple)
                        .controlSize(.large)
                    Text("Checking your account…")
                        .font(.headline)
                        .foregroundStyle(ink)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: 420)
                .onboardingPanel(isDark: dark, padding: 24, cornerRadius: CosignTheme.featuredRadius)
                .accessibilityElement(children: .combine)
            }
            .padding(.horizontal, CosignTheme.mobileContentInset)
        }
    }

    private var accountCheckFailureView: some View {
        ZStack {
            CosignOnboardingBackground(isDark: dark)
            VStack(spacing: 22) {
                CosignCenteredWordmark(isDark: dark, width: 128)
                VStack(spacing: 14) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 28, weight: .semibold))
                        .foregroundStyle(dark ? CosignTheme.darkAppearanceAccent : CosignTheme.appearanceAccent)
                        .frame(width: 58, height: 58)
                        .background(CosignTheme.selectionSurface(isDark: dark), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                        .accessibilityHidden(true)
                    Text("We couldn’t check your account.")
                        .font(.title2.weight(.bold))
                        .foregroundStyle(ink)
                        .multilineTextAlignment(.center)
                        .accessibilityAddTraits(.isHeader)
                    Text("Check your connection and try again. Your setup is unchanged.")
                        .font(.subheadline)
                        .foregroundStyle(dark ? CosignTheme.darkMuted : CosignTheme.muted)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                    Button("Try again") { Task { await checkAccount() } }
                        .font(.headline)
                        .foregroundStyle(dark ? CosignTheme.darkCanvas : .white)
                        .frame(maxWidth: .infinity, minHeight: 54)
                        .background(dark ? CosignTheme.darkAppearanceAccent : CosignTheme.purple,
                                    in: Capsule())
                    Button("Sign out on this device") {
                        showingLocalSignOutConfirmation = true
                    }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(ink)
                    .frame(minHeight: 44)
                    .disabled(signingOut)
                }
                .frame(maxWidth: 420)
                .onboardingPanel(isDark: dark, padding: 24, cornerRadius: CosignTheme.featuredRadius, emphasized: true)
            }
            .padding(.horizontal, CosignTheme.mobileContentInset)
        }
    }

    @MainActor
    private func checkAccount() async {
        guard !authCallbackInProgress else { return }
        if CosignBackend.productionAccountEntryClosed {
            CreatorWidgetTimelineBridge.clear()
            accountOwnerID = nil
            authenticated = false
            accountCheckFailed = false
            checked = true
            return
        }
        let accountCheckEpoch = authCallbackEpoch.value
        checked = false
        do {
            let client = try CosignBackend.client
            if restoreEmailRecovery(for: client.auth.currentSession.map(EmailAuthService.recoveryIdentity)) {
                return
            }
            // A missing local session is a signed-out visit. A failed network
            // check while one exists must not restart the welcome flow.
            guard let localSession = client.auth.currentSession else {
                CreatorWidgetTimelineBridge.clear()
                accountOwnerID = nil
                authenticated = false
                accountCheckFailed = false
                checked = true
                return
            }
            let localIdentity = EmailAuthService.recoveryIdentity(localSession)
            CreatorWidgetTimelineBridge.clearIfSessionChanged(to: localIdentity)
            let user = try await client.auth.user()
            guard authCallbackEpoch.mayApplyAccountCheck(
                startedAt: accountCheckEpoch,
                callbackInProgress: authCallbackInProgress
            ) else { return }
            let currentIdentity = client.auth.currentSession.map(EmailAuthService.recoveryIdentity)
            guard user.id == localIdentity.ownerID, currentIdentity == localIdentity else {
                CreatorWidgetTimelineBridge.clear()
                accountOwnerID = currentIdentity?.ownerID
                authenticated = false
                accountCheckFailed = currentIdentity != nil
                checked = true
                return
            }
            // A referral link is only signup context. Once a real session is
            // restored, retaining it could carry stale attribution into a
            // later account switch on this device.
            consumePendingReferralSignup()
            accountOwnerID = user.id
            authenticated = true
            accountCheckFailed = false
            retryPendingReferralAttribution(for: user.id)
        } catch is CosignBackend.ConfigurationError {
            // Missing local backend configuration means there is no session to
            // restore. Keep the signed-out account path available so the user
            // can see the actual sign-in state and its availability message.
            guard authCallbackEpoch.mayApplyAccountCheck(
                startedAt: accountCheckEpoch,
                callbackInProgress: authCallbackInProgress
            ) else { return }
            CreatorWidgetTimelineBridge.clear()
            accountOwnerID = nil
            authenticated = false
            accountCheckFailed = false
        } catch {
            guard authCallbackEpoch.mayApplyAccountCheck(
                startedAt: accountCheckEpoch,
                callbackInProgress: authCallbackInProgress
            ) else { return }
            CreatorWidgetTimelineBridge.clear()
            if let client = try? CosignBackend.client {
                let activeOwnerID = client.auth.currentSession?.user.id
                accountOwnerID = activeOwnerID
                if activeOwnerID == nil {
                    authenticated = false
                    accountCheckFailed = false
                } else {
                    authenticated = false
                    accountCheckFailed = true
                }
            } else {
                accountOwnerID = nil
                authenticated = false
                accountCheckFailed = true
            }
        }
        checked = true
    }

    /// Keeps the account gate aligned with Supabase after launch. Feature
    /// screens also fence their own requests, but the root must remove the old
    /// workspace immediately when a session ends or changes owners.
    @MainActor
    private func watchAuthChanges() async {
        guard !CosignBackend.productionAccountEntryClosed,
              let client = try? CosignBackend.client else { return }
        for await (event, _) in client.auth.authStateChanges {
            guard !Task.isCancelled, event != .initialSession else { continue }
            // Email-link callbacks own their transition until their code
            // exchange finishes and the callback handler applies its result.
            guard !authCallbackInProgress else { continue }

            let session = client.auth.currentSession
            let identity = session.map(EmailAuthService.recoveryIdentity)
            let nextOwnerID = session?.user.id
            let previousOwnerID = accountOwnerID
            let wasRecovering = recoveryRequired
            let ownerChanged = nextOwnerID != accountOwnerID
            let visibleSessionEnded = nextOwnerID == nil && (authenticated || recoveryRequired)
            let failedCheckCanRetry = nextOwnerID != nil && accountCheckFailed
            let widgetSessionChanged = CreatorWidgetTimelineBridge.clearIfSessionChanged(to: identity)
            if restoreEmailRecovery(for: identity) {
                clearPendingExternalDestinationsIfOwnerChanged(from: previousOwnerID, to: nextOwnerID)
                continue
            }
            guard ownerChanged || visibleSessionEnded || failedCheckCanRetry || wasRecovering
                    || widgetSessionChanged else { continue }
            clearPendingExternalDestinationsIfOwnerChanged(
                from: previousOwnerID,
                to: nextOwnerID
            )
            authCallbackEpoch.beginCallback()
            accountOwnerID = nextOwnerID

            guard nextOwnerID != nil else {
                CreatorWidgetTimelineBridge.clear()
                authenticated = false
                accountCheckFailed = false
                checked = true
                continue
            }

            authenticated = false
            accountCheckFailed = false
            checked = false
            await checkAccount()
        }
    }

    private var savedRecoveryMarker: EmailRecoverySessionPolicy.Marker? {
        try? JSONDecoder().decode(EmailRecoverySessionPolicy.Marker.self, from: emailRecoveryMarkerData)
    }

    private func storeRecoveryMarker(_ marker: EmailRecoverySessionPolicy.Marker?) {
        emailRecoveryMarkerData = marker.flatMap { try? JSONEncoder().encode($0) } ?? Data()
    }

    @MainActor
    private func restoreEmailRecovery(for active: EmailRecoverySessionPolicy.Identity?) -> Bool {
        let previous = savedRecoveryMarker
        let resolved = EmailRecoverySessionPolicy.markerForActiveSession(previous, active: active)
        if previous != resolved { storeRecoveryMarker(resolved) }
        let identity: EmailRecoverySessionPolicy.Identity
        switch resolved {
        case .recovering(let expected)?:
            identity = expected
            recoveryInterrupted = false
        case .interrupted(let expected)?:
            identity = expected
            recoveryInterrupted = true
        case .exchanging?, nil:
            recoveryIdentity = nil
            recoveryInterrupted = false
            return false
        }
        if recoveryIdentity != identity { CreatorWidgetTimelineBridge.clear() }
        recoveryIdentity = identity
        accountOwnerID = identity.ownerID
        authenticated = false
        accountCheckFailed = false
        checked = true
        return true
    }

    @MainActor
    private func signOut() async {
        guard !signingOut else { return }
        signingOut = true
        defer { signingOut = false }
        do {
            try await EmailAuthService.signOut()
            clearPendingExternalDestinations()
            consumePendingReferralSignup()
            CreatorWidgetTimelineBridge.clear()
            accountOwnerID = nil
            authenticated = false
        } catch {
            alertTitle = "Couldn’t sign out"
            alertMessage = "Please try again."
            showingAlert = true
        }
    }

    @MainActor
    private func checkAppleCredential() async {
        guard !checkingAppleCredential, !signingOut, !authCallbackInProgress,
              !recoveryActionInProgress, !CosignBackend.productionAccountEntryClosed,
              let check = try? CosignBackend.appleCredentialCheck() else { return }
        checkingAppleCredential = true
        defer { checkingAppleCredential = false }

        let state = try? await ASAuthorizationAppleIDProvider().credentialState(forUserID: check.subject)
        guard !Task.isCancelled, state == .revoked,
              let token = try? CosignBackend.invalidateAppleSession(check) else { return }

        // Use the token returned by the atomic removal, even if another
        // account signs in while the old session is being ended on the server.
        Task {
            await NativePushRegistrationCoordinator.shared.retireInstallationAfterSessionRevocation(
                ownerID: check.identity.ownerID, accessToken: token
            )
            await CosignBackend.endInvalidatedAppleSession(accessToken: token)
        }
        guard EmailAuthService.activeRecoveryIdentity == nil, !authCallbackInProgress,
              !recoveryActionInProgress, !signingOut else { return }
        authCallbackEpoch.beginCallback()
        _ = restoreEmailRecovery(for: nil)
        clearPendingExternalDestinations()
        consumePendingReferralSignup()
        CreatorWidgetTimelineBridge.clear()
        accountOwnerID = nil
        authenticated = false
        accountCheckFailed = false
        checked = true
        alertTitle = "Apple sign-in access removed"
        alertMessage = "Cosign signed you out on this device."
        showingAlert = true
    }

    @MainActor
    private func signOutLocally() async {
        guard !signingOut else { return }
        signingOut = true
        defer { signingOut = false }
        do {
            let client = try CosignBackend.client
            try await NativePushRegistrationCoordinator.shared.performSignOut {
                do {
                    try await client.auth.signOut(scope: .local)
                } catch {
                    // The SDK removes this device's session before attempting
                    // the provider request. An offline response can still throw.
                    guard client.auth.currentSession == nil else { throw error }
                }
            }
            clearPendingExternalDestinations()
            consumePendingReferralSignup()
            CreatorWidgetTimelineBridge.clear()
            accountOwnerID = nil
            authenticated = false
            accountCheckFailed = false
            checked = true
        } catch {
            alertTitle = "Couldn’t sign out"
            alertMessage = "Please try again."
            showingAlert = true
        }
    }

    @MainActor
    private func handleEmailAuthURL(_ url: URL) async {
        guard !authCallbackInProgress, !recoveryActionInProgress,
              let disposition = NativeEmailAuthConfiguration.callbackDisposition(for: url) else { return }
        let callbackKind: NativeEmailAuthCallbackKind
        switch disposition {
        case let .enabled(kind):
            callbackKind = kind
        case let .disabled(kind):
            alertTitle = kind.disabledTitle
            alertMessage = kind.disabledMessage
            showingAlert = true
            return
        }
        let previousOwnerID = accountOwnerID
        authCallbackEpoch.beginCallback()
        let callbackEpoch = authCallbackEpoch.value
        authCallbackInProgress = true
        checked = false
        defer {
            if authCallbackEpoch.isCurrent(callbackEpoch) {
                authCallbackInProgress = false
            }
        }
        do {
            guard NativeAuthCallbackURL.emailCallbackPayloadDisposition(
                for: url,
                bundleIdentifier: Bundle.main.bundleIdentifier
            ) == .authorizationCode else {
                // Provider error links identify the failed auth flow, but must
                // never be handed to the SDK as if they carried a valid code.
                throw NativeEmailAuthCallbackError.providerRejected
            }
            if callbackKind == .recovery {
                let active = EmailAuthService.activeRecoveryIdentity
                let wasRecovering = restoreEmailRecovery(for: active) && !recoveryInterrupted
                storeRecoveryMarker(.exchanging(
                    previous: recoveryInterrupted ? nil : active, wasRecovering: wasRecovering
                ))
            }
            let session = try await CosignBackend.emailCallbackSession(url, kind: callbackKind)
            guard authCallbackEpoch.isCurrent(callbackEpoch) else { return }
            CreatorWidgetTimelineBridge.clearIfSessionChanged(to: EmailAuthService.recoveryIdentity(session))
            clearPendingExternalDestinationsIfOwnerChanged(
                from: previousOwnerID,
                to: session.user.id
            )
            accountOwnerID = session.user.id
            checked = true
            accountCheckFailed = false
            switch callbackKind {
            case .recovery:
                let identity = EmailAuthService.recoveryIdentity(session)
                storeRecoveryMarker(.recovering(identity))
                _ = restoreEmailRecovery(for: identity)
            case .signupConfirmation:
                storeRecoveryMarker(nil)
                recoveryIdentity = nil
                authenticated = true
            }
        } catch {
            guard authCallbackEpoch.isCurrent(callbackEpoch) else { return }
            let failureMessage = switch error as? NativeEmailAuthCallbackError {
            case .verifierMissing:
                "Open Cosign on the device where you requested this link, or request a new link here."
            case .requestInProgress:
                "Cosign is finishing another email action. Open this link again in a moment."
            default: callbackKind.failureMessage
            }
            if restoreEmailRecovery(for: EmailAuthService.activeRecoveryIdentity) {
                clearPendingExternalDestinationsIfOwnerChanged(from: previousOwnerID, to: accountOwnerID)
                alertTitle = callbackKind.failureTitle
                alertMessage = failureMessage
                showingAlert = true
                return
            }
            var localSessionAvailable = false
            var accountCheckSucceeded = false
            var localOwnerID: UUID?
            if let client = try? CosignBackend.client, client.auth.currentSession != nil {
                localSessionAvailable = true
                localOwnerID = client.auth.currentSession?.user.id
                do {
                    let user = try await client.auth.user()
                    accountCheckSucceeded = user.id == localOwnerID
                        && client.auth.currentSession?.user.id == localOwnerID
                } catch {
                    // Keep an existing session behind the retry state when
                    // its validity cannot be checked after a failed link.
                }
                localSessionAvailable = client.auth.currentSession != nil
            }
            guard authCallbackEpoch.isCurrent(callbackEpoch) else { return }
            clearPendingExternalDestinationsIfOwnerChanged(
                from: previousOwnerID,
                to: localOwnerID
            )
            switch NativeAuthCallbackFailureDisposition.resolve(
                localSessionAvailable: localSessionAvailable,
                accountCheckSucceeded: accountCheckSucceeded
            ) {
            case .signedOut:
                CreatorWidgetTimelineBridge.clear()
                accountOwnerID = nil
                authenticated = false
                accountCheckFailed = false
            case .authenticated:
                CreatorWidgetTimelineBridge.clearIfSessionChanged(to: EmailAuthService.activeRecoveryIdentity)
                accountOwnerID = localOwnerID
                authenticated = true
                accountCheckFailed = false
            case .retryAccountCheck:
                CreatorWidgetTimelineBridge.clear()
                accountOwnerID = localOwnerID
                authenticated = false
                accountCheckFailed = true
            }
            checked = true
            alertTitle = callbackKind.failureTitle
            alertMessage = failureMessage
            showingAlert = true
        }
    }

    @MainActor
    private func handleBrandWorkEmailVerification(token: String) async {
        guard !brandWorkEmailVerificationInProgress else { return }
        brandWorkEmailVerificationInProgress = true
        defer { brandWorkEmailVerificationInProgress = false }

        guard OnboardingDraftService.brandWorkEmailVerificationEnabled else {
            alertTitle = "Work-email verification unavailable"
            alertMessage = "This verification link can’t be used in this app version. Your setup is unchanged."
            showingAlert = true
            return
        }

        let callbackEpoch = authCallbackEpoch.value
        let ownerAtOpen = try? CosignBackend.client.auth.currentSession?.user.id
        let feedback: (title: String, message: String, refreshStatus: Bool)
        var verified = false
        do {
            try await OnboardingDraftService.consumeBrandWorkEmailVerification(token: token)
            verified = true
            let message = ownerAtOpen == nil
                ? "Sign in with the account that owns this Brand setup to continue."
                : "Return to the Brand setup that requested this link. Tap Refresh status if needed."
            feedback = ("Work email verified", message, true)
        } catch let error as BrandWorkEmailVerificationError {
            let title: String
            let refreshStatus: Bool
            switch error {
            case .invalidChallenge:
                title = "Verification link unavailable"
                refreshStatus = true
            case .unconfirmed, .alreadyVerified:
                title = "Check verification status"
                refreshStatus = true
            default:
                title = "Couldn’t verify this email"
                refreshStatus = false
            }
            let message = ownerAtOpen == nil && refreshStatus
                ? "Sign in with the account that owns this Brand setup to check its status."
                : error.localizedDescription
            feedback = (title, message, refreshStatus)
        } catch is CancellationError {
            return
        } catch {
            feedback = ("Couldn’t verify this email", "Work-email verification is temporarily unavailable. Try again later.", false)
        }
        guard !Task.isCancelled, authCallbackEpoch.isCurrent(callbackEpoch),
              (try? CosignBackend.client.auth.currentSession?.user.id) == ownerAtOpen else { return }
        if feedback.refreshStatus, let ownerAtOpen {
            brandWorkEmailStatusRefresh = BrandWorkEmailStatusRefresh(ownerID: ownerAtOpen)
        }
        if verified && ownerAtOpen == nil { introCompleted = true }
        alertTitle = feedback.title
        alertMessage = feedback.message
        showingAlert = true
    }
}

private struct OnboardingIntroView: View {
    let onContinue: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var logoVisible = false

    private var dark: Bool { colorScheme == .dark }
    private var canvas: Color { dark ? CosignTheme.darkCanvas : CosignTheme.canvas }
    private var ink: Color { dark ? CosignTheme.darkInk : CosignTheme.ink }
    private var muted: Color { dark ? CosignTheme.darkMuted : CosignTheme.muted }
    private var accent: Color { dark ? CosignTheme.darkAppearanceAccent : CosignTheme.appearanceAccent }

    var body: some View {
        ZStack {
            CosignOnboardingBackground(isDark: dark)

            GeometryReader { geometry in
                let horizontalInset: CGFloat = 22
                let compact = geometry.size.height < 720
                let controlsHeight: CGFloat = compact ? 112 : 116
                let contentTopInset: CGFloat = compact ? 24 : 34
                let contentHeight = max(
                    geometry.size.height - controlsHeight - contentTopInset,
                    compact ? 392 : 448
                )

                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        HStack {
                            Spacer(minLength: 0)
                            CosignCenteredWordmark(isDark: dark, width: 120)
                                .accessibilityHidden(true)
                            Spacer(minLength: 0)
                        }
                        .padding(.bottom, compact ? 18 : 24)

                        CosignWelcomeHeroArtwork(isDark: dark, compact: compact)
                            .frame(maxWidth: .infinity)
                            .frame(height: compact ? 132 : 164)
                            .scaleEffect(reduceMotion || logoVisible ? 1 : 0.96)
                            .opacity(logoVisible ? 1 : 0)
                            .animation(
                                reduceMotion ? nil : .spring(response: 0.58, dampingFraction: 0.84),
                                value: logoVisible
                            )
                            .padding(.bottom, compact ? 10 : 16)
                            .accessibilityHidden(true)

                        VStack(alignment: .center, spacing: 0) {
                            Text("Creator partnerships")
                                .font(.system(.largeTitle, design: .rounded, weight: .bold))
                                .tracking(-1.15)
                                .foregroundStyle(ink)
                                .multilineTextAlignment(.center)
                                .frame(maxWidth: .infinity)
                                .fixedSize(horizontal: false, vertical: true)
                                .accessibilityAddTraits(.isHeader)

                            Text("Campaign briefs, conversations, and deliverables for creators and brands.")
                                .font(.body)
                                .foregroundStyle(muted)
                                .multilineTextAlignment(.center)
                                .frame(maxWidth: 340)
                                .fixedSize(horizontal: false, vertical: true)
                                .padding(.top, 9)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.bottom, 12)
                    }
                    .padding(.horizontal, horizontalInset)
                    .frame(maxWidth: 420, minHeight: contentHeight, alignment: .center)
                    .padding(.top, contentTopInset)
                    .frame(maxWidth: .infinity)
                }
                .scrollIndicators(.hidden)
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    onboardingControls
                        .padding(.horizontal, horizontalInset)
                        .padding(.top, 8)
                        .frame(maxWidth: 420)
                        .frame(maxWidth: .infinity)
                        .cosignStickyActionBarSurface(isDark: dark)
                }
            }
        }
        .onAppear { logoVisible = true }
    }

    private var onboardingControls: some View {
        Button(action: onContinue) {
            HStack(spacing: 10) {
                Spacer(minLength: 0)
                Text("Continue")
                    .font(.headline.weight(.semibold))
                Image(systemName: "arrow.right")
                    .font(.subheadline.weight(.semibold))
                    .accessibilityHidden(true)
                Spacer(minLength: 0)
            }
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity, minHeight: 56)
            .background(
                LinearGradient(
                    colors: [CosignTheme.purple, accent],
                    startPoint: .leading,
                    endPoint: .trailing
                ),
                in: Capsule()
            )
            .overlay(Capsule().strokeBorder(Color.white.opacity(0.34), lineWidth: 1))
            .shadow(color: CosignTheme.purple.opacity(dark ? 0.22 : 0.2), radius: 18, y: 7)
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 22)
        .padding(.top, 12)
        .padding(.bottom, 24)
    }
}

private struct CosignWelcomeHeroArtwork: View {
    let isDark: Bool
    let compact: Bool

    private var tint: Color { isDark ? CosignTheme.darkAppearanceAccent : CosignTheme.purple }

    var body: some View {
        GeometryReader { geometry in
            let markSize: CGFloat = compact ? 78 : 92
            let shape = RoundedRectangle(cornerRadius: compact ? 24 : 28, style: .continuous)
            let ringWidth = min(geometry.size.width * 0.72, 310)

            ZStack {
                Circle()
                    .fill(
                        RadialGradient(
                            colors: [tint.opacity(isDark ? 0.2 : 0.15), .clear],
                            center: .center,
                            startRadius: 6,
                            endRadius: markSize * 1.15
                        )
                    )
                    .frame(width: markSize * 2.7, height: markSize * 2.1)
                    .blur(radius: 20)

                Ellipse()
                    .stroke(
                        LinearGradient(
                            colors: [tint.opacity(0.08), tint.opacity(0.58), tint.opacity(0.12)],
                            startPoint: .leading,
                            endPoint: .trailing
                        ),
                        lineWidth: 1.2
                    )
                    .frame(width: ringWidth, height: markSize * 0.72)
                    .rotationEffect(.degrees(-13))

                Ellipse()
                    .stroke(
                        LinearGradient(
                            colors: [.white.opacity(0.12), tint.opacity(0.38), .white.opacity(0.32)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: 1
                    )
                    .frame(width: ringWidth * 0.94, height: markSize * 0.58)
                    .rotationEffect(.degrees(15))

                CosignMarkArtwork(size: compact ? 38 : 44)
                    .frame(width: markSize, height: markSize)
                    .background { glassSurface(shape) }
                    .overlay(shape.strokeBorder(.white.opacity(isDark ? 0.4 : 0.82), lineWidth: 1))
                    .shadow(color: tint.opacity(0.22), radius: 18, y: 8)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    @ViewBuilder
    private func glassSurface(_ shape: RoundedRectangle) -> some View {
        if isDark {
            if #available(iOS 26.0, *) {
                shape.glassEffect(.regular.tint(tint.opacity(0.14)), in: shape)
            } else {
                shape.fill(.ultraThinMaterial)
                    .overlay(shape.fill(CosignTheme.darkSurface.opacity(0.56)))
            }
        } else {
            shape.fill(CosignTheme.contentGlassWash)
        }
    }
}
