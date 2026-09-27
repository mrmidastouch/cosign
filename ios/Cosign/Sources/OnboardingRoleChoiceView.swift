import SwiftUI

enum SignupRole: String {
    case creator
    case brand
}

struct OnboardingRoleChoiceView: View {
    let appearance: CosignAppearance
    let onContinue: (SignupRole) -> Void

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @State private var selectedRole: SignupRole?

    private var dark: Bool { appearance == .dark }
    private var ink: Color { dark ? CosignTheme.darkInk : CosignTheme.ink }
    private var muted: Color { dark ? CosignTheme.darkMuted : CosignTheme.muted }
    private var surface: Color { dark ? CosignTheme.darkSurface : .white }
    private var border: Color { dark ? CosignTheme.darkBorder : CosignTheme.lavenderWash }
    private var accent: Color { dark ? CosignTheme.darkAppearanceAccent : CosignTheme.appearanceAccent }

    var body: some View {
        ZStack {
            (dark ? CosignTheme.darkCanvas : CosignTheme.canvas).ignoresSafeArea()

            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    CosignCenteredWordmark(isDark: dark).padding(.bottom, 46)

                    Text("Getting started · Choose your path")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(muted)
                        .padding(.bottom, 16)

                    Text("Are you a creator or a brand?")
                        .font(.largeTitle.weight(.bold))
                        .tracking(-1.1)
                        .foregroundStyle(ink)
                        .fixedSize(horizontal: false, vertical: true)

                    Text("Choose the space you want to set up first.")
                        .font(.subheadline)
                        .foregroundStyle(muted)
                        .padding(.top, 12)
                        .padding(.bottom, 26)

                    roleCards

                    Button {
                        if let selectedRole { onContinue(selectedRole) }
                    } label: {
                        Text("Continue")
                            .font(.headline)
                            .frame(maxWidth: .infinity, minHeight: 54)
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(selectedRole == nil
                                     ? (dark ? Color.white : CosignTheme.ink)
                                     : (dark ? CosignTheme.darkCanvas : .white))
                    .background(selectedRole == nil
                                ? (dark
                                   ? Color(red: 94.0 / 255, green: 78.0 / 255, blue: 135.0 / 255)
                                   : Color(red: 183.0 / 255, green: 173.0 / 255, blue: 223.0 / 255))
                                : accent,
                                in: Capsule())
                    .disabled(selectedRole == nil)
                    .padding(.top, 18)
                }
                .frame(maxWidth: 560, alignment: .leading)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 24)
                .padding(.top, 54)
                .padding(.bottom, 48)
            }
            .scrollIndicators(.hidden)
        }
    }

    @ViewBuilder
    private var roleCards: some View {
        if horizontalSizeClass == .compact || dynamicTypeSize.isAccessibilitySize {
            VStack(spacing: 12) {
                roleCard(.creator)
                roleCard(.brand)
            }
        } else {
            HStack(alignment: .top, spacing: 12) {
                roleCard(.creator)
                roleCard(.brand)
            }
        }
    }

    private func roleCard(_ role: SignupRole) -> some View {
        let selected = selectedRole == role
        return Button {
            selectedRole = role
        } label: {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: selected ? "largecircle.fill.circle" : "circle")
                    .font(.system(size: 18, weight: .regular))
                    .foregroundStyle(selected ? accent : muted)
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 7) {
                    Text(role == .creator ? "Creator" : "Brand")
                        .font(.headline)
                        .foregroundStyle(ink)
                    Text(role == .creator
                         ? "Find the right work and keep your partnerships in one place."
                         : "Build campaigns and work closely with creators.")
                        .font(.footnote)
                        .foregroundStyle(muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, minHeight: 112, alignment: .topLeading)
            .padding(18)
            .background(
                selected
                    ? (dark ? CosignTheme.darkAppearanceAccent.opacity(0.16) : Color(red: 247.0 / 255, green: 243.0 / 255, blue: 1))
                    : surface,
                in: RoundedRectangle(cornerRadius: 18)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 18)
                    .stroke(selected ? accent : border, lineWidth: 1)
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(role == .creator ? "Creator" : "Brand")
        .accessibilityValue(selected ? "Selected" : "Not selected")
        .accessibilityHint(role == .creator
                           ? "Find the right work and keep your partnerships in one place."
                           : "Build campaigns and work closely with creators.")
    }
}
