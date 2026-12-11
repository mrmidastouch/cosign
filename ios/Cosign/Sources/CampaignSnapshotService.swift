import Foundation
import Supabase

enum CosignApplicationIntake: String, Codable, Sendable {
    case open
    case paused
    case closed
}

struct CampaignRecord: Decodable {
    let id: UUID
    let brand_workspace_id: UUID
    let kind: CosignCampaignType
    let visibility: CosignCampaignVisibility
    let state: String
    let application_intake: CosignApplicationIntake
    let latest_version: Int
    let published_version: Int?
}

struct CampaignVersionRecord: Decodable {
    let campaign_id: UUID
    let version: Int
    let kind: CosignCampaignType
    let title: String?
    let brief: String?
    let requirements: String?
    let deliverables_summary: String?
    let deliverable_items: [CampaignDeliverableDefinition]
    let required_two_account_platforms: [CosignSocialPlatform]?
    let rights_summary: String?
    let account_requirements: String?
    let due_at: String?
}

struct CampaignFinancialTerms: Decodable, Equatable {
    let campaign_id: UUID
    let campaign_version: Int
    let flat_pay_minor: Int?
    let currency_code: String?
    let commission_terms: String?
    let product_terms: String?
    let reimbursement_terms: String?
    var planned_ad_budget_minor: Int?
    var ad_budget_currency_code: String?

    static func validated(
        _ rows: [Self], campaignID: UUID, version: Int
    ) throws -> Self? {
        guard let row = rows.first else { return nil }
        guard rows.count == 1, row.campaign_id == campaignID, version > 0,
              row.campaign_version == version,
              [row.flat_pay_minor, row.planned_ad_budget_minor].compactMap({ $0 }).allSatisfy({
                (0...9_007_199_254_740_991).contains($0)
              }) else { throw CampaignSnapshotServiceError.mismatchedResult }
        return row
    }
}

struct CampaignExampleRecord: Decodable {
    let position: Int
    let reference_url: String?
    let note: String?
}

struct CampaignProductImageRecord: Decodable {
    let position: Int
    let storage_path: String
}

struct ShopCampaignDetails: Decodable {
    let product_name: String?
    let shop_product_url: String?
    let product_video_url: String?
}

struct UGCCampaignDetails: Decodable {
    let posting_model: String?
    let required_platform: String?
    let usage_terms: String?
    let revision_rounds: Int?
    let creator_account_setup: String?
    let follower_minimum: Int?
    let account_age_minimum: String?
}

struct MetaAdsCampaignDetails: Decodable {
    let creative_scope: String?
    let usage_terms: String?
}

enum CampaignSnapshotDetails {
    case shop(ShopCampaignDetails?, [CampaignProductImageRecord])
    case ugc(UGCCampaignDetails?)
    case metaAds(MetaAdsCampaignDetails?)
}

struct CampaignSnapshot {
    let campaign: CampaignRecord
    let version: CampaignVersionRecord
    let financialTerms: CampaignFinancialTerms?
    let examples: [CampaignExampleRecord]
    let details: CampaignSnapshotDetails
}

enum CampaignSnapshotIntegrityRules {
    static func matches(
        requestedCampaignID: UUID,
        campaignRecordID: UUID,
        versionCampaignID: UUID,
        expectedVersion: Int,
        returnedVersion: Int,
        campaignKind: String,
        versionKind: String
    ) -> Bool {
        requestedCampaignID == campaignRecordID
            && campaignRecordID == versionCampaignID
            && expectedVersion > 0
            && expectedVersion == returnedVersion
            && !campaignKind.isEmpty
            && campaignKind == versionKind
    }

    static func hasUniquePositivePositions(_ positions: [Int]) -> Bool {
        positions.allSatisfy { $0 > 0 } && Set(positions).count == positions.count
    }
}

enum CampaignSnapshotServiceError: LocalizedError {
    case mismatchedResult
    case ownerChanged
    case ownerAccessRequired
    case financialTermsUnavailable

