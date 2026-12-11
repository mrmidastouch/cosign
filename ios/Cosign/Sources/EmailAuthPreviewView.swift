import SwiftUI
import Supabase

enum NativeEmailAuthSignupReturnDestination: Equatable {
    case emailForm
    case providerChoices
}

enum NativeEmailAuthEntryPolicy {
    static func shouldShowSignupFormDirectly(
        canSignInWithApple: Bool,
        canSignInWithGoogle: Bool,
        canSignInWithEmail: Bool,
        canCreateAccount: Bool
    ) -> Bool {
        canCreateAccount
            && !canSignInWithApple
            && !canSignInWithGoogle
            && !canSignInWithEmail
    }

    static func signupReturnDestination(
        canSignInWithApple: Bool,
        canSignInWithGoogle: Bool,
        canSignInWithEmail: Bool
    ) -> NativeEmailAuthSignupReturnDestination? {
        if canSignInWithEmail { return .emailForm }
        if canSignInWithApple || canSignInWithGoogle { return .providerChoices }
        return nil
    }
}

enum NativeEmailSignInErrorCopyPolicy {
    /// Provider guidance depends only on app configuration and generic auth copy,
    /// never on whether an email address belongs to a particular identity.
    static func message(
        _ message: String,
        recoveryEnabled: Bool,
        googleSignInAvailable: Bool,
        appleSignInAvailable: Bool
    ) -> String {
        let adjustedMessage: String
        switch message {
        case "Email or password doesn’t match. Try again or reset your password.":
            adjustedMessage = recoveryEnabled
                ? message
                : "Email or password doesn’t match. Check your details and try again."
        case "Check your email and password, then try again or reset your password.":
            adjustedMessage = recoveryEnabled
                ? message
                : "Check your email and password, then try again."
        default:
            return message
        }

        let providerGuidance: String
        switch (googleSignInAvailable, appleSignInAvailable) {
        case (true, true):
            providerGuidance = "If you usually sign in with Google or Apple, go back to sign-in choices and choose that provider."
        case (true, false):
            providerGuidance = "If you usually sign in with Google, go back to sign-in choices and choose Google."
        case (false, true):
            providerGuidance = "If you usually sign in with Apple, go back to sign-in choices and choose Apple."
        case (false, false):
            return adjustedMessage
        }
        return "\(adjustedMessage) \(providerGuidance)"
    }
}

enum NativeEmailSignupConfirmationPolicy {
    static let defaultsKey = "cosign.pendingEmailSignupConfirmation.v1"

    /// Store the public backend origin only. A pending signup carries no identity or credentials.
    static func scope(for backendURL: URL?) -> String? {
        guard let backendURL,
              let parts = URLComponents(url: backendURL, resolvingAgainstBaseURL: false),
              let scheme = parts.scheme?.lowercased(), scheme == "https" || scheme == "http",
              let host = parts.host?.lowercased(), !host.isEmpty,
              parts.user == nil, parts.password == nil,
              parts.port.map({ (1...65535).contains($0) }) ?? true else { return nil }
        var origin = URLComponents()
        origin.scheme = scheme
        origin.host = host
        let defaultPort = scheme == "https" ? 443 : 80
        origin.port = parts.port == defaultPort ? nil : parts.port
        return origin.string
    }

    static func canResume(storedScope: String, backendScope: String?, signupEnabled: Bool) -> Bool {
        signupEnabled && !storedScope.isEmpty && storedScope == backendScope
    }

    static func normalizedEmail(_ address: String) -> String? {
        let value = address.trimmingCharacters(in: .whitespacesAndNewlines)
        return value.range(of: #"^[^\s@]+@[^\s@]+\.[^\s@]+$"#, options: .regularExpression) == nil
            ? nil : value
    }
}

struct EmailAuthPreviewView: View {
    private enum FocusedField: Hashable {
        case email
        case password
        case passwordConfirmation
    }

    private enum SignupConfirmationResumeStep {
        case waitingForLink
        case enteringAddress
    }

    let onAuthenticated: (UUID) -> Void
    let onBackToWelcome: () -> Void
    var referralCode: String? = nil
    var onReferralCodeConsumed: () -> Void = {}

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @AppStorage(NativeEmailSignupConfirmationPolicy.defaultsKey)
    private var pendingSignupConfirmationScope = ""

    @State private var showingEmailForm = false
    @State private var showingSignupForm = false
    @State private var referralSignupIntentDismissed = false
    @State private var signupConfirmationSent = false
    @State private var signupConfirmationResendRequested = false
    @State private var signupConfirmationResumeStep: SignupConfirmationResumeStep?
    @State private var resendExistingConfirmationAvailable = false
    @State private var signInConfirmationMessage: String?
    @State private var email = ""
    @State private var password = ""
    @State private var passwordConfirmation = ""
    @State private var showingRecoveryRequest = false
    @State private var recoveryEmailSent = false
    @State private var busy = false
    @State private var activeSocialProvider: NativeSocialAuthProvider?
    @State private var errorMessage: String?
    @State private var errorField: FocusedField?
    @State private var errorProvider: NativeSocialAuthProvider?
    @FocusState private var focusedField: FocusedField?
    @AccessibilityFocusState(for: .voiceOver) private var focusedAuthError: Bool

