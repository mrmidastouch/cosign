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

struct DealMessageCursor {
    let sentAt: String
    let messageID: UUID
}

struct DealMessagePage {
    let messages: [DealMessage]
    let nextCursor: DealMessageCursor?
}

struct DealMessageAttempt: Codable {
    let dealID: UUID
    let messageID: UUID
    let body: String
}

enum DealMessagesError: Error {
    case invalidPage
    case invalidMessage
    case mismatchedResult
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

private struct DealStageRow: Decodable {
    let stage: CosignDealStage
}

// Migration twenty-seven is local-only. Both RPCs recheck deal parties on
// every call and reveal no Brand staff ID in the message response.
enum DealMessagesService {
    static func list(
        dealID: UUID, before: DealMessageCursor? = nil, limit: Int = 20
    ) async throws -> DealMessagePage {
        guard (1...49).contains(limit) else { throw DealMessagesError.invalidPage }
        if let before, !validTimestamp(before.sentAt) {
            throw DealMessagesError.invalidPage
        }
        let rows: [DealMessage] = try await CosignBackend.client
            .rpc("list_deal_private_messages", params: ListDealMessagesParameters(
                p_deal_id: dealID,
                p_before_at: before?.sentAt,
                p_before_id: before?.messageID,
                p_limit: limit + 1
            ))
            .execute()
            .value
        guard rows.count <= limit + 1, rows.allSatisfy({ row in
            !row.body.isEmpty && row.body.unicodeScalars.count <= 4000 &&
                validTimestamp(row.sent_at)
        }) else { throw DealMessagesError.mismatchedResult }
        let messages = Array(rows.prefix(limit))
        let next = rows.count > limit ? messages.last.map {
            DealMessageCursor(sentAt: $0.sent_at, messageID: $0.message_id)
        } : nil
        return DealMessagePage(messages: messages, nextCursor: next)
    }

    static func stage(dealID: UUID) async throws -> CosignDealStage {
        let row: DealStageRow = try await CosignBackend.client
            .from("deals")
            .select("stage")
            .eq("id", value: dealID.uuidString)
            .single()
            .execute()
            .value
        return row.stage
    }

    static func send(_ attempt: DealMessageAttempt) async throws -> UUID {
        let trimmed = attempt.body.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, attempt.body == trimmed,
              attempt.body.unicodeScalars.count <= 4000 else {
            throw DealMessagesError.invalidMessage
        }
        let confirmedID: UUID = try await CosignBackend.client
            .rpc("send_deal_private_message", params: SendDealMessageParameters(
                p_deal_id: attempt.dealID,
                p_message_id: attempt.messageID,
                p_body: attempt.body
            ))
            .execute()
            .value
        guard confirmedID == attempt.messageID else {
            throw DealMessagesError.mismatchedResult
        }
        return confirmedID
    }

    private static func validTimestamp(_ value: String) -> Bool {
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return fractional.date(from: value) != nil ||
            ISO8601DateFormatter().date(from: value) != nil
    }
}
