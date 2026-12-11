import SwiftUI

enum CreatorProgressDisplay {
    static func acceptsRequest(
        requestGeneration: Int,
        currentGeneration: Int,
        requestOwnerID: UUID,
        currentOwnerID: UUID?,
        displayedOwnerID: UUID?
    ) -> Bool {
        requestGeneration == currentGeneration &&
            requestOwnerID == currentOwnerID &&
            requestOwnerID == displayedOwnerID
    }

    static func shouldShowInitialLoading(isLoading: Bool, hasLoadedValue: Bool) -> Bool {
        isLoading && !hasLoadedValue
    }

    static func shouldShowBlockingFailure(failed: Bool, hasLoadedValue: Bool) -> Bool {
        failed && !hasLoadedValue
    }

    static func canBeginTimeZoneSave(isSaving: Bool) -> Bool {
        !isSaving
    }

    static func streakCycleDay(for streakDays: Int) -> Int {
        guard streakDays > 0 else { return 0 }
        let remainder = streakDays % 7
        return remainder == 0 ? 7 : remainder
    }

    static func weeklyBonusSummary(streakDays: Int, creditsAwarded: Int) -> String {
        guard creditsAwarded > 0 else {
            return "Day \(streakCycleDay(for: streakDays)) of 7"
        }
        return "Bonus awarded · +\(creditsAwarded.formatted()) Credits"
    }

    static func weeklyBonusAccessibilitySummary(streakDays: Int, creditsAwarded: Int) -> String {
        let cycleDay = streakCycleDay(for: streakDays)
        guard creditsAwarded > 0 else {
            return "Weekly bonus. Day \(cycleDay) of 7."
        }
        return "Weekly bonus. Day \(cycleDay) of 7. Bonus awarded, \(creditsAwarded.formatted()) Credits."
    }

    static func weeklyActivitySummary(checkins: Int, longestStreakDays: Int) -> String {
        let noun = checkins == 1 ? "check-in" : "check-ins"
        return "\(checkins.formatted()) \(noun) this week · Longest: \(longestStreakDays.formatted()) days"
    }

    static func activityStatus(taskKey: String, completedCount: Int64, repeatable: Bool) -> String {
        let count = completedCount.formatted()
        switch taskKey {
        case "profile_publish":
            return completedCount > 0 ? "Published" : "Not published"
        case "campaign_application":
            if completedCount == 0 { return "No applications yet" }
            return "\(count) application\(completedCount == 1 ? "" : "s")"
        case "approved_deliverable":
            if completedCount == 0 { return "No approvals yet" }
            return "\(count) approval\(completedCount == 1 ? "" : "s")"
        default:
            if repeatable {
                return completedCount == 0 ? "No verified completions" : "\(count) verified completions"
            }
            return completedCount > 0 ? "Completed" : "Not completed"
        }
    }

    static func rewardLabel(taskKey: String, rewardCredits: Int, repeatable: Bool) -> String {
        guard rewardCredits > 0 else { return "No Credits reward" }
        guard repeatable else { return "+\(rewardCredits.formatted()) Credits once" }

        let unit: String
        switch taskKey {
        case "campaign_application":
            unit = "per application"
        case "approved_deliverable":
            unit = "per approved deliverable"
        default:
            unit = "per completion"
        }
        return "+\(rewardCredits.formatted()) Credits \(unit)"
    }
}

struct CreatorQuestListView: View {
    let appearance: CosignAppearance
    let onOpenProfile: (() -> Void)?
    let onOpenBoard: (() -> Void)?
    let onOpenDeals: (() -> Void)?
    let onOpenPerformance: (() -> Void)?

