import Foundation
import Security
import Supabase
import UIKit
import UserNotifications

struct NotificationPreferenceSnapshot: Decodable, Equatable {
    let push_enabled: Bool
    let email_enabled: Bool
    let category_preferences: [String: Bool]
    let version: Int
    let updated_at: String?
}

enum NotificationPreferenceSaveMode: String, Codable {
    case combined, legacyPush, legacyEmail

    static func select(combinedAvailable: Bool, pushChanged: Bool, emailChanged: Bool) -> Self? {
        guard pushChanged || emailChanged else { return nil }
        if combinedAvailable { return .combined }
        if pushChanged && emailChanged { return nil }
        return pushChanged ? .legacyPush : .legacyEmail
    }
}

struct NotificationPreferenceSaveAttempt: Codable, Equatable {
    let ownerID: UUID
    let role: String
    let requestID: UUID
    let mode: NotificationPreferenceSaveMode
    let expectedVersion: Int
    let pushEnabled: Bool
    let emailEnabled: Bool
    let categories: [String: Bool]

    func confirmsVersion(_ version: Int) -> Bool {
        expectedVersion >= 0 && expectedVersion < Int.max
            && (version == expectedVersion || version == expectedVersion + 1)
    }

    func matches(_ snapshot: NotificationPreferenceSnapshot) -> Bool {
        snapshot.push_enabled == pushEnabled && snapshot.email_enabled == emailEnabled
            && snapshot.category_preferences == categories
    }

    func acceptsReadback(_ snapshot: NotificationPreferenceSnapshot, confirmedVersion: Int) -> Bool {
        confirmsVersion(confirmedVersion) && (snapshot.version > confirmedVersion
            || (snapshot.version == confirmedVersion && matches(snapshot)))
    }
}

@MainActor
struct NotificationPreferenceSaveAttemptStore {
    let directory: URL

    static func current() throws -> Self {
        let support = try FileManager.default.url(
            for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true
        )
        let environment = Bundle.main.object(forInfoDictionaryKey: "COSIGN_BACKEND_ENVIRONMENT") as? String
        let backendURL = Bundle.main.object(forInfoDictionaryKey: "COSIGN_SUPABASE_URL") as? String
        guard let environment, ["development", "staging", "production"].contains(environment),
              let backendURL, let origin = URLComponents(string: backendURL), let host = origin.host,
              host.range(of: "^[A-Za-z0-9.-]+$", options: .regularExpression) != nil else {
            throw NotificationPreferenceError.invalidInput
        }
        let project = "\(environment)-\(host.lowercased())\(origin.port.map { "-\($0)" } ?? "")"
        return Self(directory: support.appendingPathComponent("NotificationPreferenceSaves/\(project)", isDirectory: true))
    }

    func load(ownerID: UUID, role: String) throws -> NotificationPreferenceSaveAttempt? {
        let url = try file(ownerID: ownerID, role: role)
        do {
            let data = try Data(contentsOf: url)
            let attempt = try JSONDecoder().decode(NotificationPreferenceSaveAttempt.self, from: data)
            guard attempt.ownerID == ownerID, attempt.role == role,
                  attempt.confirmsVersion(attempt.expectedVersion) else { throw NotificationPreferenceError.invalidInput }
            return attempt
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return nil
        }
    }

    func save(_ attempt: NotificationPreferenceSaveAttempt) throws {
        if let existing = try load(ownerID: attempt.ownerID, role: attempt.role) {
            guard existing == attempt else { throw NotificationPreferenceError.unconfirmed }
            return
        }
        var directory = directory
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var attributes = URLResourceValues()
        attributes.isExcludedFromBackup = true
        try directory.setResourceValues(attributes)
        let data = try JSONEncoder().encode(attempt)
        let url = try file(ownerID: attempt.ownerID, role: attempt.role)
        #if os(iOS)
        try data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        #else
        try data.write(to: url, options: .atomic)
        #endif
    }

    func clear(_ attempt: NotificationPreferenceSaveAttempt) throws {
        guard try load(ownerID: attempt.ownerID, role: attempt.role) == attempt else { return }
        try FileManager.default.removeItem(at: file(ownerID: attempt.ownerID, role: attempt.role))
    }

    private func file(ownerID: UUID, role: String) throws -> URL {
        guard role == "creator" || role == "brand" else { throw NotificationPreferenceError.invalidInput }
        return directory.appendingPathComponent("\(ownerID.uuidString.lowercased())-\(role).json")
    }
}

struct PushNotificationPreferenceSnapshot: Decodable {
    let push_enabled: Bool
    let category_preferences: [String: Bool]
    let version: Int
    let updated_at: String?
}

struct EmailNotificationPreferenceSnapshot: Decodable {
    let email_enabled: Bool
    let version: Int
    let updated_at: String?
}

private struct NotificationPreferenceReadParameters: Encodable {
    let p_role: CosignNotificationRole
}

private struct NotificationEmailPreferenceSaveParameters: Encodable {
    let p_expected_user_id: UUID
    let p_role: CosignNotificationRole
    let p_email_enabled: Bool
    let p_expected_version: Int
    let p_request_id: UUID
}

