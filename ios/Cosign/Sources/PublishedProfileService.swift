import Foundation
import Supabase

enum PublishedProfileDisplayRules {
    static func text(_ value: String?) -> String? {
        guard let value else { return nil }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    static func values(_ values: [String]) -> [String] {
        var seen = Set<String>()
        return values.compactMap { value in
            guard let value = text(value), seen.insert(value).inserted else { return nil }
            return value
        }
    }

    static func externalURL(_ value: String?) -> URL? {
        guard let value = text(value),
              let components = URLComponents(string: value),
              let scheme = components.scheme?.lowercased(),
              ["http", "https"].contains(scheme),
              let host = components.host, !host.isEmpty,
              components.user == nil, components.password == nil else {
            return nil
        }
        return components.url
    }
}

enum PublishedProfileKind: String, Decodable {
    case creator
    case brand
}

struct PublishedProfileIdentity: Decodable {
    let id: UUID
    let kind: PublishedProfileKind
    let handle: String
    let display_name: String
    let avatar_path: String?
    let bio: String?
    let published_at: String?
}

struct PublishedCreatorDetails: Decodable {
    let experience: String
    let campaign_types: [String]
    let niches: [String]
    let creative_signature: [String]
    let work_example_urls: [String]
}

struct PublishedBrandDetails: Decodable {
    let website: String?
    let years_in_business: Int
    let industry: String
    let about: String?
    let campaign_types: [String]
    let partnership_goal: String?
}

struct PublishedReviewSummary: Decodable, Equatable {
    let rating_count: Int64
    let average_rating: Double?

    var isValid: Bool {
        guard rating_count >= 0 else { return false }
        guard rating_count > 0 else { return average_rating == nil }
        guard let average_rating else { return false }
        return (1.0...5.0).contains(average_rating)
    }
}

enum PublishedProfileDetails {
    case creator(PublishedCreatorDetails)
    case brand(PublishedBrandDetails)
}

struct PublishedProfile {
    let identity: PublishedProfileIdentity
    let details: PublishedProfileDetails
    let featuredAccounts: [PublishedFeaturedSocialAccount]
    let featuredAccountsUnavailable: Bool
    let reviewSummary: PublishedReviewSummary?

    init(
        identity: PublishedProfileIdentity,
        details: PublishedProfileDetails,
        featuredAccounts: [PublishedFeaturedSocialAccount] = [],
        featuredAccountsUnavailable: Bool = false,
        reviewSummary: PublishedReviewSummary? = nil
    ) {
        self.identity = identity
        self.details = details
        self.featuredAccounts = featuredAccounts
        self.featuredAccountsUnavailable = featuredAccountsUnavailable
        self.reviewSummary = reviewSummary
    }
}

struct PublishedFeaturedSocialAccount: Decodable, Hashable {
    let platform: CosignSocialPlatform
    let display_handle: String?
    let provider_display_name: String?

    var platformName: String {
        switch platform {
        case .tiktok: "TikTok"
        case .tiktokShop: "TikTok Shop"
        case .instagram: "Instagram"
        case .facebook: "Facebook"
        case .youtube: "YouTube"
        }
    }
}

enum PublishedProfileError: Error {
    case missingFinalDetails
}

enum PublishedProfileService {
    /// PostgREST ILIKE treats `%` and `_` as wildcards and `\\` as the
    /// pattern escape. Escape them so a handle remains an exact match while
    /// allowing the case-insensitive lookup promised by IDENTITY-001.
    private static func exactHandlePattern(_ handle: String) -> String {
        handle
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "%", with: "\\%")
            .replacingOccurrences(of: "_", with: "\\_")
    }

