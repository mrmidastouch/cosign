import Foundation

@main
enum SupportTicketRealtimePolicyTests {
    @MainActor static func main() async throws {
        let owner = UUID()
        let otherOwner = UUID()

        precondition(SupportTicketActionCompletionPolicy.matchesOwner(
            expectedOwnerID: owner,
            authenticatedOwnerID: owner
        ), "A support mutation may proceed for the owner that opened the form.")
        precondition(!SupportTicketActionCompletionPolicy.matchesOwner(
            expectedOwnerID: owner,
            authenticatedOwnerID: otherOwner
        ), "A queued support mutation must stop if another account is active.")

        precondition(SupportTicketActionCompletionPolicy.shouldFinish(
            requestGeneration: 4,
            currentGeneration: 4,
            requestOwnerID: owner,
            currentOwnerID: owner,
            loadedOwnerID: owner
        ), "The active owner's action can release its busy state.")
        precondition(!SupportTicketActionCompletionPolicy.shouldFinish(
            requestGeneration: 3,
            currentGeneration: 4,
            requestOwnerID: owner,
            currentOwnerID: owner,
            loadedOwnerID: owner
        ), "An older action cannot clear a newer owner's busy state.")
        precondition(!SupportTicketActionCompletionPolicy.shouldFinish(
            requestGeneration: 4,
            currentGeneration: 4,
            requestOwnerID: owner,
            currentOwnerID: otherOwner,
            loadedOwnerID: otherOwner
        ), "A prior owner's action cannot clear the current owner's busy state.")
        precondition(!SupportTicketActionCompletionPolicy.shouldFinish(
            requestGeneration: 4,
            currentGeneration: 4,
            requestOwnerID: owner,
            currentOwnerID: nil,
            loadedOwnerID: nil
        ), "A stale action cannot clear busy state after sign-out.")

        precondition(!SupportTicketOwnerIdentityPolicy.requiresReset(
            nextOwnerID: owner,
            currentOwnerID: nil,
            loadedOwnerID: owner
        ), "A same-owner Auth event must preserve loaded tickets and compose state.")
        precondition(SupportTicketOwnerIdentityPolicy.requiresReset(
            nextOwnerID: otherOwner,
            currentOwnerID: owner,
            loadedOwnerID: owner
        ), "Switching accounts must clear the old owner’s support state.")
        precondition(SupportTicketOwnerIdentityPolicy.requiresReset(
            nextOwnerID: nil,
            currentOwnerID: owner,
            loadedOwnerID: owner
        ), "Signing out must clear account-specific support state.")
        precondition(SupportTicketOwnerIdentityPolicy.requiresReset(
            nextOwnerID: owner,
            currentOwnerID: nil,
            loadedOwnerID: nil
        ), "The first authenticated owner must initialize their support state.")
        precondition(!SupportTicketOwnerIdentityPolicy.requiresReset(
            nextOwnerID: nil,
            currentOwnerID: nil,
            loadedOwnerID: nil
        ), "A signed-out view with no loaded owner needs no reset.")

        precondition(SupportTicketConversationRealtimePolicy.shouldListen(
            isSceneActive: true,
            isCancelled: false,
            caseAccessConfirmed: true
        ))
        precondition(!SupportTicketConversationRealtimePolicy.shouldListen(
            isSceneActive: false,
            isCancelled: false,
            caseAccessConfirmed: true
        ))
        precondition(!SupportTicketConversationRealtimePolicy.shouldListen(
            isSceneActive: true,
            isCancelled: true,
            caseAccessConfirmed: true
        ))
        precondition(!SupportTicketConversationRealtimePolicy.shouldListen(
            isSceneActive: true,
            isCancelled: false,
            caseAccessConfirmed: false
        ))
        precondition(SupportTicketConversationRealtimePolicy.shouldReplaceUnsubscribedChannel(
            hasSubscribed: true,
            isStillUnsubscribed: true,
            isSceneActive: true,
            isCancelled: false,
            caseAccessConfirmed: true
        ))
        precondition(!SupportTicketConversationRealtimePolicy.shouldReplaceUnsubscribedChannel(
            hasSubscribed: true,
            isStillUnsubscribed: true,
            isSceneActive: true,
            isCancelled: false,
            caseAccessConfirmed: false
        ))
        precondition(!SupportTicketConversationRealtimePolicy.shouldReplaceUnsubscribedChannel(
            hasSubscribed: false,
            isStillUnsubscribed: true,
            isSceneActive: true,
            isCancelled: false,
            caseAccessConfirmed: true
        ))
        precondition(!SupportTicketConversationRealtimePolicy.shouldReplaceUnsubscribedChannel(
            hasSubscribed: true,
            isStillUnsubscribed: false,
            isSceneActive: true,
            isCancelled: false,
            caseAccessConfirmed: true
        ))
        precondition(SupportTicketConversationRealtimePolicy.reconnectGraceNanoseconds == 5_000_000_000)

        precondition(SupportTicketConversationRealtimePolicy.isOwnerScoped(
            viewerOwnerID: owner,
            channelOwnerID: owner
        ))
        precondition(!SupportTicketConversationRealtimePolicy.isOwnerScoped(
            viewerOwnerID: otherOwner,
            channelOwnerID: owner
        ))
        precondition(!SupportTicketConversationRealtimePolicy.isOwnerScoped(
            viewerOwnerID: nil,
            channelOwnerID: owner
        ))

        precondition(SupportTicketConversationRealtimePolicy.canRefresh(
            isSceneActive: true,
            isCancelled: false,
            caseAccessConfirmed: true,
            isLoading: false,
            isSending: false
        ))
        precondition(!SupportTicketConversationRealtimePolicy.canRefresh(
            isSceneActive: true,
            isCancelled: false,
            caseAccessConfirmed: true,
            isLoading: true,
            isSending: false
        ))
        precondition(!SupportTicketConversationRealtimePolicy.canRefresh(
            isSceneActive: true,
            isCancelled: false,
            caseAccessConfirmed: true,
            isLoading: false,
            isSending: true
        ))

        try await transcriptRefresh()
        print("Support ticket realtime policy tests passed.")
    }

