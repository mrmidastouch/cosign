import SwiftUI

/// A local, non-persistent walkthrough of the approved Creator and Brand signup sequence.
/// It exists so the preview can show the onboarding screens before auth callbacks are configured.
struct SignupJourneyPreviewView: View {
    private enum Step {
        case role
        case appearance(SignupRole)
        case identity(SignupRole)
        case nextSteps(SignupRole)
    }

    let onDismiss: () -> Void

    @State private var step: Step = .role
    @State private var appearance: CosignAppearance = .light
    @State private var displayName = ""
    @State private var handle = ""
    @State private var identityIssues: [String: String] = [:]

    var body: some View {
        Group {
            switch step {
            case .role:
                OnboardingRoleChoiceView { role in
                    step = .appearance(role)
                }
                .overlay(alignment: .topLeading) {
                    backButton("Back to welcome", action: onDismiss)
                }
            case .appearance(let role):
                OnboardingAppearanceChoiceView(
                    initialAppearance: appearance,
                    onSave: { selected in
                        appearance = selected
                        return selected
                    },
                    onContinue: { step = .identity(role) }
                )
                .overlay(alignment: .topLeading) {
                    backButton("Back to roles") { step = .role }
                }
            case .identity(let role):
                identityStep(role)
                    .overlay(alignment: .topLeading) {
                        backButton("Back") { step = .appearance(role) }
                    }
            case .nextSteps(let role):
                nextSteps(role)
                    .overlay(alignment: .topLeading) {
                        backButton("Back") { step = .identity(role) }
                    }
            }
        }
        .overlay(alignment: .topTrailing) {
            Text("PREVIEW ONLY")
                .font(.caption2.weight(.bold))
                .tracking(0.7)
                .foregroundStyle(CosignTheme.appearanceAccent)
                .padding(.horizontal, 11)
                .frame(minHeight: 32)
                .background(.white.opacity(0.96), in: Capsule())
                .overlay(Capsule().stroke(CosignTheme.lavenderWash, lineWidth: 1))
                .padding(.trailing, 14)
                .padding(.top, 9)
                .accessibilityLabel("Preview only. Nothing is saved.")
        }
        .preferredColorScheme(appearance == .dark ? .dark : .light)
    }

