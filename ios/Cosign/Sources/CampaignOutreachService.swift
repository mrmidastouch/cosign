import Foundation
import Supabase

struct CampaignOutreachAttempt: Codable, Equatable {
    // Older Keychain records omit this field. The attempt store binds those
    // records to the user-scoped Keychain key when it restores them.
    let actorUserID: UUID?
    let workspaceID: UUID
    let campaignID: UUID
    let campaignVersion: Int
    let creatorProfileID: UUID
    let requestID: UUID
    let messageID: UUID
    let message: String

    var isValid: Bool {
        guard let actorUserID else { return false }
        return actorUserID != .zero
            && workspaceID != .zero
            && campaignID != .zero
            && creatorProfileID != .zero
            && requestID != .zero
            && messageID != .zero
            && campaignVersion > 0
            && !message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && message == message.trimmingCharacters(in: .whitespacesAndNewlines)
            && message.unicodeScalars.count <= 4000
    }

    func bindingActor(_ userID: UUID) -> Self {
        Self(
            actorUserID: userID,
            workspaceID: workspaceID,
            campaignID: campaignID,
            campaignVersion: campaignVersion,
            creatorProfileID: creatorProfileID,
            requestID: requestID,
            messageID: messageID,
            message: message
        )
    }
}

enum CampaignOutreachError: Error, Equatable {
    case invalidRequest
    case mismatchedResult
    case actorChanged
    case campaignAccessUnavailable
}

struct CampaignOutreachCampaign: Decodable {
    let campaign_id: UUID
    let visibility: CosignCampaignVisibility
    let published_version: Int
    let title: String?
    let updated_at: String
}

struct CampaignOutreachCatalog {
    let campaigns: [CampaignOutreachCampaign]
    let authorization: Authorization

    enum Authorization: Equatable {
        case campaignAssignments
        case stagingWorkspaceOwner
    }
}

enum CampaignOutreachPageRules {
    static let limit = 50

    static func validate(
        _ rows: [CampaignOutreachCampaign], after cursor: BrandCampaignCursor?,
        seenCampaignIDs: inout Set<UUID>
    ) throws {
        guard rows.count <= limit else { throw CampaignOutreachError.mismatchedResult }
        var previousDate = try cursor.map { try timestamp($0.updatedAt) }
        var previousID = cursor?.campaignID
        for row in rows {
            let date = try timestamp(row.updated_at)
            guard row.published_version > 0, row.campaign_id != UUID.zero,
                  seenCampaignIDs.insert(row.campaign_id).inserted else {
                throw CampaignOutreachError.mismatchedResult
            }
            if let previousDate, let previousID,
               !BrandCampaignSummaryPageRules.isStrictlyDescending(
                previousUpdatedAt: previousDate, previousCampaignID: previousID,
                nextUpdatedAt: date, nextCampaignID: row.campaign_id
               ) {
                throw CampaignOutreachError.mismatchedResult
            }
            previousDate = date
            previousID = row.campaign_id
        }
    }

    private static func timestamp(_ value: String) throws -> Date {
        if let date = try? Date.ISO8601FormatStyle(includingFractionalSeconds: true).parse(value) {
            return date
        }
        if let date = try? Date.ISO8601FormatStyle().parse(value) {
            return date
        }
        throw CampaignOutreachError.mismatchedResult
    }
}

enum CampaignOutreachComposerPolicy {
    static let maximumMessageLength = 4_000

    static func shouldResetForActorChange(
        previousActorID: UUID?, nextActorID: UUID?
    ) -> Bool {
        previousActorID != nextActorID
    }

