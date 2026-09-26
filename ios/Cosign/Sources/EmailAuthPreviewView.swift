import SwiftUI

struct EmailAuthPreviewView: View {
    let onAuthenticated: () -> Void
    let onReplayIntroduction: () -> Void

    @Environment(\.colorScheme) private var colorScheme

    @State private var showingEmailForm = false
    @State private var showingSignupForm = false
    @State private var signupConfirmationSent = false
    @State private var email = ""
    @State private var password = ""
    @State private var passwordConfirmation = ""
    @State private var showingRecoveryRequest = false
    @State private var recoveryEmailSent = false
    @State private var busy = false
    @State private var errorMessage: String?

    private var isDark: Bool { colorScheme == .dark }
    private var canvas: Color { isDark ? CosignTheme.darkCanvas : CosignTheme.canvas }
    private var ink: Color { isDark ? CosignTheme.darkInk : CosignTheme.ink }
    private var muted: Color { isDark ? CosignTheme.darkMuted : CosignTheme.muted }
    private var surface: Color { isDark ? CosignTheme.darkSurface : .white }
    private var border: Color { isDark ? CosignTheme.darkBorder : CosignTheme.lavenderWash }
    private var errorInk: Color { isDark ? CosignTheme.darkErrorInk : CosignTheme.errorInk }

