import Foundation
import Supabase

enum PublicProfileTextRejection: String, LocalizedError {
    case identity = "profile_public_identity_filtered"
    case content = "profile_public_content_filtered"

    init?(postgresCode: String?, message: String) {
        guard postgresCode == "22023" else { return nil }
        self.init(rawValue: message)
    }

    var errorDescription: String? {
        switch self {
        case .identity:
            "Edit your public name or handle to follow Cosign’s Community Guidelines."
        case .content:
            "Review your public profile text for compliance with Cosign’s Community Guidelines. Your changes are still here."
        }
    }
}

enum OnboardingDraftError: LocalizedError {
    case invalidRevision
    case changedOrUnavailable
    case unconfirmed
    case verifiedSocialConnectionRequired
    case accountChanged

    var errorDescription: String? {
        switch self {
        case .invalidRevision:
            "This setup can’t be saved from its current revision. Reload it and try again."
        case .changedOrUnavailable:
            "Your saved setup changed or is no longer available. Reload to continue."
        case .unconfirmed:
            "Cosign couldn’t confirm that save. Check your connection and try again."
        case .verifiedSocialConnectionRequired:
            "Connect and verify a social account before completing Creator setup."
        case .accountChanged:
            "The signed-in account changed. Reopen onboarding and try again."
        }
    }
}

struct OnboardingProfileIdentity: Decodable, Sendable {
    let id: UUID
    let owner_user_id: UUID
    let handle: String
    let display_name: String
    let kind: String
    let published_at: String?
    let profile_revision: Int64
}

private struct OnboardingProfileIdentityUpdate: Encodable, Sendable {
    let p_profile_id: UUID
    let p_expected_revision: Int64
    let p_handle: String
    let p_display_name: String
    let p_workspace_id: UUID?
}

private protocol OnboardingDraftRecord {
    var profile_id: UUID { get }
    var owner_user_id: UUID { get }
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
    let owner_user_id: UUID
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
    let owner_user_id: UUID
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

private struct BrandWorkEmailVerificationSendRequest: Encodable {
    let action = "send"
    let profile_id: UUID
    let target = "ios"
}

private struct BrandWorkEmailVerificationConsumeRequest: Encodable {
    let action = "verify"
    let token: String
}

private struct BrandWorkEmailVerificationResponse: Decodable {
    let status: String?
    let error: String?
}

private struct BrandWorkEmailVerificationErrorResponse: Decodable {
    let error: String?
}

enum BrandWorkEmailVerificationError: LocalizedError {
    case authRequired
    case accountChanged
    case providerNotConfigured
    case rateLimited
    case emailChanged
    case alreadyVerified
    case invalidChallenge
    case deliveryFailed
    case unavailable
    case unconfirmed

    var errorDescription: String? {
        switch self {
        case .authRequired:
            "Sign in to the Cosign account that owns this Brand setup."
        case .accountChanged:
            "The signed-in account changed. Reopen onboarding and try again."
        case .providerNotConfigured:
            "Work-email delivery is not configured for this environment. Your saved setup is unchanged."
        case .rateLimited:
            "Too many verification requests were made. Wait before requesting another link."
        case .emailChanged:
            "The saved work email changed. Review your Brand details and request a new link."
        case .alreadyVerified:
            "This work email is already verified. Refresh its status to finish setup."
        case .invalidChallenge:
            "This link expired or was already used. Check your status in Brand setup before requesting another link."
        case .deliveryFailed:
            "The verification email could not be delivered. Your saved setup is unchanged; try again later."
        case .unavailable:
            "Work-email verification is temporarily unavailable. Try again later."
        case .unconfirmed:
            "Cosign couldn’t confirm the result. Check your status in Brand setup or reopen the same link."
        }
    }
}

enum BrandWorkEmailVerificationRetryPolicy {
    static func verify(_ attempt: () async throws -> Void) async throws {
        try Task.checkCancellation()
        do {
            try await attempt()
        } catch BrandWorkEmailVerificationError.unavailable {
            try Task.checkCancellation()
            do {
                try await attempt()
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                try Task.checkCancellation()
                // Before receipts were deployed, a committed verification
                // could already have consumed the link on the failed response.
                throw BrandWorkEmailVerificationError.unconfirmed
            }
        }
        try Task.checkCancellation()
    }
}

enum BrandWorkEmailVerificationAvailability {
    static func isEnabled(info: [String: Any], productionAuthAvailable: Bool) -> Bool {
        let environment = info["COSIGN_BACKEND_ENVIRONMENT"] as? String ?? ""
        if environment == "production" {
            return productionAuthAvailable && info["COSIGN_ENABLE_BRAND_WORK_EMAIL_VERIFICATION"] as? String == "YES"
        }

        let previewEnabled = (info["COSIGN_ENABLE_BRAND_WORK_EMAIL_VERIFICATION_PREVIEW"] as? String)
            .map { ["YES", "TRUE", "1"].contains($0.uppercased()) } ?? false
        return previewIsEnabled(
            featureFlag: previewEnabled,
            environment: environment,
            supabaseURL: info["COSIGN_SUPABASE_URL"] as? String ?? ""
        )
    }

