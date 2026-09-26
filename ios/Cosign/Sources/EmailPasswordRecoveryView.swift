import SwiftUI

struct EmailPasswordRecoveryView: View {
    let onCompleted: () -> Void
    let onCancelled: () -> Void

    @Environment(\.colorScheme) private var colorScheme

    @State private var password = ""
    @State private var confirmation = ""
    @State private var busy = false
    @State private var errorMessage: String?

    private var isDark: Bool { colorScheme == .dark }
    private var canvas: Color { isDark ? CosignTheme.darkCanvas : CosignTheme.canvas }
    private var ink: Color { isDark ? CosignTheme.darkInk : CosignTheme.ink }
    private var muted: Color { isDark ? CosignTheme.darkMuted : CosignTheme.muted }

    var body: some View {
        ZStack {
            canvas.ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    CosignMarkArtwork(size: 116)
                        .padding(17)
                        .background(.white, in: RoundedRectangle(cornerRadius: 32))
                        .shadow(color: CosignTheme.purple.opacity(0.14), radius: 34, y: 18)
                        .accessibilityLabel("Cosign")
                        .frame(maxWidth: .infinity, alignment: .center)

                    Text("Choose a new password.")
                        .font(.largeTitle.weight(.bold))
                        .tracking(-1.2)
                        .foregroundStyle(ink)
                        .padding(.top, 35)
                        .accessibilityAddTraits(.isHeader)

                    Text("Use at least 8 characters. Your password is changed only after Cosign confirms the recovery session.")
                        .font(.body)
                        .foregroundStyle(muted)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 14)
                        .padding(.bottom, 30)

                    Text("New password").font(.subheadline.weight(.semibold))
                    SecureField("New password", text: $password)
                        .textContentType(.newPassword)
                        .disabled(busy)
                        .authField(isDark: isDark)

                    Text("Confirm new password")
                        .font(.subheadline.weight(.semibold))
                        .padding(.top, 13)
                    SecureField("Confirm new password", text: $confirmation)
                        .textContentType(.newPassword)
                        .disabled(busy)
                        .authField(isDark: isDark)

                    if let errorMessage {
                        Text(errorMessage)
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(isDark ? CosignTheme.darkErrorInk : CosignTheme.errorInk)
                            .accessibilityAddTraits(.updatesFrequently)
                            .padding(.top, 12)
                    }

                    authPill(busy ? "Saving…" : "Save new password", isPrimary: true) {
                        Task { await savePassword() }
                    }
                    .disabled(busy)
                    .padding(.top, 18)

                    Button(busy ? "Signing out…" : "Return to sign in") {
                        Task { await cancelRecovery() }
                    }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(isDark ? CosignTheme.darkAppearanceAccent : CosignTheme.appearanceAccent)
                    .frame(maxWidth: .infinity, minHeight: 48)
                    .disabled(busy)
                    .padding(.top, 8)
                }
                .frame(maxWidth: 420, alignment: .leading)
                .padding(.horizontal, 28)
                .padding(.top, 54)
                .padding(.bottom, 30)
                .frame(maxWidth: .infinity)
            }
            .scrollIndicators(.hidden)
        }
        .onChange(of: password) { _, _ in errorMessage = nil }
        .onChange(of: confirmation) { _, _ in errorMessage = nil }
    }

    private func authPill(_ title: String, isPrimary: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .frame(maxWidth: .infinity, minHeight: 54)
                .foregroundStyle(isPrimary ? (isDark ? CosignTheme.darkCanvas : .white) : ink)
                .background(
                    isPrimary
                        ? (isDark ? CosignTheme.darkAppearanceAccent : CosignTheme.purple)
                        : (isDark ? CosignTheme.darkSurface : .white),
                    in: Capsule()
                )
                .overlay(Capsule().stroke(isDark ? CosignTheme.darkBorder : Color.black.opacity(0.08), lineWidth: 1))
        }
        .buttonStyle(.plain)
    }

    @MainActor
    private func savePassword() async {
        guard !busy else { return }
        guard password.count >= 8 else {
            errorMessage = "Use a password with at least 8 characters."
            return
        }
        guard password == confirmation else {
            errorMessage = "The passwords do not match."
            return
        }

        busy = true
        errorMessage = nil
        defer { busy = false }
        do {
            try await EmailAuthService.updateRecoveredPassword(password)
            password = ""
            confirmation = ""
            onCompleted()
        } catch {
            errorMessage = "Your password could not be updated. The reset link may have expired; request a new one and try again."
        }
    }

    @MainActor
    private func cancelRecovery() async {
        guard !busy else { return }
        busy = true
        errorMessage = nil
        defer { busy = false }
        do {
            try await EmailAuthService.signOutRecoverySession()
            onCancelled()
        } catch {
            errorMessage = "We couldn’t close the recovery session. Please try again."
        }
    }
}
