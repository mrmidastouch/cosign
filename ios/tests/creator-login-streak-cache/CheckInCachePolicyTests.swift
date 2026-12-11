import Foundation

@main
enum CheckInCachePolicyTests {
    static func main() {
        let ownerID = UUID()
        let otherOwnerID = UUID()
        let snapshot = CreatorLoginStreakSnapshot(
            local_date: "2026-10-23",
            time_zone: "America/New_York",
            streak_days: 4,
            longest_streak_days: 6,
            checkins_this_week: 4,
            daily_credits_awarded: 5,
            weekly_bonus_credits_awarded: 0
        )
        let entry = CreatorLoginStreakCheckInCacheEntry(
            ownerID: ownerID,
            snapshot: snapshot
        )
        let request = CreatorLoginStreakCheckInRequestKey(
            ownerID: ownerID,
            localDate: "2026-10-23",
            timeZoneIdentifier: "America/New_York"
        )

        precondition(CreatorLoginStreakCheckInCachePolicy.canDispatch(
            expectedOwnerID: ownerID,
            authenticatedOwnerID: ownerID
        ), "A check-in can dispatch while its initiating owner is still active.")
        precondition(!CreatorLoginStreakCheckInCachePolicy.canDispatch(
            expectedOwnerID: ownerID,
            authenticatedOwnerID: otherOwnerID
        ), "A delayed check-in must stop after the authenticated owner changes.")
        precondition(!CreatorLoginStreakCheckInCachePolicy.canDispatch(
            expectedOwnerID: ownerID,
            authenticatedOwnerID: nil
        ), "A delayed check-in must stop after sign-out.")

        precondition(snapshot.isValid)
        precondition(CreatorLoginStreakCheckInCachePolicy.canReuse(
            entry,
            for: ownerID,
            localDate: "2026-10-23",
            timeZoneIdentifier: "America/New_York"
        ), "A verified same-owner check-in can be reused for the saved local day.")
        precondition(CreatorLoginStreakCheckInCachePolicy.canShareInFlight(
            request,
            with: request
        ), "Concurrent requests for the same owner and local day should share one check-in.")
        precondition(!CreatorLoginStreakCheckInCachePolicy.canShareInFlight(
            request,
            with: CreatorLoginStreakCheckInRequestKey(
                ownerID: otherOwnerID,
                localDate: "2026-10-23",
                timeZoneIdentifier: "America/New_York"
            )
        ), "A different owner must not share the in-flight check-in.")
        precondition(!CreatorLoginStreakCheckInCachePolicy.canShareInFlight(
            request,
            with: CreatorLoginStreakCheckInRequestKey(
                ownerID: ownerID,
                localDate: "2026-10-24",
                timeZoneIdentifier: "America/New_York"
            )
        ), "A later local date must start its own check-in.")
        precondition(!CreatorLoginStreakCheckInCachePolicy.canReuse(
            entry,
            for: otherOwnerID,
            localDate: "2026-10-23",
            timeZoneIdentifier: "America/New_York"
        ), "A check-in cannot be reused after the signed-in owner changes.")
        precondition(!CreatorLoginStreakCheckInCachePolicy.canReuse(
            entry,
            for: ownerID,
            localDate: "2026-10-24",
            timeZoneIdentifier: "America/New_York"
        ), "A check-in must be refreshed on the next saved local date.")
        precondition(!CreatorLoginStreakCheckInCachePolicy.canReuse(
            entry,
            for: ownerID,
            localDate: "2026-10-23",
            timeZoneIdentifier: "Europe/London"
        ), "A changed saved time zone must trigger a fresh server check-in.")

        let invalidSnapshot = CreatorLoginStreakSnapshot(
            local_date: "2026-02-30",
            time_zone: "America/New_York",
            streak_days: 4,
            longest_streak_days: 6,
            checkins_this_week: 4,
            daily_credits_awarded: 5,
            weekly_bonus_credits_awarded: 0
        )
        precondition(!CreatorLoginStreakCheckInCachePolicy.canReuse(
            CreatorLoginStreakCheckInCacheEntry(ownerID: ownerID, snapshot: invalidSnapshot),
            for: ownerID,
            localDate: "2026-02-30",
            timeZoneIdentifier: "America/New_York"
        ), "Malformed server data must never enter the cache.")

        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(secondsFromGMT: 0)!
        let beforeNewYorkMidnight = utc.date(from: DateComponents(
            year: 2026, month: 10, day: 24, hour: 3, minute: 59
        ))!
        let afterNewYorkMidnight = utc.date(from: DateComponents(
            year: 2026, month: 10, day: 24, hour: 4, minute: 1
        ))!
        precondition(CreatorLoginStreakCheckInCachePolicy.localDate(
            at: beforeNewYorkMidnight,
            timeZoneIdentifier: "America/New_York"
        ) == "2026-10-23")
        precondition(CreatorLoginStreakCheckInCachePolicy.localDate(
            at: afterNewYorkMidnight,
            timeZoneIdentifier: "America/New_York"
        ) == "2026-10-24")
        precondition(CreatorLoginStreakCheckInCachePolicy.localDate(
            at: beforeNewYorkMidnight,
            timeZoneIdentifier: "invalid/time-zone"
        ) == nil)

        print("Creator login streak check-in cache policy tests passed.")
    }
}
