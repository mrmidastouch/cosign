import Foundation
import Supabase

struct PublicCampaignDetailExample: Decodable {
    let position: Int
    let reference_url: String?
    let note: String?
}

struct PublicCampaignDetailImage: Decodable {
    let position: Int
    let storage_path: String
}

struct PublicCampaignDeliverable: Decodable, Identifiable {
    let id: UUID
    let title: String
    let instructions: String?
}

struct PublicCampaignShopDetail: Decodable {
    let product_name: String?
    let shop_product_url: String?
    let product_video_url: String?
    let images: [PublicCampaignDetailImage]
}

struct PublicCampaignUGCDetail: Decodable {
    let posting_model: String?
    let required_platform: String?
    let usage_terms: String?
    let revision_rounds: Int?
    let creator_account_setup: String?
    let follower_minimum: Int?
    let account_age_minimum: String?
}

struct PublicCampaignMetaAdsDetail: Decodable {
    let creative_scope: String?
    let planned_ad_budget_minor: Int?
    let ad_budget_currency_code: String?
    let usage_terms: String?
}

struct PublicCampaignDetail: Decodable {
    let campaign_id: UUID
    let published_version: Int
    let published_at: String
    let campaign_type: CosignCampaignType
    let application_intake: CosignApplicationIntake
    let applications_close_at: String?
    let brand_profile_id: UUID
    let brand_handle: String
    let brand_display_name: String
    let brand_avatar_path: String?
    let title: String?
    let brief: String?
    let requirements: String?
    let deliverables_summary: String?
    let deliverable_items: [PublicCampaignDeliverable]
    let required_two_account_platforms: [CosignSocialPlatform]?
    let rights_summary: String?
    let account_requirements: String?
    let flat_pay_minor: Int?
    let currency_code: String?
    let commission_terms: String?
    let product_terms: String?
    let reimbursement_terms: String?
    let due_at: String?
    let examples: [PublicCampaignDetailExample]
    let shop: PublicCampaignShopDetail?
    let ugc: PublicCampaignUGCDetail?
    let meta_ads: PublicCampaignMetaAdsDetail?
}

struct PublicCampaignDetailMedia {
    let brandAvatarURL: URL?
    let shopImageURLs: [URL]
}

enum PublicCampaignDetailError: Error {
    case mismatchedResult
}

enum PublicCampaignDetailStructureRules {
    static func hasUniqueValues<Value: Hashable>(_ values: [Value]) -> Bool {
        Set(values).count == values.count
    }

    static func hasUniquePositivePositions(_ positions: [Int]) -> Bool {
        positions.allSatisfy { $0 > 0 } && hasUniqueValues(positions)
    }

    static func hasCompleteCategoryDetails(
        campaignType: String,
        primaryText: String?,
        usageTerms: String?,
        productURL: String?,
        shopImageCount: Int
    ) -> Bool {
        switch campaignType {
        case "tiktok_shop":
            hasText(primaryText) && isWebURL(productURL) && (3...10).contains(shopImageCount)
        case "ugc", "meta_ads":
            hasText(primaryText) && hasText(usageTerms)
        default:
            false
        }
    }

