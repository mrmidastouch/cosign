import Foundation
import Supabase

// Public profile reads must never inherit the account owner's Keychain session.
// This store cannot retrieve a session, so a separate client uses the anon role.
private struct PublicReadAuthStorage: AuthLocalStorage {
    func store(key: String, value: Data) throws {}
    func retrieve(key: String) throws -> Data? { nil }
    func remove(key: String) throws {}
}

enum CosignBackend {
    enum ConfigurationError: Error {
        case missing
        case invalidEnvironment
        case invalidURL
        case environmentMismatch
        case invalidPublishableKey
    }

    private struct Configuration {
        let url: URL
        let publishableKey: String
    }

    private static let configuration: Result<Configuration, Error> = {
        let info = Bundle.main.infoDictionary ?? [:]
        guard let environment = info["COSIGN_BACKEND_ENVIRONMENT"] as? String,
              let urlString = info["COSIGN_SUPABASE_URL"] as? String,
              let key = info["COSIGN_SUPABASE_PUBLISHABLE_KEY"] as? String,
              !urlString.isEmpty, !key.isEmpty else {
            return .failure(ConfigurationError.missing)
        }
        guard ["development", "staging", "production"].contains(environment) else {
            return .failure(ConfigurationError.invalidEnvironment)
        }
        guard let url = URL(string: urlString),
              let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let host = components.host else {
            return .failure(ConfigurationError.invalidURL)
        }
        let isLocal = host == "localhost" || host == "127.0.0.1"
        guard !isLocal || environment == "development" else {
            return .failure(ConfigurationError.environmentMismatch)
        }
        guard (isLocal || components.scheme == "https"),
              (environment != "production" || components.scheme == "https") else {
            return .failure(ConfigurationError.invalidURL)
        }
        let productionHost = "hecmarjdbxnconcipnxp.supabase.co"
        guard (host == productionHost) == (environment == "production") else {
            return .failure(ConfigurationError.environmentMismatch)
        }
        // A publishable key may be embedded in a client binary. A secret or
        // service-role key must never be supplied here.
        guard key.hasPrefix("sb_publishable_") else {
            return .failure(ConfigurationError.invalidPublishableKey)
        }
        return .success(Configuration(url: url, publishableKey: key))
    }()

    private static let configuredClient: Result<SupabaseClient, Error> = {
        configuration.map {
            // Keep startup aligned with Supabase Swift's next auth-event behavior.
            // Account routing still validates the user through Auth before opening a workspace.
            SupabaseClient(
                supabaseURL: $0.url,
                supabaseKey: $0.publishableKey,
                options: SupabaseClientOptions(auth: .init(
                    emitLocalSessionAsInitialSession: true
                ))
            )
        }
    }()

    private static let configuredPublicClient: Result<SupabaseClient, Error> = {
        configuration.map {
            SupabaseClient(
                supabaseURL: $0.url,
                supabaseKey: $0.publishableKey,
                options: SupabaseClientOptions(auth: .init(
                    storage: PublicReadAuthStorage(),
                    storageKey: "cosign.public.read",
                    autoRefreshToken: false,
                    emitLocalSessionAsInitialSession: true
                ))
            )
        }
    }()

    static var client: SupabaseClient {
        get throws { try configuredClient.get() }
    }

    static var productionAuthAvailable: Bool {
        guard (Bundle.main.infoDictionary?["COSIGN_BACKEND_ENVIRONMENT"] as? String) == "production" else {
            return false
        }
        return (try? configuration.get()) != nil
    }

    static var publicClient: SupabaseClient {
        get throws { try configuredPublicClient.get() }
    }
}

private struct BeginSignupParameters: Encodable {
    let p_handle: String
    let p_display_name: String
}

private struct BrandWorkspaceReference: Decodable {
    let id: UUID
    let profile_id: UUID
}

private struct BrandMembershipReference: Decodable {
    let workspace_id: UUID
}

private struct CreatorAccountReference: Decodable {
    let profile_id: UUID
    let onboarding_state: String
}

private struct SignupProfileReference: Decodable {
    let id: UUID
    let kind: String
    let handle: String
    let display_name: String
}

enum SignupIdentityMismatchError: Error {
    case existingDetails
}

enum SignupRoleConflictError: Error {
    case alreadyAssigned
}

