import Foundation

enum FriendConversationHistoryTests {
    private typealias Page = (messages: [CreatorFriendMessage], nextCursor: CreatorFriendMessageCursor?)

    private enum Failure: Error, Equatable {
        case invalidPage
        case interruptedRead
    }

    @MainActor static func run() async throws {
        let server = (1...140).reversed().map { index in
            CreatorFriendMessage(
                message_id: UUID(uuidString: String(format: "00000000-0000-4000-8000-%012d", index))!,
                body: "Message \(index)", sent_at: "2026-12-04T10:30:00Z", sent_by_me: false
            )
        }
        let loaded: Page = (Array(server[65..<125]), cursor(for: server[124]))
        let loadedIDs = Set(loaded.messages.map(\.id))
        var fetched: [CreatorFriendMessageCursor?] = []
        let bridge: Page = try await ConversationHistoryRefresh.latestPages(
            overlapping: loadedIDs, invalidPage: Failure.invalidPage
        ) { before in
            fetched.append(before)
            let start = before.flatMap { value in server.firstIndex { $0.id == value.messageID } }
                .map { $0 + 1 } ?? 0
            let end = min(start + 30, server.count)
            return (Array(server[start..<end]), end == server.count ? nil : cursor(for: server[end - 1]))
        }
        precondition(fetched == [nil, cursor(for: server[29]), cursor(for: server[59])])
        let complete = CreatorFriendMessagePage(messages: bridge.messages, nextCursor: bridge.nextCursor)
            .merging(with: CreatorFriendMessagePage(messages: loaded.messages, nextCursor: loaded.nextCursor))
        precondition(complete.messages.map(\.id) == server.prefix(125).map(\.id))
        precondition(complete.nextCursor == loaded.nextCursor, "Keep the older pagination cursor.")

        let terminal: Page = (Array(server.prefix(20)), nil)
        let exhausted: Page = try await ConversationHistoryRefresh.latestPages(
            overlapping: loadedIDs, invalidPage: Failure.invalidPage
        ) { before in
            precondition(before == nil)
            return terminal
        }
        let replaced = ConversationHistoryRefresh.merging(exhausted, with: loaded)
        precondition(replaced.messages.map(\.id) == terminal.messages.map(\.id))
        precondition(replaced.nextCursor == nil, "An exhausted read replaces the stale transcript.")

        let first: Page = (Array(server[..<30]), cursor(for: server[29]))
        let second: Page = (Array(server[30..<60]), cursor(for: server[59]))
        let initialDuplicate: Page = ([server[0], server[0]], nil)
        let laterDuplicate: Page = ([server[29], server[30]], cursor(for: server[30]))
        let nonAdvancing: Page = (second.messages, first.nextCursor)
        let cyclic: Page = (Array(server[60..<65]), first.nextCursor)
        for pages in [
            [initialDuplicate], [first, laterDuplicate], [first, first],
            [first, nonAdvancing], [first, second, cyclic],
        ] {
            var calls = 0
            do {
                let _: Page = try await ConversationHistoryRefresh.latestPages(
                    overlapping: loadedIDs, invalidPage: Failure.invalidPage
                ) { _ in
                    precondition(calls < pages.count, "Refuse malformed pagination before another fetch.")
                    let page = pages[calls]
                    calls += 1
                    return page
                }
                preconditionFailure("Malformed pages must fail without a partial bridge.")
            } catch Failure.invalidPage {
                precondition(calls == pages.count)
            }
        }

        var visible = loaded
        do {
            let bridge: Page = try await ConversationHistoryRefresh.latestPages(
                overlapping: loadedIDs, invalidPage: Failure.invalidPage
            ) { before in
                if before != nil { throw Failure.interruptedRead }
                return first
            }
            visible = ConversationHistoryRefresh.merging(bridge, with: visible)
            preconditionFailure("A failed follow-up read must never return a partial bridge.")
        } catch Failure.interruptedRead {
            precondition(visible.messages.map(\.id) == loaded.messages.map(\.id))
            precondition(visible.nextCursor == loaded.nextCursor)
        }

        let cancelled = Task { @MainActor in
            do {
                let bridge: Page = try await ConversationHistoryRefresh.latestPages(
                    overlapping: loadedIDs, invalidPage: Failure.invalidPage
                ) { before in
                    if before == nil { return first }
                    precondition(before == first.nextCursor)
                    withUnsafeCurrentTask { $0?.cancel() }
                    return (second.messages, nil)
                }
                visible = ConversationHistoryRefresh.merging(bridge, with: visible)
                preconditionFailure("Cancellation during a provider read must prevent a transcript replacement.")
            } catch is CancellationError {
                precondition(visible.messages.map(\.id) == loaded.messages.map(\.id))
                precondition(visible.nextCursor == loaded.nextCursor)
            }
        }
        try await cancelled.value
        print("Friend conversation catch-up, malformed pagination, and atomic refresh checks passed.")
    }

    private static func cursor(for message: CreatorFriendMessage) -> CreatorFriendMessageCursor {
        CreatorFriendMessageCursor(sentAt: message.sent_at, messageID: message.id)
    }
}