    var body: some View {
        Group {
            ZStack {
                canvas.ignoresSafeArea()
                GeometryReader { geometry in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 0) {
                            CosignMarkArtwork(size: 116)
                                .padding(17)
                                .background(.white, in: RoundedRectangle(cornerRadius: 32))
                                .shadow(color: CosignTheme.purple.opacity(0.14), radius: 34, y: 18)
                                .background {
                                    Circle()
                                        .fill(CosignTheme.lavenderWash)
                                        .frame(width: 290, height: 290)
                                        .blur(radius: 55)
                                }
                                .accessibilityLabel("Cosign")
                                .frame(maxWidth: .infinity, alignment: .center)

                            if showingEmailForm || showingRecoveryRequest || showingSignupForm {
                                CosignBackButton(title: "Back", isDark: isDark) {
                                    showingRecoveryRequest = false
                                    recoveryEmailSent = false
                                    showingSignupForm = false
                                    signupConfirmationSent = false
                                    showingEmailForm = false
                                    password = ""
                                    passwordConfirmation = ""
                                    errorMessage = nil
                                }
                                .disabled(busy)
                                .padding(.top, 24)
                            }

                            Text(screenTitle)
                                .font(.largeTitle.weight(.bold))
                                .tracking(-1.2)
                                .foregroundStyle(ink)
                                .padding(.top, showingEmailForm || showingRecoveryRequest || showingSignupForm ? 24 : 35)
                                .accessibilityAddTraits(.isHeader)

                            Text(recoveryIntro)
                                .font(.body)
                                .foregroundStyle(muted)
                                .fixedSize(horizontal: false, vertical: true)
                                .padding(.top, 14)
                                .padding(.bottom, 30)

                            if showingRecoveryRequest {
                                recoveryRequestForm
                            } else if showingSignupForm {
                                signupForm
                            } else if showingEmailForm {
                                emailForm
                            } else {
                                providerChoices
                            }

                            Text("Final Terms and Privacy policies are not published. Account deletion is not available in this preview.")
                                .font(.footnote)
                                .foregroundStyle(muted)
                                .frame(maxWidth: 360)
                                .frame(maxWidth: .infinity)
                                .multilineTextAlignment(.center)
                                .lineSpacing(4)
                                .fixedSize(horizontal: false, vertical: true)
                                .padding(.top, 24)
                                .padding(.bottom, 18)
                        }
                        .frame(maxWidth: 420, minHeight: geometry.size.height, alignment: .topLeading)
                        .padding(.horizontal, 28)
                        .padding(.top, 42)
                        .padding(.bottom, 48)
                        .frame(maxWidth: .infinity)
                    }
                    .scrollIndicators(.hidden)
                }
            }
        }
    }

    private var recoveryIntro: String {
        if showingSignupForm {
            if signupConfirmationSent {
                return "Open the confirmation link sent to \(email.trimmingCharacters(in: .whitespacesAndNewlines)) on this iPhone. After confirmation, Cosign will continue to Creator and Brand setup."
            }
            return "Create an account to start your Creator or Brand setup."
        }
        if showingRecoveryRequest {
            if recoveryEmailSent {
                return "If an account exists for \(email.trimmingCharacters(in: .whitespacesAndNewlines)), a password reset link will arrive. It may take a few minutes."
            }
            return "Enter your account email. The secure reset link will open Cosign to set a new password."
        }
        return showingEmailForm
            ? "Sign in to resume your saved Cosign setup."
            : "One place to connect creator and brand work, from the first brief to the final result."
    }

    private var screenTitle: String {
        if showingSignupForm {
            return signupConfirmationSent ? "Check your email." : "Create your account."
        }
        if showingRecoveryRequest {
            return recoveryEmailSent ? "Check your email." : "Reset your password."
        }
        return showingEmailForm ? "Welcome back." : "Get cosigned."
    }

    private var providerChoices: some View {
        VStack(spacing: 12) {
            authPill("Continue with Apple", dark: true, unavailable: true) {}
            authPill("Continue with Google", unavailable: true) {}
            authPill("Continue with email") { showingEmailForm = true }
            Text("Apple and Google sign-in are optional. They don’t give Cosign inbox access, and aren’t connected in this preview.")
                .font(.footnote)
                .foregroundStyle(muted)
                .multilineTextAlignment(.center)
                .padding(.top, 2)
            Button("Create an account") {
                showingEmailForm = false
                showingSignupForm = true
                signupConfirmationSent = false
                errorMessage = nil
            }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(isDark ? CosignTheme.darkAppearanceAccent : CosignTheme.purple)
            .frame(maxWidth: .infinity, minHeight: 44)
            Button("See the introduction") {
                onReplayIntroduction()
            }
            .font(.footnote.weight(.semibold))
            .foregroundStyle(muted)
            .frame(maxWidth: .infinity, minHeight: 44)
        }
    }

    private var emailForm: some View {
        VStack(alignment: .leading, spacing: 11) {
            Text("Email address").font(.subheadline.weight(.semibold))
            TextField("name@example.com", text: $email)
                .textContentType(.emailAddress)
                .keyboardType(.emailAddress)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .disabled(busy)
                .authField(isDark: isDark)

            Text("Password").font(.subheadline.weight(.semibold)).padding(.top, 7)
            SecureField("Password", text: $password)
                .textContentType(.password)
                .disabled(busy)
                .authField(isDark: isDark)

            if let errorMessage {
                Text(errorMessage)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(errorInk)
                    .accessibilityAddTraits(.updatesFrequently)
                    .padding(.top, 4)
            }
            authPill(busy ? "Signing in…" : "Sign in", dark: true) {
                Task { await signIn() }
            }
            .disabled(busy)
            .padding(.top, 9)

            if NativeEmailAuthConfiguration.recoveryEnabled {
                Button("Forgot password?") {
                    showingRecoveryRequest = true
                    recoveryEmailSent = false
                    errorMessage = nil
                }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(isDark ? CosignTheme.darkAppearanceAccent : CosignTheme.purple)
                .frame(maxWidth: .infinity, minHeight: 44)
                .disabled(busy)
            }

            if NativeEmailAuthConfiguration.signupEnabled {
                Button("Create an account") {
                    showingSignupForm = true
                    signupConfirmationSent = false
                    password = ""
                    passwordConfirmation = ""
                    errorMessage = nil
                }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(isDark ? CosignTheme.darkAppearanceAccent : CosignTheme.purple)
                .frame(maxWidth: .infinity, minHeight: 44)
                .disabled(busy)
            }
        }
        .onChange(of: email) { _, _ in errorMessage = nil }
        .onChange(of: password) { _, _ in errorMessage = nil }
    }

    private var recoveryRequestForm: some View {
        VStack(alignment: .leading, spacing: 11) {
            if !recoveryEmailSent {
                Text("Email address").font(.subheadline.weight(.semibold))
                TextField("name@example.com", text: $email)
                    .textContentType(.emailAddress)
                    .keyboardType(.emailAddress)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .disabled(busy)
                    .authField(isDark: isDark)

                if let errorMessage {
                    Text(errorMessage)
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(errorInk)
                        .accessibilityAddTraits(.updatesFrequently)
                        .padding(.top, 4)
                }
                authPill(busy ? "Sending…" : "Send reset link", dark: true) {
                    Task { await requestRecovery() }
                }
                .disabled(busy)
                .padding(.top, 9)
            } else {
                authPill("Return to sign in") {
                    showingRecoveryRequest = false
                    recoveryEmailSent = false
                    errorMessage = nil
                }
                .padding(.top, 9)
            }
        }
        .onChange(of: email) { _, _ in errorMessage = nil }
    }

    private var signupForm: some View {
        VStack(alignment: .leading, spacing: 11) {
            if !NativeEmailAuthConfiguration.signupEnabled {
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: "envelope.badge")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(isDark ? CosignTheme.darkAppearanceAccent : CosignTheme.purple)
                        .padding(.top, 2)
                    VStack(alignment: .leading, spacing: 7) {
                        Text("Email sign-up isn’t ready yet")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(ink)
                        Text("This build isn’t connected to working email confirmation yet, so it won’t create a new account. Existing accounts can still sign in.")
                            .font(.footnote)
                            .foregroundStyle(muted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(.leading, 14)
                .overlay(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 2)
                        .fill(isDark ? CosignTheme.darkAppearanceAccent : CosignTheme.purple)
                        .frame(width: 2)
                }
                .padding(.vertical, 8)
            } else if !signupConfirmationSent {
                Text("Email address").font(.subheadline.weight(.semibold))
                TextField("name@example.com", text: $email)
                    .textContentType(.emailAddress)
                    .keyboardType(.emailAddress)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .disabled(busy)
                    .authField(isDark: isDark)

                Text("Password").font(.subheadline.weight(.semibold)).padding(.top, 7)
                SecureField("At least 8 characters", text: $password)
                    .textContentType(.newPassword)
                    .disabled(busy)
                    .authField(isDark: isDark)

                Text("Confirm password").font(.subheadline.weight(.semibold)).padding(.top, 7)
                SecureField("Confirm password", text: $passwordConfirmation)
                    .textContentType(.newPassword)
                    .disabled(busy)
                    .authField(isDark: isDark)

                if let errorMessage {
                    Text(errorMessage)
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(errorInk)
                        .accessibilityAddTraits(.updatesFrequently)
                        .padding(.top, 4)
                }
                authPill(busy ? "Creating account…" : "Create account", dark: true) {
                    Task { await signUp() }
                }
                .disabled(busy)
                .padding(.top, 9)
            } else {
                authPill("Return to sign in") {
                    showingSignupForm = false
                    signupConfirmationSent = false
                    password = ""
                    passwordConfirmation = ""
                    errorMessage = nil
                }
                .padding(.top, 9)
            }

            if !signupConfirmationSent {
                Button("Already have an account? Sign in") {
                    showingSignupForm = false
                    showingEmailForm = true
                    password = ""
                    passwordConfirmation = ""
                    errorMessage = nil
                }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(isDark ? CosignTheme.darkAppearanceAccent : CosignTheme.purple)
                .frame(maxWidth: .infinity, minHeight: 44)
                .disabled(busy)
            }
        }
        .onChange(of: email) { _, _ in errorMessage = nil }
        .onChange(of: password) { _, _ in errorMessage = nil }
        .onChange(of: passwordConfirmation) { _, _ in errorMessage = nil }
    }

    private func authPill(_ title: String, dark: Bool = false, unavailable: Bool = false,
                         action: @escaping () -> Void) -> some View {
        let foreground: Color = unavailable
            ? (isDark
                ? (dark ? .white : CosignTheme.darkInk)
                : (dark ? Color(red: 0.82, green: 0.79, blue: 0.87) : muted))
            : (dark ? (isDark ? CosignTheme.darkCanvas : .white) : ink)
        let background: Color = unavailable
            ? (isDark ? (dark ? .black : CosignTheme.darkSurface) : (dark ? CosignTheme.ink : surface))
            : (dark ? (isDark ? CosignTheme.darkAppearanceAccent : CosignTheme.purple) : surface)

        return Button(action: action) {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .frame(maxWidth: .infinity, minHeight: 54)
                .foregroundStyle(foreground)
                .background(background, in: Capsule())
                .overlay(Capsule().stroke(dark && !unavailable ? .clear : border, lineWidth: 1))
        }
        .buttonStyle(AuthPillButtonStyle())
        .disabled(unavailable)
        .accessibilityHint(unavailable ? "This sign-in option is not configured yet." : "")
    }

    @MainActor
    private func signIn() async {
        guard !busy else { return }
        let address = email.trimmingCharacters(in: .whitespacesAndNewlines)
        guard address.range(of: #"^[^\s@]+@[^\s@]+\.[^\s@]+$"#, options: .regularExpression) != nil else {
            errorMessage = "Enter a valid email address."
            return
        }
        guard !password.isEmpty else {
            errorMessage = "Enter your password."
            return
        }

        busy = true
        errorMessage = nil
        defer { busy = false }
        do {
            let userID = try await EmailAuthService.signIn(email: address, password: password)
            let confirmed = try await CosignBackend.client.auth.user()
            guard confirmed.id == userID else { throw SignInConfirmationError.mismatch }
            password = ""
            onAuthenticated()
        } catch {
            errorMessage = "We couldn’t sign you in. Check your details and try again."
        }
}