private struct NotificationPreferenceSaveParameters: Encodable {
    let p_expected_user_id: UUID
    let p_role: CosignNotificationRole
    let p_push_enabled: Bool
    let p_category_preferences: [String: Bool]
    let p_expected_version: Int
    let p_request_id: UUID
}

private struct NotificationSettingsSaveParameters: Encodable {
    let p_expected_user_id: UUID
    let p_role: String
    let p_push_enabled: Bool
    let p_email_enabled: Bool
    let p_category_preferences: [String: Bool]
    let p_expected_version: Int
    let p_request_id: UUID
}

enum NotificationPreferenceError: Error {
    case invalidInput
    case unconfirmed
    case stale
    case ownerChanged
}

enum NotificationPlatformPermission: Equatable {
    case checking
    case notRequested
    case denied
    case allowed
    case provisional
    case temporary
    case unavailable

    init(_ status: UNAuthorizationStatus) {
        switch status {
        case .notDetermined: self = .notRequested
        case .denied: self = .denied
        case .authorized: self = .allowed
        case .provisional: self = .provisional
        #if os(iOS)
        case .ephemeral: self = .temporary
        #endif
        @unknown default: self = .unavailable
        }
    }

    var title: String {
        switch self {
        case .checking: "Checking device access"
        case .notRequested: "Not requested"
        case .denied: "Off in iOS Settings"
        case .allowed: "Allowed by iOS"
        case .provisional: "Quiet alerts allowed"
        case .temporary: "Temporary access"
        case .unavailable: "Status unavailable"
        }
    }

    var allowsRemoteNotifications: Bool {
        self == .allowed || self == .provisional || self == .temporary
    }

}

enum NotificationPreferencesService {
    static func categoryKeys(for role: CosignNotificationRole) -> Set<String> {
        switch role {
        case .creator:
            return ["campaigns", "deals", "payments", "community", "progression", "support"]
        case .brand:
            return ["campaigns", "deals", "payments", "support"]
        }
    }

    static func platformPermission() async -> NotificationPlatformPermission {
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        return NotificationPlatformPermission(settings.authorizationStatus)
    }

    /// Requests the iOS alert permission after an explicit user action.
    /// This only records OS-level consent; it does not register an APNs token
    /// or imply that Cosign can deliver remote notifications.
    static func requestPlatformPermission() async -> NotificationPlatformPermission {
        let center = UNUserNotificationCenter.current()
        let current = await center.notificationSettings()
        guard current.authorizationStatus == .notDetermined else {
            return NotificationPlatformPermission(current.authorizationStatus)
        }

        do {
            _ = try await center.requestAuthorization(options: [.alert, .badge, .sound])
        } catch {
            // The refreshed OS status is authoritative; keep the UI honest if
            // the request fails or the system prompt cannot be shown.
        }
        let updated = await center.notificationSettings()
        return NotificationPlatformPermission(updated.authorizationStatus)
    }

    static func hasPushConsentAcrossRoles(expectedUserID: UUID) async throws -> Bool {
        let (authClient, requestClient, sessionOwnerID) = try await ownerPinnedClients(
            expectedUserID: expectedUserID
        )
        let allowed: Bool = try await requestClient
            .rpc("has_my_push_notification_consent")
            .execute().value
        try verifyOwner(
            expectedUserID: expectedUserID,
            sessionOwnerID: sessionOwnerID,
            authClient: authClient
        )
        return allowed
    }

    static func registerAPNsDevice(
        installationID: UUID,
        token: String,
        environment: String,
        bundleID: String,
        expectedOwnerID: UUID
    ) async throws -> UUID {
        let authClient = try CosignBackend.client
        let session = try await authClient.auth.session
        guard NativePushRegistrationPolicy.mayCommitRegistration(
            expectedOwnerID: expectedOwnerID,
            activeOwnerID: session.user.id
        ) else {
            throw NotificationPreferenceError.ownerChanged
        }
        // Device registration changes which account receives pushes on this
        // installation. Pin the request to the session that passed the owner
        // check so a queued account switch cannot register under the next user.
        let requestClient = try CosignBackend.client(accessToken: session.accessToken)
        let _: Bool = try await requestClient
            .rpc("register_my_apns_device", params: APNsDeviceRegistrationParameters(
                p_device_id: installationID,
                p_device_token: token,
                p_environment: environment,
                p_bundle_id: bundleID
            ))
            .execute().value
        guard let ownerAfterRequest = authClient.auth.currentSession?.user.id else {
            throw NotificationPreferenceError.ownerChanged
        }
        guard NativePushRegistrationPolicy.mayCommitRegistration(
            expectedOwnerID: expectedOwnerID,
            activeOwnerID: ownerAfterRequest
        ), ownerAfterRequest == session.user.id else {
            throw NotificationPreferenceError.ownerChanged
        }
        return ownerAfterRequest
    }

