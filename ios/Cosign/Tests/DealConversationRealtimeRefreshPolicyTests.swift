import Foundation

@main
enum DealConversationRealtimeRefreshPolicyTests {
    @MainActor static func main() async throws {
        try await catchUpAcrossPages()
        precondition(DealConversationRealtimeRefreshPolicy.shouldListen(
            isSceneActive: true, isCancelled: false
        ))
        precondition(!DealConversationRealtimeRefreshPolicy.shouldListen(
            isSceneActive: false, isCancelled: false
        ))
        precondition(!DealConversationRealtimeRefreshPolicy.shouldListen(
            isSceneActive: true, isCancelled: true
        ))

        precondition(DealConversationRealtimeRefreshPolicy.canRefresh(
            isSceneActive: true, isCancelled: false,
            isLoading: false, isLoadingMore: false, isSending: false
        ))
        precondition(!DealConversationRealtimeRefreshPolicy.canRefresh(
            isSceneActive: true, isCancelled: false,
            isLoading: true, isLoadingMore: false, isSending: false
        ))
        precondition(!DealConversationRealtimeRefreshPolicy.canRefresh(
            isSceneActive: true, isCancelled: false,
            isLoading: false, isLoadingMore: true, isSending: false
        ))
        precondition(!DealConversationRealtimeRefreshPolicy.canRefresh(
            isSceneActive: true, isCancelled: false,
            isLoading: false, isLoadingMore: false, isSending: true
        ))
        precondition(!DealConversationRealtimeRefreshPolicy.canRefresh(
            isSceneActive: true, isCancelled: false,
            isLoading: false, isLoadingMore: false, isSending: false,
            isRefreshingMessages: true
        ))
        precondition(!DealConversationRealtimeRefreshPolicy.canRefresh(
            isSceneActive: false, isCancelled: false,
            isLoading: false, isLoadingMore: false, isSending: false
        ))
        precondition(!DealConversationRealtimeRefreshPolicy.shouldFlushPendingRefresh(
            isPending: false, isSceneActive: true, isCancelled: false,
            isLoading: false, isLoadingMore: false, isSending: false
        ), "No invalidation should mean no background refresh")
        precondition(!DealConversationRealtimeRefreshPolicy.shouldFlushPendingRefresh(
            isPending: true, isSceneActive: true, isCancelled: false,
            isLoading: false, isLoadingMore: false, isSending: true
        ), "An invalidation arriving during send must wait for send completion")
        precondition(DealConversationRealtimeRefreshPolicy.shouldFlushPendingRefresh(
            isPending: true, isSceneActive: true, isCancelled: false,
            isLoading: false, isLoadingMore: false, isSending: false
        ), "A deferred invalidation must become flushable after send completion")
        precondition(!DealConversationRealtimeRefreshPolicy.shouldFlushPendingRefresh(
            isPending: true, isSceneActive: true, isCancelled: false,
            isLoading: false, isLoadingMore: true, isSending: false
        ), "An invalidation during history paging must wait for paging to finish")
        precondition(!DealConversationRealtimeRefreshPolicy.shouldFlushPendingRefresh(
            isPending: true, isSceneActive: true, isCancelled: false,
            isLoading: true, isLoadingMore: false, isSending: false
        ), "An invalidation during initial load must wait for the load to finish")
        precondition(DealConversationRealtimeRefreshPolicy.invalidationDebounceNanoseconds == 300_000_000)
        precondition(DealConversationRealtimeRefreshPolicy.reconnectIntervalNanoseconds == 15_000_000_000)

        let dealID = UUID(uuidString: "A1111111-1111-4111-8111-111111111111")!
        let otherDealID = UUID(uuidString: "B1111111-1111-4111-8111-111111111111")!
        let ownerID = UUID(uuidString: "C1111111-1111-4111-8111-111111111111")!
        precondition(DealMessageRealtimeContract.event == "deal_messages_changed")
        precondition(DealMessageRealtimeContract.topic(dealID: dealID) ==
                     "deal:a1111111-1111-4111-8111-111111111111:messages")
        precondition(DealConversationRealtimeRefreshPolicy.matchesScope(
            expectedDealID: dealID, activeDealID: dealID,
            expectedOwnerID: ownerID, loadedOwnerID: ownerID
        ))
        precondition(!DealConversationRealtimeRefreshPolicy.matchesScope(
            expectedDealID: dealID, activeDealID: otherDealID,
            expectedOwnerID: ownerID, loadedOwnerID: ownerID
        ))

        precondition(CampaignRoomMessageRealtimeContract.event ==
                     "campaign_room_messages_changed")
        let campaignID = UUID(uuidString: "D1111111-1111-4111-8111-111111111111")!
        precondition(CampaignRoomMessageRealtimeContract.topic(
            campaignID: campaignID, channel: .main
        ) == "campaign:d1111111-1111-4111-8111-111111111111:channel:main:messages")
        precondition(CampaignRoomMessageRealtimeContract.topic(
            campaignID: campaignID, channel: .announcement
        ) == "campaign:d1111111-1111-4111-8111-111111111111:channel:announcement:messages")

        print("Deal conversation Realtime refresh policy tests passed.")
    }

