import CryptoKit
import Foundation
import Security
import Supabase

// Public profile reads must never inherit the account owner's Keychain session.
// This store cannot retrieve a session, so a separate client uses the anon role.
private struct PublicReadAuthStorage: AuthLocalStorage {
    func store(key: String, value: Data) throws {}
    func retrieve(key: String) throws -> Data? { nil }
    func remove(key: String) throws {}
}

private final class EphemeralAuthStorage: AuthLocalStorage, @unchecked Sendable {
    private let lock = NSLock()
    private var values: [String: Data] = [:]

    func store(key: String, value: Data) throws {
        lock.lock()
        defer { lock.unlock() }
        values[key] = value
    }

    func retrieve(key: String) throws -> Data? {
        lock.lock()
        defer { lock.unlock() }
        return values[key]
    }

    func remove(key: String) throws {
        lock.lock()
        defer { lock.unlock() }
        values.removeValue(forKey: key)
    }
}

enum NativeEmailPKCEContext {
    @TaskLocal static var flow: NativeEmailAuthCallbackKind?

    // This is the verifier key used by the pinned Supabase Swift SDK. The
    // session key must still be shared with the app's Auth event listeners.
    private static let sdkVerifierSuffix = "-code-verifier"

    static func sdkVerifierKey(for authStorageKey: String) -> String {
        authStorageKey + sdkVerifierSuffix
    }

    static func storageKey(_ sdkKey: String) -> String {
        guard let flow, sdkKey.hasSuffix(sdkVerifierSuffix) else { return sdkKey }
        switch flow {
        case .signupConfirmation: return sdkKey + ".email-signup"
        case .recovery: return sdkKey + ".email-recovery"
        }
    }
}

actor NativeEmailPKCEOperations {
    static let shared = NativeEmailPKCEOperations()
    private var inProgress = false

    func perform<T: Sendable>(
        kind: NativeEmailAuthCallbackKind,
        _ operation: @Sendable () async throws -> T
    ) async throws -> T {
        guard !inProgress else { throw NativeEmailAuthCallbackError.requestInProgress }
        inProgress = true
        defer { inProgress = false }
        return try await NativeEmailPKCEContext.$flow.withValue(kind) {
            try await operation()
        }
    }
}