    private static func previewIsEnabled(featureFlag: Bool, environment: String, supabaseURL: String) -> Bool {
        guard featureFlag, (environment == "development" || environment == "staging") else {
            return false
        }
        guard let components = URLComponents(string: supabaseURL),
              components.user == nil,
              components.password == nil,
              components.query == nil,
              components.fragment == nil,
              components.path.isEmpty || components.path == "/",
              let scheme = components.scheme?.lowercased(),
              let host = components.host?.lowercased() else {
            return false
        }

        switch environment {
        case "staging":
            return scheme == "https"
                && SupabaseBackendHostPolicy.isStagingHost(host)
                && components.port == nil
        case "development":
            return (scheme == "http" || scheme == "https")
                && (host == "localhost" || host == "127.0.0.1")
                && components.port == 54321
        default:
            return false
        }
    }
}

enum OnboardingDraftService {
    private struct RequestContext {
        let authClient: SupabaseClient
        let requestClient: SupabaseClient
        let ownerID: UUID
    }

    static var brandWorkEmailVerificationEnabled: Bool {
        BrandWorkEmailVerificationAvailability.isEnabled(
            info: Bundle.main.infoDictionary ?? [:],
            productionAuthAvailable: CosignBackend.productionAuthAvailable
        )
    }

    static func ensureCreator(
        profileID: UUID, expectedOwnerID: UUID? = nil
    ) async throws -> CreatorOnboardingDraft {
        let context = try await requestContext(expectedOwnerID: expectedOwnerID)
        if let existing = try await loadCreator(profileID: profileID, context: context) { return existing }
        let fields = CreatorOnboardingDraftFields(
            currentScreen: "CON-ONB-001", avatarPath: nil, experience: nil,
            campaignTypes: [], bio: nil, niches: [], creativeSignature: [], workExampleURLs: []
        )
        do {
            return try await saveCreator(profileID: profileID, expectedRevision: 0, fields: fields, context: context)
        } catch OnboardingDraftError.changedOrUnavailable {
            guard let raced = try await loadCreator(profileID: profileID, context: context) else {
                throw OnboardingDraftError.changedOrUnavailable
            }
            return raced
        }
    }

    static func ensureBrand(
        profileID: UUID, expectedOwnerID: UUID? = nil
    ) async throws -> BrandOnboardingDraft {
        let context = try await requestContext(expectedOwnerID: expectedOwnerID)
        if let existing = try await loadBrand(profileID: profileID, context: context) { return existing }
        let fields = BrandOnboardingDraftFields(
            currentScreen: "BR-ONB-001", logoPath: nil, workEmail: nil,
            website: nil, phone: nil, yearsInBusiness: nil, industry: nil,
            about: nil, campaignTypes: [], partnershipGoal: nil
        )
        do {
            return try await saveBrand(profileID: profileID, expectedRevision: 0, fields: fields, context: context)
        } catch OnboardingDraftError.changedOrUnavailable {
            guard let raced = try await loadBrand(profileID: profileID, context: context) else {
                throw OnboardingDraftError.changedOrUnavailable
            }
            return raced
        }
    }