    @MainActor private static func transcriptRefresh() async throws {
        let messages = (1...78).map { index in
            SupportTicketMessage(
                message_id: UUID(uuidString: "afaf0000-0000-4000-8000-\(String(format: "%012d", index))")!,
                author_role: index.isMultiple(of: 2) ? .staff : .requester, body: "Reply \(index)",
                created_at: "2026-11-25T22:00:00.123\(String(format: "%03d", index / 2))Z"
            )
        }

        func page(_ rows: [SupportTicketMessage], before: SupportTicketMessageCursor?) -> SupportTicketMessagePage {
            let end = before.flatMap { cursor in rows.firstIndex { $0.id == cursor.messageID } } ?? rows.count
            let start = max(0, end - 25)
            let items = Array(rows[start..<end])
            return SupportTicketMessagePage(
                items: items, hasMore: start > 0, nextCursor: start > 0 ? items.first?.pageCursor : nil
            )
        }

        let cutoff = messages[7].pageCursor
        let alternateOffset = SupportTicketMessageCursor(
            createdAt: "2026-11-25T17:00:00.123004-05:00", messageID: cutoff.messageID
        )
        var pages = 0
        let refreshed = try await SupportTicketConversationHistoryPolicy.refreshedSnapshot(through: alternateOffset) { before in
            pages += 1
            return page(messages, before: before)
        }
        precondition(pages == 3 && refreshed.items.map(\.id) == messages.dropFirst(7).map(\.id),
                     "A burst beyond the newest page must leave a continuous transcript through the previous oldest row.")
        precondition(refreshed.hasMore && refreshed.nextCursor == cutoff)
        precondition(page(messages, before: refreshed.nextCursor).items.last?.id == messages[6].id)
        precondition(SupportTicketConversationHistoryPolicy.timestamp(messages[5].created_at)! >
                     SupportTicketConversationHistoryPolicy.timestamp(messages[4].created_at)!,
                     "Adjacent PostgreSQL microseconds must remain distinct.")

        let terminal = try await SupportTicketConversationHistoryPolicy.refreshedSnapshot(through: messages[0].pageCursor) { before in
            page(messages, before: before)
        }
        precondition(terminal.items.map(\.id) == messages.map(\.id) && !terminal.hasMore && terminal.nextCursor == nil,
                     "Refreshing a fully loaded conversation must keep its terminal cursor closed.")

        let remaining = messages.filter { $0.id != cutoff.messageID }
        let removed = try await SupportTicketConversationHistoryPolicy.refreshedSnapshot(through: cutoff) { before in
            page(remaining, before: before)
        }
        precondition(removed.items.map(\.id) == messages.dropFirst(8).map(\.id))
        precondition(removed.nextCursor == messages[8].pageCursor)

        pages = 0
        do {
            _ = try await SupportTicketConversationHistoryPolicy.refreshedSnapshot(through: cutoff) { before in
                pages += 1
                if pages == 3 { throw SupportTicketServiceError.retryable }
                return page(messages, before: before)
            }
            preconditionFailure("A later-page failure must not return a partial transcript.")
        } catch SupportTicketServiceError.retryable {}

        do {
            _ = try await SupportTicketConversationHistoryPolicy.refreshedSnapshot(through: cutoff) { before in
                if let before { return SupportTicketMessagePage(items: [], hasMore: true, nextCursor: before) }
                return page(messages, before: before)
            }
            preconditionFailure("Repeating the same cursor must fail.")
        } catch SupportTicketServiceError.invalidResult {}
    }
}
