import SwiftUI

private struct CosignWorkspaceHeaderIsPresentedKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    /// True when a workspace route is already using the shared titled glass header.
    var cosignWorkspaceHeaderIsPresented: Bool {
        get { self[CosignWorkspaceHeaderIsPresentedKey.self] }
        set { self[CosignWorkspaceHeaderIsPresentedKey.self] = newValue }
    }
}

enum CosignTheme {
    static let ink = Color(red: 23.0 / 255, green: 21.0 / 255, blue: 28.0 / 255)
    static let muted = Color(red: 103.0 / 255, green: 99.0 / 255, blue: 112.0 / 255)
    static let canvas = Color(red: 247.0 / 255, green: 246.0 / 255, blue: 251.0 / 255)
    // Keep content cards close to white so the brand purple reads as an
    // accent instead of tinting every card and settings row.
    static let surface = Color(red: 251.0 / 255, green: 250.0 / 255, blue: 253.0 / 255)
    static let softSurface = Color(red: 249.0 / 255, green: 248.0 / 255, blue: 251.0 / 255)
    // Selected controls get a subtle lilac wash; primary selection is still
    // communicated by the purple accent itself.
    static let lightSelectionSurface = Color(red: 245.0 / 255, green: 241.0 / 255, blue: 250.0 / 255)
    static let lavenderWash = Color(red: 231.0 / 255, green: 214.0 / 255, blue: 252.0 / 255)
    static let purple = Color(red: 114.0 / 255, green: 93.0 / 255, blue: 223.0 / 255)
    static let appearanceAccent = Color(red: 94.0 / 255, green: 68.0 / 255, blue: 184.0 / 255)
    static let darkAppearanceAccent = Color(red: 200.0 / 255, green: 185.0 / 255, blue: 255.0 / 255)
    static let successInk = Color(red: 54.0 / 255, green: 106.0 / 255, blue: 76.0 / 255)
    static let successSurface = Color(red: 222.0 / 255, green: 243.0 / 255, blue: 229.0 / 255)
    static let darkSuccessInk = Color(red: 159.0 / 255, green: 224.0 / 255, blue: 181.0 / 255)
    static let warningInk = Color(red: 138.0 / 255, green: 79.0 / 255, blue: 0.0)
    static let darkWarningInk = Color(red: 255.0 / 255, green: 212.0 / 255, blue: 121.0 / 255)
    static let errorInk = Color(red: 166.0 / 255, green: 39.0 / 255, blue: 77.0 / 255)
    static let darkErrorInk = Color(red: 255.0 / 255, green: 156.0 / 255, blue: 189.0 / 255)
    static let darkCanvas = Color(red: 14.0 / 255, green: 13.0 / 255, blue: 18.0 / 255)
    static let darkSurface = Color(red: 36.0 / 255, green: 33.0 / 255, blue: 43.0 / 255)
    static let darkSoftSurface = Color(red: 32.0 / 255, green: 29.0 / 255, blue: 39.0 / 255)
    static let darkInk = Color(red: 246.0 / 255, green: 243.0 / 255, blue: 252.0 / 255)
    static let darkMuted = Color(red: 192.0 / 255, green: 186.0 / 255, blue: 202.0 / 255)
    static let navigationMuted = Color(red: 107.0 / 255, green: 80.0 / 255, blue: 174.0 / 255)
    static let darkNavigationMuted = Color(red: 218.0 / 255, green: 204.0 / 255, blue: 245.0 / 255)
    // Pinned to the light lilac glass in the approved Deals navigation capture.
    // Keep this separate from content cards so future surface tuning cannot
    // accidentally turn the shared app navigation into a gray slab.
    static let navigationGlassSurface = Color(red: 243.0 / 255, green: 242.0 / 255, blue: 248.0 / 255)
    static let navigationGlassActionSurface = Color(red: 245.0 / 255, green: 244.0 / 255, blue: 250.0 / 255)
    // Keep a neutral, opaque backing behind the shared header so scrolled
    // card text never shows through the glass.
    static let navigationGlassHeaderVeil = navigationGlassSurface
    // The approved workspace dock is plain, semi-transparent, and whitish.
    // Keep purple on the selected destination and inactive icons, not in the
    // shared capsule surface.
    static let navigationDockSurface = Color(red: 243.0 / 255, green: 242.0 / 255, blue: 249.0 / 255)
    static let navigationGlassVeil = navigationDockSurface.opacity(0.90)
    static let navigationGlassActionVeil = navigationGlassActionSurface.opacity(0.40)
    static let softBorder = Color(red: 229.0 / 255, green: 225.0 / 255, blue: 235.0 / 255)
    static let darkSoftBorder = Color(red: 118.0 / 255, green: 110.0 / 255, blue: 132.0 / 255)
    static let fieldRadius: CGFloat = 12
    static let controlRadius: CGFloat = 14
    static let cardRadius: CGFloat = 18
    static let featuredRadius: CGFloat = 24
    static let mobileContentInset: CGFloat = 20
    static let workspaceContentMaxWidth: CGFloat = 620
    static let cardPadding: CGFloat = 16
    static let sectionSpacing: CGFloat = 18
    static let cardStackSpacing: CGFloat = 12
    static let backButtonLightBorder = Color(red: 142.0 / 255, green: 122.0 / 255, blue: 196.0 / 255)
    static let darkBorder = Color.white.opacity(0.36)
    static let wordmarkOpticalCenterOffset: CGFloat = 0.08167

