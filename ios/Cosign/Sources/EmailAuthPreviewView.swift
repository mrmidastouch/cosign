import SwiftUI

struct EmailAuthPreviewView: View {
    let onAuthenticated: () -> Void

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

    var body: some View {
        ZStack {
            CosignTheme.canvas.ignoresSafeArea()
            GeometryReader { geometry in
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        Image("CosignMark")
                            .resizable()
                            .scaledToFit()
                            .frame(width: 116, height: 116)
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

                        if showingEmailForm || showingRecoveryRequest || showingSignupForm {
                            Button {
                                showingRecoveryRequest = false
                                recoveryEmailSent = false
                                showingSignupForm = false
                                signupConfirmationSent = false
                                showingEmailForm = false
                                password = ""
                                passwordConfirmation = ""
                                errorMessage = nil
                            } label: {
                                Label("Back", systemImage: "arrow.left")
                                    .font(.subheadline.weight(.semibold))
                                    .frame(minHeight: 44)
                            }
                            .buttonStyle(.plain)
                            .disabled(busy)
                            .padding(.top, 30)
                        }

                        Text(screenTitle)
                            .font(.largeTitle.weight(.bold))
                            .tracking(-1.2)
                            .foregroundStyle(CosignTheme.ink)
                            .padding(.top, showingEmailForm || showingRecoveryRequest || showingSignupForm ? 24 : 35)
                            .accessibilityAddTraits(.isHeader)

                        Text(recoveryIntro)
                            .font(.body)
                            .foregroundStyle(CosignTheme.muted)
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

                        Spacer(minLength: 40)
                        Text("Final Terms and Privacy policies are not published. Account deletion is not available in this preview.")
                            .font(.caption)
                            .foregroundStyle(CosignTheme.muted)
                            .frame(maxWidth: .infinity)
                            .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: 420, minHeight: geometry.size.height, alignment: .leading)
                    .padding(.horizontal, 28)
                    .padding(.top, 42)
                    .padding(.bottom, 30)
                    .frame(maxWidth: .infinity)
                }
                .scrollIndicators(.hidden)
            }
        }
        .preferredColorScheme(.light)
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
            authPill("Continue with Apple · Coming soon", dark: true) {}
                .disabled(true)
            authPill("Continue with Google · Coming soon") {}
                .disabled(true)
            authPill("Continue with email") { showingEmailForm = true }
            Text("New account creation will open after callback setup is complete.")
                .font(.footnote)
                .foregroundStyle(CosignTheme.muted)
                .multilineTextAlignment(.center)
                .padding(.top, 7)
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
                .authField()

            Text("Password").font(.subheadline.weight(.semibold)).padding(.top, 7)
            SecureField("Password", text: $password)
                .textContentType(.password)
                .disabled(busy)
                .authField()

            if let errorMessage {
                Text(errorMessage)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.red)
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
                .foregroundStyle(CosignTheme.purple)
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
                .foregroundStyle(CosignTheme.purple)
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
                    .authField()

                if let errorMessage {
                    Text(errorMessage)
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.red)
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
            if !signupConfirmationSent {
                Text("Email address").font(.subheadline.weight(.semibold))
                TextField("name@example.com", text: $email)
                    .textContentType(.emailAddress)
                    .keyboardType(.emailAddress)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .disabled(busy)
                    .authField()

                Text("Password").font(.subheadline.weight(.semibold)).padding(.top, 7)
                SecureField("At least 8 characters", text: $password)
                    .textContentType(.newPassword)
                    .disabled(busy)
                    .authField()

                Text("Confirm password").font(.subheadline.weight(.semibold)).padding(.top, 7)
                SecureField("Confirm password", text: $passwordConfirmation)
                    .textContentType(.newPassword)
                    .disabled(busy)
                    .authField()

                if let errorMessage {
                    Text(errorMessage)
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.red)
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
        }
        .onChange(of: email) { _, _ in errorMessage = nil }
        .onChange(of: password) { _, _ in errorMessage = nil }
        .onChange(of: passwordConfirmation) { _, _ in errorMessage = nil }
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
    func body(content: Content) -> some View {
        content
            .font(.body)
            .foregroundStyle(CosignTheme.ink)
            .padding(.horizontal, 16)
            .frame(minHeight: 54)
            .background(.white, in: RoundedRectangle(cornerRadius: 15))
            .overlay(RoundedRectangle(cornerRadius: 15).stroke(CosignTheme.lavenderWash, lineWidth: 1))
    }
}

extension View {
    func authField() -> some View { modifier(AuthFieldStyle()) }
}
