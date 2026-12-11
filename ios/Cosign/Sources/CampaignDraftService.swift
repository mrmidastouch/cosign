import Foundation
import Supabase

enum CosignCampaignType: String, Codable, Sendable {
    case tiktokShop = "tiktok_shop"
    case ugc
    case metaAds = "meta_ads"
}

enum CosignCampaignVisibility: String, Codable {
    case `public`
    case inviteOnly = "invite_only"
}

struct CampaignDraftExample {
    let url: String
    let note: String?
}

struct CampaignDeliverableDefinition: Codable, Equatable, Identifiable {
    let id: UUID
    var title: String
    var instructions: String?

    init(id: UUID = UUID(), title: String = "", instructions: String? = nil) {
        self.id = id
        self.title = title
        self.instructions = instructions
    }
}

struct CampaignDraftContent {
    var title: String? = nil
    var brief: String? = nil
    var requirements: String? = nil
    var deliverablesSummary: String? = nil
    var rightsSummary: String? = nil
    var accountRequirements: String? = nil
    var flatPayMinor: Int? = nil
    var currencyCode: String? = nil
    var commissionTerms: String? = nil
    var productTerms: String? = nil
    var reimbursementTerms: String? = nil
    var dueAt: String? = nil
    var examples: [CampaignDraftExample] = []
    var deliverableItems: [CampaignDeliverableDefinition] = []
    var requiredTwoAccountPlatforms: [CosignSocialPlatform] = []

    fileprivate var payload: JSONObject {
        [
            "p_title": campaignValue(title),
            "p_brief": campaignValue(brief),
            "p_requirements": campaignValue(requirements),
            "p_deliverables_summary": campaignValue(deliverablesSummary),
            "p_rights_summary": campaignValue(rightsSummary),
            "p_account_requirements": campaignValue(accountRequirements),
            "p_flat_pay_minor": flatPayMinor.map(AnyJSON.integer) ?? .null,
            "p_currency_code": campaignValue(currencyCode),
            "p_commission_terms": campaignValue(commissionTerms),
            "p_product_terms": campaignValue(productTerms),
            "p_reimbursement_terms": campaignValue(reimbursementTerms),
            "p_due_at": campaignValue(dueAt),
            "p_example_urls": .array(examples.map { .string($0.url) }),
            "p_example_notes": .array(examples.map { .string($0.note ?? "") }),
            "p_deliverable_items": .array(deliverableItems.map { item in
                .object([
                    "id": .string(item.id.uuidString.lowercased()),
                    "title": .string(item.title),
                    "instructions": item.instructions.map(AnyJSON.string) ?? .null
                ])
            }),
            "p_required_two_account_platforms": .array(
                requiredTwoAccountPlatforms.map { .string($0.rawValue) }
            )
        ]
    }
}

struct ShopCampaignDraftFields {
    var productName: String? = nil
    var shopProductURL: String? = nil
    var productVideoURL: String? = nil
    var productImagePaths: [String] = []

    fileprivate var payload: JSONObject {
        [
            "p_product_name": campaignValue(productName),
            "p_shop_product_url": campaignValue(shopProductURL),
            "p_product_video_url": campaignValue(productVideoURL),
            "p_product_image_paths": .array(productImagePaths.map(AnyJSON.string))
        ]
    }
}

struct UGCCampaignDraftFields {
    var postingModel: String? = nil
    var requiredPlatform: String? = nil
    var usageTerms: String? = nil
    var revisionRounds: Int? = nil
    var creatorAccountSetup: String? = nil
    var followerMinimum: Int? = nil
    var accountAgeMinimum: String? = nil

    fileprivate var payload: JSONObject {
        [
            "p_posting_model": campaignValue(postingModel),
            "p_required_platform": campaignValue(requiredPlatform),
            "p_usage_terms": campaignValue(usageTerms),
            "p_revision_rounds": revisionRounds.map(AnyJSON.integer) ?? .null,
            "p_creator_account_setup": campaignValue(creatorAccountSetup),
            "p_follower_minimum": followerMinimum.map(AnyJSON.integer) ?? .null,
            "p_account_age_minimum": campaignValue(accountAgeMinimum)
        ]
    }
}

struct MetaAdsCampaignDraftFields {
    var creativeScope: String? = nil
    var plannedAdBudgetMinor: Int? = nil
    var adBudgetCurrencyCode: String? = nil
    var usageTerms: String? = nil

    fileprivate var payload: JSONObject {
        [
            "p_creative_scope": campaignValue(creativeScope),
            "p_planned_ad_budget_minor": plannedAdBudgetMinor.map(AnyJSON.integer) ?? .null,
            "p_ad_budget_currency_code": campaignValue(adBudgetCurrencyCode),
            "p_usage_terms": campaignValue(usageTerms)
        ]
    }
}