    // Content cards share one opaque fill; reserve translucency for navigation.
    static let contentGlassWash = softSurface
    static let contentGlassBorder = LinearGradient(
        colors: [
            Color.white.opacity(0.96),
            appearanceAccent.opacity(0.10),
            softBorder.opacity(0.92)
        ],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )

    static func contentBorderStyle(isDark: Bool) -> AnyShapeStyle {
        isDark ? AnyShapeStyle(darkSoftBorder) : AnyShapeStyle(contentGlassBorder)
    }

    static func selectionSurface(isDark: Bool) -> Color {
        isDark ? darkAppearanceAccent.opacity(0.16) : lightSelectionSurface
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

    static func errorColor(isDark: Bool) -> Color {
        isDark ? darkErrorInk : errorInk
    }
}

/// Progress indicator with a lilac track that stays consistent with the app's
/// light surfaces instead of inheriting SwiftUI's neutral-gray default track.
struct CosignProgressTrack: View {
    let progress: Double
    let tint: Color
    let isDark: Bool
    var height: CGFloat = 6

    private var fraction: Double { min(max(progress, 0), 1) }

    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                Capsule().fill(isDark ? CosignTheme.darkSoftBorder.opacity(0.55) : CosignTheme.softBorder)
                if fraction > 0 {
                    Capsule()
                        .fill(tint)
                        .frame(width: geometry.size.width * fraction)
                }
            }
        }
        .frame(height: height)
    }
}

/// Soft, lilac-led light/dark backdrop shared by native onboarding surfaces.
struct CosignOnboardingBackground: View {
    let isDark: Bool

    private var accent: Color { isDark ? CosignTheme.darkAppearanceAccent : CosignTheme.appearanceAccent }

    var body: some View {
        GeometryReader { geometry in
            ZStack {
                (isDark ? CosignTheme.darkCanvas : CosignTheme.canvas)
                LinearGradient(
                    colors: isDark
                        ? [CosignTheme.darkCanvas, Color(red: 25.0 / 255, green: 22.0 / 255, blue: 35.0 / 255), CosignTheme.darkCanvas]
                        : [.white, CosignTheme.canvas, Color(red: 244.0 / 255, green: 240.0 / 255, blue: 252.0 / 255)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                Circle()
                    .fill(RadialGradient(
                        colors: [accent.opacity(isDark ? 0.22 : 0.18), accent.opacity(0.045), .clear],
                        center: .center,
                        startRadius: 6,
                        endRadius: 250
                    ))
                    .frame(width: 510, height: 510)
                    .blur(radius: 9)
                    .offset(x: 170, y: -330)
                Circle()
                    .fill(RadialGradient(
                        colors: [CosignTheme.purple.opacity(isDark ? 0.12 : 0.1), .clear],
                        center: .center,
                        startRadius: 0,
                        endRadius: 205
                    ))
                    .frame(width: 410, height: 410)
                    .blur(radius: 14)
                    .offset(x: -190, y: 230)
            }
            // Keep decorative circles from contributing their fixed size to a
            // parent ZStack's ideal width. They should paint inside the page,
            // never widen its scrollable content beyond the device viewport.
            .frame(width: geometry.size.width, height: geometry.size.height)
            .clipped()
        }
        .ignoresSafeArea()
        .accessibilityHidden(true)
        .allowsHitTesting(false)
    }
}

struct CosignOnboardingPanelStyle: ViewModifier {
    let isDark: Bool
    var padding: CGFloat = 18
    var cornerRadius: CGFloat = CosignTheme.cardRadius
    var emphasized: Bool = false

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        content
            .padding(padding)
            .background {
                if isDark {
                    shape.fill(.ultraThinMaterial)
                        .overlay {
                            shape.fill(CosignTheme.darkSurface.opacity(emphasized ? 0.83 : 0.78))
                        }
                } else {
                    shape.fill(CosignTheme.contentGlassWash)
                }
            }
            .overlay {
                if isDark {
                    shape.strokeBorder(CosignTheme.darkSoftBorder, lineWidth: 1)
                } else {
                    shape.strokeBorder(CosignTheme.contentGlassBorder, lineWidth: 1)
                }
            }
            .shadow(color: CosignTheme.purple.opacity(isDark ? 0.09 : (emphasized ? 0.085 : 0.045)),
                    radius: emphasized ? 24 : 16, x: 0, y: emphasized ? 12 : 7)
    }
}

extension View {
    func onboardingPanel(isDark: Bool, padding: CGFloat = 18,
                         cornerRadius: CGFloat = CosignTheme.cardRadius,
                         emphasized: Bool = false) -> some View {
        modifier(CosignOnboardingPanelStyle(
            isDark: isDark, padding: padding, cornerRadius: cornerRadius, emphasized: emphasized
        ))
    }
}

/// A quiet lilac canvas for authenticated workspaces and their sheets.
struct CosignWorkspaceBackground: View {
    let isDark: Bool

