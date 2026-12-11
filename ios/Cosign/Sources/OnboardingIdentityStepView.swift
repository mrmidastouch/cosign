import SwiftUI
import Supabase

struct CreatorIdentityStepView: View {
    let appearance: CosignAppearance
    let onBack: () -> Void
    let onCreate: (String, String) async throws -> CreatorSignupIdentity
    let onCreated: (CreatorSignupIdentity) -> Void
    let onResumeExistingSetup: () async -> Void

    var body: some View {
        IdentityStepView(
            role: .creator,
            appearance: appearance,
            onBack: onBack,
            onCreate: onCreate,
            onCreated: onCreated,
            onResumeExistingSetup: onResumeExistingSetup
        )
    }
}

struct BrandIdentityStepView: View {
    let appearance: CosignAppearance
    let onBack: () -> Void
    let onCreate: (String, String) async throws -> BrandSignupIdentity
    let onCreated: (BrandSignupIdentity) -> Void
    let onResumeExistingSetup: () async -> Void

    var body: some View {
        IdentityStepView(
            role: .brand,
            appearance: appearance,
            onBack: onBack,
            onCreate: onCreate,
            onCreated: onCreated,
            onResumeExistingSetup: onResumeExistingSetup
        )
    }
}

struct OnboardingIdentityCorrectionView: View {
    let role: SignupRole
    let appearance: CosignAppearance
    let identity: OnboardingProfileIdentity
    let workspaceID: UUID?
    let onReturnToReview: () -> Void

    var body: some View {
        IdentityStepView(
            role: role, appearance: appearance, initialIdentity: identity,
            onBack: onReturnToReview,
            onCreate: { name, handle in
                try await OnboardingDraftService.saveUnpublishedIdentity(
                    identity, workspaceID: workspaceID, name: name, handle: handle
                )
            },
            onCreated: { _ in onReturnToReview() },
            onResumeExistingSetup: { onReturnToReview() }
        )
    }
}

private struct IdentityStepView<Result: Sendable>: View {
    private enum FocusedField: Hashable {
        case name
        case handle
    }

    let role: SignupRole
    let appearance: CosignAppearance
    let onBack: () -> Void
    let onCreate: (String, String) async throws -> Result
    let onCreated: (Result) -> Void
    let onResumeExistingSetup: () async -> Void
    let isCorrection: Bool

    @State private var name = ""
    @State private var handle = ""
    @State private var issues: [String: String] = [:]
    @State private var errorMessage: String?
    @State private var isSaving = false
    @FocusState private var focusedField: FocusedField?

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    init(
        role: SignupRole, appearance: CosignAppearance, initialIdentity: OnboardingProfileIdentity? = nil,
        onBack: @escaping () -> Void, onCreate: @escaping (String, String) async throws -> Result,
        onCreated: @escaping (Result) -> Void, onResumeExistingSetup: @escaping () async -> Void
    ) {
        self.role = role
        self.appearance = appearance
        self.onBack = onBack
        self.onCreate = onCreate
        self.onCreated = onCreated
        self.onResumeExistingSetup = onResumeExistingSetup
        isCorrection = initialIdentity != nil
        _name = State(initialValue: initialIdentity?.display_name ?? "")
        _handle = State(initialValue: initialIdentity?.handle ?? "")
        _errorMessage = State(initialValue: isCorrection ? PublicProfileTextRejection.identity.localizedDescription : nil)
    }

    private var isBrand: Bool { role == .brand }
    private var isDark: Bool { appearance == .dark }
    private var ink: Color { isDark ? CosignTheme.darkInk : CosignTheme.ink }
    private var muted: Color { isDark ? CosignTheme.darkMuted : CosignTheme.muted }
    private var accent: Color {
        if isDark { return CosignTheme.darkAppearanceAccent }
        return isBrand ? CosignTheme.appearanceAccent : CosignTheme.purple
    }
    private var identityFormShape: RoundedRectangle {
        RoundedRectangle(cornerRadius: CosignTheme.featuredRadius, style: .continuous)
    }
    private var backButton: some View {
        CosignBackButton(title: "Back", isDark: isDark) {
            focusedField = nil
            onBack()
        }
        .disabled(isSaving)
    }

