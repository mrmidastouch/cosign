import SwiftUI

enum SignupRole: String {
    case creator
    case brand
}

struct OnboardingRoleChoiceView: View {
    let appearance: CosignAppearance
    let onOpenAccountData: () -> Void
    let onOpenSupport: (() -> Void)?
    var onJoinBrandWorkspace: (() -> Void)? = nil
    let onContinue: (SignupRole) -> Void

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var selectedRole: SignupRole?

    private var dark: Bool { appearance == .dark }
    private var ink: Color { dark ? CosignTheme.darkInk : CosignTheme.ink }
    private var muted: Color { dark ? CosignTheme.darkMuted : CosignTheme.muted }
    private var surface: Color { dark ? CosignTheme.darkSurface : CosignTheme.softSurface }

    var body: some View {
        ZStack {
            CosignOnboardingBackground(isDark: dark)

            GeometryReader { geometry in
                let isCompact = geometry.size.height < 720 || dynamicTypeSize.isAccessibilitySize
                let contentWidth = min(geometry.size.width, 560) - (CosignTheme.mobileContentInset * 2)
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        CosignCenteredWordmark(isDark: dark, width: 118)
                            .frame(maxWidth: .infinity, minHeight: 44, maxHeight: 44, alignment: .center)
                            .padding(.bottom, isCompact ? 12 : 16)

                        Text("Choose your role")
                            .font(.system(.largeTitle, design: .rounded, weight: .bold))
                            .tracking(-1.15)
                            .foregroundStyle(ink)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityAddTraits(.isHeader)
                            .padding(.bottom, isCompact ? 14 : 18)

                        roleCards(stacked: contentWidth < 430 || dynamicTypeSize.isAccessibilitySize)

                        if let onJoinBrandWorkspace {
                            Button("Join a Brand workspace", action: onJoinBrandWorkspace)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(roleAccent(isCreator: false))
                                .frame(maxWidth: .infinity, minHeight: 44)
                                .buttonStyle(.plain)
                                .accessibilityIdentifier("onboarding.role.join-brand-workspace")
                        }
                        Button("Account & data", action: onOpenAccountData)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(muted)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("onboarding.role.account-data")
                        if let onOpenSupport {
                            Button("Contact support", action: onOpenSupport)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(muted)
                                .frame(maxWidth: .infinity, minHeight: 44)
                                .buttonStyle(.plain)
                                .accessibilityIdentifier("onboarding.role.support")
                        }
                    }
                    .frame(maxWidth: 560)
                    .padding(.horizontal, CosignTheme.mobileContentInset)
                    .padding(.top, isCompact ? 10 : 14)
                    .padding(.bottom, 16)
                    .frame(maxWidth: .infinity, minHeight: geometry.size.height, alignment: .top)
                }
                .scrollIndicators(.hidden)
                .scrollBounceBehavior(.basedOnSize)
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            continueDock
        }
    }

    @ViewBuilder private func roleCards(stacked: Bool) -> some View {
        if stacked {
            VStack(spacing: 10) {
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
        let isCreator = role == .creator
        let roleTint = roleAccent(isCreator: isCreator)
        let title = isCreator ? "Creator" : "Brand"
        let detail = isCreator
            ? "Apply to campaigns."
            : "Create campaigns."
        let shape = RoundedRectangle(cornerRadius: 24, style: .continuous)

        return Button {
            if reduceMotion {
                selectedRole = role
            } else {
                withAnimation(.easeOut(duration: 0.18)) {
                    selectedRole = role
                }
            }
        } label: {
            Group {
                if dynamicTypeSize.isAccessibilitySize {
                    VStack(alignment: .leading, spacing: 12) {
                        roleArtwork(for: role)
                            .frame(width: 104, height: 88)
                            .frame(maxWidth: .infinity)
                        roleDescription(title: title, detail: detail,
                                        selected: selected, tint: roleTint)
                    }
                } else {
                    HStack(alignment: .center, spacing: 14) {
                        roleArtwork(for: role)
                            .frame(width: 76, height: 84)
                        roleDescription(title: title, detail: detail,
                                        selected: selected, tint: roleTint)
                    }
                }
            }
            .frame(maxWidth: .infinity, minHeight: 104, alignment: .leading)
            .padding(14)
            .background(roleCardSurface(shape, selected: selected, tint: roleTint))
            .overlay {
                if selected {
                    shape.strokeBorder(roleTint.opacity(dark ? 1 : 0.98), lineWidth: 2.2)
                } else if dark {
                    shape.strokeBorder(CosignTheme.darkSoftBorder.opacity(0.72), lineWidth: 1)
                } else {
                    shape.strokeBorder(CosignTheme.contentGlassBorder.opacity(0.86), lineWidth: 1)
                }
            }
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(selected ? "Selected" : "Not selected")
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityHint("\(detail) Double tap to select.")
        .accessibilityIdentifier(isCreator ? "onboarding.role.creator" : "onboarding.role.brand")
    }

    @ViewBuilder
    private func roleArtwork(for role: SignupRole) -> some View {
        let isCreator = role == .creator
        let tint = roleAccent(isCreator: isCreator)
        let shape = RoundedRectangle(cornerRadius: 24, style: .continuous)

        ZStack {
            if dark {
                shape.fill(.ultraThinMaterial)
            } else {
                shape.fill(CosignTheme.contentGlassWash)
            }
            shape.fill(tint.opacity(dark ? 0.045 : 0.025))

            Group {
                switch role {
                case .creator:
                    CreatorRoleArtwork()
                case .brand:
                    BrandRoleArtwork()
                }
            }
            .padding(4)
        }
        .clipShape(shape)
        .overlay {
            shape.strokeBorder(tint.opacity(dark ? 0.24 : 0.16), lineWidth: 1)
        }
        .accessibilityHidden(true)
    }

    private func roleDescription(
        title: String,
        detail: String,
        selected: Bool,
        tint: Color
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .center, spacing: 8) {
                Text(title)
                    .font(.title3.weight(.bold))
                    .foregroundStyle(ink)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                if selected {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(tint)
                        .accessibilityHidden(true)
                }
            }
            Text(detail)
                .font(.subheadline)
                .foregroundStyle(muted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private func roleCardSurface(
        _ shape: RoundedRectangle,
        selected: Bool,
        tint: Color
    ) -> some View {
        if #available(iOS 26.0, *), dark {
            shape.glassEffect(
                .regular.tint(tint.opacity(selected ? 0.31 : 0.12)).interactive(),
                in: shape
            )
            .overlay {
                shape.fill(LinearGradient(
                    colors: [
                        tint.opacity(selected ? (dark ? 0.25 : 0.19) : (dark ? 0.075 : 0.045)),
                        surface.opacity(dark ? 0.32 : 1)
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                ))
            }
        } else {
            Group {
                if dark {
                    shape.fill(.ultraThinMaterial)
                } else {
                    shape.fill(CosignTheme.contentGlassWash)
                }
            }
            .overlay {
                shape.fill(LinearGradient(
                    colors: [
                        tint.opacity(selected ? (dark ? 0.28 : 0.2) : (dark ? 0.08 : 0.045)),
                        surface.opacity(dark ? 0.34 : 1)
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                ))
            }
        }
    }

    private func roleAccent(isCreator: Bool) -> Color {
        if isCreator { return dark ? CosignTheme.darkAppearanceAccent : CosignTheme.purple }
        return dark
            ? Color(red: 0.67, green: 0.76, blue: 1.0)
            : Color(red: 0.27, green: 0.43, blue: 0.76)
    }

    private var continueDock: some View {
        VStack(spacing: 0) {
            Button {
                if let selectedRole { onContinue(selectedRole) }
            } label: {
                HStack(spacing: 10) {
                    Spacer(minLength: 0)
                    Text("Continue")
                        .font(.headline.weight(.semibold))
                    Image(systemName: "arrow.right")
                        .font(.subheadline.weight(.semibold))
                        .accessibilityHidden(true)
                    Spacer(minLength: 0)
                }
                .frame(maxWidth: .infinity, minHeight: 56)
                .foregroundStyle(selectedRole == nil
                                 ? (dark ? CosignTheme.darkMuted : CosignTheme.muted)
                                 : Color.white)
                .background {
                    Capsule()
                        .fill(selectedRole == nil
                              ? (dark ? Color.white.opacity(0.075) : Color.white.opacity(0.78))
                              : CosignTheme.purple)
                }
                .overlay {
                    Capsule().strokeBorder(
                        selectedRole == nil
                            ? (dark ? Color.white.opacity(0.15) : CosignTheme.purple.opacity(0.2))
                            : Color.white.opacity(dark ? 0.18 : 0.24),
                        lineWidth: 1
                    )
                }
                .shadow(color: selectedRole == nil ? .clear : CosignTheme.purple.opacity(0.24), radius: 15, y: 6)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("onboarding.role.continue")
            .accessibilityLabel("Continue")
            .accessibilityValue(selectedRole.map { $0 == .creator ? "Creator selected" : "Brand selected" } ?? "No role selected")
            .accessibilityHint(selectedRole == nil
                               ? "Choose Creator or Brand to continue."
                               : "Continue with the selected role.")
            .disabled(selectedRole == nil)
        }
        .frame(maxWidth: 560)
        .padding(.horizontal, CosignTheme.mobileContentInset)
        .padding(.top, 12)
        .padding(.bottom, 8)
        .frame(maxWidth: .infinity)
        .cosignStickyActionBarSurface(isDark: dark)
    }
}

private struct CreatorRoleArtwork: View {
    var body: some View {
        Image("CreatorRoleArtwork")
            .resizable()
            .scaledToFit()
            .accessibilityHidden(true)
    }
}

private struct BrandRoleArtwork: View {
    var body: some View {
        Image("BrandRoleArtwork")
            .resizable()
            .scaledToFit()
            .accessibilityHidden(true)
    }
}