    var deniesEditing: Bool {
        switch self {
        case .ownerAccessRequired, .financialTermsUnavailable: true
        case .mismatchedResult, .ownerChanged: false
        }
    }

    var errorDescription: String? {
        switch self {
        case .mismatchedResult:
            "Campaign details did not match the requested version. Reload the campaign."
        case .ownerChanged:
            "Your account changed while campaign details were loading. Reload the campaign."
        case .ownerAccessRequired:
            "You need owner access to edit this campaign."
        case .financialTermsUnavailable:
            "Campaign financial terms couldn’t be confirmed. Reload before editing."
        }
    }
}

private struct CampaignFinancialTermsParameters: Encodable {
    let p_campaign_id: UUID
    let p_campaign_version: Int
}

private struct CampaignEditorMembership: Decodable {
    let role: String
    let revoked_at: String?
}

enum CampaignSnapshotService {
    static func listWorkspaceCampaigns(
        workspaceID: UUID,
        expectedActorID: UUID
    ) async throws -> [CampaignRecord] {
        let (authClient, requestClient, sessionOwnerID) = try await ownerPinnedClients(
            expectedActorID: expectedActorID
        )
        let rows: [CampaignRecord] = try await requestClient
            .from("campaigns")
            .select("id,brand_workspace_id,kind,visibility,state,application_intake,latest_version,published_version")
            .eq("brand_workspace_id", value: workspaceID.uuidString)
            .order("updated_at", ascending: false)
            .execute()
            .value
        try await verifyOwner(
            expectedActorID: expectedActorID,
            sessionOwnerID: sessionOwnerID,
            authClient: authClient
        )
        return rows
    }

    // Read one fixed version throughout using the signed-in owner's captured
    // token. Brand drafts and published campaign details share the same fence.
    static func loadLatest(
        campaignID: UUID,
        workspaceID: UUID,
        expectedActorID: UUID
    ) async throws -> CampaignSnapshot? {
        do {
            return try await load(
                campaignID: campaignID,
                editorWorkspaceID: workspaceID,
                expectedActorID: expectedActorID
            )
        } catch let error as PostgrestError where error.code == "42501" {
            throw CampaignSnapshotServiceError.ownerAccessRequired
        }
    }

    static func loadPublished(
        campaignID: UUID,
        expectedActorID: UUID
    ) async throws -> CampaignSnapshot? {
        try await load(
            campaignID: campaignID,
            editorWorkspaceID: nil,
            expectedActorID: expectedActorID
        )
    }

