import Foundation
import Supabase

private struct PublishPublicCampaignParameters: Encodable {
    let p_campaign_id: UUID
    let p_expected_version: Int
    let p_request_id: UUID
}

struct CampaignPublicationStatus: Decodable {
    let state: String
    let published_version: Int?
}

// Migration twenty-one is local-only. This service is called only from the
// unrouted Brand preview until the hosted schema and Auth path are verified.
enum CampaignPublicationService {
    static func publish(
        campaignID: UUID, expectedVersion: Int, requestID: UUID
    ) async throws -> Int {
        let result: Int = try await CosignBackend.client
            .rpc("publish_public_campaign", params: PublishPublicCampaignParameters(
                p_campaign_id: campaignID,
                p_expected_version: expectedVersion,
                p_request_id: requestID
            ))
            .execute()
            .value
        guard result == expectedVersion else {
            throw CampaignPublicationError.unexpectedVersion
        }
        return result
    }

    static func read(campaignID: UUID) async throws -> CampaignPublicationStatus? {
        try await CosignBackend.client
            .from("campaigns")
            .select("state,published_version")
            .eq("id", value: campaignID.uuidString)
            .maybeSingle()
            .execute()
            .value
    }
}

enum CampaignPublicationError: LocalizedError {
    case unexpectedVersion

    var errorDescription: String? {
        "Campaign publication returned an unexpected version."
    }
}
