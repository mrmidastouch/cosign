import SwiftUI

struct CreatorTrainingView: View {
    let onOpenDesk: () -> Void
    let onOpenBoard: (() -> Void)?
    let onOpenCommunity: (() -> Void)?
    let onOpenDeals: (() -> Void)?

    @Environment(\.colorScheme) private var colorScheme
    @ScaledMetric(relativeTo: .largeTitle) private var titleSize: CGFloat = 32
    @ScaledMetric(relativeTo: .title2) private var heroTitleSize: CGFloat = 27

    private var dark: Bool { colorScheme == .dark }
    private var ink: Color { dark ? CosignTheme.darkInk : CosignTheme.ink }
    private var muted: Color { dark ? CosignTheme.darkMuted : CosignTheme.muted }
    private var surface: Color { dark ? CosignTheme.darkSurface : .white }
    private var canvas: Color { dark ? CosignTheme.darkCanvas : CosignTheme.canvas }

    private let tracks: [(String, String, String)] = [
        ("sparkles", "Getting started", "A clear introduction to the Cosign creator experience."),
        ("square.3.layers.3d", "Campaign work", "How briefs, deliverables, and collaboration fit together."),
        ("chart.xyaxis.line", "Growing your practice", "Build steady habits as you take on new creator work."),
    ]