    private var accent: Color { isDark ? CosignTheme.darkAppearanceAccent : CosignTheme.appearanceAccent }

    var body: some View {
        (isDark ? CosignTheme.darkCanvas : CosignTheme.canvas)
            .overlay {
                LinearGradient(
                    colors: isDark
                        ? [CosignTheme.darkCanvas, Color(red: 25.0 / 255, green: 22.0 / 255, blue: 35.0 / 255), CosignTheme.darkCanvas]
                        : [.white, CosignTheme.canvas, Color(red: 244.0 / 255, green: 240.0 / 255, blue: 252.0 / 255)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                .ignoresSafeArea()
            }
            .overlay(alignment: .topTrailing) {
                Circle()
                    .fill(RadialGradient(
                        colors: [accent.opacity(isDark ? 0.16 : 0.11), accent.opacity(0.025), .clear],
                        center: .center,
                        startRadius: 4,
                        endRadius: 250
                    ))
                    .frame(width: 500, height: 500)
                    .blur(radius: 10)
                    .offset(x: 190, y: -330)
            }
            .ignoresSafeArea()
            .accessibilityHidden(true)
            .allowsHitTesting(false)
    }
}

/// Clears the final scroll-content rows behind the floating workspace dock
/// without changing the dock's approved Liquid Glass material.
struct CosignWorkspaceDockContentFade: View {
    let isDark: Bool
    let dynamicTypeSize: DynamicTypeSize

    private var canvas: Color { isDark ? CosignTheme.darkCanvas : CosignTheme.canvas }
    // Keep the fade inside the floating dock area. The dock itself remains
    // native Liquid Glass; make the backing canvas settle quickly so scrolled
    // text never reads through the dock as a clipped row.
    private var height: CGFloat {
        dynamicTypeSize.isAccessibilitySize ? 240 : dynamicTypeSize >= .xxLarge ? 120 : 88
    }
    private var stops: [Gradient.Stop] {
        if dynamicTypeSize.isAccessibilitySize {
            return [
                .init(color: canvas, location: 0),
                .init(color: canvas, location: 1),
            ]
        }
        return [
            .init(color: canvas.opacity(0.58), location: 0),
            .init(color: canvas.opacity(0.94), location: 0.24),
            .init(color: canvas, location: 0.48),
            .init(color: canvas, location: 1),
        ]
    }

    var body: some View {
        LinearGradient(
            stops: stops,
            startPoint: .top,
            endPoint: .bottom
        )
        .frame(height: height)
        .frame(maxWidth: .infinity)
        .ignoresSafeArea(edges: .bottom)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// Restrained surfaced card for Brand workspace content.
struct CosignBrandCardStyle: ViewModifier {
    let isDark: Bool
    var padding: CGFloat = 16
    var cornerRadius: CGFloat = CosignTheme.cardRadius
    var emphasized: Bool = false

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        content
            .padding(padding)
            .background {
                if isDark {
                    shape.fill(.ultraThinMaterial)
                        .overlay {
                            shape.fill(CosignTheme.darkSurface.opacity(emphasized ? 0.91 : 0.94))
                        }
                } else {
                    shape.fill(CosignTheme.contentGlassWash)
                    }
            }
            .overlay {
                if isDark {
                    shape.strokeBorder(CosignTheme.darkSoftBorder, lineWidth: 1)
                } else {
                    shape.strokeBorder(CosignTheme.contentGlassBorder, lineWidth: 1)
                }
            }
            .shadow(color: CosignTheme.purple.opacity(isDark ? 0.08 : (emphasized ? 0.075 : 0.035)),
                    radius: emphasized ? 20 : 13, x: 0, y: emphasized ? 9 : 5)
    }
}

extension View {
    func cosignBrandCard(isDark: Bool, padding: CGFloat = 16,
                         cornerRadius: CGFloat = CosignTheme.cardRadius,
                         emphasized: Bool = false) -> some View {
        modifier(CosignBrandCardStyle(
            isDark: isDark, padding: padding, cornerRadius: cornerRadius, emphasized: emphasized
        ))
    }
}

/// Floating, native glass dock shared by workspace navigation.
struct CosignFloatingNavigationSurfaceStyle: ViewModifier {
    let isDark: Bool

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    func body(content: Content) -> some View {
        // Keep tab labels outside a glass-effect container. The container
        // composites nearby glass shapes together and can refract the dock's
        // foreground labels underneath the selected surface.
        dockSurface(content)
    }

    private func dockSurface<Content: View>(_ content: Content) -> some View {
        // Keep the approved Deals dock: neutral frosted-white glass, purple
        // inactive icons, and a purple selected tab. Avoid a purple capsule tint.
        let dockTint = isDark
            ? CosignTheme.darkCanvas.opacity(0.30)
            : Color.white.opacity(0.12)
        let dockVeil: Color = {
            if dynamicTypeSize.isAccessibilitySize {
                return isDark ? CosignTheme.darkSurface : CosignTheme.navigationGlassSurface
            }
            return isDark
                ? CosignTheme.darkSurface.opacity(0.90)
                : CosignTheme.navigationGlassVeil
        }()
        return content
            .buttonStyle(CosignNavigationPressStyle())
            .padding(.horizontal, 7)
            .padding(.vertical, 6)
            .background {
                Group {
                if reduceTransparency {
                    Capsule()
                        .fill(isDark ? CosignTheme.darkSurface : CosignTheme.navigationGlassSurface)
                } else if #available(iOS 26.0, *) {
                    Capsule()
                        .glassEffect(.clear.tint(dockTint).interactive(), in: Capsule())
                        .overlay { Capsule().fill(dockVeil) }
                } else {
                    Capsule()
                        .fill(.ultraThinMaterial)
                        .overlay { Capsule().fill(dockVeil) }
                }
                }
                .allowsHitTesting(false)
            }
            .overlay {
                Capsule().strokeBorder(
                    isDark ? CosignTheme.darkAppearanceAccent.opacity(0.20)
                        : CosignTheme.lavenderWash.opacity(0.42),
                    lineWidth: 0.75
                )
                .allowsHitTesting(false)
            }
            .overlay {
                Capsule().strokeBorder(Color.white.opacity(isDark ? 0.10 : 0.07), lineWidth: 0.7)
                    .allowsHitTesting(false)
            }
            .shadow(color: CosignTheme.purple.opacity(isDark ? 0.10 : 0.015), radius: 18, x: 0, y: 7)
            .padding(.horizontal, 14)
            .padding(.top, 8)
            .padding(.bottom, 8)
    }
}

/// Shared bottom action surface for onboarding and long-form workspace editors.
/// Light mode keeps a pale lilac glass wash instead of the default gray material.
struct CosignStickyActionBarSurfaceStyle: ViewModifier {
    let isDark: Bool

    func body(content: Content) -> some View {
        content
            .background {
                if isDark {
                    Rectangle().fill(.ultraThinMaterial)
                        .overlay { Rectangle().fill(CosignTheme.darkSurface.opacity(0.72)) }
                        .ignoresSafeArea(edges: .bottom)
                } else {
                    Rectangle().fill(CosignTheme.contentGlassWash)
                        .ignoresSafeArea(edges: .bottom)
                }
            }
            .overlay(alignment: .top) {
                Rectangle()
                    .fill(CosignTheme.controlBorder(isDark: isDark))
                    .frame(height: 1)
                    .allowsHitTesting(false)
            }
    }
}

extension View {
    func cosignStickyActionBarSurface(isDark: Bool) -> some View {
        modifier(CosignStickyActionBarSurfaceStyle(isDark: isDark))
    }
}

struct CosignNavigationPressStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.94 : 1)
            .opacity(configuration.isPressed ? 0.84 : 1)
            .animation(
                reduceMotion ? nil : .spring(response: 0.24, dampingFraction: 0.7),
                value: configuration.isPressed
            )
    }
}

