import Foundation
import Supabase

enum OnboardingDraftError: Error {
    case invalidRevision
    case changedOrUnavailable
    case unconfirmed
}

private protocol OnboardingDraftRecord {
    var profile_id: UUID { get }
    var current_screen: String { get }
    var revision: Int64 { get }
}

private func draftValue(_ value: String?) -> AnyJSON {
    value.map(AnyJSON.string) ?? .null
}

private func draftArray(_ values: [String]) -> AnyJSON {
    .array(values.map(AnyJSON.string))
}

struct CreatorOnboardingDraftFields: Equatable {
    let currentScreen: String
    let avatarPath: String?
    let experience: String?
    let campaignTypes: [String]
    let bio: String?
    let niches: [String]
    let creativeSignature: [String]
    let workExampleURLs: [String]

    fileprivate var payload: JSONObject {
        [
            "current_screen": .string(currentScreen),
            "avatar_path": draftValue(avatarPath),
            "experience": draftValue(experience),
            "campaign_types": draftArray(campaignTypes),
            "bio": draftValue(bio),
            "niches": draftArray(niches),
            "creative_signature": draftArray(creativeSignature),
            "work_example_urls": draftArray(workExampleURLs)
        ]
    }
}

struct BrandOnboardingDraftFields: Equatable {
    let currentScreen: String
    let logoPath: String?
    let workEmail: String?
    let website: String?
    let phone: String?
    let yearsInBusiness: Int?
    let industry: String?
    let about: String?
    let campaignTypes: [String]
    let partnershipGoal: String?

    fileprivate var payload: JSONObject {
        [
            "current_screen": .string(currentScreen),
            "logo_path": draftValue(logoPath),
            "work_email": draftValue(workEmail),
            "website": draftValue(website),
            "phone": draftValue(phone),
            "years_in_business": yearsInBusiness.map(AnyJSON.integer) ?? .null,
            "industry": draftValue(industry),
            "about": draftValue(about),
            "campaign_types": draftArray(campaignTypes),
            "partnership_goal": draftValue(partnershipGoal)
        ]
    }
}

struct CreatorOnboardingDraft: Decodable {
    let profile_id: UUID
    let current_screen: String
    let avatar_path: String?
    let experience: String?
    let campaign_types: [String]
    let bio: String?
    let niches: [String]
    let creative_signature: [String]
    let work_example_urls: [String]
    let revision: Int64
}

extension CreatorOnboardingDraft: OnboardingDraftRecord {}

struct BrandOnboardingDraft: Decodable {
    let profile_id: UUID
    let current_screen: String
    let logo_path: String?
    let work_email: String?
    let website: String?
    let phone: String?
    let years_in_business: Int?
    let industry: String?
    let about: String?
    let campaign_types: [String]
    let partnership_goal: String?
    let revision: Int64
}

extension BrandOnboardingDraft: OnboardingDraftRecord {}

private struct CompleteOnboardingParameters: Encodable {
    let p_profile_id: UUID
    let p_expected_revision: Int64
    let p_request_id: UUID
}

private struct BrandWorkEmailVerificationParameters: Encodable {
    let p_profile_id: UUID
}

enum OnboardingDraftService {
    static func ensureCreator(profileID: UUID) async throws -> CreatorOnboardingDraft {
        if let existing = try await loadCreator(profileID: profileID) { return existing }
        let fields = CreatorOnboardingDraftFields(
            currentScreen: "CON-ONB-001", avatarPath: nil, experience: nil,
            campaignTypes: [], bio: nil, niches: [], creativeSignature: [], workExampleURLs: []
        )
        do {
            return try await saveCreator(profileID: profileID, expectedRevision: 0, fields: fields)
        } catch OnboardingDraftError.changedOrUnavailable {
            guard let raced = try await loadCreator(profileID: profileID) else {
                throw OnboardingDraftError.changedOrUnavailable
            }
            return raced
        }
    }

    static func ensureBrand(profileID: UUID) async throws -> BrandOnboardingDraft {
        if let existing = try await loadBrand(profileID: profileID) { return existing }
        let fields = BrandOnboardingDraftFields(
            currentScreen: "BR-ONB-001", logoPath: nil, workEmail: nil,
            website: nil, phone: nil, yearsInBusiness: nil, industry: nil,
            about: nil, campaignTypes: [], partnershipGoal: nil
        )
        do {
            return try await saveBrand(profileID: profileID, expectedRevision: 0, fields: fields)
        } catch OnboardingDraftError.changedOrUnavailable {
            guard let raced = try await loadBrand(profileID: profileID) else {
                throw OnboardingDraftError.changedOrUnavailable
            }
            return raced
        }
    }

