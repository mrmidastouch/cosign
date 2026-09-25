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
        if let deadline = date(closesAt), deadline <= now {
            return "Applications closed"
        }
        return switch intake {
        case .open: "Accepting applications"
        case .paused: "Applications paused"
        case .closed: "Applications closed"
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
