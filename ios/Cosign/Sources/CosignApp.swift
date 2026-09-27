import SwiftUI

@main
struct CosignApp: App {
    init() {
#if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-cosign.resetIntroForUITests") {
            UserDefaults.standard.removeObject(forKey: "cosign.onboardingIntro.completed.v1")
        }
#endif
    }

    var body: some Scene {
        WindowGroup {
            if Bundle.main.object(forInfoDictionaryKey: "COSIGN_ENABLE_ONBOARDING_PREVIEW") as? String == "YES" {
                OnboardingPreviewGateView()
            } else {
                FoundationView()
            }
        }
    }
}

private struct OnboardingPreviewGateView: View {
    @Environment(\.colorScheme) private var colorScheme
    @AppStorage("cosign.onboardingIntro.completed.v1") private var introCompleted = false
    @State private var checked = false
    @State private var authenticated = false
    @State private var accountCheckFailed = false
    @State private var showingProductPreview: Bool = {
        let previewEnabled = Bundle.main.object(
            forInfoDictionaryKey: "COSIGN_ENABLE_ACCOUNTLESS_DEMO_PREVIEW"
        ) as? String == "YES"
        return previewEnabled && ProcessInfo.processInfo.arguments
            .contains("-cosign.startInProductPreview")
    }()
    @State private var recoveryRequired = false
    @State private var showingSignOutConfirmation = false
    @State private var showingLocalSignOutConfirmation = false
    @State private var signingOut = false
    @State private var showingAlert = false
    @State private var alertTitle = ""
    @State private var alertMessage = ""

    private var dark: Bool { colorScheme == .dark }
    private var ink: Color { dark ? CosignTheme.darkInk : CosignTheme.ink }
    private var surface: Color { dark ? CosignTheme.darkSurface : .white.opacity(0.95) }
    private var accountlessDemoPreviewAvailable: Bool {
        Bundle.main.object(forInfoDictionaryKey: "COSIGN_ENABLE_ACCOUNTLESS_DEMO_PREVIEW") as? String == "YES"
    }