    private var isDark: Bool { colorScheme == .dark }
    private var accessibilityTextSize: Bool { dynamicTypeSize.isAccessibilitySize }
    private var authFormSpacing: CGFloat { accessibilityTextSize ? 16 : 11 }

    private var authBackButton: some View {
        CosignBackButton(title: "Back", isDark: isDark) {
            focusedField = nil
            if showingEmailForm || showingRecoveryRequest || showingSignupForm {
                showingRecoveryRequest = false
                recoveryEmailSent = false
                showingSignupForm = false
                signupConfirmationSent = false
                signupConfirmationResendRequested = false
                resendExistingConfirmationAvailable = false
                showingEmailForm = false
                password = ""
                passwordConfirmation = ""
                clearAuthError()
            } else {
                onBackToWelcome()
            }
        }
        .accessibilityIdentifier("authBackButton")
        .disabled(busy)
    }
    private var ink: Color { isDark ? CosignTheme.darkInk : CosignTheme.ink }
    private var muted: Color { isDark ? CosignTheme.darkMuted : CosignTheme.muted }
    private var surface: Color { isDark ? CosignTheme.darkSurface : CosignTheme.softSurface }
    private var border: Color { isDark ? CosignTheme.darkBorder : CosignTheme.lavenderWash }
    private var errorInk: Color { isDark ? CosignTheme.darkErrorInk : CosignTheme.errorInk }
    private var accountServiceAvailable: Bool { (try? CosignBackend.client) != nil }
    private var canSignInWithApple: Bool {
        accountServiceAvailable && NativeSocialAuthConfiguration.isEnabled(.apple)
    }
    private var canSignInWithGoogle: Bool {
        accountServiceAvailable && NativeSocialAuthConfiguration.isEnabled(.google)
    }
    private var canSignInWithEmail: Bool {
        accountServiceAvailable && NativeEmailAuthConfiguration.accountEntryEnabled
    }
    private var canCreateAccount: Bool {
        accountServiceAvailable && NativeEmailAuthConfiguration.signupEnabled
    }
    private var signupConfirmationBackendScope: String? {
        NativeEmailSignupConfirmationPolicy.scope(for: CosignBackend.authBackendURL)
    }
    private var canResumeSignupConfirmation: Bool {
        NativeEmailSignupConfirmationPolicy.canResume(
            storedScope: pendingSignupConfirmationScope, backendScope: signupConfirmationBackendScope,
            signupEnabled: canCreateAccount
        )
    }
    private var signupReturnDestination: NativeEmailAuthSignupReturnDestination? {
        NativeEmailAuthEntryPolicy.signupReturnDestination(
            canSignInWithApple: canSignInWithApple,
            canSignInWithGoogle: canSignInWithGoogle,
            canSignInWithEmail: canSignInWithEmail
        )
    }
    private var hasAvailableSignInMethod: Bool {
        signupReturnDestination != nil
    }
    private var authAvailabilityNote: String? {
        guard accountServiceAvailable else { return nil }
        if hasAvailableSignInMethod {
            return canCreateAccount ? nil : "Existing accounts can sign in."
        }
        guard canCreateAccount else { return nil }
        return "Create an account to get started."
    }
    private var isSignInUnavailable: Bool {
        !hasAvailableSignInMethod
            && !canCreateAccount
            && !showingEmailForm
            && !showingRecoveryRequest
            && !showingSignupForm
    }
    private var shouldShowSignupFormDirectly: Bool {
        if referralCode != nil, !referralSignupIntentDismissed, canCreateAccount {
            return true
        }
        return NativeEmailAuthEntryPolicy.shouldShowSignupFormDirectly(
            canSignInWithApple: canSignInWithApple,
            canSignInWithGoogle: canSignInWithGoogle,
            canSignInWithEmail: canSignInWithEmail,
            canCreateAccount: canCreateAccount
        )
    }
    private var shouldShowEmailFormDirectly: Bool {
        !showingSignupForm
            && !showingRecoveryRequest
            && !showingEmailForm
            && canSignInWithEmail
            && !canSignInWithApple
            && !canSignInWithGoogle
    }
    private var accountAvailabilityMessage: String {
        guard accountServiceAvailable else {
            return "Account access isn’t available right now. Try again later."
        }
        return "Sign-in isn’t available right now. Try again later."
    }
    private var signupUnavailableDescription: String {
        if accountServiceAvailable {
            return "Existing members can still sign in."
        }
        return accountAvailabilityMessage
    }