extension View {
    func cosignFloatingNavigationSurface(isDark: Bool) -> some View {
        modifier(CosignFloatingNavigationSurfaceStyle(isDark: isDark))
    }

    func cosignBrandNavigationSurface(isDark: Bool) -> some View {
        cosignFloatingNavigationSurface(isDark: isDark)
    }
}

/// Glass surface with a quiet opaque backing for the persistent workspace header.
struct CosignWorkspaceHeaderSurfaceStyle: ViewModifier {
    let isDark: Bool

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 21, style: .continuous)
        let tint = isDark
            ? CosignTheme.darkCanvas.opacity(0.24)
            : Color.white.opacity(0.10)
        let headerVeil = isDark
            ? CosignTheme.darkSurface
            : CosignTheme.navigationGlassHeaderVeil
        return content
            .background {
                if reduceTransparency {
                    shape.fill(isDark ? CosignTheme.darkSurface : CosignTheme.navigationGlassSurface)
                } else if #available(iOS 26.0, *) {
                    shape.glassEffect(.clear.tint(tint).interactive(), in: shape)
                        .overlay { shape.fill(headerVeil) }
                } else {
                    shape.fill(.ultraThinMaterial)
                        .overlay { shape.fill(isDark ? tint : headerVeil) }
                }
            }
            .overlay {
                shape.strokeBorder(
                    Color.white.opacity(isDark ? 0.18 : 0.22),
                    lineWidth: 0.7
                )
                .allowsHitTesting(false)
            }
            .shadow(
                color: CosignTheme.ink.opacity(isDark ? 0.085 : 0.025),
                radius: 10, x: 0, y: 4
            )
    }
}