    private static func load(
        campaignID: UUID,
        editorWorkspaceID: UUID?,
        expectedActorID: UUID
    ) async throws -> CampaignSnapshot? {
        let (authClient, requestClient, sessionOwnerID) = try await ownerPinnedClients(
            expectedActorID: expectedActorID
        )
        let id = campaignID.uuidString
        let campaign: CampaignRecord? = try await requestClient
            .from("campaigns")
            .select("id,brand_workspace_id,kind,visibility,state,application_intake,latest_version,published_version")
            .eq("id", value: id)
            .maybeSingle()
            .execute()
            .value
        guard let campaign else {
            try await verifyOwner(
                expectedActorID: expectedActorID,
                sessionOwnerID: sessionOwnerID,
                authClient: authClient
            )
            if editorWorkspaceID != nil { throw CampaignSnapshotServiceError.ownerAccessRequired }
            return nil
        }
        guard campaign.id == campaignID,
              editorWorkspaceID.map({ $0 == campaign.brand_workspace_id }) ?? true else {
            throw CampaignSnapshotServiceError.mismatchedResult
        }
        let versionNumber = editorWorkspaceID == nil
            ? campaign.published_version
            : campaign.latest_version
        guard let versionNumber else {
            try await verifyOwner(
                expectedActorID: expectedActorID,
                sessionOwnerID: sessionOwnerID,
                authClient: authClient
            )
            return nil
        }

        let version: CampaignVersionRecord? = try await requestClient
            .from("campaign_versions")
            .select("campaign_id,version,kind,title,brief,requirements,deliverables_summary,deliverable_items,required_two_account_platforms,rights_summary,account_requirements,due_at")
            .eq("campaign_id", value: id)
            .eq("version", value: String(versionNumber))
            .maybeSingle()
            .execute()
            .value
        guard let version else {
            try await verifyOwner(
                expectedActorID: expectedActorID,
                sessionOwnerID: sessionOwnerID,
                authClient: authClient
            )
            if editorWorkspaceID != nil { throw CampaignSnapshotServiceError.ownerAccessRequired }
            return nil
        }
        guard CampaignSnapshotIntegrityRules.matches(
            requestedCampaignID: campaignID,
            campaignRecordID: campaign.id,
            versionCampaignID: version.campaign_id,
            expectedVersion: versionNumber,
            returnedVersion: version.version,
            campaignKind: campaign.kind.rawValue,
            versionKind: version.kind.rawValue
        ) else {
            throw CampaignSnapshotServiceError.mismatchedResult
        }

        let financialTerms: CampaignFinancialTerms?
        if let editorWorkspaceID {
            do {
                let rows: [CampaignFinancialTerms] = try await requestClient
                    .rpc("get_campaign_version_financial_terms", params: CampaignFinancialTermsParameters(
                        p_campaign_id: campaignID, p_campaign_version: versionNumber
                    ))
                    .execute().value
                financialTerms = try CampaignFinancialTerms.validated(rows, campaignID: campaignID, version: versionNumber)
            } catch let error as PostgrestError where error.code == "PGRST202" {
                // Older servers expose these columns under a broader select
                // grant. Verify editor ownership before using that path.
                try await requireEditorMembership(
                    workspaceID: editorWorkspaceID, actorID: expectedActorID, requestClient: requestClient
                )
                try await verifyOwner(expectedActorID: expectedActorID, sessionOwnerID: sessionOwnerID, authClient: authClient)
                financialTerms = try await loadLegacyFinancialTerms(
                    campaignID: campaignID, version: versionNumber, includeMetaBudget: campaign.kind == .metaAds,
                    requestClient: requestClient
                )
            }
            guard financialTerms != nil else { throw CampaignSnapshotServiceError.financialTermsUnavailable }
        } else {
            financialTerms = nil
        }

        let examples: [CampaignExampleRecord] = try await requestClient
            .from("campaign_examples")
            .select("position,reference_url,note")
            .eq("campaign_id", value: id)
            .eq("version", value: String(versionNumber))
            .order("position")
            .execute()
            .value
        guard CampaignSnapshotIntegrityRules.hasUniquePositivePositions(
            examples.map(\.position)
        ) else {
            throw CampaignSnapshotServiceError.mismatchedResult
        }

        let details: CampaignSnapshotDetails
        switch campaign.kind {
        case .tiktokShop:
            let shop: ShopCampaignDetails? = try await requestClient
                .from("campaign_shop_details")
                .select("product_name,shop_product_url,product_video_url")
                .eq("campaign_id", value: id)
                .eq("version", value: String(versionNumber))
                .maybeSingle()
                .execute()
                .value
            let images: [CampaignProductImageRecord] = try await requestClient
                .from("campaign_shop_images")
                .select("position,storage_path")
                .eq("campaign_id", value: id)
                .eq("version", value: String(versionNumber))
                .order("position")
                .execute()
                .value
            guard CampaignSnapshotIntegrityRules.hasUniquePositivePositions(
                images.map(\.position)
            ) else {
                throw CampaignSnapshotServiceError.mismatchedResult
            }
            details = .shop(shop, images)
        case .ugc:
            let ugc: UGCCampaignDetails? = try await requestClient
                .from("campaign_ugc_details")
                .select("posting_model,required_platform,usage_terms,revision_rounds,creator_account_setup,follower_minimum,account_age_minimum")
                .eq("campaign_id", value: id)
                .eq("version", value: String(versionNumber))
                .maybeSingle()
                .execute()
                .value
            details = .ugc(ugc)
        case .metaAds:
            let metaAds: MetaAdsCampaignDetails? = try await requestClient
                .from("campaign_meta_ads_details")
                .select("creative_scope,usage_terms")
                .eq("campaign_id", value: id)
                .eq("version", value: String(versionNumber))
                .maybeSingle()
                .execute()
                .value
            details = .metaAds(metaAds)
        }
        if let editorWorkspaceID {
            try await requireEditorMembership(
                workspaceID: editorWorkspaceID, actorID: expectedActorID, requestClient: requestClient
            )
        }
        try await verifyOwner(
            expectedActorID: expectedActorID,
            sessionOwnerID: sessionOwnerID,
            authClient: authClient
        )
        return CampaignSnapshot(
            campaign: campaign, version: version, financialTerms: financialTerms, examples: examples,
            details: details
        )
    }

