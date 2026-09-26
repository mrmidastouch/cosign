import SwiftUI

struct EmailPasswordRecoveryView: View {
    let onCompleted: () -> Void
    let onCancelled: () -> Void

    @State private var password = ""
    @State private var confirmation = ""
    @State private var busy = false
    @State private var errorMessage: String?

    var body: some View {
        ZStack {
            CosignTheme.canvas.ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Image("CosignMark")
                        .resizable()
                        .scaledToFit()
                        .frame(width: 116, height: 116)
                        .padding(17)
                        .background(.white, in: RoundedRectangle(cornerRadius: 32))
                        .shadow(color: CosignTheme.purple.opacity(0.14), radius: 34, y: 18)
                        .accessibilityLabel("Cosign")

                    Text("Choose a new password.")
                        .font(.largeTitle.weight(.bold))
                        .tracking(-1.2)
                        .foregroundStyle(CosignTheme.ink)
                        .padding(.top, 35)
                        .accessibilityAddTraits(.isHeader)

                    Text("Use at least 8 characters. Your password is changed only after Cosign confirms the recovery session.")
                        .font(.body)
                        .foregroundStyle(CosignTheme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 14)
                        .padding(.bottom, 30)

                    Text("New password").font(.subheadline.weight(.semibold))
                    SecureField("New password", text: $password)
                        .textContentType(.newPassword)
                        .disabled(busy)
                        .authField()

                    Text("Confirm new password")
                        .font(.subheadline.weight(.semibold))
                        .padding(.top, 13)
                    SecureField("Confirm new password", text: $confirmation)
                        .textContentType(.newPassword)
                        .disabled(busy)
                        .authField()

                    if let errorMessage {
                        Text(errorMessage)
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(.red)
                            .accessibilityAddTraits(.updatesFrequently)
                            .padding(.top, 12)
                    }

                    authPill(busy ? "Saving…" : "Save new password", dark: true) {
                        Task { await savePassword() }
                    }
                    .disabled(busy)
                    .padding(.top, 18)

                    Button(busy ? "Signing out…" : "Return to sign in") {
                        Task { await cancelRecovery() }
                    }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(CosignTheme.purple)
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
        .preferredColorScheme(.light)
        .onChange(of: password) { _, _ in errorMessage = nil }
        .onChange(of: confirmation) { _, _ in errorMessage = nil }
    }

    private func authPill(_ title: String, dark: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .frame(maxWidth: .infinity, minHeight: 54)
                .foregroundStyle(dark ? .white : CosignTheme.ink)
                .background(dark ? CosignTheme.ink : .white, in: Capsule())
                .overlay(Capsule().stroke(Color.black.opacity(dark ? 0 : 0.08), lineWidth: 1))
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
