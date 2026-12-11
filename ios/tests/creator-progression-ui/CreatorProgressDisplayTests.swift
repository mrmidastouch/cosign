import Foundation

@main
enum CreatorProgressDisplayTests {
    static func main() {
        let ownerA = UUID(uuidString: "00000000-0000-0000-0000-000000000001")!
        let ownerB = UUID(uuidString: "00000000-0000-0000-0000-000000000002")!
        precondition(CreatorQuestServiceOwnerPolicy.matches(
            expectedOwnerID: ownerA, activeOwnerID: ownerA
        ))
        precondition(!CreatorQuestServiceOwnerPolicy.matches(
            expectedOwnerID: ownerA, activeOwnerID: ownerB
        ), "A task read must not run through the next signed-in Creator.")
        precondition(!CreatorQuestServiceOwnerPolicy.matches(
            expectedOwnerID: ownerA, activeOwnerID: nil
        ), "A task read must stop after sign-out.")
        precondition(CreatorTimeZoneSavePolicy.canDispatch(
            expectedOwnerID: ownerA, authenticatedOwnerID: ownerA
        ))
        precondition(!CreatorTimeZoneSavePolicy.canDispatch(
            expectedOwnerID: ownerA, authenticatedOwnerID: ownerB
        ), "A time-zone save must not be sent for the next signed-in Creator.")
        precondition(!CreatorTimeZoneSavePolicy.canDispatch(
            expectedOwnerID: ownerA, authenticatedOwnerID: nil
        ), "A time-zone save must stop after sign-out.")
        precondition(CreatorProgressDisplay.acceptsRequest(
            requestGeneration: 3, currentGeneration: 3,
            requestOwnerID: ownerA, currentOwnerID: ownerA, displayedOwnerID: ownerA
        ))
        precondition(!CreatorProgressDisplay.acceptsRequest(
            requestGeneration: 2, currentGeneration: 3,
            requestOwnerID: ownerA, currentOwnerID: ownerA, displayedOwnerID: ownerA
        ))
        precondition(!CreatorProgressDisplay.acceptsRequest(
            requestGeneration: 3, currentGeneration: 3,
            requestOwnerID: ownerA, currentOwnerID: ownerB, displayedOwnerID: ownerB
        ))
        precondition(!CreatorProgressDisplay.acceptsRequest(
            requestGeneration: 3, currentGeneration: 3,
            requestOwnerID: ownerA, currentOwnerID: ownerA, displayedOwnerID: ownerB
        ))
        precondition(CreatorProgressDisplay.shouldShowInitialLoading(
            isLoading: true, hasLoadedValue: false
        ))
        precondition(!CreatorProgressDisplay.shouldShowInitialLoading(
            isLoading: true, hasLoadedValue: true
        ))
        precondition(CreatorProgressDisplay.shouldShowBlockingFailure(
            failed: true, hasLoadedValue: false
        ))
        precondition(!CreatorProgressDisplay.shouldShowBlockingFailure(
            failed: true, hasLoadedValue: true
        ))

        precondition(CreatorProgressDisplay.canBeginTimeZoneSave(isSaving: false))
        precondition(!CreatorProgressDisplay.canBeginTimeZoneSave(isSaving: true))

        precondition(CreatorProgressDisplay.streakCycleDay(for: 1) == 1)
        precondition(CreatorProgressDisplay.streakCycleDay(for: 6) == 6)
        precondition(CreatorProgressDisplay.streakCycleDay(for: 7) == 7)
        precondition(CreatorProgressDisplay.streakCycleDay(for: 8) == 1)
        precondition(CreatorProgressDisplay.streakCycleDay(for: 14) == 7)
        precondition(CreatorProgressDisplay.streakCycleDay(for: 0) == 0)

        precondition(
            CreatorProgressDisplay.weeklyBonusSummary(streakDays: 3, creditsAwarded: 0)
                == "Day 3 of 7"
        )
        precondition(
            CreatorProgressDisplay.weeklyBonusSummary(streakDays: 7, creditsAwarded: 25)
                == "Bonus awarded · +25 Credits"
        )
        precondition(
            CreatorProgressDisplay.weeklyBonusAccessibilitySummary(streakDays: 3, creditsAwarded: 0)
                == "Weekly bonus. Day 3 of 7."
        )
        precondition(
            CreatorProgressDisplay.weeklyBonusAccessibilitySummary(streakDays: 7, creditsAwarded: 25)
                == "Weekly bonus. Day 7 of 7. Bonus awarded, 25 Credits."
        )
        precondition(
            CreatorProgressDisplay.weeklyActivitySummary(checkins: 1, longestStreakDays: 3)
                == "1 check-in this week · Longest: 3 days"
        )
        precondition(
            CreatorProgressDisplay.weeklyActivitySummary(checkins: 4, longestStreakDays: 9)
                == "4 check-ins this week · Longest: 9 days"
        )

        precondition(
            CreatorProgressDisplay.activityStatus(
                taskKey: "profile_publish", completedCount: 0, repeatable: false
            ) == "Not published"
        )
        precondition(
            CreatorProgressDisplay.activityStatus(
                taskKey: "campaign_application", completedCount: 2, repeatable: true
            ) == "2 applications"
        )
        precondition(
            CreatorProgressDisplay.activityStatus(
                taskKey: "approved_deliverable", completedCount: 1, repeatable: true
            ) == "1 approval"
        )
        precondition(
            CreatorProgressDisplay.activityStatus(
                taskKey: "server_configured_task", completedCount: 3, repeatable: true
            ) == "3 verified completions"
        )
        precondition(
            CreatorProgressDisplay.activityStatus(
                taskKey: "server_configured_task", completedCount: 0, repeatable: true
            ) == "No verified completions"
        )
        precondition(
            CreatorProgressDisplay.rewardLabel(
                taskKey: "campaign_application", rewardCredits: 25, repeatable: true
            ) == "+25 Credits per application"
        )
        precondition(
            CreatorProgressDisplay.rewardLabel(
                taskKey: "approved_deliverable", rewardCredits: 25, repeatable: true
            ) == "+25 Credits per approved deliverable"
        )
        precondition(
            CreatorProgressDisplay.rewardLabel(
                taskKey: "profile_publish", rewardCredits: 100, repeatable: false
            ) == "+100 Credits once"
        )
        precondition(
            CreatorProgressDisplay.rewardLabel(
                taskKey: "server_configured_task", rewardCredits: 0, repeatable: false
            ) == "No Credits reward"
        )

        print("Creator progression display tests passed.")
    }
}
