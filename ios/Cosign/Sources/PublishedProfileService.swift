import Foundation
import Supabase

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

enum PublishedProfileDetails {
    case creator(PublishedCreatorDetails)
    case brand(PublishedBrandDetails)
}

struct PublishedProfile {
    let identity: PublishedProfileIdentity
    let details: PublishedProfileDetails
    let featuredAccounts: [PublishedFeaturedSocialAccount]

    init(
        identity: PublishedProfileIdentity,
        details: PublishedProfileDetails,
        featuredAccounts: [PublishedFeaturedSocialAccount] = []
    ) {
        self.identity = identity
        self.details = details
        self.featuredAccounts = featuredAccounts
    }
}

struct PublishedFeaturedSocialAccount: Decodable, Hashable {
    let platform: CosignSocialPlatform
    let display_handle: String?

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
    static func load(handle: String) async throws -> PublishedProfile? {
        guard !handle.isEmpty, handle.count <= 80,
              handle == handle.trimmingCharacters(in: .whitespacesAndNewlines) else {
            return nil
        }
        let client = try CosignBackend.publicClient
        let identity: PublishedProfileIdentity? = try await client
            .from("profiles")
            .select("id,kind,handle,display_name,avatar_path,bio,published_at")
            .eq("handle", value: handle)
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
            let featured = try await CreatorAccountSettingsService.listPublic(handle: handle)
            return PublishedProfile(identity: identity, details: .creator(details), featuredAccounts: featured)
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
