import Foundation
import Supabase

struct BrandCampaignCloseAttempt: Codable, Equatable, Identifiable {
    let id: UUID
    let workspaceID: UUID
    let actorID: UUID
    let campaignID: UUID
    let publishedVersion: Int
    let expectedState: String

    static func make(
        workspaceID: UUID,
        actorID: UUID,
        campaignID: UUID,
        publishedVersion: Int,
        expectedState: BrandCampaignState
    ) throws -> BrandCampaignCloseAttempt {
        guard publishedVersion > 0,
              expectedState == .published || expectedState == .paused else {
            throw CampaignClosureError.invalidRequest
        }
        return BrandCampaignCloseAttempt(
            id: UUID(), workspaceID: workspaceID, actorID: actorID,
            campaignID: campaignID, publishedVersion: publishedVersion,
            expectedState: expectedState.rawValue
        )
    }
}

enum BrandCampaignCloseAttemptStore {
    private static let prefix = "cosign.brandCampaignCloseAttempt.v1."

    static func load(actorID: UUID, campaignID: UUID) throws -> BrandCampaignCloseAttempt? {
        guard let data = UserDefaults.standard.data(forKey: key(actorID, campaignID)) else {
            return nil
        }
        guard let attempt = try? JSONDecoder().decode(BrandCampaignCloseAttempt.self, from: data),
              attempt.actorID == actorID, attempt.campaignID == campaignID else {
            throw CampaignClosureError.unavailableSavedAttempt
        }
        return attempt
    }

    static func save(_ attempt: BrandCampaignCloseAttempt) throws {
        do {
            UserDefaults.standard.set(
                try JSONEncoder().encode(attempt),
                forKey: key(attempt.actorID, attempt.campaignID)
            )
        } catch {
            throw CampaignClosureError.unavailableSavedAttempt
        }
    }

    static func clear(actorID: UUID, campaignID: UUID) {
        UserDefaults.standard.removeObject(forKey: key(actorID, campaignID))
    }

    /// Clear only the close request that produced a definitive server result.
    /// A newer request for the same campaign must survive an older response.
    @discardableResult
    static func clear(ifMatching attempt: BrandCampaignCloseAttempt) -> Bool {
        let storageKey = key(attempt.actorID, attempt.campaignID)
        guard let data = UserDefaults.standard.data(forKey: storageKey) else { return true }
        guard let saved = try? JSONDecoder().decode(BrandCampaignCloseAttempt.self, from: data),
              saved.actorID == attempt.actorID,
              saved.campaignID == attempt.campaignID,
              saved.id == attempt.id else {
            return false
        }
        UserDefaults.standard.removeObject(forKey: storageKey)
        return true
    }

    private static func key(_ actorID: UUID, _ campaignID: UUID) -> String {
        prefix + actorID.uuidString.lowercased() + "." + campaignID.uuidString.lowercased()
    }
}

private struct CloseCampaignListingParameters: Encodable {
    let p_campaign_id: UUID
    let p_expected_published_version: Int
    let p_expected_state: String
    let p_request_id: UUID
}

enum CampaignClosureError: LocalizedError {
    case invalidRequest
    case unexpectedServerState
    case ownerChanged
    case unavailableSavedAttempt
    case pendingApplications
    case listingChangedNeedsReview

    var errorDescription: String? {
        switch self {
        case .invalidRequest:
            "Reload the published campaign before closing its listing."
        case .unexpectedServerState:
            "The server did not confirm that the listing was closed. Retry the same request."
        case .ownerChanged:
            "Sign in with the Brand owner who started this change to retry it."
        case .unavailableSavedAttempt:
            "The saved close request could not be recovered. Reload the campaign before trying again."
        case .pendingApplications:
            "Review or pass all pending applications before closing this listing."
        case .listingChangedNeedsReview:
            "The campaign changed while the close request was pending. Review the latest listing and confirm again."
        }
    }
}

enum CampaignClosureRecoveryPolicy {
    static func isDefinitiveStateConflict(code: String?, message: String) -> Bool {
        code == "P0001" && message == "campaign_close_state_conflict"
    }

    static func mayApplyCompletion(
        requestOperationID: UUID,
        currentOperationID: UUID?,
        requestActorID: UUID,
        currentActorID: UUID?,
        requestWorkspaceID: UUID,
        currentWorkspaceID: UUID,
        requestCampaignID: UUID,
        currentCampaignID: UUID?
    ) -> Bool {
        requestOperationID == currentOperationID
            && requestActorID == currentActorID
            && requestWorkspaceID == currentWorkspaceID
            && requestCampaignID == currentCampaignID
    }
}

enum CampaignClosureMutationOwnerPolicy {
    static func mayDispatch(expectedActorID: UUID, activeActorID: UUID?) -> Bool {
        expectedActorID == activeActorID
    }
}

enum CampaignClosureService {
    @discardableResult
    static func close(_ attempt: BrandCampaignCloseAttempt) async throws -> BrandCampaignState {
        guard attempt.publishedVersion > 0,
              let expectedState = BrandCampaignState(rawValue: attempt.expectedState),
              expectedState == .published || expectedState == .paused else {
            throw CampaignClosureError.invalidRequest
        }

        let authClient = try CosignBackend.client
        let session = try await authClient.auth.session
        guard CampaignClosureMutationOwnerPolicy.mayDispatch(
            expectedActorID: attempt.actorID, activeActorID: session.user.id
        ) else {
            throw CampaignClosureError.ownerChanged
        }
        let requestClient = try CosignBackend.client(accessToken: session.accessToken)
        let activeOwnerID = authClient.auth.currentSession?.user.id
        guard CampaignClosureMutationOwnerPolicy.mayDispatch(
            expectedActorID: attempt.actorID, activeActorID: activeOwnerID
        ), activeOwnerID == session.user.id else {
            throw CampaignClosureError.ownerChanged
        }

        let result: BrandCampaignState = try await requestClient
            .rpc("close_campaign_listing", params: CloseCampaignListingParameters(
                p_campaign_id: attempt.campaignID,
                p_expected_published_version: attempt.publishedVersion,
                p_expected_state: attempt.expectedState,
                p_request_id: attempt.id
            ))
            .execute()
            .value

        let completedOwnerID = authClient.auth.currentSession?.user.id
        guard CampaignClosureMutationOwnerPolicy.mayDispatch(
            expectedActorID: attempt.actorID, activeActorID: completedOwnerID
        ), completedOwnerID == session.user.id else {
            throw CampaignClosureError.ownerChanged
        }
        guard result == .filledOrClosed else {
            throw CampaignClosureError.unexpectedServerState
        }
        return result
    }
}
