import SwiftUI

struct EmailPasswordRecoveryView: View {
    private enum FocusedField: Hashable {
        case password
        case confirmation
    }

    let expectedRecovery: EmailRecoverySessionPolicy.Identity
    let isInterrupted: Bool
    @Binding var busy: Bool
    let onCompleted: () -> Void
    let onCancelled: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    @State private var password = ""
    @State private var confirmation = ""
    @State private var errorMessage: String?
    @FocusState private var focusedField: FocusedField?

    private var isDark: Bool { colorScheme == .dark }
    private var ink: Color { isDark ? CosignTheme.darkInk : CosignTheme.ink }

    var body: some View {
        ZStack {
            CosignOnboardingBackground(isDark: isDark)
            GeometryReader { geometry in
                let horizontalInset: CGFloat = geometry.size.width < 390 ? 16 : CosignTheme.mobileContentInset
                ScrollView {
                    VStack(spacing: 0) {
                        CosignCenteredWordmark(isDark: isDark, width: 120)
                            .padding(.bottom, dynamicTypeSize.isAccessibilitySize ? 16 : 22)

                        VStack(alignment: .leading, spacing: 15) {
                            VStack(spacing: 6) {
                                Text(isInterrupted ? "Recovery was interrupted" : "Set a new password")
                                    .font(.title2.weight(.bold))
                                    .foregroundStyle(ink)
                                    .multilineTextAlignment(.center)
                                    .fixedSize(horizontal: false, vertical: true)
                                    .frame(maxWidth: .infinity)
                                    .accessibilityAddTraits(.isHeader)
                                Text(isInterrupted
                                    ? "Return to sign in and request a new password reset link."
                                    : "Use at least 8 characters.")
                                    .font(.subheadline)
                                    .foregroundStyle(isDark ? CosignTheme.darkMuted : CosignTheme.muted)
                                    .multilineTextAlignment(.center)
                                    .fixedSize(horizontal: false, vertical: true)
                                    .frame(maxWidth: .infinity)
                            }

                            if !isInterrupted {
                                passwordFields
                            }
                            VStack(alignment: .leading, spacing: 9) {
                                if let errorMessage {
                                    Text(errorMessage)
                                        .font(.footnote.weight(.semibold))
                                        .foregroundStyle(isDark ? CosignTheme.darkErrorInk : CosignTheme.errorInk)
                                        .fixedSize(horizontal: false, vertical: true)
                                        .accessibilityAddTraits(.updatesFrequently)
                                        .accessibilityIdentifier("recoveryPasswordErrorMessage")
                                        .padding(.top, 3)
                                }

                                if !isInterrupted {
                                    authPill(busy ? "Saving…" : "Save password", isPrimary: true, isLoading: busy) {
                                        Task { await savePassword() }
                                    }
                                    .disabled(busy)
                                    .accessibilityIdentifier("recoverySavePasswordButton")
                                    .padding(.top, 5)
                                }

                                Button(busy ? "Ending recovery…" : "Return to sign in") {
                                    Task { await cancelRecovery() }
                                }
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(isDark ? CosignTheme.darkAppearanceAccent : CosignTheme.appearanceAccent)
                                .frame(maxWidth: .infinity, minHeight: 48)
                                .disabled(busy)
                                .accessibilityIdentifier("recoveryCancelButton")
                                .accessibilityHint("Ends the recovery session and returns to sign in.")
                            }
                        }
                        .frame(maxWidth: .infinity)
                        .onboardingPanel(
                            isDark: isDark,
                            padding: dynamicTypeSize.isAccessibilitySize ? 16 : 20,
                            cornerRadius: CosignTheme.featuredRadius,
                            emphasized: true
                        )
                        .frame(maxWidth: 420)
                    }
                    .frame(maxWidth: .infinity, minHeight: geometry.size.height, alignment: .center)
                    .padding(.horizontal, horizontalInset)
                    .padding(.vertical, dynamicTypeSize.isAccessibilitySize ? 16 : 24)
                }
                .scrollIndicators(.hidden)
                .scrollDismissesKeyboard(.interactively)
                .scrollBounceBehavior(.basedOnSize)
            }
        }
        .onChange(of: password) { _, _ in errorMessage = nil }
        .onChange(of: confirmation) { _, _ in errorMessage = nil }
        .accessibilityIdentifier("emailPasswordRecoveryScreen")
    }

    private var passwordFields: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text("New password").font(.subheadline.weight(.semibold))
            SecureField("", text: $password)
                .textContentType(.newPassword)
                .submitLabel(.next)
                .focused($focusedField, equals: .password)
                .onSubmit { focusedField = .confirmation }
                .disabled(busy)
                .authField(isDark: isDark)
                .accessibilityLabel("New password")
                .accessibilityHint("Use at least 8 characters.")
                .accessibilityIdentifier("recoveryPasswordField")

            Text("Confirm new password")
                .font(.subheadline.weight(.semibold))
                .padding(.top, 5)
            SecureField("", text: $confirmation)
                .textContentType(.newPassword)
                .submitLabel(.done)
                .focused($focusedField, equals: .confirmation)
                .onSubmit { Task { await savePassword() } }
                .disabled(busy)
                .authField(isDark: isDark)
                .accessibilityLabel("Confirm new password")
                .accessibilityHint("Enter the same password again.")
                .accessibilityIdentifier("recoveryPasswordConfirmationField")
        }
    }

    private func authPill(
        _ title: String, isPrimary: Bool = false, isLoading: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 9) {
                if isLoading {
                    ProgressView()
                        .tint(isPrimary ? (isDark ? CosignTheme.darkCanvas : .white) : ink)
                        .accessibilityHidden(true)
                }
                Text(title).font(.subheadline.weight(.semibold))
            }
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
        .accessibilityAddTraits(isLoading ? .updatesFrequently : [])
    }

    @MainActor
    private func savePassword() async {
        guard !busy, !isInterrupted else { return }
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
            try await EmailAuthService.updateRecoveredPassword(password, expectedRecovery: expectedRecovery)
            password = ""
            confirmation = ""
            focusedField = nil
            onCompleted()
        } catch {
            errorMessage = NativeAuthErrorMessages.recoveredPasswordUpdate(error)
        }
    }

    @MainActor
    private func cancelRecovery() async {
        guard !busy else { return }
        busy = true
        errorMessage = nil
        defer { busy = false }
        do {
            try await EmailAuthService.signOutRecoverySession(expectedRecovery: expectedRecovery)
            focusedField = nil
            onCancelled()
        } catch {
            errorMessage = "Couldn’t end recovery. Try again."
        }
    }
}