    @MainActor private static func catchUpAcrossPages() async throws {
        let server = (1...85).reversed().map { index in
            DealMessage(
                message_id: UUID(uuidString: String(format: "00000000-0000-4000-8000-%012d", index))!,
                body: "Message \(index)", sent_at: "2026-11-27T10:30:12.123456+00:00",
                sender_role: .brand, sent_by_me: false
            )
        }
        func cursor(for message: DealMessage) -> DealMessageCursor {
            DealMessageCursor(sentAt: message.sent_at, messageID: message.id)
        }
        let loaded = DealMessagePage(messages: Array(server[45..<75]), nextCursor: cursor(for: server[74]))
        let loadedIDs = Set(loaded.messages.map(\.id))
        var requestedCursors: [DealMessageCursor?] = []
        let latest = try await DealMessageHistoryRefresh.latestPages(overlapping: loadedIDs) { before in
            requestedCursors.append(before)
            let start = before.flatMap { value in server.firstIndex { $0.id == value.messageID } }.map { $0 + 1 } ?? 0
            let messages = Array(server.dropFirst(start).prefix(20))
            return DealMessagePage(messages: messages, nextCursor: messages.last.map(cursor(for:)))
        }
        precondition(requestedCursors == [nil, cursor(for: server[19]), cursor(for: server[39])])
        let merged = DealMessageHistoryRefresh.merging(latest, with: loaded)
        precondition(merged.messages.map(\.id) == Array(server.prefix(75)).map(\.id))
        precondition(merged.nextCursor == loaded.nextCursor)

        let afterOneSend = try await DealMessageHistoryRefresh.latestPages(overlapping: loadedIDs) { before in
            precondition(before == nil, "A normally overlapping page should not fetch older history.")
            return DealMessagePage(messages: Array(server[44..<64]), nextCursor: cursor(for: server[63]))
        }
        precondition(DealMessageHistoryRefresh.merging(afterOneSend, with: loaded).messages.map(\.id) ==
            Array(server[44..<75]).map(\.id))

        let exhausted = DealMessagePage(messages: Array(server.prefix(1)), nextCursor: nil)
        precondition(DealMessageHistoryRefresh.merging(exhausted, with: loaded).messages.map(\.id) == [server[0].id])

        let first = DealMessagePage(messages: Array(server.prefix(20)), nextCursor: cursor(for: server[19]))
        do {
            _ = try await DealMessageHistoryRefresh.latestPages(overlapping: loadedIDs) { _ in first }
            preconditionFailure("A repeated page must fail the catch-up instead of publishing a gapped transcript.")
        } catch DealMessagesError.mismatchedResult {
            // The caller retains its last complete snapshot on this error.
        }
    }
}
