import Foundation

@main
enum DailyCreatorQuestTests {
    static func main() {
        let validJSON = """
        {
          "state": "ready",
          "awards_enabled": true,
          "local_date": "2026-12-11",
          "time_zone": "America/New_York",
          "ends_at": "2026-12-12T05:00:00Z",
          "quests": [
            {
              "task_key": "campaign_applications",
              "title": "Apply to campaigns",
              "category": "recurring",
              "target": 2,
              "progress": 1,
              "reward_credits": 10,
              "completed": false,
              "verification_available": true
            },
            {
              "task_key": "distinct_brand_replies",
              "title": "Reply to brands",
              "category": "recurring",
              "target": 2,
              "progress": 2,
              "reward_credits": 10,
              "completed": true,
              "verification_available": true
            },
            {
              "task_key": "public_posts",
              "title": "Publish a public post",
              "category": "recurring",
              "target": 1,
              "progress": 0,
              "reward_credits": 15,
              "completed": false,
              "verification_available": true
            },
            {
              "task_key": "metric_refresh",
              "title": "Refresh performance metrics",
              "category": "side",
              "target": 1,
              "progress": 0,
              "reward_credits": 10,
              "completed": false,
              "verification_available": true
            }
          ]
        }
        """

        // 1. Decoding valid snapshot (4 quests + standard ISO8601)
        let parsed = DailyCreatorQuestSnapshot.parse(from: Data(validJSON.utf8))
        precondition(parsed != nil, "Valid daily quest snapshot must parse.")
        precondition(parsed?.local_date == "2026-12-11")
        precondition(parsed?.time_zone == "America/New_York")
        precondition(parsed?.quests.count == 4)
        precondition(parsed?.quests[0].progress == 1)
        precondition(parsed?.quests[1].completed == true)
        precondition(parsed?.quests[3].category == .side)

        // 2. Decoding fractional ISO8601 timestamp
        let fractionalJSON = validJSON.replacingOccurrences(of: "2026-12-12T05:00:00Z", with: "2026-12-12T05:00:00.000Z")
        precondition(DailyCreatorQuestSnapshot.parse(from: Data(fractionalJSON.utf8)) != nil,
                     "Fractional ISO8601 ends_at must parse.")

        // 3. Validation rejections matching web/src/lib/daily-creator-quests.ts
        let invalidMutations: [(String, String, String)] = [
            ("unavailable state", "\"state\": \"ready\"", "\"state\": \"unavailable\""),
            ("awards disabled", "\"awards_enabled\": true", "\"awards_enabled\": false"),
            ("unverified quest", "\"verification_available\": true", "\"verification_available\": false"),
            ("progress exceeds target", "\"progress\": 1", "\"progress\": 3"),
            ("completed with partial progress", "\"progress\": 2", "\"progress\": 1"),
            ("duplicate task_key", "\"task_key\": \"public_posts\"", "\"task_key\": \"campaign_applications\""),
            ("no side quest", "\"category\": \"side\"", "\"category\": \"recurring\""),
            ("invalid local_date", "\"local_date\": \"2026-12-11\"", "\"local_date\": \"12/11/2026\""),
            ("invalid ends_at", "\"ends_at\": \"2026-12-12T05:00:00Z\"", "\"ends_at\": \"not-a-date\""),
            ("zero target", "\"target\": 2", "\"target\": 0"),
            ("excessive reward", "\"reward_credits\": 15", "\"reward_credits\": 1001"),
            ("untrimmed title", "\"title\": \"Apply to campaigns\"", "\"title\": \" Apply to campaigns \""),
        ]
        for (label, target, replacement) in invalidMutations {
            let mutated = validJSON.replacingOccurrences(of: target, with: replacement)
            precondition(
                DailyCreatorQuestSnapshot.parse(from: Data(mutated.utf8)) == nil,
                "Malformed daily quest snapshot must fall back to nil: \(label)"
            )
        }

        // 4. Explicit unavailable payload falls back cleanly
        let unavailableJSON = "{\"state\": \"unavailable\"}"
        precondition(DailyCreatorQuestSnapshot.parse(from: Data(unavailableJSON.utf8)) == nil)

        // 5. Rollover detection
        let dayOne = parsed!
        let beforeEnd = dayOne.endsAtDate.addingTimeInterval(-1)
        let atEnd = dayOne.endsAtDate
        let afterEnd = dayOne.endsAtDate.addingTimeInterval(60)
        precondition(!dayOne.isExpired(at: beforeEnd), "Snapshot must not expire before ends_at.")
        precondition(dayOne.isExpired(at: atEnd), "Snapshot must expire at ends_at.")
        precondition(dayOne.isExpired(at: afterEnd), "Snapshot must expire after ends_at.")

        // 6. Reconciliation (transient failure retention, explicit unavailable clearing, owner fencing, no rollback)
        let dayTwoJSON = validJSON
            .replacingOccurrences(of: "2026-12-11", with: "2026-12-12")
            .replacingOccurrences(of: "2026-12-12T05:00:00Z", with: "2026-12-13T05:00:00Z")
        let dayTwo = DailyCreatorQuestSnapshot.parse(from: Data(dayTwoJSON.utf8))!

        precondition(
            DailyCreatorQuestSnapshot.reconcile(previous: dayOne, incoming: nil, failed: true, sameOwner: true) == dayOne,
            "Transient failure must retain mounted owner's verified snapshot."
        )
        precondition(
            DailyCreatorQuestSnapshot.reconcile(previous: dayOne, incoming: nil, failed: true, sameOwner: false) == nil,
            "Owner change must clear prior owner's snapshot even on failure."
        )
        precondition(
            DailyCreatorQuestSnapshot.reconcile(previous: dayOne, incoming: nil, failed: false, sameOwner: true) == nil,
            "Explicit unavailable response must clear mounted daily quests."
        )
        precondition(
            DailyCreatorQuestSnapshot.reconcile(previous: dayOne, incoming: dayTwo, failed: false, sameOwner: true) == dayTwo,
            "Newer day snapshot must replace older day."
        )
        precondition(
            DailyCreatorQuestSnapshot.reconcile(previous: dayTwo, incoming: dayOne, failed: false, sameOwner: true) == dayTwo,
            "Stale older day response must not roll back a mounted newer day."
        )
        precondition(
            DailyCreatorQuestSnapshot.reconcile(previous: dayTwo, incoming: dayOne, failed: false, sameOwner: false) == dayOne,
            "New owner adopts incoming snapshot."
        )

        // 7. Owner-fencing policy
        let ownerA = UUID(uuidString: "00000000-0000-0000-0000-000000000011")!
        let ownerB = UUID(uuidString: "00000000-0000-0000-0000-000000000022")!
        precondition(CreatorQuestServiceOwnerPolicy.matches(expectedOwnerID: ownerA, activeOwnerID: ownerA))
        precondition(!CreatorQuestServiceOwnerPolicy.matches(expectedOwnerID: ownerA, activeOwnerID: ownerB))
        precondition(!CreatorQuestServiceOwnerPolicy.matches(expectedOwnerID: ownerA, activeOwnerID: nil))

        print("Daily creator quest tests passed.")
    }
}