    private var emailEntryField: some View {
        TextField("", text: $email)
            .textContentType(.emailAddress)
            .keyboardType(.emailAddress)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .submitLabel(showingRecoveryRequest ? .send : signupConfirmationSent ? .done : .next)
            .focused($focusedField, equals: .email)
            .onSubmit {
                if showingRecoveryRequest {
                    Task { await requestRecovery() }
                } else if signupConfirmationSent {
                    focusedField = nil
                } else {
                    focusedField = .password
                }
            }
            .disabled(busy)
            .authField(isDark: isDark)
            .accessibilityLabel("Email address")
            .accessibilityHint("Enter your email address.")
            .accessibilityIdentifier("authEmailField")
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
        placeholder: String?,
        text: Binding<String>,
        contentType: UITextContentType,
        hint: String,
        focus: FocusedField,
        submitLabel: SubmitLabel,
        onSubmit: @escaping () -> Void
    ) -> some View {
        SecureField("", text: text)
            .textContentType(contentType)
            .submitLabel(submitLabel)
            .focused($focusedField, equals: focus)
            .onSubmit(onSubmit)
            .disabled(busy)
            .authField(isDark: isDark)
            .accessibilityLabel(label)
            .accessibilityHint(hint)
            .accessibilityIdentifier(
                focus == .passwordConfirmation ? "authPasswordConfirmationField" : "authPasswordField"
            )
            .overlay(alignment: .leading) {
                if text.wrappedValue.isEmpty, let placeholder {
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
        ZStack {
            CosignOnboardingBackground(isDark: isDark)
            GeometryReader { geometry in
                let compact = geometry.size.height < 780
                let horizontalInset: CGFloat = geometry.size.width < 380 ? 16 : geometry.size.width < 430 ? 22 : 28
                ScrollView {
                    VStack(spacing: accessibilityTextSize ? 20 : focusedField != nil ? 12 : compact ? 18 : 26) {
                        Group {
                            if accessibilityTextSize {
                                VStack(spacing: 4) {
                                    CosignCenteredWordmark(isDark: isDark, width: 118)
                                        .frame(maxWidth: .infinity, minHeight: 44, maxHeight: 44)
                                    HStack {
                                        authBackButton
                                        Spacer(minLength: 0)
                                    }
                                }
                            } else {
                                ZStack {
                                    CosignCenteredWordmark(isDark: isDark, width: 118)
                                        .allowsHitTesting(false)
                                    HStack {
                                        authBackButton
                                        Spacer(minLength: 0)
                                    }
                                }
                                .frame(minHeight: 44)
                            }
                        }

                        if isSignInUnavailable {
                            VStack(spacing: accessibilityTextSize ? 12 : 14) {
                                Text(screenTitle)
                                    .font(.title2.weight(.bold))
                                    .foregroundStyle(ink)
                                    .multilineTextAlignment(.center)
                                    .fixedSize(horizontal: false, vertical: true)
                                    .accessibilityAddTraits(.isHeader)
                                    .accessibilityIdentifier("authScreenTitle")

                                Text(accountAvailabilityMessage)
                                    .font(.subheadline)
                                    .foregroundStyle(muted)
                                    .multilineTextAlignment(.center)
                                    .fixedSize(horizontal: false, vertical: true)
                                    .accessibilityIdentifier("authUnavailableMessage")
                            }
                            .frame(maxWidth: .infinity)
                            .onboardingPanel(
                                isDark: isDark,
                                padding: accessibilityTextSize ? 18 : 22,
                                cornerRadius: CosignTheme.featuredRadius,
                                emphasized: true
                            )
                            .frame(maxWidth: 420)
                        } else {
                            authPanel
                        }
                        policyLinks
                    }
                    .padding(.horizontal, horizontalInset)
                    .padding(.vertical, accessibilityTextSize ? 12 : focusedField != nil ? 8 : compact ? 14 : 20)
                    .frame(maxWidth: 420, minHeight: geometry.size.height, alignment: .center)
                    .frame(maxWidth: .infinity, minHeight: geometry.size.height, alignment: .center)
                }
                .scrollIndicators(.hidden)
                .scrollDismissesKeyboard(.interactively)
                .scrollBounceBehavior(.basedOnSize)
            }
        }
    }

    @ViewBuilder private var policyLinks: some View {
        let links = AccountPolicyLink.configured.filter { $0.id == .privacy || $0.id == .terms }
        if !links.isEmpty {
            VStack(spacing: 0) {
                ForEach(links) { link in
                    Link(link.title, destination: link.url)
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(ink)
                        .multilineTextAlignment(.center)
                        .frame(minHeight: 44)
                        .accessibilityIdentifier("auth.policy.\(link.id.rawValue)")
                }
            }
        }
    }

    private var recoveryIntro: String? {
        if showingSignupForm {
            if signupConfirmationSent {
                switch signupConfirmationResumeStep {
                case .waitingForLink:
                    return "Open the confirmation link from your inbox to continue."
                case .enteringAddress:
                    return "Enter the email address you used to sign up."
                case nil:
                    break
                }
                if signupConfirmationResendRequested {
                    return "If confirmation is needed, we sent a new link to \(email.trimmingCharacters(in: .whitespacesAndNewlines))."
                }
                return "Open the link sent to \(email.trimmingCharacters(in: .whitespacesAndNewlines)) to continue."
            }
            return nil
        }
        if showingRecoveryRequest {
            if recoveryEmailSent {
                return "If an account matches \(email.trimmingCharacters(in: .whitespacesAndNewlines)), we sent a reset link."
            }
            return "Enter your account email to request a reset link."
        }
        return nil
    }

    private var screenTitle: String {
        if signupConfirmationSent { return "Check your email" }
        if referralCode != nil, !referralSignupIntentDismissed { return "Create account" }
        if shouldShowSignupFormDirectly { return "Create account" }
        if showingSignupForm {
            return "Create account"
        }
        if showingRecoveryRequest {
            return recoveryEmailSent ? "Check your email" : "Reset password"
        }
        return "Sign in"
    }

    private var authPanel: some View {
        VStack(spacing: accessibilityTextSize ? 18 : focusedField != nil ? 14 : 18) {
            VStack(spacing: 7) {
                Text(screenTitle)
                    .font(.title2.weight(.bold))
                    .foregroundStyle(ink)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier(
                        showingSignupForm || shouldShowSignupFormDirectly
                            ? "signupScreenTitle"
                            : "authScreenTitle"
                    )

                if let recoveryIntro {
                    Text(recoveryIntro)
                        .font(.body)
                        .foregroundStyle(muted)
                        .fixedSize(horizontal: false, vertical: true)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: .infinity)
                }
            }

            Group {
                if showingRecoveryRequest {
                    recoveryRequestForm
                } else if showingSignupForm || shouldShowSignupFormDirectly {
                    signupForm
                } else if showingEmailForm || shouldShowEmailFormDirectly {
                    emailForm
                } else {
                    providerChoices
                }
            }
            if canResumeSignupConfirmation && !signupConfirmationSent && !showingRecoveryRequest {
                Button("Continue email confirmation", action: resumeSignupConfirmation)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(isDark ? CosignTheme.darkAppearanceAccent : CosignTheme.appearanceAccent)
                    .frame(maxWidth: .infinity, minHeight: 48)
                    .disabled(busy)
                    .accessibilityIdentifier("authResumeSignupConfirmation")
            }
        }
        .frame(maxWidth: .infinity)
        .onboardingPanel(
            isDark: isDark,
            padding: accessibilityTextSize ? 16 : 20,
            cornerRadius: CosignTheme.featuredRadius,
            emphasized: true
        )
        .frame(maxWidth: 420)
    }

    private var providerChoices: some View {
        VStack(spacing: 12) {
            if canSignInWithApple {
                authPill(socialButtonTitle(.apple), black: true,
                         isLoading: activeSocialProvider == .apple) {
                    Task { await signInWithSocialProvider(.apple) }
                }
                .disabled(busy)
                .accessibilityHint("Starts secure sign-in with Apple.")
                if errorProvider == .apple, let errorMessage {
                    authError(errorMessage)
                }
            }
            if canSignInWithGoogle {
                authPill(socialButtonTitle(.google), isLoading: activeSocialProvider == .google) {
                    Task { await signInWithSocialProvider(.google) }
                }
                .disabled(busy)
                .accessibilityHint("Starts secure sign-in with Google.")
                if errorProvider == .google, let errorMessage {
                    authError(errorMessage)
                }
            }
            if canSignInWithEmail {
                if canSignInWithApple || canSignInWithGoogle {
                    HStack(spacing: 12) {
                        Capsule().fill(border).frame(height: 1)
                        Text("or")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(muted)
                        Capsule().fill(border).frame(height: 1)
                    }
                    .accessibilityHidden(true)
                    .padding(.vertical, 1)
                }
                authPill("Continue with email", dark: true) {
                    beginEmailSignIn()
                }
                .disabled(busy)
                .accessibilityIdentifier("authContinueWithEmailButton")
            }
            if let authAvailabilityNote {
                Text(authAvailabilityNote)
                    .font(.footnote)
                    .foregroundStyle(muted)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)
                    .accessibilityIdentifier("authAvailabilityNotice")
            }
            if hasAvailableSignInMethod, errorProvider == nil, let errorMessage {
                authError(errorMessage)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)
            }
            if canCreateAccount {
                Button {
                    showingEmailForm = false
                    showingSignupForm = true
                    signupConfirmationSent = false
                    signupConfirmationResendRequested = false
                    resendExistingConfirmationAvailable = false
                    clearAuthError()
                    focusedField = .email
                } label: {
                    Text("Create account")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(isDark ? CosignTheme.darkAppearanceAccent : CosignTheme.appearanceAccent)
                        .frame(maxWidth: .infinity, minHeight: 48)
                        .contentShape(Rectangle())
                }
                .disabled(busy)
            }
        }
    }

