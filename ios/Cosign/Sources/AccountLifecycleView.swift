import SwiftUI

private struct AccountPolicyLink: Identifiable {
    let title: String
    let url: URL

    var id: String { title }
}

struct AccountLifecycleView: View {
    let appearance: CosignAppearance

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dismiss) private var dismiss
    @State private var passwordRecoveryInProgress = false
    @State private var passwordRecoveryFailed = false
    @State private var passwordRecoveryMessage: String?

    private var ink: Color { colorScheme == .dark ? CosignTheme.darkInk : CosignTheme.ink }
    private var muted: Color { colorScheme == .dark ? CosignTheme.darkMuted : CosignTheme.muted }
    private var surface: Color { colorScheme == .dark ? CosignTheme.darkSurface : .white }
    private var canvas: Color { colorScheme == .dark ? CosignTheme.darkCanvas : CosignTheme.canvas }
    private var errorInk: Color { colorScheme == .dark ? CosignTheme.darkErrorInk : CosignTheme.errorInk }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Button { dismiss() } label: {
                    Label("Back to settings", systemImage: "chevron.left")
                        .font(.subheadline.weight(.semibold)).frame(minHeight: 44)
                }
                .buttonStyle(.plain)
                .foregroundStyle(CosignTheme.purple)
                Text("Account and data")
                    .font(.largeTitle.weight(.bold))
                    .tracking(-1)
                    .foregroundStyle(ink)
                    .accessibilityAddTraits(.isHeader)

                passwordRecoveryCard
                statusCard(
                    title: "Account deletion",
                    status: "Not available",
                    detail: "There is no in-app deletion or request flow in this preview. Signing out ends your session; it does not delete your account or data."
                )
                statusCard(
                    title: "Data export",
                    status: "Not available",
                    detail: "Cosign does not currently provide a download of account or workspace data."
                )
                statusCard(
                    title: "Social accounts",
                    status: "Provider linking is not enabled",
                    detail: "A saved or displayed handle is not an authorization connection. Manage any direct provider authorization in that service’s own security settings."
                )

                VStack(alignment: .leading, spacing: 10) {
                    Text("Public policies")
                        .font(.headline)
                        .foregroundStyle(ink)
                    if let links = publicPolicyLinks {
                        ForEach(links) { item in
                            Link(destination: item.url) {
                                HStack {
                                    Text(item.title)
                                    Spacer()
                                    Image(systemName: "arrow.up.right")
                                        .accessibilityHidden(true)
                                }
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(ink)
                                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                                .contentShape(Rectangle())
                            }
                            .accessibilityHint("Opens Cosign’s pre-launch status page")
                        }
                    } else {
                        Text("Policy pages are not linked in this app build because a public website origin has not been configured.")
                            .font(.subheadline)
                            .foregroundStyle(muted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(18)
                .background(surface, in: RoundedRectangle(cornerRadius: 18))
            }
            .frame(maxWidth: 620, alignment: .leading)
            .frame(maxWidth: .infinity)
            .padding(18)
        }
        .background(canvas.ignoresSafeArea())
        .navigationTitle("Account")
        .navigationBarTitleDisplayMode(.inline)
        .preferredColorScheme(colorScheme(for: appearance))
    }

    private var passwordRecoveryCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Password and sign-in")
                .font(.headline)
                .foregroundStyle(ink)
            Text("Send a secure reset link to the email on your Cosign sign-in.")
                .font(.subheadline)
                .foregroundStyle(muted)
                .fixedSize(horizontal: false, vertical: true)
            Button {
                Task { await sendPasswordResetLink() }
            } label: {
                Text(passwordRecoveryInProgress ? "Sending reset link…" : "Send password reset link")
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(.borderedProminent)
            .tint(CosignTheme.purple)
            .disabled(!NativeEmailAuthConfiguration.recoveryEnabled || passwordRecoveryInProgress)
            .accessibilityIdentifier("settings-password-reset")
            .accessibilityHint("Sends a one-time password reset link to the email on your Cosign sign-in.")
            if !NativeEmailAuthConfiguration.recoveryEnabled {
                Text("Password recovery will be available after email callbacks are configured.")
                    .font(.footnote)
                    .foregroundStyle(muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let passwordRecoveryMessage {
                Text(passwordRecoveryMessage)
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(passwordRecoveryFailed ? errorInk : CosignTheme.purple)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("settings-password-reset-status")
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(surface, in: RoundedRectangle(cornerRadius: 18))
    }

    @MainActor
    private func sendPasswordResetLink() async {
        guard !passwordRecoveryInProgress,
              let redirectTo = NativeEmailAuthConfiguration.recoveryRedirectURL,
              NativeEmailAuthConfiguration.recoveryEnabled else { return }
        passwordRecoveryInProgress = true
        passwordRecoveryFailed = false
        passwordRecoveryMessage = nil
        defer { passwordRecoveryInProgress = false }
        do {
            try await EmailAuthService.requestCurrentUserPasswordRecovery(redirectTo: redirectTo)
            passwordRecoveryMessage = "If your sign-in email can receive a reset link, it’s on the way."
        } catch {
            passwordRecoveryFailed = true
            passwordRecoveryMessage = "We couldn’t send a reset link. Check your connection and try again."
        }
    }

    private func statusCard(title: String, status: String, detail: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(title).font(.headline).foregroundStyle(ink)
                Spacer(minLength: 12)
                Text(status).font(.caption.weight(.bold)).foregroundStyle(muted)
                    .multilineTextAlignment(.trailing)
            }
            Text(detail)
                .font(.subheadline)
                .foregroundStyle(muted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(surface, in: RoundedRectangle(cornerRadius: 18))
    }

    private var publicPolicyLinks: [AccountPolicyLink]? {
        guard let rawOrigin = Bundle.main.object(forInfoDictionaryKey: "COSIGN_SITE_ORIGIN") as? String,
              let components = URLComponents(string: rawOrigin.trimmingCharacters(in: .whitespacesAndNewlines)),
              components.scheme?.lowercased() == "https",
              components.host != nil,
              components.user == nil,
              components.password == nil,
              components.path.isEmpty || components.path == "/",
              components.query == nil,
              components.fragment == nil else { return nil }

        let paths: [(String, String)] = [
            ("Privacy status", "/privacy"),
            ("Terms status", "/terms"),
            ("Community status", "/community-guidelines"),
            ("Account deletion status", "/account-deletion"),
        ]
        return paths.compactMap { title, path in
            var routeComponents = components
            routeComponents.path = path
            guard let url = routeComponents.url else { return nil }
            return AccountPolicyLink(title: title, url: url)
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
