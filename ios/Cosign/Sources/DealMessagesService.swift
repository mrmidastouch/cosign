import Foundation
import Supabase

enum DealMessageSenderRole: String, Decodable {
    case creator
    case brand
}

struct DealMessage: Decodable, Identifiable {
    let message_id: UUID
    let body: String
    let sent_at: String
    let sender_role: DealMessageSenderRole
    let sent_by_me: Bool

    var id: UUID { message_id }
}

struct DealMessageCursor: Hashable {
    let sentAt: String
    let messageID: UUID
}

struct DealMessagePage {
    let messages: [DealMessage]
    let nextCursor: DealMessageCursor?
}

enum ConversationHistoryRefresh {
    @MainActor static func latestPages<Message: Identifiable, Cursor: Hashable>(
        overlapping loadedIDs: Set<Message.ID>,
        invalidPage: Error,
        fetchPage: @MainActor (Cursor?) async throws -> (messages: [Message], nextCursor: Cursor?)
    ) async throws -> (messages: [Message], nextCursor: Cursor?) {
        try Task.checkCancellation()
        let first = try await fetchPage(nil)
        var messages = first.messages
        var cursor = first.nextCursor
        var seen = Set(messages.map(\.id))
        var visitedCursors = Set<Cursor>()
        guard seen.count == messages.count, cursor == nil || !messages.isEmpty else { throw invalidPage }

        while !loadedIDs.isEmpty, let before = cursor, loadedIDs.isDisjoint(with: seen) {
            try Task.checkCancellation()
            visitedCursors.insert(before)
            let page = try await fetchPage(before)
            guard page.nextCursor.map({ !visitedCursors.contains($0) }) ?? true,
                  page.nextCursor == nil || !page.messages.isEmpty,
                  page.messages.allSatisfy({ seen.insert($0.id).inserted }) else {
                throw invalidPage
            }
            messages.append(contentsOf: page.messages)
            cursor = page.nextCursor
        }
        try Task.checkCancellation()
        return (messages, cursor)
    }

    static func merging<Message: Identifiable, Cursor>(
        _ latest: (messages: [Message], nextCursor: Cursor?),
        with loaded: (messages: [Message], nextCursor: Cursor?)
    ) -> (messages: [Message], nextCursor: Cursor?) {
        guard latest.nextCursor != nil else { return latest }
        let latestIDs = Set(latest.messages.map(\.id))
        guard let overlap = loaded.messages.lastIndex(where: { latestIDs.contains($0.id) }) else {
            return latest
        }
        let older = loaded.messages.dropFirst(overlap + 1)
        guard !older.isEmpty else { return latest }
        return (latest.messages + older, loaded.nextCursor)
    }
}

enum DealMessageHistoryRefresh {
    @MainActor static func latestPages(
        overlapping loadedIDs: Set<UUID>,
        fetchPage: @MainActor (DealMessageCursor?) async throws -> DealMessagePage
    ) async throws -> DealMessagePage {
        let latest = try await ConversationHistoryRefresh.latestPages(
            overlapping: loadedIDs, invalidPage: DealMessagesError.mismatchedResult
        ) { before in
            let page = try await fetchPage(before)
            return (page.messages, page.nextCursor)
        }
        return DealMessagePage(messages: latest.messages, nextCursor: latest.nextCursor)
    }

    static func merging(_ latest: DealMessagePage, with loaded: DealMessagePage) -> DealMessagePage {
        let page = ConversationHistoryRefresh.merging(
            (latest.messages, latest.nextCursor), with: (loaded.messages, loaded.nextCursor)
        )
        return DealMessagePage(messages: page.messages, nextCursor: page.nextCursor)
    }
}

struct DealMessageAttempt: Codable, Equatable {
    let dealID: UUID
    let messageID: UUID
    let body: String

    func matchesDraft(_ draft: String) -> Bool {
        draft.trimmingCharacters(in: .whitespacesAndNewlines).utf8.elementsEqual(body.utf8)
    }
}