    var body: some View {
        ZStack {
            canvas.ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    header
                    titleRow.padding(.top, 23)
                    hero.padding(.top, 17)
                    trackSection.padding(.top, 25)
                    Text("No lessons are available yet. Training will open when the curriculum is ready.")
                        .font(.footnote).foregroundStyle(muted)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 13)
                }
                .frame(maxWidth: 620, alignment: .leading)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 18).padding(.top, 18).padding(.bottom, 28)
            }
            .scrollIndicators(.hidden)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { navigationBar }
        .toolbar(.hidden, for: .navigationBar)
    }

    private var header: some View {
        HStack {
            Image("CosignWordmark").renderingMode(dark ? .template : .original)
                .resizable().scaledToFit().frame(width: 126).foregroundStyle(ink)
                .accessibilityLabel("Cosign")
            Spacer()
            Text("Creator").font(.caption.weight(.semibold)).foregroundStyle(muted)
        }
    }

    private var titleRow: some View {
        HStack(alignment: .bottom, spacing: 12) {
            VStack(alignment: .leading, spacing: 5) {
                Text("CREATOR LEARNING").font(.caption2.weight(.bold)).tracking(1.1)
                    .foregroundStyle(CosignTheme.purple)
                Text("Training").font(.system(size: titleSize, weight: .bold)).tracking(-0.7)
                    .foregroundStyle(ink).accessibilityAddTraits(.isHeader)
            }
            Spacer(minLength: 5)
            Label("Coming soon", systemImage: "lock.fill")
                .font(.caption.weight(.semibold)).foregroundStyle(CosignTheme.purple)
                .padding(.horizontal, 11).padding(.vertical, 8)
                .background(dark ? CosignTheme.darkSurface : CosignTheme.lavenderWash, in: Capsule())
                .accessibilityLabel("Training, coming soon")
        }
    }

    private var hero: some View {
        ZStack(alignment: .leading) {
            RoundedRectangle(cornerRadius: 25)
                .fill(LinearGradient(colors: dark
                    ? [Color(red: 0.16, green: 0.13, blue: 0.22), Color(red: 0.24, green: 0.19, blue: 0.34)]
                    : [Color(red: 0.94, green: 0.91, blue: 0.98), Color(red: 0.87, green: 0.83, blue: 0.96)],
                    startPoint: .topLeading, endPoint: .bottomTrailing))
            HStack(spacing: 4) {
                VStack(alignment: .leading, spacing: 10) {
                    Text("MADE FOR CREATORS").font(.caption2.weight(.bold))
                        .tracking(1.1).foregroundStyle(dark ? Color(red: 0.79, green: 0.72, blue: 1) : CosignTheme.purple)
                    Text("Learn the craft.\nBuild what’s next.")
                        .font(.system(size: heroTitleSize, weight: .bold)).tracking(-0.8)
                        .foregroundStyle(ink).fixedSize(horizontal: false, vertical: true)
                        .accessibilityAddTraits(.isHeader)
                    Text("Practical creator learning is in the works. Lessons aren’t open yet.")
                        .font(.footnote).foregroundStyle(muted).fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                OrbView().frame(width: 134, height: 134)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 19).padding(.vertical, 22)
        }
        .fixedSize(horizontal: false, vertical: true)
        .overlay(RoundedRectangle(cornerRadius: 25).strokeBorder(
            dark ? Color.white.opacity(0.09) : Color.white.opacity(0.75), lineWidth: 1))
    }

    private var trackSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .bottom) {
                VStack(alignment: .leading, spacing: 5) {
                    Text("A THOUGHTFUL PLACE TO BEGIN").font(.caption2.weight(.bold))
                        .tracking(0.8).foregroundStyle(CosignTheme.purple)
                    Text("Three useful tracks").font(.title3.weight(.bold)).tracking(-0.4)
                        .foregroundStyle(ink).accessibilityAddTraits(.isHeader)
                }
                Spacer()
                Text("In the works").font(.caption.weight(.semibold)).foregroundStyle(muted)
            }
            ForEach(Array(tracks.enumerated()), id: \.offset) { _, track in
                HStack(spacing: 12) {
                    Image(systemName: track.0).font(.body.weight(.medium))
                        .foregroundStyle(CosignTheme.purple).frame(width: 42, height: 42)
                        .background(dark ? CosignTheme.darkCanvas : CosignTheme.lavenderWash,
                                    in: RoundedRectangle(cornerRadius: 13))
                    VStack(alignment: .leading, spacing: 3) {
                        Text(track.1).font(.subheadline.weight(.semibold)).foregroundStyle(ink)
                        Text(track.2).font(.caption).foregroundStyle(muted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 4)
                    Label("Soon", systemImage: "lock.fill")
                        .font(.caption2.weight(.semibold)).foregroundStyle(muted)
                        .labelStyle(.iconOnly).accessibilityLabel("Locked, coming soon")
                }
                .padding(.horizontal, 13).padding(.vertical, 12)
                .background(surface, in: RoundedRectangle(cornerRadius: 17))
                .overlay(RoundedRectangle(cornerRadius: 17).strokeBorder(
                    dark ? Color.white.opacity(0.09) : CosignTheme.lavenderWash, lineWidth: 1))
                .accessibilityElement(children: .combine)
                .accessibilityHint("Coming soon. Lessons are not available yet.")
            }
        }
    }

    private var navigationBar: some View {
        HStack(spacing: 0) {
            Button(action: onOpenDesk) { navItem("Desk", icon: "house") }.buttonStyle(.plain)
            routeItem("Board", icon: "rectangle.stack", action: onOpenBoard)
            routeItem("Community", icon: "person.2", action: onOpenCommunity)
            routeItem("Deals", icon: "briefcase", action: onOpenDeals)
            navItem("Training", icon: "book.closed", selected: true)
            navItem("Office", icon: "person.crop.circle", disabled: true)
        }
        .padding(6).background(surface, in: RoundedRectangle(cornerRadius: 21))
        .overlay(RoundedRectangle(cornerRadius: 21).strokeBorder(
            dark ? Color.white.opacity(0.1) : CosignTheme.lavenderWash, lineWidth: 1))
        .padding(.horizontal, 10).padding(.bottom, 5)
    }

    @ViewBuilder private func routeItem(_ title: String, icon: String, action: (() -> Void)?) -> some View {
        if let action {
            Button(action: action) { navItem(title, icon: icon) }.buttonStyle(.plain)
        } else {
            navItem(title, icon: icon, disabled: true)
        }
    }

    private func navItem(_ title: String, icon: String, selected: Bool = false,
                         disabled: Bool = false) -> some View {
        VStack(spacing: 4) {
            Image(systemName: icon).font(.body)
            Text(title).font(.caption2.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.75)
        }
        .foregroundStyle(selected ? CosignTheme.purple : muted.opacity(disabled ? 0.55 : 1))
        .frame(maxWidth: .infinity, minHeight: 56)
        .background(selected ? CosignTheme.lavenderWash : Color.clear,
                    in: RoundedRectangle(cornerRadius: 15))
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityHint(disabled ? "Not available yet" : "")
    }
}

private struct OrbView: View {
    var body: some View {
        ZStack {
            Circle().fill(RadialGradient(colors: [.white, Color(red: 0.79, green: 0.68, blue: 0.98),
                                                   Color(red: 0.47, green: 0.34, blue: 0.82)],
                                        center: .init(x: 0.3, y: 0.25), startRadius: 2, endRadius: 105))
                .shadow(color: CosignTheme.purple.opacity(0.3), radius: 20, y: 12)
            Ellipse().stroke(.white.opacity(0.72), lineWidth: 1).padding(.horizontal, -15)
                .rotationEffect(.degrees(-22))
            Ellipse().stroke(.white.opacity(0.42), lineWidth: 1).padding(.horizontal, -25)
                .rotationEffect(.degrees(22))
            Circle().fill(.white).frame(width: 10).blur(radius: 1).offset(x: -30, y: -31)
        }
    }
}
