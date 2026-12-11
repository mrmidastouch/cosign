import Foundation

private func expect(_ condition: @autoclosure () -> Bool, _ message: String) {
    guard condition() else {
        fputs("FAIL: \(message)\n", stderr)
        exit(1)
    }
}

@main
private struct CreatorDailyFeaturedDayTests {
    static func main() {
        let formatter = ISO8601DateFormatter()
        let beforeUTCDateChange = formatter.date(from: "2026-11-08T23:59:59Z")!
        let midnight = formatter.date(from: "2026-11-09T00:00:00Z")!
        let nextMidnight = formatter.date(from: "2026-11-10T00:00:00Z")!
        let leapDayLate = formatter.date(from: "2028-02-29T23:30:00Z")!
        let marchFirst = formatter.date(from: "2028-03-01T00:00:00Z")!

        expect(CreatorDailyFeaturedDay.key(for: beforeUTCDateChange) == "2026-11-8",
               "the current rotation key uses the UTC calendar date")
        expect(CreatorDailyFeaturedDay.nextBoundary(after: beforeUTCDateChange) == midnight,
               "an active daily feature refresh wakes at the next UTC midnight")
        expect(CreatorDailyFeaturedDay.nextBoundary(after: midnight) == nextMidnight,
               "a refresh exactly at midnight schedules the following midnight")
        expect(CreatorDailyFeaturedDay.nextBoundary(after: leapDayLate) == marchFirst,
               "UTC rollover handles leap days")

        print("Creator daily featured UTC rollover passed")
    }
}