    private var emailForm: some View {
        VStack(alignment: .leading, spacing: authFormSpacing) {
            Text("Email address").font(.subheadline.weight(.semibold))
            emailEntryField
            if let message = fieldError(for: .email) {
                authError(message)
            }

            Text("Password").font(.subheadline.weight(.semibold)).padding(.top, 4)
            secureEntryField(
                "Password",
                placeholder: nil,
                text: $password,
                contentType: .password,
                hint: "Enter your password.",
                focus: .password,
                submitLabel: .go,
                onSubmit: { Task { await signIn() } }
            )
            if let message = fieldError(for: .password) {
                authError(message)
            }

            authPill(busy ? "Signing in…" : "Sign in", dark: true, isLoading: busy) {
                Task { await signIn() }
            }
            .disabled(busy)
            .accessibilityIdentifier("authSignInButton")
            .accessibilityHint(errorMessage == nil ? "Sign in with your email and password." : "Try signing in again.")
            .padding(.top, 9)

            if resendExistingConfirmationAvailable {
                authPill(busy ? "Sending…" : "Resend confirmation email", isLoading: busy) {
                    Task { await resendSignInConfirmation() }
                }
                .disabled(busy)
                .accessibilityHint("Sends a new confirmation link to this email address.")
                .accessibilityIdentifier("authResendConfirmationButton")
                .padding(.top, 5)

                if let signInConfirmationMessage {
                    Text(signInConfirmationMessage)
                        .font(.footnote)
                        .foregroundStyle(muted)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityIdentifier("authConfirmationResendNotice")
                }
            }

            if errorField == nil, let errorMessage {
                authError(errorMessage)
                    .padding(.top, 1)
            }

            if let authAvailabilityNote {
                Text(authAvailabilityNote)
                    .font(.footnote)
                    .foregroundStyle(muted)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)
                    .accessibilityIdentifier("authAvailabilityNotice")
            }

            if NativeEmailAuthConfiguration.recoveryEnabled {
                Button("Forgot password?") {
                    showingRecoveryRequest = true
                    recoveryEmailSent = false
                    clearAuthError()
                    focusedField = .email
                }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(isDark ? CosignTheme.darkAppearanceAccent : CosignTheme.appearanceAccent)
                .frame(maxWidth: .infinity, minHeight: 44)
                .disabled(busy)
                .accessibilityIdentifier("authForgotPasswordButton")
            }

            if canCreateAccount {
                Button {
                    focusedField = .email
                    showingSignupForm = true
                    signupConfirmationSent = false
                    signupConfirmationResendRequested = false
                    resendExistingConfirmationAvailable = false
                    password = ""
                    passwordConfirmation = ""
                    clearAuthError()
                } label: {
                    Text("Create account")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(isDark ? CosignTheme.darkAppearanceAccent : CosignTheme.appearanceAccent)
                        .frame(maxWidth: .infinity, minHeight: 48)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(busy)
            }
        }
        .onChange(of: email) { _, _ in
            resendExistingConfirmationAvailable = false
            clearAuthError()
        }
        .onChange(of: password) { _, _ in clearAuthError() }
    }

