import Foundation
import Supabase

struct PublicCampaignCard: Decodable, Sendable {
    let campaign_id: UUID
    let published_version: Int
    let published_at: String
    let campaign_type: CosignCampaignType
    let application_intake: CosignApplicationIntake
    let applications_close_at: String?
    let title: String?
    let deliverables_summary: String?
    let flat_pay_minor: Int?
    let currency_code: String?
    let commission_terms: String?
    let product_terms: String?
    let reimbursement_terms: String?
    let brand_profile_id: UUID
    let brand_handle: String
    let brand_display_name: String
    let brand_avatar_path: String?
    let shop_image_path: String?
}

struct PublicCampaignCursor: Sendable {
    let publishedAt: String
    let campaignID: UUID
}

struct PublicCampaignPage {
    let cards: [PublicCampaignCard]
    let nextCursor: PublicCampaignCursor?
}

struct PublicCampaignCardMedia: Sendable {
    let brandAvatarURL: URL?
    let shopImageURL: URL?
}

enum PublicCampaignCardsError: Error {
    case invalidQuery
    case mismatchedResult
}

enum PublicCampaignPageRules {
    static func isValidPageSize(returnedCount: Int, limit: Int) -> Bool {
        returnedCount <= limit + 1
    }

    static func isStrictlyDescending(
        previousPublishedAt: Date,
        previousCampaignID: UUID,
        nextPublishedAt: Date,
        nextCampaignID: UUID
    ) -> Bool {
        if previousPublishedAt != nextPublishedAt {
            return previousPublishedAt > nextPublishedAt
        }
        return previousCampaignID.uuidString.lowercased() >
            nextCampaignID.uuidString.lowercased()
    }

    static func precedesCursor(
        publishedAt: Date,
        campaignID: UUID,
        cursorPublishedAt: Date,
        cursorCampaignID: UUID
    ) -> Bool {
        if publishedAt != cursorPublishedAt {
            return publishedAt < cursorPublishedAt
        }
        return campaignID.uuidString.lowercased() <
            cursorCampaignID.uuidString.lowercased()
    }

    static func timestamp(_ value: String) -> Date? {
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return fractional.date(from: value) ?? ISO8601DateFormatter().date(from: value)
    }
}

struct PublicBrandCampaignPage {
    let cards: [PublicCampaignCard]
    let nextCursor: PublicCampaignCursor?
}

private struct PublicBrandCampaignCardParameters: Encodable {
    let p_brand_handle: String
    let p_before_at: String?
    let p_before_id: UUID?
    let p_limit: Int
}

enum PublicBrandCampaignCardsAvailability {
    static var previewReady: Bool {
        CosignBackend.marketplaceEnabled(.publicBrandCampaigns)
    }
}

// Handle-scoped public cards use migration 48 and stay off until the Board
// detail route and a real published campaign have both been verified.
enum PublicBrandCampaignCardsService {
    static func list(
        brandHandle: String,
        before: PublicCampaignCursor? = nil,
        limit: Int = 12
    ) async throws -> PublicBrandCampaignPage {
        guard !brandHandle.isEmpty,
              brandHandle.count <= 80,
              brandHandle == brandHandle.trimmingCharacters(in: .whitespacesAndNewlines),
              (1...20).contains(limit),
              before.map({ PublicCampaignPageRules.timestamp($0.publishedAt) != nil }) ?? true else {
            throw PublicCampaignCardsError.invalidQuery
        }

        let rows: [PublicCampaignCard] = try await CosignBackend.publicClient
            .rpc("list_public_brand_campaign_cards", params: PublicBrandCampaignCardParameters(
                p_brand_handle: brandHandle,
                p_before_at: before?.publishedAt,
                p_before_id: before?.campaignID,
                p_limit: limit + 1
            ))
            .execute()
            .value
        guard isValidPage(rows, limit: limit, before: before) else {
            throw PublicCampaignCardsError.mismatchedResult
        }
        let cards = Array(rows.prefix(limit))
        let nextCursor = rows.count > limit ? cards.last.map {
            PublicCampaignCursor(publishedAt: $0.published_at, campaignID: $0.campaign_id)
        } : nil
        return PublicBrandCampaignPage(cards: cards, nextCursor: nextCursor)
    }

    private static func isValidPage(
        _ rows: [PublicCampaignCard], limit: Int, before: PublicCampaignCursor?
    ) -> Bool {
        guard PublicCampaignPageRules.isValidPageSize(returnedCount: rows.count, limit: limit),
              Set(rows.map(\.campaign_id)).count == rows.count else { return false }
        for (index, row) in rows.enumerated() {
            guard row.published_version > 0,
                  let publishedAt = PublicCampaignPageRules.timestamp(row.published_at) else {
                return false
            }
            if let before {
                guard let cursorDate = PublicCampaignPageRules.timestamp(before.publishedAt),
                      PublicCampaignPageRules.precedesCursor(
                        publishedAt: publishedAt,
                        campaignID: row.campaign_id,
                        cursorPublishedAt: cursorDate,
                        cursorCampaignID: before.campaignID
                      ) else { return false }
            }
            if index > 0 {
                let previous = rows[index - 1]
                guard let previousDate = PublicCampaignPageRules.timestamp(previous.published_at),
                      PublicCampaignPageRules.isStrictlyDescending(
                        previousPublishedAt: previousDate,
                        previousCampaignID: previous.campaign_id,
                        nextPublishedAt: publishedAt,
                        nextCampaignID: row.campaign_id
                      ) else { return false }
            }
        }
        return true
    }
}