/// Consistent, accessible glass treatment for notification and profile actions.
struct CosignWorkspaceHeaderControlStyle: ViewModifier {
    func body(content: Content) -> some View {
        let shape = Circle()
        return content
            .frame(width: 44, height: 44)
            .contentShape(shape)
    }
}

/// One native glass group for the persistent notification and profile actions.
struct CosignWorkspaceHeaderActionsSurfaceStyle: ViewModifier {
    let isDark: Bool

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    func body(content: Content) -> some View {
        let shape = Capsule()
        let tint = CosignTheme.selectionAccent(isDark: isDark)
            .opacity(isDark ? 0.08 : 0.045)
        let actionVeil = isDark
            ? CosignTheme.darkSurface.opacity(0.34)
            : CosignTheme.navigationGlassActionSurface.opacity(isDark ? 1 : 0.40)
        return content
            .padding(3)
            .background {
                if reduceTransparency {
                    shape.fill(isDark ? CosignTheme.darkSurface : CosignTheme.navigationGlassActionSurface)
                } else if #available(iOS 26.0, *) {
                    shape.glassEffect(.clear.tint(tint), in: shape)
                        .overlay { shape.fill(actionVeil) }
                } else {
                    shape.fill(.ultraThinMaterial)
                        .overlay { shape.fill(isDark ? tint : actionVeil) }
                }
            }
            .overlay {
                shape.strokeBorder(
                    Color.white.opacity(isDark ? 0.2 : 0.24),
                    lineWidth: 0.7
                )
                .allowsHitTesting(false)
            }
    }
}

extension View {
    func cosignWorkspaceHeaderSurface(isDark: Bool) -> some View {
        modifier(CosignWorkspaceHeaderSurfaceStyle(isDark: isDark))
    }

    func cosignWorkspaceHeaderControl() -> some View {
        modifier(CosignWorkspaceHeaderControlStyle())
    }

    func cosignWorkspaceHeaderActionsSurface(isDark: Bool) -> some View {
        modifier(CosignWorkspaceHeaderActionsSurfaceStyle(isDark: isDark))
    }
}

/// Direct Brand tab label, with a larger wrapping form for accessibility sizes.
struct CosignBrandNavigationItem: View {
    let title: String
    let symbol: String
    let isDark: Bool
    var selected: Bool = false
    var disabled: Bool = false
    var accessibilityGrid: Bool = false

    var body: some View {
        VStack(spacing: accessibilityGrid ? 6 : 4) {
            Image(systemName: symbol)
                .font(.system(size: accessibilityGrid ? 20 : 19, weight: .medium))
                .accessibilityHidden(true)
            Text(title)
                .font((accessibilityGrid ? Font.caption : Font.caption2).weight(.semibold))
                .multilineTextAlignment(.center)
                .lineLimit(accessibilityGrid ? nil : 1)
                .minimumScaleFactor(accessibilityGrid ? 1 : 0.8)
                .fixedSize(horizontal: false, vertical: true)
        }
        .foregroundStyle(selected
            ? (isDark ? CosignTheme.darkAppearanceAccent : CosignTheme.purple)
            : (isDark ? CosignTheme.darkMuted : CosignTheme.muted).opacity(disabled ? 0.62 : 1))
        .padding(.horizontal, accessibilityGrid ? 2 : 0)
        .padding(.vertical, accessibilityGrid ? 8 : 0)
        .frame(maxWidth: .infinity, minHeight: accessibilityGrid ? 68 : 57)
        .background {
            if selected {
                if #available(iOS 26.0, *) {
                    Capsule().glassEffect(
                        .regular.tint((isDark ? CosignTheme.darkAppearanceAccent : CosignTheme.purple).opacity(0.22)).interactive(),
                        in: Capsule()
                    )
                } else {
                    Capsule().fill(CosignTheme.selectionSurface(isDark: isDark))
                }
            }
        }
        .contentShape(Capsule())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(selected ? "Selected" : disabled ? "Not available yet" : "")
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityHint(disabled ? "Not available yet" : "")
    }
}