private struct NativeEmailVerifierKeychainStorage: AuthLocalStorage {
    private func query(_ key: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "com.cosign.email-auth-verifier",
            kSecAttrAccount as String: key,
        ]
    }

    func store(key: String, value: Data) throws {
        let item = query(key)
        var attributes = item
        attributes[kSecValueData as String] = value
        attributes[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let status = SecItemAdd(attributes as CFDictionary, nil)
        if status == errSecDuplicateItem {
            try check(SecItemUpdate(item as CFDictionary, [kSecValueData as String: value] as CFDictionary))
        } else {
            try check(status)
        }
    }

    func retrieve(key: String) throws -> Data? {
        var item = query(key)
        item[kSecReturnData as String] = true
        item[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(item as CFDictionary, &result)
        guard status != errSecItemNotFound else { return nil }
        try check(status)
        guard let data = result as? Data else {
            throw NSError(domain: NSOSStatusErrorDomain, code: Int(errSecDecode))
        }
        return data
    }

    func remove(key: String) throws {
        let status = SecItemDelete(query(key) as CFDictionary)
        if status != errSecItemNotFound { try check(status) }
    }

    private func check(_ status: OSStatus) throws {
        guard status == errSecSuccess else {
            throw NSError(domain: NSOSStatusErrorDomain, code: Int(status))
        }
    }
}

private final class AppAuthStorage: AuthLocalStorage, @unchecked Sendable {
    private let storage: any AuthLocalStorage
    private let emailVerifierStorage: any AuthLocalStorage
    private let lock = NSLock()
    private var revokedAppleSessions: [String: Set<EmailRecoverySessionPolicy.Identity>] = [:]

    init(storage: any AuthLocalStorage, emailVerifierStorage: any AuthLocalStorage) {
        self.storage = storage
        self.emailVerifierStorage = emailVerifierStorage
    }

    private func destination(for key: String) -> (store: any AuthLocalStorage, key: String) {
        let mapped = NativeEmailPKCEContext.storageKey(key)
        return (mapped == key ? storage : emailVerifierStorage, mapped)
    }

    func store(key: String, value: Data) throws {
        try lock.withLock {
            if let revoked = revokedAppleSessions[key],
               let session = try? JSONDecoder().decode(Session.self, from: value),
               revoked.contains(EmailAuthService.recoveryIdentity(session)) {
                return
            }
            let destination = destination(for: key)
            try destination.store.store(key: destination.key, value: value)
        }
    }

    func retrieve(key: String) throws -> Data? {
        try lock.withLock {
            let destination = destination(for: key)
            return try destination.store.retrieve(key: destination.key)
        }
    }

    func remove(key: String) throws {
        try lock.withLock {
            let destination = destination(for: key)
            try destination.store.remove(key: destination.key)
        }
    }

    func installStaffAssurance(
        _ verified: Session, key: String, expected: EmailRecoverySessionPolicy.Identity
    ) throws -> Bool {
        try lock.withLock {
            // Auth Swift stores the Codable Session at the configured key.
            guard let data = try storage.retrieve(key: key),
                  let current = try? JSONDecoder().decode(Session.self, from: data),
                  StaffSupportVerificationPolicy.acceptsSession(
                    expected: expected, current: current, verified: verified
                  ) else { return false }
            if StaffSupportVerificationPolicy.isElevated(current) { return true }
            try storage.store(key: key, value: JSONEncoder().encode(verified))
            return true
        }
    }

    func rememberAppleSession(_ candidate: Session, subject: String, key: String) throws {
        let expected = EmailAuthService.recoveryIdentity(candidate)
        guard expected.sessionID != nil, NativeAppleSessionRevocationPolicy.subject(for: candidate.user) == subject else {
            return
        }
        try lock.withLock {
            guard let active = try storedSession(key),
                  EmailAuthService.recoveryIdentity(active) == expected,
                  NativeAppleSessionRevocationPolicy.subject(for: active.user) == subject else { return }
            let binding = NativeAppleSessionRevocationPolicy.Binding(identity: expected, subject: subject)
            try storage.store(key: appleBindingKey(key), value: JSONEncoder().encode(binding))
        }
    }

    func appleCredentialCheck(key: String) throws -> NativeAppleSessionRevocationPolicy.Check? {
        try lock.withLock {
            guard let session = try storedSession(key) else { return nil }
            let marker = try storage.retrieve(key: appleBindingKey(key)).flatMap {
                try? JSONDecoder().decode(NativeAppleSessionRevocationPolicy.Binding.self, from: $0)
            }
            return NativeAppleSessionRevocationPolicy.check(for: session, marker: marker)
        }
    }

    func invalidateAppleSession(_ check: NativeAppleSessionRevocationPolicy.Check, key: String) throws -> String? {
        try lock.withLock {
            guard check.identity.sessionID != nil else { return nil }
            guard let active = try storedSession(key), check.identity == EmailAuthService.recoveryIdentity(active) else {
                // A refresh for the old session can return after an account switch.
                revokedAppleSessions[key, default: []].insert(check.identity)
                return nil
            }
            guard check.subject == NativeAppleSessionRevocationPolicy.subject(for: active.user) else { return nil }
            try storage.remove(key: key)
            // A refresh started before revocation can still try to store the old session.
            revokedAppleSessions[key, default: []].insert(check.identity)
            try? storage.remove(key: appleBindingKey(key))
            return active.accessToken
        }
    }

    private func storedSession(_ key: String) throws -> Session? {
        guard let data = try storage.retrieve(key: key) else { return nil }
        return try JSONDecoder().decode(Session.self, from: data)
    }

    private func appleBindingKey(_ sessionKey: String) -> String {
        sessionKey + ".apple-native-session"
    }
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
        let authStorageKey: String
    }

    private static let appAuthStorage = AppAuthStorage(
        storage: AuthClient.Configuration.defaultLocalStorage,
        emailVerifierStorage: NativeEmailVerifierKeychainStorage()
    )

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
              let host = components.host, let projectNamespace = host.split(separator: ".").first else {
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
        guard SupabaseBackendHostPolicy.environmentMatches(host: host, environment: environment) else {
            return .failure(ConfigurationError.environmentMismatch)
        }
        // A publishable key may be embedded in a client binary. A secret or
        // service-role key must never be supplied here.
        guard key.hasPrefix("sb_publishable_") else {
            return .failure(ConfigurationError.invalidPublishableKey)
        }
        // Preserve the key Supabase Swift already uses for this project.
        return .success(Configuration(
            url: url, publishableKey: key, authStorageKey: "sb-\(projectNamespace)-auth-token"
        ))
    }()

    private static let configuredClient: Result<SupabaseClient, Error> = {
        configuration.map {
            // Keep startup aligned with Supabase Swift's next auth-event behavior.
            // Account routing still validates the user through Auth before opening a workspace.
            SupabaseClient(
                supabaseURL: $0.url,
                supabaseKey: $0.publishableKey,
                options: SupabaseClientOptions(auth: .init(
                    storage: appAuthStorage,
                    storageKey: $0.authStorageKey,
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

    static var authBackendURL: URL? {
        try? configuration.get().url
    }

    static func emailCallbackSession(_ url: URL, kind: NativeEmailAuthCallbackKind) async throws -> Session {
        try await NativeEmailPKCEOperations.shared.perform(kind: kind) {
            let config = try configuration.get()
            let sdkVerifierKey = NativeEmailPKCEContext.sdkVerifierKey(for: config.authStorageKey)
            // An older unscoped verifier cannot identify which flow issued it.
            guard try appAuthStorage.retrieve(key: sdkVerifierKey)?.isEmpty == false else {
                throw NativeEmailAuthCallbackError.verifierMissing
            }
            return try await client.auth.session(from: url)
        }
    }

    static func requestEmailAuth<T: Sendable>(
        kind: NativeEmailAuthCallbackKind,
        _ request: @Sendable (SupabaseClient) async throws -> T
    ) async throws -> T {
        try await NativeEmailPKCEOperations.shared.perform(kind: kind) {
            let config = try configuration.get()
            let sdkVerifierKey = NativeEmailPKCEContext.sdkVerifierKey(for: config.authStorageKey)
            let previous = try appAuthStorage.retrieve(key: sdkVerifierKey)
            do {
                return try await request(client)
            } catch let error as AuthError {
                // The SDK writes the next verifier before contacting Auth.
                // Preserve the earlier verifier when Auth declines the request for rate limiting.
                switch error.errorCode {
                case .overRequestRateLimit, .overEmailSendRateLimit:
                    if let previous {
                        try? appAuthStorage.store(key: sdkVerifierKey, value: previous)
                    } else {
                        try? appAuthStorage.remove(key: sdkVerifierKey)
                    }
                default: break
                }
                throw error
            }
        }
    }

    static func installStaffAssurance(
        _ verified: Session, expected: EmailRecoverySessionPolicy.Identity
    ) throws -> Bool {
        try appAuthStorage.installStaffAssurance(
            verified, key: configuration.get().authStorageKey, expected: expected
        )
    }

    static func rememberAppleSession(_ session: Session, subject: String) {
        try? appAuthStorage.rememberAppleSession(session, subject: subject, key: configuration.get().authStorageKey)
    }

    static func appleCredentialCheck() throws -> NativeAppleSessionRevocationPolicy.Check? {
        try appAuthStorage.appleCredentialCheck(key: configuration.get().authStorageKey)
    }

    static func invalidateAppleSession(_ check: NativeAppleSessionRevocationPolicy.Check) throws -> String? {
        try appAuthStorage.invalidateAppleSession(check, key: configuration.get().authStorageKey)
    }

    static func endInvalidatedAppleSession(accessToken: String) async {
        guard let config = try? configuration.get(),
              var endpoint = URLComponents(url: config.url.appendingPathComponent("auth/v1/logout"),
                                           resolvingAgainstBaseURL: false) else { return }
        endpoint.queryItems = [URLQueryItem(name: "scope", value: "local")]
        guard let url = endpoint.url else { return }
        var request = URLRequest(url: url, timeoutInterval: 8)
        request.httpMethod = "POST"
        request.setValue(config.publishableKey, forHTTPHeaderField: "apikey")
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        _ = try? await URLSession.shared.data(for: request)
    }

    /// Creates an API-only client whose requests stay bound to the session
    /// that initiated an operation, even if the main client signs into another
    /// account while the operation is queued or in flight.
    static func client(accessToken: String, session: URLSession = .shared) throws -> SupabaseClient {
        guard !accessToken.isEmpty else { throw ConfigurationError.missing }
        let config = try configuration.get()
        return SupabaseClient(
            supabaseURL: config.url,
            supabaseKey: config.publishableKey,
            options: SupabaseClientOptions(
                auth: .init(accessToken: { accessToken }),
                global: .init(session: session)
            )
        )
    }

    /// Owns its channels independently from workspace or badge observers.
    /// Reconnects can refresh the token only for the original account.
    static func privateRealtimeClient(expectedOwnerID: UUID) throws -> SupabaseClient {
        let authClient = try client
        let config = try configuration.get()
        return SupabaseClient(
            supabaseURL: config.url,
            supabaseKey: config.publishableKey,
            options: SupabaseClientOptions(auth: .init(accessToken: {
                guard authClient.auth.currentSession?.user.id == expectedOwnerID else { return nil }
                let session = try await authClient.auth.session
                guard session.user.id == expectedOwnerID,
                      authClient.auth.currentSession?.user.id == expectedOwnerID else { return nil }
                return session.accessToken
            }))
        )
    }

    /// Creates an Auth client whose session is isolated from the app's active
    /// Keychain session. Use it for sensitive work that must stay bound to a
    /// captured recovery session even if another account signs in concurrently.
    static func ephemeralAuthClient(session: URLSession = .shared) throws -> SupabaseClient {
        let config = try configuration.get()
        return SupabaseClient(
            supabaseURL: config.url,
            supabaseKey: config.publishableKey,
            options: SupabaseClientOptions(
                auth: .init(
                    storage: EphemeralAuthStorage(),
                    storageKey: "cosign.ephemeral-auth.\(UUID().uuidString)",
                    autoRefreshToken: false
                ),
                global: .init(session: session)
            )
        )
    }

    static var productionAuthAvailable: Bool {
        NativeWorkspaceAvailability.productionEnabled(
            info: Bundle.main.infoDictionary ?? [:], backendConfigured: (try? configuration.get()) != nil
        )
    }

    static var publicContentReportingEnabled: Bool {
        NativePublicContentReporting.isEnabled(
            info: Bundle.main.infoDictionary ?? [:], backendConfigured: (try? configuration.get()) != nil
        )
    }

    static var productionAccountEntryClosed: Bool {
        isProduction && !productionAuthAvailable
    }

    static var isProduction: Bool {
        Bundle.main.infoDictionary?["COSIGN_BACKEND_ENVIRONMENT"] as? String == "production"
    }

    static var staffWorkspaceSwitchEnabled: Bool {
        let value = Bundle.main.object(forInfoDictionaryKey: "COSIGN_ENABLE_STAFF_WORKSPACE_SWITCH")
        return value as? String == "YES" || value as? Bool == true
    }

    static func deskEnabled(previewFlag: String) -> Bool {
        NativeWorkspaceAvailability.deskEnabled(
            previewFlag: previewFlag, info: Bundle.main.infoDictionary ?? [:],
            backendConfigured: (try? configuration.get()) != nil
        )
    }

    static func marketplaceEnabled(_ surface: NativeCampaignMarketplace.Surface) -> Bool {
        NativeCampaignMarketplace.isEnabled(
            surface, info: Bundle.main.infoDictionary ?? [:], backendConfigured: (try? configuration.get()) != nil
        )
    }

    static var productAnalyticsCollectionEnabled: Bool {
        NativeProductAnalyticsCollection.isEnabled(
            info: Bundle.main.infoDictionary ?? [:], backendConfigured: (try? configuration.get()) != nil
        )
    }

    static var brandBillingRecordsEnabled: Bool {
        NativeBrandBillingRecords.isEnabled(
            info: Bundle.main.infoDictionary ?? [:], backendConfigured: (try? configuration.get()) != nil
        )
    }

    static var dealPaymentRecordsEnabled: Bool {
        NativeDealPaymentRecords.isEnabled(
            info: Bundle.main.infoDictionary ?? [:], backendConfigured: (try? configuration.get()) != nil
        )
    }

    static var brandCreatorRankingEnabled: Bool {
        NativeBrandCreatorRanking.isEnabled(
            info: Bundle.main.infoDictionary ?? [:], backendConfigured: (try? configuration.get()) != nil
        )
    }

    static func dealCommunicationEnabled(_ surface: NativeDealCommunication.Surface) -> Bool {
        NativeDealCommunication.isEnabled(
            surface, info: Bundle.main.infoDictionary ?? [:], backendConfigured: (try? configuration.get()) != nil
        )
    }

    static var dealAgreementsEnabled: Bool {
        NativeDealAgreements.isEnabled(
            info: Bundle.main.infoDictionary ?? [:], backendConfigured: (try? configuration.get()) != nil
        )
    }

    static var dealCompletionEnabled: Bool {
        NativeDealCompletion.isEnabled(
            info: Bundle.main.infoDictionary ?? [:], backendConfigured: (try? configuration.get()) != nil
        )
    }

    static func creatorCommunityEnabled(_ surface: NativeCreatorCommunity.Surface) -> Bool {
        NativeCreatorCommunity.isEnabled(
            surface, info: Bundle.main.infoDictionary ?? [:], backendConfigured: (try? configuration.get()) != nil
        )
    }

    static func dealDeliverablesEnabled(_ surface: NativeDealDeliverables.Surface) -> Bool {
        NativeDealDeliverables.isEnabled(
            surface, info: Bundle.main.infoDictionary ?? [:], backendConfigured: (try? configuration.get()) != nil
        )
    }

    static var creatorWorkroomEnabled: Bool {
        !isProduction || dealAgreementsEnabled || dealDeliverablesEnabled(.creator)
            || dealCompletionEnabled
            || dealCommunicationEnabled(.creatorConversation) || dealCommunicationEnabled(.creatorRoom)
    }

    static var inAppNotificationsEnabled: Bool {
        NativeInAppNotifications.isEnabled(
            info: Bundle.main.infoDictionary ?? [:], backendConfigured: (try? configuration.get()) != nil
        )
    }

    static var notificationPreferencesEnabled: Bool {
        NativeNotificationPreferences.isEnabled(
            info: Bundle.main.infoDictionary ?? [:], backendConfigured: (try? configuration.get()) != nil
        )
    }

    static var pushRegistrationEnabled: Bool {
        NativePushRegistrationAvailability.isEnabled(
            info: Bundle.main.infoDictionary ?? [:], backendConfigured: (try? configuration.get()) != nil
        )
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

private struct BrandWorkspaceSetupOwner: Decodable {
    let created_by_user_id: UUID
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

    let ownerUserID: UUID
    let creator: Creator?
    let brands: [BrandSignupIdentity]
    let hasBrandRole: Bool
    let hasStaffRole: Bool
    let hasPartnerRole: Bool

    var role: CosignAccountRole {
        let assignedRoleCount = [creator != nil, hasBrandRole, hasStaffRole, hasPartnerRole]
            .filter { $0 }
            .count
        if assignedRoleCount > 1 {
            return .conflict
        }
        if hasStaffRole { return .staff }
        if hasPartnerRole { return .partner }
        if creator != nil { return .creator }
        if hasBrandRole { return .brand }
        return .unassigned
    }
}

enum CosignAccountRole: Equatable {
    case creator
    case brand
    case staff
    case partner
    case conflict
    case unassigned
}

enum EmailSignupOutcome {
    case confirmationRequired
    case authenticated(userID: UUID)
}

enum SensitiveReauthenticationSession {
    /// Accepts fresh credentials from an isolated Auth client only after they
    /// prove the same owner who is still active in the app's persistent client.
    /// This prevents a wrong-account attempt from replacing the current app
    /// session before the caller can reject it.
    static func install(
        _ candidate: Session,
        expectedUserID: UUID,
        on client: SupabaseClient
    ) async throws -> UUID {
        guard candidate.user.id == expectedUserID else {
            throw NativeReauthenticationError.identityMismatch
        }

        let activeSession: Session
        do {
            activeSession = try await client.auth.session
        } catch {
            throw NativeReauthenticationError.activeSessionChanged
        }
        guard activeSession.user.id == expectedUserID else {
            throw NativeReauthenticationError.activeSessionChanged
        }

        let installed = try await client.auth.setSession(
            accessToken: candidate.accessToken,
            refreshToken: candidate.refreshToken
        )
        guard installed.user.id == expectedUserID else {
            // This should be unreachable after validating the candidate, but
            // restore the captured session if the provider returns an
            // unexpected identity during the promotion step.
            _ = try? await client.auth.setSession(
                accessToken: activeSession.accessToken,
                refreshToken: activeSession.refreshToken
            )
            throw NativeReauthenticationError.activeSessionChanged
        }
        let confirmedSession = try await client.auth.session
        guard confirmedSession.user.id == expectedUserID else {
            throw NativeReauthenticationError.activeSessionChanged
        }
        return installed.user.id
    }
}

enum EmailAuthService {
    // Redirects must be configured for the final bundle ID and registered in
    // Supabase before this is called from a user-facing screen.
    static func signUp(
        email: String,
        password: String,
        redirectTo: URL,
        referralCode: String? = nil
    ) async throws -> EmailSignupOutcome {
        let referralData = NativeReferralSignupIntent.normalizedCode(referralCode)
            .map { ["cosign_referral_code": AnyJSON.string($0)] }
        let response = try await CosignBackend.requestEmailAuth(kind: .signupConfirmation) { client in
            try await client.auth.signUp(
                email: email.trimmingCharacters(in: .whitespacesAndNewlines),
                password: password,
                data: referralData,
                redirectTo: redirectTo
            )
        }
        guard let session = response.session else {
            return .confirmationRequired
        }
        return .authenticated(userID: session.user.id)
    }

    static func resendSignupConfirmation(email: String, redirectTo: URL) async throws {
        try await CosignBackend.requestEmailAuth(kind: .signupConfirmation) { client in
            try await client.auth.resend(
                email: email.trimmingCharacters(in: .whitespacesAndNewlines),
                type: .signup,
                emailRedirectTo: redirectTo
            )
        }
    }

    static func signIn(
        email: String,
        password: String,
        referralCode: String? = nil
    ) async throws -> UUID {
        let client = try CosignBackend.client
        let session = try await client.auth.signIn(
            email: email.trimmingCharacters(in: .whitespacesAndNewlines),
            password: password
        )
        await NativeReferralSignupAttribution.recordIfEligible(
            code: referralCode,
            session: session
        )
        return session.user.id
    }

    static func reauthenticateCurrentUser(
        email: String,
        password: String,
        expectedUserID: UUID
    ) async throws -> UUID {
        let client = try CosignBackend.client
        let activeSession = try await client.auth.session
        guard activeSession.user.id == expectedUserID else {
            throw NativeReauthenticationError.activeSessionChanged
        }
        let normalizedEmail = email.trimmingCharacters(in: .whitespacesAndNewlines)
        let activeEmail = activeSession.user.email?.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let activeEmail,
              activeEmail.caseInsensitiveCompare(normalizedEmail) == .orderedSame else {
            throw NativeReauthenticationError.identityMismatch
        }

        let isolatedClient = try CosignBackend.ephemeralAuthClient()
        let candidate = try await isolatedClient.auth.signIn(
            email: normalizedEmail,
            password: password
        )
        return try await SensitiveReauthenticationSession.install(
            candidate,
            expectedUserID: expectedUserID,
            on: client
        )
    }

    static func requestPasswordRecovery(email: String, redirectTo: URL) async throws {
        try await CosignBackend.requestEmailAuth(kind: .recovery) { client in
            try await client.auth.resetPasswordForEmail(
                email.trimmingCharacters(in: .whitespacesAndNewlines),
                redirectTo: redirectTo
            )
        }
    }

    static func requestCurrentUserPasswordRecovery(redirectTo: URL) async throws {
        let user = try await CosignBackend.client.auth.user()
        guard let email = user.email?.trimmingCharacters(in: .whitespacesAndNewlines), !email.isEmpty else {
            throw EmailRecoveryError.emailUnavailable
        }
        try await requestPasswordRecovery(email: email, redirectTo: redirectTo)
    }

    static var activeRecoveryIdentity: EmailRecoverySessionPolicy.Identity? {
        (try? CosignBackend.client.auth.currentSession).map(recoveryIdentity)
    }

    static func recoveryIdentity(_ session: Session) -> EmailRecoverySessionPolicy.Identity {
        EmailRecoverySessionPolicy.identity(ownerID: session.user.id, accessToken: session.accessToken)
    }

    static func updateRecoveredPassword(
        _ password: String, expectedRecovery: EmailRecoverySessionPolicy.Identity
    ) async throws {
        let activeClient = try CosignBackend.client
        let capturedSession = try await activeClient.auth.session
        guard expectedRecovery.sessionID != nil,
              recoveryIdentity(capturedSession) == expectedRecovery,
              activeRecoveryIdentity == expectedRecovery else {
            throw EmailRecoveryError.userMismatch
        }
        let recoveryClient = try CosignBackend.ephemeralAuthClient()
        let pinnedSession = try await recoveryClient.auth.setSession(
            accessToken: capturedSession.accessToken,
            refreshToken: capturedSession.refreshToken
        )
        guard recoveryIdentity(pinnedSession) == expectedRecovery,
              activeRecoveryIdentity == expectedRecovery else {
            throw EmailRecoveryError.userMismatch
        }
        let updatedUser = try await recoveryClient.auth.update(user: UserAttributes(password: password))
        guard activeRecoveryIdentity == expectedRecovery,
              EmailRecoverySessionPolicy.matches(
            expectedUserID: capturedSession.user.id,
            sessionUserID: updatedUser.id
        ) else {
            throw EmailRecoveryError.userMismatch
        }
    }

    static func signOut() async throws {
        try await NativePushRegistrationCoordinator.shared.performSignOut {
            try await CosignBackend.client.auth.signOut()
        }
    }

    static func signOutRecoverySession(expectedRecovery: EmailRecoverySessionPolicy.Identity) async throws {
        guard activeRecoveryIdentity == expectedRecovery else { throw EmailRecoveryError.userMismatch }
        try await NativePushRegistrationCoordinator.shared.performSignOut {
            guard activeRecoveryIdentity == expectedRecovery else { throw EmailRecoveryError.userMismatch }
            try await CosignBackend.client.auth.signOut(scope: .local)
        }
    }
}

enum EmailRecoveryError: Error {
    case userMismatch
    case emailUnavailable
}

enum EmailRecoverySessionPolicy {
    struct Identity: Codable, Hashable, Sendable {
        let ownerID: UUID
        let sessionID: UUID?
    }

    enum Marker: Codable, Equatable {
        case exchanging(previous: Identity?, wasRecovering: Bool = false)
        case recovering(Identity)
        case interrupted(Identity)
    }

    // Only the non-secret session identifier is retained. Refreshed tokens
    // for the same Auth session carry the same identifier.
    static func identity(ownerID: UUID, accessToken: String) -> Identity {
        let claim = claims(accessToken: accessToken)?["session_id"] as? String
        return Identity(ownerID: ownerID, sessionID: claim.flatMap(UUID.init(uuidString:)))
    }

    fileprivate static func claims(accessToken: String) -> [String: Any]? {
        let parts = accessToken.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 3 else { return nil }
        var payload = String(parts[1])
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        payload += String(repeating: "=", count: (4 - payload.count % 4) % 4)
        return Data(base64Encoded: payload).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
    }

    static func markerForActiveSession(_ marker: Marker?, active: Identity?) -> Marker? {
        guard let active, let marker else { return nil }
        switch marker {
        case .exchanging(let previous, let wasRecovering):
            if previous?.sessionID != nil, previous == active {
                return wasRecovering ? .recovering(active) : nil
            }
            // The SDK may have written a session before the app could record
            // which callback created it. It cannot authorize a password form.
            return .interrupted(active)
        case .recovering(let expected):
            guard expected.ownerID == active.ownerID else { return nil }
            guard let expectedID = expected.sessionID, let activeID = active.sessionID else {
                return .interrupted(active)
            }
            return expectedID == activeID ? marker : nil
        case .interrupted(let expected):
            guard expected.ownerID == active.ownerID else { return nil }
            if let expectedID = expected.sessionID, let activeID = active.sessionID, expectedID != activeID {
                return nil
            }
            return .interrupted(active)
        }
    }

    static func matches(expectedUserID: UUID, sessionUserID: UUID) -> Bool {
        expectedUserID == sessionUserID
    }
}

enum NativeAppleSessionRevocationPolicy {
    struct Binding: Codable, Equatable, Sendable {
        let identity: EmailRecoverySessionPolicy.Identity
        let subjectDigest: Data

        init(identity: EmailRecoverySessionPolicy.Identity, subject: String) {
            self.identity = identity
            self.subjectDigest = Data(SHA256.hash(data: Data(subject.utf8)))
        }
    }

    struct Check: Equatable, Sendable {
        let identity: EmailRecoverySessionPolicy.Identity
        let subject: String
    }

    static func subject(for user: User) -> String? {
        let subjects = user.identities?.filter { $0.userId == user.id && $0.provider == "apple" }.map(\.id) ?? []
        guard subjects.count == 1, let subject = subjects.first, (1...512).contains(subject.utf8.count),
              subject.rangeOfCharacter(from: .whitespacesAndNewlines) == nil else { return nil }
        return subject
    }

    static func check(for session: Session, marker: Binding?) -> Check? {
        let identity = EmailAuthService.recoveryIdentity(session)
        guard identity.sessionID != nil, let subject = subject(for: session.user) else { return nil }
        if marker?.identity == identity {
            guard marker == Binding(identity: identity, subject: subject) else { return nil }
            return Check(identity: identity, subject: subject)
        }

        // Existing Apple-only accounts can be recognized when their session
        // used OAuth. A linked Apple identity alone never identifies login.
        let identities = session.user.identities?.filter { $0.userId == session.user.id }
        let methods = EmailRecoverySessionPolicy.claims(accessToken: session.accessToken)?["amr"] as? [[String: Any]]
        guard identities?.map(\.provider) == ["apple"], methods?.contains(where: { $0["method"] as? String == "oauth" }) == true else {
            return nil
        }
        return Check(identity: identity, subject: subject)
    }
}

enum NativeEmailAuthConfiguration {
    private static var authPreviewEnabled: Bool {
        let info = Bundle.main.infoDictionary ?? [:]
        return info["COSIGN_BACKEND_ENVIRONMENT"] as? String != "production"
            && info["COSIGN_ENABLE_ONBOARDING_PREVIEW"] as? String == "YES"
            && info["COSIGN_ENABLE_EMAIL_AUTH_PREVIEW"] as? String == "YES"
    }

    static var accountEntryEnabled: Bool {
        authPreviewEnabled || CosignBackend.productionAuthAvailable
    }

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

    static let recoveryUnavailableMessage =
        "Password reset is unavailable right now. Contact support if you need help signing in."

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

    static func callbackDisposition(for url: URL) -> NativeEmailAuthCallbackDisposition? {
        guard accountEntryEnabled,
              let kind = NativeAuthCallbackURL.emailCallbackKind(
                for: url,
                bundleIdentifier: Bundle.main.bundleIdentifier
              ) else { return nil }
        return NativeEmailAuthCallbackDisposition.resolve(
            kind,
            recoveryEnabled: recoveryEnabled,
            signupEnabled: signupEnabled
        )
    }

    static func callbackKind(for url: URL) -> NativeEmailAuthCallbackKind? {
        guard case let .enabled(kind)? = callbackDisposition(for: url) else { return nil }
        return kind
    }
}

enum IdentityServiceError: LocalizedError {
    case accountChanged

    var errorDescription: String? {
        "The signed-in account changed. Reopen setup and try again."
    }
}

enum IdentityService {
    private struct RequestContext {
        let authClient: SupabaseClient
        let requestClient: SupabaseClient
        let ownerID: UUID
    }

    static func loadAccountSignupIdentities() async throws -> AccountSignupIdentities {
        let client = try CosignBackend.client
        let localSessionAvailable = client.auth.currentSession != nil
        let context: RequestContext
        do {
            let session = try await client.auth.session
            context = RequestContext(
                authClient: client,
                requestClient: try CosignBackend.client(accessToken: session.accessToken),
                ownerID: session.user.id
            )
        } catch {
            throw WorkspaceLoadFailure(
                stage: .authenticatedUser,
                underlyingError: error,
                localSessionAvailable: localSessionAvailable
            )
        }
        let creator: CreatorAccountReference? = try await withWorkspaceLoadStage(.creatorIdentity) {
            try await context.requestClient
                .from("creator_accounts")
                .select("profile_id, onboarding_state")
                .eq("user_id", value: context.ownerID.uuidString)
                .maybeSingle()
                .execute()
                .value
        }
        // RLS limits this to workspaces the user can access through active membership.
        let brands: [BrandWorkspaceReference] = try await withWorkspaceLoadStage(.brandWorkspaces) {
            try await context.requestClient
                .from("brand_workspaces")
                .select("id, profile_id")
                .execute()
                .value
        }
        let memberships: [BrandMembershipReference] = try await withWorkspaceLoadStage(.brandMemberships) {
            try await context.requestClient
                .from("brand_memberships")
                .select("workspace_id")
                .eq("user_id", value: context.ownerID.uuidString)
                .limit(1)
                .execute()
                .value
        }
        let hasStaffRole: Bool
        if CosignBackend.staffWorkspaceSwitchEnabled {
            hasStaffRole = try await withWorkspaceLoadStage(.staffRole) {
                try await context.requestClient
                    .rpc("has_current_staff_account")
                    .execute()
                    .value
            }
        } else {
            hasStaffRole = false
        }
        let hasPartnerRole: Bool
        if partnerWorkspaceEnabled {
            hasPartnerRole = try await withWorkspaceLoadStage(.partnerRole) {
                try await context.requestClient
                    .rpc("has_current_partner_account")
                    .execute()
                    .value
            }
        } else {
            hasPartnerRole = false
        }
        try await verifyActiveOwner(context)
        return AccountSignupIdentities(
            ownerUserID: context.ownerID,
            creator: creator.map {
                .init(profileID: $0.profile_id, onboardingState: $0.onboarding_state)
            },
            brands: brands.map { .init(workspaceID: $0.id, profileID: $0.profile_id) },
            hasBrandRole: !brands.isEmpty || !memberships.isEmpty,
            hasStaffRole: hasStaffRole,
            hasPartnerRole: hasPartnerRole
        )
    }

    static func canAccessBrandWorkspace(workspaceID: UUID, profileID: UUID) async throws -> Bool {
        let context = try await requestContext()
        // The workspace table only exposes rows backed by this user's active membership.
        let workspace: BrandWorkspaceReference? = try await context.requestClient
            .from("brand_workspaces")
            .select("id, profile_id")
            .eq("id", value: workspaceID.uuidString)
            .eq("profile_id", value: profileID.uuidString)
            .maybeSingle()
            .execute()
            .value
        try await verifyActiveOwner(context)
        return workspace?.id == workspaceID && workspace?.profile_id == profileID
    }

    static func canFinishBrandWorkspaceSetup(
        workspaceID: UUID, profileID: UUID, expectedOwnerID: UUID
    ) async throws -> Bool {
        let context = try await requestContext()
        guard context.ownerID == expectedOwnerID else { throw IdentityServiceError.accountChanged }
        let workspace: BrandWorkspaceSetupOwner? = try await context.requestClient
            .from("brand_workspaces")
            .select("created_by_user_id")
            .eq("id", value: workspaceID.uuidString)
            .eq("profile_id", value: profileID.uuidString)
            .maybeSingle()
            .execute()
            .value
        try await verifyActiveOwner(context)
        guard let workspace else { throw OnboardingResumeError.workspaceUnavailable }
        return workspace.created_by_user_id == expectedOwnerID
    }

    private static var partnerWorkspaceEnabled: Bool {
        let value = Bundle.main.object(forInfoDictionaryKey: "COSIGN_ENABLE_PARTNER_WORKSPACE")
        return value as? String == "YES" || value as? Bool == true
    }

    static func beginCreatorSignup(
        handle: String,
        displayName: String
    ) async throws -> CreatorSignupIdentity {
        let context = try await requestContext()
        let profileID = try await beginSignup(
            "begin_creator_signup",
            handle: handle,
            displayName: displayName,
            context: context
        )
        try await verifySignupProfile(
            profileID,
            kind: "creator",
            handle: handle,
            displayName: displayName,
            context: context
        )
        try await verifyActiveOwner(context)
        return CreatorSignupIdentity(profileID: profileID)
    }

    static func beginBrandSignup(
        handle: String,
        displayName: String
    ) async throws -> BrandSignupIdentity {
        let context = try await requestContext()
        let workspaceID = try await beginSignup(
            "begin_brand_signup",
            handle: handle,
            displayName: displayName,
            context: context
        )
        // The brand RPC returns a workspace ID; drafts require its profile ID.
        try await verifyActiveOwner(context)
        let workspace: BrandWorkspaceReference = try await context.requestClient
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
            displayName: displayName,
            context: context
        )
        try await verifyActiveOwner(context)
        return BrandSignupIdentity(workspaceID: workspace.id, profileID: workspace.profile_id)
    }

    private static func verifySignupProfile(
        _ profileID: UUID,
        kind: String,
        handle: String,
        displayName: String,
        context: RequestContext
    ) async throws {
        try await verifyActiveOwner(context)
        let profile: SignupProfileReference = try await context.requestClient
            .from("profiles")
            .select("id, kind, handle, display_name")
            .eq("id", value: profileID.uuidString)
            .single()
            .execute()
            .value
        try await verifyActiveOwner(context)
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
        displayName: String,
        context: RequestContext
    ) async throws -> UUID {
        let issues = OnboardingValidation.identity(handle: handle, displayName: displayName)
        guard issues.isEmpty else { throw OnboardingValidationError(issues: issues) }

        let parameters = BeginSignupParameters(
            p_handle: handle.trimmingCharacters(in: .whitespacesAndNewlines),
            p_display_name: displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        )
        do {
            try await verifyActiveOwner(context)
            let id: UUID = try await context.requestClient
                .rpc(operation, params: parameters)
                .execute()
                .value
            try await verifyActiveOwner(context)
            return id
        } catch let error as PostgrestError
            where error.code == "P0001" && error.message == "account_role_conflict" {
            throw SignupRoleConflictError.alreadyAssigned
        }
    }

    private static func requestContext() async throws -> RequestContext {
        let authClient = try CosignBackend.client
        let session = try await authClient.auth.session
        guard !session.accessToken.isEmpty else { throw IdentityServiceError.accountChanged }
        return RequestContext(
            authClient: authClient,
            requestClient: try CosignBackend.client(accessToken: session.accessToken),
            ownerID: session.user.id
        )
    }

    private static func verifyActiveOwner(_ context: RequestContext) async throws {
        guard let activeSession = try? await context.authClient.auth.session,
              activeSession.user.id == context.ownerID else {
            throw IdentityServiceError.accountChanged
        }
    }
}