enum DealMessagesError: Error {
    case invalidPage
    case invalidMessage
    case mismatchedResult
    case ownerChanged
}

enum DealMessageRetryPolicy {
    static func mayFallbackToPinnedSend(
        ownerIsCurrent: Bool,
        dealIsCurrent: Bool,
        authorizationWasRejected: Bool,
        recoveryStateWasInvalid: Bool
    ) -> Bool {
        ownerIsCurrent && dealIsCurrent &&
            !authorizationWasRejected && !recoveryStateWasInvalid
    }
}

private struct ListDealMessagesParameters: Encodable {
    let p_deal_id: UUID
    let p_before_at: String?
    let p_before_id: UUID?
    let p_limit: Int
}

private struct SendDealMessageParameters: Encodable {
    let p_deal_id: UUID
    let p_message_id: UUID
    let p_body: String
}

private struct DealSendReceiptParameters: Encodable {
    let p_deal_id: UUID
    let p_message_id: UUID
}

private struct DealSendReceiptRow: Decodable {
    let message_id: UUID
    let body: String
}

enum DealSendConfirmation {
    case committed, conflicting, missing
}

private struct DealStageRow: Decodable {
    let stage: CosignDealStage
}

// Migration twenty-seven is hosted. Both RPCs recheck deal parties on
// every call and reveal no Brand staff ID in the message response.
enum DealMessagesService {
    private struct OwnerRequestContext {
        let authClient: SupabaseClient
        let requestClient: SupabaseClient
        let ownerID: UUID
    }

    @MainActor static func latestPages(
        dealID: UUID, expectedOwnerID: UUID, overlapping loadedIDs: Set<UUID>
    ) async throws -> DealMessagePage {
        try await DealMessageHistoryRefresh.latestPages(overlapping: loadedIDs) { before in
            try await list(dealID: dealID, expectedOwnerID: expectedOwnerID, before: before)
        }
    }

    static func list(
        dealID: UUID, expectedOwnerID: UUID,
        before: DealMessageCursor? = nil, limit: Int = 20
    ) async throws -> DealMessagePage {
        guard (1...49).contains(limit) else { throw DealMessagesError.invalidPage }
        if let before, !validTimestamp(before.sentAt) {
            throw DealMessagesError.invalidPage
        }
        let context = try await ownerRequestContext(expectedOwnerID: expectedOwnerID)
        let rows: [DealMessage] = try await context.requestClient
            .rpc("list_deal_private_messages", params: ListDealMessagesParameters(
                p_deal_id: dealID,
                p_before_at: before?.sentAt,
                p_before_id: before?.messageID,
                p_limit: limit + 1
            ))
            .execute()
            .value
        try verifyOwner(context, expectedOwnerID: expectedOwnerID)
        guard rows.count <= limit + 1, rows.allSatisfy({ row in
            !row.body.isEmpty && row.body.unicodeScalars.count <= 4000 &&
                validTimestamp(row.sent_at)
        }), Set(rows.map(\.message_id)).count == rows.count else {
            throw DealMessagesError.mismatchedResult
        }
        let messages = Array(rows.prefix(limit))
        let next = rows.count > limit ? messages.last.map {
            DealMessageCursor(sentAt: $0.sent_at, messageID: $0.message_id)
        } : nil
        return DealMessagePage(messages: messages, nextCursor: next)
    }

    static func stage(dealID: UUID, expectedOwnerID: UUID) async throws -> CosignDealStage {
        let context = try await ownerRequestContext(expectedOwnerID: expectedOwnerID)
        let row: DealStageRow = try await context.requestClient
            .from("deals")
            .select("stage")
            .eq("id", value: dealID.uuidString)
            .single()
            .execute()
            .value
        try verifyOwner(context, expectedOwnerID: expectedOwnerID)
        return row.stage
    }