    private var recoveryRequestForm: some View {
        VStack(alignment: .leading, spacing: authFormSpacing) {
            if !recoveryEmailSent {
                Text("Email address").font(.subheadline.weight(.semibold))
                emailEntryField
                if let message = fieldError(for: .email) {
                    authError(message)
                }

                authPill(busy ? "Sending…" : "Send reset link", dark: true, isLoading: busy) {
                    Task { await requestRecovery() }
                }
                .disabled(busy)
                .accessibilityIdentifier("authSendResetLinkButton")
                .padding(.top, 5)
                if errorField == nil, let errorMessage {
                    authError(errorMessage)
                        .padding(.top, 1)
                }

            } else {
                authPill(busy ? "Sending…" : "Resend reset link", isLoading: busy) {
                    Task { await requestRecovery() }
                }
                .disabled(busy)
                .accessibilityIdentifier("recoveryResendButton")
                .accessibilityHint("Sends another reset link to this address.")
                .padding(.top, 5)

                if errorField == nil, let errorMessage {
                    authError(errorMessage)
                        .padding(.top, 1)
                }

                authPill("Return to sign in") {
                    showingRecoveryRequest = false
                    recoveryEmailSent = false
                    clearAuthError()
                }
                .disabled(busy)
                .padding(.top, 9)

                Button("Edit email address") {
                    recoveryEmailSent = false
                    clearAuthError()
                    focusedField = .email
                }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(isDark ? CosignTheme.darkAppearanceAccent : CosignTheme.appearanceAccent)
                .frame(maxWidth: .infinity, minHeight: 44)
                .disabled(busy)
            }
        }
        .onChange(of: email) { _, _ in clearAuthError() }
    }

