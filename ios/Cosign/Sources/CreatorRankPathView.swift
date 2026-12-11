import SwiftUI

enum CreatorRankPathRefreshPolicy {
    static func shouldRefreshOnForeground(wasActive: Bool, isActive: Bool) -> Bool {
        !wasActive && isActive
    }
}

enum CreatorRankPathOwnerPolicy {
    static func matchesOwner(expectedOwnerID: UUID, authenticatedOwnerID: UUID?) -> Bool {
        authenticatedOwnerID == expectedOwnerID
    }

    static func acceptsResult(
        requestGeneration: Int,
        currentGeneration: Int,
        requestOwnerID: UUID,
        currentOwnerID: UUID?,
        loadedOwnerID: UUID?
    ) -> Bool {
        requestGeneration == currentGeneration &&
            requestOwnerID == currentOwnerID && requestOwnerID == loadedOwnerID
    }

    static func ownerChanged(nextOwnerID: UUID?, loadedOwnerID: UUID?) -> Bool {
        nextOwnerID != loadedOwnerID
    }
}

struct CreatorRankPathView: View {
    let appearance: CosignAppearance

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.dismiss) private var dismiss
    @Environment(\.cosignWorkspaceHeaderIsPresented) private var workspaceHeaderIsPresented
    @State private var snapshot: CreatorRankPathSnapshot?
    @State private var isLoading = true
    @State private var failed = false
    @State private var refreshFailed = false
    @State private var loadGeneration = 0
    @State private var loadedOwnerID: UUID?
    @ScaledMetric(relativeTo: .largeTitle) private var balanceFontSize = 40.0

    private var dark: Bool { colorScheme == .dark }
    private var ink: Color { dark ? CosignTheme.darkInk : CosignTheme.ink }
    private var muted: Color { dark ? CosignTheme.darkMuted : CosignTheme.muted }
    private var surface: Color { dark ? CosignTheme.darkSurface : CosignTheme.softSurface }
    private var canvas: Color { dark ? CosignTheme.darkCanvas : CosignTheme.canvas }
    private var accent: Color { dark ? CosignTheme.darkAppearanceAccent : CosignTheme.appearanceAccent }
    private func glassCard(cornerRadius: CGFloat, emphasized: Bool = false) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        return Group {
            if dark {
                // Keep rank cards on an authored violet plate across OS versions;
                // system material can flatten the dark palette toward gray.
                shape.fill(CosignTheme.darkSurface)
                    .overlay {
                        shape.fill(accent.opacity(emphasized ? 0.12 : 0.08))
                    }
            } else {
                shape.fill(CosignTheme.contentGlassWash)
            }
        }
        .overlay {
            if dark {
                shape.strokeBorder(CosignTheme.darkSoftBorder, lineWidth: 1)
            } else {
                shape.strokeBorder(CosignTheme.contentGlassBorder, lineWidth: 1)
            }
        }
        .shadow(color: CosignTheme.purple.opacity(dark ? 0.08 : 0.045),
                radius: emphasized ? 20 : 12, x: 0, y: emphasized ? 9 : 5)
    }

    var body: some View {
        ZStack {
            canvas.ignoresSafeArea()
                .overlay(alignment: .topTrailing) {
                    GeometryReader { geometry in
                        RadialGradient(
                            colors: [
                                dark ? CosignTheme.darkAppearanceAccent.opacity(0.15) : CosignTheme.lavenderWash.opacity(0.72),
                                .clear
                            ],
                            center: .center,
                            startRadius: 18,
                            endRadius: 235
                        )
                        .frame(width: min(geometry.size.width * 1.2, 460), height: min(geometry.size.width * 1.2, 460))
                        .position(x: geometry.size.width * 0.88, y: 34)
                        .accessibilityHidden(true)
                        .allowsHitTesting(false)
                    }
                }
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Button { dismiss() } label: {
                        Label("Back to Office", systemImage: "chevron.left")
                            .font(.subheadline.weight(.semibold))
                            .padding(.horizontal, 13)
                            .frame(minHeight: 44)
                            .background {
                                let shape = Capsule()
                                if dark {
                                    shape.fill(CosignTheme.darkSurface)
                                        .overlay { shape.fill(accent.opacity(0.07)) }
                                } else {
                                    shape.fill(CosignTheme.contentGlassWash)
                                }
                            }
                            .overlay(Capsule().strokeBorder(
                            CosignTheme.contentBorderStyle(isDark: dark),
                                lineWidth: 1
                            ))
                    }
                    .buttonStyle(.plain).foregroundStyle(accent)

                    if !workspaceHeaderIsPresented {
                        CosignWorkspacePageHeading(title: "Rank path", detail: nil, isDark: dark)
                    }

                    if isLoading {
                        HStack(spacing: 10) {
                            ProgressView().tint(accent)
                                .accessibilityHidden(true)
                            Text("Loading ranks…")
                                .font(.footnote).foregroundStyle(muted)
                        }
                        .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
                        .accessibilityElement(children: .combine)
                        .accessibilityLabel("Loading rank path")
                        .accessibilityAddTraits(.updatesFrequently)
                        .accessibilityIdentifier("creator.rank-path.loading")
                    } else if failed {
                        stateCard(
                            title: "Rank progress couldn’t load.",
                            detail: loadedOwnerID == nil
                                ? "Sign in to view rank progress."
                                : "Check your connection."
                        ) {
                            Button("Try again") { Task { await load() } }
                                .buttonStyle(.borderedProminent).tint(accent)
                                .frame(minHeight: 44)
                                .accessibilityHint("Reloads your Credits balance and configured ranks")
                                .accessibilityIdentifier("creator.rank-path.retry")
                        }
                    } else if let snapshot {
                        if refreshFailed {
                            refreshFailureNotice
                        }
                        progressCard(snapshot)
                        if !snapshot.rank_path.isEmpty {
                            let currentIndex = snapshot.rank_path.lastIndex {
                                $0.credits_required <= snapshot.credits_balance
                            } ?? -1
                            Text("Rank milestones")
                                .font(.title2.weight(.bold))
                                .foregroundStyle(ink)
                                .accessibilityAddTraits(.isHeader)
                                .padding(.top, 3)
                            VStack(spacing: 0) {
                                ForEach(snapshot.rank_path.indices, id: \.self) { index in
                                    rankCard(
                                        snapshot.rank_path[index], index: index,
                                        currentIndex: currentIndex,
                                        isLast: index == snapshot.rank_path.count - 1
                                    )
                                }
                            }
                            .accessibilityLabel("Cosign Credits rank milestones")
                        }
                    }
                }
                .frame(maxWidth: CosignTheme.workspaceContentMaxWidth, alignment: .leading).frame(maxWidth: .infinity)
                .padding(.horizontal, CosignTheme.mobileContentInset).padding(.top, 20).padding(.bottom, 34)
            }
            .scrollIndicators(.hidden)
            .scrollBounceBehavior(.basedOnSize)
            .refreshable { await load() }
        }
        .toolbar(.hidden, for: .navigationBar)
        .navigationBarBackButtonHidden(true)
        .preferredColorScheme(colorScheme(for: appearance))
        .task { await load() }
        .task { await watchAuthChanges() }
        .onChange(of: scenePhase) { previousPhase, nextPhase in
            guard CreatorRankPathRefreshPolicy.shouldRefreshOnForeground(
                wasActive: previousPhase == .active,
                isActive: nextPhase == .active
            ) else { return }
            Task { await load() }
        }
    }

    @MainActor private func load() async {
        loadGeneration += 1
        let request = loadGeneration
        var hasLoadedSnapshot = snapshot != nil
        isLoading = !hasLoadedSnapshot
        failed = false
        refreshFailed = false
        var requestOwnerID: UUID?
        do {
            let client = try CosignBackend.client
            let session = try await client.auth.session
            let ownerID = session.user.id
            requestOwnerID = ownerID
            let authenticatedOwnerID = client.auth.currentSession?.user.id
            guard !Task.isCancelled, request == loadGeneration else { return }
            guard CreatorRankPathOwnerPolicy.matchesOwner(
                expectedOwnerID: ownerID,
                authenticatedOwnerID: authenticatedOwnerID
            ) else {
                recoverAfterOwnerMismatch(request: request, authenticatedOwnerID: authenticatedOwnerID)
                return
            }
            if loadedOwnerID != ownerID {
                loadedOwnerID = ownerID
                snapshot = nil
                hasLoadedSnapshot = false
                refreshFailed = false
                isLoading = true
            }
            let widgetBinding = CreatorWidgetTimelineBridge.currentBinding(for: ownerID)
            let result = try await CreatorRankPathService.load(accessToken: session.accessToken)
            let currentOwnerID = client.auth.currentSession?.user.id
            guard !Task.isCancelled, request == loadGeneration else { return }
            guard CreatorRankPathOwnerPolicy.acceptsResult(
                requestGeneration: request,
                currentGeneration: loadGeneration,
                requestOwnerID: ownerID,
                currentOwnerID: currentOwnerID,
                loadedOwnerID: loadedOwnerID
            ) else {
                recoverAfterOwnerMismatch(request: request, authenticatedOwnerID: currentOwnerID)
                return
            }
            snapshot = result
            if let widgetBinding {
                CreatorWidgetTimelineBridge.update(snapshot: result, binding: widgetBinding)
            }
        } catch {
            let currentOwnerID = (try? CosignBackend.client.auth.currentSession?.user.id) ?? nil
            guard !Task.isCancelled, request == loadGeneration else { return }
            if let requestOwnerID {
                guard CreatorRankPathOwnerPolicy.acceptsResult(
                    requestGeneration: request,
                    currentGeneration: loadGeneration,
                    requestOwnerID: requestOwnerID,
                    currentOwnerID: currentOwnerID,
                    loadedOwnerID: loadedOwnerID
                ) else {
                    recoverAfterOwnerMismatch(request: request, authenticatedOwnerID: currentOwnerID)
                    return
                }
            } else if loadedOwnerID != currentOwnerID {
                recoverAfterOwnerMismatch(request: request, authenticatedOwnerID: currentOwnerID)
                return
            }
            if hasLoadedSnapshot {
                refreshFailed = true
            } else {
                snapshot = nil
                failed = true
            }
        }
        if request == loadGeneration { isLoading = false }
    }

    @MainActor private func recoverAfterOwnerMismatch(request: Int, authenticatedOwnerID: UUID?) {
        guard request == loadGeneration else { return }
        resetForOwnerChange(to: authenticatedOwnerID)
        guard authenticatedOwnerID != nil else {
            failed = true
            isLoading = false
            return
        }
        Task { await load() }
    }

    @MainActor private func watchAuthChanges() async {
        guard let client = try? CosignBackend.client else { return }
        for await (event, session) in client.auth.authStateChanges {
            guard !Task.isCancelled, event != .initialSession else { continue }
            let nextOwnerID = session?.user.id
            guard CreatorRankPathOwnerPolicy.ownerChanged(
                nextOwnerID: nextOwnerID,
                loadedOwnerID: loadedOwnerID
            ) else { continue }
            resetForOwnerChange(to: nextOwnerID)
            if nextOwnerID != nil { await load() }
        }
    }

    @MainActor private func resetForOwnerChange(to ownerID: UUID?) {
        loadGeneration += 1
        loadedOwnerID = ownerID
        snapshot = nil
        refreshFailed = false
        failed = ownerID == nil
        isLoading = ownerID != nil
    }

    private var refreshFailureNotice: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Couldn’t refresh rank progress.")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(ink)
                .accessibilityAddTraits(.isHeader)
            Text("Your last loaded balance and ranks are still shown.")
                .font(.subheadline)
                .foregroundStyle(muted)
                .fixedSize(horizontal: false, vertical: true)
            Button("Try again") { Task { await load() } }
                .buttonStyle(.borderedProminent)
                .tint(accent)
                .frame(minHeight: 44)
                .accessibilityHint("Reloads your Credits balance and configured ranks")
                .accessibilityIdentifier("creator.rank-path.refresh-retry")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(glassCard(cornerRadius: CosignTheme.cardRadius))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("creator.rank-path.refresh-error")
    }

    private func progressCard(_ snapshot: CreatorRankPathSnapshot) -> some View {
        let balance = snapshot.credits_balance
        let nextRank = snapshot.rank_path.first(where: { $0.credits_required > balance })
        return VStack(alignment: .leading, spacing: 11) {
            balanceDetails(balance)

            if !snapshot.rank_path.isEmpty {
                rankProgressMap(snapshot.rank_path, balance: balance)
            }

            if let nextRank {
                nextRankProgressDetails(
                    balance: balance,
                    remaining: CreatorRankProgressPresentation.remainingCredits(
                        creditsBalance: balance, threshold: nextRank.credits_required
                    ),
                    target: nextRank
                )
            }

            if snapshot.rank_path.isEmpty {
                Text("No rank milestones are configured.")
                    .font(.footnote).foregroundStyle(muted)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("creator.rank-path.empty")
            }

        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(18)
        .background(glassCard(cornerRadius: CosignTheme.featuredRadius, emphasized: true))
    }

    private func balanceDetails(_ balance: Int) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text("Cosign Credits")
                .font(.caption.weight(.bold))
                .foregroundStyle(accent)
            Text(balance.formatted())
                .font(.system(size: balanceFontSize, weight: .bold, design: .rounded)).tracking(-1.5)
                .foregroundStyle(ink)
                .lineLimit(1).minimumScaleFactor(0.65)
                .accessibilityLabel("\(balance.formatted()) Cosign Credits")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func rankProgressMap(
        _ path: [CreatorRankMilestone], balance: Int
    ) -> some View {
        CreatorRankProgressMap(
            milestones: path,
            creditsBalance: balance,
            accent: accent,
            muted: muted,
            surface: surface,
            isDark: dark,
            isAccessibilitySize: dynamicTypeSize.isAccessibilitySize
        )
        .padding(.vertical, 2)
    }

    private func nextRankProgressDetails(balance: Int, remaining: Int,
                                         target: CreatorRankMilestone) -> some View {
        Text("\(remaining.formatted()) Credits left")
            .font(.subheadline.weight(.bold).monospacedDigit())
            .foregroundStyle(accent)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Next rank, \(target.display_name). \(balance.formatted()) of \(target.credits_required.formatted()) Credits. \(remaining.formatted()) Credits remaining.")
    }

    private func rankCard(_ rank: CreatorRankMilestone, index: Int,
                          currentIndex: Int, isLast: Bool) -> some View {
        let isCurrent = currentIndex == index
        let earned = currentIndex >= index
        let status = isCurrent ? "Current" : earned ? "Earned" : "Locked"
        let markerFill = isCurrent ? accent : (earned ? CosignTheme.selectionSurface(isDark: dark) : surface)
        let markerColor = isCurrent ? (dark ? CosignTheme.darkCanvas : .white) : accent

        return HStack(alignment: .top, spacing: 13) {
            ZStack {
                Circle()
                    .fill(markerFill)
                    .overlay(Circle().strokeBorder(
                        isCurrent || earned ? Color.clear : (dark ? CosignTheme.darkSoftBorder : CosignTheme.softBorder),
                        lineWidth: 1
                    ))
                if earned {
                    Image(systemName: isCurrent ? "sparkle" : "checkmark")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(markerColor)
                } else {
                    Text("\(index + 1)")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(muted)
                }
            }
            .frame(width: 38, height: 38)
            .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 4) {
                Group {
                    if dynamicTypeSize.isAccessibilitySize {
                        VStack(alignment: .leading, spacing: 4) {
                            rankName(rank.display_name)
                            rankStatus(status, isCurrent: isCurrent)
                        }
                    } else {
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            rankName(rank.display_name)
                            Spacer(minLength: 0)
                            rankStatus(status, isCurrent: isCurrent)
                        }
                    }
                }
                Text("Requires \(rank.credits_required.formatted()) Credits")
                    .font(.caption)
                    .foregroundStyle(muted)
                if rank.private_campaign_access {
                    Label("Unlocks private campaigns", systemImage: "lock.open")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(muted)
                        .padding(.top, 2)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, isCurrent ? 12 : 0)
        .padding(.vertical, 14)
        .background {
            if isCurrent {
                RoundedRectangle(cornerRadius: 17, style: .continuous)
                    .fill(accent.opacity(dark ? 0.12 : 0.065))
            }
        }
        .overlay {
            if isCurrent {
                RoundedRectangle(cornerRadius: 17, style: .continuous)
                    .strokeBorder(accent.opacity(dark ? 0.28 : 0.18), lineWidth: 1)
            }
        }
        .overlay(alignment: .bottom) {
            if !isLast {
                Rectangle()
                    .fill(dark ? CosignTheme.darkSoftBorder : CosignTheme.softBorder)
                    .frame(height: 1)
                    .padding(.leading, 51)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(rank.display_name), \(status), requires \(rank.credits_required.formatted()) Credits\(rank.private_campaign_access ? ", unlocks private campaign access at this rank" : "")")
        .accessibilityAddTraits(isCurrent ? .isSelected : [])
    }

    private func rankName(_ name: String) -> some View {
        Text(name)
            .font(.headline.weight(.semibold))
            .foregroundStyle(ink)
            .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private func rankStatus(_ status: String, isCurrent: Bool) -> some View {
        // The checkmark already identifies earned ranks visually. Keep a text
        // badge only where the marker alone is ambiguous.
        if status != "Earned" {
            Text(status)
                .font(.caption.weight(.semibold))
                .foregroundStyle(isCurrent ? accent : muted)
                .padding(.horizontal, 9).padding(.vertical, 5)
                .background(
                    isCurrent ? accent.opacity(dark ? 0.14 : 0.08) : .clear,
                    in: Capsule()
                )
                .accessibilityHidden(true)
        }
    }

    private func stateCard<Content: View>(title: String, detail: String,
                                          @ViewBuilder action: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(ink)
                .accessibilityAddTraits(.isHeader)
            Text(detail)
                .font(.subheadline)
                .foregroundStyle(muted)
                .fixedSize(horizontal: false, vertical: true)
            action()
        }
        .frame(maxWidth: .infinity, alignment: .leading).padding(16)
        .background(glassCard(cornerRadius: CosignTheme.cardRadius))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("creator.rank-path.error")
    }

    private func colorScheme(for value: CosignAppearance) -> ColorScheme? {
        switch value {
        case .light: .light
        case .dark: .dark
        case .system: nil
        }
    }
}

enum CreatorRankProgressPresentation {
    static func targetThreshold(creditsBalance: Int, configuredThresholds: [Int]) -> Int? {
        configuredThresholds.first(where: { $0 > creditsBalance }) ?? configuredThresholds.last
    }

    static func fraction(creditsBalance: Int, threshold: Int) -> Double {
        guard threshold > 0 else { return creditsBalance >= 0 ? 1 : 0 }
        return min(max(Double(creditsBalance) / Double(threshold), 0), 1)
    }

    static func remainingCredits(creditsBalance: Int, threshold: Int) -> Int {
        max(0, threshold - creditsBalance)
    }
}

/// The orbit maps live Credits to the next configured threshold. The full
/// milestone list below labels every rank, so the ring stays clear of duplicate
/// markers and remains legible at phone sizes.
private struct CreatorRankProgressMap: View {
    let milestones: [CreatorRankMilestone]
    let creditsBalance: Int
    let accent: Color
    let muted: Color
    let surface: Color
    let isDark: Bool
    let isAccessibilitySize: Bool
    private let arcFraction = 0.75

    private var currentRank: CreatorRankMilestone? {
        milestones.last { $0.credits_required <= creditsBalance }
    }

    private var nextRank: CreatorRankMilestone? {
        milestones.first { $0.credits_required > creditsBalance }
    }

    private var targetRank: CreatorRankMilestone? {
        nextRank ?? milestones.last
    }

    private var targetThreshold: Int {
        CreatorRankProgressPresentation.targetThreshold(
            creditsBalance: creditsBalance,
            configuredThresholds: milestones.map(\.credits_required)
        ) ?? 0
    }

    private var fraction: Double {
        CreatorRankProgressPresentation.fraction(
            creditsBalance: creditsBalance,
            threshold: targetThreshold
        ) * arcFraction
    }

    private var progressValue: String {
        if let nextRank {
            let currentLabel = currentRank.map {
                "current rank \($0.display_name)"
            } ?? "no rank reached"
            let remaining = CreatorRankProgressPresentation.remainingCredits(
                creditsBalance: creditsBalance, threshold: nextRank.credits_required
            )
            return "\(creditsBalance.formatted()) of \(nextRank.credits_required.formatted()) Credits to \(nextRank.display_name), " +
                "\(remaining.formatted()) Credits remaining, \(currentLabel)"
        }
        if let currentRank {
            return "\(creditsBalance.formatted()) Credits, highest configured rank \(currentRank.display_name) reached, " +
                "required threshold \(currentRank.credits_required.formatted()) Credits"
        }
        return "\(creditsBalance.formatted()) Credits, no configured rank milestones"
    }

    var body: some View {
        GeometryReader { geometry in
            let center = CGPoint(x: geometry.size.width / 2, y: geometry.size.height / 2)
            let diameter = min(geometry.size.width, geometry.size.height)
            let radius = diameter / 2 - 6

            ZStack {
                Circle()
                    .trim(from: 0, to: CGFloat(arcFraction))
                    .stroke(isDark ? CosignTheme.darkSoftBorder.opacity(0.55) : CosignTheme.softBorder,
                            style: StrokeStyle(lineWidth: 12, lineCap: .round))
                    .rotationEffect(.degrees(135))

                Circle()
                    .trim(from: 0, to: CGFloat(fraction))
                    .stroke(
                        AngularGradient(
                            colors: [accent.opacity(0.62), CosignTheme.purple, accent],
                            center: .center,
                            startAngle: .degrees(-90),
                            endAngle: .degrees(270)
                        ),
                        style: StrokeStyle(lineWidth: 12, lineCap: .round)
                    )
                    .rotationEffect(.degrees(135))

                ZStack {
                    Circle()
                        .fill(surface)
                        .frame(width: 30, height: 30)
                        .overlay(Circle().strokeBorder(CosignTheme.purple, lineWidth: 2))
                        .shadow(color: accent.opacity(0.34), radius: 6, x: 0, y: 1)
                    CosignMarkArtwork(size: 17)
                }
                .position(point(at: fraction, center: center, radius: radius))
                .accessibilityHidden(true)

                VStack(spacing: 2) {
                    Text(targetRank?.display_name ?? "Rank path")
                        .font(.system(.caption2, design: .rounded, weight: .bold))
                        .foregroundStyle(accent)
                        .lineLimit(2)
                        .multilineTextAlignment(.center)
                        .minimumScaleFactor(0.7)
                    Text("\(creditsBalance.formatted()) / \(targetThreshold.formatted())")
                        .font(.system(size: 20, weight: .bold, design: .rounded).monospacedDigit())
                        .foregroundStyle(inkColor)
                        .lineLimit(1)
                        .minimumScaleFactor(0.55)
                    Text(nextRank == nil ? "Highest configured rank" : "Credits to next rank")
                        .font(.system(.caption2, weight: .bold))
                        .foregroundStyle(muted)
                        .multilineTextAlignment(.center)
                        .lineLimit(2)
                        .minimumScaleFactor(0.75)
                }
                .frame(maxWidth: diameter * 0.7)
                .accessibilityHidden(true)
            }
            .frame(width: diameter, height: diameter)
            .position(x: geometry.size.width / 2, y: geometry.size.height / 2)
        }
        .frame(width: isAccessibilitySize ? 214 : 184,
               height: isAccessibilitySize ? 214 : 184)
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(targetRank.map { "Cosign Credits progress to \($0.display_name)" } ?? "Cosign Credits rank progress")
        .accessibilityValue(progressValue)
        .accessibilityHint("Progress to the next configured rank. Rank details follow.")
        .accessibilityIdentifier("creator.rank-path.chart")
    }

    private var inkColor: Color { isDark ? CosignTheme.darkInk : CosignTheme.ink }

    private func point(at fraction: Double, center: CGPoint, radius: CGFloat) -> CGPoint {
        let angle = fraction * 2 * Double.pi + (3 * Double.pi / 4)
        return CGPoint(
            x: center.x + radius * CGFloat(cos(angle)),
            y: center.y + radius * CGFloat(sin(angle))
        )
    }
}
