import Foundation

let now = Date(timeIntervalSince1970: 2_000_000_000)
let cooldown = ReviewPromptPolicy.cooldown

func expect(_ condition: Bool, _ message: String) {
    guard condition else {
        fputs("FAIL: \(message)\n", stderr)
        exit(1)
    }
}

func mayRequest(
    completed: Int = 3,
    active: Bool = false,
    morePages: Bool = false,
    lastRequest: Date? = nil
) -> Bool {
    ReviewPromptPolicy.mayRequest(
        completedDealCount: completed,
        hasActiveDeal: active,
        hasMorePages: morePages,
        lastRequestAt: lastRequest,
        now: now
    )
}

expect(!mayRequest(completed: 2), "must wait for three server-confirmed completed deals")
expect(mayRequest(), "first eligible milestone may request a system review")
expect(!mayRequest(active: true), "must suppress the prompt while any deal remains active")
expect(!mayRequest(morePages: true), "must wait until every deal page is loaded")
expect(!mayRequest(lastRequest: now.addingTimeInterval(-cooldown + 1)), "must honor the cooldown")
expect(mayRequest(lastRequest: now.addingTimeInterval(-cooldown)), "may request after the full cooldown")
expect(!mayRequest(lastRequest: now.addingTimeInterval(1)), "must suppress when the stored time is in the future")

print("Review prompt policy: 7 checks passed")