struct CreatorSignupIdentity: Sendable {
    let profileID: UUID
}

struct BrandSignupIdentity: Sendable {
    let workspaceID: UUID
    let profileID: UUID
}

struct AccountSignupIdentities {
    struct Creator {
        let profileID: UUID
        let onboardingState: String
    }

    let creator: Creator?
    let brands: [BrandSignupIdentity]
    let hasBrandRole: Bool
    let hasStaffRole: Bool

    var role: CosignAccountRole {
        if (creator != nil && hasBrandRole) || (hasStaffRole && (creator != nil || hasBrandRole)) {
            return .conflict
        }
        if hasStaffRole { return .staff }
        if creator != nil { return .creator }
        if hasBrandRole { return .brand }
        return .unassigned
    }
}

enum CosignAccountRole: Equatable {
    case creator
    case brand
    case staff
    case conflict
    case unassigned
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

    static func resendSignupConfirmation(email: String, redirectTo: URL) async throws {
        try await CosignBackend.client.auth.resend(
            email: email.trimmingCharacters(in: .whitespacesAndNewlines),
            type: .signup,
            emailRedirectTo: redirectTo
        )
    }

    static func signIn(email: String, password: String) async throws -> UUID {
        let session = try await CosignBackend.client.auth.signIn(
            email: email.trimmingCharacters(in: .whitespacesAndNewlines),
            password: password
        )
        return session.user.id
    }

    static func requestPasswordRecovery(email: String, redirectTo: URL) async throws {
        try await CosignBackend.client.auth.resetPasswordForEmail(
            email.trimmingCharacters(in: .whitespacesAndNewlines),
            redirectTo: redirectTo
        )
    }

    static func requestCurrentUserPasswordRecovery(redirectTo: URL) async throws {
        let user = try await CosignBackend.client.auth.user()
        guard let email = user.email?.trimmingCharacters(in: .whitespacesAndNewlines), !email.isEmpty else {
            throw EmailRecoveryError.emailUnavailable
        }
        try await requestPasswordRecovery(email: email, redirectTo: redirectTo)
    }

    static func updateRecoveredPassword(_ password: String) async throws {
        let client = try CosignBackend.client
        let currentUser = try await client.auth.user()
        let updatedUser = try await client.auth.update(user: UserAttributes(password: password))
        guard updatedUser.id == currentUser.id else {
            throw EmailRecoveryError.userMismatch
        }
    }

    static func signOut() async throws {
        try await CosignBackend.client.auth.signOut()
    }

    static func signOutRecoverySession() async throws {
        try await CosignBackend.client.auth.signOut(scope: .local)
    }
}

enum EmailRecoveryError: Error {
    case userMismatch
    case emailUnavailable
}

enum NativeEmailAuthConfiguration {
    private static var authPreviewEnabled: Bool {
        let info = Bundle.main.infoDictionary ?? [:]
        return info["COSIGN_ENABLE_ONBOARDING_PREVIEW"] as? String == "YES"
            && info["COSIGN_ENABLE_EMAIL_AUTH_PREVIEW"] as? String == "YES"
    }

    static var accountEntryEnabled: Bool {
        authPreviewEnabled || CosignBackend.productionAuthAvailable
    }

    static var usesPreviewConfiguration: Bool { authPreviewEnabled }

    private static func featureEnabled(previewKey: String, productionKey: String) -> Bool {
        let info = Bundle.main.infoDictionary ?? [:]
        if authPreviewEnabled {
            return info[previewKey] as? String == "YES"
        }
        return CosignBackend.productionAuthAvailable && info[productionKey] as? String == "YES"
    }

    static var recoveryEnabled: Bool {
        featureEnabled(
            previewKey: "COSIGN_ENABLE_EMAIL_RECOVERY_PREVIEW",
            productionKey: "COSIGN_ENABLE_EMAIL_RECOVERY"
        )
            && recoveryRedirectURL != nil
    }

    static var signupEnabled: Bool {
        featureEnabled(
            previewKey: "COSIGN_ENABLE_EMAIL_SIGNUP_PREVIEW",
            productionKey: "COSIGN_ENABLE_EMAIL_SIGNUP"
        )
            && signupConfirmationRedirectURL != nil
    }

    static var recoveryRedirectURL: URL? {
        callbackURL(path: "/recovery")
    }

