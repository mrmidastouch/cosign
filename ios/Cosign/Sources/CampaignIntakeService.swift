import Foundation
import Supabase

private struct SetCampaignIntakeParameters: Encodable {
    let p_campaign_id: UUID
    let p_expected_published_version: Int
    let p_expected_intake: CosignApplicationIntake
    let p_next_intake: CosignApplicationIntake
    let p_request_id: UUID
}

struct CampaignIntakeStatus: Decodable {
    let state: String
    let published_version: Int?
    let application_intake: CosignApplicationIntake
}

enum CampaignIntakeError: Error {
    case unexpectedServerState
}

enum CampaignIntakeService {
    static func read(campaignID: UUID) async throws -> CampaignIntakeStatus? {
        try await CosignBackend.client
            .from("campaigns")
            .select("state,published_version,application_intake")
            .eq("id", value: campaignID.uuidString)
            .maybeSingle()
            .execute()
            .value
    }

    // The caller retains requestID for an exact retry after an unknown result.
    // The server checks the current published version and intake state.
    static func pause(
        campaignID: UUID,
        expectedPublishedVersion: Int,
        requestID: UUID
    ) async throws -> CosignApplicationIntake {
        try await set(
            campaignID: campaignID,
            expectedPublishedVersion: expectedPublishedVersion,
            expected: .open,
            next: .paused,
            requestID: requestID
        )
    }

    static func resume(
        campaignID: UUID,
        expectedPublishedVersion: Int,
        requestID: UUID
    ) async throws -> CosignApplicationIntake {
        try await set(
            campaignID: campaignID,
            expectedPublishedVersion: expectedPublishedVersion,
            expected: .paused,
            next: .open,
            requestID: requestID
        )
    }

    private static func set(
        campaignID: UUID,
        expectedPublishedVersion: Int,
        expected: CosignApplicationIntake,
        next: CosignApplicationIntake,
        requestID: UUID
    ) async throws -> CosignApplicationIntake {
        let result: CosignApplicationIntake = try await CosignBackend.client
            .rpc("set_campaign_application_intake", params: SetCampaignIntakeParameters(
                p_campaign_id: campaignID,
                p_expected_published_version: expectedPublishedVersion,
                p_expected_intake: expected,
                p_next_intake: next,
                p_request_id: requestID
            ))
            .execute()
            .value
        guard result == next else { throw CampaignIntakeError.unexpectedServerState }
        return result
    }
}