enum CosignSupportLinks {
    static let discordInviteURL = URL(string: "https://discord.gg/GXcPAjk84h")!
}

/// The transparent logo artwork has its signature above the center of the source canvas.
/// Shift the image inside a clipped square so the visible mark is optically centered.
struct CosignMarkArtwork: View {
    let size: CGFloat
    var tint: Color? = nil

    var body: some View {
        Image("CosignMark")
            .renderingMode(tint == nil ? .original : .template)
            .resizable()
            .scaledToFit()
            .frame(width: size, height: size)
            .foregroundStyle(tint ?? .clear)
            .offset(y: size * 0.125)
            .frame(width: size, height: size)
            .clipped()
    }
}

/// Displays the shared raster wordmark, whose mark and type already share the
/// same optical baseline on web and iOS.
struct CosignWordmarkArtwork: View {
    let isDark: Bool
    let width: CGFloat

    private var foreground: Color { isDark ? CosignTheme.darkInk : CosignTheme.ink }

    var body: some View {
        Image("CosignWordmark")
            .renderingMode(isDark ? .template : .original)
            .resizable()
            .scaledToFit()
            .frame(width: width)
            .foregroundStyle(foreground)
            .accessibilityLabel("Cosign")
    }
}

/// Shared page header used by both role workspaces. A flexible title slot keeps
/// the wordmark and actions aligned while allowing route names to fit on phones.
private struct CosignRouteHeaderWidthPreferenceKey: PreferenceKey {
    static let defaultValue: CGFloat = 0

    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = nextValue()
    }
}

struct CosignWorkspaceRouteHeader<Actions: View>: View {
    let title: String
    let isDark: Bool
    let actionsWidth: CGFloat
    @ViewBuilder let actions: () -> Actions

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var measuredWidth: CGFloat = 0

    private var isNarrow: Bool {
        measuredWidth > 0 && measuredWidth < 300
    }

    var body: some View {
        GeometryReader { geometry in
            let compact = geometry.size.width < 365
            let narrow = geometry.size.width < 300
            let wordmarkWidth: CGFloat = narrow ? 72 : compact ? 98 : 126
            let availableTitleWidth = max(
                44,
                geometry.size.width - 22 - wordmarkWidth - actionsWidth - 12
            )
            let titleWidth = min(220, availableTitleWidth)
            let stacksRouteTitle = narrow || dynamicTypeSize.isAccessibilitySize

            Group {
                if stacksRouteTitle {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 0) {
                            CosignWordmarkArtwork(isDark: isDark, width: wordmarkWidth)
                            Spacer(minLength: 8)
                            actions()
                        }
                        .frame(minHeight: 44)

                        Text(title)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(isDark ? CosignTheme.darkInk : CosignTheme.ink)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .accessibilityAddTraits(.isHeader)
                            .accessibilityIdentifier("workspace-route-title")
                    }
                    .padding(.horizontal, 11)
                    .padding(.vertical, 6)
                    .cosignWorkspaceHeaderSurface(isDark: isDark)
                } else {
                    HStack(spacing: 0) {
                        CosignWordmarkArtwork(isDark: isDark, width: wordmarkWidth)
                        Text(title)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(isDark ? CosignTheme.darkInk : CosignTheme.ink)
                            .lineLimit(1)
                            .minimumScaleFactor(0.72)
                            .allowsTightening(true)
                            .frame(width: titleWidth, alignment: .leading)
                            .accessibilityAddTraits(.isHeader)
                            .accessibilityIdentifier("workspace-route-title")
                        Spacer(minLength: 0)
                        actions()
                    }
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 4)
                    .cosignWorkspaceHeaderSurface(isDark: isDark)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
            .preference(
                key: CosignRouteHeaderWidthPreferenceKey.self,
                value: geometry.size.width
            )
        }
        .frame(height: dynamicTypeSize.isAccessibilitySize ? 144 : isNarrow ? 84 : 52)
        .onPreferenceChange(CosignRouteHeaderWidthPreferenceKey.self) { width in
            measuredWidth = width
        }
    }
}

/// Shared heading scale and copy spacing for authenticated workspace pages.
/// The floating route header remains a separate, compact navigation element.
struct CosignWorkspacePageHeading: View {
    let title: String
    let detail: String?
    let isDark: Bool
    var detailFont: Font = .subheadline
    var detailLineLimit: Int? = nil
    var accessibilityIdentifier: String? = nil

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private var ink: Color { isDark ? CosignTheme.darkInk : CosignTheme.ink }
    private var muted: Color { isDark ? CosignTheme.darkMuted : CosignTheme.muted }