    static var signupConfirmationRedirectURL: URL? {
        callbackURL(path: "/signup-confirmation")
    }

    private static func callbackURL(path: String) -> URL? {
        NativeAuthCallbackURL.make(
            bundleIdentifier: Bundle.main.bundleIdentifier,
            path: path
        )
    }

    static func callbackKind(for url: URL) -> NativeEmailAuthCallbackKind? {
        guard accountEntryEnabled,
              let expected = callbackURL(path: "/recovery"),
              let incoming = URLComponents(url: url, resolvingAgainstBaseURL: false),
              incoming.scheme?.lowercased() == expected.scheme?.lowercased(),
              incoming.host == expected.host,
              incoming.user == nil,
              incoming.password == nil,
              incoming.fragment == nil else { return nil }
        let kind: NativeEmailAuthCallbackKind
        switch incoming.path {
        case "/recovery" where recoveryEnabled:
            kind = .recovery
        case "/signup-confirmation" where signupEnabled:
            kind = .signupConfirmation
        default:
            return nil
        }
        let items = incoming.queryItems ?? []
        guard items.contains(where: { $0.name == "code" && !($0.value ?? "").isEmpty })
                || items.contains(where: { ["error", "error_code", "error_description"].contains($0.name) }) else {
            return nil
        }
        return kind
    }
}

enum IdentityService {
    static func loadAccountSignupIdentities() async throws -> AccountSignupIdentities {
        let user = try await CosignBackend.client.auth.user()
        let creator: CreatorAccountReference? = try await CosignBackend.client
            .from("creator_accounts")
            .select("profile_id, onboarding_state")
            .eq("user_id", value: user.id.uuidString)
            .maybeSingle()
            .execute()
            .value
        // RLS limits this to workspaces the user can access through active membership.
        let brands: [BrandWorkspaceReference] = try await CosignBackend.client
            .from("brand_workspaces")
            .select("id, profile_id")
            .execute()
            .value
        let memberships: [BrandMembershipReference] = try await CosignBackend.client
            .from("brand_memberships")
            .select("workspace_id")
            .eq("user_id", value: user.id.uuidString)
            .limit(1)
            .execute()
            .value
        let hasStaffRole: Bool
        if staffWorkspaceSwitchEnabled {
            hasStaffRole = try await CosignBackend.client
                .rpc("has_current_staff_account")
                .execute()
                .value
        } else {
            hasStaffRole = false
        }
        return AccountSignupIdentities(
            creator: creator.map {
                .init(profileID: $0.profile_id, onboardingState: $0.onboarding_state)
            },
            brands: brands.map { .init(workspaceID: $0.id, profileID: $0.profile_id) },
            hasBrandRole: !brands.isEmpty || !memberships.isEmpty,
            hasStaffRole: hasStaffRole
        )
    }

    private static var staffWorkspaceSwitchEnabled: Bool {
        let value = Bundle.main.object(forInfoDictionaryKey: "COSIGN_ENABLE_STAFF_WORKSPACE_SWITCH")
        return value as? String == "YES" || value as? Bool == true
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
        try await verifySignupProfile(
            profileID,
            kind: "creator",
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
        try await verifySignupProfile(
            workspace.profile_id,
            kind: "brand",
            handle: handle,
            displayName: displayName
        )
        return BrandSignupIdentity(workspaceID: workspace.id, profileID: workspace.profile_id)
    }

    private static func verifySignupProfile(
        _ profileID: UUID,
        kind: String,
        handle: String,
        displayName: String
    ) async throws {
        let profile: SignupProfileReference = try await CosignBackend.client
            .from("profiles")
            .select("id, kind, handle, display_name")
            .eq("id", value: profileID.uuidString)
            .single()
            .execute()
            .value
        guard profile.id == profileID,
              profile.kind == kind,
              profile.handle == handle.trimmingCharacters(in: .whitespacesAndNewlines),
              profile.display_name == displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        else {
            throw SignupIdentityMismatchError.existingDetails
        }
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
        do {
            let id: UUID = try await CosignBackend.client
                .rpc(operation, params: parameters)
                .execute()
                .value
            return id
        } catch let error as PostgrestError
            where error.code == "P0001" && error.message == "account_role_conflict" {
            throw SignupRoleConflictError.alreadyAssigned
        }
    }
}