    var body: some View {
        Group {
            if showingProductPreview {
                CosignProductPreviewView(onExit: { showingProductPreview = false })
            } else if recoveryRequired {
                EmailPasswordRecoveryView(onCompleted: {
                    recoveryRequired = false
                    checked = true
                    authenticated = true
                }, onCancelled: {
                    recoveryRequired = false
                    checked = true
                    authenticated = false
                })
            } else if !checked {
                ProgressView("Checking your account…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(dark ? CosignTheme.darkCanvas : CosignTheme.canvas)
            } else if accountCheckFailed {
                VStack(spacing: 16) {
                    Text("We couldn’t check your account.")
                        .font(.title2.weight(.bold))
                        .foregroundStyle(ink)
                        .multilineTextAlignment(.center)
                        .accessibilityAddTraits(.isHeader)
                    Text("Check your connection and try again. Your setup has not been restarted.")
                        .font(.subheadline)
                        .foregroundStyle(dark ? CosignTheme.darkMuted : CosignTheme.muted)
                        .multilineTextAlignment(.center)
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
                .frame(maxWidth: 340)
                .padding(28)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(dark ? CosignTheme.darkCanvas : CosignTheme.canvas)
            } else if authenticated {
                AuthenticatedWorkspaceRouterView()
                    .overlay(alignment: .topTrailing) {
                        Button(signingOut ? "Signing out…" : "Sign out") {
                            showingSignOutConfirmation = true
                        }
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(ink)
                        .frame(minHeight: 44)
                        .padding(.horizontal, 15)
                        .background(surface, in: Capsule())
                        .overlay(Capsule().stroke(dark ? CosignTheme.darkBorder : CosignTheme.lavenderWash, lineWidth: 1))
                        .disabled(signingOut)
                        .padding(.trailing, 12)
                        .padding(.top, 8)
                    }
            } else if Bundle.main.object(forInfoDictionaryKey: "COSIGN_ENABLE_EMAIL_AUTH_PREVIEW") as? String == "YES" {
                if introCompleted {
                    EmailAuthPreviewView(
                        accountlessDemoPreviewAvailable: accountlessDemoPreviewAvailable,
                        onAuthenticated: { authenticated = true },
                        onShowProductPreview: { showingProductPreview = true }
                    )
                } else {
                    OnboardingIntroView(
                        accountlessDemoPreviewAvailable: accountlessDemoPreviewAvailable,
                        onContinue: { introCompleted = true },
                        onShowProductPreview: {
                            introCompleted = true
                            showingProductPreview = true
                        }
                    )
                }
            } else {
                FoundationView()
            }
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
            Text("Use this if you need to sign in with another account. Saved setup stays on your account.")
        }
        .alert(alertTitle, isPresented: $showingAlert) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(alertMessage)
        }
        .onOpenURL { url in
            Task { await handleEmailAuthURL(url) }
        }
        .task {
            guard !checked else { return }
            await checkAccount()
        }
    }

    @MainActor
    private func checkAccount() async {
        if recoveryRequired {
            checked = true
            return
        }
        checked = false
        do {
            let client = try CosignBackend.client
            // A missing local session is a signed-out visit. A failed network
            // check while one exists must not restart the welcome flow.
            guard client.auth.currentSession != nil else {
                authenticated = false
                accountCheckFailed = false
                checked = true
                return
            }
            _ = try await client.auth.user()
            authenticated = true
            accountCheckFailed = false
        } catch is CosignBackend.ConfigurationError {
            // The unsigned Demo can intentionally omit the native backend.
            // There is no configured client/session to verify in that build,
            // so keep the signed-out intro and read-only preview accessible.
            authenticated = false
            accountCheckFailed = false
        } catch {
            authenticated = false
            accountCheckFailed = true
        }
        checked = true
    }

    @MainActor
    private func signOut() async {
        guard !signingOut else { return }
        signingOut = true
        defer { signingOut = false }
        do {
            try await EmailAuthService.signOut()
            authenticated = false
        } catch {
            alertTitle = "Couldn’t sign out"
            alertMessage = "Please try again."
            showingAlert = true
        }
    }

    @MainActor
    private func signOutLocally() async {
        guard !signingOut else { return }
        signingOut = true
        defer { signingOut = false }
        do {
            let client = try CosignBackend.client
            do {
                try await client.auth.signOut(scope: .local)
            } catch {
                // The SDK removes this device's session before attempting the
                // provider request. An offline response can still throw.
                guard client.auth.currentSession == nil else { throw error }
            }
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
        guard let callbackKind = NativeEmailAuthConfiguration.callbackKind(for: url) else { return }
        do {
            _ = try await CosignBackend.client.auth.session(from: url)
            checked = true
            switch callbackKind {
            case .recovery:
                authenticated = false
                recoveryRequired = true
            case .signupConfirmation:
                recoveryRequired = false
                authenticated = true
            }
        } catch {
            recoveryRequired = false
            checked = true
            alertTitle = callbackKind == .recovery
                ? "Reset link unavailable"
                : "Confirmation link unavailable"
            alertMessage = callbackKind == .recovery
                ? "This reset link is invalid or expired. Return to sign in and request a new one."
                : "This confirmation link is invalid or expired. Return to sign in and request a new one."
            showingAlert = true
        }
    }
}

private struct OnboardingIntroView: View {
    private struct Slide {
        let eyebrow: String
        let title: String
        let description: String
    }

    private let slides = [
        Slide(
            eyebrow: "ONE SHARED WORKSPACE",
            title: "Creator and brand work, together.",
            description: "Keep campaign briefs, conversations, and deliverables in one shared place."
        ),
        Slide(
            eyebrow: "MADE FOR BOTH SIDES",
            title: "Start with your role.",
            description: "Choose Creator or Brand to set up the workspace that fits how you work."
        ),
    ]

    let accountlessDemoPreviewAvailable: Bool
    let onContinue: () -> Void
    let onShowProductPreview: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AccessibilityFocusState private var titleAccessibilityFocused: Bool
    @State private var slideIndex = 0
    @State private var logoVisible = false

    private var dark: Bool { colorScheme == .dark }
    private var canvas: Color { dark ? CosignTheme.darkCanvas : CosignTheme.canvas }
    private var ink: Color { dark ? CosignTheme.darkInk : CosignTheme.ink }
    private var muted: Color { dark ? CosignTheme.darkMuted : CosignTheme.muted }
    private var accent: Color { dark ? CosignTheme.darkAppearanceAccent : CosignTheme.appearanceAccent }

    var body: some View {
        ZStack {
            canvas.ignoresSafeArea()

            GeometryReader { geometry in
                let compact = geometry.size.height < 720
                let controlsHeight: CGFloat = compact ? 176 : 180
                let contentHeight = max(
                    geometry.size.height - controlsHeight,
                    compact ? 392 : 448
                )

                ScrollView {
                    VStack(spacing: 0) {
                        VStack(alignment: .leading, spacing: 0) {
                            CosignMarkArtwork(size: compact ? 72 : 84)
                                .padding(compact ? 18 : 22)
                                .background(.white, in: RoundedRectangle(cornerRadius: compact ? 22 : 26))
                                .shadow(color: CosignTheme.purple.opacity(0.12), radius: 35, y: 18)
                                .scaleEffect(reduceMotion || logoVisible ? 1 : 0.94)
                                .opacity(logoVisible ? 1 : 0)
                                .animation(
                                    reduceMotion ? nil : .spring(response: 0.55, dampingFraction: 0.86),
                                    value: logoVisible
                                )
                                .accessibilityLabel("Cosign")
                                .frame(maxWidth: .infinity)

                            VStack(alignment: .center, spacing: 0) {
                                Text(slides[slideIndex].eyebrow)
                                    .font(.caption.weight(.bold))
                                    .tracking(dynamicTypeSize.isAccessibilitySize ? 0 : 1.2)
                                    .foregroundStyle(accent)
                                    .multilineTextAlignment(.center)
                                    .frame(maxWidth: .infinity)
                                    .fixedSize(horizontal: false, vertical: true)
                                Text(slides[slideIndex].title)
                                    .font(.largeTitle.weight(.bold))
                                    .tracking(-1.2)
                                    .foregroundStyle(ink)
                                    .multilineTextAlignment(.center)
                                    .frame(maxWidth: .infinity)
                                    .fixedSize(horizontal: false, vertical: true)
                                    .padding(.top, 9)
                                    .accessibilityAddTraits(.isHeader)
                                    .accessibilityFocused($titleAccessibilityFocused)

                                Text(slides[slideIndex].description)
                                    .font(.body)
                                    .foregroundStyle(muted)
                                    .multilineTextAlignment(.center)
                                    .frame(maxWidth: .infinity)
                                    .fixedSize(horizontal: false, vertical: true)
                                    .padding(.top, 10)

                                slideHighlights
                                    .frame(maxWidth: .infinity)
                                    .padding(.top, compact ? 16 : 22)

                                Text("Appearance follows your device. Change it anytime in Settings.")
                                    .font(.caption)
                                    .foregroundStyle(muted)
                                    .multilineTextAlignment(.center)
                                    .frame(maxWidth: .infinity)
                                    .fixedSize(horizontal: false, vertical: true)
                                    .padding(.top, compact ? 12 : 16)
                            }
                            .padding(.top, compact ? 24 : 30)
                        }
                        .frame(maxWidth: .infinity)
                        .frame(minHeight: contentHeight, alignment: .center)

                        VStack(alignment: .leading, spacing: 0) {
                            Text("Page \(slideIndex + 1) of \(slides.count)")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(muted)

                            ProgressView(value: Double(slideIndex + 1), total: Double(slides.count))
                                .tint(accent)
                                .accessibilityHidden(true)
                                .padding(.top, 8)

                            HStack {
                                if slideIndex > 0 {
                                    Button {
                                        advance(to: slideIndex - 1)
                                    } label: {
                                        Label("Back", systemImage: "arrow.left")
                                            .font(.subheadline.weight(.semibold))
                                            .frame(minWidth: 90, minHeight: 48)
                                            .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)
                                    .foregroundStyle(ink)
                                } else {
                                    Spacer(minLength: 0)
                                }

                                Spacer()

                                if slideIndex < slides.count - 1 {
                                    Button(action: onContinue) {
                                        Text("Skip introduction")
                                            .font(.subheadline.weight(.semibold))
                                            .foregroundStyle(muted)
                                            .frame(minWidth: 156, minHeight: 48)
                                            .contentShape(Rectangle())
                                    }
                                } else if accountlessDemoPreviewAvailable {
                                    Button(action: onShowProductPreview) {
                                        Text("Explore the app")
                                            .font(.subheadline.weight(.semibold))
                                            .foregroundStyle(accent)
                                            .frame(minWidth: 148, minHeight: 48)
                                            .contentShape(Rectangle())
                                    }
                                        .accessibilityHint("Opens a read-only Creator and Brand tour.")
                                }
                            }
                            .padding(.top, 14)

                            Button(action: continueToNext) {
                                Text(slideIndex == slides.count - 1 ? "Get started" : "Continue")
                                    .font(.headline.weight(.semibold))
                                    .foregroundStyle(dark ? CosignTheme.darkCanvas : .white)
                                    .frame(maxWidth: .infinity, minHeight: 54)
                                    .background(accent, in: Capsule())
                            }
                            .buttonStyle(.plain)
                            .padding(.top, 6)
                            .padding(.bottom, 24)
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .frame(maxWidth: 420, minHeight: geometry.size.height, alignment: .topLeading)
                    .padding(.horizontal, 28)
                    .frame(maxWidth: .infinity)
                }
                .scrollIndicators(.hidden)
            }
        }
        .onAppear { logoVisible = true }
    }

    @ViewBuilder
    private var slideHighlights: some View {
        if slideIndex == 0 {
            HStack(spacing: 10) {
                introHighlight("doc.text", title: "Briefs")
                introHighlight("bubble.left.and.bubble.right", title: "Chat")
                introHighlight("checkmark.seal", title: "Deliverables")
            }
        } else {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(spacing: 10) {
                    roleHighlight("Creator", detail: "Find brand work", symbol: "person.crop.circle")
                    roleHighlight("Brand", detail: "Build campaigns", symbol: "building.2")
                }
            } else {
                HStack(spacing: 12) {
                    roleHighlight("Creator", detail: "Find brand work", symbol: "person.crop.circle")
                    roleHighlight("Brand", detail: "Build campaigns", symbol: "building.2")
                }
            }
        }
    }

    private func introHighlight(_ symbol: String, title: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Image(systemName: symbol)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(accent)
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(ink)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, minHeight: 60, alignment: .leading)
        .padding(.horizontal, 12)
        .background(dark ? CosignTheme.darkSurface : .white.opacity(0.82), in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(
            dark ? CosignTheme.darkBorder.opacity(0.45) : CosignTheme.lavenderWash,
            lineWidth: 1
        ))
        .accessibilityElement(children: .combine)
    }

    private func roleHighlight(_ title: String, detail: String, symbol: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: symbol)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(accent)
                .frame(width: 34, height: 34)
                .background(dark ? CosignTheme.darkCanvas : CosignTheme.lavenderWash, in: RoundedRectangle(cornerRadius: 10))
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.subheadline.weight(.bold)).foregroundStyle(ink)
                Text(detail).font(.caption).foregroundStyle(muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, minHeight: 56, alignment: .leading)
        .padding(.horizontal, 11)
        .background(dark ? CosignTheme.darkSurface : .white.opacity(0.82), in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(
            dark ? CosignTheme.darkBorder.opacity(0.45) : CosignTheme.lavenderWash,
            lineWidth: 1
        ))
        .accessibilityElement(children: .combine)
    }