    static func load(handle: String) async throws -> PublishedProfile? {
        guard !handle.isEmpty, handle.count <= 80,
              handle == handle.trimmingCharacters(in: .whitespacesAndNewlines) else {
            return nil
        }
        let client = try CosignBackend.publicClient
        let identity: PublishedProfileIdentity? = try await client
            .from("profiles")
            .select("id,kind,handle,display_name,avatar_path,bio,published_at")
            .ilike("handle", pattern: exactHandlePattern(handle))
            .not("published_at", operator: .is, value: "null")
            .maybeSingle()
            .execute()
            .value
        guard let identity, identity.published_at != nil else { return nil }

        switch identity.kind {
        case .creator:
            let details: PublishedCreatorDetails? = try await client
                .from("creator_profile_details")
                .select("experience,campaign_types,niches,creative_signature,work_example_urls")
                .eq("profile_id", value: identity.id.uuidString)
                .maybeSingle()
                .execute()
                .value
            guard let details else { throw PublishedProfileError.missingFinalDetails }
            let featured: [PublishedFeaturedSocialAccount]
            let featuredAccountsUnavailable: Bool
            do {
                // The featured-account RPC compares handles exactly, so use
                // the canonical stored casing returned by the profile lookup.
                featured = try await CreatorAccountSettingsService.listPublic(
                    handle: identity.handle
                )
                featuredAccountsUnavailable = false
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                if Task.isCancelled { throw CancellationError() }
                // Featured accounts are optional public profile content; their
                // endpoint should not make the rest of the published profile fail.
                featured = []
                featuredAccountsUnavailable = true
            }
            let reviewSummary: PublishedReviewSummary?
            do {
                let rows: [PublishedReviewSummary] = try await client
                    .rpc("get_published_creator_review_summary", params: PublishedReviewSummaryParameters(
                        p_creator_profile_id: identity.id
                    ))
                    .execute()
                    .value
                if rows.count == 1, rows[0].isValid, rows[0].rating_count > 0 {
                    reviewSummary = rows[0]
                } else {
                    reviewSummary = nil
                }
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                if Task.isCancelled { throw CancellationError() }
                // Ratings are optional profile content; an unavailable summary
                // must not hide the rest of a published profile.
                reviewSummary = nil
            }
            return PublishedProfile(
                identity: identity,
                details: .creator(details),
                featuredAccounts: featured,
                featuredAccountsUnavailable: featuredAccountsUnavailable,
                reviewSummary: reviewSummary
            )
        case .brand:
            let details: PublishedBrandDetails? = try await client
                .from("brand_profile_details")
                .select("website,years_in_business,industry,about,campaign_types,partnership_goal")
                .eq("profile_id", value: identity.id.uuidString)
                .maybeSingle()
                .execute()
                .value
            guard let details else { throw PublishedProfileError.missingFinalDetails }
            return PublishedProfile(identity: identity, details: .brand(details))
        }
    }

    static func avatarURL(for profile: PublishedProfile) async -> URL? {
        await avatarURL(
            profileID: profile.identity.id,
            kind: profile.identity.kind,
            path: profile.identity.avatar_path
        )
    }

    static func avatarURL(
        profileID: UUID, kind: PublishedProfileKind, path: String?
    ) async -> URL? {
        guard let path else { return nil }
        let bucket = kind == .creator
            ? "public-profile-media" : "brand-public-media"
        let parts = path.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count == 3,
              parts[0] == bucket,
              UUID(uuidString: String(parts[1])) == profileID else {
            return nil
        }
        let filename = parts[2].split(separator: ".", omittingEmptySubsequences: false)
        guard filename.count == 2,
              UUID(uuidString: String(filename[0])) != nil,
              ["jpg", "jpeg", "png", "webp"].contains(filename[1].lowercased()) else {
            return nil
        }
        guard let client = try? CosignBackend.publicClient else { return nil }
        return try? await client.storage
            .from(bucket)
            .createSignedURL(
                path: String(parts[1]) + "/" + String(parts[2]),
                expiresIn: 300
            )
    }
}

private struct PublishedReviewSummaryParameters: Encodable, Sendable {
    let p_creator_profile_id: UUID
}