    static func messageIssue(_ message: String) -> String? {
        guard !message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return "Add a message before sending."
        }
        guard message.unicodeScalars.count <= maximumMessageLength else {
            return "Keep the message to 4,000 characters or fewer."
        }
        return nil
    }

    static func canSubmit(
        isSending: Bool,
        recoveryIsBlocked: Bool,
        actorIsCurrent: Bool,
        hasSavedAttempt: Bool,
        hasPublishedCampaign: Bool,
        message: String
    ) -> Bool {
        guard !isSending, !recoveryIsBlocked, actorIsCurrent else { return false }
        if hasSavedAttempt { return true }
        return hasPublishedCampaign && messageIssue(message) == nil
    }

    static func acceptsLoad(
        requestGeneration: Int, currentGeneration: Int,
        requestWorkspaceID: UUID, currentWorkspaceID: UUID,
        requestCreatorID: UUID, currentCreatorID: UUID
    ) -> Bool {
        requestGeneration == currentGeneration &&
            requestWorkspaceID == currentWorkspaceID &&
            requestCreatorID == currentCreatorID
    }

    static func acceptsSend(
        operationID: UUID, activeOperationID: UUID?,
        attemptWorkspaceID: UUID, currentWorkspaceID: UUID,
        attemptCreatorID: UUID, currentCreatorID: UUID,
        attemptActorID: UUID?, currentActorID: UUID?
    ) -> Bool {
        operationID == activeOperationID &&
            attemptWorkspaceID == currentWorkspaceID &&
            attemptCreatorID == currentCreatorID &&
            attemptActorID != nil && attemptActorID == currentActorID
    }

    static func mayDispatch(expectedActorID: UUID, activeActorID: UUID?) -> Bool {
        expectedActorID == activeActorID
    }
}

private struct CampaignOutreachRequestParameters: Encodable {
    let p_expected_actor_id: UUID
    let p_workspace_id: UUID
    let p_campaign_id: UUID
    let p_expected_version: Int
    let p_creator_profile_id: UUID
    let p_request_id: UUID
    let p_message_id: UUID
    let p_message: String
}

private struct BrandPrivateCampaignEligibilityParameters: Encodable {
    let p_workspace_id: UUID
    let p_creator_profile_id: UUID
}

private struct CampaignOutreachPageParameters: Encodable {
    let p_workspace_id: UUID
    let p_before_at: String?
    let p_before_id: UUID?
    let p_limit: Int
}

private struct CampaignOutreachMembership: Decodable {
    let role: String
}

struct BrandPrivateCampaignEligibility: Decodable {
    let rank_name: String?
    let private_campaign_access: Bool
}

// The server rechecks actor identity, membership, campaign version, Creator
// status, idempotency, and deal origin in the same transaction.
enum CampaignOutreachService {
    private static var isStaging: Bool {
        Bundle.main.object(forInfoDictionaryKey: "COSIGN_BACKEND_ENVIRONMENT") as? String == "staging"
    }

    static func publicCampaigns(workspaceID: UUID, ownerID: UUID) async throws -> [BrandCampaignSummary] {
        try await publishedCampaigns(workspaceID: workspaceID, ownerID: ownerID)
            .filter { $0.visibility == .public }
    }

    private static func publishedCampaigns(workspaceID: UUID, ownerID: UUID) async throws -> [BrandCampaignSummary] {
        var campaigns: [BrandCampaignSummary] = []
        var cursor: BrandCampaignCursor?
        var seenCursors = Set<String>()
        while true {
            let page = try await BrandCampaignSummariesService.list(
                workspaceID: workspaceID, ownerID: ownerID, before: cursor, limit: 50
            )
            campaigns.append(contentsOf: page.campaigns)
            guard let next = page.nextCursor else { break }
            let cursorKey = "\(next.updatedAt):\(next.campaignID.uuidString)"
            guard seenCursors.insert(cursorKey).inserted else {
                throw BrandCampaignSummariesError.mismatchedResult
            }
            cursor = next
        }
        return campaigns.filter { campaign in
            campaign.campaign_state == .published
                && campaign.published_version != nil
        }
    }