    var body: some View {
        VStack(alignment: .leading, spacing: detail == nil ? 0 : 6) {
            if let accessibilityIdentifier {
                titleLabel.accessibilityIdentifier(accessibilityIdentifier)
            } else {
                titleLabel
            }
            if let detail {
                Text(detail)
                    .font(detailFont)
                    .foregroundStyle(muted)
                    .lineSpacing(1)
                    .lineLimit(detailLineLimit)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var titleLabel: some View {
        Text(title)
            .font(.system(.largeTitle, design: .rounded, weight: .bold))
            .tracking(dynamicTypeSize.isAccessibilitySize ? 0 : -1.15)
            .foregroundStyle(ink)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityAddTraits(.isHeader)
    }
}

/// Onboarding wordmarks follow a consistent centered alignment on each step.
struct CosignCenteredWordmark: View {
    let isDark: Bool
    var width: CGFloat = 132

    var body: some View {
        CosignWordmarkArtwork(isDark: isDark, width: width)
            .offset(x: width * CosignTheme.wordmarkOpticalCenterOffset)
            .frame(maxWidth: .infinity, alignment: .center)
    }
}

/// Keeps the Creator and Brand setup screens on the same compact, centered
/// rhythm while leaving the form content below it aligned for easy scanning.
struct CosignOnboardingStepHeader: View {
    let role: String
    let step: Int
    let total: Int
    let title: String
    var titleAccessibilityIdentifier: String? = nil
    let detail: String
    let isDark: Bool
    var accent: Color? = nil
    var backDisabled: Bool = false
    let onBack: () -> Void

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private var tint: Color { accent ?? (isDark ? CosignTheme.darkAppearanceAccent : CosignTheme.appearanceAccent) }
    private var muted: Color { isDark ? CosignTheme.darkMuted : CosignTheme.muted }
    private var ink: Color { isDark ? CosignTheme.darkInk : CosignTheme.ink }

    private var titleLabel: some View {
        Text(title)
            .font(.system(.largeTitle, design: .rounded, weight: .bold))
            .tracking(-1.15)
            .foregroundStyle(ink)
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityAddTraits(.isHeader)
    }

    @ViewBuilder private var accessibleTitleLabel: some View {
        if let titleAccessibilityIdentifier {
            titleLabel.accessibilityIdentifier(titleAccessibilityIdentifier)
        } else {
            titleLabel
        }
    }

    var body: some View {
        VStack(spacing: 12) {
            Group {
                if dynamicTypeSize.isAccessibilitySize {
                    VStack(alignment: .leading, spacing: 4) {
                        CosignCenteredWordmark(isDark: isDark, width: 112)
                            .frame(maxWidth: .infinity, minHeight: 44)
                        HStack {
                            CosignBackButton(title: "Back", isDark: isDark, action: onBack)
                                .disabled(backDisabled)
                            Spacer(minLength: 0)
                        }
                    }
                } else {
                    ZStack {
                        HStack {
                            CosignBackButton(title: "Back", isDark: isDark, action: onBack)
                                .disabled(backDisabled)
                            Spacer(minLength: 0)
                        }
                        CosignCenteredWordmark(isDark: isDark, width: 112)
                            .allowsHitTesting(false)
                    }
                    .frame(minHeight: 44)
                }
            }

            VStack(alignment: .leading, spacing: 4) {
                accessibleTitleLabel

                Text(detail)
                    .font(.subheadline)
                    .foregroundStyle(muted)
                    .multilineTextAlignment(.leading)
                    .lineSpacing(1)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: 360, alignment: .leading)
            }

            VStack(spacing: 6) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(role.uppercased())
                        .font(.caption.weight(.bold))
                        .tracking(1.15)
                        .foregroundStyle(tint)
                    Spacer(minLength: 8)
                    Text("\(step) of \(total)")
                        .font(.caption.weight(.semibold).monospacedDigit())
                        .foregroundStyle(muted)
                }

                HStack(spacing: 4) {
                    ForEach(1...max(total, 1), id: \.self) { index in
                        Capsule(style: .continuous)
                            .fill(index < step ? tint.opacity(0.44) : index == step ? tint : muted.opacity(0.18))
                            .frame(height: 3)
                    }
                }
                .accessibilityHidden(true)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(role), step \(step) of \(total)")
            .accessibilityValue("\(step) of \(total)")
        }
        .frame(maxWidth: .infinity)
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
                .background {
                    if isDark {
                        Capsule().fill(.ultraThinMaterial)
                            .overlay { Capsule().fill(CosignTheme.darkSurface.opacity(0.86)) }
                    } else {
                        Capsule().fill(CosignTheme.softSurface)
                    }
                }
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

/// Unified opaque content card for Creator and Brand workspace screens.
/// Light mode uses the approved pale lilac wash (`contentGlassWash`) without
/// translucent gray casts; dark mode uses `darkSurface` with a subtle violet wash.
struct CosignCardStyle: ViewModifier {
    let isDark: Bool
    var padding: CGFloat = CosignTheme.cardPadding
    var cornerRadius: CGFloat = CosignTheme.cardRadius
    var emphasized: Bool = false

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        content
            .padding(padding)
            .background {
                if isDark {
                    shape.fill(CosignTheme.darkSurface)
                        .overlay {
                            shape.fill(CosignTheme.darkAppearanceAccent.opacity(emphasized ? 0.11 : 0.06))
                        }
                } else {
                    shape.fill(CosignTheme.contentGlassWash)
                }
            }
            .overlay {
                shape.strokeBorder(CosignTheme.contentBorderStyle(isDark: isDark), lineWidth: 1)
                    .allowsHitTesting(false)
            }
            .shadow(
                color: CosignTheme.purple.opacity(isDark ? 0.08 : (emphasized ? 0.07 : 0.035)),
                radius: emphasized ? 18 : 12,
                x: 0,
                y: emphasized ? 8 : 5
            )
    }
}

/// Shared surface for workspace inputs, search bars, filter menus, and load-more controls.
struct CosignControlSurfaceStyle: ViewModifier {
    let isDark: Bool
    var cornerRadius: CGFloat = CosignTheme.controlRadius

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        content
            .background {
                if isDark {
                    shape.fill(CosignTheme.darkSurface)
                        .overlay { shape.fill(CosignTheme.darkAppearanceAccent.opacity(0.06)) }
                } else {
                    shape.fill(CosignTheme.contentGlassWash)
                }
            }
            .overlay {
                shape.strokeBorder(
                    isDark ? CosignTheme.darkSoftBorder : CosignTheme.softBorder,
                    lineWidth: 1
                )
                .allowsHitTesting(false)
            }
            .contentShape(shape)
    }
}

/// Shared primary CTA style across Creator and Brand workspaces.
struct CosignPrimaryButtonStyle: ButtonStyle {
    let isDark: Bool
    var fullWidth: Bool = true
    var cornerRadius: CGFloat = CosignTheme.controlRadius

    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        let fill = isDark ? CosignTheme.darkAppearanceAccent : CosignTheme.purple
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        configuration.label
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(isEnabled ? (isDark ? CosignTheme.darkCanvas : Color.white) : (isDark ? CosignTheme.darkMuted : CosignTheme.muted))
            .padding(.horizontal, 16)
            .frame(maxWidth: fullWidth ? .infinity : nil, minHeight: 46)
            .background(isEnabled ? fill : (isDark ? CosignTheme.darkSoftBorder.opacity(0.4) : CosignTheme.softBorder), in: shape)
            .opacity(configuration.isPressed ? 0.86 : 1)
            .contentShape(shape)
    }
}

