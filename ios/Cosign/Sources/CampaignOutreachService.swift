import Foundation
import Supabase

struct CampaignOutreachAttempt: Codable {
    let workspaceID: UUID
    let campaignID: UUID
    let campaignVersion: Int
    let creatorProfileID: UUID
    let requestID: UUID
    let messageID: UUID
    let message: String
}

enum CampaignOutreachError: Error {
    case invalidRequest
    case mismatchedResult
}

private struct SendCampaignOutreachParameters: Encodable {
    let p_workspace_id: UUID
    let p_campaign_id: UUID
    let p_expected_version: Int
    let p_creator_profile_id: UUID
    let p_request_id: UUID
    let p_message_id: UUID
    let p_message: String
}

// Migration thirty-seven is local-only. The server rechecks membership,
// published campaign version, Creator status, idempotency, and deal origin.
enum CampaignOutreachService {
    static func publicCampaigns(workspaceID: UUID) async throws -> [BrandCampaignSummary] {
        let page = try await BrandCampaignSummariesService.list(
            workspaceID: workspaceID, limit: 50
        )
        return page.campaigns.filter { campaign in
            campaign.visibility == .public && campaign.campaign_state == .published
                && campaign.published_version != nil
        }
    }

    static func send(_ attempt: CampaignOutreachAttempt) async throws -> UUID {
        let trimmed = attempt.message.trimmingCharacters(in: .whitespacesAndNewlines)
        guard attempt.campaignVersion > 0, !trimmed.isEmpty,
              trimmed == attempt.message,
              attempt.message.unicodeScalars.count <= 4000 else {
            throw CampaignOutreachError.invalidRequest
        }
        let confirmedID: UUID = try await CosignBackend.client
            .rpc("send_campaign_outreach_offer", params: SendCampaignOutreachParameters(
                p_workspace_id: attempt.workspaceID,
                p_campaign_id: attempt.campaignID,
                p_expected_version: attempt.campaignVersion,
                p_creator_profile_id: attempt.creatorProfileID,
                p_request_id: attempt.requestID,
                p_message_id: attempt.messageID,
                p_message: attempt.message
            ))
            .execute()
            .value
        guard confirmedID != UUID.zero else {
            throw CampaignOutreachError.mismatchedResult
        }
        return confirmedID
    }
}

private extension UUID {
    static let zero = UUID(uuidString: "00000000-0000-0000-0000-000000000000")!
}
