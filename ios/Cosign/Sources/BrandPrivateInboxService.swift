import Foundation
import Supabase

struct BrandPrivateInboxRow: Decodable, Identifiable {
    let deal_id: UUID
    let campaign_id: UUID
    let campaign_version: Int
    let campaign_type: CosignCampaignType
    let campaign_title: String?
    let creator_profile_id: UUID
    let creator_handle: String
    let creator_display_name: String
    let deal_stage: CosignDealStage
    let deal_origin: CosignDealOrigin
    let accepted_at: String
    let activity_at: String
    let last_message_at: String?
    let last_message_preview: String?
    let last_message_sender_role: DealMessageSenderRole?

    var id: UUID { deal_id }
}

struct BrandInboxCursor {
    let activityAt: String
    let dealID: UUID
}

struct BrandInboxPage {
    let conversations: [BrandPrivateInboxRow]
    let nextCursor: BrandInboxCursor?
}

enum BrandPrivateInboxError: Error {
    case invalidPage
    case mismatchedResult
}

private struct BrandInboxParameters: Encodable {
    let p_workspace_id: UUID
    let p_before_at: String?
    let p_before_id: UUID?
    let p_limit: Int
}

// Migration twenty-eight is local-only. The server verifies current active
// Brand membership and returns accepted private deal threads, not rooms.
enum BrandPrivateInboxService {
    static func list(
        workspaceID: UUID, before: BrandInboxCursor? = nil,
        limit: Int = 20
    ) async throws -> BrandInboxPage {
        guard (1...49).contains(limit) else {
            throw BrandPrivateInboxError.invalidPage
        }
        if let before, !validTimestamp(before.activityAt) {
            throw BrandPrivateInboxError.invalidPage
        }
        let rows: [BrandPrivateInboxRow] = try await CosignBackend.client
            .rpc("list_brand_private_inbox", params: BrandInboxParameters(
                p_workspace_id: workspaceID,
                p_before_at: before?.activityAt,
                p_before_id: before?.dealID,
                p_limit: limit + 1
            ))
            .execute()
            .value
        guard rows.count <= limit + 1, rows.allSatisfy({ row in
            row.campaign_version > 0 && validTimestamp(row.accepted_at) &&
                validTimestamp(row.activity_at) &&
                (row.last_message_at.map(validTimestamp) ?? true) &&
                (row.last_message_preview.map {
                    $0.unicodeScalars.count <= 160
                } ?? true)
        }) else { throw BrandPrivateInboxError.mismatchedResult }
        let conversations = Array(rows.prefix(limit))
        let next = rows.count > limit ? conversations.last.map {
            BrandInboxCursor(activityAt: $0.activity_at, dealID: $0.deal_id)
        } : nil
        return BrandInboxPage(conversations: conversations, nextCursor: next)
    }

    private static func validTimestamp(_ value: String) -> Bool {
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return fractional.date(from: value) != nil ||
            ISO8601DateFormatter().date(from: value) != nil
    }
}
