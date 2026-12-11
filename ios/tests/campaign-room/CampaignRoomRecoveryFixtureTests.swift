import Foundation

private enum RecoveryFixtureError: Error {
    case protectedAttemptUnavailable
}

private struct MemoryAttemptStore {
    var saved: CampaignRoomAttempt
    var unavailableReads = 1

    mutating func load() throws -> CampaignRoomAttempt {
        guard unavailableReads == 0 else {
            unavailableReads -= 1
            throw RecoveryFixtureError.protectedAttemptUnavailable
        }
        return saved
    }
}

private struct IdempotentRoomRPCFixture {
    private(set) var messages: [UUID: String] = [:]
    private(set) var attempts: [UUID] = []

    mutating func send(_ attempt: CampaignRoomAttempt) -> UUID {
        attempts.append(attempt.messageID)
        if let existingBody = messages[attempt.messageID] {
            precondition(existingBody == attempt.body, "An idempotency key cannot change message content.")
            return attempt.messageID
        }
        messages[attempt.messageID] = attempt.body
        return attempt.messageID
    }
}

private struct ComposerRecoveryFixture {
    var store: MemoryAttemptStore
    var pending: CampaignRoomAttempt?
    var drafts: [CampaignRoomChannel: String] = [:]
    var recoveryBlocked = false

    var recoveryAction: String? {
        if recoveryBlocked { return "Reload" }
        if pending != nil { return "Retry same message" }
        return nil
    }

    mutating func reload() {
        do {
            let saved = try store.load()
            pending = saved
            recoveryBlocked = false
        } catch {
            recoveryBlocked = true
        }
    }

    mutating func confirm(_ attempt: CampaignRoomAttempt) {
        if CampaignRoomRetryPolicy.matchesSentDraft(drafts[attempt.channel], body: attempt.body) {
            drafts.removeValue(forKey: attempt.channel)
        }
        pending = nil
    }

    mutating func retry(history: [UUID: String], rpc: inout IdempotentRoomRPCFixture) -> UUID? {
        guard !recoveryBlocked, let pending else { return nil }
        if let existingBody = history[pending.messageID] {
            precondition(existingBody == pending.body, "An existing message with this ID must match the saved body.")
            return pending.messageID
        }
        return rpc.send(pending)
    }
}

let campaignID = UUID(uuidString: "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa")!
let messageID = UUID(uuidString: "bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb")!
let body = "Saved message whose first send response was lost."
let attempt = CampaignRoomAttempt(
    campaignID: campaignID,
    messageID: messageID,
    channel: .main,
    body: body
)
private var fixture = ComposerRecoveryFixture(store: MemoryAttemptStore(saved: attempt))

fixture.reload()
precondition(fixture.recoveryBlocked && fixture.recoveryAction == "Reload")
precondition(fixture.store.saved.messageID == messageID && fixture.store.saved.body == body)
precondition(fixture.pending.map(\.messageID) == nil)

fixture.reload()
precondition(!fixture.recoveryBlocked && fixture.recoveryAction == "Retry same message")
precondition(fixture.pending?.messageID == messageID)
precondition(fixture.pending?.body == body && fixture.drafts.isEmpty)

// A lost response may mean the same idempotency key already reached the server.
private var rpc = IdempotentRoomRPCFixture()
let recoveredID = fixture.retry(history: [messageID: body], rpc: &rpc)
precondition(recoveredID == messageID)
precondition(rpc.attempts.isEmpty && rpc.messages.count == 0)

// If history is unavailable, the saved attempt can be retried with that same key.
let retriedID = fixture.retry(history: [:], rpc: &rpc)
precondition(retriedID == messageID)
precondition(rpc.attempts == [messageID] && rpc.messages.count == 1)
let repeatedID = fixture.retry(history: [:], rpc: &rpc)
precondition(repeatedID == messageID)
precondition(rpc.attempts == [messageID, messageID] && rpc.messages.count == 1)

let announcement = CampaignRoomAttempt(
    campaignID: campaignID, messageID: UUID(), channel: .announcement, body: "Confirmed announcement"
)
private var recoveringAnnouncement = ComposerRecoveryFixture(
    store: MemoryAttemptStore(saved: announcement, unavailableReads: 0),
    drafts: [.main: "Unsent Group chat draft", .announcement: "  Confirmed announcement\n"]
)
recoveringAnnouncement.reload()
precondition(recoveringAnnouncement.drafts[.main] == "Unsent Group chat draft")
recoveringAnnouncement.confirm(announcement)
precondition(recoveringAnnouncement.drafts[.main] == "Unsent Group chat draft")
precondition(recoveringAnnouncement.drafts[.announcement] == nil)
precondition(recoveringAnnouncement.pending == nil)

recoveringAnnouncement.drafts[.announcement] = "A newer unsent announcement"
recoveringAnnouncement.reload()
recoveringAnnouncement.confirm(announcement)
precondition(recoveringAnnouncement.drafts[.announcement] == "A newer unsent announcement")
precondition(recoveringAnnouncement.drafts[.main] == "Unsent Group chat draft")
precondition(!CampaignRoomRetryPolicy.matchesSentDraft(nil, body: announcement.body))

print("Campaign room saved-send recovery fixture passed")