    // The caller retains requestID for an exact retry after an unknown result.
    static func completeCreator(
        profileID: UUID,
        expectedRevision: Int64,
        requestID: UUID,
        expectedOwnerID: UUID? = nil
    ) async throws -> UUID {
        let context = try await requestContext(expectedOwnerID: expectedOwnerID)
        do {
            return try await complete(
                .creator,
                profileID: profileID,
                expectedRevision: expectedRevision,
                requestID: requestID,
                context: context
            )
        } catch let error as PostgrestError where error.code == "40001" {
            throw OnboardingDraftError.changedOrUnavailable
        } catch let error as PostgrestError
            where error.code == "23505" && error.message == "onboarding_already_complete" {
            throw OnboardingDraftError.changedOrUnavailable
        } catch let error as PostgrestError
            where error.code == "22023" && error.message == "verified_social_connection_required" {
            throw OnboardingDraftError.verifiedSocialConnectionRequired
        }
    }

    static func completeBrand(
        profileID: UUID,
        expectedRevision: Int64,
        requestID: UUID,
        expectedOwnerID: UUID? = nil
    ) async throws -> UUID {
        let context = try await requestContext(expectedOwnerID: expectedOwnerID)
        do {
            return try await complete(
                .brand,
                profileID: profileID,
                expectedRevision: expectedRevision,
                requestID: requestID,
                context: context
            )
        } catch let error as PostgrestError
            where OnboardingCompletionRecoveryPolicy.shouldReloadDraft(
                postgresCode: error.code,
                message: error.message
            ) {
            throw OnboardingDraftError.changedOrUnavailable
        }
    }

    static func loadUnpublishedIdentity(
        profileID: UUID, expectedOwnerID: UUID, role: SignupRole
    ) async throws -> OnboardingProfileIdentity {
        let context = try await requestContext(expectedOwnerID: expectedOwnerID)
        try await verifyActiveOwner(context)
        let identity: OnboardingProfileIdentity = try await context.requestClient
            .from("profiles")
            .select("id,owner_user_id,handle,display_name,kind,published_at,profile_revision")
            .eq("id", value: profileID.uuidString)
            .eq("owner_user_id", value: expectedOwnerID.uuidString)
            .single()
            .execute()
            .value
        try await verifyActiveOwner(context)
        try Task.checkCancellation()
        guard identity.id == profileID, identity.owner_user_id == expectedOwnerID,
              identity.kind == role.rawValue, identity.published_at == nil,
              identity.profile_revision > 0, identity.profile_revision < Int64.max else {
            throw OnboardingDraftError.changedOrUnavailable
        }
        return identity
    }

    static func saveUnpublishedIdentity(
        _ identity: OnboardingProfileIdentity, workspaceID: UUID?, name: String, handle: String
    ) async throws {
        let context = try await requestContext(expectedOwnerID: identity.owner_user_id)
        try await verifyActiveOwner(context)
        try Task.checkCancellation()
        guard identity.published_at == nil, identity.profile_revision > 0,
              identity.profile_revision < Int64.max,
              identity.kind == (workspaceID == nil ? "creator" : "brand") else {
            throw OnboardingDraftError.changedOrUnavailable
        }
        let updated: Int64
        do {
            updated = try await context.requestClient
                .rpc("update_my_onboarding_profile_identity", params: OnboardingProfileIdentityUpdate(
                    p_profile_id: identity.id, p_expected_revision: identity.profile_revision,
                    p_handle: handle, p_display_name: name, p_workspace_id: workspaceID
                ))
                .execute()
                .value
        } catch {
            try await verifyActiveOwner(context)
            try Task.checkCancellation()
            throw error
        }
        try await verifyActiveOwner(context)
        try Task.checkCancellation()
        guard updated == identity.profile_revision || updated == identity.profile_revision + 1 else {
            throw OnboardingDraftError.unconfirmed
        }
    }

    static func isBrandWorkEmailVerified(
        profileID: UUID, expectedOwnerID: UUID? = nil
    ) async throws -> Bool {
        let context = try await requestContext(expectedOwnerID: expectedOwnerID)
        let verified: Bool = try await context.requestClient
            .rpc("brand_work_email_is_verified", params: BrandWorkEmailVerificationParameters(
                p_profile_id: profileID
            ))
            .execute()
            .value
        try await verifyActiveOwner(context)
        return verified
    }

