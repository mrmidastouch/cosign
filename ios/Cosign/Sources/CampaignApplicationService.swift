import Foundation
import Supabase

enum CosignSocialPlatform: String, Codable {
    case tiktok
    case tiktokShop = "tiktok_shop"
    case instagram
    case facebook
    case youtube
}

enum CosignSocialConnectionState: String, Codable {
    case authorizationPending = "authorization_pending"
    case connected
    case syncPending = "sync_pending"
    case healthy
    case permissionLimited = "permission_limited"
    case disconnected
    case revoked
    case providerUnavailable = "provider_unavailable"
}

struct CreatorSocialConnection: Decodable {
    let id: UUID
    let creator_user_id: UUID
    let platform: CosignSocialPlatform
    let provider_account_id: String?
    let display_handle: String?
    let state: CosignSocialConnectionState
    let ownership_verified_at: String?
    let last_synced_at: String?
}

enum CosignApplicationState: String, Codable {
    case submitted
    case underReview = "under_review"
    case accepted
    case passed
    case withdrawnByCreator = "withdrawn_by_creator"
    case campaignClosed = "campaign_closed"
}

struct BrandApplication: Decodable {
    let id: UUID
    let campaign_id: UUID
    let campaign_version: Int
    let creator_profile_id: UUID
    let state: CosignApplicationState
    let pitch: String?
    let submitted_at: String
}

private struct ApplicationAccountSelection: Decodable {
    let connection_id: UUID
    let position: Int
}

struct SelectedApplicationAccount {
    let position: Int
    let connection: CreatorSocialConnection
}

enum CampaignApplicationError: Error {
    case selectedAccountUnavailable
}

private struct SubmitCampaignApplicationParameters: Encodable {
    let p_campaign_id: UUID
    let p_expected_published_version: Int
    let p_selected_connection_ids: [UUID]
    let p_pitch: String?
    let p_request_id: UUID
}

private struct ApplicationReceiptParameters: Encodable {
    let p_campaign_id: UUID
    let p_campaign_version: Int
}

enum CampaignApplicationService {
    static func listCreatorConnections(
        creatorUserID: UUID
    ) async throws -> [CreatorSocialConnection] {
        try await CosignBackend.client
            .from("creator_social_connections")
            .select("id,creator_user_id,platform,provider_account_id,display_handle,state,ownership_verified_at,last_synced_at")
            .eq("creator_user_id", value: creatorUserID.uuidString)
            .order("created_at")
            .execute()
            .value
    }

    // requestID and all fields must stay unchanged on an unknown-result retry.
    // Only provider-verified records may be selected when the brief requires
    // a deal account; a typed handle is never treated as one.
    static func submit(
        campaignID: UUID,
        expectedPublishedVersion: Int,
        selectedConnectionIDs: [UUID],
        pitch: String?,
        requestID: UUID
    ) async throws -> UUID {
        try await CosignBackend.client
            .rpc("submit_campaign_application",
                 params: SubmitCampaignApplicationParameters(
                    p_campaign_id: campaignID,
                    p_expected_published_version: expectedPublishedVersion,
                    p_selected_connection_ids: selectedConnectionIDs,
                    p_pitch: pitch,
                    p_request_id: requestID
                 ))
            .execute()
            .value
    }

    // Own receipt only: the brand's review status is not a Creator Deals row.
    static func receipt(
        campaignID: UUID,
        campaignVersion: Int
    ) async throws -> UUID? {
        try await CosignBackend.client
            .rpc("get_application_receipt",
                 params: ApplicationReceiptParameters(
                    p_campaign_id: campaignID,
                    p_campaign_version: campaignVersion
                 ))
            .execute()
            .value
    }

    // RLS exposes the queue and selected account metadata only to active
    // members of the campaign's brand workspace.
    static func listBrandApplications(
        campaignID: UUID
    ) async throws -> [BrandApplication] {
        try await CosignBackend.client
            .from("campaign_applications")
            .select("id,campaign_id,campaign_version,creator_profile_id,state,pitch,submitted_at")
            .eq("campaign_id", value: campaignID.uuidString)
            .order("submitted_at", ascending: false)
            .execute()
            .value
    }

    static func loadSelectedAccounts(
        applicationID: UUID
    ) async throws -> [SelectedApplicationAccount] {
        let selections: [ApplicationAccountSelection] = try await CosignBackend.client
            .from("application_account_selections")
            .select("connection_id,position")
            .eq("application_id", value: applicationID.uuidString)
            .order("position")
            .execute()
            .value
        guard !selections.isEmpty else { return [] }
        let connections: [CreatorSocialConnection] = try await CosignBackend.client
            .from("creator_social_connections")
            .select("id,creator_user_id,platform,provider_account_id,display_handle,state,ownership_verified_at,last_synced_at")
            .in("id", values: selections.map { $0.connection_id.uuidString })
            .execute()
            .value
        let byID = Dictionary(uniqueKeysWithValues: connections.map { ($0.id, $0) })
        return try selections.map { selection in
            guard let connection = byID[selection.connection_id] else {
                throw CampaignApplicationError.selectedAccountUnavailable
            }
            return SelectedApplicationAccount(
                position: selection.position, connection: connection
            )
        }
    }
}