    var body: some View {
        ZStack {
            CosignOnboardingBackground(isDark: isDark)

            GeometryReader { geometry in
                let compact = geometry.size.height < 720 || dynamicTypeSize.isAccessibilitySize
                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 0) {
                            Group {
                                if dynamicTypeSize.isAccessibilitySize {
                                    VStack(spacing: 4) {
                                        CosignCenteredWordmark(isDark: isDark, width: 118)
                                            .frame(maxWidth: .infinity, minHeight: 44, maxHeight: 44)
                                        HStack {
                                            backButton
                                            Spacer(minLength: 0)
                                        }
                                    }
                                } else {
                                    ZStack {
                                        HStack {
                                            backButton
                                            Spacer(minLength: 0)
                                        }
                                        CosignCenteredWordmark(isDark: isDark, width: 118)
                                            .allowsHitTesting(false)
                                    }
                                    .frame(minHeight: 44)
                                }
                            }
                            .padding(.bottom, compact ? 12 : 16)

                            identityHeading
                                .padding(.bottom, compact ? 14 : 18)

                            identityFields
                        }
                        .frame(maxWidth: 560)
                        .frame(
                            maxWidth: .infinity,
                            minHeight: geometry.size.height,
                            alignment: .top
                        )
                        .padding(.horizontal, CosignTheme.mobileContentInset)
                        .padding(.top, compact ? 10 : 14)
                        .padding(.bottom, 16)
                    }
                    .scrollIndicators(.hidden)
                    .scrollDismissesKeyboard(.interactively)
                    .scrollBounceBehavior(.basedOnSize)
                    .onChange(of: focusedField) { _, field in
                        guard let field else { return }
                        withAnimation(.easeInOut(duration: 0.18)) {
                            proxy.scrollTo(field, anchor: .center)
                        }
                    }
                }
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            continueDock
        }
        .preferredColorScheme(isDark ? .dark : .light)
    }

    private var identityHeading: some View {
        Text("Public profile")
            .font(.system(.largeTitle, design: .rounded, weight: .bold))
            .tracking(-1.15)
            .foregroundStyle(ink)
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityAddTraits(.isHeader)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var identityFields: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 8) {
                identityFieldHeading(
                    symbol: isBrand ? "building.2" : "person.crop.circle",
                    title: isBrand ? "Company name" : "Display name"
                )

                TextField(
                    text: $name,
                    prompt: Text(isBrand ? "e.g. Studio North" : "e.g. Alex Rivera").foregroundColor(muted)
                ) {
                    Text(isBrand ? "Company name" : "Display name")
                }
                .textContentType(isBrand ? .organizationName : .name)
                .textInputAutocapitalization(.words)
                .submitLabel(.next)
                .focused($focusedField, equals: .name)
                .id(FocusedField.name)
                .onSubmit { focusedField = .handle }
                .fieldStyle(hasError: issues["displayName"] != nil, isDark: isDark)
                .disabled(isSaving)
                .accessibilityLabel(isBrand ? "Company name" : "Display name")
                .accessibilityHint(isBrand ? "Shown on your Brand workspace." : "Shown on your Creator profile.")
                .onChange(of: name) { _, _ in
                    issues.removeValue(forKey: "displayName")
                    errorMessage = nil
                }

                if let issue = issues["displayName"] {
                    Text(issue)
                        .font(.footnote)
                        .foregroundStyle(isDark ? CosignTheme.darkErrorInk : CosignTheme.errorInk)
                        .accessibilityAddTraits(.updatesFrequently)
                }
            }

            VStack(alignment: .leading, spacing: 8) {
                identityFieldHeading(
                    symbol: "at",
                    title: "Cosign handle"
                )

                TextField(text: $handle, prompt: Text("yourname").foregroundColor(muted)) {
                    Text("Cosign handle")
                }
                .textContentType(.nickname)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.done)
                .focused($focusedField, equals: .handle)
                .id(FocusedField.handle)
                .onSubmit { Task { await submit() } }
                .fieldStyle(hasError: issues["handle"] != nil, isDark: isDark)
                .disabled(isSaving)
                .accessibilityLabel("Cosign handle")
                .onChange(of: handle) { _, _ in
                    issues.removeValue(forKey: "handle")
                    errorMessage = nil
                }

                Text(issues["handle"] ?? "Unique across Cosign.")
                    .font(.footnote)
                    .foregroundStyle(issues["handle"] == nil
                                     ? muted
                                     : (isDark ? CosignTheme.darkErrorInk : CosignTheme.errorInk))
                    .accessibilityAddTraits(issues["handle"] == nil ? [] : .updatesFrequently)
            }
        }
        .padding(18)
        .background {
            if isDark {
                identityFormShape.fill(.ultraThinMaterial)
                    .overlay { identityFormShape.fill(CosignTheme.darkSurface.opacity(0.7)) }
            } else {
                identityFormShape.fill(CosignTheme.contentGlassWash)
                }
        }
        .overlay {
            if isDark {
                identityFormShape.strokeBorder(CosignTheme.darkSoftBorder, lineWidth: 1)
            } else {
                identityFormShape.strokeBorder(CosignTheme.contentGlassBorder, lineWidth: 1)
            }
        }
        .shadow(color: accent.opacity(isDark ? 0.08 : 0.055), radius: 22, x: 0, y: 11)
    }

    private func identityFieldHeading(symbol: String, title: String) -> some View {
        HStack(spacing: 11) {
            Image(systemName: symbol)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(accent)
                .frame(width: 36, height: 36)
                .background(accent.opacity(isDark ? 0.18 : 0.09), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(accent.opacity(isDark ? 0.32 : 0.16), lineWidth: 1))
                .accessibilityHidden(true)
            Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(ink)
        }
    }

    private var continueDock: some View {
        VStack(spacing: 10) {
            if let errorMessage {
                feedbackLine(errorMessage)
                    .accessibilityAddTraits(.updatesFrequently)
            }

            Button {
                Task { await submit() }
            } label: {
                HStack(spacing: 10) {
                    Spacer(minLength: 0)
                    Text(isSaving ? "Saving…" : (isCorrection ? "Save and return to review" : "Continue"))
                        .font(.headline.weight(.semibold))
                    if isSaving {
                        ProgressView()
                            .tint(.white)
                            .accessibilityHidden(true)
                    } else {
                        Image(systemName: "arrow.right")
                            .font(.subheadline.weight(.semibold))
                            .accessibilityHidden(true)
                    }
                    Spacer(minLength: 0)
                }
                .frame(maxWidth: .infinity, minHeight: 56)
                .foregroundStyle(isDark ? CosignTheme.darkCanvas : .white)
                .background(accent, in: Capsule())
                .overlay {
                    Capsule().strokeBorder(.white.opacity(isDark ? 0.2 : 0.24), lineWidth: 1)
                }
                .shadow(color: accent.opacity(0.23), radius: 15, y: 7)
            }
            .buttonStyle(.plain)
            .disabled(isSaving)
            .accessibilityHint(isCorrection ? "Save your updated name and handle." : "Create your profile and continue.")
        }
        .frame(maxWidth: 560)
        .padding(.horizontal, CosignTheme.mobileContentInset)
        .padding(.top, 12)
        .padding(.bottom, 8)
        .frame(maxWidth: .infinity)
        .cosignStickyActionBarSurface(isDark: isDark)
    }

    private func feedbackLine(_ message: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "exclamationmark.circle.fill")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(isDark ? CosignTheme.darkErrorInk : CosignTheme.errorInk)
                .accessibilityHidden(true)
            Text(message)
                .font(.footnote.weight(.medium))
                .foregroundStyle(ink)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 11)
        .padding(.vertical, 9)
        .background(
            (isDark ? CosignTheme.darkErrorInk : CosignTheme.errorInk).opacity(isDark ? 0.12 : 0.08),
            in: RoundedRectangle(cornerRadius: 12, style: .continuous)
        )
    }

    @MainActor
    private func submit() async {
        guard !isSaving else { return }
        let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanHandle = handle.trimmingCharacters(in: .whitespacesAndNewlines)
        let validation = OnboardingValidation.identity(handle: cleanHandle, displayName: cleanName)
        issues = Dictionary(uniqueKeysWithValues: validation.map { ($0.field, $0.message) })
        errorMessage = nil
        guard validation.isEmpty else {
            focusedField = issues["displayName"] == nil ? .handle : .name
            return
        }

        focusedField = nil
        isSaving = true
        defer { isSaving = false }
        do {
            let identity = try await onCreate(cleanName, cleanHandle)
            onCreated(identity)
        } catch let error as OnboardingValidationError {
            issues = Dictionary(uniqueKeysWithValues: error.issues.map { ($0.field, $0.message) })
            focusedField = issues["displayName"] == nil ? .handle : .name
        } catch is SignupIdentityMismatchError {
            // An idempotent signup RPC can return an existing identity. If its
            // saved details differ from this form, resume the server-owned setup
            // instead of leaving the user on a form that can only mismatch.
            await onResumeExistingSetup()
        } catch is SignupRoleConflictError {
            errorMessage = "This account uses a different Cosign role. Sign in to continue."
        } catch let error as PostgrestError where PublicProfileTextRejection(
            postgresCode: error.code, message: error.message
        ) == .identity {
            errorMessage = PublicProfileTextRejection.identity.localizedDescription
        } catch let error as PostgrestError where error.code == "23505" {
            issues["handle"] = "That handle is unavailable. Choose another."
            focusedField = .handle
        } catch let error as PostgrestError where isCorrection && error.code == "40001" {
            errorMessage = "Your name or handle changed. Return to review to load the latest details."
        } catch {
            errorMessage = "Couldn’t save your identity. Try again."
        }
    }
}

private struct IdentityFieldStyle: ViewModifier {
    let hasError: Bool
    let isDark: Bool

    func body(content: Content) -> some View {
        content
            .font(.body)
            .foregroundStyle(isDark ? CosignTheme.darkInk : CosignTheme.ink)
            .padding(.horizontal, 15)
            .frame(minHeight: 54)
            .background(isDark ? CosignTheme.darkSoftSurface : CosignTheme.softSurface,
                        in: RoundedRectangle(cornerRadius: CosignTheme.fieldRadius, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: CosignTheme.fieldRadius, style: .continuous)
                    .stroke(hasError ? (isDark ? CosignTheme.darkErrorInk : CosignTheme.errorInk) : CosignTheme.controlBorder(isDark: isDark), lineWidth: 1)
            }
    }
}

private extension View {
    func fieldStyle(hasError: Bool, isDark: Bool) -> some View {
        modifier(IdentityFieldStyle(hasError: hasError, isDark: isDark))
    }
}