private func campaignValue(_ value: String?) -> AnyJSON {
    value.map(AnyJSON.string) ?? .null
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
        requestID: UUID,
        expectedActorID: UUID
    ) async throws -> UUID {
        let (authClient, requestClient, sessionOwnerID) = try await ownerPinnedClients(
            expectedActorID: expectedActorID
        )
        let campaignID: UUID = try await requestClient
            .rpc("create_campaign_draft", params: CreateCampaignDraftParameters(
                p_workspace_id: workspaceID,
                p_kind: kind,
                p_visibility: visibility,
                p_request_id: requestID
            ))
            .execute()
            .value
        try await verifyOwner(
            expectedActorID: expectedActorID,
            sessionOwnerID: sessionOwnerID,
            authClient: authClient
        )
        return campaignID
    }

    // Each save is a complete snapshot. Reuse requestID and the same fields
    // after an unknown result; use a new requestID for a changed edit.
    static func saveShop(
        campaignID: UUID,
        expectedVersion: Int,
        requestID: UUID,
        expectedActorID: UUID,
        content: CampaignDraftContent,
        fields: ShopCampaignDraftFields
    ) async throws -> Int {
        try await save(
            operation: "save_shop_campaign_draft_with_account_requirements",
            campaignID: campaignID,
            expectedVersion: expectedVersion,
            requestID: requestID,
            expectedActorID: expectedActorID,
            content: content,
            details: fields.payload
        )
    }

    static func saveUGC(
        campaignID: UUID,
        expectedVersion: Int,
        requestID: UUID,
        expectedActorID: UUID,
        content: CampaignDraftContent,
        fields: UGCCampaignDraftFields
    ) async throws -> Int {
        try await save(
            operation: "save_ugc_campaign_draft_with_creator_requirements",
            campaignID: campaignID,
            expectedVersion: expectedVersion,
            requestID: requestID,
            expectedActorID: expectedActorID,
            content: content,
            details: fields.payload
        )
    }

    static func saveMetaAds(
        campaignID: UUID,
        expectedVersion: Int,
        requestID: UUID,
        expectedActorID: UUID,
        content: CampaignDraftContent,
        fields: MetaAdsCampaignDraftFields
    ) async throws -> Int {
        try await save(
            operation: "save_meta_ads_campaign_draft_with_account_requirements",
            campaignID: campaignID,
            expectedVersion: expectedVersion,
            requestID: requestID,
            expectedActorID: expectedActorID,
            content: content,
            details: fields.payload
        )
    }

    private static func save(
        operation: String,
        campaignID: UUID,
        expectedVersion: Int,
        requestID: UUID,
        expectedActorID: UUID,
        content: CampaignDraftContent,
        details: JSONObject
    ) async throws -> Int {
        var parameters = content.payload
        parameters["p_campaign_id"] = .string(campaignID.uuidString)
        parameters["p_expected_version"] = .integer(expectedVersion)
        parameters["p_request_id"] = .string(requestID.uuidString)
        parameters.merge(details) { _, newValue in newValue }
        let (authClient, requestClient, sessionOwnerID) = try await ownerPinnedClients(
            expectedActorID: expectedActorID
        )
        let version: Int = try await requestClient
            .rpc(operation, params: parameters)
            .execute()
            .value
        try await verifyOwner(
            expectedActorID: expectedActorID,
            sessionOwnerID: sessionOwnerID,
            authClient: authClient
        )
        return version
    }

    private static func ownerPinnedClients(
        expectedActorID: UUID
    ) async throws -> (auth: SupabaseClient, request: SupabaseClient, ownerID: UUID) {
        let authClient = try CosignBackend.client
        let session = try await authClient.auth.session
        guard CampaignDraftOwnerPolicy.mayDispatch(
            expectedActorID: expectedActorID, activeActorID: session.user.id
        ) else {
            throw CampaignDraftServiceError.ownerChanged
        }
        let requestClient = try CosignBackend.client(accessToken: session.accessToken)
        guard CampaignDraftOwnerPolicy.mayDispatch(
            expectedActorID: expectedActorID,
            activeActorID: authClient.auth.currentSession?.user.id
        ), authClient.auth.currentSession?.user.id == session.user.id else {
            throw CampaignDraftServiceError.ownerChanged
        }
        return (authClient, requestClient, session.user.id)
    }

    private static func verifyOwner(
        expectedActorID: UUID,
        sessionOwnerID: UUID,
        authClient: SupabaseClient
    ) async throws {
        guard CampaignDraftOwnerPolicy.mayDispatch(
            expectedActorID: expectedActorID,
            activeActorID: authClient.auth.currentSession?.user.id
        ), authClient.auth.currentSession?.user.id == sessionOwnerID else {
            throw CampaignDraftServiceError.ownerChanged
        }
    }
}

enum CampaignDraftOwnerPolicy {
    static func mayDispatch(expectedActorID: UUID, activeActorID: UUID?) -> Bool {
        expectedActorID == activeActorID
    }
}

enum CampaignDraftServiceError: LocalizedError {
    case ownerChanged

    var errorDescription: String? {
        "Sign in with the Brand account that started this draft to retry it."
    }
}