    @discardableResult
    static func revokeAPNsDevice(
        installationID: UUID,
        expectedOwnerID: UUID
    ) async throws -> Bool {
        let authClient = try CosignBackend.client
        let session = try await authClient.auth.session
        guard session.user.id == expectedOwnerID else {
            throw NotificationPreferenceError.ownerChanged
        }
        // Keep revocation scoped to the initiating account if the shared auth
        // client changes sessions while the request is waiting to dispatch.
        let revoked = try await revokeAPNsDevice(installationID: installationID, accessToken: session.accessToken)
        guard authClient.auth.currentSession?.user.id == session.user.id else {
            throw NotificationPreferenceError.ownerChanged
        }
        return revoked
    }

    @discardableResult
    fileprivate static func revokeAPNsDevice(
        installationID: UUID,
        accessToken: String,
        transport: URLSession = .shared
    ) async throws -> Bool {
        let requestClient = try CosignBackend.client(accessToken: accessToken, session: transport)
        return try await requestClient
            .rpc("revoke_my_apns_device", params: APNsDeviceRevocationParameters(p_device_id: installationID))
            .execute().value
    }

    /// Clears stale registrations for this app installation that belong to
    /// another account. It does not grant push consent to the current user.
    @discardableResult
    static func clearPreviousOwnerAPNsInstallation(
        installationID: UUID,
        bundleID: String,
        expectedOwnerID: UUID
    ) async throws -> Bool {
        let authClient = try CosignBackend.client
        let session = try await authClient.auth.session
        guard session.user.id == expectedOwnerID,
              bundleID == "com.join-cosign.ios" else {
            throw NotificationPreferenceError.ownerChanged
        }
        let requestClient = try CosignBackend.client(accessToken: session.accessToken)
        let cleared: Bool = try await requestClient
            .rpc("clear_previous_owner_apns_installation", params:
                APNsPreviousOwnerCleanupParameters(
                    p_device_id: installationID,
                    p_bundle_id: bundleID
                ))
            .execute().value
        guard authClient.auth.currentSession?.user.id == session.user.id else {
            throw NotificationPreferenceError.ownerChanged
        }
        return cleared
    }

    static func load(
        role: CosignNotificationRole,
        expectedUserID: UUID
    ) async throws -> (snapshot: NotificationPreferenceSnapshot, combinedAvailable: Bool) {
        let (authClient, requestClient, sessionOwnerID) = try await ownerPinnedClients(
            expectedUserID: expectedUserID
        )
        do {
            let rows: [NotificationPreferenceSnapshot] = try await requestClient
                .rpc("get_my_notification_settings", params: NotificationPreferenceReadParameters(p_role: role))
                .execute().value
            try verifyOwner(expectedUserID: expectedUserID, sessionOwnerID: sessionOwnerID, authClient: authClient)
            guard rows.count == 1, valid(rows[0], for: role) else { throw NotificationPreferenceError.unconfirmed }
            return (rows[0], true)
        } catch let error as PostgrestError where error.code == "PGRST202" {
            try verifyOwner(expectedUserID: expectedUserID, sessionOwnerID: sessionOwnerID, authClient: authClient)
        }
        for _ in 0..<3 {
            let pushRows: [PushNotificationPreferenceSnapshot] = try await requestClient
                .rpc("get_my_notification_preferences", params:
                    NotificationPreferenceReadParameters(p_role: role))
                .execute().value
            let emailRows: [EmailNotificationPreferenceSnapshot] = try await requestClient
                .rpc("get_my_notification_email_preference", params:
                    NotificationPreferenceReadParameters(p_role: role))
                .execute().value
            try verifyOwner(
                expectedUserID: expectedUserID,
                sessionOwnerID: sessionOwnerID,
                authClient: authClient
            )
            guard pushRows.count == 1, emailRows.count == 1,
                  valid(pushRows[0], for: role), valid(emailRows[0]) else {
                throw NotificationPreferenceError.unconfirmed
            }
            let push = pushRows[0]
            let email = emailRows[0]
            guard push.version == email.version,
                  push.updated_at == email.updated_at else { continue }
            let snapshot = NotificationPreferenceSnapshot(
                push_enabled: push.push_enabled,
                email_enabled: email.email_enabled,
                category_preferences: push.category_preferences,
                version: push.version,
                updated_at: push.updated_at
            )
            return (snapshot, false)
        }
        throw NotificationPreferenceError.unconfirmed
    }