    private static func requireEditorMembership(
        workspaceID: UUID, actorID: UUID, requestClient: SupabaseClient
    ) async throws {
        let membership: CampaignEditorMembership? = try await requestClient
            .from("brand_memberships")
            .select("role,revoked_at")
            .eq("workspace_id", value: workspaceID.uuidString)
            .eq("user_id", value: actorID.uuidString)
            .maybeSingle()
            .execute().value
        guard membership?.role == "owner", membership?.revoked_at == nil else {
            throw CampaignSnapshotServiceError.ownerAccessRequired
        }
    }

    private static func loadLegacyFinancialTerms(
        campaignID: UUID, version: Int, includeMetaBudget: Bool, requestClient: SupabaseClient
    ) async throws -> CampaignFinancialTerms? {
        let rows: [CampaignFinancialTerms] = try await requestClient
            .from("campaign_versions")
            .select("campaign_id,campaign_version:version,flat_pay_minor,currency_code,commission_terms,product_terms,reimbursement_terms")
            .eq("campaign_id", value: campaignID.uuidString)
            .eq("version", value: String(version))
            .execute().value
        guard var terms = try CampaignFinancialTerms.validated(rows, campaignID: campaignID, version: version) else { return nil }
        if includeMetaBudget {
            let metaRows: [CampaignFinancialTerms] = try await requestClient
                .from("campaign_meta_ads_details")
                .select("campaign_id,campaign_version:version,planned_ad_budget_minor,ad_budget_currency_code")
                .eq("campaign_id", value: campaignID.uuidString)
                .eq("version", value: String(version))
                .execute().value
            let meta = try CampaignFinancialTerms.validated(metaRows, campaignID: campaignID, version: version)
            terms.planned_ad_budget_minor = meta?.planned_ad_budget_minor
            terms.ad_budget_currency_code = meta?.ad_budget_currency_code
        }
        return terms
    }

    private static func ownerPinnedClients(
        expectedActorID: UUID
    ) async throws -> (auth: SupabaseClient, request: SupabaseClient, ownerID: UUID) {
        let authClient = try CosignBackend.client
        let session = try await authClient.auth.session
        guard session.user.id == expectedActorID else {
            throw CampaignSnapshotServiceError.ownerChanged
        }
        let requestClient = try CosignBackend.client(accessToken: session.accessToken)
        guard authClient.auth.currentSession?.user.id == session.user.id else {
            throw CampaignSnapshotServiceError.ownerChanged
        }
        return (authClient, requestClient, session.user.id)
    }

    private static func verifyOwner(
        expectedActorID: UUID,
        sessionOwnerID: UUID,
        authClient: SupabaseClient
    ) async throws {
        guard expectedActorID == sessionOwnerID,
              authClient.auth.currentSession?.user.id == sessionOwnerID else {
            throw CampaignSnapshotServiceError.ownerChanged
        }
    }
}
