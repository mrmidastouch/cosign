import SwiftUI
import Supabase

struct CreatorIdentityStepView: View {
    let appearance: CosignAppearance
    let onCreate: (String, String) async throws -> CreatorSignupIdentity
    let onCreated: (CreatorSignupIdentity) -> Void

    var body: some View {
        IdentityStepView(
            role: .creator,
            appearance: appearance,
            onCreate: onCreate,
            onCreated: onCreated
        )
    }
}

struct BrandIdentityStepView: View {
    let appearance: CosignAppearance
    let onCreate: (String, String) async throws -> BrandSignupIdentity
    let onCreated: (BrandSignupIdentity) -> Void

    var body: some View {
        IdentityStepView(
            role: .brand,
            appearance: appearance,
            onCreate: onCreate,
            onCreated: onCreated
        )
    }
}

private struct IdentityStepView<Result: Sendable>: View {
    let role: SignupRole
    let appearance: CosignAppearance
    let onCreate: (String, String) async throws -> Result
    let onCreated: (Result) -> Void

    @State private var name = ""
    @State private var handle = ""
    @State private var issues: [String: String] = [:]
    @State private var errorMessage: String?
    @State private var isSaving = false

    private var isBrand: Bool { role == .brand }
    private var isDark: Bool { appearance == .dark }
    private var ink: Color { isDark ? CosignTheme.darkInk : CosignTheme.ink }
    private var muted: Color { isDark ? CosignTheme.darkMuted : CosignTheme.muted }

    var body: some View {
        ZStack {
            (isDark ? CosignTheme.darkCanvas : CosignTheme.canvas).ignoresSafeArea()

            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    CosignCenteredWordmark(isDark: isDark).padding(.bottom, 46)

                    Text("Getting started · \(isBrand ? "Brand" : "Creator")")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(muted)
                        .padding(.bottom, 16)

                    Text(isBrand ? "Tell us about your brand" : "Tell us about you")
                        .font(.largeTitle.weight(.bold))
                        .tracking(-1.1)
                        .foregroundStyle(ink)
                        .fixedSize(horizontal: false, vertical: true)

                    Text(isBrand
                         ? "Start with your company name and public Cosign handle."
                         : "Start with your name and public Cosign handle.")
                        .font(.subheadline)
                        .foregroundStyle(muted)
                        .padding(.top, 12)
                        .padding(.bottom, 28)

                    VStack(alignment: .leading, spacing: 9) {
                        Text(isBrand ? "Brand or company name" : "Display name")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(ink)
                        TextField(
                            text: $name,
                            prompt: Text(isBrand ? "Brand or company name" : "Display name").foregroundColor(muted)
                        ) {
                            Text(isBrand ? "Brand or company name" : "Display name")
                        }
                            .textContentType(isBrand ? .organizationName : .name)
                            .textInputAutocapitalization(.words)
                            .fieldStyle(hasError: issues["displayName"] != nil, isDark: isDark)
                            .disabled(isSaving)
                            .onChange(of: name) { _, _ in issues.removeValue(forKey: "displayName") }
                        if let issue = issues["displayName"] {
                            Text(issue).font(.footnote).foregroundStyle(Color.red)
                        }
                    }
                    .padding(.bottom, 18)

                    VStack(alignment: .leading, spacing: 9) {
                        Text("Cosign handle")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(ink)
                        TextField(text: $handle, prompt: Text("Cosign handle").foregroundColor(muted)) {
                            Text("Cosign handle")
                        }
                            .textContentType(.nickname)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .fieldStyle(hasError: issues["handle"] != nil, isDark: isDark)
                            .disabled(isSaving)
                            .onChange(of: handle) { _, _ in issues.removeValue(forKey: "handle") }
                        Text(issues["handle"] ?? "Your handle is unique across Cosign.")
                            .font(.footnote)
                            .foregroundStyle(issues["handle"] == nil ? muted : .red)
                    }

                    if let errorMessage {
                        Text(errorMessage)
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(.red)
                            .accessibilityAddTraits(.updatesFrequently)
                            .padding(.top, 16)
                    }

                    Button {
                        Task { await submit() }
                    } label: {
                        Text(isSaving ? "Saving…" : "Continue")
                            .font(.headline)
                            .frame(maxWidth: .infinity, minHeight: 54)
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.white)
                    .background(CosignTheme.purple, in: Capsule())
                    .disabled(isSaving)
                    .padding(.top, 30)
                }
                .frame(maxWidth: 540, alignment: .leading)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 24)
                .padding(.top, 54)
                .padding(.bottom, 48)
            }
            .scrollIndicators(.hidden)
        }
        .preferredColorScheme(isDark ? .dark : .light)
    }

    @MainActor
    private func submit() async {
        guard !isSaving else { return }
        let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanHandle = handle.trimmingCharacters(in: .whitespacesAndNewlines)
        let validation = OnboardingValidation.identity(handle: cleanHandle, displayName: cleanName)
        issues = Dictionary(uniqueKeysWithValues: validation.map { ($0.field, $0.message) })
        errorMessage = nil
        guard validation.isEmpty else { return }

        isSaving = true
        defer { isSaving = false }
        do {
            let identity = try await onCreate(cleanName, cleanHandle)
            onCreated(identity)
        } catch let error as OnboardingValidationError {
            issues = Dictionary(uniqueKeysWithValues: error.issues.map { ($0.field, $0.message) })
        } catch is SignupIdentityMismatchError {
            errorMessage = "This account already has different identity details. Reload to resume setup."
        } catch is SignupRoleConflictError {
            errorMessage = "This account already has a different Cosign role. Sign in to continue with that account."
        } catch let error as PostgrestError where error.code == "23505" {
            issues["handle"] = "That handle is unavailable. Choose another."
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
            .padding(.horizontal, 18)
            .frame(minHeight: 54)
            .background(isDark ? CosignTheme.darkSurface : .white, in: RoundedRectangle(cornerRadius: 15))
            .overlay {
                RoundedRectangle(cornerRadius: 15)
                    .stroke(hasError ? Color.red : (isDark ? Color.white.opacity(0.16) : CosignTheme.lavenderWash), lineWidth: 1)
            }
    }
}

private extension View {
    func fieldStyle(hasError: Bool, isDark: Bool) -> some View {
        modifier(IdentityFieldStyle(hasError: hasError, isDark: isDark))
    }
}