/// Shared secondary button style across Creator and Brand workspaces.
struct CosignSecondaryButtonStyle: ButtonStyle {
    let isDark: Bool
    var fullWidth: Bool = false
    var cornerRadius: CGFloat = CosignTheme.controlRadius

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(CosignTheme.selectionAccent(isDark: isDark))
            .padding(.horizontal, 14)
            .frame(maxWidth: fullWidth ? .infinity : nil, minHeight: 44)
            .cosignControlSurface(isDark: isDark, cornerRadius: cornerRadius)
            .opacity(configuration.isPressed ? 0.82 : 1)
    }
}

/// Clean section heading with optional 1-line subtitle and hairline rule.
struct CosignSectionHeader: View {
    let title: String
    var detail: String? = nil
    let isDark: Bool

    private var ink: Color { isDark ? CosignTheme.darkInk : CosignTheme.ink }
    private var muted: Color { isDark ? CosignTheme.darkMuted : CosignTheme.muted }

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.system(.title3, design: .rounded, weight: .bold))
                .tracking(-0.3)
                .foregroundStyle(ink)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            if let detail {
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

extension View {
    func cosignCard(
        isDark: Bool,
        padding: CGFloat = CosignTheme.cardPadding,
        cornerRadius: CGFloat = CosignTheme.cardRadius,
        emphasized: Bool = false
    ) -> some View {
        modifier(CosignCardStyle(
            isDark: isDark,
            padding: padding,
            cornerRadius: cornerRadius,
            emphasized: emphasized
        ))
    }

    func cosignControlSurface(
        isDark: Bool,
        cornerRadius: CGFloat = CosignTheme.controlRadius
    ) -> some View {
        modifier(CosignControlSurfaceStyle(isDark: isDark, cornerRadius: cornerRadius))
    }
}
