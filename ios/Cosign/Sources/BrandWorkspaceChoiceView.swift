import SwiftUI

struct BrandWorkspaceChoiceView: View {
    let appearance: CosignAppearance
    let workspaces: [BrandWorkspaceOption]
    let onChoose: (UUID) -> Void
    let onBack: () -> Void

    private var dark: Bool { appearance == .dark }
    private var ink: Color { dark ? CosignTheme.darkInk : CosignTheme.ink }
    private var muted: Color { dark ? CosignTheme.darkMuted : CosignTheme.muted }
    private var accent: Color { dark ? CosignTheme.darkAppearanceAccent : CosignTheme.appearanceAccent }
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var openingWorkspaceID: UUID?

    private var backButton: some View {
        CosignBackButton(title: "Back", isDark: dark, action: onBack)
    }

    var body: some View {
        ZStack {
            CosignOnboardingBackground(isDark: dark)

            GeometryReader { geometry in
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        Group {
                            if dynamicTypeSize.isAccessibilitySize {
                                VStack(spacing: 4) {
                                    CosignCenteredWordmark(isDark: dark, width: 112)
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
                                    CosignCenteredWordmark(isDark: dark, width: 112)
                                        .allowsHitTesting(false)
                                }
                                .frame(minHeight: 44)
                            }
                        }
                        .padding(.bottom, 14)

                        VStack(alignment: .leading, spacing: 6) {
                            Text(workspaces.isEmpty ? "No Brand workspaces found" : "Choose a workspace")
                                .font(.system(.title, design: .rounded, weight: .bold))
                                .tracking(-0.55)
                                .foregroundStyle(ink)
                                .fixedSize(horizontal: false, vertical: true)
                                .accessibilityAddTraits(.isHeader)
                            if workspaces.isEmpty {
                                Text("Go back to start a Brand workspace.")
                                    .font(.subheadline)
                                    .foregroundStyle(muted)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.bottom, workspaces.isEmpty ? 20 : 16)

                        if !workspaces.isEmpty {
                            VStack(spacing: 0) {
                                ForEach(Array(workspaces.enumerated()), id: \.element.workspaceID) { index, workspace in
                                    Button {
                                        guard openingWorkspaceID == nil else { return }
                                        openingWorkspaceID = workspace.workspaceID
                                        onChoose(workspace.workspaceID)
                                    } label: {
                                        workspaceOption(
                                            workspace,
                                            isOpening: openingWorkspaceID == workspace.workspaceID
                                        )
                                        .background {
                                            if openingWorkspaceID == workspace.workspaceID {
                                                RoundedRectangle(cornerRadius: 18, style: .continuous)
                                                    .fill(accent.opacity(dark ? 0.13 : 0.08))
                                                    .overlay {
                                                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                                                            .strokeBorder(accent.opacity(0.35), lineWidth: 1)
                                                    }
                                            }
                                        }
                                    }
                                    .buttonStyle(.plain)
                                    .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                                    .disabled(openingWorkspaceID != nil)
                                    .accessibilityElement(children: .ignore)
                                    .accessibilityLabel("Brand workspace, \(workspace.brandName), @\(workspace.handle)")
                                    .accessibilityValue(openingWorkspaceID == workspace.workspaceID ? "Opening" : "Available")
                                    .accessibilityHint(openingWorkspaceID == workspace.workspaceID
                                                       ? "Opening this workspace"
                                                       : "Open this Brand workspace")
                                    .accessibilityAddTraits(openingWorkspaceID == workspace.workspaceID ? .isSelected : [])

                                    if index < workspaces.count - 1 {
                                        Rectangle()
                                            .fill(dark ? CosignTheme.darkSoftBorder : CosignTheme.softBorder)
                                            .frame(height: 1)
                                            .padding(.leading, 15)
                                            .accessibilityHidden(true)
                                    }
                                }
                            }
                            .brandSetupSurface(isDark: dark, accent: accent, padding: 5, cornerRadius: 25)
                        }
                    }
                    .frame(maxWidth: 540, alignment: .leading)
                    .padding(.horizontal, CosignTheme.mobileContentInset)
                    .padding(.top, 14)
                    .padding(.bottom, 24)
                    .frame(maxWidth: .infinity, minHeight: geometry.size.height, alignment: .center)
                }
                .scrollIndicators(.hidden)
                .scrollBounceBehavior(.basedOnSize)
            }
        }
        .preferredColorScheme(dark ? .dark : .light)
    }

    @ViewBuilder private func workspaceOption(_ workspace: BrandWorkspaceOption, isOpening: Bool) -> some View {
        if dynamicTypeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 12) {
                    Text(workspace.brandName)
                        .font(.headline.weight(.bold))
                        .foregroundStyle(ink)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
                HStack(alignment: .top, spacing: 10) {
                    Text("@\(workspace.handle)")
                        .font(.subheadline)
                        .foregroundStyle(muted)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    openingIndicator(isOpening: isOpening)
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(workspace.brandName)
                        .font(.headline.weight(.bold))
                        .foregroundStyle(ink)
                        .fixedSize(horizontal: false, vertical: true)
                    Text("@\(workspace.handle)")
                        .font(.footnote)
                        .foregroundStyle(muted)
                }
                Spacer(minLength: 0)
                openingIndicator(isOpening: isOpening)
            }
            .padding(.horizontal, 15)
            .padding(.vertical, 13)
            .frame(maxWidth: .infinity, minHeight: 68, alignment: .leading)
        }
    }

    @ViewBuilder private func openingIndicator(isOpening: Bool) -> some View {
        if isOpening {
            HStack(spacing: 8) {
                ProgressView()
                    .tint(accent)
                    .accessibilityHidden(true)
                Text("Opening")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(accent)
                    .fixedSize(horizontal: false, vertical: true)
            }
        } else {
            Image(systemName: "chevron.right")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(accent)
                .frame(width: 40, height: 40)
                .accessibilityHidden(true)
        }
    }

}

struct BrandSetupSurfaceStyle: ViewModifier {
    let isDark: Bool
    let accent: Color
    var padding: CGFloat = 18
    var cornerRadius: CGFloat = 22

    @ViewBuilder func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        content
            .padding(padding)
            .background {
                if #available(iOS 26.0, *), isDark {
                    shape.glassEffect(.regular.tint(accent.opacity(0.12)), in: shape)
                        .overlay {
                            shape.fill(LinearGradient(
                                colors: [Color.white.opacity(0.09), .clear],
                                startPoint: .topLeading, endPoint: .bottomTrailing
                            ))
                            .allowsHitTesting(false)
                        }
                } else if isDark {
                    shape.fill(.ultraThinMaterial)
                        .overlay { shape.fill(CosignTheme.darkSurface.opacity(0.64)) }
                } else {
                    shape.fill(CosignTheme.contentGlassWash)
                }
            }
            .overlay {
                shape.strokeBorder(isDark ? CosignTheme.darkSoftBorder : CosignTheme.softBorder, lineWidth: 1)
                    .allowsHitTesting(false)
            }
            .shadow(color: accent.opacity(isDark ? 0.09 : 0.07), radius: 17, x: 0, y: 7)
    }
}

extension View {
    func brandSetupSurface(
        isDark: Bool,
        accent: Color,
        padding: CGFloat = 18,
        cornerRadius: CGFloat = 22
    ) -> some View {
        modifier(BrandSetupSurfaceStyle(
            isDark: isDark, accent: accent, padding: padding, cornerRadius: cornerRadius
        ))
    }
}
