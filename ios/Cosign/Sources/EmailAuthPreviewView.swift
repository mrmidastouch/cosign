import SwiftUI

struct EmailAuthPreviewView: View {
    let accountlessDemoPreviewAvailable: Bool
    let onAuthenticated: () -> Void
    let onShowProductPreview: () -> Void

    @Environment(\.colorScheme) private var colorScheme

    @State private var showingEmailForm = false
    @State private var showingSignupForm = false
    @State private var signupConfirmationSent = false
    @State private var signupConfirmationResendRequested = false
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
    private var accountServiceAvailable: Bool { (try? CosignBackend.client) != nil }
    private var providerAvailabilityNote: String {
        guard accountServiceAvailable else {
            if accountlessDemoPreviewAvailable {
                return "Sign-in and new account creation aren’t available yet. You can still explore the read-only Creator and Brand preview."
            }
            return "Sign-in and new account creation aren’t available yet."
        }
        let unavailable = NativeSocialAuthProvider.allCases.filter {
            !NativeSocialAuthConfiguration.isEnabled($0)
        }
        guard !unavailable.isEmpty else {
            return "Google and Apple are optional Cosign sign-in methods. They don’t open Gmail or Apple Mail."
        }
        let status = unavailable.count == 2
            ? "Apple and Google sign-in aren’t connected yet."
            : "\(unavailable[0].displayName) sign-in isn’t connected yet."
        return "Google and Apple are optional Cosign sign-in methods. They don’t open Gmail or Apple Mail. \(status)"
    }
    private var signupUnavailableDescription: String {
        if accountServiceAvailable {
            return "The website address and confirmation-email flow still need to be set up before new accounts can be created. Existing members can still sign in from the app or website."
        }
        if accountlessDemoPreviewAvailable {
            return "Sign-in and new account creation aren’t available yet. You can still explore the read-only Creator and Brand preview below."
        }
        return "Sign-in and new account creation aren’t available yet."
    }