    static func invitationCampaigns(workspaceID: UUID, ownerID: UUID) async throws -> CampaignOutreachCatalog {
        let authClient = try CosignBackend.client
        let session = try await authClient.auth.session
        guard session.user.id == ownerID else { throw CampaignOutreachError.actorChanged }
        let requestClient = try CosignBackend.client(accessToken: session.accessToken)
        var campaigns: [CampaignOutreachCampaign] = []
        var cursor: BrandCampaignCursor?
        var seenCampaignIDs = Set<UUID>()
        while true {
            try Task.checkCancellation()
            try requireCurrentActor(ownerID, authClient: authClient)
            let page: [CampaignOutreachCampaign]
            do {
                page = try await requestClient
                    .rpc("list_brand_outreach_campaigns", params: CampaignOutreachPageParameters(
                        p_workspace_id: workspaceID, p_before_at: cursor?.updatedAt,
                        p_before_id: cursor?.campaignID, p_limit: CampaignOutreachPageRules.limit
                    ))
                    .execute()
                    .value
            } catch let error as PostgrestError where cursor == nil && error.code == "PGRST202" {
                try await requireStagingWorkspaceOwner(workspaceID, ownerID: ownerID,
                    authClient: authClient, requestClient: requestClient)
                let summaries = try await publishedCampaigns(workspaceID: workspaceID, ownerID: ownerID)
                try await requireStagingWorkspaceOwner(workspaceID, ownerID: ownerID,
                    authClient: authClient, requestClient: requestClient)
                let options = summaries.compactMap { summary -> CampaignOutreachCampaign? in
                    guard let version = summary.published_version else { return nil }
                    return CampaignOutreachCampaign(campaign_id: summary.campaign_id,
                        visibility: summary.visibility, published_version: version,
                        title: summary.title, updated_at: summary.updated_at)
                }
                return CampaignOutreachCatalog(campaigns: options, authorization: .stagingWorkspaceOwner)
            } catch let error as PostgrestError where error.code == "42501" {
                try requireCurrentActor(ownerID, authClient: authClient)
                throw CampaignOutreachError.campaignAccessUnavailable
            }
            try requireCurrentActor(ownerID, authClient: authClient)
            try CampaignOutreachPageRules.validate(page, after: cursor, seenCampaignIDs: &seenCampaignIDs)
            campaigns.append(contentsOf: page)
            guard page.count == CampaignOutreachPageRules.limit, let last = page.last else { break }
            cursor = BrandCampaignCursor(updatedAt: last.updated_at, campaignID: last.campaign_id)
        }
        return CampaignOutreachCatalog(campaigns: campaigns, authorization: .campaignAssignments)
    }

    private static func requireCurrentActor(_ ownerID: UUID, authClient: SupabaseClient) throws {
        guard authClient.auth.currentSession?.user.id == ownerID else {
            throw CampaignOutreachError.actorChanged
        }
    }

    private static func requireStagingWorkspaceOwner(
        _ workspaceID: UUID, ownerID: UUID, authClient: SupabaseClient, requestClient: SupabaseClient
    ) async throws {
        guard isStaging else { throw CampaignOutreachError.campaignAccessUnavailable }
        try requireCurrentActor(ownerID, authClient: authClient)
        let membership: CampaignOutreachMembership? = try await requestClient
            .from("brand_memberships")
            .select("role")
            .eq("workspace_id", value: workspaceID.uuidString)
            .eq("user_id", value: ownerID.uuidString)
            .is("revoked_at", value: nil)
            .maybeSingle()
            .execute()
            .value
        try requireCurrentActor(ownerID, authClient: authClient)
        guard membership?.role == "owner" else { throw CampaignOutreachError.campaignAccessUnavailable }
    }

