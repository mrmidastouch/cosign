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

enum CampaignIntakeError: LocalizedError {
    case invalidPublishedVersion
    case unexpectedServerState
    case ownerChanged

    var errorDescription: String? {
        switch self {
        case .invalidPublishedVersion: "This campaign has no current published version. Reload before changing applications."
        case .unexpectedServerState: "The server returned an unexpected application status. Reload current intake before retrying."
        case .ownerChanged: "Sign in with the Brand account that started this intake change to retry it."
        }
    }
}

enum CampaignIntakeMutationOwnerPolicy {
    static func mayDispatch(expectedActorID: UUID, activeActorID: UUID?) -> Bool {
        expectedActorID == activeActorID
    }
}

enum CampaignIntakeReceiptPresentation {
    static func message(version: Int, currentVersion: Int, state: String, intake: CosignApplicationIntake?) -> String {
        let confirmed = "The intake change for version \(version) was confirmed."
        if state == "paused" { return "\(confirmed) The listing is now paused." }
        guard state == "published" else { return "\(confirmed) This listing has ended." }
        switch intake {
        case .open: return "\(confirmed) Version \(currentVersion) is accepting applications."
        case .paused: return "\(confirmed) Applications are paused for version \(currentVersion)."
        case .closed: return "\(confirmed) Applications are closed for version \(currentVersion)."
        case nil: return confirmed
        }
    }
}

enum CampaignIntakeService {
    static func read(
        campaignID: UUID,
        expectedActorID: UUID
    ) async throws -> CampaignIntakeStatus? {
        let authClient = try CosignBackend.client
        let session = try await authClient.auth.session
        guard CampaignIntakeMutationOwnerPolicy.mayDispatch(
            expectedActorID: expectedActorID, activeActorID: session.user.id
        ) else {
            throw CampaignIntakeError.ownerChanged
        }
        let requestClient = try CosignBackend.client(accessToken: session.accessToken)
        let activeOwnerID = authClient.auth.currentSession?.user.id
        guard CampaignIntakeMutationOwnerPolicy.mayDispatch(
            expectedActorID: expectedActorID, activeActorID: activeOwnerID
        ), activeOwnerID == session.user.id else {
            throw CampaignIntakeError.ownerChanged
        }
        let result: CampaignIntakeStatus? = try await requestClient
            .from("campaigns")
            .select("state,published_version,application_intake")
            .eq("id", value: campaignID.uuidString)
            .maybeSingle()
            .execute()
            .value
        let completedOwnerID = authClient.auth.currentSession?.user.id
        guard CampaignIntakeMutationOwnerPolicy.mayDispatch(
            expectedActorID: expectedActorID, activeActorID: completedOwnerID
        ), completedOwnerID == session.user.id else {
            throw CampaignIntakeError.ownerChanged
        }
        return result
    }

    // The caller retains requestID for an exact retry after an unknown result.
    // The server checks the current published version and intake state.
    static func pause(
        campaignID: UUID,
        expectedPublishedVersion: Int,
        requestID: UUID,
        expectedActorID: UUID
    ) async throws -> CosignApplicationIntake {
        try await set(
            campaignID: campaignID,
            expectedPublishedVersion: expectedPublishedVersion,
            expected: .open,
            next: .paused,
            requestID: requestID,
            expectedActorID: expectedActorID
        )
    }

    static func resume(
        campaignID: UUID,
        expectedPublishedVersion: Int,
        requestID: UUID,
        expectedActorID: UUID
    ) async throws -> CosignApplicationIntake {
        try await set(
            campaignID: campaignID,
            expectedPublishedVersion: expectedPublishedVersion,
            expected: .paused,
            next: .open,
            requestID: requestID,
            expectedActorID: expectedActorID
        )
    }

    private static func set(
        campaignID: UUID,
        expectedPublishedVersion: Int,
        expected: CosignApplicationIntake,
        next: CosignApplicationIntake,
        requestID: UUID,
        expectedActorID: UUID
    ) async throws -> CosignApplicationIntake {
        guard expectedPublishedVersion > 0 else {
            throw CampaignIntakeError.invalidPublishedVersion
        }
        let authClient = try CosignBackend.client
        let session = try await authClient.auth.session
        guard CampaignIntakeMutationOwnerPolicy.mayDispatch(
            expectedActorID: expectedActorID, activeActorID: session.user.id
        ) else {
            throw CampaignIntakeError.ownerChanged
        }
        let requestClient = try CosignBackend.client(accessToken: session.accessToken)
        let activeOwnerID = authClient.auth.currentSession?.user.id
        guard CampaignIntakeMutationOwnerPolicy.mayDispatch(
            expectedActorID: expectedActorID, activeActorID: activeOwnerID
        ), activeOwnerID == session.user.id else {
            throw CampaignIntakeError.ownerChanged
        }
        let result: CosignApplicationIntake = try await requestClient
            .rpc("set_campaign_application_intake", params: SetCampaignIntakeParameters(
                p_campaign_id: campaignID,
                p_expected_published_version: expectedPublishedVersion,
                p_expected_intake: expected,
                p_next_intake: next,
                p_request_id: requestID
            ))
            .execute()
            .value
        let completedOwnerID = authClient.auth.currentSession?.user.id
        guard CampaignIntakeMutationOwnerPolicy.mayDispatch(
            expectedActorID: expectedActorID, activeActorID: completedOwnerID
        ), completedOwnerID == session.user.id else {
            throw CampaignIntakeError.ownerChanged
        }
        guard result == next else { throw CampaignIntakeError.unexpectedServerState }
        return result
    }
}