    private func identityStep(_ role: SignupRole) -> some View {
        let isBrand = role == .brand

        return ZStack {
            (appearance == .dark ? CosignTheme.darkCanvas : CosignTheme.canvas)
                .ignoresSafeArea()

            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    CosignCenteredWordmark(isDark: appearance == .dark)
                        .padding(.bottom, 34)

                    Text("Getting started · \(isBrand ? "Brand" : "Creator")")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(muted)
                        .padding(.bottom, 14)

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
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 11)
                        .padding(.bottom, 24)

                    identityField(
                        title: isBrand ? "Brand or company name" : "Display name",
                        placeholder: isBrand ? "Brand or company name" : "Display name",
                        text: $displayName,
                        issue: identityIssues["displayName"],
                        contentType: isBrand ? .organizationName : .name
                    )

                    identityField(
                        title: "Cosign handle",
                        placeholder: "Choose a public handle",
                        text: $handle,
                        issue: identityIssues["handle"],
                        contentType: .nickname,
                        isHandle: true
                    )
                    .padding(.top, 17)

                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: "eye")
                            .foregroundStyle(appearance == .dark ? CosignTheme.darkAppearanceAccent : CosignTheme.purple)
                        Text("This walkthrough keeps your entries on this screen only. It does not create or save an account.")
                            .font(.footnote)
                            .foregroundStyle(muted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(appearance == .dark ? CosignTheme.darkSurface : .white, in: RoundedRectangle(cornerRadius: 14))
                    .padding(.top, 23)

                    Button("Preview the next steps") {
                        let issues = OnboardingValidation.identity(handle: handle, displayName: displayName)
                        identityIssues = Dictionary(uniqueKeysWithValues: issues.map { ($0.field, $0.message) })
                        if issues.isEmpty { step = .nextSteps(role) }
                    }
                    .font(.headline)
                    .frame(maxWidth: .infinity, minHeight: 54)
                    .foregroundStyle(appearance == .dark ? CosignTheme.darkCanvas : .white)
                    .background(appearance == .dark ? CosignTheme.darkAppearanceAccent : CosignTheme.purple, in: Capsule())
                    .padding(.top, 22)
                }
                .frame(maxWidth: 540, alignment: .leading)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 24)
                .padding(.top, 54)
                .padding(.bottom, 40)
            }
            .scrollIndicators(.hidden)
        }
        .preferredColorScheme(appearance == .dark ? .dark : .light)
    }

    private func identityField(
        title: String,
        placeholder: String,
        text: Binding<String>,
        issue: String?,
        contentType: UITextContentType,
        isHandle: Bool = false
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(ink)
            TextField(placeholder, text: text,
                      prompt: Text(placeholder).foregroundColor(muted))
                .textContentType(contentType)
                .textInputAutocapitalization(isHandle ? .never : .words)
                .autocorrectionDisabled(isHandle)
                .font(.body)
                .foregroundStyle(ink)
                .tint(appearance == .dark ? CosignTheme.darkAppearanceAccent : CosignTheme.purple)
                .padding(.horizontal, 16)
                .frame(minHeight: 54)
                .background(appearance == .dark ? CosignTheme.darkSurface : .white, in: RoundedRectangle(cornerRadius: 15))
                .overlay(RoundedRectangle(cornerRadius: 15).stroke(
                    issue == nil
                        ? (appearance == .dark ? CosignTheme.darkBorder : CosignTheme.lavenderWash)
                        : (appearance == .dark ? CosignTheme.darkErrorInk : CosignTheme.errorInk),
                    lineWidth: 1
                ))
                .accessibilityLabel(title)
            if let issue {
                Text(issue)
                    .font(.footnote)
                    .foregroundStyle(appearance == .dark ? CosignTheme.darkErrorInk : CosignTheme.errorInk)
            } else if isHandle {
                Text("Your handle is unique across Cosign.")
                    .font(.footnote)
                    .foregroundStyle(muted)
            }
        }
        .onChange(of: text.wrappedValue) { _, _ in
            identityIssues.removeValue(forKey: isHandle ? "handle" : "displayName")
        }
    }

    private func nextSteps(_ role: SignupRole) -> some View {
        let isBrand = role == .brand
        let steps = isBrand
            ? ["Company details and logo", "Work email, website, and focus", "Campaign interests", "Partnership goals and review"]
            : ["Profile photo and social accounts", "Experience and campaign types", "Niches and Creative Signature", "Work examples and review"]

        return ZStack {
            (appearance == .dark ? CosignTheme.darkCanvas : CosignTheme.canvas)
                .ignoresSafeArea()

            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    CosignCenteredWordmark(isDark: appearance == .dark)
                        .padding(.bottom, 34)

                    Text("\(isBrand ? "Brand" : "Creator") setup · Your next steps")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(muted)
                        .padding(.bottom, 14)

                    Text(isBrand ? "Build your brand space." : "Make your work easy to discover.")
                        .font(.largeTitle.weight(.bold))
                        .tracking(-1.1)
                        .foregroundStyle(ink)
                        .fixedSize(horizontal: false, vertical: true)

                    Text(isBrand
                         ? "Set up a clear home for your company and future creator partnerships."
                         : "Bring your profile, creative style, and past work together in one place.")
                        .font(.subheadline)
                        .foregroundStyle(muted)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 11)
                        .padding(.bottom, 24)

                    VStack(spacing: 0) {
                        ForEach(Array(steps.enumerated()), id: \.offset) { index, title in
                            HStack(alignment: .top, spacing: 14) {
                                Text("\(index + 1)")
                                    .font(.subheadline.weight(.bold))
                                    .foregroundStyle(appearance == .dark ? CosignTheme.darkAppearanceAccent : CosignTheme.purple)
                                    .frame(width: 32, height: 32)
                                    .background(appearance == .dark ? CosignTheme.darkCanvas : CosignTheme.lavenderWash, in: Circle())
                                Text(title)
                                    .font(.body.weight(.medium))
                                    .foregroundStyle(ink)
                                    .frame(maxWidth: .infinity, minHeight: 32, alignment: .leading)
                            }
                            .padding(15)
                            if index < steps.count - 1 {
                                Divider().padding(.leading, 61)
                            }
                        }
                    }
                    .background(appearance == .dark ? CosignTheme.darkSurface : .white, in: RoundedRectangle(cornerRadius: 18))
                    .overlay(RoundedRectangle(cornerRadius: 18).stroke(
                        appearance == .dark ? CosignTheme.darkBorder : CosignTheme.lavenderWash,
                        lineWidth: 1
                    ))

                    Text("In the real signup, Cosign saves each step so you can come back and finish later. This preview hasn’t created an account or saved anything.")
                        .font(.footnote)
                        .foregroundStyle(muted)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 20)

                    Button("Finish preview") { onDismiss() }
                        .font(.headline)
                        .frame(maxWidth: .infinity, minHeight: 54)
                        .foregroundStyle(appearance == .dark ? CosignTheme.darkCanvas : .white)
                        .background(appearance == .dark ? CosignTheme.darkAppearanceAccent : CosignTheme.purple, in: Capsule())
                        .padding(.top, 24)
                }
                .frame(maxWidth: 540, alignment: .leading)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 24)
                .padding(.top, 54)
                .padding(.bottom, 40)
            }
            .scrollIndicators(.hidden)
        }
        .preferredColorScheme(appearance == .dark ? .dark : .light)
    }

    private var ink: Color { appearance == .dark ? CosignTheme.darkInk : CosignTheme.ink }
    private var muted: Color { appearance == .dark ? CosignTheme.darkMuted : CosignTheme.muted }

    private func backButton(_ title: String, action: @escaping () -> Void) -> some View {
        CosignBackButton(title: title, isDark: appearance == .dark, action: action)
        .padding(.leading, 12)
        .padding(.top, 8)
    }
}
