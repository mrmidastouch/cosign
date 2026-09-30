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
    let flat_pay_minor: Int?
    let currency_code: String?
    let commission_terms: String?
    let product_terms: String?
    let reimbursement_terms: String?
    let due_at: String?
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
}

struct MetaAdsCampaignDetails: Decodable {
    let creative_scope: String?
    let planned_ad_budget_minor: Int?
    let ad_budget_currency_code: String?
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
    let examples: [CampaignExampleRecord]
    let details: CampaignSnapshotDetails
}

enum CampaignSnapshotService {
    static func listWorkspaceCampaigns(workspaceID: UUID) async throws -> [CampaignRecord] {
        try await CosignBackend.client
            .from("campaigns")
            .select("id,brand_workspace_id,kind,visibility,state,application_intake,latest_version,published_version")
            .eq("brand_workspace_id", value: workspaceID.uuidString)
            .order("updated_at", ascending: false)
            .execute()
            .value
    }

    // Read one fixed version throughout. An owner or active brand member may
    // read the latest draft; public readers may read only the published one.
    static func loadLatest(campaignID: UUID) async throws -> CampaignSnapshot? {
        try await load(campaignID: campaignID, publishedOnly: false)
    }

    static func loadPublished(campaignID: UUID) async throws -> CampaignSnapshot? {
        try await load(campaignID: campaignID, publishedOnly: true)
    }

    private static func load(
        campaignID: UUID,
        publishedOnly: Bool
    ) async throws -> CampaignSnapshot? {
        let id = campaignID.uuidString
        let campaign: CampaignRecord? = try await CosignBackend.client
            .from("campaigns")
            .select("id,brand_workspace_id,kind,visibility,state,application_intake,latest_version,published_version")
            .eq("id", value: id)
            .maybeSingle()
            .execute()
            .value
        guard let campaign else { return nil }
        let versionNumber = publishedOnly
            ? campaign.published_version
            : campaign.latest_version
        guard let versionNumber else { return nil }

        let version: CampaignVersionRecord? = try await CosignBackend.client
            .from("campaign_versions")
            .select("campaign_id,version,kind,title,brief,requirements,deliverables_summary,deliverable_items,required_two_account_platforms,rights_summary,account_requirements,flat_pay_minor,currency_code,commission_terms,product_terms,reimbursement_terms,due_at")
            .eq("campaign_id", value: id)
            .eq("version", value: String(versionNumber))
            .maybeSingle()
            .execute()
            .value
        guard let version else { return nil }

        let examples: [CampaignExampleRecord] = try await CosignBackend.client
            .from("campaign_examples")
            .select("position,reference_url,note")
            .eq("campaign_id", value: id)
            .eq("version", value: String(versionNumber))
            .order("position")
            .execute()
            .value

        let details: CampaignSnapshotDetails
        switch campaign.kind {
        case .tiktokShop:
            let shop: ShopCampaignDetails? = try await CosignBackend.client
                .from("campaign_shop_details")
                .select("product_name,shop_product_url,product_video_url")
                .eq("campaign_id", value: id)
                .eq("version", value: String(versionNumber))
                .maybeSingle()
                .execute()
                .value
            let images: [CampaignProductImageRecord] = try await CosignBackend.client
                .from("campaign_shop_images")
                .select("position,storage_path")
                .eq("campaign_id", value: id)
                .eq("version", value: String(versionNumber))
                .order("position")
                .execute()
                .value
            details = .shop(shop, images)
        case .ugc:
            let ugc: UGCCampaignDetails? = try await CosignBackend.client
                .from("campaign_ugc_details")
                .select("posting_model,required_platform,usage_terms,revision_rounds")
                .eq("campaign_id", value: id)
                .eq("version", value: String(versionNumber))
                .maybeSingle()
                .execute()
                .value
            details = .ugc(ugc)
        case .metaAds:
            let metaAds: MetaAdsCampaignDetails? = try await CosignBackend.client
                .from("campaign_meta_ads_details")
                .select("creative_scope,planned_ad_budget_minor,ad_budget_currency_code,usage_terms")
                .eq("campaign_id", value: id)
                .eq("version", value: String(versionNumber))
                .maybeSingle()
                .execute()
                .value
            details = .metaAds(metaAds)
        }
        return CampaignSnapshot(
            campaign: campaign, version: version, examples: examples,
            details: details
        )
    }
}