    init(
        appearance: CosignAppearance,
        onOpenProfile: (() -> Void)?,
        onOpenBoard: (() -> Void)?,
        onOpenDeals: (() -> Void)?,
        onOpenPerformance: (() -> Void)? = nil
    ) {
        self.appearance = appearance
        self.onOpenProfile = onOpenProfile
        self.onOpenBoard = onOpenBoard
        self.onOpenDeals = onOpenDeals
        self.onOpenPerformance = onOpenPerformance
    }

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.cosignWorkspaceHeaderIsPresented) private var workspaceHeaderIsPresented
    @State private var quests: [CreatorQuest] = []
    @State private var dailyQuests: DailyCreatorQuestSnapshot?
    @State private var dailyQuestsExpiredEnd: String?
    @State private var streak: CreatorLoginStreakSnapshot?
    @State private var hasLoadedQuests = false
    @State private var loadedOwnerID: UUID?
    @State private var selectedTimeZone: String?
    @State private var isLoadingQuests = true
    @State private var isLoadingStreak = true
    @State private var isSavingTimeZone = false
    @State private var questsUnavailable = false
    @State private var streakUnavailable = false
    @State private var timeZoneSaveNotice: String?
    @State private var showTimeZonePicker = false
    @State private var questsLoadGeneration = 0
    @State private var streakLoadGeneration = 0
    @State private var timeZoneSaveGeneration = 0

    private var dark: Bool { colorScheme == .dark }
    private var ink: Color { dark ? CosignTheme.darkInk : CosignTheme.ink }
    private var muted: Color { dark ? CosignTheme.darkMuted : CosignTheme.muted }
    private var surface: Color { dark ? CosignTheme.darkSurface : CosignTheme.surface }
    private var canvas: Color { dark ? CosignTheme.darkCanvas : CosignTheme.canvas }
    private var accent: Color { dark ? CosignTheme.darkAppearanceAccent : CosignTheme.appearanceAccent }

    var body: some View {
        ZStack {
            canvas.ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Button { dismiss() } label: {
                        Label(
                            dynamicTypeSize.isAccessibilitySize ? "Office" : "Back to Office",
                            systemImage: "chevron.left"
                        )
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
                    .buttonStyle(.plain)
                    .foregroundStyle(accent)
                    .accessibilityLabel("Back to Office")
                    .accessibilityHint("Returns to the Office screen.")

                    if !workspaceHeaderIsPresented {
                        CosignWorkspacePageHeading(title: "Progress", detail: nil, isDark: dark)
                    }

                    if CreatorProgressionService.allowsLoginCheckIn {
                        streakCard
                    }

                    VStack(alignment: .leading, spacing: 10) {
                        if let daily = dailyQuests {
                            VStack(alignment: .leading, spacing: 4) {
                                Text("Daily quests")
                                    .font(.title3.weight(.semibold))
                                    .tracking(-0.25)
                                    .foregroundStyle(ink)
                                    .accessibilityAddTraits(.isHeader)
                                Text("Resets daily in \(daily.time_zone). Only verified work counts.")
                                    .font(.caption)
                                    .foregroundStyle(muted)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        } else {
                            HStack(alignment: .firstTextBaseline) {
                                Text("Tasks & rewards")
                                    .font(.title3.weight(.semibold))
                                    .tracking(-0.25)
                                    .foregroundStyle(ink)
                                    .accessibilityAddTraits(.isHeader)
                                Spacer(minLength: 8)
                            }
                        }

                        if CreatorProgressDisplay.shouldShowInitialLoading(
                            isLoading: isLoadingQuests, hasLoadedValue: hasLoadedQuests
                        ) {
                            questLoadingCard
                        } else if CreatorProgressDisplay.shouldShowBlockingFailure(
                            failed: questsUnavailable, hasLoadedValue: hasLoadedQuests
                        ) {
                            questUnavailableCard
                        } else {
                            if questsUnavailable { questRefreshNotice }
                            if let daily = dailyQuests {
                                if dailyQuestsExpiredEnd == daily.ends_at {
                                    dailyRolloverCard
                                } else {
                                    dailyActivityList(daily)
                                }
                            } else {
                                if quests.isEmpty { emptyActivityCard }
                                else { activityList }
                            }
                        }
                    }
                }
                .frame(maxWidth: CosignTheme.workspaceContentMaxWidth, alignment: .leading)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, CosignTheme.mobileContentInset)
                .padding(.top, 20)
                .padding(.bottom, 34)
            }
            .scrollIndicators(.hidden)
            .refreshable { await refresh() }
        }
        .background(alignment: .topTrailing) {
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
        .preferredColorScheme(colorScheme(for: appearance))
        .sheet(isPresented: $showTimeZonePicker) {
            CreatorTimeZonePickerView(
                selectedIdentifier: selectedTimeZone ?? streak?.time_zone ?? TimeZone.current.identifier
            ) { identifier in
                Task { await saveTimeZone(identifier) }
            }
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
        }
        .toolbar(.hidden, for: .navigationBar)
        .navigationBarBackButtonHidden(true)
        .task { await refresh() }
        .task { await watchAuthChanges() }
        .task(id: dailyQuests?.ends_at) { await watchDailyRollover() }
        .onChange(of: scenePhase) { _, newPhase in
            guard newPhase == .active else { return }
            Task { await handleForegroundReturn() }
        }
    }

    @MainActor private func refresh() async {
        async let quests: Void = loadQuests()
        async let streak: Void = loadStreak()
        _ = await (quests, streak)
    }

    private var streakCard: some View {
        VStack(alignment: .leading, spacing: 13) {
            if CreatorProgressDisplay.shouldShowInitialLoading(
                isLoading: isLoadingStreak, hasLoadedValue: streak != nil
            ) {
                HStack(spacing: 11) {
                    ProgressView().tint(accent).accessibilityHidden(true)
                    Text("Loading streak…")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(muted)
                    Spacer(minLength: 0)
                }
                .frame(minHeight: 54)
                .accessibilityElement(children: .combine)
                .accessibilityLabel("Loading daily streak")
                .accessibilityAddTraits(.updatesFrequently)
                .accessibilityIdentifier("creator.progress.streak.loading")
            } else if let streak {
                streakSummary(streak)

                Rectangle()
                    .fill(dark ? CosignTheme.darkSoftBorder : CosignTheme.softBorder)
                    .frame(height: 1)
                    .accessibilityHidden(true)

                Group {
                    if dynamicTypeSize.isAccessibilitySize {
                        VStack(alignment: .leading, spacing: 5) {
                            Text("Weekly bonus")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(muted)
                            Text(streakCycleDescription(streak))
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(accent)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    } else {
                        HStack(alignment: .center, spacing: 10) {
                            VStack(alignment: .leading, spacing: 4) {
                                Text("Weekly bonus")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(muted)
                                if streak.weekly_bonus_credits_awarded > 0 {
                                    Text("+\(streak.weekly_bonus_credits_awarded.formatted()) Credits awarded")
                                        .font(.subheadline.weight(.semibold).monospacedDigit())
                                        .foregroundStyle(ink)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            }
                            Spacer(minLength: 4)
                        CreatorStreakCycleDial(
                            progress: streakCycleDay(streak),
                            accent: accent,
                            muted: muted,
                            isDark: dark
                        )
                        }
                    }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(CreatorProgressDisplay.weeklyBonusAccessibilitySummary(
                    streakDays: streak.streak_days,
                    creditsAwarded: streak.weekly_bonus_credits_awarded
                ))

                Text(CreatorProgressDisplay.weeklyActivitySummary(
                    checkins: streak.checkins_this_week,
                    longestStreakDays: streak.longest_streak_days
                ))
                    .font(.caption)
                    .foregroundStyle(muted)
                    .fixedSize(horizontal: false, vertical: true)

                Button {
                    showTimeZonePicker = true
                } label: {
                    HStack(alignment: .center, spacing: 10) {
                        VStack(alignment: .leading, spacing: dynamicTypeSize.isAccessibilitySize ? 4 : 0) {
                            Label("Daily Credits time zone", systemImage: "globe")
                                .font(dynamicTypeSize.isAccessibilitySize
                                      ? .subheadline.weight(.medium) : .caption.weight(.medium))
                                .foregroundStyle(muted)
                            if dynamicTypeSize.isAccessibilitySize {
                                Text(selectedTimeZone ?? streak.time_zone)
                                    .font(.subheadline.weight(.semibold).monospaced())
                                    .foregroundStyle(accent)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        Spacer(minLength: 6)
                        if isSavingTimeZone {
                            ProgressView().tint(accent)
                                .accessibilityLabel("Saving time zone")
                        } else {
                            if !dynamicTypeSize.isAccessibilitySize {
                                Text(selectedTimeZone ?? streak.time_zone)
                                    .font(.caption.weight(.semibold).monospaced())
                                    .foregroundStyle(accent)
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.75)
                            }
                            Image(systemName: "chevron.right")
                                .font(.system(size: 10, weight: .bold))
                                .foregroundStyle(muted)
                                .accessibilityHidden(true)
                        }
                    }
                    .frame(minHeight: dynamicTypeSize.isAccessibilitySize ? 56 : 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(isSavingTimeZone)
                .accessibilityHint("Choose the saved IANA time zone used for daily check-ins and Credits")
                if let timeZoneSaveNotice {
                    Text(timeZoneSaveNotice)
                        .font(.caption)
                        .foregroundStyle(dark ? CosignTheme.darkErrorInk : CosignTheme.errorInk)
                        .accessibilityAddTraits(.updatesFrequently)
                        .accessibilityIdentifier("creator.progress.time-zone-error")
                }
                if streakUnavailable {
                    staleStreakNotice
                }
            } else if streakUnavailable {
                Group {
                    if dynamicTypeSize.isAccessibilitySize {
                        VStack(alignment: .leading, spacing: 8) {
                            streakLoadErrorTitle
                            streakRetryButton
                        }
                    } else {
                        HStack(alignment: .center, spacing: 12) {
                            streakLoadErrorTitle
                            Spacer(minLength: 8)
                            streakRetryButton
                        }
                    }
                }
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("creator.progress.streak.error")
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(glassCard(cornerRadius: CosignTheme.featuredRadius))
        .accessibilityElement(children: .contain)
    }

    private var streakLoadErrorTitle: some View {
        Text("Streak couldn’t load")
            .font(.headline.weight(.semibold))
            .foregroundStyle(ink)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var streakRetryButton: some View {
        Button {
            Task { await loadStreak() }
        } label: {
            Label("Try again", systemImage: "arrow.clockwise")
                .font(.subheadline.weight(.semibold))
                .frame(minHeight: 44)
        }
        .buttonStyle(.plain)
        .foregroundStyle(accent)
        .accessibilityHint("Checks your saved daily streak and Credits again")
        .accessibilityIdentifier("creator.progress.streak.retry")
    }

    private var activityList: some View {
        VStack(spacing: 0) {
            ForEach(quests) { quest in
                activityRow(quest)
                if quest.id != quests.last?.id {
                    Rectangle()
                        .fill(dark ? CosignTheme.darkSoftBorder : CosignTheme.softBorder)
                        .frame(height: 1)
                        .padding(.horizontal, 16)
                        .accessibilityHidden(true)
                }
            }
        }
        .background(glassCard(cornerRadius: CosignTheme.featuredRadius))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Creator tasks, status, and Credits")
    }

    private func activityRow(_ quest: CreatorQuest) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top, spacing: 10) {
                    activityTitle(quest)
                    Spacer(minLength: 0)
                    activityStatus(quest)
                        .fixedSize(horizontal: true, vertical: false)
                }

                VStack(alignment: .leading, spacing: 7) {
                    activityTitle(quest)
                    activityStatus(quest)
                }
            }

            activityActions(for: quest)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
    }

    private func activityTitle(_ quest: CreatorQuest) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(quest.title)
                .font(.headline.weight(.semibold))
                .foregroundStyle(ink)
                .fixedSize(horizontal: false, vertical: true)
            Text(quest.description)
                .font(.subheadline)
                .foregroundStyle(muted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
        .accessibilityIdentifier("creator.progress.quest.\(quest.task_key)")
    }

    private func activityStatus(_ quest: CreatorQuest) -> some View {
        let status = activityStatusLabel(for: quest)
        let hasVerifiedActivity = quest.completed_count > 0
        let isComplete = hasVerifiedActivity && !quest.repeatable
        let statusColor = isComplete
            ? (dark ? CosignTheme.darkSuccessInk : CosignTheme.successInk)
            : (hasVerifiedActivity ? ink : muted)
        let statusSymbol = isComplete ? "checkmark.circle.fill" : (hasVerifiedActivity ? "checkmark" : "circle")
        return HStack(alignment: .center, spacing: 5) {
            Image(systemName: statusSymbol)
                .font(.system(size: 11, weight: .semibold))
                .accessibilityHidden(true)
            Text(status)
                .font(.caption.weight(.semibold).monospacedDigit())
                .fixedSize(horizontal: false, vertical: true)
        }
        .foregroundStyle(statusColor)
        .multilineTextAlignment(dynamicTypeSize.isAccessibilitySize ? .leading : .trailing)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Task status: \(status)")
        .accessibilityIdentifier("creator.progress.quest.\(quest.task_key).status")
    }

    private func activityStatusLabel(for quest: CreatorQuest) -> String {
        CreatorProgressDisplay.activityStatus(
            taskKey: quest.task_key,
            completedCount: quest.completed_count,
            repeatable: quest.repeatable
        )
    }

    @ViewBuilder
    private func streakSummary(_ streak: CreatorLoginStreakSnapshot) -> some View {
        if dynamicTypeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 11) {
                HStack(alignment: .center, spacing: 12) {
                    streakNumber(streak)
                    streakDescription
                    Spacer(minLength: 0)
                }
                HStack {
                    Text("Awarded today")
                        .font(.subheadline)
                        .foregroundStyle(muted)
                    Spacer(minLength: 8)
                    creditsTodayValue(streak)
                }
            }
        } else {
            HStack(alignment: .center, spacing: 12) {
                streakNumber(streak)
                streakDescription
                Spacer(minLength: 4)
                VStack(alignment: .trailing, spacing: 3) {
                    creditsTodayValue(streak)
                    Text("Awarded today")
                        .font(.subheadline)
                        .foregroundStyle(muted)
                        .fixedSize()
                }
            }
        }
    }

    private func streakNumber(_ streak: CreatorLoginStreakSnapshot) -> some View {
        Text(streak.streak_days.formatted())
            .font(.system(.largeTitle, design: .rounded, weight: .bold).monospacedDigit())
            .foregroundStyle(accent)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .frame(minWidth: 58, alignment: .leading)
            .accessibilityLabel("\(streak.streak_days.formatted()) day login streak")
    }

    private var streakDescription: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Day streak")
                .font(.headline.weight(.semibold))
                .foregroundStyle(ink)
            Text("Checked in today")
                .font(.subheadline)
                .foregroundStyle(muted)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func streakCycleDay(_ streak: CreatorLoginStreakSnapshot) -> Int {
        CreatorProgressDisplay.streakCycleDay(for: streak.streak_days)
    }

    private func streakCycleDescription(_ streak: CreatorLoginStreakSnapshot) -> String {
        CreatorProgressDisplay.weeklyBonusSummary(
            streakDays: streak.streak_days,
            creditsAwarded: streak.weekly_bonus_credits_awarded
        )
    }

    private func creditsTodayValue(_ streak: CreatorLoginStreakSnapshot) -> some View {
        Text(streak.creditsAwardedToday > 0
             ? "+\(streak.creditsAwardedToday.formatted())"
             : "0")
            .font(.headline.weight(.bold).monospacedDigit())
            .foregroundStyle(streak.creditsAwardedToday > 0 ? accent : muted)
            .accessibilityLabel(streak.creditsAwardedToday > 0
                                ? "\(streak.creditsAwardedToday.formatted()) Credits awarded today"
                                : "0 Credits awarded today")
    }

    @ViewBuilder
    private func activityActions(for quest: CreatorQuest) -> some View {
        let nextStep = nextStep(for: quest)
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 4) {
                    currentAward(for: quest)
                    if let nextStep {
                        actionButton(nextStep)
                    }
                }
            } else if let nextStep {
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .center, spacing: 8) {
                        currentAward(for: quest)
                            .fixedSize(horizontal: true, vertical: false)
                        Spacer(minLength: 0)
                        actionButton(nextStep)
                    }
                    .fixedSize(horizontal: true, vertical: false)
                    VStack(alignment: .leading, spacing: 0) {
                        currentAward(for: quest)
                        actionButton(nextStep)
                    }
                }
            } else {
                currentAward(for: quest)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func actionButton(_ nextStep: (title: String, action: () -> Void)) -> some View {
        Button {
            nextStep.action()
        } label: {
            HStack(spacing: 5) {
                Text(nextStep.title)
                Image(systemName: "arrow.up.right")
                    .font(.caption.weight(.semibold))
                    .accessibilityHidden(true)
            }
            .font(.subheadline.weight(.semibold))
            .padding(.horizontal, 10)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(accent)
        .accessibilityHint("Closes Progress and opens this Creator area")
    }

    private func currentAward(for quest: CreatorQuest) -> some View {
        let rewardLabel = CreatorProgressDisplay.rewardLabel(
            taskKey: quest.task_key,
            rewardCredits: quest.reward_credits,
            repeatable: quest.repeatable
        )

        let hasReward = quest.reward_credits > 0
        return HStack(alignment: .center, spacing: 5) {
            if hasReward {
                Image(systemName: "sparkle")
                    .font(.system(size: 10, weight: .semibold))
                    .accessibilityHidden(true)
            }
            Text(rewardLabel)
                .font(.caption.weight(.semibold).monospacedDigit())
                .fixedSize(horizontal: false, vertical: true)
        }
        .foregroundStyle(hasReward ? accent : muted)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(rewardLabel)
    }

    private var questLoadingCard: some View {
        HStack(spacing: 11) {
            ProgressView().tint(accent).accessibilityHidden(true)
            Text("Loading tasks…")
                .font(.subheadline.weight(.medium))
                .foregroundStyle(muted)
            Spacer(minLength: 0)
        }
        .padding(17)
        .frame(minHeight: 72)
        .background(glassCard(cornerRadius: CosignTheme.cardRadius))
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Loading Creator tasks")
        .accessibilityAddTraits(.updatesFrequently)
        .accessibilityIdentifier("creator.progress.tasks.loading")
    }

    private var questUnavailableCard: some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 8) {
                    questUnavailableCopy
                    questRetryButton
                }
            } else {
                HStack(alignment: .center, spacing: 12) {
                    questUnavailableCopy
                    Spacer(minLength: 8)
                    questRetryButton
                }
            }
        }
        .padding(16)
        .background(glassCard(cornerRadius: CosignTheme.cardRadius))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("creator.progress.tasks.error")
    }

    private var questUnavailableCopy: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Tasks couldn’t load")
                .font(.headline.weight(.semibold))
                .foregroundStyle(ink)
            Text("Check your connection.")
                .font(.subheadline)
                .foregroundStyle(muted)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var questRetryButton: some View {
        Button {
            Task { await loadQuests() }
        } label: {
            Label("Try again", systemImage: "arrow.clockwise")
                .font(.subheadline.weight(.semibold))
                .frame(minHeight: 44)
        }
        .buttonStyle(.plain)
        .foregroundStyle(accent)
        .accessibilityHint("Loads server-verified Creator tasks again")
        .accessibilityIdentifier("creator.progress.tasks.retry")
    }

    private var questRefreshNotice: some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 8) {
                    questRefreshMessage
                    questRefreshRetryButton
                }
            } else {
                HStack(alignment: .center, spacing: 10) {
                    questRefreshMessage
                    Spacer(minLength: 0)
                    questRefreshRetryButton
                }
            }
        }
        .padding(.horizontal, 12)
        .background(glassCard(cornerRadius: CosignTheme.cardRadius))
        .accessibilityElement(children: .contain)
    }

    private var questRefreshMessage: some View {
        Label("Couldn’t refresh tasks. Showing saved results.", systemImage: "arrow.clockwise.circle")
            .font(.caption.weight(.medium))
            .foregroundStyle(muted)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var questRefreshRetryButton: some View {
        Button("Retry") { Task { await loadQuests() } }
            .font(.caption.weight(.semibold))
            .foregroundStyle(accent)
            .frame(minHeight: 44)
            .disabled(isLoadingQuests)
            .accessibilityHint("Refreshes server-verified Creator tasks")
    }

    private var staleStreakNotice: some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 8) {
                    staleStreakMessage
                    staleStreakRetryButton
                }
            } else {
                HStack(alignment: .center, spacing: 10) {
                    staleStreakMessage
                    Spacer(minLength: 4)
                    staleStreakRetryButton
                }
            }
        }
        .accessibilityElement(children: .contain)
    }

    private var staleStreakMessage: some View {
        Text("Couldn’t refresh your streak. Showing the last saved status.")
            .font(.caption)
            .foregroundStyle(muted)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var staleStreakRetryButton: some View {
        Button("Retry") { Task { await loadStreak() } }
            .font(.caption.weight(.semibold))
            .foregroundStyle(accent)
            .frame(minHeight: 44)
            .disabled(isLoadingStreak || isSavingTimeZone)
            .accessibilityHint("Checks your saved streak and Credits again")
    }

    private var emptyActivityCard: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("No tasks available")
                .font(.headline.weight(.semibold))
                .foregroundStyle(ink)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(17)
        .background(glassCard(cornerRadius: CosignTheme.cardRadius))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("creator.progress.tasks.empty")
    }

    private func glassCard(cornerRadius: CGFloat) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        return Group {
            if dark {
                // Content plates stay visibly violet in every OS version.
                // System materials can add a gray cast behind progress copy.
                shape.fill(CosignTheme.darkSurface)
                    .overlay { shape.fill(accent.opacity(0.08)) }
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
        .shadow(color: CosignTheme.purple.opacity(dark ? 0.08 : 0.045), radius: 17, x: 0, y: 7)
    }

    private var dailyRolloverCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Today’s quests are refreshing")
                .font(.headline.weight(.semibold))
                .foregroundStyle(ink)
            Text("It’s a new day. Refresh to see your current tasks.")
                .font(.subheadline)
                .foregroundStyle(muted)
                .fixedSize(horizontal: false, vertical: true)
            Button {
                Task { await loadQuests() }
            } label: {
                Label("Refresh quests", systemImage: "arrow.clockwise")
                    .font(.subheadline.weight(.semibold))
                    .frame(minHeight: 44)
            }
            .buttonStyle(.plain)
            .foregroundStyle(accent)
            .accessibilityIdentifier("creator.progress.daily.refresh")
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(glassCard(cornerRadius: CosignTheme.cardRadius))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("creator.progress.daily.rollover")
    }

    private func dailyActivityList(_ snapshot: DailyCreatorQuestSnapshot) -> some View {
        VStack(spacing: 0) {
            ForEach(snapshot.quests) { quest in
                dailyActivityRow(quest)
                if quest.id != snapshot.quests.last?.id {
                    Rectangle()
                        .fill(dark ? CosignTheme.darkSoftBorder : CosignTheme.softBorder)
                        .frame(height: 1)
                        .padding(.horizontal, 16)
                        .accessibilityHidden(true)
                }
            }
        }
        .background(glassCard(cornerRadius: CosignTheme.featuredRadius))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Today’s daily quests and Credits")
        .accessibilityIdentifier("creator.progress.daily.list")
    }

    private func dailyActivityRow(_ quest: DailyCreatorQuest) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top, spacing: 10) {
                    dailyActivityTitle(quest)
                    Spacer(minLength: 0)
                    dailyActivityStatus(quest)
                        .fixedSize(horizontal: true, vertical: false)
                }

                VStack(alignment: .leading, spacing: 7) {
                    dailyActivityTitle(quest)
                    dailyActivityStatus(quest)
                }
            }

            dailyActivityActions(for: quest)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
    }

    private func dailyActivityTitle(_ quest: DailyCreatorQuest) -> some View {
        let badge = quest.category == .side ? "Today’s side quest" : "Daily quest"
        return VStack(alignment: .leading, spacing: 4) {
            Text(quest.title)
                .font(.headline.weight(.semibold))
                .foregroundStyle(ink)
                .fixedSize(horizontal: false, vertical: true)
            Text(badge)
                .font(.caption.weight(.semibold))
                .foregroundStyle(quest.category == .side ? accent : muted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
        .accessibilityIdentifier("creator.progress.daily.\(quest.task_key)")
    }

    private func dailyActivityStatus(_ quest: DailyCreatorQuest) -> some View {
        let statusLabel = quest.completed ? "Complete" : "In progress"
        let progressText = "\(quest.progress.formatted()) / \(quest.target.formatted())"
        let statusColor = quest.completed
            ? (dark ? CosignTheme.darkSuccessInk : CosignTheme.successInk)
            : (quest.progress > 0 ? ink : muted)
        let statusSymbol = quest.completed ? "checkmark.circle.fill" : (quest.progress > 0 ? "circle.inset.filled" : "circle")
        return VStack(alignment: dynamicTypeSize.isAccessibilitySize ? .leading : .trailing, spacing: 2) {
            HStack(alignment: .center, spacing: 5) {
                Image(systemName: statusSymbol)
                    .font(.system(size: 11, weight: .semibold))
                    .accessibilityHidden(true)
                Text(statusLabel)
                    .font(.caption.weight(.semibold))
                    .fixedSize(horizontal: false, vertical: true)
            }
            .foregroundStyle(statusColor)
            Text(progressText)
                .font(.caption.weight(.semibold).monospacedDigit())
                .foregroundStyle(muted)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(statusLabel), \(quest.progress) of \(quest.target)")
        .accessibilityIdentifier("creator.progress.daily.\(quest.task_key).status")
    }

    @ViewBuilder
    private func dailyActivityActions(for quest: DailyCreatorQuest) -> some View {
        let nextStep = dailyNextStep(for: quest)
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 4) {
                    dailyRewardView(for: quest)
                    if let nextStep {
                        actionButton(nextStep)
                    }
                }
            } else if let nextStep {
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .center, spacing: 8) {
                        dailyRewardView(for: quest)
                            .fixedSize(horizontal: true, vertical: false)
                        Spacer(minLength: 0)
                        actionButton(nextStep)
                    }
                    .fixedSize(horizontal: true, vertical: false)
                    VStack(alignment: .leading, spacing: 0) {
                        dailyRewardView(for: quest)
                        actionButton(nextStep)
                    }
                }
            } else {
                dailyRewardView(for: quest)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func dailyRewardView(for quest: DailyCreatorQuest) -> some View {
        let label = "+\(quest.reward_credits.formatted()) Credits"
        return HStack(alignment: .center, spacing: 5) {
            Image(systemName: "sparkle")
                .font(.system(size: 10, weight: .semibold))
                .accessibilityHidden(true)
            Text(label)
                .font(.caption.weight(.semibold).monospacedDigit())
                .fixedSize(horizontal: false, vertical: true)
        }
        .foregroundStyle(accent)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
    }

    private func dailyNextStep(for quest: DailyCreatorQuest) -> (title: String, action: () -> Void)? {
        switch quest.task_key {
        case "campaign_applications":
            guard let onOpenBoard else { return nil }
            return ("Browse campaigns", onOpenBoard)
        case "approved_deliverables", "distinct_brand_replies":
            guard let onOpenDeals else { return nil }
            return ("Open deals", onOpenDeals)
        case "public_posts", "public_youtube_posts":
            guard let onOpenPerformance else { return nil }
            return ("Refresh post data", onOpenPerformance)
        case "metric_refresh":
            guard let onOpenPerformance else { return nil }
            return ("Refresh metrics", onOpenPerformance)
        default:
            return nil
        }
    }

    private func nextStep(for quest: CreatorQuest) -> (title: String, action: () -> Void)? {
        switch quest.task_key {
        case "profile_publish":
            guard quest.completed_count == 0, let onOpenProfile else { return nil }
            return ("Open profile", onOpenProfile)
        case "campaign_application":
            guard let onOpenBoard else { return nil }
            return ("Browse campaigns", onOpenBoard)
        case "approved_deliverable":
            guard let onOpenDeals else { return nil }
            return ("Open deals", onOpenDeals)
        default:
            return nil
        }
    }

    private func fetchDailyQuests(expectedOwnerID: UUID) async -> Result<DailyCreatorQuestLoadResult, Error> {
        do {
            let result = try await DailyCreatorQuestService.load(expectedOwnerID: expectedOwnerID)
            return .success(result)
        } catch {
            return .failure(error)
        }
    }

    @MainActor
    private func loadQuests() async {
        guard let ownerID = prepareOwnerForRequest() else {
            questsLoadGeneration += 1
            questsUnavailable = true
            isLoadingQuests = false
            return
        }
        questsLoadGeneration += 1
        let request = questsLoadGeneration
        isLoadingQuests = true
        questsUnavailable = false

        async let dailyOutcome = fetchDailyQuests(expectedOwnerID: ownerID)
        var lifetimeResult: [CreatorQuest]?
        do {
            let result = try await CreatorQuestService.load(expectedOwnerID: ownerID)
            lifetimeResult = result
        } catch {
            lifetimeResult = nil
        }
        let daily = await dailyOutcome

        let currentOwnerID = try? CreatorProgressionService.currentOwnerID()
        guard !Task.isCancelled, request == questsLoadGeneration else { return }
        guard confirmLoadedOwner(
            expectedOwnerID: ownerID,
            authenticatedOwnerID: currentOwnerID,
            requestGeneration: request,
            currentGeneration: questsLoadGeneration
        ) else { return }

        if let lifetimeResult {
            quests = lifetimeResult
        }

        switch daily {
        case .success(.ready(let snapshot)):
            dailyQuests = DailyCreatorQuestSnapshot.reconcile(
                previous: dailyQuests, incoming: snapshot, failed: false, sameOwner: true
            )
            if dailyQuests?.ends_at != dailyQuestsExpiredEnd {
                dailyQuestsExpiredEnd = nil
            }
            hasLoadedQuests = true
        case .success(.unavailable):
            dailyQuests = DailyCreatorQuestSnapshot.reconcile(
                previous: dailyQuests, incoming: nil, failed: false, sameOwner: true
            )
            dailyQuestsExpiredEnd = nil
            if lifetimeResult != nil {
                hasLoadedQuests = true
            } else {
                questsUnavailable = true
            }
        case .failure:
            dailyQuests = DailyCreatorQuestSnapshot.reconcile(
                previous: dailyQuests, incoming: nil, failed: true, sameOwner: true
            )
            if dailyQuests != nil {
                questsUnavailable = true
            } else if lifetimeResult != nil {
                hasLoadedQuests = true
            } else {
                questsUnavailable = true
            }
        }

        if request == questsLoadGeneration { isLoadingQuests = false }
    }

    @MainActor
    private func watchDailyRollover() async {
        guard let snapshot = dailyQuests else { return }
        let remaining = snapshot.endsAtDate.timeIntervalSinceNow
        if remaining > 0 {
            let nanoseconds = UInt64(min(remaining, 86_400) * 1_000_000_000)
            try? await Task.sleep(nanoseconds: nanoseconds)
        }
        guard !Task.isCancelled, dailyQuests?.ends_at == snapshot.ends_at else { return }
        if snapshot.isExpired(at: Date()) {
            dailyQuestsExpiredEnd = snapshot.ends_at
            await loadQuests()
        }
    }

    @MainActor
    private func handleForegroundReturn() async {
        if let snapshot = dailyQuests, snapshot.isExpired(at: Date()) {
            dailyQuestsExpiredEnd = snapshot.ends_at
        }
        await loadQuests()
    }

    @MainActor
    private func loadStreak() async {
        guard CreatorProgressionService.allowsLoginCheckIn else { return }
        guard let ownerID = prepareOwnerForRequest() else {
            streakLoadGeneration += 1
            streakUnavailable = true
            isLoadingStreak = false
            return
        }
        streakLoadGeneration += 1
        let request = streakLoadGeneration
        isLoadingStreak = true
        streakUnavailable = false
        do {
            let result = try await CreatorProgressionService.checkIn(
                timeZoneIdentifier: TimeZone.autoupdatingCurrent.identifier,
                expectedOwnerID: ownerID
            )
            let currentOwnerID = try? CreatorProgressionService.currentOwnerID()
            guard !Task.isCancelled, request == streakLoadGeneration else { return }
            guard confirmLoadedOwner(
                expectedOwnerID: ownerID,
                authenticatedOwnerID: currentOwnerID,
                requestGeneration: request,
                currentGeneration: streakLoadGeneration
            ) else { return }
            streak = result
            if let result {
                selectedTimeZone = result.time_zone
            }
        } catch {
            let currentOwnerID = try? CreatorProgressionService.currentOwnerID()
            guard !Task.isCancelled, request == streakLoadGeneration else { return }
            guard confirmLoadedOwner(
                expectedOwnerID: ownerID,
                authenticatedOwnerID: currentOwnerID,
                requestGeneration: request,
                currentGeneration: streakLoadGeneration
            ) else { return }
            streakUnavailable = true
        }
        if request == streakLoadGeneration { isLoadingStreak = false }
    }

    @MainActor
    private func saveTimeZone(_ identifier: String) async {
        guard CreatorProgressDisplay.canBeginTimeZoneSave(isSaving: isSavingTimeZone) else { return }
        timeZoneSaveGeneration += 1
        let request = timeZoneSaveGeneration
        isSavingTimeZone = true
        defer {
            if request == timeZoneSaveGeneration { isSavingTimeZone = false }
        }
        timeZoneSaveNotice = nil

        guard let ownerID = prepareOwnerForRequest() else {
            if request == timeZoneSaveGeneration {
                timeZoneSaveNotice = "Sign in again to save your time zone."
            }
            return
        }

        // Recheck the current owner immediately before the write. The service
        // then refreshes and pins the request session before sending the RPC.
        let currentOwnerID = try? CreatorProgressionService.currentOwnerID()
        guard request == timeZoneSaveGeneration else { return }
        guard confirmLoadedOwner(
            expectedOwnerID: ownerID,
            authenticatedOwnerID: currentOwnerID,
            requestGeneration: request,
            currentGeneration: timeZoneSaveGeneration
        ) else { return }

        do {
            let preference = try await CreatorProgressionService.saveTimeZone(
                identifier, expectedOwnerID: ownerID
            )
            let currentOwnerID = try? CreatorProgressionService.currentOwnerID()
            guard request == timeZoneSaveGeneration else { return }
            guard confirmLoadedOwner(
                expectedOwnerID: ownerID,
                authenticatedOwnerID: currentOwnerID,
                requestGeneration: request,
                currentGeneration: timeZoneSaveGeneration
            ) else { return }
            selectedTimeZone = preference.time_zone
            await loadStreak()
            await loadQuests()
        } catch {
            let currentOwnerID = try? CreatorProgressionService.currentOwnerID()
            guard request == timeZoneSaveGeneration else { return }
            guard confirmLoadedOwner(
                expectedOwnerID: ownerID,
                authenticatedOwnerID: currentOwnerID,
                requestGeneration: request,
                currentGeneration: timeZoneSaveGeneration
            ) else { return }
            timeZoneSaveNotice = CreatorProgressionService.timeZoneSaveFailureMessage(for: error)
        }
    }

    @MainActor
    private func confirmLoadedOwner(
        expectedOwnerID: UUID,
        authenticatedOwnerID: UUID?,
        requestGeneration: Int,
        currentGeneration: Int
    ) -> Bool {
        guard CreatorProgressDisplay.acceptsRequest(
            requestGeneration: requestGeneration,
            currentGeneration: currentGeneration,
            requestOwnerID: expectedOwnerID,
            currentOwnerID: authenticatedOwnerID,
            displayedOwnerID: loadedOwnerID
        ) else {
            if requestGeneration == currentGeneration {
                clearAccountScopedState(ownerID: nil)
            }
            return false
        }
        return true
    }

    @MainActor
    private func prepareOwnerForRequest() -> UUID? {
        guard let ownerID = try? CreatorProgressionService.currentOwnerID() else {
            if loadedOwnerID != nil {
                clearAccountScopedState(ownerID: nil)
            }
            return nil
        }
        if loadedOwnerID != ownerID {
            clearAccountScopedState(ownerID: ownerID)
        }
        return ownerID
    }

    @MainActor
    private func watchAuthChanges() async {
        guard let client = try? CosignBackend.client else { return }
        for await (_, session) in client.auth.authStateChanges {
            guard !Task.isCancelled else { return }
            let ownerID = session?.user.id
            guard ownerID != loadedOwnerID else { continue }
            clearAccountScopedState(ownerID: ownerID)
            guard ownerID != nil else { continue }
            await refresh()
        }
    }

    @MainActor
    private func clearAccountScopedState(ownerID: UUID?) {
        questsLoadGeneration += 1
        streakLoadGeneration += 1
        timeZoneSaveGeneration += 1
        loadedOwnerID = ownerID
        quests = []
        dailyQuests = nil
        dailyQuestsExpiredEnd = nil
        hasLoadedQuests = false
        streak = nil
        selectedTimeZone = nil
        questsUnavailable = ownerID == nil
        streakUnavailable = ownerID == nil
        timeZoneSaveNotice = nil
        isSavingTimeZone = false
        isLoadingQuests = ownerID != nil
        isLoadingStreak = ownerID != nil
    }

    private func colorScheme(for value: CosignAppearance) -> ColorScheme? {
        switch value {
        case .light: .light
        case .dark: .dark
        case .system: nil
        }
    }
}