    private func continueToNext() {
        guard slideIndex < slides.count - 1 else {
            onContinue()
            return
        }
        advance(to: slideIndex + 1)
    }

    private func advance(to newIndex: Int) {
        guard slides.indices.contains(newIndex) else { return }
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) {
            slideIndex = newIndex
        }
        titleAccessibilityFocused = true
    }
}

private struct FoundationView: View {
    @Environment(\.colorScheme) private var colorScheme

    private var dark: Bool { colorScheme == .dark }
    private var canvas: Color { dark ? CosignTheme.darkCanvas : CosignTheme.canvas }
    private var ink: Color { dark ? CosignTheme.darkInk : CosignTheme.ink }
    private var muted: Color { dark ? CosignTheme.darkMuted : CosignTheme.muted }

    var body: some View {
        ZStack {
            canvas.ignoresSafeArea()

            GeometryReader { geometry in
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        Spacer(minLength: 72)

                        CosignMarkArtwork(size: 84)
                            .padding(22)
                            .background(.white, in: RoundedRectangle(cornerRadius: 26))
                            .shadow(color: CosignTheme.purple.opacity(0.12), radius: 35, y: 18)
                            .background {
                                Circle()
                                    .fill(CosignTheme.lavenderWash)
                                    .frame(width: 290, height: 290)
                                    .blur(radius: 54)
                            }
                            .accessibilityHidden(true)
                            .frame(maxWidth: .infinity)

                        Text("Get cosigned.")
                            .font(.largeTitle.weight(.bold))
                            .tracking(-1.2)
                            .foregroundStyle(ink)
                            .padding(.top, 34)

                        Text("A shared place for creator and brand work is on its way.")
                            .font(.body)
                            .foregroundStyle(muted)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.top, 12)

                        Spacer(minLength: 96)

                        Text("Account access is being prepared.")
                            .font(.footnote)
                            .foregroundStyle(muted)
                            .padding(.bottom, 28)
                    }
                    .frame(maxWidth: 420, minHeight: geometry.size.height, alignment: .leading)
                    .padding(.horizontal, 28)
                }
                .scrollIndicators(.hidden)
            }
        }
    }
}