    private var signupForm: some View {
        VStack(alignment: .leading, spacing: authFormSpacing) {
            if !accountServiceAvailable || !NativeEmailAuthConfiguration.signupEnabled {
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: "envelope.badge")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(isDark ? CosignTheme.darkAppearanceAccent : CosignTheme.appearanceAccent)
                        .padding(.top, 2)
                    VStack(alignment: .leading, spacing: 7) {
                        Text(accountServiceAvailable ? "Account creation isn’t available" : "Account access isn’t available")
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
                if let message = fieldError(for: .email) {
                    authError(message)
                }

                Text("Password").font(.subheadline.weight(.semibold)).padding(.top, 4)
                secureEntryField(
                    "Password",
                    placeholder: "At least 8 characters",
                    text: $password,
                    contentType: .newPassword,
                    hint: "Use at least 8 characters.",
                    focus: .password,
                    submitLabel: .next,
                    onSubmit: { focusedField = .passwordConfirmation }
                )
                if let message = fieldError(for: .password) {
                    authError(message)
                }

                Text("Confirm password").font(.subheadline.weight(.semibold)).padding(.top, 7)
                secureEntryField(
                    "Confirm password",
                    placeholder: nil,
                    text: $passwordConfirmation,
                    contentType: .newPassword,
                    hint: "Enter the same password again.",
                    focus: .passwordConfirmation,
                    submitLabel: .go,
                    onSubmit: { Task { await signUp() } }
                )
                if let message = fieldError(for: .passwordConfirmation) {
                    authError(message)
                }

                authPill(busy ? "Creating account…" : "Create account", dark: true, isLoading: busy) {
                    Task { await signUp() }
                }
                .disabled(busy)
                .padding(.top, 9)
                if resendExistingConfirmationAvailable {
                    authPill(busy ? "Sending…" : "Resend confirmation email", isLoading: busy) {
                        Task { await resendSignupConfirmation() }
                    }
                    .disabled(busy)
                    .accessibilityHint("Sends a new confirmation link to this email address.")
                    .padding(.top, 5)

                    if errorField == nil, let errorMessage {
                        authError(errorMessage)
                            .padding(.top, 1)
                    }
                } else if errorField == nil, let errorMessage {
                    authError(errorMessage)
                        .padding(.top, 1)
                }
            } else {
                if signupConfirmationResumeStep == .waitingForLink {
                    authPill("Request a new link") {
                        signupConfirmationResumeStep = .enteringAddress
                        focusedField = .email
                    }
                    .disabled(busy)
                    .padding(.top, 9)
                } else {
                    if signupConfirmationResumeStep == .enteringAddress {
                        Text("Email address").font(.subheadline.weight(.semibold))
                        emailEntryField
                        if let message = fieldError(for: .email) {
                            authError(message)
                        }
                    }
                    authPill(busy ? "Sending…" : "Resend confirmation email", isLoading: busy) {
                        Task { await resendSignupConfirmation() }
                    }
                    .disabled(busy)
                    .padding(.top, 9)
                }
                if errorField == nil, let errorMessage {
                    authError(errorMessage)
                        .padding(.top, 1)
                }

                if let signupReturnDestination {
                    authPill("Return to sign in") {
                        returnToSignIn(signupReturnDestination)
                    }
                    .disabled(busy)
                    .padding(.top, 9)
                }
            }

            if let signupReturnDestination, !signupConfirmationSent {
                Button {
                    returnToSignIn(signupReturnDestination)
                } label: {
                    Text("Sign in instead")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(isDark ? CosignTheme.darkAppearanceAccent : CosignTheme.appearanceAccent)
                        .frame(maxWidth: .infinity, minHeight: 48)
                        .contentShape(Rectangle())
                }
                .disabled(busy)
            }

        }
        .onChange(of: email) { _, _ in
            clearAuthError()
            resendExistingConfirmationAvailable = false
        }
        .onChange(of: password) { _, _ in clearAuthError() }
        .onChange(of: passwordConfirmation) { _, _ in clearAuthError() }
    }

    private func resumeSignupConfirmation() {
        guard canResumeSignupConfirmation, !busy else { return }
        showingEmailForm = false
        showingSignupForm = true
        signupConfirmationSent = true
        signupConfirmationResendRequested = false
        signupConfirmationResumeStep = .waitingForLink
        resendExistingConfirmationAvailable = false
        email = ""
        password = ""
        passwordConfirmation = ""
        focusedField = nil
        clearAuthError()
    }

    private func rememberSignupConfirmation() {
        guard canCreateAccount, !Task.isCancelled, let scope = signupConfirmationBackendScope,
              let client = try? CosignBackend.client, client.auth.currentSession == nil else { return }
        pendingSignupConfirmationScope = scope
    }

    private func returnToSignIn(_ destination: NativeEmailAuthSignupReturnDestination) {
        referralSignupIntentDismissed = true
        focusedField = destination == .emailForm ? .email : nil
        showingSignupForm = false
        showingEmailForm = destination == .emailForm
        signupConfirmationSent = false
        signupConfirmationResendRequested = false
        signupConfirmationResumeStep = nil
        resendExistingConfirmationAvailable = false
        password = ""
        passwordConfirmation = ""
        clearAuthError()
    }

    private func socialButtonTitle(_ provider: NativeSocialAuthProvider) -> String {
        activeSocialProvider == provider
            ? "Signing in with \(provider.displayName)…"
            : "Continue with \(provider.displayName)"
    }

