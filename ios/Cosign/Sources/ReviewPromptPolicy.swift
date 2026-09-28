import Foundation

enum ReviewPromptPolicy {
    static let completedDealsRequired = 3
    static let cooldown: TimeInterval = 365 * 24 * 60 * 60

    static func mayRequest(
        completedDealCount: Int,
        hasActiveDeal: Bool,
        hasMorePages: Bool,
        lastRequestAt: Date?,
        now: Date
    ) -> Bool {
        guard completedDealCount >= completedDealsRequired,
              !hasActiveDeal,
              !hasMorePages else { return false }
        guard let lastRequestAt else { return true }
        return now.timeIntervalSince(lastRequestAt) >= cooldown
    }
}