    static func confirmation(
        for attempt: DealMessageAttempt, expectedOwnerID: UUID, page: DealMessagePage? = nil
    ) async throws -> DealSendConfirmation {
        if let existing = page?.messages.first(where: { $0.message_id == attempt.messageID }) {
            return existing.sent_by_me && existing.body.utf8.elementsEqual(attempt.body.utf8)
                ? .committed : .conflicting
        }
        let context = try await ownerRequestContext(expectedOwnerID: expectedOwnerID)
        let rows: [DealSendReceiptRow]
        do {
            rows = try await context.requestClient
                .rpc("get_my_deal_private_send_receipt", params: DealSendReceiptParameters(
                    p_deal_id: attempt.dealID, p_message_id: attempt.messageID
                ))
                .execute()
                .value
        } catch let error as PostgrestError where error.code == "PGRST202" {
            try verifyOwner(context, expectedOwnerID: expectedOwnerID)
            // Older backends can still confirm a send from the newest page.
            if page != nil { return .missing }
            let recent = try await list(dealID: attempt.dealID, expectedOwnerID: expectedOwnerID)
            guard let existing = recent.messages.first(where: { $0.message_id == attempt.messageID })
                else { return .missing }
            return existing.sent_by_me && existing.body.utf8.elementsEqual(attempt.body.utf8)
                ? .committed : .conflicting
        }
        try verifyOwner(context, expectedOwnerID: expectedOwnerID)
        guard rows.count <= 1 else { throw DealMessagesError.mismatchedResult }
        guard let row = rows.first else { return .missing }
        guard row.message_id == attempt.messageID else { throw DealMessagesError.mismatchedResult }
        return row.body.utf8.elementsEqual(attempt.body.utf8) ? .committed : .conflicting
    }

    static func send(
        _ attempt: DealMessageAttempt, expectedOwnerID: UUID
    ) async throws -> UUID {
        let trimmed = attempt.body.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, attempt.body == trimmed,
              attempt.body.unicodeScalars.count <= 4000 else {
            throw DealMessagesError.invalidMessage
        }
        let context = try await ownerRequestContext(expectedOwnerID: expectedOwnerID)
        let confirmedID: UUID = try await context.requestClient
            .rpc("send_deal_private_message", params: SendDealMessageParameters(
                p_deal_id: attempt.dealID,
                p_message_id: attempt.messageID,
                p_body: attempt.body
            ))
            .execute()
            .value
        try verifyOwner(context, expectedOwnerID: expectedOwnerID)
        guard confirmedID == attempt.messageID else {
            throw DealMessagesError.mismatchedResult
        }
        return confirmedID
    }

    private static func ownerRequestContext(
        expectedOwnerID: UUID
    ) async throws -> OwnerRequestContext {
        let authClient = try CosignBackend.client
        let session = try await authClient.auth.session
        guard session.user.id == expectedOwnerID else {
            throw DealMessagesError.ownerChanged
        }
        let requestClient = try CosignBackend.client(accessToken: session.accessToken)
        let context = OwnerRequestContext(
            authClient: authClient, requestClient: requestClient, ownerID: session.user.id
        )
        try verifyOwner(context, expectedOwnerID: expectedOwnerID)
        return context
    }

    private static func verifyOwner(
        _ context: OwnerRequestContext, expectedOwnerID: UUID
    ) throws {
        // Each query/RPC uses a client pinned to this session's bearer token,
        // and the server enforces deal-party access. Recheck the local session
        // identity after the request without adding another Auth `/user` call.
        let activeOwnerID = context.authClient.auth.currentSession?.user.id
        guard context.ownerID == expectedOwnerID,
              activeOwnerID == expectedOwnerID else {
            throw DealMessagesError.ownerChanged
        }
    }

    static func dateLabel(_ value: String) -> String {
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let date = fractional.date(from: value) ??
            ISO8601DateFormatter().date(from: value)
        return date?.formatted(date: .abbreviated, time: .shortened) ?? value
    }

    private static func validTimestamp(_ value: String) -> Bool {
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return fractional.date(from: value) != nil ||
            ISO8601DateFormatter().date(from: value) != nil
    }
}