    private static func hasText(_ value: String?) -> Bool {
        guard let value else { return false }
        return !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private static func isWebURL(_ value: String?) -> Bool {
        guard let value, let components = URLComponents(string: value),
              let scheme = components.scheme?.lowercased(),
              ["http", "https"].contains(scheme),
              let host = components.host, !host.isEmpty,
              components.user == nil, components.password == nil,
              components.url != nil else { return false }
        return true
    }
}

private struct PublicCampaignDetailParameters: Encodable {
    let p_campaign_id: UUID
    let p_expected_published_version: Int
}

private struct PublicCampaignDetailIDParameters: Encodable {
    let p_campaign_id: UUID
}

// The Board supplies the published version it displayed. If that version has
// changed, the caller can explicitly reload the current public brief.
enum PublicCampaignDetailService {
    static func load(
        campaignID: UUID, expectedPublishedVersion: Int? = nil
    ) async throws -> PublicCampaignDetail? {
        guard expectedPublishedVersion.map({ $0 > 0 }) ?? true else {
            throw PublicCampaignDetailError.mismatchedResult
        }
        let detail: PublicCampaignDetail?
        if let expectedPublishedVersion {
            detail = try await CosignBackend.publicClient
                .rpc("get_public_campaign_detail", params: PublicCampaignDetailParameters(
                    p_campaign_id: campaignID,
                    p_expected_published_version: expectedPublishedVersion
                ))
                .execute()
                .value
        } else {
            detail = try await CosignBackend.publicClient
                .rpc("get_public_campaign_detail", params: PublicCampaignDetailIDParameters(
                    p_campaign_id: campaignID
                ))
                .execute()
                .value
        }
        guard let detail else { return nil }
        guard detail.campaign_id == campaignID, detail.published_version > 0,
              PublicCampaignPageRules.timestamp(detail.published_at) != nil,
              expectedPublishedVersion.map({ detail.published_version == $0 }) ?? true,
              hasCompleteCategoryDetails(detail),
              PublicCampaignDetailStructureRules.hasUniqueValues(
                detail.deliverable_items.map(\.id)
              ),
              PublicCampaignDetailStructureRules.hasUniqueValues(
                detail.required_two_account_platforms ?? []
              ),
              PublicCampaignDetailStructureRules.hasUniquePositivePositions(
                detail.examples.map(\.position)
              ),
              PublicCampaignDetailStructureRules.hasUniquePositivePositions(
                detail.shop?.images.map(\.position) ?? []
              ) else {
            throw PublicCampaignDetailError.mismatchedResult
        }
        return detail
    }

    private static func hasCompleteCategoryDetails(_ detail: PublicCampaignDetail) -> Bool {
        switch detail.campaign_type {
        case .tiktokShop:
            PublicCampaignDetailStructureRules.hasCompleteCategoryDetails(
                campaignType: detail.campaign_type.rawValue,
                primaryText: detail.shop?.product_name,
                usageTerms: nil,
                productURL: detail.shop?.shop_product_url,
                shopImageCount: detail.shop?.images.count ?? 0
            )
        case .ugc:
            PublicCampaignDetailStructureRules.hasCompleteCategoryDetails(
                campaignType: detail.campaign_type.rawValue,
                primaryText: detail.ugc?.posting_model,
                usageTerms: detail.ugc?.usage_terms,
                productURL: nil,
                shopImageCount: 0
            )
        case .metaAds:
            PublicCampaignDetailStructureRules.hasCompleteCategoryDetails(
                campaignType: detail.campaign_type.rawValue,
                primaryText: detail.meta_ads?.creative_scope,
                usageTerms: detail.meta_ads?.usage_terms,
                productURL: nil,
                shopImageCount: 0
            )
        }
    }

    static func media(for detail: PublicCampaignDetail) async -> PublicCampaignDetailMedia {
        guard let client = try? CosignBackend.publicClient else {
            return PublicCampaignDetailMedia(brandAvatarURL: nil, shopImageURLs: [])
        }
        let avatarName = PublicCampaignCardsService.safeName(
            detail.brand_avatar_path,
            bucket: "brand-public-media", ownerID: detail.brand_profile_id
        )
        let avatarURL: URL?
        if let avatarName {
            avatarURL = try? await client.storage.from("brand-public-media")
                .createSignedURL(path: avatarName, expiresIn: 300)
        } else {
            avatarURL = nil
        }

        var imageURLs: [URL] = []
        if detail.campaign_type == .tiktokShop {
            for image in detail.shop?.images ?? [] {
                guard let name = PublicCampaignCardsService.safeName(
                    image.storage_path,
                    bucket: "campaign-shop-media", ownerID: detail.campaign_id
                ) else { continue }
                if let url = try? await client.storage.from("campaign-shop-media")
                    .createSignedURL(path: name, expiresIn: 300) {
                    imageURLs.append(url)
                }
            }
        }
        return PublicCampaignDetailMedia(
            brandAvatarURL: avatarURL, shopImageURLs: imageURLs
        )
    }
}
