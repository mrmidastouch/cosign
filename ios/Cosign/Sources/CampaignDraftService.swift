import Foundation
import Supabase

enum CosignCampaignType: String, Codable {
    case tiktokShop = "tiktok_shop"
    case ugc
    case metaAds = "meta_ads"
}

enum CosignCampaignVisibility: String, Codable {
    case `public`
    case inviteOnly = "invite_only"
}

private struct CreateCampaignDraftParameters: Encodable {
    let p_workspace_id: UUID
    let p_kind: CosignCampaignType
    let p_visibility: CosignCampaignVisibility
    let p_request_id: UUID
}

enum CampaignDraftService {
    // The caller owns requestID and reuses it after an unknown result. The
    // server returns the same campaign UUID instead of creating a duplicate.
    static func create(
        workspaceID: UUID,
        kind: CosignCampaignType,
        visibility: CosignCampaignVisibility,
        requestID: UUID
    ) async throws -> UUID {
        try await CosignBackend.client
            .rpc("create_campaign_draft", params: CreateCampaignDraftParameters(
                p_workspace_id: workspaceID,
                p_kind: kind,
                p_visibility: visibility,
                p_request_id: requestID
            ))
            .execute()
            .value
    }
}