    static func requestBrandWorkEmailVerification(
        profileID: UUID, expectedOwnerID: UUID? = nil
    ) async throws {
        guard brandWorkEmailVerificationEnabled else {
            throw BrandWorkEmailVerificationError.providerNotConfigured
        }

        let context: RequestContext
        do {
            context = try await requestContext(expectedOwnerID: expectedOwnerID)
        } catch OnboardingDraftError.accountChanged {
            throw BrandWorkEmailVerificationError.accountChanged
        } catch {
            throw BrandWorkEmailVerificationError.authRequired
        }
        do {
            try await verifyActiveOwner(context)
            let response: BrandWorkEmailVerificationResponse = try await context.requestClient.functions.invoke(
                "brand-work-email-verification",
                options: .init(body: BrandWorkEmailVerificationSendRequest(profile_id: profileID))
            )
            do {
                try await verifyActiveOwner(context)
            } catch {
                throw BrandWorkEmailVerificationError.accountChanged
            }
            guard response.status == "sent" else {
                throw BrandWorkEmailVerificationError.unavailable
            }
        } catch let error as BrandWorkEmailVerificationError {
            throw error
        } catch OnboardingDraftError.accountChanged {
            throw BrandWorkEmailVerificationError.accountChanged
        } catch let FunctionsError.httpError(_, data) {
            let response = try? JSONDecoder().decode(BrandWorkEmailVerificationErrorResponse.self, from: data)
            switch response?.error {
            case "auth_required": throw BrandWorkEmailVerificationError.authRequired
            case "provider_not_configured": throw BrandWorkEmailVerificationError.providerNotConfigured
            case "rate_limited": throw BrandWorkEmailVerificationError.rateLimited
            case "email_changed": throw BrandWorkEmailVerificationError.emailChanged
            case "already_verified": throw BrandWorkEmailVerificationError.alreadyVerified
            case "delivery_failed": throw BrandWorkEmailVerificationError.deliveryFailed
            default: throw BrandWorkEmailVerificationError.unavailable
            }
        } catch {
            throw BrandWorkEmailVerificationError.unavailable
        }
    }

    /// Verify a possession-based work-email challenge, including when signed out.
    /// The Edge Function hashes it server-side. Keep the token in the calling task.
    static func consumeBrandWorkEmailVerification(token: String) async throws {
        guard brandWorkEmailVerificationEnabled else {
            throw BrandWorkEmailVerificationError.providerNotConfigured
        }
        guard token.range(of: #"^[A-Za-z0-9_-]{43}$"#, options: .regularExpression) != nil else {
            throw BrandWorkEmailVerificationError.invalidChallenge
        }

        let client = try CosignBackend.publicClient
        let request = BrandWorkEmailVerificationConsumeRequest(token: token)
        try await BrandWorkEmailVerificationRetryPolicy.verify {
            do {
                let response: BrandWorkEmailVerificationResponse = try await client.functions.invoke(
                    "brand-work-email-verification", options: .init(body: request)
                )
                guard response.status == "verified" else { throw BrandWorkEmailVerificationError.unavailable }
            } catch let error as BrandWorkEmailVerificationError {
                throw error
            } catch let FunctionsError.httpError(_, data) {
                let response = try? JSONDecoder().decode(BrandWorkEmailVerificationErrorResponse.self, from: data)
                switch response?.error {
                case "already_verified": throw BrandWorkEmailVerificationError.alreadyVerified
                case "invalid_challenge": throw BrandWorkEmailVerificationError.invalidChallenge
                case "email_changed": throw BrandWorkEmailVerificationError.emailChanged
                case "provider_not_configured": throw BrandWorkEmailVerificationError.providerNotConfigured
                default: throw BrandWorkEmailVerificationError.unavailable
                }
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                throw BrandWorkEmailVerificationError.unavailable
            }
        }
    }

    static func loadCreator(
        profileID: UUID, expectedOwnerID: UUID? = nil
    ) async throws -> CreatorOnboardingDraft? {
        let context = try await requestContext(expectedOwnerID: expectedOwnerID)
        return try await load(table: "creator_onboarding_drafts", profileID: profileID, context: context)
    }

