import SwiftUI

struct CreatorQuestListView: View {
    let appearance: CosignAppearance

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dismiss) private var dismiss

    private var dark: Bool { colorScheme == .dark }
    private var ink: Color { dark ? CosignTheme.darkInk : CosignTheme.ink }
    private var muted: Color { dark ? CosignTheme.darkMuted : CosignTheme.muted }
    private var surface: Color { dark ? CosignTheme.darkSurface : .white }
    private var canvas: Color { dark ? CosignTheme.darkCanvas : CosignTheme.canvas }

    var body: some View {
        ZStack {
            canvas.ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Button { dismiss() } label: {
                        Label("Back to Office", systemImage: "chevron.left")
                            .font(.subheadline.weight(.semibold)).frame(minHeight: 44)
                    }
                    .buttonStyle(.plain).foregroundStyle(CosignTheme.purple)

                    Text("Daily quests")
                        .font(.system(size: 31, weight: .bold)).tracking(-0.8)
                        .foregroundStyle(ink).accessibilityAddTraits(.isHeader)

                    VStack(alignment: .leading, spacing: 9) {
                        Text("NOT LIVE")
                            .font(.caption2.weight(.bold)).tracking(0.5)
                            .foregroundStyle(dark ? Color(red: 230 / 255, green: 220 / 255, blue: 248 / 255) : Color(red: 79 / 255, green: 58 / 255, blue: 131 / 255))
                            .padding(.horizontal, 10).padding(.vertical, 6)
                            .background(dark ? Color(red: 61 / 255, green: 50 / 255, blue: 79 / 255) : Color(red: 238 / 255, green: 234 / 255, blue: 248 / 255), in: Capsule())
                            .accessibilityLabel("Daily quests not live")
                        Text("Quest assignments aren’t live yet.")
                            .font(.headline).foregroundStyle(ink)
                            .fixedSize(horizontal: false, vertical: true)
                        Text("There are no active targets or quest awards on your account. When quests launch, this page will show each assigned target, its verified progress, and the single award for completing it.")
                            .font(.footnote).foregroundStyle(muted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading).padding(18)
                    .background(surface, in: RoundedRectangle(cornerRadius: 17))
                    .overlay(RoundedRectangle(cornerRadius: 17).strokeBorder(
                        dark ? Color.white.opacity(0.12) : CosignTheme.lavenderWash, lineWidth: 1
                    ))
                    .accessibilityElement(children: .contain)

                    Text("Your account and Credits haven’t been changed.")
                        .font(.caption).foregroundStyle(muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: 620, alignment: .leading).frame(maxWidth: .infinity)
                .padding(.horizontal, 18).padding(.top, 20).padding(.bottom, 34)
            }
            .scrollIndicators(.hidden)
        }
        .preferredColorScheme(colorScheme(for: appearance))
    }

    private func colorScheme(for value: CosignAppearance) -> ColorScheme? {
        switch value {
        case .light: .light
        case .dark: .dark
        case .system: nil
        }
    }
}
