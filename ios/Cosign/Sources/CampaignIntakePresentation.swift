import Foundation

// Application submission rejects a timestamp at or beyond applications_close_at.
// Present the same effective state even when a Brand has not manually closed intake.
enum CampaignIntakePresentation {
    static func isOpen(
        _ intake: CosignApplicationIntake,
        closesAt: String?,
        now: Date = Date()
    ) -> Bool {
        guard intake == .open else { return false }
        guard let closesAt else { return true }
        guard let deadline = date(closesAt) else { return false }
        return deadline > now
    }

    static func label(
        _ intake: CosignApplicationIntake,
        closesAt: String?,
        now: Date = Date()
    ) -> String {
        switch intake {
        case .closed:
            return "Applications closed"
        case .paused:
            return "Applications paused"
        case .open:
            guard let closesAt else { return "Accepting applications" }
            guard let deadline = date(closesAt) else {
                return "Application deadline unavailable"
            }
            return deadline <= now ? "Applications closed" : "Accepting applications"
        }
    }

    static func futureDeadline(_ value: String?, now: Date = Date()) -> Date? {
        guard let deadline = date(value), deadline > now else { return nil }
        return deadline
    }

    private static func date(_ value: String?) -> Date? {
        guard let value else { return nil }
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return fractional.date(from: value) ?? ISO8601DateFormatter().date(from: value)
    }
}

enum CampaignDeadlinePresentation {
    enum Section: Equatable {
        case pastDue
        case dueToday
        case upcoming
    }

    static func section(
        for deadline: Date?, now: Date = .now, calendar: Calendar = .current
    ) -> Section? {
        guard let deadline else { return nil }
        if deadline <= now { return .pastDue }
        return calendar.isDate(deadline, inSameDayAs: now) ? .dueToday : .upcoming
    }

    static func label(
        _ value: String?, locale: Locale = .current, timeZone: TimeZone = .current
    ) -> String? {
        guard let value else { return nil }
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        guard let date = fractional.date(from: value) ?? ISO8601DateFormatter().date(from: value) else {
            return nil
        }
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = timeZone
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return formatter.string(from: date)
    }
}