    static func privateCampaignEligibility(
        workspaceID: UUID, creatorProfileID: UUID, expectedOwnerID: UUID
    ) async throws -> BrandPrivateCampaignEligibility {
        let authClient = try CosignBackend.client
        let session = try await authClient.auth.session
        guard CampaignOutreachComposerPolicy.mayDispatch(
            expectedActorID: expectedOwnerID, activeActorID: session.user.id
        ) else {
            throw CampaignOutreachError.actorChanged
        }
        let requestClient = try CosignBackend.client(accessToken: session.accessToken)
        let result: BrandPrivateCampaignEligibility = try await requestClient
            .rpc("get_brand_creator_invite_eligibility", params: BrandPrivateCampaignEligibilityParameters(
                p_workspace_id: workspaceID,
                p_creator_profile_id: creatorProfileID
            ))
            .execute()
            .value
        let confirmedOwnerID = authClient.auth.currentSession?.user.id
        guard CampaignOutreachComposerPolicy.mayDispatch(
            expectedActorID: expectedOwnerID, activeActorID: confirmedOwnerID
        ) else {
            throw CampaignOutreachError.actorChanged
        }
        return result
    }

    static func send(
        _ attempt: CampaignOutreachAttempt, authorization: CampaignOutreachCatalog.Authorization
    ) async throws -> UUID {
        guard let expectedActorID = attempt.actorUserID else {
            throw CampaignOutreachError.invalidRequest
        }
        guard let dealID = try await request(attempt, rpc: "send_campaign_outreach_offer",
            requiresStagingWorkspaceOwner: authorization == .stagingWorkspaceOwner) else {
            throw CampaignOutreachError.mismatchedResult
        }
        Task {
            await ProductAnalyticsService.record(
                .brandOutreachSent,
                at: .brandCreators,
                eventID: attempt.requestID,
                expectedActorID: expectedActorID
            )
        }
        return dealID
    }

    static func savedInvitationDealID(_ attempt: CampaignOutreachAttempt) async throws -> UUID? {
        try await request(attempt, rpc: "get_my_brand_campaign_outreach_receipt")
    }

    private static func request(
        _ attempt: CampaignOutreachAttempt, rpc: String, requiresStagingWorkspaceOwner: Bool = false
    ) async throws -> UUID? {
        guard attempt.isValid, let expectedActorID = attempt.actorUserID else {
            throw CampaignOutreachError.invalidRequest
        }
        let authClient = try CosignBackend.client
        let session = try await authClient.auth.session
        guard CampaignOutreachComposerPolicy.mayDispatch(
            expectedActorID: expectedActorID, activeActorID: session.user.id
        ) else {
            throw CampaignOutreachError.actorChanged
        }
        // Pin the invitation to the Brand that created the saved attempt so a
        // queued account switch cannot send through the next active session.
        let requestClient = try CosignBackend.client(accessToken: session.accessToken)
        if requiresStagingWorkspaceOwner {
            try await requireStagingWorkspaceOwner(attempt.workspaceID, ownerID: expectedActorID,
                authClient: authClient, requestClient: requestClient)
        }
        let ownerBeforeDispatchID = authClient.auth.currentSession?.user.id
        guard CampaignOutreachComposerPolicy.mayDispatch(
            expectedActorID: expectedActorID, activeActorID: ownerBeforeDispatchID
        ), ownerBeforeDispatchID == session.user.id else {
            throw CampaignOutreachError.actorChanged
        }
        let confirmedID: UUID? = try await requestClient
            .rpc(rpc, params: CampaignOutreachRequestParameters(
                p_expected_actor_id: expectedActorID,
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
        let ownerAfterRequestID = authClient.auth.currentSession?.user.id
        guard CampaignOutreachComposerPolicy.mayDispatch(
            expectedActorID: expectedActorID, activeActorID: ownerAfterRequestID
        ), ownerAfterRequestID == session.user.id else {
            throw CampaignOutreachError.actorChanged
        }
        guard confirmedID != UUID.zero else {
            throw CampaignOutreachError.mismatchedResult
        }
        return confirmedID
    }
}

private extension UUID {
    static let zero = UUID(uuidString: "00000000-0000-0000-0000-000000000000")!
}