private struct PublicCampaignCardParameters: Encodable {
    let p_kind: CosignCampaignType?
    let p_search: String?
    let p_before_at: String?
    let p_before_id: UUID?
    let p_limit: Int
}

// Prepared for local migration seventeen. The reusable Board view is not
// routed into the release app until the migration and publication are live.
enum PublicCampaignCardsService {
    static func list(
        kind: CosignCampaignType? = nil,
        search: String? = nil,
        before: PublicCampaignCursor? = nil,
        limit: Int = 20
    ) async throws -> PublicCampaignPage {
        let trimmedSearch = search?.trimmingCharacters(in: .whitespacesAndNewlines)
        // Fetch one extra row so a full final page does not leave a dead
        // “Load more” action. The RPC accepts at most 50 rows.
        guard (1...49).contains(limit),
              (trimmedSearch?.count ?? 0) <= 80,
              before.map({ PublicCampaignPageRules.timestamp($0.publishedAt) != nil }) ?? true else {
            throw PublicCampaignCardsError.invalidQuery
        }
        let rows: [PublicCampaignCard] = try await CosignBackend.publicClient
            .rpc("list_public_campaign_cards", params: PublicCampaignCardParameters(
                p_kind: kind,
                p_search: trimmedSearch?.isEmpty == true ? nil : trimmedSearch,
                p_before_at: before?.publishedAt,
                p_before_id: before?.campaignID,
                p_limit: limit + 1
            ))
            .execute()
            .value
        guard isValidPage(rows, limit: limit, before: before) else {
            throw PublicCampaignCardsError.mismatchedResult
        }
        let cards = Array(rows.prefix(limit))
        let nextCursor = rows.count > limit ? cards.last.map {
            PublicCampaignCursor(
                publishedAt: $0.published_at,
                campaignID: $0.campaign_id
            )
        } : nil
        return PublicCampaignPage(cards: cards, nextCursor: nextCursor)
    }

    static func media(
        for card: PublicCampaignCard,
        includeBrandAvatar: Bool = true
    ) async -> PublicCampaignCardMedia {
        let avatarName = includeBrandAvatar ? safeName(
            card.brand_avatar_path,
            bucket: "brand-public-media",
            ownerID: card.brand_profile_id
        ) : nil
        let shopName = card.campaign_type == .tiktokShop
            ? safeName(card.shop_image_path, bucket: "campaign-shop-media", ownerID: card.campaign_id)
            : nil
        guard let client = try? CosignBackend.publicClient else {
            return PublicCampaignCardMedia(brandAvatarURL: nil, shopImageURL: nil)
        }
        let avatar: URL?
        if let avatarName {
            avatar = try? await client.storage.from("brand-public-media")
                .createSignedURL(path: avatarName, expiresIn: 300)
        } else {
            avatar = nil
        }
        let product: URL?
        if let shopName {
            product = try? await client.storage.from("campaign-shop-media")
                .createSignedURL(path: shopName, expiresIn: 300)
        } else {
            product = nil
        }
        return PublicCampaignCardMedia(brandAvatarURL: avatar, shopImageURL: product)
    }

    static func safeName(_ path: String?, bucket: String, ownerID: UUID) -> String? {
        guard let path else { return nil }
        let parts = path.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count == 3, parts[0] == bucket,
              UUID(uuidString: String(parts[1])) == ownerID else { return nil }
        let filename = parts[2].split(separator: ".", omittingEmptySubsequences: false)
        guard filename.count == 2,
              UUID(uuidString: String(filename[0])) != nil,
              ["jpg", "jpeg", "png", "webp"].contains(filename[1].lowercased()) else {
            return nil
        }
        return String(parts[1]) + "/" + String(parts[2])
    }

    private static func isValidPage(
        _ rows: [PublicCampaignCard], limit: Int, before: PublicCampaignCursor?
    ) -> Bool {
        guard PublicCampaignPageRules.isValidPageSize(returnedCount: rows.count, limit: limit),
              Set(rows.map(\.campaign_id)).count == rows.count else { return false }
        for (index, row) in rows.enumerated() {
            guard row.published_version > 0,
                  let publishedAt = PublicCampaignPageRules.timestamp(row.published_at) else {
                return false
            }
            if let before {
                guard let cursorDate = PublicCampaignPageRules.timestamp(before.publishedAt),
                      PublicCampaignPageRules.precedesCursor(
                        publishedAt: publishedAt,
                        campaignID: row.campaign_id,
                        cursorPublishedAt: cursorDate,
                        cursorCampaignID: before.campaignID
                      ) else { return false }
            }
            if index > 0 {
                let previous = rows[index - 1]
                guard let previousDate = PublicCampaignPageRules.timestamp(previous.published_at),
                      PublicCampaignPageRules.isStrictlyDescending(
                        previousPublishedAt: previousDate,
                        previousCampaignID: previous.campaign_id,
                        nextPublishedAt: publishedAt,
                        nextCampaignID: row.campaign_id
                      ) else { return false }
            }
        }
        return true
    }
}
