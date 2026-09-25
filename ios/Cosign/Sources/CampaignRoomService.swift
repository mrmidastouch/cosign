import Foundation
import Supabase

enum CampaignRoomChannel: String, Codable {
    case announcement
    case main
}

struct CampaignRoomCursor {
    let sentAt: String
    let messageID: UUID
}

struct CampaignRoomPage {
    let messages: [DealMessage]
    let nextCursor: CampaignRoomCursor?
}

struct CampaignRoomAttempt: Codable {
    let campaignID: UUID
    let messageID: UUID
    let channel: CampaignRoomChannel
    let body: String
}

struct CampaignRoomContext {
    let title: String?
    let brief: String?
    let requirements: String?
    let deliverablesSummary: String?
    let rightsSummary: String?
    let accountRequirements: String?
    let dueAt: String?
    let archived: Bool
}

enum CampaignRoomError: Error {
    case invalidPage
    case invalidMessage
    case unavailable
    case mismatchedResult
}

private struct ListCampaignRoomParameters: Encodable {
    let p_campaign_id: UUID
    let p_channel: CampaignRoomChannel
    let p_before_at: String?
    let p_before_id: UUID?
    let p_limit: Int
}

private struct SendCampaignRoomParameters: Encodable {
    let p_campaign_id: UUID
    let p_message_id: UUID
    let p_channel: CampaignRoomChannel
    let p_body: String
}

private struct CampaignRoomContextParameters: Encodable {
    let p_campaign_id: UUID
}

private struct CampaignRoomContextRow: Decodable {
    let campaign_id: UUID
    let campaign_type: CosignCampaignType
    let title: String?
    let brief: String?
    let requirements: String?
    let deliverables_summary: String?
    let rights_summary: String?
    let account_requirements: String?
    let due_at: String?
    let archived: Bool
}

private struct CreatorRoomDealRow: Decodable {
    let campaign_id: UUID
    let creator_user_id: UUID
    let stage: CosignDealStage
}

// Migration twenty-nine is local-only. Both RPCs check current membership;
// the client receives speaker role without another user's private ID.
enum CampaignRoomService {
    static func brandContext(
        campaignID: UUID, workspaceID: UUID
    ) async throws -> CampaignRoomContext {
        let campaign: CampaignRecord = try await CosignBackend.client
            .from("campaigns")
            .select("id,brand_workspace_id,kind,visibility,state,application_intake,latest_version,published_version")
            .eq("id", value: campaignID.uuidString)
            .single()
            .execute()
            .value
        guard campaign.brand_workspace_id == workspaceID else {
            throw CampaignRoomError.unavailable
        }
        let versionNumber = campaign.published_version ?? campaign.latest_version
        let version: CampaignVersionRecord = try await CosignBackend.client
            .from("campaign_versions")
            .select("campaign_id,version,kind,title,brief,requirements,deliverables_summary,rights_summary,account_requirements,flat_pay_minor,currency_code,commission_terms,product_terms,reimbursement_terms,due_at")
            .eq("campaign_id", value: campaignID.uuidString)
            .eq("version", value: String(versionNumber))
            .single()
            .execute()
            .value
        guard version.campaign_id == campaignID && version.version == versionNumber else {
            throw CampaignRoomError.mismatchedResult
        }
        return CampaignRoomContext(
            title: version.title, brief: version.brief,
            requirements: version.requirements,
            deliverablesSummary: version.deliverables_summary,
            rightsSummary: version.rights_summary,
            accountRequirements: version.account_requirements,
            dueAt: version.due_at,
            archived: campaign.state == "archived" || campaign.state == "removed"
        )
    }

    static func creatorContext(
        campaignID: UUID, dealID: UUID, userID: UUID
    ) async throws -> (CampaignRoomContext, CosignDealStage) {
        let deal: CreatorRoomDealRow = try await CosignBackend.client
            .from("deals")
            .select("campaign_id,creator_user_id,stage")
            .eq("id", value: dealID.uuidString)
            .single()
            .execute()
            .value
        guard deal.campaign_id == campaignID,
              deal.creator_user_id == userID else {
            throw CampaignRoomError.unavailable
        }
        let rows: [CampaignRoomContextRow] = try await CosignBackend.client
            .rpc("get_campaign_room_context", params:
                CampaignRoomContextParameters(p_campaign_id: campaignID))
            .execute()
            .value
        guard rows.count == 1, let row = rows.first,
              row.campaign_id == campaignID else {
            throw CampaignRoomError.mismatchedResult
        }
        return (
            CampaignRoomContext(
                title: row.title, brief: row.brief,
                requirements: row.requirements,
                deliverablesSummary: row.deliverables_summary,
                rightsSummary: row.rights_summary,
                accountRequirements: row.account_requirements,
                dueAt: row.due_at, archived: row.archived
            ),
            deal.stage
        )
    }

    static func list(
        campaignID: UUID, channel: CampaignRoomChannel,
        before: CampaignRoomCursor? = nil, limit: Int = 20
    ) async throws -> CampaignRoomPage {
        guard (1...49).contains(limit) else { throw CampaignRoomError.invalidPage }
        if let before, !validTimestamp(before.sentAt) {
            throw CampaignRoomError.invalidPage
        }
        let rows: [DealMessage] = try await CosignBackend.client
            .rpc("list_campaign_room_messages", params: ListCampaignRoomParameters(
                p_campaign_id: campaignID,
                p_channel: channel,
                p_before_at: before?.sentAt,
                p_before_id: before?.messageID,
                p_limit: limit + 1
            ))
            .execute()
            .value
        guard rows.count <= limit + 1, rows.allSatisfy({ row in
            !row.body.isEmpty && row.body.unicodeScalars.count <= 4000 &&
                validTimestamp(row.sent_at)
        }) else { throw CampaignRoomError.mismatchedResult }
        let messages = Array(rows.prefix(limit))
        let next = rows.count > limit ? messages.last.map {
            CampaignRoomCursor(sentAt: $0.sent_at, messageID: $0.message_id)
        } : nil
        return CampaignRoomPage(messages: messages, nextCursor: next)
    }

    static func send(_ attempt: CampaignRoomAttempt) async throws -> UUID {
        let trimmed = attempt.body.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, attempt.body == trimmed,
              attempt.body.unicodeScalars.count <= 4000 else {
            throw CampaignRoomError.invalidMessage
        }
        let confirmedID: UUID = try await CosignBackend.client
            .rpc("send_campaign_room_message", params: SendCampaignRoomParameters(
                p_campaign_id: attempt.campaignID,
                p_message_id: attempt.messageID,
                p_channel: attempt.channel,
                p_body: attempt.body
            ))
            .execute()
            .value
        guard confirmedID == attempt.messageID else {
            throw CampaignRoomError.mismatchedResult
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