    private func authError(_ message: String) -> some View {
        HStack(alignment: .top, spacing: 9) {
            Image(systemName: "exclamationmark.circle.fill")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(errorInk)
                .accessibilityHidden(true)

            Text(message)
                .font(.footnote.weight(.medium))
                .foregroundStyle(ink)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(
            errorInk.opacity(isDark ? 0.13 : 0.08),
            in: RoundedRectangle(cornerRadius: 13, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .strokeBorder(errorInk.opacity(isDark ? 0.24 : 0.16), lineWidth: 1)
        }
            .accessibilityLabel(message)
            .accessibilityAddTraits(.updatesFrequently)
            .accessibilityIdentifier("authErrorMessage")
            .accessibilityFocused($focusedAuthError)
    }

    private func fieldError(for field: FocusedField) -> String? {
        guard errorField == field else { return nil }
        return errorMessage
    }

    private func clearAuthError() {
        errorMessage = nil
        errorField = nil
        errorProvider = nil
        signInConfirmationMessage = nil
        focusedAuthError = false
    }

    @MainActor
    private func showAuthError(
        _ message: String,
        for field: FocusedField? = nil,
        provider: NativeSocialAuthProvider? = nil
    ) {
        errorMessage = message
        errorField = field
        errorProvider = provider
        if let field {
            focusedField = field
        }
        Task { @MainActor in
            await Task.yield()
            focusedAuthError = true
        }
    }

    private func emailSignInError(_ error: Error) -> String {
        let message = NativeAuthErrorMessages.emailSignIn(error)
        return NativeEmailSignInErrorCopyPolicy.message(
            message,
            recoveryEnabled: NativeEmailAuthConfiguration.recoveryEnabled,
            googleSignInAvailable: canSignInWithGoogle,
            appleSignInAvailable: canSignInWithApple
        )
    }

    private func authPill(_ title: String, dark: Bool = false, black: Bool = false,
                         isLoading: Bool = false,
                         action: @escaping () -> Void) -> some View {
        let foreground: Color = black ? .white : (dark ? (isDark ? CosignTheme.darkCanvas : .white) : ink)
        let background: Color = black ? .black : (dark ? (isDark ? CosignTheme.darkAppearanceAccent : CosignTheme.purple) : surface)

        return Button(action: action) {
            HStack(spacing: 10) {
                if isLoading {
                    ProgressView()
                        .tint(foreground)
                        .accessibilityHidden(true)
                }
                Text(title)
                    .font(.subheadline.weight(.semibold))
            }
                .frame(maxWidth: .infinity, minHeight: 54)
                .contentShape(Capsule())
                .foregroundStyle(foreground)
                .background(background, in: Capsule())
                .overlay(Capsule().stroke(dark ? .clear : border, lineWidth: 1))
        }
        .buttonStyle(AuthPillButtonStyle())
        .accessibilityAddTraits(isLoading ? .updatesFrequently : [])
    }

    @MainActor
    private func beginEmailSignIn() {
        clearAuthError()
        showingEmailForm = true
        Task { @MainActor in
            await Task.yield()
            guard showingEmailForm, !showingSignupForm, !showingRecoveryRequest else { return }
            focusedField = .email
        }
    }

    @MainActor
    private func signIn() async {
        guard !busy else { return }
        guard canSignInWithEmail else {
            showAuthError(accountServiceAvailable
                ? "Email sign-in isn’t available."
                : accountAvailabilityMessage)
            return
        }
        let address = email.trimmingCharacters(in: .whitespacesAndNewlines)
        guard address.range(of: #"^[^\s@]+@[^\s@]+\.[^\s@]+$"#, options: .regularExpression) != nil else {
            showAuthError("Enter a valid email address.", for: .email)
            return
        }
        guard !password.isEmpty else {
            showAuthError("Enter your password.", for: .password)
            return
        }

        busy = true
        clearAuthError()
        resendExistingConfirmationAvailable = false
        defer { busy = false }
        do {
            // The SDK only returns here after the server has issued a session.
            // Avoid a second network round-trip that can strand a valid session
            // behind a misleading sign-in error when connectivity drops.
            let ownerID = try await EmailAuthService.signIn(
                email: address,
                password: password,
                referralCode: referralCode
            )
            onReferralCodeConsumed()
            focusedField = nil
            password = ""
            onAuthenticated(ownerID)
        } catch {
            resendExistingConfirmationAvailable = isEmailNotConfirmed(error)
            if resendExistingConfirmationAvailable { rememberSignupConfirmation() }
            showAuthError(emailSignInError(error), for: .password)
        }
    }

    private func isEmailNotConfirmed(_ error: Error) -> Bool {
        guard let authError = error as? AuthError else { return false }
        if case .emailNotConfirmed = authError.errorCode { return true }
        return false
    }

    @MainActor
    private func resendSignInConfirmation() async {
        guard !busy else { return }
        guard let address = NativeEmailSignupConfirmationPolicy.normalizedEmail(email) else {
            showAuthError("Enter a valid email address.", for: .email)
            return
        }
        guard accountServiceAvailable,
              NativeEmailAuthConfiguration.signupEnabled,
              let redirectTo = NativeEmailAuthConfiguration.signupConfirmationRedirectURL else {
            showAuthError("Email confirmation isn’t available.")
            return
        }

        busy = true
        clearAuthError()
        defer { busy = false }
        do {
            try await EmailAuthService.resendSignupConfirmation(email: address, redirectTo: redirectTo)
            rememberSignupConfirmation()
            focusedField = nil
            signInConfirmationMessage = "If confirmation is still needed, we sent a new link to \(address)."
        } catch {
            showAuthError(NativeAuthErrorMessages.emailDelivery(error))
        }
    }

    @MainActor
    private func requestRecovery() async {
        guard !busy else { return }
        let address = email.trimmingCharacters(in: .whitespacesAndNewlines)
        guard address.range(of: #"^[^\s@]+@[^\s@]+\.[^\s@]+$"#, options: .regularExpression) != nil else {
            showAuthError("Enter a valid email address.", for: .email)
            return
        }
        guard NativeEmailAuthConfiguration.recoveryEnabled,
              let redirectTo = NativeEmailAuthConfiguration.recoveryRedirectURL else {
            showAuthError(NativeEmailAuthConfiguration.recoveryUnavailableMessage)
            return
        }

        busy = true
        clearAuthError()
        defer { busy = false }
        do {
            try await EmailAuthService.requestPasswordRecovery(email: address, redirectTo: redirectTo)
            focusedField = nil
            email = address
            recoveryEmailSent = true
        } catch {
            showAuthError(NativeAuthErrorMessages.emailDelivery(error), for: .email)
        }
    }

    @MainActor
    private func signUp() async {
        guard !busy else { return }
        guard let address = NativeEmailSignupConfirmationPolicy.normalizedEmail(email) else {
            showAuthError("Enter a valid email address.", for: .email)
            return
        }
        guard password.count >= 8 else {
            showAuthError("Use a password with at least 8 characters.", for: .password)
            return
        }
        guard password == passwordConfirmation else {
            showAuthError("The passwords do not match.", for: .passwordConfirmation)
            return
        }
        guard accountServiceAvailable,
              NativeEmailAuthConfiguration.signupEnabled,
              let redirectTo = NativeEmailAuthConfiguration.signupConfirmationRedirectURL else {
            showAuthError("Account creation is unavailable.")
            return
        }

        busy = true
        clearAuthError()
        resendExistingConfirmationAvailable = false
        defer { busy = false }
        do {
            let outcome = try await EmailAuthService.signUp(
                email: address,
                password: password,
                redirectTo: redirectTo,
                referralCode: referralCode
            )
            // Keep the signup confirmation screen selected even when this
            // referral intent is consumed after Supabase accepts the request.
            showingSignupForm = true
            onReferralCodeConsumed()
            switch outcome {
            case .confirmationRequired:
                rememberSignupConfirmation()
                focusedField = nil
                email = address
                password = ""
                passwordConfirmation = ""
                signupConfirmationSent = true
                signupConfirmationResendRequested = false
                signupConfirmationResumeStep = nil
            case .authenticated(userID: let ownerID):
                focusedField = nil
                password = ""
                passwordConfirmation = ""
                onAuthenticated(ownerID)
            }
        } catch {
            resendExistingConfirmationAvailable = isExistingAccountCreationError(error)
            showAuthError(
                NativeAuthErrorMessages.accountCreation(error),
                for: accountCreationErrorField(error)
            )
        }
    }

    private func isExistingAccountCreationError(_ error: Error) -> Bool {
        guard let authError = error as? AuthError else { return false }
        switch authError.errorCode {
        case .emailExists, .userAlreadyExists:
            return true
        default:
            return false
        }
    }

    private func accountCreationErrorField(_ error: Error) -> FocusedField? {
        guard let authError = error as? AuthError else { return nil }
        switch authError.errorCode {
        case .weakPassword:
            return .password
        case .emailExists, .userAlreadyExists:
            return .email
        default:
            return nil
        }
    }

    @MainActor
    private func resendSignupConfirmation() async {
        guard !busy, signupConfirmationResumeStep != .waitingForLink else { return }
        guard let address = NativeEmailSignupConfirmationPolicy.normalizedEmail(email) else {
            showAuthError("Enter a valid email address.", for: .email)
            return
        }
        guard accountServiceAvailable,
              NativeEmailAuthConfiguration.signupEnabled,
              let redirectTo = NativeEmailAuthConfiguration.signupConfirmationRedirectURL else {
            showAuthError("Email confirmation isn’t available.")
            return
        }

        busy = true
        clearAuthError()
        defer { busy = false }
        do {
            try await EmailAuthService.resendSignupConfirmation(email: address, redirectTo: redirectTo)
            rememberSignupConfirmation()
            focusedField = nil
            email = address
            password = ""
            passwordConfirmation = ""
            signupConfirmationSent = true
            signupConfirmationResendRequested = true
            signupConfirmationResumeStep = nil
        } catch {
            showAuthError(NativeAuthErrorMessages.emailDelivery(error))
        }
    }

    @MainActor
    private func signInWithSocialProvider(_ provider: NativeSocialAuthProvider) async {
        guard !busy else { return }
        guard NativeSocialAuthConfiguration.isEnabled(provider) else {
            showAuthError("\(provider.displayName) sign-in isn’t available.", provider: provider)
            return
        }

        busy = true
        clearAuthError()
        activeSocialProvider = provider
        defer { busy = false }
        do {
            let ownerID = try await NativeSocialAuthService.signIn(
                provider,
                referralCode: referralCode
            )
            onReferralCodeConsumed()
            activeSocialProvider = nil
            password = ""
            onAuthenticated(ownerID)
        } catch is CancellationError {
            activeSocialProvider = nil
            clearAuthError()
        } catch {
            activeSocialProvider = nil
            showAuthError(
                NativeAuthErrorMessages.socialSignIn(provider, error: error),
                provider: provider
            )
        }
    }
}

private struct AuthPillButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(!isEnabled ? 0.72 : configuration.isPressed ? 0.88 : 1)
            .scaleEffect(configuration.isPressed && isEnabled && !reduceMotion ? 0.99 : 1)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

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
            .background(isDark ? CosignTheme.darkSurface : CosignTheme.surface, in: RoundedRectangle(cornerRadius: 15))
            .overlay(RoundedRectangle(cornerRadius: 15).stroke(isDark ? CosignTheme.darkBorder : CosignTheme.lavenderWash, lineWidth: 1))
    }
}

extension View {
    func authField(isDark: Bool) -> some View { modifier(AuthFieldStyle(isDark: isDark)) }
}
