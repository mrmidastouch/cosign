import Foundation

@main
enum CreatorProgressDisplayTests {
    static func main() {
        precondition(CreatorProgressDisplay.streakCycleDay(for: 0) == 0)
        precondition(CreatorProgressDisplay.streakCycleDay(for: 1) == 1)
        precondition(CreatorProgressDisplay.streakCycleDay(for: 7) == 7)
        precondition(CreatorProgressDisplay.streakCycleDay(for: 8) == 1)
        precondition(CreatorProgressDisplay.streakCycleDay(for: 14) == 7)

        precondition(CreatorProgressDisplay.weeklyBonusSummary(
            streakDays: 6, creditsAwarded: 0
        ) == "Day 6 of 7")
        precondition(CreatorProgressDisplay.weeklyBonusSummary(
            streakDays: 8, creditsAwarded: 12
        ) == "Bonus awarded · +12 Credits")
        precondition(CreatorProgressDisplay.weeklyActivitySummary(
            checkins: 1, longestStreakDays: 4
        ) == "1 check-in this week · Longest: 4 days")
        precondition(CreatorProgressDisplay.weeklyActivitySummary(
            checkins: 3, longestStreakDays: 7
        ) == "3 check-ins this week · Longest: 7 days")

        precondition(CreatorProgressDisplay.activityStatus(
            taskKey: "profile_publish", completedCount: 1, repeatable: false
        ) == "Published")
        precondition(CreatorProgressDisplay.activityStatus(
            taskKey: "campaign_application", completedCount: 0, repeatable: true
        ) == "No applications yet")
        precondition(CreatorProgressDisplay.activityStatus(
            taskKey: "campaign_application", completedCount: 2, repeatable: true
        ) == "2 applications")
        precondition(CreatorProgressDisplay.activityStatus(
            taskKey: "approved_deliverable", completedCount: 1, repeatable: true
        ) == "1 approval")
        precondition(CreatorProgressDisplay.activityStatus(
            taskKey: "other", completedCount: 3, repeatable: true
        ) == "3 verified completions")
        precondition(CreatorProgressDisplay.activityStatus(
            taskKey: "other", completedCount: 0, repeatable: false
        ) == "Not completed")

        precondition(CreatorProgressDisplay.rewardLabel(
            taskKey: "profile_publish", rewardCredits: 40, repeatable: false
        ) == "+40 Credits once")
        precondition(CreatorProgressDisplay.rewardLabel(
            taskKey: "campaign_application", rewardCredits: 5, repeatable: true
        ) == "+5 Credits per application")
        precondition(CreatorProgressDisplay.rewardLabel(
            taskKey: "approved_deliverable", rewardCredits: 15, repeatable: true
        ) == "+15 Credits per approved deliverable")
        precondition(CreatorProgressDisplay.rewardLabel(
            taskKey: "other", rewardCredits: 0, repeatable: false
        ) == "No Credits reward")

        print("Creator progress display tests passed.")
    }
}