    static func loadBrand(
        profileID: UUID, expectedOwnerID: UUID? = nil
    ) async throws -> BrandOnboardingDraft? {
        let context = try await requestContext(expectedOwnerID: expectedOwnerID)
        return try await load(table: "brand_onboarding_drafts", profileID: profileID, context: context)
    }

    private static func loadCreator(
        profileID: UUID, context: RequestContext
    ) async throws -> CreatorOnboardingDraft? {
        try await load(table: "creator_onboarding_drafts", profileID: profileID, context: context)
    }

    private static func loadBrand(
        profileID: UUID, context: RequestContext
    ) async throws -> BrandOnboardingDraft? {
        try await load(table: "brand_onboarding_drafts", profileID: profileID, context: context)
    }

    static func saveCreator(
        profileID: UUID,
        expectedRevision: Int64,
        fields: CreatorOnboardingDraftFields,
        expectedOwnerID: UUID? = nil
    ) async throws -> CreatorOnboardingDraft {
        let context = try await requestContext(expectedOwnerID: expectedOwnerID)
        return try await saveCreator(
            profileID: profileID, expectedRevision: expectedRevision, fields: fields, context: context
        )
    }

    private static func saveCreator(
        profileID: UUID,
        expectedRevision: Int64,
        fields: CreatorOnboardingDraftFields,
        context: RequestContext
    ) async throws -> CreatorOnboardingDraft {
        try await save(
            table: "creator_onboarding_drafts",
            profileID: profileID,
            expectedRevision: expectedRevision,
            currentScreen: fields.currentScreen,
            payload: fields.payload,
            context: context
        )
    }

    static func saveBrand(
        profileID: UUID,
        expectedRevision: Int64,
        fields: BrandOnboardingDraftFields,
        expectedOwnerID: UUID? = nil
    ) async throws -> BrandOnboardingDraft {
        let context = try await requestContext(expectedOwnerID: expectedOwnerID)
        return try await saveBrand(
            profileID: profileID, expectedRevision: expectedRevision, fields: fields, context: context
        )
    }

    private static func saveBrand(
        profileID: UUID,
        expectedRevision: Int64,
        fields: BrandOnboardingDraftFields,
        context: RequestContext
    ) async throws -> BrandOnboardingDraft {
        try await save(
            table: "brand_onboarding_drafts",
            profileID: profileID,
            expectedRevision: expectedRevision,
            currentScreen: fields.currentScreen,
            payload: fields.payload,
            context: context
        )
    }

    private static func load<T: Decodable & OnboardingDraftRecord>(
        table: String, profileID: UUID, context: RequestContext
    ) async throws -> T? {
        try await verifyActiveOwner(context)
        let row: T? = try await context.requestClient
            .from(table)
            .select()
            .eq("profile_id", value: profileID.uuidString)
            .maybeSingle()
            .execute()
            .value
        try await verifyActiveOwner(context)
        guard let row else { return nil }
        guard row.owner_user_id == context.ownerID else {
            throw OnboardingDraftError.changedOrUnavailable
        }
        return row
    }

    private enum CompletionKind: String {
        case creator
        case brand
    }

    private static func complete(
        _ kind: CompletionKind,
        profileID: UUID,
        expectedRevision: Int64,
        requestID: UUID,
        context: RequestContext
    ) async throws -> UUID {
        guard expectedRevision > 0 else { throw OnboardingDraftError.invalidRevision }
        try await verifyActiveOwner(context)
        try Task.checkCancellation()
        let result: UUID
        do {
            result = try await context.requestClient
                .rpc("complete_\(kind.rawValue)_onboarding", params: CompleteOnboardingParameters(
                    p_profile_id: profileID,
                    p_expected_revision: expectedRevision,
                    p_request_id: requestID
                ))
                .execute()
                .value
        } catch {
            if let serverError = error as? PostgrestError,
               let rejection = PublicProfileTextRejection(postgresCode: serverError.code, message: serverError.message) {
                try await verifyActiveOwner(context)
                try Task.checkCancellation()
                throw rejection
            }
            return try await OnboardingCompletionRecoveryPolicy.recoverProfile(
                profileID: profileID,
                after: error,
                httpStatus: (error as? HTTPError)?.response.statusCode,
                verifyOwner: { try await verifyActiveOwner(context) },
                readReadyProfile: {
                    try await readReadyProfile(kind, profileID: profileID, ownerID: context.ownerID)
                }
            )
        }
        try await verifyActiveOwner(context)
        try Task.checkCancellation()
        guard result == profileID else { throw OnboardingDraftError.changedOrUnavailable }
        return result
    }