    private var productPreviewCard: some View {
        Button(action: onShowProductPreview) {
            HStack(spacing: 12) {
                Image(systemName: "rectangle.3.group")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(isDark ? CosignTheme.darkAppearanceAccent : CosignTheme.appearanceAccent)
                    .frame(width: 42, height: 42)
                    .background(isDark ? CosignTheme.darkCanvas : CosignTheme.lavenderWash,
                                in: RoundedRectangle(cornerRadius: 12))
                VStack(alignment: .leading, spacing: 3) {
                    Text("Explore the app")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(ink)
                    Text("Creator and Brand workspaces · no account needed")
                        .font(.caption)
                        .foregroundStyle(muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(muted)
            }
            .padding(13)
            .frame(maxWidth: .infinity, minHeight: 68, alignment: .leading)
            .background(surface, in: RoundedRectangle(cornerRadius: 16))
            .overlay(RoundedRectangle(cornerRadius: 16).stroke(border, lineWidth: 1))
            .contentShape(RoundedRectangle(cornerRadius: 16))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Explore the app")
        .accessibilityHint("Opens a read-only Creator and Brand tour without an account. Nothing is saved or sent.")
        .disabled(busy)
    }

    private var emailEntryField: some View {
        TextField("", text: $email)
            .textContentType(.emailAddress)
            .keyboardType(.emailAddress)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .disabled(busy)
            .authField(isDark: isDark)
            .accessibilityLabel("Email address")
            .overlay(alignment: .leading) {
                if email.isEmpty {
                    Text(verbatim: "name@example.com")
                        .font(.body)
                        .foregroundStyle(muted)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 16)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
    }

    private func secureEntryField(
        _ label: String,
        placeholder: String,
        text: Binding<String>,
        contentType: UITextContentType
    ) -> some View {
        SecureField("", text: text)
            .textContentType(contentType)
            .disabled(busy)
            .authField(isDark: isDark)
            .accessibilityLabel(label)
            .overlay(alignment: .leading) {
                if text.wrappedValue.isEmpty {
                    Text(verbatim: placeholder)
                        .font(.body)
                        .foregroundStyle(muted)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 16)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
    }

    var body: some View {
        Group {
            ZStack {
                canvas.ignoresSafeArea()
                GeometryReader { geometry in
                    let compact = geometry.size.height < 820
                    ScrollView {
                        VStack(alignment: .leading, spacing: 0) {
                            CosignMarkArtwork(size: compact ? 88 : 116)
                                .padding(compact ? 12 : 17)
                                .background(.white, in: RoundedRectangle(cornerRadius: compact ? 26 : 32))
                                .shadow(color: CosignTheme.purple.opacity(0.14), radius: 34, y: 18)
                                .accessibilityLabel("Cosign")
                                .frame(maxWidth: .infinity, alignment: .center)

                            if showingEmailForm || showingRecoveryRequest || showingSignupForm {
                                CosignBackButton(title: "Back", isDark: isDark) {
                                    showingRecoveryRequest = false
                                    recoveryEmailSent = false
                                    showingSignupForm = false
                                    signupConfirmationSent = false
                                    signupConfirmationResendRequested = false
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
                                .multilineTextAlignment(.center)
                                .frame(maxWidth: .infinity)
                                .padding(.top, compact ? 20
                                    : showingEmailForm || showingRecoveryRequest || showingSignupForm ? 24 : 35)
                                .accessibilityAddTraits(.isHeader)
                                .accessibilityIdentifier(showingSignupForm ? "signupScreenTitle" : "authScreenTitle")

                            Text(recoveryIntro)
                                .font(.body)
                                .foregroundStyle(muted)
                                .fixedSize(horizontal: false, vertical: true)
                                .multilineTextAlignment(.center)
                                .frame(maxWidth: .infinity)
                                .padding(.top, compact ? 10 : 14)
                                .padding(.bottom, compact ? 20 : 30)

                            if showingRecoveryRequest {
                                recoveryRequestForm
                            } else if showingSignupForm {
                                signupForm
                            } else if showingEmailForm {
                                emailForm
                            } else {
                                providerChoices
                            }

                            Text(NativeEmailAuthConfiguration.usesPreviewConfiguration
                                ? "Final Terms and Privacy policies are not published. Account deletion is not available in this preview."
                                : "Final Terms and Privacy policies are not published. Account deletion is not available yet.")
                                .font(.footnote)
                                .foregroundStyle(muted)
                                .frame(maxWidth: 360)
                                .frame(maxWidth: .infinity)
                                .multilineTextAlignment(.center)
                                .lineSpacing(compact ? 2 : 4)
                                .fixedSize(horizontal: false, vertical: true)
                                .padding(.top, compact ? 14 : 24)
                                .padding(.bottom, compact ? 10 : 18)
                        }
                        .frame(maxWidth: 420, minHeight: geometry.size.height, alignment: .topLeading)
                        .padding(.horizontal, compact ? 22 : 28)
                        .padding(.top, compact ? 18 : 42)
                        .padding(.bottom, compact ? 22 : 48)
                        .frame(width: geometry.size.width)
                        .frame(minHeight: geometry.size.height, alignment: .top)
                    }
                    .scrollIndicators(.hidden)
                }
            }
        }
    }

    private var recoveryIntro: String {
        if showingSignupForm {
            if signupConfirmationSent {
                if signupConfirmationResendRequested {
                    return "If \(email.trimmingCharacters(in: .whitespacesAndNewlines)) still needs confirmation, a fresh link will arrive shortly. Check your spam folder, too."
                }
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
            if accountlessDemoPreviewAvailable && !accountServiceAvailable {
                productPreviewCard
                    .padding(.bottom, 6)
            }
            authPill("Continue with Apple", black: true,
                     unavailable: !accountServiceAvailable || !NativeSocialAuthConfiguration.isEnabled(.apple)) {
                Task { await signInWithSocialProvider(.apple) }
            }
            .disabled(busy)
            authPill("Continue with Google",
                     unavailable: !accountServiceAvailable || !NativeSocialAuthConfiguration.isEnabled(.google)) {
                Task { await signInWithSocialProvider(.google) }
            }
            .disabled(busy)
            authPill("Continue with email", unavailable: !accountServiceAvailable) {
                showingEmailForm = true
            }
                .disabled(busy)
            if let errorMessage {
                Text(errorMessage)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(errorInk)
                    .multilineTextAlignment(.center)
                    .accessibilityAddTraits(.updatesFrequently)
            }
            Text(providerAvailabilityNote)
                .font(.footnote)
                .foregroundStyle(muted)
                .multilineTextAlignment(.center)
                .padding(.top, 2)
            Button {
                showingEmailForm = false
                showingSignupForm = true
                signupConfirmationSent = false
                signupConfirmationResendRequested = false
                errorMessage = nil
            } label: {
                Text("Create an account")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(isDark ? CosignTheme.darkAppearanceAccent : CosignTheme.appearanceAccent)
                    .frame(maxWidth: .infinity, minHeight: 48)
                    .contentShape(Rectangle())
            }
            .disabled(busy)
            if accountlessDemoPreviewAvailable && accountServiceAvailable {
                productPreviewCard
            }
        }
    }

    private var emailForm: some View {
        VStack(alignment: .leading, spacing: 11) {
            Text("Email address").font(.subheadline.weight(.semibold))
            emailEntryField

            Text("Password").font(.subheadline.weight(.semibold)).padding(.top, 7)
            secureEntryField("Password", placeholder: "Password", text: $password, contentType: .password)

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
                .foregroundStyle(isDark ? CosignTheme.darkAppearanceAccent : CosignTheme.appearanceAccent)
                .frame(maxWidth: .infinity, minHeight: 44)
                .disabled(busy)
            }

            Button {
                showingSignupForm = true
                signupConfirmationSent = false
                signupConfirmationResendRequested = false
                password = ""
                passwordConfirmation = ""
                errorMessage = nil
            } label: {
                Text("Create an account")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(isDark ? CosignTheme.darkAppearanceAccent : CosignTheme.appearanceAccent)
                    .frame(maxWidth: .infinity, minHeight: 48)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(busy)
        }
        .onChange(of: email) { _, _ in errorMessage = nil }
        .onChange(of: password) { _, _ in errorMessage = nil }
    }

    private var recoveryRequestForm: some View {
        VStack(alignment: .leading, spacing: 11) {
            if !recoveryEmailSent {
                Text("Email address").font(.subheadline.weight(.semibold))
                emailEntryField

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
            if !accountServiceAvailable || !NativeEmailAuthConfiguration.signupEnabled {
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: "envelope.badge")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(isDark ? CosignTheme.darkAppearanceAccent : CosignTheme.appearanceAccent)
                        .padding(.top, 2)
                    VStack(alignment: .leading, spacing: 7) {
                        Text("Email sign-up isn’t ready yet")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(ink)
                        Text(signupUnavailableDescription)
                            .font(.footnote)
                            .foregroundStyle(muted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("emailSignupUnavailableNotice")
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
                emailEntryField

                Text("Password").font(.subheadline.weight(.semibold)).padding(.top, 7)
                secureEntryField("Password", placeholder: "At least 8 characters", text: $password,
                                 contentType: .newPassword)

                Text("Confirm password").font(.subheadline.weight(.semibold)).padding(.top, 7)
                secureEntryField("Confirm password", placeholder: "Confirm password", text: $passwordConfirmation,
                                 contentType: .newPassword)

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
                if let errorMessage {
                    Text(errorMessage)
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(errorInk)
                        .accessibilityAddTraits(.updatesFrequently)
                        .padding(.top, 4)
                }
                authPill(busy ? "Sending…" : "Resend confirmation email") {
                    Task { await resendSignupConfirmation() }
                }
                .disabled(busy)
                .padding(.top, 9)

                authPill("Return to sign in") {
                    showingSignupForm = false
                    signupConfirmationSent = false
                    signupConfirmationResendRequested = false
                    password = ""
                    passwordConfirmation = ""
                    errorMessage = nil
                }
                .padding(.top, 9)
            }

            if !NativeEmailAuthConfiguration.signupEnabled && accountlessDemoPreviewAvailable {
                productPreviewCard
            }

            if accountServiceAvailable && !signupConfirmationSent {
                Button {
                    showingSignupForm = false
                    showingEmailForm = true
                    password = ""
                    passwordConfirmation = ""
                    errorMessage = nil
                } label: {
                    Text("Already have an account? Sign in")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(isDark ? CosignTheme.darkAppearanceAccent : CosignTheme.appearanceAccent)
                        .frame(maxWidth: .infinity, minHeight: 48)
                        .contentShape(Rectangle())
                }
                .disabled(busy)
            }

            if accountServiceAvailable && NativeEmailAuthConfiguration.signupEnabled
                && !signupConfirmationSent {
                Button("Already signed up? Resend confirmation email") {
                    Task { await resendSignupConfirmation() }
                }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(isDark ? CosignTheme.darkAppearanceAccent : CosignTheme.appearanceAccent)
                .frame(maxWidth: .infinity, minHeight: 44)
                .disabled(busy)
            }
        }
        .onChange(of: email) { _, _ in errorMessage = nil }
        .onChange(of: password) { _, _ in errorMessage = nil }
        .onChange(of: passwordConfirmation) { _, _ in errorMessage = nil }
    }

    private func authPill(_ title: String, dark: Bool = false, black: Bool = false, unavailable: Bool = false,
                         action: @escaping () -> Void) -> some View {
        let foreground: Color = unavailable
            ? (isDark
                ? (black ? .white : CosignTheme.darkInk)
                : (black ? Color.white.opacity(0.72) : (dark ? Color(red: 0.82, green: 0.79, blue: 0.87) : muted)))
            : (black ? .white : (dark ? (isDark ? CosignTheme.darkCanvas : .white) : ink))
        let background: Color = unavailable
            ? (isDark ? (black ? .black : CosignTheme.darkSurface) : (black ? CosignTheme.ink : (dark ? CosignTheme.ink : surface)))
            : (black ? .black : (dark ? (isDark ? CosignTheme.darkAppearanceAccent : CosignTheme.purple) : surface))

        return Button(action: action) {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .frame(maxWidth: .infinity, minHeight: 54)
                .foregroundStyle(foreground)
                .background(background, in: Capsule())
                .overlay(Capsule().stroke(dark && !unavailable ? .clear : border, lineWidth: 1))
                .overlay(alignment: .trailing) {
                    if unavailable {
                        Image(systemName: "lock.fill")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(foreground)
                            .padding(.trailing, 20)
                            .accessibilityHidden(true)
                    }
                }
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
        guard accountServiceAvailable,
              NativeEmailAuthConfiguration.signupEnabled,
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
                signupConfirmationResendRequested = false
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

    @MainActor
    private func resendSignupConfirmation() async {
        guard !busy else { return }
        let address = email.trimmingCharacters(in: .whitespacesAndNewlines)
        guard address.range(of: #"^[^\s@]+@[^\s@]+\.[^\s@]+$"#, options: .regularExpression) != nil else {
            errorMessage = "Enter a valid email address."
            return
        }
        guard accountServiceAvailable,
              NativeEmailAuthConfiguration.signupEnabled,
              let redirectTo = NativeEmailAuthConfiguration.signupConfirmationRedirectURL else {
            errorMessage = "Email confirmation isn’t available yet."
            return
        }

        busy = true
        errorMessage = nil
        defer { busy = false }
        do {
            try await EmailAuthService.resendSignupConfirmation(email: address, redirectTo: redirectTo)
            email = address
            password = ""
            passwordConfirmation = ""
            signupConfirmationSent = true
            signupConfirmationResendRequested = true
        } catch {
            errorMessage = "We couldn’t send a new confirmation email. Check the address and try again."
        }
    }

    @MainActor
    private func signInWithSocialProvider(_ provider: NativeSocialAuthProvider) async {
        guard !busy else { return }
        guard NativeSocialAuthConfiguration.isEnabled(provider) else {
            errorMessage = "\(provider.displayName) sign-in is not configured yet."
            return
        }

        busy = true
        errorMessage = nil
        defer { busy = false }
        do {
            try await NativeSocialAuthService.signIn(provider)
            password = ""
            onAuthenticated()
        } catch is CancellationError {
            errorMessage = nil
        } catch {
            errorMessage = "We couldn’t sign you in with \(provider.displayName). Please try again."
        }
    }
}

private enum SignInConfirmationError: Error { case mismatch }

struct AuthFieldStyle: ViewModifier {
    let isDark: Bool

    @ScaledMetric(relativeTo: .body) private var horizontalPadding: CGFloat = 16
    @ScaledMetric(relativeTo: .body) private var minimumHeight: CGFloat = 54

    func body(content: Content) -> some View {
        content
            .font(.body)
            .foregroundStyle(isDark ? CosignTheme.darkInk : CosignTheme.ink)
            .tint(CosignTheme.purple)
            .padding(.horizontal, horizontalPadding)
            .fixedSize(horizontal: false, vertical: true)
            .frame(minHeight: minimumHeight)
            .background(isDark ? CosignTheme.darkSurface : .white, in: RoundedRectangle(cornerRadius: 15))
            .overlay(RoundedRectangle(cornerRadius: 15).stroke(isDark ? CosignTheme.darkBorder : CosignTheme.lavenderWash, lineWidth: 1))
    }
}

extension View {
    func authField(isDark: Bool) -> some View { modifier(AuthFieldStyle(isDark: isDark)) }
}
