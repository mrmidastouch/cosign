import Foundation

@main
private struct CampaignDeadlinePresentationTests {
    static func main() {
        let deadline = "2026-11-06T05:00:00Z"
        let locale = Locale(identifier: "en_US_POSIX")
        let newYork = TimeZone(identifier: "America/New_York")!
        let losAngeles = TimeZone(identifier: "America/Los_Angeles")!

        var newYorkCalendar = Calendar(identifier: .gregorian)
        newYorkCalendar.timeZone = newYork
        var losAngelesCalendar = Calendar(identifier: .gregorian)
        losAngelesCalendar.timeZone = losAngeles
        let now = ISO8601DateFormatter().date(from: "2026-11-07T04:59:00Z")!
        let oneSecondBefore = ISO8601DateFormatter().date(from: "2026-11-07T04:58:59Z")!
        let oneSecondAfter = ISO8601DateFormatter().date(from: "2026-11-07T05:00:00Z")!

        precondition(CampaignDeadlinePresentation.section(
            for: oneSecondBefore, now: now, calendar: newYorkCalendar
        ) == .pastDue, "A deadline before now must be past due")
        precondition(CampaignDeadlinePresentation.section(
            for: now, now: now, calendar: newYorkCalendar
        ) == .pastDue, "A deadline at the exact current instant must be past due")
        precondition(CampaignDeadlinePresentation.section(
            for: now.addingTimeInterval(1), now: now, calendar: newYorkCalendar
        ) == .dueToday, "A later deadline on the viewer's local day is due today")
        precondition(CampaignDeadlinePresentation.section(
            for: oneSecondAfter, now: now, calendar: newYorkCalendar
        ) == .upcoming, "A deadline after local midnight belongs to upcoming")
        precondition(CampaignDeadlinePresentation.section(
            for: oneSecondAfter, now: now, calendar: losAngelesCalendar
        ) == .dueToday, "The same instant can be today in a different viewer timezone")
        precondition(CampaignDeadlinePresentation.section(
            for: nil, now: now, calendar: newYorkCalendar
        ) == nil, "Missing deadlines must not be placed in a section")

        let easternLabel = CampaignDeadlinePresentation.label(
            deadline, locale: locale, timeZone: newYork
        )
        precondition(easternLabel?.contains("Nov 6, 2026") == true,
                     "The deadline should use the viewer's local calendar date")
        precondition(easternLabel?.contains("12:00") == true && easternLabel?.contains("AM") == true,
                     "The deadline label must include the selected time")

        let pacificLabel = CampaignDeadlinePresentation.label(
            deadline, locale: locale, timeZone: losAngeles
        )
        precondition(pacificLabel?.contains("Nov 5, 2026") == true,
                     "The same instant should use the Pacific local date")
        precondition(pacificLabel?.contains("9:00") == true && pacificLabel?.contains("PM") == true,
                     "The local deadline time must remain visible across timezones")

        precondition(CampaignDeadlinePresentation.label("not-a-date") == nil,
                     "Malformed timestamps must stay unavailable")
        precondition(CampaignDeadlinePresentation.label(nil) == nil,
                     "Missing timestamps must stay unavailable")

        print("Campaign deadline timezone and time labels passed.")
    }
}