private struct CreatorStreakCycleDial: View {
    let progress: Int
    let accent: Color
    let muted: Color
    let isDark: Bool

    var body: some View {
        ZStack {
            Canvas { context, size in
                let center = CGPoint(x: size.width / 2, y: size.height / 2)
                let radius = min(size.width, size.height) / 2 - 3.5
                let segmentSweep = 360.0 / 7.0 - 8.0

                for index in 0..<7 {
                    let start = -90.0 + Double(index) * (360.0 / 7.0) + 4.0
                    var segment = Path()
                    segment.addArc(
                        center: center,
                        radius: radius,
                        startAngle: .degrees(start),
                        endAngle: .degrees(start + segmentSweep),
                        clockwise: false
                    )
                    context.stroke(
                        segment,
                        with: .color(index < progress
                                     ? accent
                                     : (isDark ? CosignTheme.darkSoftBorder.opacity(0.55) : CosignTheme.softBorder)),
                        style: StrokeStyle(lineWidth: 4.5, lineCap: .round)
                    )
                }
            }
            VStack(spacing: -1) {
                Text("\(progress)/7")
                    .font(.system(size: 13, weight: .bold, design: .rounded).monospacedDigit())
                    .minimumScaleFactor(0.85)
                Text("DAYS")
                    .font(.system(size: 7, weight: .bold, design: .rounded))
                    .tracking(0.45)
            }
            .foregroundStyle(accent)
        }
        .frame(width: 62, height: 62)
        .accessibilityHidden(true)
    }
}

private struct CreatorTimeZonePickerView: View {
    let selectedIdentifier: String
    let onSelect: (String) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var searchText = ""

    private var identifiers: [String] {
        TimeZone.knownTimeZoneIdentifiers
            .filter { !$0.hasPrefix("SystemV/") }
            .filter { searchText.isEmpty || $0.localizedStandardContains(searchText) }
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    var body: some View {
        NavigationStack {
            List(identifiers, id: \.self) { identifier in
                Button {
                    onSelect(identifier)
                    dismiss()
                } label: {
                    HStack(spacing: 12) {
                        Text(identifier)
                            .foregroundStyle(.primary)
                        Spacer(minLength: 8)
                        if identifier == selectedIdentifier {
                            Image(systemName: "checkmark")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(CosignTheme.appearanceAccent)
                                .accessibilityHidden(true)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(identifier == selectedIdentifier ? .isSelected : [])
            }
            .listStyle(.plain)
            .navigationTitle("Time zone")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $searchText, prompt: "Search IANA time zones")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}