    static func save(
        _ attempt: NotificationPreferenceSaveAttempt, role: CosignNotificationRole
    ) async throws -> (snapshot: NotificationPreferenceSnapshot, combinedAvailable: Bool, superseded: Bool) {
        guard attempt.role == role.rawValue, attempt.confirmsVersion(attempt.expectedVersion),
              Set(attempt.categories.keys) == categoryKeys(for: role) else {
            throw NotificationPreferenceError.invalidInput
        }
        let confirmedVersion: Int
        switch attempt.mode {
        case .combined:
            let (authClient, requestClient, sessionOwnerID) = try await ownerPinnedClients(expectedUserID: attempt.ownerID)
            let rows: [NotificationPreferenceSnapshot] = try await requestClient
                .rpc("save_my_notification_settings_for_owner", params: NotificationSettingsSaveParameters(
                    p_expected_user_id: attempt.ownerID, p_role: attempt.role,
                    p_push_enabled: attempt.pushEnabled, p_email_enabled: attempt.emailEnabled,
                    p_category_preferences: attempt.categories, p_expected_version: attempt.expectedVersion,
                    p_request_id: attempt.requestID
                ))
                .execute().value
            try verifyOwner(expectedUserID: attempt.ownerID, sessionOwnerID: sessionOwnerID, authClient: authClient)
            guard rows.count == 1, valid(rows[0], for: role), attempt.matches(rows[0]) else {
                throw NotificationPreferenceError.unconfirmed
            }
            confirmedVersion = rows[0].version
        case .legacyPush:
            let result = try await savePush(
                expectedUserID: attempt.ownerID, role: role, pushEnabled: attempt.pushEnabled,
                categories: attempt.categories, expectedVersion: attempt.expectedVersion, requestID: attempt.requestID
            )
            guard result.push_enabled == attempt.pushEnabled, result.category_preferences == attempt.categories else {
                throw NotificationPreferenceError.unconfirmed
            }
            confirmedVersion = result.version
        case .legacyEmail:
            let result = try await saveEmail(
                expectedUserID: attempt.ownerID, role: role, emailEnabled: attempt.emailEnabled,
                expectedVersion: attempt.expectedVersion, requestID: attempt.requestID
            )
            guard result.email_enabled == attempt.emailEnabled else { throw NotificationPreferenceError.unconfirmed }
            confirmedVersion = result.version
        }
        guard attempt.confirmsVersion(confirmedVersion) else { throw NotificationPreferenceError.unconfirmed }

        // An exact retry returns its historical receipt. Refresh before showing
        // preferences or reconciling registration so newer choices stay visible.
        let (latest, combinedAvailable) = try await load(role: role, expectedUserID: attempt.ownerID)
        let superseded = latest.version > confirmedVersion
        guard attempt.acceptsReadback(latest, confirmedVersion: confirmedVersion) else {
            throw NotificationPreferenceError.unconfirmed
        }
        return (latest, combinedAvailable, superseded)
    }

    private static func savePush(
        expectedUserID: UUID,
        role: CosignNotificationRole,
        pushEnabled: Bool,
        categories: [String: Bool],
        expectedVersion: Int,
        requestID: UUID
    ) async throws -> PushNotificationPreferenceSnapshot {
        guard expectedVersion >= 0,
              Set(categories.keys) == categoryKeys(for: role) else {
            throw NotificationPreferenceError.invalidInput
        }
        let (authClient, requestClient, sessionOwnerID) = try await ownerPinnedClients(
            expectedUserID: expectedUserID
        )
        let rows: [PushNotificationPreferenceSnapshot] = try await requestClient
            .rpc("save_my_notification_preferences_for_owner", params:
                NotificationPreferenceSaveParameters(
                    p_expected_user_id: expectedUserID,
                    p_role: role,
                    p_push_enabled: pushEnabled,
                    p_category_preferences: categories,
                    p_expected_version: expectedVersion,
                    p_request_id: requestID
                ))
            .execute().value
        guard rows.count == 1, valid(rows[0], for: role) else {
            throw NotificationPreferenceError.unconfirmed
        }
        try verifyOwner(
            expectedUserID: expectedUserID,
            sessionOwnerID: sessionOwnerID,
            authClient: authClient
        )
        return rows[0]
    }

    private static func saveEmail(
        expectedUserID: UUID,
        role: CosignNotificationRole,
        emailEnabled: Bool,
        expectedVersion: Int,
        requestID: UUID
    ) async throws -> EmailNotificationPreferenceSnapshot {
        guard expectedVersion >= 0 else { throw NotificationPreferenceError.invalidInput }
        let (authClient, requestClient, sessionOwnerID) = try await ownerPinnedClients(
            expectedUserID: expectedUserID
        )
        let rows: [EmailNotificationPreferenceSnapshot] = try await requestClient
            .rpc("save_my_notification_email_preference_for_owner", params:
                NotificationEmailPreferenceSaveParameters(
                    p_expected_user_id: expectedUserID,
                    p_role: role,
                    p_email_enabled: emailEnabled,
                    p_expected_version: expectedVersion,
                    p_request_id: requestID
                ))
            .execute().value
        guard rows.count == 1, valid(rows[0]) else {
            throw NotificationPreferenceError.unconfirmed
        }
        try verifyOwner(
            expectedUserID: expectedUserID,
            sessionOwnerID: sessionOwnerID,
            authClient: authClient
        )
        return rows[0]
    }

    private static func ownerPinnedClients(
        expectedUserID: UUID
    ) async throws -> (auth: SupabaseClient, request: SupabaseClient, ownerID: UUID) {
        let authClient = try CosignBackend.client
        let session = try await authClient.auth.session
        guard session.user.id == expectedUserID else {
            throw NotificationPreferenceError.ownerChanged
        }
        let requestClient = try CosignBackend.client(accessToken: session.accessToken)
        let activeOwnerID = authClient.auth.currentSession?.user.id
        guard activeOwnerID == expectedUserID, activeOwnerID == session.user.id else {
            throw NotificationPreferenceError.ownerChanged
        }
        return (authClient, requestClient, session.user.id)
    }

