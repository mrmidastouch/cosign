import SwiftUI

@main
struct CosignApp: App {
    var body: some Scene {
        WindowGroup {
            if Bundle.main.object(forInfoDictionaryKey: "COSIGN_ENABLE_ONBOARDING_PREVIEW") as? String == "YES" {
                OnboardingPreviewGateView()
            } else {
                FoundationView()
                    .preferredColorScheme(.light)
            }
        }
    }
}

private struct OnboardingPreviewGateView: View {
    @State private var checked = false
    @State private var authenticated = false
    @State private var recoveryRequired = false
    @State private var showingSignOutConfirmation = false
    @State private var signingOut = false
    @State private var showingAlert = false
    @State private var alertTitle = ""
    @State private var alertMessage = ""

    var body: some View {
        Group {
            if recoveryRequired {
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
                    .background(CosignTheme.canvas)
            } else if authenticated {
                AuthenticatedWorkspaceRouterView()
                    .overlay(alignment: .topTrailing) {
                        Button(signingOut ? "Signing out…" : "Sign out") {
                            showingSignOutConfirmation = true
                        }
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(CosignTheme.ink)
                        .frame(minHeight: 44)
                        .padding(.horizontal, 15)
                        .background(.white.opacity(0.95), in: Capsule())
                        .disabled(signingOut)
                        .padding(.trailing, 12)
                        .padding(.top, 8)
                    }
            } else if Bundle.main.object(forInfoDictionaryKey: "COSIGN_ENABLE_EMAIL_AUTH_PREVIEW") as? String == "YES" {
                EmailAuthPreviewView { authenticated = true }
            } else {
                FoundationView()
                    .preferredColorScheme(.light)
            }
        }
        .confirmationDialog("Sign out?", isPresented: $showingSignOutConfirmation) {
            Button("Sign out", role: .destructive) { Task { await signOut() } }
        } message: {
            Text("Changes not yet saved on this screen may be lost.")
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
            if recoveryRequired {
                checked = true
                return
            }
            do {
                _ = try await CosignBackend.client.auth.user()
                authenticated = true
            } catch {
                authenticated = false
            }
            checked = true
        }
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

private struct FoundationView: View {
    var body: some View {
        ZStack {
            CosignTheme.canvas.ignoresSafeArea()

            GeometryReader { geometry in
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        Spacer(minLength: 72)

                        Image("CosignMark")
                            .resizable()
                            .scaledToFit()
                            .frame(width: 84, height: 84)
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

                        Text("Get cosigned.")
                            .font(.largeTitle.weight(.bold))
                            .tracking(-1.2)
                            .foregroundStyle(CosignTheme.ink)
                            .padding(.top, 34)

                        Text("A shared place for creator and brand work is on its way.")
                            .font(.body)
                            .foregroundStyle(CosignTheme.muted)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.top, 12)

                        Spacer(minLength: 96)

                        Text("Account access is being prepared.")
                            .font(.footnote)
                            .foregroundStyle(CosignTheme.muted)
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
