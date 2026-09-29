import SwiftUI

enum CosignTheme {
    static let ink = Color(red: 23.0 / 255, green: 21.0 / 255, blue: 28.0 / 255)
    static let muted = Color(red: 88.0 / 255, green: 83.0 / 255, blue: 98.0 / 255)
    static let canvas = Color(red: 247.0 / 255, green: 246.0 / 255, blue: 251.0 / 255)
    static let lavenderWash = Color(red: 234.0 / 255, green: 229.0 / 255, blue: 248.0 / 255)
    static let purple = Color(red: 114.0 / 255, green: 93.0 / 255, blue: 223.0 / 255)
    static let appearanceAccent = Color(red: 94.0 / 255, green: 68.0 / 255, blue: 184.0 / 255)
    static let darkAppearanceAccent = Color(red: 200.0 / 255, green: 185.0 / 255, blue: 255.0 / 255)
    static let successInk = Color(red: 54.0 / 255, green: 106.0 / 255, blue: 76.0 / 255)
    static let darkSuccessInk = Color(red: 159.0 / 255, green: 224.0 / 255, blue: 181.0 / 255)
    static let warningInk = Color(red: 138.0 / 255, green: 79.0 / 255, blue: 0.0)
    static let darkWarningInk = Color(red: 255.0 / 255, green: 212.0 / 255, blue: 121.0 / 255)
    static let errorInk = Color(red: 166.0 / 255, green: 39.0 / 255, blue: 77.0 / 255)
    static let darkErrorInk = Color(red: 255.0 / 255, green: 156.0 / 255, blue: 189.0 / 255)
    static let darkCanvas = Color(red: 14.0 / 255, green: 13.0 / 255, blue: 18.0 / 255)
    static let darkSurface = Color(red: 36.0 / 255, green: 33.0 / 255, blue: 43.0 / 255)
    static let darkInk = Color(red: 246.0 / 255, green: 243.0 / 255, blue: 252.0 / 255)
    static let darkMuted = Color(red: 187.0 / 255, green: 181.0 / 255, blue: 200.0 / 255)
    static let backButtonLightBorder = Color(red: 142.0 / 255, green: 122.0 / 255, blue: 196.0 / 255)
    static let darkBorder = Color.white.opacity(0.36)
    static let wordmarkOpticalCenterOffset: CGFloat = 0.08167

    static func selectionSurface(isDark: Bool) -> Color {
        isDark ? darkAppearanceAccent.opacity(0.16) : lavenderWash
    }

    static func selectionAccent(isDark: Bool) -> Color {
        isDark ? darkAppearanceAccent : purple
    }

    static func controlBorder(isDark: Bool, light: Color = lavenderWash) -> Color {
        isDark ? darkBorder : light
    }

    static func primaryActionForeground(isEnabled: Bool, isDark: Bool) -> Color {
        guard isEnabled else { return isDark ? darkInk : ink }
        return .white
    }
}

enum CosignSupportLinks {
    static let discordInviteURL = URL(string: "https://discord.gg/GXcPAjk84h")!
}

/// The transparent logo artwork has its signature above the center of the source canvas.
/// Shift the image inside a clipped square so the visible mark is optically centered.
struct CosignMarkArtwork: View {
    let size: CGFloat

    var body: some View {
        Image("CosignMark")
            .resizable()
            .scaledToFit()
            .frame(width: size, height: size)
            .offset(y: size * 0.125)
            .frame(width: size, height: size)
            .clipped()
    }
}

/// Onboarding wordmarks follow a consistent centered alignment on each step.
struct CosignCenteredWordmark: View {
    let isDark: Bool
    var width: CGFloat = 132

    var body: some View {
        Image("CosignWordmark")
            .renderingMode(isDark ? .template : .original)
            .resizable()
            .scaledToFit()
            .frame(width: width)
            .offset(x: width * CosignTheme.wordmarkOpticalCenterOffset)
            .foregroundStyle(isDark ? CosignTheme.darkInk : CosignTheme.ink)
            .frame(maxWidth: .infinity, alignment: .center)
            .accessibilityLabel("Cosign")
    }
}

/// Smaller visual back control with a 44-point minimum hit target.
struct CosignBackButton: View {
    let title: String
    let isDark: Bool
    let action: () -> Void

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        Button(action: action) {
            Label(title, systemImage: "arrow.left")
                .font((dynamicTypeSize.isAccessibilitySize ? Font.body : Font.caption).weight(.semibold))
                .padding(.horizontal, 7)
                .padding(.vertical, 2)
                .background(isDark ? CosignTheme.darkSurface : .white, in: Capsule())
                .overlay {
                    Capsule().stroke(isDark ? CosignTheme.darkBorder : CosignTheme.backButtonLightBorder, lineWidth: 1)
                }
        }
        .buttonStyle(.plain)
        .foregroundStyle(isDark ? CosignTheme.darkInk : CosignTheme.ink)
        .frame(minWidth: 44, minHeight: 44)
        .contentShape(Rectangle())
    }
}
