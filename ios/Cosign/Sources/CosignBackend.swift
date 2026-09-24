import Foundation
import Supabase

enum CosignBackend {
    // The publishable key is public client configuration. Never use a secret
    // or service-role key in an app binary.
    static let client = SupabaseClient(
        supabaseURL: URL(string: "https://hecmarjdbxnconcipnxp.supabase.co")!,
        supabaseKey: "sb_publishable_zGQMsWIAh4ZABZix3zbuEA_gCCqETbl"
    )
}

private struct BeginSignupParameters: Encodable {
    let p_handle: String
    let p_display_name: String
}

private struct BrandWorkspaceReference: Decodable {
    let id: UUID
    let profile_id: UUID
}

private struct CreatorAccountReference: Decodable {
    let profile_id: UUID
    let onboarding_state: String
}

struct CreatorSignupIdentity {
    let profileID: UUID
}

struct BrandSignupIdentity {
    let workspaceID: UUID
    let profileID: UUID
}

struct OwnedSignupIdentities {
    struct Creator {
        let profileID: UUID
        let onboardingState: String
    }

    let creator: Creator?
    let brands: [BrandSignupIdentity]
}

enum EmailSignupOutcome {
    case confirmationRequired
    case authenticated(userID: UUID)
}

enum EmailAuthService {
    // Redirects must be configured for the final bundle ID and registered in
    // Supabase before this is called from a user-facing screen.
    static func signUp(
        email: String,
        password: String,
        redirectTo: URL
    ) async throws -> EmailSignupOutcome {
        let response = try await CosignBackend.client.auth.signUp(
            email: email.trimmingCharacters(in: .whitespacesAndNewlines),
            password: password,
            redirectTo: redirectTo
        )
        guard let session = response.session else {
            return .confirmationRequired
        }
        return .authenticated(userID: session.user.id)
    }

    static func signIn(email: String, password: String) async throws -> UUID {
        let session = try await CosignBackend.client.auth.signIn(
            email: email.trimmingCharacters(in: .whitespacesAndNewlines),
            password: password
        )
        return session.user.id
    }

    static func signOut() async throws {
        try await CosignBackend.client.auth.signOut()
    }
}

enum IdentityService {
    static func loadOwnedSignupIdentities() async throws -> OwnedSignupIdentities {
        let user = try await CosignBackend.client.auth.user()
        let creator: CreatorAccountReference? = try await CosignBackend.client
            .from("creator_accounts")
            .select("profile_id, onboarding_state")
            .eq("user_id", value: user.id.uuidString)
            .maybeSingle()
            .execute()
            .value
        let brands: [BrandWorkspaceReference] = try await CosignBackend.client
            .from("brand_workspaces")
            .select("id, profile_id")
            .eq("created_by_user_id", value: user.id.uuidString)
            .execute()
            .value
        return OwnedSignupIdentities(
            creator: creator.map {
                .init(profileID: $0.profile_id, onboardingState: $0.onboarding_state)
            },
            brands: brands.map { .init(workspaceID: $0.id, profileID: $0.profile_id) }
        )
    }

    static func beginCreatorSignup(
        handle: String,
        displayName: String
    ) async throws -> CreatorSignupIdentity {
        let profileID = try await beginSignup(
            "begin_creator_signup",
            handle: handle,
            displayName: displayName
        )
        return CreatorSignupIdentity(profileID: profileID)
    }

    static func beginBrandSignup(
        handle: String,
        displayName: String
    ) async throws -> BrandSignupIdentity {
        let workspaceID = try await beginSignup(
            "begin_brand_signup",
            handle: handle,
            displayName: displayName
        )
        // The brand RPC returns a workspace ID; drafts require its profile ID.
        let workspace: BrandWorkspaceReference = try await CosignBackend.client
            .from("brand_workspaces")
            .select("id, profile_id")
            .eq("id", value: workspaceID.uuidString)
            .single()
            .execute()
            .value
        return BrandSignupIdentity(workspaceID: workspace.id, profileID: workspace.profile_id)
    }

    private static func beginSignup(
        _ operation: String,
        handle: String,
        displayName: String
    ) async throws -> UUID {
        let issues = OnboardingValidation.identity(handle: handle, displayName: displayName)
        guard issues.isEmpty else { throw OnboardingValidationError(issues: issues) }

        let parameters = BeginSignupParameters(
            p_handle: handle.trimmingCharacters(in: .whitespacesAndNewlines),
            p_display_name: displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        )
        let id: UUID = try await CosignBackend.client
            .rpc(operation, params: parameters)
            .execute()
            .value
        return id
    }
}