    private static func verifyOwner(
        expectedUserID: UUID,
        sessionOwnerID: UUID,
        authClient: SupabaseClient
    ) throws {
        let activeOwnerID = authClient.auth.currentSession?.user.id
        guard activeOwnerID == expectedUserID, activeOwnerID == sessionOwnerID else {
            throw NotificationPreferenceError.ownerChanged
        }
    }

    static func isStale(_ error: Error) -> Bool {
        guard let error = error as? PostgrestError else { return false }
        return error.code == "40001" && error.message == "stale_notification_preferences"
    }

    private static func valid(_ snapshot: NotificationPreferenceSnapshot, for role: CosignNotificationRole) -> Bool {
        Set(snapshot.category_preferences.keys) == categoryKeys(for: role)
            && validVersion(snapshot.version, updatedAt: snapshot.updated_at)
    }

    private static func valid(
        _ snapshot: PushNotificationPreferenceSnapshot,
        for role: CosignNotificationRole
    ) -> Bool {
        Set(snapshot.category_preferences.keys) == categoryKeys(for: role)
            && validVersion(snapshot.version, updatedAt: snapshot.updated_at)
    }

    private static func valid(_ snapshot: EmailNotificationPreferenceSnapshot) -> Bool {
        validVersion(snapshot.version, updatedAt: snapshot.updated_at)
    }

    private static func validVersion(_ version: Int, updatedAt: String?) -> Bool {
        guard version >= 0 else { return false }
        if version == 0 { return updatedAt == nil }
        guard let updatedAt else { return false }
        return DealPaymentTimestamp.date(from: updatedAt) != nil
    }
}

private struct APNsDeviceRegistrationParameters: Encodable {
    let p_device_id: UUID
    let p_device_token: String
    let p_environment: String
    let p_bundle_id: String
}

private struct APNsDeviceRevocationParameters: Encodable {
    let p_device_id: UUID
}

private struct APNsPreviousOwnerCleanupParameters: Encodable {
    let p_device_id: UUID
    let p_bundle_id: String
}

/// Keeps APNs token material and a stable installation identity in the device-only Keychain.
private enum APNsDeviceKeychain {
    private static let service = "com.cosign.apns-registration.v1"
    private static let installationAccount = "installation-id"
    private static let tokenAccount = "device-token"
    private static let registeredOwnerAccount = "registered-owner-id"
    private static let registrationAttemptOwnerAccount = "registration-attempt-owner-id"

    static func existingInstallationID() -> UUID? {
        guard let data = read(account: installationAccount),
              let value = String(data: data, encoding: .utf8) else { return nil }
        return UUID(uuidString: value)
    }

    static func installationID() -> UUID? {
        if let id = existingInstallationID() { return id }
        let id = UUID()
        guard write(Data(id.uuidString.utf8), account: installationAccount) else { return nil }
        return id
    }

    static func token() -> String? {
        guard let data = read(account: tokenAccount),
              let token = String(data: data, encoding: .utf8),
              isValidToken(token) else {
            return nil
        }
        return token
    }

    @discardableResult
    static func save(token: String) -> Bool {
        guard isValidToken(token) else { return false }
        return write(Data(token.utf8), account: tokenAccount)
    }

    static func registeredOwnerID() -> UUID? {
        guard let data = read(account: registeredOwnerAccount),
              let value = String(data: data, encoding: .utf8) else { return nil }
        return UUID(uuidString: value)
    }

    @discardableResult
    static func saveRegisteredOwnerID(_ ownerID: UUID) -> Bool {
        return write(Data(ownerID.uuidString.utf8), account: registeredOwnerAccount)
    }

    static func registrationAttemptOwnerID() -> UUID? {
        guard let data = read(account: registrationAttemptOwnerAccount),
              let value = String(data: data, encoding: .utf8) else { return nil }
        return UUID(uuidString: value)
    }

    @discardableResult
    static func saveRegistrationAttemptOwnerID(_ ownerID: UUID) -> Bool {
        write(Data(ownerID.uuidString.utf8), account: registrationAttemptOwnerAccount)
    }

    static func clearRegistrationAttemptOwnerID(ifMatching ownerID: UUID) {
        guard registrationAttemptOwnerID() == ownerID else { return }
        SecItemDelete(baseQuery(account: registrationAttemptOwnerAccount) as CFDictionary)
    }

    static func clearRegistrationOwnerState(for ownerID: UUID) {
        if registeredOwnerID() == ownerID {
            clearRegisteredOwnerID()
        }
        clearRegistrationAttemptOwnerID(ifMatching: ownerID)
    }

    static func clearRegisteredOwnerID() {
        SecItemDelete(baseQuery(account: registeredOwnerAccount) as CFDictionary)
    }