private struct AuthPillButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed && isEnabled ? 0.88 : 1)
            .scaleEffect(configuration.isPressed && isEnabled ? 0.99 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

@MainActor
    private func requestRecovery() async {
        guard !busy else { return }
        let address = email.trimmingCharacters(in: .whitespacesAndNewlines)
        guard address.range(of: #"^[^\s@]+@[^\s@]+\.[^\s@]+$"#, options: .regularExpression) != nil else {
            errorMessage = "Enter a valid email address."
            return
        }
        guard NativeEmailAuthConfiguration.recoveryEnabled,
              let redirectTo = NativeEmailAuthConfiguration.recoveryRedirectURL else {
            errorMessage = "Password recovery is unavailable."
            return
        }

        busy = true
        errorMessage = nil
        defer { busy = false }
        do {
            try await EmailAuthService.requestPasswordRecovery(email: address, redirectTo: redirectTo)
            email = address
            recoveryEmailSent = true
        } catch {
            errorMessage = "We couldn’t send a reset link. Please try again."
        }
    }

    @MainActor
    private func signUp() async {
        guard !busy else { return }
        let address = email.trimmingCharacters(in: .whitespacesAndNewlines)
        guard address.range(of: #"^[^\s@]+@[^\s@]+\.[^\s@]+$"#, options: .regularExpression) != nil else {
            errorMessage = "Enter a valid email address."
            return
        }
        guard password.count >= 8 else {
            errorMessage = "Use a password with at least 8 characters."
            return
        }
        guard password == passwordConfirmation else {
            errorMessage = "The passwords do not match."
            return
        }
        guard NativeEmailAuthConfiguration.signupEnabled,
              let redirectTo = NativeEmailAuthConfiguration.signupConfirmationRedirectURL else {
            errorMessage = "Account creation is unavailable."
            return
        }

        busy = true
        errorMessage = nil
        defer { busy = false }
        do {
            switch try await EmailAuthService.signUp(
                email: address,
                password: password,
                redirectTo: redirectTo
            ) {
            case .confirmationRequired:
                email = address
                password = ""
                passwordConfirmation = ""
                signupConfirmationSent = true
            case .authenticated(let userID):
                let confirmedUser = try await CosignBackend.client.auth.user()
                guard confirmedUser.id == userID else { throw SignInConfirmationError.mismatch }
                password = ""
                passwordConfirmation = ""
                onAuthenticated()
            }
        } catch {
            errorMessage = "We couldn’t create your account. Check your details and try again."
        }
    }
}

private enum SignInConfirmationError: Error { case mismatch }

struct AuthFieldStyle: ViewModifier {
    let isDark: Bool

    func body(content: Content) -> some View {
        content
            .font(.body)
            .foregroundStyle(isDark ? CosignTheme.darkInk : CosignTheme.ink)
            .tint(CosignTheme.purple)
            .padding(.horizontal, 16)
            .frame(minHeight: 54)
            .background(isDark ? CosignTheme.darkSurface : .white, in: RoundedRectangle(cornerRadius: 15))
            .overlay(RoundedRectangle(cornerRadius: 15).stroke(isDark ? CosignTheme.darkBorder : CosignTheme.lavenderWash, lineWidth: 1))
    }
}

extension View {
    func authField(isDark: Bool) -> some View { modifier(AuthFieldStyle(isDark: isDark)) }
}