    // The caller retains requestID for an exact retry after an unknown result.
    static func completeCreator(
        profileID: UUID,
        expectedRevision: Int64,
        requestID: UUID
    ) async throws -> UUID {
        try await complete(
            "complete_creator_onboarding",
            profileID: profileID,
            expectedRevision: expectedRevision,
            requestID: requestID
        )
    }

    static func completeBrand(
        profileID: UUID,
        expectedRevision: Int64,
        requestID: UUID
    ) async throws -> UUID {
        try await complete(
            "complete_brand_onboarding",
            profileID: profileID,
            expectedRevision: expectedRevision,
            requestID: requestID
        )
    }

    static func isBrandWorkEmailVerified(profileID: UUID) async throws -> Bool {
        try await CosignBackend.client
            .rpc("brand_work_email_is_verified", params: BrandWorkEmailVerificationParameters(
                p_profile_id: profileID
            ))
            .execute()
            .value
    }

    static func loadCreator(profileID: UUID) async throws -> CreatorOnboardingDraft? {
        try await load(table: "creator_onboarding_drafts", profileID: profileID)
    }

    static func loadBrand(profileID: UUID) async throws -> BrandOnboardingDraft? {
        try await load(table: "brand_onboarding_drafts", profileID: profileID)
    }

    static func saveCreator(
        profileID: UUID,
        expectedRevision: Int64,
        fields: CreatorOnboardingDraftFields
    ) async throws -> CreatorOnboardingDraft {
        try await save(
            table: "creator_onboarding_drafts",
            profileID: profileID,
            expectedRevision: expectedRevision,
            currentScreen: fields.currentScreen,
            payload: fields.payload
        )
    }

    static func saveBrand(
        profileID: UUID,
        expectedRevision: Int64,
        fields: BrandOnboardingDraftFields
    ) async throws -> BrandOnboardingDraft {
        try await save(
            table: "brand_onboarding_drafts",
            profileID: profileID,
            expectedRevision: expectedRevision,
            currentScreen: fields.currentScreen,
            payload: fields.payload
        )
    }

    private static func load<T: Decodable>(table: String, profileID: UUID) async throws -> T? {
        try await CosignBackend.client
            .from(table)
            .select()
            .eq("profile_id", value: profileID.uuidString)
            .maybeSingle()
            .execute()
            .value
    }

    private static func complete(
        _ operation: String,
        profileID: UUID,
        expectedRevision: Int64,
        requestID: UUID
    ) async throws -> UUID {
        guard expectedRevision > 0 else { throw OnboardingDraftError.invalidRevision }
        let result: UUID = try await CosignBackend.client
            .rpc(operation, params: CompleteOnboardingParameters(
                p_profile_id: profileID,
                p_expected_revision: expectedRevision,
                p_request_id: requestID
            ))
            .execute()
            .value
        guard result == profileID else { throw OnboardingDraftError.changedOrUnavailable }
        return result
    }

    private static func save<T: Decodable & OnboardingDraftRecord>(
        table: String,
        profileID: UUID,
        expectedRevision: Int64,
        currentScreen: String,
        payload: JSONObject
    ) async throws -> T {
        guard expectedRevision >= 0, expectedRevision < Int64.max else {
            throw OnboardingDraftError.invalidRevision
        }

        if expectedRevision == 0 {
            let user = try await CosignBackend.client.auth.user()
            var insertPayload = payload
            insertPayload["profile_id"] = .string(profileID.uuidString)
            insertPayload["owner_user_id"] = .string(user.id.uuidString)
            do {
                let result: T = try await CosignBackend.client
                    .from(table)
                    .insert(insertPayload)
                    .select()
                    .single()
                    .execute()
                    .value
                guard result.profile_id == profileID,
                      result.current_screen == currentScreen,
                      result.revision == 1 else {
                    throw OnboardingDraftError.unconfirmed
                }
                return result
            } catch let error as PostgrestError where error.code == "23505" {
                throw OnboardingDraftError.changedOrUnavailable
            }
        }

        let result: T? = try await CosignBackend.client
            .from(table)
            .update(payload)
            .eq("profile_id", value: profileID.uuidString)
            .eq("revision", value: String(expectedRevision))
            .select()
            .maybeSingle()
            .execute()
            .value
        guard let result else {
            throw OnboardingDraftError.changedOrUnavailable
        }
        guard result.profile_id == profileID,
              result.current_screen == currentScreen,
              result.revision == expectedRevision + 1 else {
            throw OnboardingDraftError.unconfirmed
        }
        return result
    }
}