    private static func isValidToken(_ token: String) -> Bool {
        token.range(of: #"^[0-9a-f]{64,512}$"#, options: .regularExpression) != nil
    }

    private static func read(account: String) -> Data? {
        var query = baseQuery(account: account)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess else { return nil }
        return result as? Data
    }

    private static func write(_ data: Data, account: String) -> Bool {
        let query = baseQuery(account: account)
        let updateStatus = SecItemUpdate(
            query as CFDictionary,
            [kSecValueData as String: data] as CFDictionary
        )
        if updateStatus == errSecSuccess { return true }
        guard updateStatus == errSecItemNotFound else { return false }

        var add = query
        add[kSecValueData as String] = data
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let addStatus = SecItemAdd(add as CFDictionary, nil)
        if addStatus == errSecSuccess { return true }
        guard addStatus == errSecDuplicateItem else { return false }
        return SecItemUpdate(
            query as CFDictionary,
            [kSecValueData as String: data] as CFDictionary
        ) == errSecSuccess
    }

    private static func baseQuery(account: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
    }
}

/// Coordinates explicit OS permission, APNs token refresh, server consent, and account changes.
@MainActor
final class NativePushRegistrationCoordinator {
    static let shared = NativePushRegistrationCoordinator()

    private var authWatcher: Task<Void, Never>?
    private var launchState = NativePushRegistrationLaunchState()
    private var reconciliationTask: Task<Void, Never>?
    private var sessionRetirementTask: Task<Void, Never>?
    private var registrationRetryTask: Task<Void, Never>?
    private var registrationRetryGeneration = 0
    private var reconcileAgain = false
    private var signOutInProgress = false

    private init() {}

    func start() async {
        if authWatcher == nil, let client = try? CosignBackend.client {
            authWatcher = Task { [weak self] in
                for await _ in client.auth.authStateChanges {
                    guard !Task.isCancelled, let self else { continue }
                    await self.authenticatedOwnerChanged(client.auth.currentSession?.user.id)
                }
            }
        }
        await reconcile()
    }

    private func authenticatedOwnerChanged(_ ownerID: UUID?) async {
        launchState.observeOwner(ownerID)
        guard ownerID != nil else { return }
        await reconcile()
    }

    /// Call only after the user enables Push alerts in notification preferences.
    func requestPermissionFromUserAction() async -> NotificationPlatformPermission {
        guard CosignBackend.pushRegistrationEnabled else { return .unavailable }
        return await NotificationPreferencesService.requestPlatformPermission()
    }

    func didRegister(deviceToken: Data) async {
        let token = deviceToken.map { String(format: "%02x", $0) }.joined()
        guard token.count >= 64, APNsDeviceKeychain.save(token: token) else {
            scheduleRegistrationRetry(
                after: launchState.recordRemoteRegistrationFailure()
            )
            return
        }
        launchState.finishRemoteRegistrationRequest(succeeded: true)
        cancelRegistrationRetry(resetBackoff: true)
        await reconcile()
    }

    func didFailRegistration() {
        scheduleRegistrationRetry(
            after: launchState.recordRemoteRegistrationFailure()
        )
    }

    /// Re-checks consent and OS authorization whenever auth changes or the app returns to foreground.
    func reconcile() async {
        await reconcile(resetRegistrationRetryBudget: true)
    }

    private func reconcile(resetRegistrationRetryBudget: Bool) async {
        guard !signOutInProgress, sessionRetirementTask == nil else { return }
        if resetRegistrationRetryBudget {
            cancelRegistrationRetry(resetBackoff: true)
        }
        if let reconciliationTask {
            reconcileAgain = true
            await reconciliationTask.value
            return
        }

        let task = Task { @MainActor [weak self] in
            guard let self else { return }
            repeat {
                self.reconcileAgain = false
                await self.performReconciliation()
            } while self.reconcileAgain && !self.signOutInProgress
            self.reconciliationTask = nil
        }
        reconciliationTask = task
        await task.value
    }

