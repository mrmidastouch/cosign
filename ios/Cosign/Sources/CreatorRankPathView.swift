import SwiftUI

struct CreatorRankPathView: View {
    let appearance: CosignAppearance

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dismiss) private var dismiss
    @State private var snapshot: CreatorRankPathSnapshot?
    @State private var isLoading = true
    @State private var failed = false
    @ScaledMetric(relativeTo: .largeTitle) private var balanceFontSize = 48.0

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

                    Text("Cosign ranks")
                        .font(.system(size: 31, weight: .bold)).tracking(-0.8)
                        .foregroundStyle(ink).accessibilityAddTraits(.isHeader)
                    Text("Your rank progress is based on Credits recorded by Cosign’s verified server ledger.")
                        .font(.subheadline).foregroundStyle(muted)
                        .fixedSize(horizontal: false, vertical: true)

                    if isLoading {
                        ProgressView("Loading verified progress…")
                            .font(.footnote).foregroundStyle(muted)
                            .frame(maxWidth: .infinity, minHeight: 72, alignment: .leading)
                    } else if failed {
                        stateCard(
                            title: "Rank progress couldn’t load.",
                            detail: "Check your connection and try again. Your server-recorded progress hasn’t been changed."
                        ) {
                            Button("Try again") { Task { await load() } }
                                .buttonStyle(.borderedProminent).tint(CosignTheme.purple)
                                .frame(minHeight: 44)
                        }
                    } else if let snapshot {
                        balanceCard(snapshot.credits_balance)
                        if snapshot.rank_path.isEmpty {
                            stateCard(
                                title: "Rank milestones aren’t active yet.",
                                detail: "Your verified balance is shown above. Rank names and thresholds will appear after Cosign configures them."
                            )
                        } else {
                            let currentIndex = snapshot.rank_path.lastIndex {
                                $0.credits_required <= snapshot.credits_balance
                            } ?? -1
                            VStack(spacing: 10) {
                                ForEach(snapshot.rank_path.indices, id: \.self) { index in
                                    rankCard(snapshot.rank_path[index], index: index, currentIndex: currentIndex)
                                }
                            }
                            .accessibilityLabel("Configured rank path")
                        }
                        if snapshot.private_campaign_access {
                            Text("Private campaign access is active on your account.")
                                .font(.subheadline.weight(.semibold)).foregroundStyle(ink)
                                .frame(maxWidth: .infinity, alignment: .leading).padding(14)
                                .background(surface, in: RoundedRectangle(cornerRadius: 14))
                                .overlay(RoundedRectangle(cornerRadius: 14)
                                    .strokeBorder(CosignTheme.purple.opacity(0.65), lineWidth: 1))
                                .accessibilityAddTraits(.isStaticText)
                        }
                        Text("More ranks may be added as Cosign grows.")
                            .font(.caption).foregroundStyle(muted)
                    }
                }
                .frame(maxWidth: 620, alignment: .leading).frame(maxWidth: .infinity)
                .padding(.horizontal, 18).padding(.top, 20).padding(.bottom, 34)
            }
            .scrollIndicators(.hidden)
        }
        .preferredColorScheme(colorScheme(for: appearance))
        .task { await load() }
    }

    private func load() async {
        isLoading = true
        failed = false
        do {
            snapshot = try await CreatorRankPathService.load()
        } catch {
            snapshot = nil
            failed = true
        }
        isLoading = false
    }

    private func balanceCard(_ balance: Int) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Cosign Credits").font(.caption.weight(.bold)).foregroundStyle(.white.opacity(0.88))
            Text(balance.formatted())
                .font(.system(size: balanceFontSize, weight: .bold, design: .rounded)).tracking(-1.5)
                .foregroundStyle(.white).accessibilityLabel("\(balance.formatted()) Cosign Credits")
            Text("earned from verified activity").font(.caption).foregroundStyle(.white.opacity(0.82))
        }
        .frame(maxWidth: .infinity, alignment: .leading).padding(20)
        .background(LinearGradient(
            colors: [Color(red: 64.0 / 255.0, green: 38.0 / 255.0, blue: 115.0 / 255.0),
                     Color(red: 97.0 / 255.0, green: 70.0 / 255.0, blue: 158.0 / 255.0)],
            startPoint: .topLeading, endPoint: .bottomTrailing
        ), in: RoundedRectangle(cornerRadius: 19))
        .overlay(RoundedRectangle(cornerRadius: 19).strokeBorder(Color.white.opacity(0.22), lineWidth: 1))
    }

    private func rankCard(_ rank: CreatorRankMilestone, index: Int,
                          currentIndex: Int) -> some View {
        let isCurrent = currentIndex == index
        let earned = currentIndex >= index
        let status = isCurrent ? "Current" : earned ? "Earned" : "Locked"
        let badgeColors: [Color] = [CosignTheme.purple, Color(red: 39.0 / 255, green: 107.0 / 255, blue: 130.0 / 255),
            Color(red: 126.0 / 255, green: 74.0 / 255, blue: 41.0 / 255), Color(red: 63.0 / 255, green: 112.0 / 255, blue: 69.0 / 255),
            Color(red: 139.0 / 255, green: 63.0 / 255, blue: 96.0 / 255), Color(red: 83.0 / 255, green: 92.0 / 255, blue: 135.0 / 255)]

        return HStack(alignment: .center, spacing: 12) {
            Text("\(index + 1)")
                .font(.caption.weight(.bold)).foregroundStyle(.white)
                .frame(width: 38, height: 38)
                .background(badgeColors[index % badgeColors.count], in: Circle())
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(rank.display_name).font(.subheadline.weight(.bold)).foregroundStyle(ink)
                    .fixedSize(horizontal: false, vertical: true)
                Text("\(rank.credits_required.formatted()) verified Credits")
                    .font(.caption).foregroundStyle(muted)
                Text(rank.private_campaign_access
                     ? "Private campaign access unlocks at this rank."
                     : "Rank milestone based on verified activity.")
                    .font(.caption2).foregroundStyle(muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 4)
            Text(status).font(.caption2.weight(.bold)).foregroundStyle(CosignTheme.purple)
                .padding(.horizontal, 9).padding(.vertical, 6)
                .background(CosignTheme.lavenderWash, in: Capsule())
                .accessibilityLabel("\(rank.display_name), \(status)")
        }
        .frame(maxWidth: .infinity, alignment: .leading).padding(14)
        .background(surface, in: RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(
            isCurrent ? CosignTheme.purple : (dark ? Color.white.opacity(0.12) : CosignTheme.lavenderWash),
            lineWidth: isCurrent ? 2 : 1
        ))
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isCurrent ? .isSelected : [])
    }

    private func stateCard(title: String, detail: String) -> some View {
        stateCard(title: title, detail: detail) { EmptyView() }
    }

    private func stateCard<Content: View>(title: String, detail: String,
                                          @ViewBuilder action: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(ink)
            Text(detail).font(.footnote).foregroundStyle(muted)
                .fixedSize(horizontal: false, vertical: true)
            action()
        }
        .frame(maxWidth: .infinity, alignment: .leading).padding(16)
        .background(surface, in: RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(
            dark ? Color.white.opacity(0.12) : CosignTheme.lavenderWash, lineWidth: 1
        ))
        .accessibilityElement(children: .contain)
    }

    private func colorScheme(for value: CosignAppearance) -> ColorScheme? {
        switch value {
        case .light: .light
        case .dark: .dark
        case .system: nil
        }
    }
}