    private static func readReadyProfile(
        _ kind: CompletionKind, profileID: UUID, ownerID: UUID
    ) async throws -> UUID? {
        // Use the same readiness checks as a fresh launch, including active workspace access.
        let identities = try await IdentityService.loadAccountSignupIdentities()
        guard identities.ownerUserID == ownerID else { throw OnboardingDraftError.accountChanged }
        switch kind {
        case .creator:
            guard identities.creator?.profileID == profileID,
                  case .ready(let readyProfileID) = try await OnboardingResumeService.creator(
                    knownIdentities: identities
                  ) else { return nil }
            return readyProfileID
        case .brand:
            guard let workspace = identities.brands.first(where: { $0.profileID == profileID }),
                  case .ready(let workspaceID, let readyProfileID, _) = try await OnboardingResumeService.brand(
                    selectedWorkspaceID: workspace.workspaceID, knownIdentities: identities
                  ),
                  workspaceID == workspace.workspaceID else { return nil }
            return readyProfileID
        }
    }

    private static func save<T: Decodable & OnboardingDraftRecord>(
        table: String,
        profileID: UUID,
        expectedRevision: Int64,
        currentScreen: String,
        payload: JSONObject,
        context: RequestContext
    ) async throws -> T {
        guard expectedRevision >= 0, expectedRevision < Int64.max else {
            throw OnboardingDraftError.invalidRevision
        }

        if expectedRevision == 0 {
            try await verifyActiveOwner(context)
            var insertPayload = payload
            insertPayload["profile_id"] = .string(profileID.uuidString)
            insertPayload["owner_user_id"] = .string(context.ownerID.uuidString)
            do {
                let result: T = try await context.requestClient
                    .from(table)
                    .insert(insertPayload)
                    .select()
                    .single()
                    .execute()
                    .value
                try await verifyActiveOwner(context)
                guard result.profile_id == profileID,
                      result.owner_user_id == context.ownerID,
                      result.current_screen == currentScreen,
                      result.revision == 1 else {
                    throw OnboardingDraftError.unconfirmed
                }
                return result
            } catch let error as PostgrestError where error.code == "23505" {
                throw OnboardingDraftError.changedOrUnavailable
            }
        }

        try await verifyActiveOwner(context)
        let result: T? = try await context.requestClient
            .from(table)
            .update(payload)
            .eq("profile_id", value: profileID.uuidString)
            .eq("revision", value: String(expectedRevision))
            .select()
            .maybeSingle()
            .execute()
            .value
        try await verifyActiveOwner(context)
        guard let result else {
            throw OnboardingDraftError.changedOrUnavailable
        }
        guard result.profile_id == profileID,
              result.owner_user_id == context.ownerID,
              result.current_screen == currentScreen,
              result.revision == expectedRevision + 1 else {
            throw OnboardingDraftError.unconfirmed
        }
        return result
    }

    private static func requestContext(expectedOwnerID: UUID? = nil) async throws -> RequestContext {
        let authClient = try CosignBackend.client
        let session = try await authClient.auth.session
        guard !session.accessToken.isEmpty,
              expectedOwnerID == nil || session.user.id == expectedOwnerID else {
            throw OnboardingDraftError.accountChanged
        }
        return RequestContext(
            authClient: authClient,
            requestClient: try CosignBackend.client(accessToken: session.accessToken),
            ownerID: session.user.id
        )
    }

    private static func verifyActiveOwner(_ context: RequestContext) async throws {
        guard let activeSession = try? await context.authClient.auth.session,
              activeSession.user.id == context.ownerID else {
            throw OnboardingDraftError.accountChanged
        }
    }
}
