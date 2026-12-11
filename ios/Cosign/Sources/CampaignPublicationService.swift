import Foundation
import Supabase

private struct PublishPublicCampaignParameters: Encodable {
    let p_campaign_id: UUID
    let p_expected_version: Int
    let p_request_id: UUID
}

enum CampaignPublicationOwnerPolicy {
    static func mayDispatch(expectedActorID: UUID, activeActorID: UUID?) -> Bool {
        expectedActorID == activeActorID
    }
}

// Publication and listing updates use owner-checked, versioned RPCs. The
// private RPC pins invite-only listings to closed application intake.
enum CampaignPublicationService {
    static func publish(
        campaignID: UUID, expectedActorID: UUID, expectedVersion: Int,
        requestID: UUID, inviteOnly: Bool = false
    ) async throws -> Int {
        guard expectedVersion > 0 else {
            throw CampaignPublicationError.invalidVersion
        }
        let (authClient, requestClient, sessionOwnerID) = try await ownerPinnedClients(
            expectedActorID: expectedActorID
        )
        let result: Int = try await requestClient
            .rpc(inviteOnly ? "publish_invite_only_campaign" : "publish_public_campaign",
                 params: PublishPublicCampaignParameters(
                p_campaign_id: campaignID,
                p_expected_version: expectedVersion,
                p_request_id: requestID
            ))
            .execute()
            .value
        try verifyOwner(
            expectedActorID: expectedActorID,
            sessionOwnerID: sessionOwnerID,
            authClient: authClient
        )
        guard result == expectedVersion else {
            throw CampaignPublicationError.unexpectedVersion
        }
        Task {
            await ProductAnalyticsService.record(
                .campaignPublished,
                at: .brandCampaignEditor,
                eventID: requestID,
                expectedActorID: expectedActorID
            )
        }
        return result
    }

    private static func ownerPinnedClients(
        expectedActorID: UUID
    ) async throws -> (auth: SupabaseClient, request: SupabaseClient, ownerID: UUID) {
        let authClient = try CosignBackend.client
        let session = try await authClient.auth.session
        guard CampaignPublicationOwnerPolicy.mayDispatch(
            expectedActorID: expectedActorID, activeActorID: session.user.id
        ) else {
            throw CampaignPublicationError.ownerChanged
        }
        let requestClient = try CosignBackend.client(accessToken: session.accessToken)
        let activeOwnerID = authClient.auth.currentSession?.user.id
        guard CampaignPublicationOwnerPolicy.mayDispatch(
            expectedActorID: expectedActorID, activeActorID: activeOwnerID
        ), activeOwnerID == session.user.id else {
            throw CampaignPublicationError.ownerChanged
        }
        return (authClient, requestClient, session.user.id)
    }

    private static func verifyOwner(
        expectedActorID: UUID,
        sessionOwnerID: UUID,
        authClient: SupabaseClient
    ) throws {
        let activeOwnerID = authClient.auth.currentSession?.user.id
        guard CampaignPublicationOwnerPolicy.mayDispatch(
            expectedActorID: expectedActorID, activeActorID: activeOwnerID
        ), activeOwnerID == sessionOwnerID else {
            throw CampaignPublicationError.ownerChanged
        }
    }
}

enum CampaignPublicationError: LocalizedError {
    case invalidVersion
    case unexpectedVersion
    case ownerChanged

    var errorDescription: String? {
        switch self {
        case .invalidVersion:
            "Campaign publication requires a valid saved version."
        case .unexpectedVersion:
            "Campaign publication returned an unexpected version."
        case .ownerChanged:
            "Sign in with the Brand account that started this publication to retry it."
        }
    }
}