    private func performReconciliation() async {
        guard !signOutInProgress,
              let client = try? CosignBackend.client,
              let session = try? await client.auth.session else {
            launchState.observeOwner(nil)
            return
        }
        let ownerID = session.user.id

        let previousRegistrationOwners = Set([
            APNsDeviceKeychain.registeredOwnerID(),
            APNsDeviceKeychain.registrationAttemptOwnerID()
        ].compactMap { $0 }.filter { $0 != ownerID })
        if !previousRegistrationOwners.isEmpty {
            guard let installationID = APNsDeviceKeychain.existingInstallationID(),
                  Bundle.main.bundleIdentifier == "com.join-cosign.ios" else { return }
            do {
                _ = try await NotificationPreferencesService.clearPreviousOwnerAPNsInstallation(
                    installationID: installationID,
                    bundleID: "com.join-cosign.ios",
                    expectedOwnerID: ownerID
                )
                guard !signOutInProgress,
                      client.auth.currentSession?.user.id == ownerID else { return }
                for previousOwnerID in previousRegistrationOwners {
                    APNsDeviceKeychain.clearRegistrationOwnerState(for: previousOwnerID)
                }
            } catch {
                // Retry on the next auth or foreground change before registering
                // or reconciling this installation under the new account.
                return
            }
        }
        guard !signOutInProgress,
              client.auth.currentSession?.user.id == ownerID else { return }
        launchState.observeOwner(ownerID)

        let hasConsent = try? await NotificationPreferencesService.hasPushConsentAcrossRoles(
            expectedUserID: ownerID)
        guard !signOutInProgress, launchState.authenticatedOwnerID == ownerID,
              client.auth.currentSession?.user.id == ownerID else { return }
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        guard !signOutInProgress, launchState.authenticatedOwnerID == ownerID,
              client.auth.currentSession?.user.id == ownerID else { return }
        let permission = NotificationPlatformPermission(settings.authorizationStatus)
        let configuration = registrationConfiguration()
        let token = APNsDeviceKeychain.token()
        let decision = NativePushRegistrationPolicy.decision(
            hasPushConsent: hasConsent,
            permissionAllowsPush: permission.allowsRemoteNotifications,
            token: token,
            configuration: configuration,
            requestAlreadyMade: launchState.requestMadeThisLaunch,
            requestInFlight: launchState.requestInFlight
        )

        switch decision {
        case .revoke:
            cancelRegistrationRetry(resetBackoff: true)
            launchState.resetRemoteRegistrationRequest()
            await revokeCurrentOwnerDevice(ownerID: ownerID)
        case .requestRemoteRegistration:
            guard launchState.beginRemoteRegistrationRequest() else { return }
            UIApplication.shared.registerForRemoteNotifications()
        case .wait:
            cancelRegistrationRetry(resetBackoff: true)
            return
        case let .register(token):
            guard let configuration,
                  !signOutInProgress, launchState.authenticatedOwnerID == ownerID,
                  client.auth.currentSession?.user.id == ownerID,
                  let installationID = APNsDeviceKeychain.installationID() else { return }
            // Persist the owner before the RPC. If the process exits after the
            // server commits but before its response is saved, sign-out still
            // knows which account must revoke this installation.
            guard APNsDeviceKeychain.saveRegistrationAttemptOwnerID(ownerID) else { return }
            do {
                let registeredOwnerID = try await NotificationPreferencesService.registerAPNsDevice(
                    installationID: installationID,
                    token: token,
                    environment: configuration.environment,
                    bundleID: configuration.bundleID,
                    expectedOwnerID: ownerID
                )
                guard registeredOwnerID == ownerID,
                      NativePushRegistrationPolicy.mayCommitRegistration(
                          expectedOwnerID: ownerID,
                          activeOwnerID: client.auth.currentSession?.user.id
                      ), !signOutInProgress,
                      launchState.authenticatedOwnerID == ownerID else {
                    if !signOutInProgress { reconcileAgain = true }
                    return
                }
                guard APNsDeviceKeychain.saveRegisteredOwnerID(registeredOwnerID) else {
                    scheduleRegistrationRetry(
                        after: launchState.recordRemoteRegistrationFailure()
                    )
                    return
                }
                APNsDeviceKeychain.clearRegistrationAttemptOwnerID(ifMatching: ownerID)
                cancelRegistrationRetry(resetBackoff: true)
            } catch {
                // Keep the token and attempt owner in Keychain while a bounded
                // retry recovers transient server failures.
                if client.auth.currentSession?.user.id != ownerID {
                    reconcileAgain = true
                } else {
                    scheduleRegistrationRetry(
                        after: launchState.recordRemoteRegistrationFailure()
                    )
                }
                return
            }

            // APNs can rotate a token without an app restart. Request its current
            // value once per authenticated account and launch.
            guard !signOutInProgress, launchState.authenticatedOwnerID == ownerID,
                  client.auth.currentSession?.user.id == ownerID,
                  launchState.beginRemoteRegistrationRequest() else { return }
            UIApplication.shared.registerForRemoteNotifications()
        }
    }

    private func registrationConfiguration() -> APNsDeviceRegistrationConfiguration? {
        guard CosignBackend.pushRegistrationEnabled else { return nil }
        let info = Bundle.main.infoDictionary ?? [:]
        return APNsDeviceRegistrationConfiguration(
            backendEnvironment: info["COSIGN_BACKEND_ENVIRONMENT"] as? String,
            apnsEnvironment: info["COSIGN_APNS_ENVIRONMENT"] as? String,
            bundleID: Bundle.main.bundleIdentifier
        )
    }

    private func scheduleRegistrationRetry(after delayNanoseconds: UInt64?) {
        guard let delayNanoseconds,
              let ownerID = launchState.authenticatedOwnerID,
              !signOutInProgress else { return }
        registrationRetryGeneration += 1
        registrationRetryTask?.cancel()
        let generation = registrationRetryGeneration
        registrationRetryTask = Task { @MainActor [weak self] in
            do {
                try await Task.sleep(nanoseconds: delayNanoseconds)
            } catch {
                return
            }
            guard let self, !Task.isCancelled, !self.signOutInProgress,
                  self.registrationRetryGeneration == generation,
                  self.launchState.authenticatedOwnerID == ownerID else { return }
            self.registrationRetryTask = nil
            await self.reconcile(resetRegistrationRetryBudget: false)
        }
    }

    private func cancelRegistrationRetry(resetBackoff: Bool) {
        registrationRetryGeneration += 1
        registrationRetryTask?.cancel()
        registrationRetryTask = nil
        if resetBackoff { launchState.resetRegistrationRetryBackoff() }
    }

    private func revokeCurrentOwnerDevice(ownerID: UUID) async {
        guard let installationID = APNsDeviceKeychain.existingInstallationID(),
              NativePushRegistrationPolicy.mayHaveServerRegistration(
                  ownerID: ownerID,
                  registeredOwnerID: APNsDeviceKeychain.registeredOwnerID(),
                  registrationAttemptOwnerID: APNsDeviceKeychain.registrationAttemptOwnerID()
              ) else {
            return
        }
        do {
            _ = try await NotificationPreferencesService.revokeAPNsDevice(
                installationID: installationID,
                expectedOwnerID: ownerID
            )
            APNsDeviceKeychain.clearRegistrationOwnerState(for: ownerID)
        } catch {
            // The server preference trigger remains the backstop for consent opt-out.
        }
    }

    /// Revokes the installation before any app sign-out route drops its owner session.
    func performSignOut(_ signOut: @MainActor () async throws -> Void) async throws {
        guard !signOutInProgress else { return }
        signOutInProgress = true
        cancelRegistrationRetry(resetBackoff: true)
        reconcileAgain = false
        if let reconciliationTask {
            await reconciliationTask.value
        }
        do {
            let ownerID = (try? CosignBackend.client.auth.currentSession?.user.id)
                ?? launchState.authenticatedOwnerID
            if let ownerID {
                launchState.observeOwner(ownerID)
                if NativePushRegistrationPolicy.mayHaveServerRegistration(
                    ownerID: ownerID,
                    registeredOwnerID: APNsDeviceKeychain.registeredOwnerID(),
                    registrationAttemptOwnerID: APNsDeviceKeychain.registrationAttemptOwnerID()
                ) {
                    try await revokeCurrentOwnerDeviceBeforeSignOut(ownerID: ownerID)
                }
            }
            try await signOut()
            if let ownerID = launchState.authenticatedOwnerID {
                APNsDeviceKeychain.clearRegistrationOwnerState(for: ownerID)
            }
            launchState.observeOwner(nil)
            signOutInProgress = false
        } catch {
            signOutInProgress = false
            await reconcile()
            throw error
        }
    }

    private func revokeCurrentOwnerDeviceBeforeSignOut(ownerID: UUID) async throws {
        guard let installationID = APNsDeviceKeychain.existingInstallationID() else {
            throw NotificationPreferenceError.unconfirmed
        }
        _ = try await NotificationPreferencesService.revokeAPNsDevice(
            installationID: installationID,
            expectedOwnerID: ownerID
        )
        APNsDeviceKeychain.clearRegistrationOwnerState(for: ownerID)
        launchState.resetRemoteRegistrationRequest()
    }

    /// Ends an existing device registration after the exact Auth session
    /// has already been removed locally. New registration waits for this step.
    func retireInstallationAfterSessionRevocation(ownerID: UUID, accessToken: String) async {
        while let pending = sessionRetirementTask { await pending.value }
        guard NativePushRegistrationPolicy.mayHaveServerRegistration(
            ownerID: ownerID,
            registeredOwnerID: APNsDeviceKeychain.registeredOwnerID(),
            registrationAttemptOwnerID: APNsDeviceKeychain.registrationAttemptOwnerID()
        ) else { return }

        let task = Task { @MainActor in
            if launchState.authenticatedOwnerID == ownerID {
                cancelRegistrationRetry(resetBackoff: true)
            }
            await reconciliationTask?.value
            await retireExistingInstallation(ownerID: ownerID, accessToken: accessToken)
            sessionRetirementTask = nil

            let activeOwnerID = (try? CosignBackend.client)?.auth.currentSession?.user.id
            launchState.observeOwner(activeOwnerID)
            if activeOwnerID != nil { Task { await reconcile() } }
        }
        sessionRetirementTask = task
        await task.value
    }

    private func retireExistingInstallation(ownerID: UUID, accessToken: String) async {
        guard let client = try? CosignBackend.client,
              client.auth.currentSession?.user.id != ownerID,
              let installationID = APNsDeviceKeychain.existingInstallationID(),
              NativePushRegistrationPolicy.mayHaveServerRegistration(
                  ownerID: ownerID,
                  registeredOwnerID: APNsDeviceKeychain.registeredOwnerID(),
                  registrationAttemptOwnerID: APNsDeviceKeychain.registrationAttemptOwnerID()
              ) else { return }

        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 8
        configuration.timeoutIntervalForResource = 8
        let transport = URLSession(configuration: configuration)
        defer { transport.finishTasksAndInvalidate() }
        do {
            _ = try await NotificationPreferencesService.revokeAPNsDevice(
                installationID: installationID, accessToken: accessToken, transport: transport
            )
            if APNsDeviceKeychain.existingInstallationID() == installationID {
                APNsDeviceKeychain.clearRegistrationOwnerState(for: ownerID)
            }
        } catch {
            // Preserve the marker so the next authorized reconciliation can retry.
        }
    }
}
