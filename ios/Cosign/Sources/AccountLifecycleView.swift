import CryptoKit
import SwiftUI
import UIKit
import Security
import Supabase
import UniformTypeIdentifiers

struct AccountPolicyLink: Identifiable {
    enum Page: String, CaseIterable {
        case privacy = "privacy"
        case terms = "terms"
        case communityGuidelines = "community-guidelines"
        case accountDeletion = "account-deletion"
    }

    let id: Page
    let url: URL

    var title: String {
        switch id {
        case .privacy: "Privacy policy"
        case .terms: "Terms of service"
        case .communityGuidelines: "Community guidelines"
        case .accountDeletion: "Account deletion policy"
        }
    }

    static var configured: [Self] {
        links(siteOrigin: Bundle.main.object(forInfoDictionaryKey: "COSIGN_SITE_ORIGIN") as? String)
    }

    static func links(siteOrigin: String?) -> [Self] {
        guard let siteOrigin,
              let components = URLComponents(string: siteOrigin.trimmingCharacters(in: .whitespacesAndNewlines)),
              components.scheme?.lowercased() == "https",
              let host = components.host, !host.isEmpty,
              components.user == nil,
              components.password == nil,
              components.path.isEmpty || components.path == "/",
              components.query == nil,
              components.fragment == nil else { return [] }

        return Page.allCases.compactMap { page in
            var route = components
            route.path = "/\(page.rawValue)"
            return route.url.map { Self(id: page, url: $0) }
        }
    }
}

private enum AccountLifecycleActionError: Error {
    case signedInAccountChanged
}

private enum AccountLifecycleIdentityPolicy {
    static func normalizedEmail(_ email: String?) -> String? {
        let trimmed = email?.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed?.isEmpty == false ? trimmed : nil
    }

    static func emailsMatch(_ lhs: String?, _ rhs: String?) -> Bool {
        guard let lhs, let rhs else { return lhs == nil && rhs == nil }
        return lhs.caseInsensitiveCompare(rhs) == .orderedSame
    }

    static func matches(
        expectedUserID: UUID,
        expectedEmail: String?,
        activeUserID: UUID,
        activeEmail: String?
    ) -> Bool {
        expectedUserID == activeUserID &&
            emailsMatch(expectedEmail, activeEmail)
    }
}

struct AccountDataPreparedExport: Equatable {
    let fileURL: URL
    let ownerID: UUID
    let email: String?

    func belongsTo(userID: UUID?, email: String?) -> Bool {
        guard let userID else { return false }
        return AccountLifecycleIdentityPolicy.matches(
            expectedUserID: ownerID, expectedEmail: self.email,
            activeUserID: userID, activeEmail: AccountLifecycleIdentityPolicy.normalizedEmail(email)
        )
    }
}

struct AccountDataExportShare: Identifiable, Equatable {
    let id: UUID
    let export: AccountDataPreparedExport
    let generation: Int
    let verifiedCredential: Data

    func mayProvideFile(
        current: Self?, generation: Int, activeOwnerID: UUID?, activeEmail: String?, credential: Data?
    ) -> Bool {
        id == current?.id && self.generation == generation && verifiedCredential == credential
            && export.belongsTo(userID: activeOwnerID, email: activeEmail)
    }

    func mayFinish(prepared: AccountDataPreparedExport?, current: Self?, generation: Int) -> Bool {
        export == prepared && self.generation == generation && (current == nil || current?.id == id)
    }
}

enum AccountLifecycleAuthContextPolicy {
    static func didChangeIdentity(
        previousUserID: UUID?, previousEmail: String?,
        nextUserID: UUID?, nextEmail: String?
    ) -> Bool {
        guard previousUserID == nextUserID else { return true }
        guard previousUserID != nil else { return false }
        return !AccountLifecycleIdentityPolicy.emailsMatch(previousEmail, nextEmail)
    }

    static func mayApplyAccountLookup(
        requestGeneration: Int,
        currentGeneration: Int,
        expectedUserID: UUID?,
        resolvedUserID: UUID
    ) -> Bool {
        requestGeneration == currentGeneration &&
            (expectedUserID == nil || expectedUserID == resolvedUserID)
    }
}

enum AccountLifecycleActionRequestPolicy {
    static func accepts(
        requestGeneration: Int,
        currentGeneration: Int,
        expectedUserID: UUID,
        activeUserID: UUID?
    ) -> Bool {
        requestGeneration == currentGeneration && expectedUserID == activeUserID
    }
}

/// Preview builds and a future Release use separate opt-ins for owner account
/// RPCs. The server owns all scheduling and erasure decisions.
private enum AccountLifecycleBackendPolicy {
    enum Access: Equatable {
        case preview
        case release
    }

    static let stagingURL = "https://uezrfdruqotvwzlzglqi.supabase.co"
    static let previewFlag = "COSIGN_ENABLE_ACCOUNT_LIFECYCLE_PREVIEW"
    static let releaseFlag = "COSIGN_ENABLE_ACCOUNT_LIFECYCLE"

    static func access(
        previewEnabled: String?,
        releaseEnabled: String?,
        environment: String?,
        supabaseURL: String?
    ) -> Access? {
        guard let environment,
              let supabaseURL,
              let components = URLComponents(string: supabaseURL),
              components.user == nil,
              components.password == nil,
              components.query == nil,
              components.fragment == nil,
              components.path.isEmpty || components.path == "/",
              let host = components.host?.lowercased() else {
            return nil
        }

        if environment == "production" {
            guard releaseEnabled == "YES",
                  components.scheme == "https", components.port == nil,
                  SupabaseBackendHostPolicy.isProductionHost(host) else { return nil }
            return .release
        }

        guard previewEnabled == "YES" else { return nil }
        if environment == "staging" {
            guard components.scheme == "https", components.port == nil,
                  SupabaseBackendHostPolicy.isStagingHost(host) else { return nil }
            return .preview
        }

        guard environment == "development",
              host == "localhost" || host == "127.0.0.1",
              components.port == 54321,
              components.scheme == "http" || components.scheme == "https" else {
            return nil
        }
        return .preview
    }

    static var currentAccess: Access? {
        let info = Bundle.main.infoDictionary ?? [:]
        return access(
            previewEnabled: info[previewFlag] as? String,
            releaseEnabled: info[releaseFlag] as? String,
            environment: info["COSIGN_BACKEND_ENVIRONMENT"] as? String,
            supabaseURL: info["COSIGN_SUPABASE_URL"] as? String
        )
    }

    static var isEnabledForCurrentBundle: Bool { currentAccess != nil }
}

private enum AccountLifecycleStatusLoadPolicy {
    static func mayApply(
        requestGeneration: Int,
        currentGeneration: Int,
        expectedUserID: UUID,
        expectedEmail: String?,
        activeUserID: UUID?,
        activeEmail: String?
    ) -> Bool {
        guard let activeUserID else { return false }
        return requestGeneration == currentGeneration && AccountLifecycleIdentityPolicy.matches(
            expectedUserID: expectedUserID,
            expectedEmail: expectedEmail,
            activeUserID: activeUserID,
            activeEmail: activeEmail
        )
    }
}

private struct AccountLifecycleCancellationPolicy: Decodable, Equatable {
    let policy_version: String
    let cancellation_days: Int

    var isValid: Bool {
        !policy_version.isEmpty
            && policy_version == policy_version.trimmingCharacters(in: .whitespacesAndNewlines)
            && cancellation_days > 0
    }
}

private enum AccountLifecycleConfirmationPolicy {
    enum Mode: Equatable {
        case reviewOnly
        case approved(AccountLifecycleCancellationPolicy)

        var approvedPolicy: AccountLifecycleCancellationPolicy? {
            if case let .approved(policy) = self { return policy }
            return nil
        }

        func matchesConsent(on request: AccountLifecycleDeletionRequest) -> Bool {
            switch self {
            case .reviewOnly:
                return request.cancellation_policy_version == nil && request.cancellation_days == nil
                    && request.cancellation_deadline_at == nil
            case .approved(let policy):
                return request.cancellationPolicy == policy
            }
        }
    }

    static func authorization(for status: AccountLifecycleStatus?) -> Mode? {
        guard let status, let request = status.request, request.status == .requested,
              request.cancellation_deadline_at == nil,
              request.cancellation_policy_version == nil, request.cancellation_days == nil,
              status.preflight?.allowsConfirmation == true else { return nil }
        if let policy = status.confirmation_policy {
            guard policy.isValid, status.policy_approved, !status.review_required,
                  !status.durationDecisionPending else { return nil }
            return .approved(policy)
        }
        guard !status.policy_approved, !status.deletion_execution_enabled, status.review_required,
              status.durationDecisionPending else { return nil }
        return .reviewOnly
    }

    static func shouldClear(
        previousRequestID: UUID?,
        nextRequestID: UUID?,
        nextStatus: AccountLifecycleDeletionRequestStatus?
    ) -> Bool {
        guard let nextRequestID,
              nextRequestID == previousRequestID,
              nextStatus == .requested else {
            return true
        }
        return false
    }
}

private enum AccountLifecycleReauthenticationRequestPolicy {
    static func matches(expectedRequestID: UUID?, currentRequestID: UUID?) -> Bool {
        guard let expectedRequestID, let currentRequestID else { return false }
        return expectedRequestID == currentRequestID
    }
}

enum AccountDataExportFileStore {
    private static let filenamePrefix = "Cosign account data-"
    private static let filenameSuffix = ".json"

    static func write(
        _ data: Data,
        fileID: UUID,
        temporaryDirectory: URL = FileManager.default.temporaryDirectory
    ) throws -> URL {
        let url = temporaryDirectory
            .appendingPathComponent("\(filenamePrefix)\(fileID.uuidString.lowercased())\(filenameSuffix)")
        do {
            try data.write(to: url, options: .atomic)
            #if os(iOS)
            try FileManager.default.setAttributes(
                [.protectionKey: FileProtectionType.completeUnlessOpen],
                ofItemAtPath: url.path
            )
            #endif
        } catch {
            try? FileManager.default.removeItem(at: url)
            throw error
        }
        return url
    }

    @discardableResult
    static func remove(
        _ url: URL?,
        temporaryDirectory: URL = FileManager.default.temporaryDirectory
    ) -> Bool {
        guard let url else { return false }
        let directory = temporaryDirectory.standardizedFileURL
        let candidate = url.standardizedFileURL
        guard isManagedExport(candidate, in: directory) else { return false }
        do {
            try FileManager.default.removeItem(at: candidate)
            return true
        } catch {
            return false
        }
    }

    @discardableResult
    static func removeExpiredExports(
        olderThan cutoff: Date,
        keeping activeURL: URL? = nil,
        temporaryDirectory: URL = FileManager.default.temporaryDirectory
    ) -> Int {
        let directory = temporaryDirectory.standardizedFileURL
        let activeFile = activeURL?.standardizedFileURL
        guard let candidates = try? FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.isRegularFileKey, .contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else {
            return 0
        }

        return candidates.reduce(into: 0) { removedCount, candidate in
            guard isManagedExport(candidate, in: directory),
                  candidate.standardizedFileURL != activeFile,
                  let values = try? candidate.resourceValues(
                    forKeys: [.isRegularFileKey, .contentModificationDateKey]
                  ),
                  values.isRegularFile == true,
                  let modified = values.contentModificationDate,
                  modified < cutoff,
                  remove(candidate, temporaryDirectory: directory) else {
                return
            }
            removedCount += 1
        }
    }

    private static func isManagedExport(_ candidate: URL, in directory: URL) -> Bool {
        guard candidate.deletingLastPathComponent().standardizedFileURL == directory,
              candidate.pathExtension == "json",
              candidate.lastPathComponent.hasPrefix(filenamePrefix),
              candidate.lastPathComponent.hasSuffix(filenameSuffix) else {
            return false
        }
        let identifier = candidate.lastPathComponent
            .dropFirst(filenamePrefix.count)
            .dropLast(filenameSuffix.count)
        guard let requestID = UUID(uuidString: String(identifier)) else { return false }
        return String(identifier) == requestID.uuidString.lowercased()
    }
}

private enum AccountLifecycleRequestKind: String, Codable {
    case deletion
    case deletionCancellation
    case export
}

private struct AccountLifecycleRequestAttempt: Codable, Equatable {
    let ownerID: UUID
    let kind: AccountLifecycleRequestKind
    let requestID: UUID
}

private enum AccountLifecycleRequestAttemptStoreError: Error {
    case unavailable(OSStatus)
    case invalidSavedAttempt
}

// Keep the same idempotency key across a timeout, app restart, or view rebuild.
// These IDs contain no user data and stay in this device's Keychain.
private enum AccountLifecycleRequestAttemptStore {
    static func service(
        _ kind: AccountLifecycleRequestKind,
        access: AccountLifecycleBackendPolicy.Access?
    ) -> String {
        let prefix = access == .release ? "com.cosign.account-lifecycle.production" : "com.cosign.account-lifecycle"
        return "\(prefix).\(kind.rawValue)"
    }

    private static func query(ownerID: UUID, kind: AccountLifecycleRequestKind) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service(kind, access: AccountLifecycleBackendPolicy.currentAccess),
            kSecAttrAccount as String: ownerID.uuidString.lowercased()
        ]
    }

    static func loadOrCreate(ownerID: UUID, kind: AccountLifecycleRequestKind) throws -> UUID {
        if let saved = try load(ownerID: ownerID, kind: kind) { return saved }

        let attempt = AccountLifecycleRequestAttempt(ownerID: ownerID, kind: kind, requestID: UUID())
        var add = query(ownerID: ownerID, kind: kind)
        add[kSecValueData as String] = try JSONEncoder().encode(attempt)
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let status = SecItemAdd(add as CFDictionary, nil)
        if status == errSecSuccess { return attempt.requestID }
        if status == errSecDuplicateItem, let saved = try load(ownerID: ownerID, kind: kind) {
            return saved
        }
        throw AccountLifecycleRequestAttemptStoreError.unavailable(status)
    }

    // A newer, explicitly selected request supersedes an unresolved cancellation.
    static func saveCancellation(ownerID: UUID, requestID: UUID) throws {
        let kind = AccountLifecycleRequestKind.deletionCancellation
        let key = query(ownerID: ownerID, kind: kind)
        let data = try JSONEncoder().encode(
            AccountLifecycleRequestAttempt(ownerID: ownerID, kind: kind, requestID: requestID)
        )
        var add = key
        add[kSecValueData as String] = data
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        var status = SecItemAdd(add as CFDictionary, nil)
        if status == errSecDuplicateItem {
            status = SecItemUpdate(key as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        }
        guard status == errSecSuccess else {
            throw AccountLifecycleRequestAttemptStoreError.unavailable(status)
        }
    }

    @discardableResult
    static func clear(
        ownerID: UUID,
        kind: AccountLifecycleRequestKind,
        ifMatching requestID: UUID
    ) throws -> Bool {
        guard let saved = try load(ownerID: ownerID, kind: kind) else { return false }
        guard saved == requestID else { return false }
        let status = SecItemDelete(query(ownerID: ownerID, kind: kind) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw AccountLifecycleRequestAttemptStoreError.unavailable(status)
        }
        return true
    }

    static func load(ownerID: UUID, kind: AccountLifecycleRequestKind) throws -> UUID? {
        var request = query(ownerID: ownerID, kind: kind)
        request[kSecReturnData as String] = true
        request[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(request as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else {
            throw AccountLifecycleRequestAttemptStoreError.unavailable(status)
        }
        guard let data = item as? Data,
              let attempt = try? JSONDecoder().decode(AccountLifecycleRequestAttempt.self, from: data),
              attempt.ownerID == ownerID,
              attempt.kind == kind else {
            throw AccountLifecycleRequestAttemptStoreError.invalidSavedAttempt
        }
        return attempt.requestID
    }
}

private struct AccountLifecycleRequestParameters: Encodable {
    let p_request_id: UUID
}

private struct AccountLifecycleConfirmationParameters: Encodable {
    let p_request_id: UUID
    let p_confirmation: String
}

private struct AccountLifecyclePolicyConfirmationParameters: Encodable {
    let p_request_id: UUID
    let p_confirmation: String
    let p_expected_policy_version: String
    let p_expected_cancellation_days: Int
}

private enum AccountLifecycleDeletionRequestStatus: Equatable, Decodable {
    case requested
    case confirmedPendingReview
    case scheduled
    case processing
    case completed
    case cancelled
    case unknown(String)

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let rawValue = try container.decode(String.self)
        switch rawValue {
        case "requested": self = .requested
        case "confirmed_pending_review": self = .confirmedPendingReview
        case "scheduled": self = .scheduled
        case "processing": self = .processing
        case "completed": self = .completed
        case "cancelled": self = .cancelled
        default: self = .unknown(rawValue)
        }
    }
}

private enum AccountLifecycleAppleRevocationHelp {
    static let url = URL(string: "https://support.apple.com/102571")!

    static func isAvailable(
        requestStatus: AccountLifecycleDeletionRequestStatus?,
        displayedOwnerID: UUID?, currentOwnerID: UUID, hasAppleIdentity: Bool
    ) -> Bool {
        guard displayedOwnerID == currentOwnerID, hasAppleIdentity else { return false }
        switch requestStatus {
        case .requested, .confirmedPendingReview, .scheduled, .processing, .completed: return true
        case .none, .cancelled, .unknown: return false
        }
    }
}

private struct AccountLifecycleDeletionRequest: Decodable, Identifiable {
    let request_id: UUID
    let status: AccountLifecycleDeletionRequestStatus
    let requested_at: String?
    let confirmed_at: String?
    let staff_review_acknowledged_at: String?
    let scheduled_at: String?
    let cancellation_deadline_at: String?
    let cancellation_policy_version: String?
    let cancellation_days: Int?
    let can_cancel: Bool?
    let deletion_started_at: String?
    let completed_at: String?
    let cancelled_at: String?

    var id: UUID { request_id }

    var cancellationPolicy: AccountLifecycleCancellationPolicy? {
        guard let cancellation_policy_version, let cancellation_days, cancellation_deadline_at != nil else { return nil }
        let policy = AccountLifecycleCancellationPolicy(
            policy_version: cancellation_policy_version, cancellation_days: cancellation_days
        )
        return policy.isValid ? policy : nil
    }

    func matches(requestID: UUID, status expectedStatus: AccountLifecycleDeletionRequestStatus) -> Bool {
        id == requestID && status == expectedStatus
    }

    func staffReviewAcknowledgement(parsedBy parse: (String?) -> Date?) -> Date? {
        guard status == .confirmedPendingReview, cancellation_deadline_at == nil,
              let confirmedAt = parse(confirmed_at), let acknowledgedAt = parse(staff_review_acknowledged_at),
              acknowledgedAt >= confirmedAt else { return nil }
        return acknowledgedAt
    }
}

private struct AccountLifecyclePolicyCheck: Decodable, Identifiable {
    let gate: String
    let label: String

    var id: String { gate }
}

private struct AccountLifecyclePreflight: Decodable {
    let workspace_ownership_transfer_count: Int
    let active_deal_count: Int
    let unresolved_payment_count: Int
    let open_safety_case_count: Int
    let connected_social_account_count: Int?
    let unresolved_support_ticket_count: Int?
    let open_wallet_withdrawal_count: Int?
    let eligible: Bool

    var allowsConfirmation: Bool {
        eligible && blockingReasons.isEmpty
    }

    var blockingReasons: [String] {
        var reasons: [String] = []
        if workspace_ownership_transfer_count > 0 {
            reasons.append(countDescription(
                workspace_ownership_transfer_count,
                singular: "Brand workspace needs an ownership transfer",
                plural: "Brand workspaces need ownership transfers"
            ))
        }
        if active_deal_count > 0 {
            reasons.append(countDescription(
                active_deal_count,
                singular: "active deal needs to be completed",
                plural: "active deals need to be completed"
            ))
        }
        if unresolved_payment_count > 0 {
            reasons.append(countDescription(
                unresolved_payment_count,
                singular: "payment obligation needs to be resolved",
                plural: "payment obligations need to be resolved"
            ))
        }
        if open_safety_case_count > 0 {
            reasons.append(countDescription(
                open_safety_case_count,
                singular: "open safety case needs to be resolved",
                plural: "open safety cases need to be resolved"
            ))
        }
        if let connectedSocialAccounts = connected_social_account_count,
           connectedSocialAccounts > 0 {
            reasons.append(countDescription(
                connectedSocialAccounts,
                singular: "connected social account needs to be disconnected",
                plural: "connected social accounts need to be disconnected"
            ))
        }
        if let unresolvedSupportTickets = unresolved_support_ticket_count,
           unresolvedSupportTickets > 0 {
            reasons.append(countDescription(
                unresolvedSupportTickets,
                singular: "support request needs to be resolved",
                plural: "support requests need to be resolved"
            ))
        }
        if let openWalletWithdrawals = open_wallet_withdrawal_count,
           openWalletWithdrawals > 0 {
            reasons.append(countDescription(
                openWalletWithdrawals,
                singular: "wallet withdrawal needs to be cancelled or resolved",
                plural: "wallet withdrawals need to be cancelled or resolved"
            ))
        }
        return reasons
    }

    private func countDescription(
        _ count: Int, singular: String, plural: String
    ) -> String {
        "\(count) \(count == 1 ? singular : plural)"
    }
}

private enum AccountDeletionHoldRoute: Hashable, Identifiable {
    case brandTeam(workspaceID: UUID, actorID: UUID)
    case dealHolds(actorID: UUID)
    case socialAccounts(actorID: UUID)
    case supportCases(actorID: UUID)
    case withdrawalHolds(actorID: UUID)

    var id: Self { self }
}

private struct AccountLifecycleStatus: Decodable {
    let request: AccountLifecycleDeletionRequest?
    let deletion_execution_enabled: Bool
    let review_required: Bool
    let policy_approved: Bool
    let outstanding_checks: [AccountLifecyclePolicyCheck]
    let preflight: AccountLifecyclePreflight?
    let confirmation_policy: AccountLifecycleCancellationPolicy?

    var durationDecisionPending: Bool {
        outstanding_checks.contains { $0.gate == "deletion_cancellation_duration" }
    }
}

private enum AccountLifecycleServiceError: Error {
    case authRequired
    case reauthenticationRequired
    case activeRequestExists
    case preflightBlocked
    case policyChanged
    case requestUnavailable
    case cancellationWindowClosed
    case invalidRequest
    case unavailable

    var shouldRecheckRequest: Bool {
        switch self {
        case .unavailable, .activeRequestExists:
            return true
        default:
            return false
        }
    }

    var shouldRecheckConfirmation: Bool {
        switch self {
        case .unavailable, .requestUnavailable, .preflightBlocked, .policyChanged:
            return true
        default:
            return false
        }
    }

    var shouldRecheckCancellation: Bool {
        switch self {
        case .unavailable, .requestUnavailable, .cancellationWindowClosed:
            return true
        default:
            return false
        }
    }
}

private enum AccountLifecycleReauthenticationResumeAction {
    case status
    case requestDeletion
    case confirmDeletion
    case cancelDeletion
}

private enum AccountLifecycleService {
    static let confirmationPhrase = "DELETE MY COSIGN ACCOUNT"

    static func loadStatus(accessToken: String) async throws -> AccountLifecycleStatus {
        try await call(.status, accessToken: accessToken)
    }

    static func requestDeletion(
        requestID: UUID, accessToken: String
    ) async throws -> AccountLifecycleStatus {
        try await call(.requestDeletion, requestID: requestID, accessToken: accessToken)
    }

    static func confirmDeletion(
        requestID: UUID, phrase: String, mode: AccountLifecycleConfirmationPolicy.Mode, accessToken: String
    ) async throws -> AccountLifecycleStatus {
        guard phrase == confirmationPhrase else { throw AccountLifecycleServiceError.invalidRequest }
        let acknowledgement: AccountLifecycleStatus = try await call(
            .confirmDeletion, requestID: requestID, accessToken: accessToken,
            confirmation: phrase, confirmationPolicy: mode.approvedPolicy
        )
#if DEBUG && targetEnvironment(simulator)
        if ProcessInfo.processInfo.arguments.contains("-cosign.dropAccountDeletionConfirmationResponseForUITests"),
           acknowledgement.request?.matches(requestID: requestID, status: .confirmedPendingReview) == true,
           acknowledgement.request?.scheduled_at == nil,
           acknowledgement.request?.cancellation_deadline_at == nil,
           !acknowledgement.deletion_execution_enabled, !acknowledgement.policy_approved {
            throw AccountLifecycleServiceError.unavailable
        }
#endif
        return acknowledgement
    }

    static func cancelDeletion(
        requestID: UUID, accessToken: String
    ) async throws -> AccountLifecycleStatus {
        let acknowledgement: AccountLifecycleStatus = try await call(
            .cancelDeletion, requestID: requestID, accessToken: accessToken
        )
#if DEBUG && targetEnvironment(simulator)
        if ProcessInfo.processInfo.arguments.contains("-cosign.holdAccountDeletionCancellationResponseForUITests"),
           acknowledgement.request?.matches(requestID: requestID, status: .cancelled) == true,
           !acknowledgement.deletion_execution_enabled, !acknowledgement.policy_approved {
            try await Task.sleep(for: .seconds(45))
            throw AccountLifecycleServiceError.unavailable
        }
#endif
        return acknowledgement
    }

    static func loadCancellationReceipt(
        requestID: UUID, accessToken: String
    ) async throws -> AccountLifecycleDeletionRequest {
        try await call(.cancellationReceipt, requestID: requestID, accessToken: accessToken)
    }

    static func exportAccountData(requestID: UUID, accessToken: String) async throws -> URL {
        let response: AnyJSON = try await call(.export, requestID: requestID, accessToken: accessToken)
        let data = try JSONEncoder().encode(response)
        // A replayed server request still creates a separate device file.
        return try AccountDataExportFileStore.write(data, fileID: UUID())
    }

    private enum Action {
        case status
        case requestDeletion
        case confirmDeletion
        case cancelDeletion
        case cancellationReceipt
        case export
    }

    private static func call<Response: Decodable>(
        _ action: Action,
        requestID: UUID? = nil,
        accessToken: String,
        confirmation: String? = nil,
        confirmationPolicy: AccountLifecycleCancellationPolicy? = nil
    ) async throws -> Response {
        guard AccountLifecycleBackendPolicy.isEnabledForCurrentBundle,
              !accessToken.isEmpty else {
            throw AccountLifecycleServiceError.unavailable
        }

        do {
            // Keep an account lifecycle operation bound to the verified session
            // that initiated it, even if the shared auth client switches users.
            let client = try CosignBackend.client(accessToken: accessToken)
            switch action {
            case .status:
                return try await client
                    .rpc("get_my_account_deletion_status")
                    .execute()
                    .value
            case .requestDeletion:
                guard let requestID else { throw AccountLifecycleServiceError.invalidRequest }
                return try await client
                    .rpc("request_my_account_deletion", params:
                        AccountLifecycleRequestParameters(p_request_id: requestID))
                    .execute()
                    .value
            case .confirmDeletion:
                guard let requestID, let confirmation,
                      confirmation == confirmationPhrase else {
                    throw AccountLifecycleServiceError.invalidRequest
                }
                if let confirmationPolicy {
                    return try await client
                        .rpc("confirm_my_account_deletion_with_policy", params:
                            AccountLifecyclePolicyConfirmationParameters(
                                p_request_id: requestID, p_confirmation: confirmation,
                                p_expected_policy_version: confirmationPolicy.policy_version,
                                p_expected_cancellation_days: confirmationPolicy.cancellation_days
                            ))
                        .execute()
                        .value
                }
                return try await client
                    .rpc("confirm_my_account_deletion", params:
                        AccountLifecycleConfirmationParameters(
                            p_request_id: requestID,
                            p_confirmation: confirmation
                        ))
                    .execute()
                    .value
            case .cancelDeletion:
                guard let requestID else { throw AccountLifecycleServiceError.invalidRequest }
                return try await client
                    .rpc("cancel_my_account_deletion", params:
                        AccountLifecycleRequestParameters(p_request_id: requestID))
                    .execute()
                    .value
            case .cancellationReceipt:
                guard let requestID else { throw AccountLifecycleServiceError.invalidRequest }
                return try await client
                    .rpc("get_my_account_deletion_cancellation_receipt", params:
                        AccountLifecycleRequestParameters(p_request_id: requestID))
                    .execute()
                    .value
            case .export:
                guard let requestID else { throw AccountLifecycleServiceError.invalidRequest }
                return try await client
                    .rpc("export_my_account_data", params:
                        AccountLifecycleRequestParameters(p_request_id: requestID))
                    .execute()
                    .value
            }
        } catch {
            if let serviceError = error as? AccountLifecycleServiceError {
                throw serviceError
            }
            throw map(error, for: action)
        }
    }

    private static func map(_ error: Error, for action: Action) -> AccountLifecycleServiceError {
        guard let error = error as? PostgrestError else { return .unavailable }
        let message = "\(error.message) \(error.details ?? "")".lowercased()
        if message.contains("account_deletion_reauthentication_required") {
            return .reauthenticationRequired
        }
        if error.code == "28000" || message.contains("authentication_required")
            || message.contains("auth_invalid") {
            return .authRequired
        }
        if message.contains("active_deletion_request_exists") {
            return .activeRequestExists
        }
        if message.contains("account_deletion_preflight_blocked") {
            return .preflightBlocked
        }
        if message.contains("account_deletion_policy_changed") {
            return .policyChanged
        }
        if message.contains("deletion_request_cancelled")
            || message.contains("deletion_request_unavailable")
            || message.contains("export_request_unavailable") {
            return .requestUnavailable
        }
        if message.contains("account_deletion_cancellation_window_closed") {
            return .cancellationWindowClosed
        }
        if message.contains("invalid_deletion_request")
            || message.contains("invalid_deletion_confirmation")
            || message.contains("invalid_export_request") {
            return .invalidRequest
        }
        if case .status = action { return .unavailable }
        return .unavailable
    }
}

struct AccountLifecycleView: View {
    let appearance: CosignAppearance
    var onSignOutRequested: () -> Void = {}

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.scenePhase) private var scenePhase
    @FocusState private var deletionConfirmationIsFocused: Bool
    @State private var currentAccountUserID: UUID?
    @State private var currentAccountEmail: String?
    @State private var observedAuthIdentity: (userID: UUID, email: String?)?
    @State private var accountLookupGeneration = 0
    @State private var accountLookupFinished = false
    @State private var accountLookupLoading = false
    @State private var accountLookupFailed = false
    @State private var passwordRecoveryInProgress = false
    @State private var passwordRecoveryFailed = false
    @State private var passwordRecoveryMessage: String?
    @State private var passwordRecoveryStatusUserID: UUID?
    @State private var passwordRecoveryStatusEmail: String?
    @State private var lifecycleStatus: AccountLifecycleStatus?
    @State private var deletionOwnershipWorkspaces: [BrandOwnedWorkspace] = []
    @State private var loadedDeletionOwnershipGeneration: Int?
    @State private var deletionHoldRoute: AccountDeletionHoldRoute?
    @State private var lifecycleLoading = false
    @State private var lifecycleStatusGeneration = 0
    @State private var lifecycleActionInProgress = false
    @State private var lifecycleActionGeneration = 0
    @State private var lifecycleErrorMessage: String?
    @State private var lifecycleReauthenticationNeeded = false
    @State private var lifecycleReauthenticationResumeAction: AccountLifecycleReauthenticationResumeAction?
    @State private var lifecycleSuccessMessage: String?
    @State private var unconfirmedCancellationRequestID: UUID?
    @State private var exportErrorMessage: String?
    @State private var exportSuccessMessage: String?
    @State private var showingDeletionRequestConfirmation = false
    @State private var showingLifecycleReauthentication = false
    @State private var showingSupport = false
    @State private var exportShare: AccountDataExportShare?
    @State private var exportShareVerificationInProgress = false
    @State private var exportShareErrorMessage: String?
    @State private var lifecycleReauthenticationExpectedUserID: UUID?
    @State private var lifecycleReauthenticationExpectedEmail: String?
    @State private var lifecycleReauthenticationExpectedConfirmation: String?
    @State private var lifecycleReauthenticationExpectedMode: AccountLifecycleConfirmationPolicy.Mode?
    @State private var lifecycleReauthenticationExpectedRequestID: UUID?
    @State private var deletionConfirmation = ""
    @State private var preparedExport: AccountDataPreparedExport?
    @State private var exportInProgress = false
    @State private var exportRetryAvailable = false
    @State private var exportGeneration = 0

    private var dark: Bool { appearance == .dark || (appearance == .system && colorScheme == .dark) }
    private var ink: Color { dark ? CosignTheme.darkInk : CosignTheme.ink }
    private var muted: Color { dark ? CosignTheme.darkMuted : CosignTheme.muted }
    private var accent: Color { CosignTheme.selectionAccent(isDark: dark) }
    private var successInk: Color { dark ? CosignTheme.darkSuccessInk : CosignTheme.successInk }
    private var errorInk: Color { dark ? CosignTheme.darkErrorInk : CosignTheme.errorInk }
    private var canSendPasswordReset: Bool {
        NativeEmailAuthConfiguration.recoveryEnabled
            && accountLookupFinished
            && !accountLookupFailed
            && currentAccountEmail != nil
    }
    private var passwordResetDescription: String? {
        guard NativeEmailAuthConfiguration.recoveryEnabled else {
            return NativeEmailAuthConfiguration.recoveryUnavailableMessage
        }
        guard accountLookupFinished else { return nil }
        guard !accountLookupFailed else { return "Load account details to send a reset link." }
        guard currentAccountEmail != nil else { return "No sign-in email is on file." }
        return nil
    }
    private var passwordRecoveryStatusIsCurrent: Bool {
        guard accountLookupFinished, !accountLookupFailed,
              let currentAccountUserID, let currentAccountEmail,
              let passwordRecoveryStatusUserID, let passwordRecoveryStatusEmail else {
            return false
        }
        return AccountLifecycleIdentityPolicy.matches(
            expectedUserID: passwordRecoveryStatusUserID,
            expectedEmail: passwordRecoveryStatusEmail,
            activeUserID: currentAccountUserID,
            activeEmail: currentAccountEmail
        )
    }
    private var accountLifecycleIsEnabled: Bool {
        AccountLifecycleBackendPolicy.isEnabledForCurrentBundle
    }
    private var brandTeamRouteAvailable: Bool {
        CosignBackend.deskEnabled(previewFlag: "COSIGN_ENABLE_BRAND_DESK_PREVIEW")
    }
    private var hasBrandOwnershipHold: Bool {
        accountLifecycleIsEnabled && brandTeamRouteAvailable
            && (lifecycleStatus?.preflight?.workspace_ownership_transfer_count ?? 0) > 0
    }
    private var deletionOwnershipLoadID: Int? {
        guard hasBrandOwnershipHold, !lifecycleLoading,
              accountLookupFinished, !accountLookupFailed, currentAccountUserID != nil else { return nil }
        return lifecycleStatusGeneration
    }
    private var deletionOwnershipLinksAreCurrent: Bool {
        guard let request = deletionOwnershipLoadID else { return false }
        return loadedDeletionOwnershipGeneration == request
    }
    private var deletionConfirmationMode: AccountLifecycleConfirmationPolicy.Mode? {
        AccountLifecycleConfirmationPolicy.authorization(for: lifecycleStatus)
    }

    private var deletionConfirmationUnavailableDescription: String {
        if lifecycleStatus?.preflight == nil {
            return "Deletion eligibility couldn’t be checked. Refresh status before confirming. You can still cancel this request."
        }
        if lifecycleStatus?.preflight?.allowsConfirmation != true {
            return "Resolve the account holds, then refresh status before confirming. You can still cancel this request."
        }
        if lifecycleStatus?.durationDecisionPending == true {
            return "The cancellation period is pending an owner decision. This unconfirmed request can be cancelled, and your account remains active."
        }
        return "The approved cancellation policy couldn’t be verified. Refresh status before confirming. You can still cancel this request."
    }

    private var deletionConfirmationDescription: String {
        switch deletionConfirmationMode {
        case .approved(let policy):
            let period = policy.cancellation_days == 1 ? "1 day" : "\(policy.cancellation_days) days"
            return "You have \(period) to cancel after confirming. Your account remains active during that period."
        case .reviewOnly:
            return "After you confirm, your reversible request goes to staff review. The cancellation period still needs an owner decision. Your account stays active."
        case nil:
            return deletionConfirmationUnavailableDescription
        }
    }

    private var canConfirmDeletionRequest: Bool { deletionConfirmationMode != nil }

    private var showsAppleRevocationHelp: Bool {
        guard accountLifecycleIsEnabled, accountLookupFinished, !accountLookupFailed,
              let user = (try? CosignBackend.client)?.auth.currentSession?.user else { return false }
        return AccountLifecycleAppleRevocationHelp.isAvailable(
            requestStatus: lifecycleStatus?.request?.status,
            displayedOwnerID: currentAccountUserID, currentOwnerID: user.id,
            hasAppleIdentity: user.identities?.contains { $0.userId == user.id && $0.provider == "apple" } == true
        )
    }

    private var deletionStaffReviewAcknowledgement: Date? {
        guard accountLifecycleIsEnabled, accountLookupFinished, !accountLookupFailed,
              let activeOwnerID = EmailAuthService.activeRecoveryIdentity?.ownerID,
              activeOwnerID == currentAccountUserID else { return nil }
        return lifecycleStatus?.request?.staffReviewAcknowledgement(parsedBy: parseLifecycleDate)
    }

    private var deletionStatusDescription: String {
        guard accountLookupFinished, !accountLookupFailed else {
            return "Load your signed-in account before managing a request."
        }
        guard accountLifecycleIsEnabled else {
            return "Account deletion requests aren’t enabled here. Your account remains active."
        }
        guard let request = lifecycleStatus?.request else {
            if lifecycleLoading { return "Checking for an existing request…" }
            if lifecycleStatus == nil && lifecycleErrorMessage != nil {
                return "Request status is unavailable. Retry before starting a new request."
            }
            return "No deletion request is open."
        }
        switch request.status {
        case .requested:
            return deletionConfirmationDescription
        case .confirmedPendingReview:
            if let policy = request.cancellationPolicy, policy == lifecycleStatus?.confirmation_policy,
               let date = parseLifecycleDate(request.cancellation_deadline_at) {
                if date > Date() {
                    return "You can cancel this request through \(date.formatted(date: .long, time: .shortened)). Your account remains active during the cancellation period."
                }
                return "Your cancellation period has ended. You can still cancel while the request is awaiting scheduling."
            }
            if lifecycleStatus?.durationDecisionPending == true {
                if deletionStaffReviewAcknowledgement != nil {
                    return "The cancellation period still needs an owner decision. Your account remains active and you can cancel this request."
                }
                return "Your request is awaiting staff review. The cancellation period still needs an owner decision. Your account stays active."
            }
            return "Your request is on hold. To proceed under the current cancellation policy, cancel this request and start again."
        case .scheduled:
            if request.can_cancel == true {
                return "This schedule is on hold. You can cancel it while your account is active."
            }
            if let deadline = formattedLifecycleDate(request.cancellation_deadline_at),
               request.cancellationPolicy != nil {
                return "Deletion is scheduled. The cancellation period ended on \(deadline)."
            }
            return "Refresh the request status or contact support to check this schedule."
        case .processing:
            return "A deletion request is being processed. Contact support if you need help."
        case .completed:
            return "Account deletion is complete."
        case .cancelled:
            return "Your previous request was cancelled."
        default:
            return "Request status is unavailable. Refresh before continuing."
        }
    }
    private var deletionRequestCanBeCancelled: Bool {
        guard let request = lifecycleStatus?.request else { return false }
        if let canCancel = request.can_cancel { return canCancel }
        switch request.status {
        case .requested:
            return true
        case .confirmedPendingReview:
            return true
        case .scheduled:
            guard lifecycleStatus?.policy_approved == true else { return true }
            guard let deadline = parseLifecycleDate(request.cancellation_deadline_at) else { return true }
            return deadline > Date()
        default:
            return false
        }
    }
    private var deletionRequestCanBeStarted: Bool {
        guard let lifecycleStatus else { return false }
        return lifecycleStatus.request == nil || lifecycleStatus.request?.status == .cancelled
    }
    private func parseLifecycleDate(_ value: String?) -> Date? {
        guard let value else { return nil }
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return fractional.date(from: value) ?? ISO8601DateFormatter().date(from: value)
    }
    private func formattedLifecycleDate(_ value: String?) -> String? {
        parseLifecycleDate(value)?.formatted(date: .long, time: .shortened)
    }
    private var deletionPreflightDescription: String? {
        guard accountLifecycleIsEnabled,
              let lifecycleStatus else {
            return nil
        }
        guard let preflight = lifecycleStatus.preflight else {
            return "Deletion eligibility couldn’t be checked. Refresh status to check for account holds."
        }
        let reasons = preflight.blockingReasons
        if !reasons.isEmpty {
            return "Before deletion can proceed: \(reasons.joined(separator: "; "))."
        }
        if !preflight.allowsConfirmation {
            return "An account hold is still open. Refresh status or contact support for help."
        }
        if !lifecycleStatus.policy_approved {
            return "No account holds were found. Required deletion policy and release reviews remain pending. Your account stays active."
        }
        return "No account holds were found."
    }

    var body: some View {
        ZStack {
            CosignWorkspaceBackground(isDark: dark)

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    accountDetailsPanel
                }
                .frame(maxWidth: 580, alignment: .leading)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 20)
                .padding(.top, 18)
                .padding(.bottom, 36)
            }
            .accessibilityIdentifier("account-lifecycle.scroll-view")
            .scrollIndicators(.hidden)
            .scrollDismissesKeyboard(.interactively)
            .refreshable {
                guard !lifecycleActionInProgress else { return }
                await loadCurrentAccount()
                await loadLifecycleStatus()
            }
        }
        .navigationTitle("Account and data")
        .navigationBarTitleDisplayMode(.inline)
        .preferredColorScheme(colorScheme(for: appearance))
        .task {
            // A force-quit can skip onDisappear. Remove only old app-owned
            // exports, preserving this view's file and anything recently opened
            // in a share sheet.
            AccountDataExportFileStore.removeExpiredExports(
                olderThan: Date().addingTimeInterval(-24 * 60 * 60),
                keeping: preparedExport?.fileURL
            )
            await loadCurrentAccount()
            await loadLifecycleStatus()
        }
        .task { await watchAuthChanges() }
        .task(id: deletionOwnershipLoadID) { await loadDeletionOwnershipWorkspaces() }
        .sheet(item: $deletionHoldRoute, onDismiss: {
            Task { await loadLifecycleStatus() }
        }) { route in
            Group {
                switch route {
                case .brandTeam(let workspaceID, let actorID):
                    BrandTeamMembersView(workspaceID: workspaceID, appearance: appearance, expectedActorID: actorID)
                case .dealHolds(let actorID):
                    AccountDeletionDealHoldsView(ownerID: actorID)
                case .socialAccounts(let actorID):
                    CreatorProfileAccountsView(appearance: appearance, deletionHoldOwnerID: actorID)
                case .supportCases(let actorID):
                    NavigationStack {
                        SupportTicketsView(
                            appearance: appearance, linkedOwnerID: actorID, showsOpenCasesOnly: true
                        )
                        .toolbar {
                            ToolbarItem(placement: .topBarTrailing) {
                                Button("Done") { deletionHoldRoute = nil }
                                    .frame(minHeight: 44)
                            }
                        }
                    }
                case .withdrawalHolds(let actorID):
                    NavigationStack {
                        ScrollView {
                            CreatorWalletHistorySection(
                                ownerID: actorID, refreshGeneration: 0, dealsReady: false,
                                dark: dark, deletionHoldsOnly: true
                            )
                            .padding(16)
                        }
                        .accessibilityIdentifier("account-deletion-withdrawal-holds")
                        .navigationTitle("Wallet withdrawals")
                        .navigationBarTitleDisplayMode(.inline)
                        .toolbar {
                            ToolbarItem(placement: .confirmationAction) {
                                Button("Done") { deletionHoldRoute = nil }
                                    .frame(minHeight: 44)
                            }
                        }
                    }
                }
            }
            .presentationDetents([.large])
        }
        .sheet(item: $exportShare) { share in
            AccountDataExportActivitySheet(
                filename: share.export.fileURL.lastPathComponent,
                loadData: { try await loadExportShareData(share) },
                onComplete: { outcome in finishExportShare(share, outcome: outcome) }
            )
            .ignoresSafeArea()
            .onDisappear { finishExportShare(share, outcome: .cancelled) }
        }
        .confirmationDialog(
            "Request account deletion?",
            isPresented: $showingDeletionRequestConfirmation,
            titleVisibility: .visible
        ) {
            Button("Request deletion", role: .destructive) {
                Task { await requestAccountDeletion() }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This opens a request. You can review the status and available cancellation terms before confirming. Your account stays active.")
        }
        .sheet(isPresented: $showingLifecycleReauthentication) {
            let expectedUserID = lifecycleReauthenticationExpectedUserID
            let expectedEmail = lifecycleReauthenticationExpectedEmail
            let expectedRequestID = lifecycleReauthenticationExpectedRequestID
            AccountLifecycleReauthenticationSheet(
                email: expectedEmail,
                expectedUserID: expectedUserID,
                onAuthenticated: { ownerID in
                    showingLifecycleReauthentication = false
                    Task {
                        await completeLifecycleReauthentication(
                            ownerID: ownerID,
                            expectedUserID: expectedUserID,
                            expectedEmail: expectedEmail,
                            expectedRequestID: expectedRequestID
                        )
                    }
                }
            )
        }
        .sheet(isPresented: $showingSupport) {
            NavigationStack {
                SupportTicketsView(appearance: appearance)
                    .toolbar {
                        ToolbarItem(placement: .topBarTrailing) {
                            Button("Done") { showingSupport = false }
                                .frame(minHeight: 44)
                        }
                    }
            }
            .presentationDetents([.large])
        }
        .onChange(of: scenePhase) { _, phase in
            guard phase == .active, !accountLookupLoading,
                  !lifecycleActionInProgress else { return }
            Task {
                if !lifecycleLoading { await loadCurrentAccount() }
                await loadLifecycleStatus()
            }
        }
        .onDisappear {
            if exportShare == nil {
                invalidateExportContext(preservingRetry: true)
            }
            invalidateLifecycleStatusContext()
            if exportRetryAvailable {
                exportErrorMessage = "Export didn't finish. You can retry to continue."
            }
        }
    }

    private var accountDetailsPanel: some View {
        accountPanel(cornerRadius: 22) {
            VStack(alignment: .leading, spacing: 0) {
                currentAccountCard
                    .padding(.bottom, 18)

                sectionDivider

                securityCard
                    .padding(.vertical, 18)

                sectionDivider

                privacySection
                    .padding(.top, 18)
            }
        }
    }

    private var sectionDivider: some View {
        Divider()
            .overlay(CosignTheme.controlBorder(isDark: dark))
    }

    private var currentAccountCard: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text("Signed in as")
                .font(.caption.weight(.semibold))
                .foregroundStyle(muted)
            if !accountLookupFinished {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small).tint(accent).accessibilityHidden(true)
                    Text("Loading account…")
                        .font(.subheadline).foregroundStyle(muted)
                }
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.updatesFrequently)
            } else if accountLookupFailed {
                if dynamicTypeSize.isAccessibilitySize {
                    VStack(alignment: .leading, spacing: 6) {
                        accountLookupFailureMessage
                        retryAccountLookupButton
                    }
                } else {
                    HStack(alignment: .center, spacing: 12) {
                        accountLookupFailureMessage
                        Spacer(minLength: 4)
                        retryAccountLookupButton
                    }
                }
            } else {
                Text(currentAccountEmail ?? "No email on file")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(ink)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var accountLookupFailureMessage: some View {
        Text("Couldn’t load account details.")
            .font(.subheadline)
            .foregroundStyle(muted)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var retryAccountLookupButton: some View {
        Button("Retry") { Task { await loadCurrentAccount() } }
            .font(.footnote.weight(.semibold))
            .frame(minHeight: 44)
            .disabled(accountLookupLoading)
            .accessibilityHint("Reloads the signed-in account details.")
    }

    private func lifecycleErrorMessageText(_ message: String) -> some View {
        Text(message)
            .font(.footnote)
            .foregroundStyle(errorInk)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityIdentifier("settings-lifecycle-error-message")
    }

    @ViewBuilder
    private var lifecycleErrorAction: some View {
        if lifecycleReauthenticationNeeded {
            Button("Sign in again") { beginLifecycleReauthentication() }
                .font(.footnote.weight(.semibold))
                .frame(minHeight: 44, alignment: .leading)
                .disabled(lifecycleActionInProgress || lifecycleLoading)
                .accessibilityIdentifier("settings-lifecycle-reauthenticate")
        } else {
            Button("Retry status") {
                Task { await loadLifecycleStatus() }
            }
            .font(.footnote.weight(.semibold))
            .frame(minHeight: 44, alignment: .leading)
            .disabled(lifecycleActionInProgress || lifecycleLoading)
        }
    }

    private var exportRetryAction: some View {
        Button("Retry download") {
            Task { await exportAccountData() }
        }
        .font(.footnote.weight(.semibold))
        .frame(minHeight: 44, alignment: .leading)
        .disabled(exportInProgress || lifecycleActionInProgress)
    }

    private var securityCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Security")
                .font(.headline)
                .foregroundStyle(ink)
                .accessibilityAddTraits(.isHeader)

            VStack(alignment: .leading, spacing: 3) {
                Text("Password reset")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(ink)
                if let passwordResetDescription {
                    Text(passwordResetDescription)
                        .font(.caption)
                        .foregroundStyle(muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            if canSendPasswordReset {
                Button {
                    Task { await sendPasswordResetLink() }
                } label: {
                    Text(passwordRecoveryInProgress ? "Sending…" : passwordRecoveryFailed ? "Try again" : "Send reset link")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 46)
                }
                .buttonStyle(.borderedProminent)
                .tint(accent)
                .disabled(passwordRecoveryInProgress)
                .accessibilityIdentifier("settings-password-reset")
                .accessibilityHint("Sends a password reset link to your sign-in email.")
            }

            if !NativeEmailAuthConfiguration.recoveryEnabled {
                Button {
                    showingSupport = true
                } label: {
                    Text("Contact support")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(accent)
                        .padding(.horizontal, 16)
                        .frame(minHeight: 44)
                        .background {
                            Capsule().fill(
                                dark
                                    ? AnyShapeStyle(CosignTheme.darkSurface)
                                    : AnyShapeStyle(CosignTheme.selectionSurface(isDark: false))
                            )
                        }
                        .overlay {
                            Capsule().strokeBorder(
                                CosignTheme.contentBorderStyle(isDark: dark),
                                lineWidth: 1
                            )
                        }
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .tint(accent)
                .accessibilityIdentifier("settings-password-reset-support")
                .accessibilityHint("Opens Cosign’s in-app support status.")
            }

            if passwordRecoveryStatusIsCurrent, let passwordRecoveryMessage {
                Text(passwordRecoveryMessage)
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(passwordRecoveryFailed ? errorInk : successInk)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("settings-password-reset-status")
                    .accessibilityAddTraits(.updatesFrequently)
            }

            Divider()
                .overlay(CosignTheme.controlBorder(isDark: dark))
                .padding(.vertical, 1)

            Button(action: onSignOutRequested) {
                Text("Sign out")
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity, minHeight: 46)
            }
            .buttonStyle(.bordered)
            .tint(accent)
            .accessibilityHint("Signs you out of Cosign.")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var privacySection: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Data and privacy")
                .font(.headline)
                .foregroundStyle(ink)
                .accessibilityAddTraits(.isHeader)
                .padding(.bottom, 5)

            VStack(alignment: .leading, spacing: 10) {
                dataRequestTitle("Account deletion")
                Text(deletionStatusDescription)
                    .font(.caption)
                    .foregroundStyle(muted)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("settings-deletion-status-description")

                if let acknowledgedAt = deletionStaffReviewAcknowledgement {
                    Text("Staff read this request on \(acknowledgedAt.formatted(date: .long, time: .shortened)).")
                        .font(.caption)
                        .foregroundStyle(muted)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("settings-deletion-staff-review")
                }

                if showsAppleRevocationHelp {
                    if NativeAppleRevocationCapture.settingsReady,
                       let request = lifecycleStatus?.request,
                       let identity = EmailAuthService.activeRecoveryIdentity,
                       identity.ownerID == currentAccountUserID, identity.sessionID != nil {
                        AccountLifecycleApplePreparationView(
                            identity: identity,
                            mayPrepare: request.status == .requested || request.status == .confirmedPendingReview,
                            accent: accent, muted: muted
                        )
                        .id(identity)
                        .id(request.id)
                    }
                    Text("After Cosign deletes your account, you can remove Cosign from Sign in with Apple in your Apple Account settings.")
                        .font(.caption)
                        .foregroundStyle(muted)
                        .fixedSize(horizontal: false, vertical: true)
                    Link(destination: AccountLifecycleAppleRevocationHelp.url) {
                        Text("Manage Sign in with Apple")
                            .font(.footnote.weight(.semibold))
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(minHeight: 44, alignment: .leading)
                    }
                    .foregroundStyle(accent)
                    .accessibilityIdentifier("settings-deletion-apple-access-help")
                }

                if let deletionPreflightDescription {
                    Text(deletionPreflightDescription)
                        .font(.caption)
                        .foregroundStyle(muted)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("settings-deletion-preflight")
                }

                if hasBrandOwnershipHold {
                    deletionOwnershipActions
                }
                if accountLifecycleIsEnabled, let preflight = lifecycleStatus?.preflight,
                   preflight.active_deal_count > 0 || preflight.unresolved_payment_count > 0 {
                    Button {
                        guard !lifecycleLoading, !lifecycleActionInProgress, let actorID = currentAccountUserID,
                              (try? CosignBackend.client.auth.currentSession?.user.id) == actorID else { return }
                        deletionHoldRoute = .dealHolds(actorID: actorID)
                    } label: {
                        Label("Review deals and payments", systemImage: "doc.text.magnifyingglass")
                            .frame(minHeight: 44, alignment: .leading)
                    }
                    .font(.footnote.weight(.semibold))
                    .buttonStyle(.plain)
                    .foregroundStyle(accent)
                    .disabled(lifecycleLoading || lifecycleActionInProgress)
                    .accessibilityIdentifier("settings-deletion-deal-holds")
                }
                if accountLifecycleIsEnabled,
                   (lifecycleStatus?.preflight?.open_wallet_withdrawal_count ?? 0) > 0 {
                    Button {
                        guard !lifecycleLoading, !lifecycleActionInProgress, let actorID = currentAccountUserID,
                              (try? CosignBackend.client.auth.currentSession?.user.id) == actorID else { return }
                        deletionHoldRoute = .withdrawalHolds(actorID: actorID)
                    } label: {
                        Label("Review wallet withdrawals", systemImage: "wallet.bifold")
                            .frame(minHeight: 44, alignment: .leading)
                    }
                    .font(.footnote.weight(.semibold))
                    .buttonStyle(.plain)
                    .foregroundStyle(accent)
                    .disabled(lifecycleLoading || lifecycleActionInProgress)
                    .accessibilityIdentifier("settings-deletion-withdrawal-holds")
                }
                if accountLifecycleIsEnabled,
                   (lifecycleStatus?.preflight?.connected_social_account_count ?? 0) > 0 {
                    VStack(alignment: .leading, spacing: 4) {
                        Button {
                            guard !lifecycleLoading, !lifecycleActionInProgress, let actorID = currentAccountUserID,
                                  (try? CosignBackend.client.auth.currentSession?.user.id) == actorID else { return }
                            deletionHoldRoute = .socialAccounts(actorID: actorID)
                        } label: {
                            Label("Manage linked social accounts", systemImage: "link")
                                .frame(minHeight: 44, alignment: .leading)
                        }
                        .disabled(lifecycleLoading || lifecycleActionInProgress)
                        .accessibilityIdentifier("settings-deletion-social-accounts")
                        Button("Get help with linked accounts") { showingSupport = true }
                            .frame(minHeight: 44, alignment: .leading)
                            .accessibilityIdentifier("settings-deletion-social-help")
                    }
                    .font(.footnote.weight(.semibold))
                    .buttonStyle(.plain)
                    .foregroundStyle(accent)
                }

                if accountLifecycleIsEnabled, SupportTicketsAvailability.ready,
                   (lifecycleStatus?.preflight?.unresolved_support_ticket_count ?? 0) > 0 {
                    Button {
                        guard !lifecycleLoading, !lifecycleActionInProgress, let actorID = currentAccountUserID,
                              (try? CosignBackend.client.auth.currentSession?.user.id) == actorID else { return }
                        deletionHoldRoute = .supportCases(actorID: actorID)
                    } label: {
                        Label("Review open support cases", systemImage: "bubble.left.and.bubble.right")
                            .frame(minHeight: 44, alignment: .leading)
                    }
                    .font(.footnote.weight(.semibold))
                    .buttonStyle(.plain)
                    .foregroundStyle(accent)
                    .disabled(lifecycleLoading || lifecycleActionInProgress)
                    .accessibilityIdentifier("settings-deletion-support-cases")
                }

                if accountLifecycleIsEnabled, let unconfirmedCancellationRequestID, lifecycleErrorMessage == nil {
                    Text(lifecycleStatus?.request?.id == unconfirmedCancellationRequestID
                         ? "Cancellation hasn’t been confirmed. Refresh to check its status."
                         : "The previous cancellation hasn’t been confirmed. Refresh to check its status.")
                        .font(.caption)
                        .foregroundStyle(muted)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("settings-deletion-cancellation-unconfirmed")
                }

                if accountLifecycleIsEnabled, accountLookupFinished, !accountLookupFailed {
                    Button("Refresh status") {
                        Task { await loadLifecycleStatus() }
                    }
                    .font(.footnote.weight(.semibold))
                    .frame(minHeight: 44)
                    .disabled(lifecycleLoading || lifecycleActionInProgress)
                    .accessibilityIdentifier("settings-deletion-refresh")
                    .accessibilityHint("Checks your deletion request and current account holds.")
                }

                if accountLifecycleIsEnabled,
                   accountLookupFinished, !accountLookupFailed, !lifecycleLoading {
                    if let request = lifecycleStatus?.request, request.status == .requested {
                        if canConfirmDeletionRequest {
                            Text("Type \(AccountLifecycleService.confirmationPhrase) exactly to confirm.")
                                .font(.caption)
                                .foregroundStyle(muted)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        TextField("Confirmation phrase", text: $deletionConfirmation)
                            .textInputAutocapitalization(.characters)
                            .autocorrectionDisabled()
                            .textFieldStyle(.roundedBorder)
                            .focused($deletionConfirmationIsFocused)
                            .submitLabel(.done)
                            .onSubmit { deletionConfirmationIsFocused = false }
                            .disabled(lifecycleActionInProgress || !canConfirmDeletionRequest)
                            .accessibilityIdentifier("settings-deletion-confirmation")
                            .accessibilityLabel("Deletion request confirmation")
                            .accessibilityHint(canConfirmDeletionRequest
                                ? "Type \(AccountLifecycleService.confirmationPhrase) exactly. \(deletionConfirmationDescription)"
                                : deletionConfirmationUnavailableDescription)
                        Button {
                            Task { await confirmAccountDeletion() }
                        } label: {
                            Text(lifecycleActionInProgress ? "Confirming…" : "Confirm request")
                                .font(.subheadline.weight(.semibold))
                                .frame(maxWidth: .infinity, minHeight: 44)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(accent)
                        .disabled(lifecycleActionInProgress || !canConfirmDeletionRequest || deletionConfirmation != AccountLifecycleService.confirmationPhrase)
                        .accessibilityIdentifier("settings-deletion-confirm")
                        .accessibilityHint(canConfirmDeletionRequest
                            ? deletionConfirmationDescription
                            : deletionConfirmationUnavailableDescription)
                    }

                    if deletionRequestCanBeCancelled {
                        Button {
                            Task { await cancelAccountDeletion() }
                        } label: {
                            Text(lifecycleActionInProgress ? "Updating…" : "Cancel deletion request")
                                .font(.subheadline.weight(.semibold))
                                .frame(maxWidth: .infinity, minHeight: 44)
                        }
                        .buttonStyle(.bordered)
                        .tint(accent)
                        .disabled(lifecycleActionInProgress || exportInProgress)
                        .accessibilityIdentifier("settings-deletion-cancel")
                    } else if deletionRequestCanBeStarted {
                        Button {
                            showingDeletionRequestConfirmation = true
                        } label: {
                            Text(lifecycleActionInProgress ? "Sending…" : "Request account deletion")
                                .font(.subheadline.weight(.semibold))
                                .frame(maxWidth: .infinity, minHeight: 44)
                        }
                        .buttonStyle(.bordered)
                        .tint(accent)
                        .disabled(lifecycleActionInProgress || exportInProgress)
                        .accessibilityIdentifier("settings-deletion-request")
                    }
                }
            }
            .padding(.vertical, 12)

            if accountLifecycleIsEnabled, lifecycleLoading {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small).tint(accent).accessibilityHidden(true)
                    Text("Loading data options…").font(.caption).foregroundStyle(muted)
                }
                .accessibilityElement(children: .combine)
            }

            if accountLifecycleIsEnabled, let lifecycleErrorMessage {
                Group {
                    if dynamicTypeSize.isAccessibilitySize {
                        VStack(alignment: .leading, spacing: 6) {
                            lifecycleErrorMessageText(lifecycleErrorMessage)
                            lifecycleErrorAction
                        }
                    } else {
                        HStack(alignment: .firstTextBaseline, spacing: 10) {
                            lifecycleErrorMessageText(lifecycleErrorMessage)
                            Spacer(minLength: 2)
                            lifecycleErrorAction
                        }
                    }
                }
                .accessibilityIdentifier("settings-lifecycle-error")
            }
            if accountLifecycleIsEnabled, let lifecycleSuccessMessage {
                Text(lifecycleSuccessMessage)
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(successInk)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("settings-lifecycle-status")
                    .accessibilityAddTraits(.updatesFrequently)
            }
            if let accountDeletionPolicyURL {
                Link(destination: accountDeletionPolicyURL) {
                    Text("Read the deletion policy")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(accent)
                        .frame(minHeight: 44, alignment: .leading)
                }
                .accessibilityHint("Opens Cosign’s account deletion and data export policy.")
            }

            Divider()
                .overlay(CosignTheme.controlBorder(isDark: dark))

            VStack(alignment: .leading, spacing: 10) {
                dataRequestTitle("Data export")
                if accountLifecycleIsEnabled {
                    Text("Download a copy of your Cosign account data as a JSON file.")
                        .font(.caption)
                        .foregroundStyle(muted)
                        .fixedSize(horizontal: false, vertical: true)
                    if let exportErrorMessage {
                        Group {
                            if dynamicTypeSize.isAccessibilitySize {
                                VStack(alignment: .leading, spacing: 6) {
                                    Text(exportErrorMessage)
                                        .font(.footnote)
                                        .foregroundStyle(errorInk)
                                        .fixedSize(horizontal: false, vertical: true)
                                    exportRetryAction
                                }
                            } else {
                                HStack(alignment: .firstTextBaseline, spacing: 10) {
                                    Text(exportErrorMessage)
                                        .font(.footnote)
                                        .foregroundStyle(errorInk)
                                        .fixedSize(horizontal: false, vertical: true)
                                    Spacer(minLength: 2)
                                    exportRetryAction
                                }
                            }
                        }
                        .accessibilityIdentifier("settings-export-error")
                    }
                    if let exportShareErrorMessage {
                        Text(exportShareErrorMessage)
                            .font(.footnote).foregroundStyle(errorInk)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("settings-export-share-error")
                    }
                    if let exportSuccessMessage {
                        Text(exportSuccessMessage)
                            .font(.footnote.weight(.medium))
                            .foregroundStyle(successInk)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("settings-export-status")
                            .accessibilityAddTraits(.updatesFrequently)
                    }
                    if exportInProgress {
                        HStack(spacing: 8) {
                            ProgressView().controlSize(.small).tint(accent).accessibilityHidden(true)
                            Text("Preparing export…").font(.caption).foregroundStyle(muted)
                        }
                    } else if preparedExport != nil {
                        VStack(spacing: 8) {
                            Button {
                                Task { await openExportShare() }
                            } label: {
                                Label(exportShareVerificationInProgress ? "Verifying account…" : "Save or share export",
                                      systemImage: "square.and.arrow.up")
                                    .font(.subheadline.weight(.semibold))
                                    .frame(maxWidth: .infinity, minHeight: 44)
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(accent)
                            .disabled(exportShare != nil || exportShareVerificationInProgress || lifecycleActionInProgress)
                            .accessibilityIdentifier("settings-export-share")
                            .accessibilityHint("Opens the system share sheet to save or share your account data export.")
                            Button {
                                Task { await exportAccountData() }
                            } label: {
                                Text(exportInProgress ? "Preparing…" : "Prepare a fresh export")
                                    .font(.footnote.weight(.semibold))
                                    .frame(maxWidth: .infinity, minHeight: 44)
                            }
                            .buttonStyle(.bordered)
                            .tint(accent)
                            .contentShape(Rectangle())
                            .disabled(exportInProgress || lifecycleActionInProgress || exportShare != nil
                                      || exportShareVerificationInProgress || !accountLookupFinished || accountLookupFailed)
                            .accessibilityIdentifier("settings-export-refresh")
                        }
                    } else if exportErrorMessage == nil {
                        Button {
                            Task { await exportAccountData() }
                        } label: {
                            Text(exportInProgress ? "Preparing…" : "Download my data")
                                .font(.subheadline.weight(.semibold))
                                .frame(maxWidth: .infinity, minHeight: 44)
                        }
                        .buttonStyle(.bordered)
                        .tint(accent)
                        .disabled(!accountLookupFinished || accountLookupFailed || lifecycleActionInProgress)
                        .accessibilityIdentifier("settings-export-request")
                    }
                } else {
                    Text("Data export isn’t enabled here. Your account data is unchanged.")
                        .font(.caption)
                        .foregroundStyle(muted)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("settings-lifecycle-unavailable")
                }
            }
            .padding(.vertical, 12)

            Divider()
                .overlay(CosignTheme.controlBorder(isDark: dark))
                .padding(.top, 10)

            DisclosureGroup {
                if let links = additionalPolicyLinks {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(links) { item in
                            Link(destination: item.url) {
                                Text(item.title)
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(accent)
                                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                                    .contentShape(Rectangle())
                            }
                            .accessibilityHint("Opens the \(item.title.lowercased()) on the Cosign website.")
                        }
                    }
                } else {
                    Text("Policy pages aren’t available right now.")
                        .font(.footnote)
                        .foregroundStyle(muted)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.vertical, 10)
                }
            } label: {
                Text("Other policies")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(ink)
            }
            .tint(accent)
            .padding(.top, 8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var deletionOwnershipActions: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(deletionOwnershipWorkspaces) { workspace in
                Button {
                    guard deletionOwnershipLinksAreCurrent, let actorID = currentAccountUserID,
                          (try? CosignBackend.client.auth.currentSession?.user.id) == actorID else { return }
                    deletionHoldRoute = .brandTeam(workspaceID: workspace.id, actorID: actorID)
                } label: {
                    Label("Team members for \(workspace.displayName)", systemImage: "person.2")
                        .multilineTextAlignment(.leading)
                        .frame(minHeight: 44, alignment: .leading)
                }
                .disabled(!deletionOwnershipLinksAreCurrent)
                .accessibilityIdentifier("settings-deletion-owner-workspace.\(workspace.id.uuidString.lowercased())")
                .accessibilityHint("Opens the team where you can transfer workspace ownership.")
            }
            Button("Get help with Brand ownership") { showingSupport = true }
                .frame(minHeight: 44, alignment: .leading)
                .accessibilityIdentifier("settings-deletion-owner-help")
        }
        .font(.footnote.weight(.semibold))
        .buttonStyle(.plain)
        .foregroundStyle(accent)
        .disabled(lifecycleActionInProgress)
    }

    @MainActor
    private func loadDeletionOwnershipWorkspaces() async {
        guard let request = deletionOwnershipLoadID, let ownerID = currentAccountUserID else { return }
        let workspaces = (try? await BrandTeamMembersService.loadOwnedWorkspaces(expectedActorID: ownerID)) ?? []
        guard !Task.isCancelled, request == deletionOwnershipLoadID, currentAccountUserID == ownerID,
              (try? CosignBackend.client.auth.currentSession?.user.id) == ownerID else { return }
        deletionOwnershipWorkspaces = workspaces
        loadedDeletionOwnershipGeneration = request
    }

    @MainActor
    private func watchAuthChanges() async {
        guard let client = try? CosignBackend.client else { return }
        if let user = client.auth.currentSession?.user {
            let email = user.email?.trimmingCharacters(in: .whitespacesAndNewlines)
            observedAuthIdentity = (user.id, email?.isEmpty == false ? email : nil)
        }

        for await (_, session) in client.auth.authStateChanges {
            guard !Task.isCancelled else { return }
            let nextUserID = session?.user.id
            let email = session?.user.email?.trimmingCharacters(in: .whitespacesAndNewlines)
            let nextEmail = email?.isEmpty == false ? email : nil
            let previousUserID = observedAuthIdentity?.userID ?? currentAccountUserID
            let previousEmail = observedAuthIdentity?.email ?? currentAccountEmail
            guard AccountLifecycleAuthContextPolicy.didChangeIdentity(
                previousUserID: previousUserID, previousEmail: previousEmail,
                nextUserID: nextUserID, nextEmail: nextEmail
            ) else { continue }

            observedAuthIdentity = nextUserID.map { ($0, nextEmail) }
            resetForAuthChange()
            guard let nextUserID else { continue }
            await loadCurrentAccount(expectedUserID: nextUserID)
            await loadLifecycleStatus()
        }
    }

    @MainActor
    private func resetForAuthChange() {
        accountLookupGeneration += 1
        accountLookupLoading = false
        accountLookupFinished = false
        accountLookupFailed = false
        currentAccountUserID = nil
        currentAccountEmail = nil
        clearPasswordRecoveryStatus()
        invalidateLifecycleStatusContext()
        invalidateExportContext()
        lifecycleActionInProgress = false
        exportInProgress = false
        exportRetryAvailable = false
        deletionConfirmation = ""
    }

    @MainActor
    private func loadCurrentAccount(expectedUserID: UUID? = nil) async {
        guard !accountLookupLoading else { return }
        let previousUserID = currentAccountUserID
        let previousEmail = currentAccountEmail
        accountLookupGeneration += 1
        let request = accountLookupGeneration
        accountLookupLoading = true
        accountLookupFinished = false
        accountLookupFailed = false
        defer {
            if request == accountLookupGeneration {
                accountLookupLoading = false
                if Task.isCancelled && !accountLookupFinished {
                    currentAccountUserID = nil
                    currentAccountEmail = nil
                    clearPasswordRecoveryStatus()
                    accountLookupFailed = true
                    accountLookupFinished = true
                }
            }
        }
        do {
            let session = try await CosignBackend.client.auth.session
            let user = session.user
            guard !Task.isCancelled,
                  AccountLifecycleAuthContextPolicy.mayApplyAccountLookup(
                    requestGeneration: request,
                    currentGeneration: accountLookupGeneration,
                    expectedUserID: expectedUserID,
                    resolvedUserID: user.id
                  ) else { return }
            let currentEmail = AccountLifecycleIdentityPolicy.normalizedEmail(user.email)
            if previousUserID != user.id ||
                !AccountLifecycleIdentityPolicy.emailsMatch(previousEmail, currentEmail) {
                clearPasswordRecoveryStatus()
                invalidateLifecycleStatusContext()
                if preparedExport?.belongsTo(userID: user.id, email: currentEmail) != true {
                    invalidateExportContext()
                }
                deletionConfirmation = ""
            }
            currentAccountUserID = user.id
            currentAccountEmail = currentEmail
            accountLookupFinished = true
        } catch {
            guard !Task.isCancelled, request == accountLookupGeneration else { return }
            currentAccountUserID = nil
            currentAccountEmail = nil
            clearPasswordRecoveryStatus()
            invalidateLifecycleStatusContext()
            let activeUser = (try? CosignBackend.client)?.auth.currentSession?.user
            if preparedExport?.belongsTo(userID: activeUser?.id, email: activeUser?.email) != true
                || authSessionRejected(error) {
                invalidateExportContext()
            }
            deletionConfirmation = ""
            accountLookupFailed = true
            accountLookupFinished = true
        }
    }

    @MainActor
    private func sendPasswordResetLink() async {
        guard !passwordRecoveryInProgress,
              let expectedUserID = currentAccountUserID,
              let expectedEmail = currentAccountEmail,
              let redirectTo = NativeEmailAuthConfiguration.recoveryRedirectURL,
              NativeEmailAuthConfiguration.recoveryEnabled else { return }
        passwordRecoveryInProgress = true
        passwordRecoveryFailed = false
        passwordRecoveryMessage = nil
        defer { passwordRecoveryInProgress = false }
        do {
            let client = try CosignBackend.client
            let activeUser = try await client.auth.user()
            let activeEmail = activeUser.email?.trimmingCharacters(in: .whitespacesAndNewlines)
            guard AccountLifecycleIdentityPolicy.matches(
                expectedUserID: expectedUserID,
                expectedEmail: expectedEmail,
                activeUserID: activeUser.id,
                activeEmail: activeEmail
            ) else {
                throw AccountLifecycleActionError.signedInAccountChanged
            }
            try await EmailAuthService.requestPasswordRecovery(
                email: expectedEmail, redirectTo: redirectTo
            )
            guard let activeSession = client.auth.currentSession,
                  AccountLifecycleIdentityPolicy.matches(
                    expectedUserID: expectedUserID,
                    expectedEmail: expectedEmail,
                    activeUserID: activeSession.user.id,
                    activeEmail: activeSession.user.email
                  ) else {
                throw AccountLifecycleActionError.signedInAccountChanged
            }
            setPasswordRecoveryStatus(
                "If available, the reset email is on its way.",
                failed: false,
                userID: expectedUserID,
                email: expectedEmail
            )
        } catch AccountLifecycleActionError.signedInAccountChanged {
            currentAccountUserID = nil
            currentAccountEmail = nil
            accountLookupFinished = false
            clearPasswordRecoveryStatus()
            await loadCurrentAccount()
            if let userID = currentAccountUserID, let email = currentAccountEmail {
                setPasswordRecoveryStatus(
                    "Signed-in account changed. Review this email before retrying.",
                    failed: true,
                    userID: userID,
                    email: email
                )
            }
        } catch {
            setPasswordRecoveryStatus(
                "Password reset wasn’t confirmed. You can retry.",
                failed: true,
                userID: expectedUserID,
                email: expectedEmail
            )
        }
    }

    @MainActor
    private func loadLifecycleStatus(afterAction action: Int? = nil) async {
        guard !lifecycleActionInProgress || action == lifecycleActionGeneration else { return }
        guard accountLifecycleIsEnabled else {
            lifecycleStatusGeneration += 1
            lifecycleLoading = false
            lifecycleStatus = nil
            deletionOwnershipWorkspaces = []
            loadedDeletionOwnershipGeneration = nil
            lifecycleErrorMessage = nil
            lifecycleReauthenticationNeeded = false
            lifecycleReauthenticationResumeAction = nil
            lifecycleReauthenticationExpectedRequestID = nil
            lifecycleSuccessMessage = nil
            unconfirmedCancellationRequestID = nil
            exportErrorMessage = nil
            exportSuccessMessage = nil
            return
        }
        guard accountLookupFinished,
              !accountLookupFailed,
              let expectedUserID = currentAccountUserID else {
            lifecycleStatus = nil
            deletionOwnershipWorkspaces = []
            loadedDeletionOwnershipGeneration = nil
            lifecycleReauthenticationExpectedRequestID = nil
            return
        }
        let expectedEmail = currentAccountEmail
        lifecycleStatusGeneration += 1
        let request = lifecycleStatusGeneration
        lifecycleLoading = true
        lifecycleErrorMessage = nil
        lifecycleReauthenticationNeeded = false
        lifecycleReauthenticationResumeAction = nil
        defer {
            if request == lifecycleStatusGeneration {
                lifecycleLoading = false
            }
        }
        do {
            let accessToken = try await lifecycleAccessToken(
                expectedUserID: expectedUserID, expectedEmail: expectedEmail
            )
            let status = try await AccountLifecycleService.loadStatus(accessToken: accessToken)
            let cancellationID = try? AccountLifecycleRequestAttemptStore.load(
                ownerID: expectedUserID, kind: .deletionCancellation
            )
            let cancellationReceipt: AccountLifecycleDeletionRequest?
            if let cancellationID, status.request?.id != cancellationID {
                cancellationReceipt = try? await AccountLifecycleService.loadCancellationReceipt(
                    requestID: cancellationID, accessToken: accessToken
                )
            } else {
                cancellationReceipt = status.request
            }
            try await verifyLifecycleAccount(expectedUserID: expectedUserID, expectedEmail: expectedEmail)
            guard !Task.isCancelled, AccountLifecycleStatusLoadPolicy.mayApply(
                requestGeneration: request,
                currentGeneration: lifecycleStatusGeneration,
                expectedUserID: expectedUserID,
                expectedEmail: expectedEmail,
                activeUserID: currentAccountUserID,
                activeEmail: currentAccountEmail
            ) else { return }
            if lifecycleStatus?.request?.id != status.request?.id ||
                lifecycleStatus?.request?.status != status.request?.status {
                lifecycleSuccessMessage = nil
                showingDeletionRequestConfirmation = false
            }
            if AccountLifecycleConfirmationPolicy.authorization(for: status) != deletionConfirmationMode
                || status.preflight?.allowsConfirmation != true || AccountLifecycleConfirmationPolicy.shouldClear(
                previousRequestID: lifecycleStatus?.request?.request_id,
                nextRequestID: status.request?.request_id,
                nextStatus: status.request?.status
            ) {
                deletionConfirmation = ""
                deletionConfirmationIsFocused = false
            }
            lifecycleStatus = status
            if !hasBrandOwnershipHold {
                deletionOwnershipWorkspaces = []
                loadedDeletionOwnershipGeneration = nil
            }
            unconfirmedCancellationRequestID = cancellationID
            if let cancellationID, let cancellationReceipt, cancellationReceipt.id == cancellationID {
                let cancellationConfirmed = cancellationReceipt.status == .cancelled
                    && parseLifecycleDate(cancellationReceipt.cancelled_at) != nil
                if cancellationConfirmed || [.processing, .completed].contains(cancellationReceipt.status) {
                    _ = try? AccountLifecycleRequestAttemptStore.clear(
                        ownerID: expectedUserID, kind: .deletionCancellation, ifMatching: cancellationID
                    )
                    unconfirmedCancellationRequestID = nil
                }
                if cancellationConfirmed {
                    lifecycleSuccessMessage = status.request?.id == cancellationID
                        ? "Deletion request cancelled."
                        : "Previous deletion request cancelled."
                }
            }
            if let requestID = status.request?.request_id {
                _ = try? AccountLifecycleRequestAttemptStore.clear(
                    ownerID: expectedUserID,
                    kind: .deletion,
                    ifMatching: requestID
                )
            }
        } catch {
            guard !Task.isCancelled, request == lifecycleStatusGeneration else { return }
            lifecycleStatus = nil
            deletionOwnershipWorkspaces = []
            loadedDeletionOwnershipGeneration = nil
            lifecycleSuccessMessage = nil
            showingDeletionRequestConfirmation = false
            setLifecycleError(error, resume: .status)
        }
    }

    @MainActor
    private func requestAccountDeletion() async {
        guard accountLifecycleIsEnabled,
              !lifecycleActionInProgress, !lifecycleLoading,
              deletionRequestCanBeStarted,
              accountLookupFinished,
              !accountLookupFailed,
              let expectedUserID = currentAccountUserID else { return }
        let expectedEmail = currentAccountEmail
        lifecycleActionGeneration += 1
        let action = lifecycleActionGeneration
        lifecycleActionInProgress = true
        lifecycleErrorMessage = nil
        lifecycleReauthenticationNeeded = false
        lifecycleReauthenticationResumeAction = nil
        lifecycleSuccessMessage = nil
        defer {
            if action == lifecycleActionGeneration { lifecycleActionInProgress = false }
        }
        var submittedRequestID: UUID?
        var requestError: AccountLifecycleServiceError?
        do {
            let accessToken = try await lifecycleAccessToken(
                expectedUserID: expectedUserID, expectedEmail: expectedEmail
            )
            guard isCurrentLifecycleAction(action, userID: expectedUserID) else { return }
            let requestID = try AccountLifecycleRequestAttemptStore.loadOrCreate(
                ownerID: expectedUserID, kind: .deletion
            )
            submittedRequestID = requestID
            _ = try await AccountLifecycleService.requestDeletion(
                requestID: requestID, accessToken: accessToken
            )
            guard isCurrentLifecycleAction(action, userID: expectedUserID) else { return }
            try await verifyLifecycleAccount(expectedUserID: expectedUserID, expectedEmail: expectedEmail)
            guard isCurrentLifecycleAction(action, userID: expectedUserID) else { return }
            _ = try? AccountLifecycleRequestAttemptStore.clear(
                ownerID: expectedUserID, kind: .deletion, ifMatching: requestID
            )
        } catch {
            guard isCurrentLifecycleAction(action, userID: expectedUserID) else { return }
            guard submittedRequestID != nil, let serviceError = error as? AccountLifecycleServiceError,
                  serviceError.shouldRecheckRequest else {
                setLifecycleError(error, resume: .requestDeletion)
                return
            }
            requestError = serviceError
        }

        await loadLifecycleStatus(afterAction: action)
        guard isCurrentLifecycleAction(action, userID: expectedUserID) else { return }
        if let requestID = submittedRequestID,
           lifecycleStatus?.request?.matches(requestID: requestID, status: .requested) == true {
            lifecycleSuccessMessage = "Request received. Your account remains active while it is reviewed."
        } else if let requestError, deletionRequestCanBeStarted {
            setLifecycleError(requestError, resume: .requestDeletion)
        }
    }

    @MainActor
    private func confirmAccountDeletion() async {
        let confirmation = deletionConfirmation
        guard accountLifecycleIsEnabled,
              !lifecycleActionInProgress, !lifecycleLoading,
              confirmation == AccountLifecycleService.confirmationPhrase,
              let expectedUserID = currentAccountUserID,
              let requestID = lifecycleStatus?.request?.request_id else { return }
        guard let reviewedMode = deletionConfirmationMode else {
            deletionConfirmation = ""
            lifecycleErrorMessage = "\(deletionConfirmationUnavailableDescription) Nothing was confirmed."
            return
        }
        let expectedEmail = currentAccountEmail
        lifecycleActionGeneration += 1
        let action = lifecycleActionGeneration
        lifecycleActionInProgress = true
        lifecycleErrorMessage = nil
        lifecycleReauthenticationNeeded = false
        lifecycleReauthenticationResumeAction = nil
        lifecycleSuccessMessage = nil
        defer {
            if action == lifecycleActionGeneration { lifecycleActionInProgress = false }
        }
        var confirmationDispatched = false
        var confirmationError: AccountLifecycleServiceError?
        do {
            let accessToken = try await lifecycleAccessToken(
                expectedUserID: expectedUserID, expectedEmail: expectedEmail
            )
            guard isCurrentLifecycleAction(action, userID: expectedUserID) else { return }
            let latestStatus = try await AccountLifecycleService.loadStatus(accessToken: accessToken)
            try await verifyLifecycleAccount(expectedUserID: expectedUserID, expectedEmail: expectedEmail)
            guard isCurrentLifecycleAction(action, userID: expectedUserID) else { return }
            guard latestStatus.request?.request_id == requestID,
                  AccountLifecycleConfirmationPolicy.authorization(for: latestStatus) == reviewedMode else {
                lifecycleStatus = latestStatus
                deletionConfirmation = ""
                if latestStatus.request?.matches(requestID: requestID, status: .requested) == true,
                   latestStatus.preflight?.allowsConfirmation != true {
                    lifecycleErrorMessage = deletionConfirmationUnavailableDescription
                } else {
                    lifecycleErrorMessage = "The deletion request or server policy changed. Nothing was confirmed. Review the latest status before continuing."
                }
                return
            }
            lifecycleStatus = latestStatus
            confirmationDispatched = true
            _ = try await AccountLifecycleService.confirmDeletion(
                requestID: requestID, phrase: confirmation,
                mode: reviewedMode, accessToken: accessToken
            )
            guard isCurrentLifecycleAction(action, userID: expectedUserID) else { return }
            try await verifyLifecycleAccount(expectedUserID: expectedUserID, expectedEmail: expectedEmail)
            guard isCurrentLifecycleAction(action, userID: expectedUserID) else { return }
        } catch {
            guard isCurrentLifecycleAction(action, userID: expectedUserID) else { return }
            guard confirmationDispatched, let serviceError = error as? AccountLifecycleServiceError,
                  serviceError.shouldRecheckConfirmation else {
                setLifecycleError(error, resume: .confirmDeletion, requestID: requestID)
                return
            }
            confirmationError = serviceError
        }

        deletionConfirmation = ""
        await loadLifecycleStatus(afterAction: action)
        guard isCurrentLifecycleAction(action, userID: expectedUserID) else { return }
        if let request = lifecycleStatus?.request,
           request.matches(requestID: requestID, status: .confirmedPendingReview),
           reviewedMode.matchesConsent(on: request) {
            lifecycleSuccessMessage = "Confirmed. \(deletionStatusDescription)"
        } else if let confirmationError,
                  lifecycleStatus?.request?.matches(requestID: requestID, status: .requested) == true {
            setLifecycleError(confirmationError, resume: .confirmDeletion, requestID: requestID)
        }
    }

    @MainActor
    private func cancelAccountDeletion() async {
        guard accountLifecycleIsEnabled,
              !lifecycleActionInProgress, !lifecycleLoading,
              deletionRequestCanBeCancelled,
              let expectedUserID = currentAccountUserID,
              let requestID = lifecycleStatus?.request?.request_id else { return }
        let expectedEmail = currentAccountEmail
        lifecycleActionGeneration += 1
        let action = lifecycleActionGeneration
        lifecycleActionInProgress = true
        lifecycleErrorMessage = nil
        lifecycleReauthenticationNeeded = false
        lifecycleReauthenticationResumeAction = nil
        lifecycleSuccessMessage = nil
        defer {
            if action == lifecycleActionGeneration { lifecycleActionInProgress = false }
        }
        var cancellationDispatched = false
        var cancellationError: AccountLifecycleServiceError?
        do {
            let accessToken = try await lifecycleAccessToken(
                expectedUserID: expectedUserID, expectedEmail: expectedEmail
            )
            guard isCurrentLifecycleAction(action, userID: expectedUserID) else { return }
            // Storage loss must not stop an owner from cancelling an active request.
            try? AccountLifecycleRequestAttemptStore.saveCancellation(ownerID: expectedUserID, requestID: requestID)
            cancellationDispatched = true
            _ = try await AccountLifecycleService.cancelDeletion(
                requestID: requestID, accessToken: accessToken
            )
            guard isCurrentLifecycleAction(action, userID: expectedUserID) else { return }
            try await verifyLifecycleAccount(expectedUserID: expectedUserID, expectedEmail: expectedEmail)
            guard isCurrentLifecycleAction(action, userID: expectedUserID) else { return }
        } catch {
            guard isCurrentLifecycleAction(action, userID: expectedUserID) else { return }
            guard cancellationDispatched, let serviceError = error as? AccountLifecycleServiceError,
                  serviceError.shouldRecheckCancellation else {
                // Account verification can fail after an acknowledged cancellation.
                // Preserve the attempt so the original owner can check after signing in again.
                setLifecycleError(error, resume: .cancelDeletion, requestID: requestID)
                return
            }
            cancellationError = serviceError
        }

        await loadLifecycleStatus(afterAction: action)
        guard isCurrentLifecycleAction(action, userID: expectedUserID) else { return }
        if lifecycleStatus?.request?.matches(requestID: requestID, status: .cancelled) == true,
           parseLifecycleDate(lifecycleStatus?.request?.cancelled_at) != nil {
            deletionConfirmation = ""
            lifecycleSuccessMessage = "Deletion request cancelled."
        } else if let cancellationError, lifecycleStatus?.request?.id == requestID {
            setLifecycleError(cancellationError, resume: .cancelDeletion, requestID: requestID)
        }
    }

    @MainActor
    private func beginLifecycleReauthentication() {
        guard let currentAccountUserID else {
            lifecycleErrorMessage = "Reload account details before signing in again."
            lifecycleReauthenticationNeeded = false
            return
        }
        switch lifecycleReauthenticationResumeAction ?? .status {
        case .confirmDeletion, .cancelDeletion:
            guard lifecycleReauthenticationExpectedRequestID != nil else {
                lifecycleErrorMessage = "Refresh the deletion status and review the request before signing in again."
                lifecycleReauthenticationNeeded = false
                return
            }
        case .status, .requestDeletion:
            break
        }
        lifecycleReauthenticationExpectedUserID = currentAccountUserID
        lifecycleReauthenticationExpectedEmail = currentAccountEmail
        lifecycleReauthenticationExpectedConfirmation = deletionConfirmation
        lifecycleReauthenticationExpectedMode = deletionConfirmationMode
        showingLifecycleReauthentication = true
    }

    @MainActor
    private func completeLifecycleReauthentication(
        ownerID: UUID,
        expectedUserID: UUID?,
        expectedEmail: String?,
        expectedRequestID: UUID?
    ) async {
        let resumeAction = lifecycleReauthenticationResumeAction ?? .status
        let pendingConfirmation = lifecycleReauthenticationExpectedConfirmation
        let pendingMode = lifecycleReauthenticationExpectedMode
        lifecycleReauthenticationExpectedUserID = nil
        lifecycleReauthenticationExpectedEmail = nil
        lifecycleReauthenticationExpectedConfirmation = nil
        lifecycleReauthenticationExpectedMode = nil
        lifecycleReauthenticationExpectedRequestID = nil
        guard let expectedUserID,
              ownerID == expectedUserID,
              let session = try? await CosignBackend.client.auth.session else {
            lifecycleErrorMessage = "Sign in with the same account to continue."
            lifecycleReauthenticationNeeded = false
            await loadCurrentAccount()
            await loadLifecycleStatus()
            return
        }
        let activeEmail = session.user.email?.trimmingCharacters(in: .whitespacesAndNewlines)
        guard AccountLifecycleIdentityPolicy.matches(
            expectedUserID: expectedUserID,
            expectedEmail: expectedEmail,
            activeUserID: session.user.id,
            activeEmail: activeEmail
        ) else {
            lifecycleErrorMessage = "Signed-in account changed. Reload account details before continuing."
            lifecycleReauthenticationNeeded = false
            await loadCurrentAccount()
            await loadLifecycleStatus()
            return
        }
        if !accountLookupFinished || currentAccountUserID == nil {
            await loadCurrentAccount(expectedUserID: expectedUserID)
        }
        guard accountLookupFinished,
              !accountLookupFailed,
              let activeUserID = currentAccountUserID,
              AccountLifecycleIdentityPolicy.matches(
                expectedUserID: expectedUserID,
                expectedEmail: expectedEmail,
                activeUserID: activeUserID,
                activeEmail: currentAccountEmail
              ) else {
            lifecycleErrorMessage = "Reload account details before continuing this request."
            lifecycleReauthenticationNeeded = false
            return
        }
        lifecycleErrorMessage = nil
        lifecycleReauthenticationNeeded = false
        lifecycleReauthenticationResumeAction = nil
        switch resumeAction {
        case .status:
            await loadLifecycleStatus()
        case .requestDeletion:
            await loadLifecycleStatus()
            guard lifecycleErrorMessage == nil else { return }
            await requestAccountDeletion()
        case .confirmDeletion:
            await loadLifecycleStatus()
            guard lifecycleErrorMessage == nil else { return }
            guard AccountLifecycleReauthenticationRequestPolicy.matches(
                expectedRequestID: expectedRequestID,
                currentRequestID: lifecycleStatus?.request?.request_id
            ), lifecycleStatus?.request?.status == .requested else {
                lifecycleErrorMessage = "The deletion request changed while you signed in. Review the latest status before continuing."
                deletionConfirmation = ""
                return
            }
            guard let pendingMode, deletionConfirmationMode == pendingMode else {
                lifecycleErrorMessage = "The cancellation policy changed while you signed in. Review the current terms before confirming."
                deletionConfirmation = ""
                return
            }
            guard let pendingConfirmation,
                  pendingConfirmation == AccountLifecycleService.confirmationPhrase else {
                lifecycleErrorMessage = "Re-enter the confirmation phrase before confirming this request."
                deletionConfirmation = ""
                return
            }
            deletionConfirmation = pendingConfirmation
            await confirmAccountDeletion()
        case .cancelDeletion:
            await loadLifecycleStatus()
            guard lifecycleErrorMessage == nil else { return }
            guard AccountLifecycleReauthenticationRequestPolicy.matches(
                expectedRequestID: expectedRequestID,
                currentRequestID: lifecycleStatus?.request?.request_id
            ), deletionRequestCanBeCancelled else {
                lifecycleErrorMessage = "The deletion request changed or can no longer be cancelled. Review the latest status before continuing."
                return
            }
            await cancelAccountDeletion()
        }
    }

    @MainActor
    private func exportAccountData() async {
        guard accountLifecycleIsEnabled,
              !exportInProgress, !lifecycleActionInProgress, exportShare == nil,
              !exportShareVerificationInProgress,
              accountLookupFinished,
              !accountLookupFailed,
              let expectedUserID = currentAccountUserID else { return }
        let expectedEmail = currentAccountEmail
        exportGeneration += 1
        let request = exportGeneration
        exportInProgress = true
        exportErrorMessage = nil
        exportSuccessMessage = nil
        exportShareErrorMessage = nil
        exportRetryAvailable = false
        defer {
            if request == exportGeneration { exportInProgress = false }
        }
        do {
            let accessToken = try await lifecycleAccessToken(
                expectedUserID: expectedUserID, expectedEmail: expectedEmail
            )
            guard request == exportGeneration else { return }
            let requestID = try AccountLifecycleRequestAttemptStore.loadOrCreate(
                ownerID: expectedUserID, kind: .export
            )
            let generatedURL = try await AccountLifecycleService.exportAccountData(
                requestID: requestID, accessToken: accessToken
            )
            guard request == exportGeneration, !Task.isCancelled else {
                AccountDataExportFileStore.remove(generatedURL)
                return
            }
            do {
                try await verifyLifecycleAccount(expectedUserID: expectedUserID, expectedEmail: expectedEmail)
            } catch {
                AccountDataExportFileStore.remove(generatedURL)
                throw error
            }
            guard request == exportGeneration, !Task.isCancelled else {
                AccountDataExportFileStore.remove(generatedURL)
                return
            }
            _ = try? AccountLifecycleRequestAttemptStore.clear(
                ownerID: expectedUserID, kind: .export, ifMatching: requestID
            )
            AccountDataExportFileStore.remove(preparedExport?.fileURL)
            preparedExport = AccountDataPreparedExport(fileURL: generatedURL, ownerID: expectedUserID, email: expectedEmail)
            exportRetryAvailable = false
            exportSuccessMessage = "Export ready. Choose Save to Files or another option from the share sheet."
        } catch {
            guard request == exportGeneration else { return }
            clearExportFile()
            exportRetryAvailable = true
            exportErrorMessage = lifecycleMessage(for: error)
        }
    }

    @MainActor
    private func openExportShare() async {
        guard accountLifecycleIsEnabled, scenePhase == .active,
              !exportInProgress, !exportShareVerificationInProgress, !lifecycleActionInProgress,
              exportShare == nil, let prepared = preparedExport else { return }
        exportGeneration += 1
        let request = exportGeneration
        exportShareVerificationInProgress = true
        exportShareErrorMessage = nil
        var checkedToken: String?
        defer { if request == exportGeneration { exportShareVerificationInProgress = false } }

        do {
            let client = try CosignBackend.client
            let session = try await client.auth.session
            guard request == exportGeneration, preparedExport == prepared, !Task.isCancelled else { return }
            guard prepared.belongsTo(userID: session.user.id, email: session.user.email) else {
                throw AccountLifecycleActionError.signedInAccountChanged
            }
            checkedToken = session.accessToken
            let verifiedUser = try await client.auth.user(jwt: session.accessToken)
            guard request == exportGeneration, preparedExport == prepared,
                  scenePhase == .active, !Task.isCancelled else { return }
            let activeSession = client.auth.currentSession
            guard prepared.belongsTo(userID: verifiedUser.id, email: verifiedUser.email),
                  prepared.belongsTo(userID: activeSession?.user.id, email: activeSession?.user.email) else {
                throw AccountLifecycleActionError.signedInAccountChanged
            }
            guard activeSession?.accessToken == session.accessToken else {
                exportShareErrorMessage = "Your session refreshed. Tap Save or share export again."
                return
            }
            exportShare = AccountDataExportShare(
                id: UUID(), export: prepared, generation: request, verifiedCredential: exportCredential(session.accessToken)
            )
        } catch {
            guard request == exportGeneration, preparedExport == prepared, !Task.isCancelled else { return }
            let activeSession = (try? CosignBackend.client)?.auth.currentSession
            if error is AccountLifecycleActionError
                || !prepared.belongsTo(userID: activeSession?.user.id, email: activeSession?.user.email)
                || (authSessionRejected(error) && (checkedToken == nil || checkedToken == activeSession?.accessToken)) {
                invalidateExportContext()
                exportShareErrorMessage = "Sign in again to prepare and share an export."
            } else {
                exportShareErrorMessage = "Couldn’t verify your account for sharing. Try again."
            }
        }
    }

    private func authSessionRejected(_ error: Error) -> Bool {
        guard let error = error as? AuthError else { return false }
        if case let .api(_, _, _, response) = error, [401, 403].contains(response.statusCode) { return true }
        return [.sessionNotFound, .sessionExpired, .refreshTokenNotFound, .userNotFound,
                .userBanned, .badJWT, .invalidJWT, .noAuthorization].contains(error.errorCode)
    }

    private func exportCredential(_ token: String) -> Data {
        Data(SHA256.hash(data: Data(token.utf8)))
    }

    @MainActor
    private func mayProvideExport(_ share: AccountDataExportShare) -> Bool {
        let session = (try? CosignBackend.client)?.auth.currentSession
        return scenePhase != .background && preparedExport == share.export && share.mayProvideFile(
            current: exportShare, generation: exportGeneration, activeOwnerID: session?.user.id,
            activeEmail: session?.user.email, credential: session.map { exportCredential($0.accessToken) }
        )
    }

    @MainActor
    private func loadExportShareData(_ share: AccountDataExportShare) async throws -> Data {
        do {
            let client = try CosignBackend.client
            guard mayProvideExport(share), let session = client.auth.currentSession else {
                throw AccountLifecycleActionError.signedInAccountChanged
            }
            let verifiedUser = try await client.auth.user(jwt: session.accessToken)
            try Task.checkCancellation()
            guard mayProvideExport(share),
                  share.export.belongsTo(userID: verifiedUser.id, email: verifiedUser.email) else {
                throw AccountLifecycleActionError.signedInAccountChanged
            }
            return try Data(contentsOf: share.export.fileURL)
        } catch {
            try Task.checkCancellation()
            finishExportShare(share, outcome: .verificationChanged)
            throw CocoaError(.fileReadNoPermission)
        }
    }

    @MainActor
    private func invalidateExportContext(preservingRetry: Bool = false) {
        let shouldOfferRetry = preservingRetry && exportInProgress
        exportGeneration += 1
        exportInProgress = false
        exportShareVerificationInProgress = false
        exportShare = nil
        clearExportFile()
        exportShareErrorMessage = nil
        exportRetryAvailable = shouldOfferRetry
        if !shouldOfferRetry {
            exportErrorMessage = nil
            exportSuccessMessage = nil
        }
    }

    @MainActor
    private func invalidateLifecycleStatusContext() {
        lifecycleStatusGeneration += 1
        lifecycleActionGeneration += 1
        lifecycleActionInProgress = false
        lifecycleLoading = false
        lifecycleStatus = nil
        deletionOwnershipWorkspaces = []
        loadedDeletionOwnershipGeneration = nil
        deletionHoldRoute = nil
        lifecycleErrorMessage = nil
        lifecycleReauthenticationNeeded = false
        lifecycleReauthenticationResumeAction = nil
        lifecycleReauthenticationExpectedUserID = nil
        lifecycleReauthenticationExpectedEmail = nil
        lifecycleReauthenticationExpectedConfirmation = nil
        lifecycleReauthenticationExpectedMode = nil
        lifecycleReauthenticationExpectedRequestID = nil
        lifecycleSuccessMessage = nil
        unconfirmedCancellationRequestID = nil
        showingDeletionRequestConfirmation = false
    }

    @MainActor
    private func clearExportFile() {
        AccountDataExportFileStore.remove(preparedExport?.fileURL)
        preparedExport = nil
    }

    @MainActor
    private func finishExportShare(_ share: AccountDataExportShare, outcome: AccountDataExportActivitySheet.Outcome) {
        guard share.mayFinish(prepared: preparedExport, current: exportShare, generation: exportGeneration) else {
            if preparedExport?.fileURL != share.export.fileURL {
                AccountDataExportFileStore.remove(share.export.fileURL)
            }
            return
        }
        exportShare = nil
        clearExportFile()
        switch outcome {
        case .completed:
            exportSuccessMessage = "Export shared or saved. Its temporary copy was removed."
        case .cancelled:
            exportSuccessMessage = "Sharing was cancelled. Prepare a fresh export to try again."
        case .verificationChanged:
            exportSuccessMessage = nil
            exportShareErrorMessage = "Your account could not be verified for sharing. Prepare a new export."
        }
    }

    private func lifecycleAccessToken(
        expectedUserID: UUID, expectedEmail: String?
    ) async throws -> String {
        let session = try await CosignBackend.client.auth.session
        let email = session.user.email?.trimmingCharacters(in: .whitespacesAndNewlines)
        guard AccountLifecycleIdentityPolicy.matches(
            expectedUserID: expectedUserID,
            expectedEmail: expectedEmail,
            activeUserID: session.user.id,
            activeEmail: email
        ) else {
            throw AccountLifecycleActionError.signedInAccountChanged
        }
        return session.accessToken
    }

    private func verifyLifecycleAccount(expectedUserID: UUID, expectedEmail: String?) async throws {
        _ = try await lifecycleAccessToken(
            expectedUserID: expectedUserID, expectedEmail: expectedEmail
        )
    }

    private func isCurrentLifecycleAction(_ request: Int, userID: UUID) -> Bool {
        AccountLifecycleActionRequestPolicy.accepts(
            requestGeneration: request,
            currentGeneration: lifecycleActionGeneration,
            expectedUserID: userID,
            activeUserID: currentAccountUserID
        ) && accountLookupFinished && !accountLookupFailed
    }

    private func lifecycleMessage(for error: Error) -> String {
        switch error {
        case AccountLifecycleActionError.signedInAccountChanged:
            return "Signed-in account changed. Reload account details before continuing."
        case AccountLifecycleServiceError.authRequired:
            return "Sign in again to manage account data."
        case AccountLifecycleServiceError.reauthenticationRequired:
            return "Sign in again to continue this account request."
        case AccountLifecycleServiceError.activeRequestExists:
            return "The request changed. Review its current status before trying again."
        case AccountLifecycleServiceError.preflightBlocked:
            return "Resolve the deletion blockers shown above, then refresh status and confirm again."
        case AccountLifecycleServiceError.policyChanged:
            return "The cancellation policy changed. Review the current terms before confirming again."
        case AccountLifecycleServiceError.requestUnavailable:
            return "That request is no longer available. Reload its status and try again."
        case AccountLifecycleServiceError.cancellationWindowClosed:
            return "This request can no longer be cancelled because deletion has been scheduled or started. Refresh the request status for the latest update."
        case AccountLifecycleServiceError.invalidRequest:
            return "The request could not be verified. Review the entered details and retry."
        default:
            return "Account data service is temporarily unavailable. You can retry."
        }
    }

    @MainActor
    private func setLifecycleError(
        _ error: Error,
        resume action: AccountLifecycleReauthenticationResumeAction,
        requestID: UUID? = nil
    ) {
        lifecycleErrorMessage = lifecycleMessage(for: error)
        switch error {
        case AccountLifecycleServiceError.authRequired,
             AccountLifecycleServiceError.reauthenticationRequired:
            lifecycleReauthenticationNeeded = true
            lifecycleReauthenticationResumeAction = action
            switch action {
            case .confirmDeletion, .cancelDeletion:
                lifecycleReauthenticationExpectedRequestID = requestID
            case .status, .requestDeletion:
                lifecycleReauthenticationExpectedRequestID = nil
            }
        default:
            lifecycleReauthenticationNeeded = false
            lifecycleReauthenticationResumeAction = nil
            lifecycleReauthenticationExpectedRequestID = nil
        }
    }

    @MainActor private func setPasswordRecoveryStatus(
        _ message: String, failed: Bool, userID: UUID, email: String
    ) {
        passwordRecoveryStatusUserID = userID
        passwordRecoveryStatusEmail = email
        passwordRecoveryFailed = failed
        passwordRecoveryMessage = message
    }

    @MainActor private func clearPasswordRecoveryStatus() {
        passwordRecoveryStatusUserID = nil
        passwordRecoveryStatusEmail = nil
        passwordRecoveryFailed = false
        passwordRecoveryMessage = nil
    }

    private func dataRequestStatusRow(title: String, detail: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            dataRequestTitle(title)
            Text(detail)
                .font(.caption)
                .foregroundStyle(muted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, 12)
        .accessibilityElement(children: .combine)
    }

    private func dataRequestTitle(_ title: String) -> some View {
        Text(title)
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(ink)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var additionalPolicyLinks: [AccountPolicyLink]? {
        let links = AccountPolicyLink.configured.filter { $0.id != .accountDeletion }
        return links.isEmpty ? nil : links
    }

    private func accountPanel<Content: View>(
        cornerRadius: CGFloat,
        @ViewBuilder content: () -> Content
    ) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        return content()
            .padding(16)
            .background {
                if dark {
                    if #available(iOS 26.0, *) {
                        shape.glassEffect(.regular.tint(accent.opacity(0.13)), in: shape)
                    } else {
                        shape.fill(.ultraThinMaterial)
                            .overlay { shape.fill(CosignTheme.darkSurface.opacity(0.76)) }
                    }
                } else {
                    shape.fill(CosignTheme.contentGlassWash)
                }
            }
            .overlay {
                shape.strokeBorder(
                    CosignTheme.controlBorder(isDark: dark),
                    lineWidth: 1
                )
            }
            .shadow(color: accent.opacity(dark ? 0.075 : 0.045), radius: 16, x: 0, y: 7)
    }

    private var accountDeletionPolicyURL: URL? {
        AccountPolicyLink.configured.first(where: { $0.id == .accountDeletion })?.url
    }

    private func colorScheme(for appearance: CosignAppearance) -> ColorScheme? {
        switch appearance {
        case .light: .light
        case .dark: .dark
        case .system: nil
        }
    }
}

private struct AccountDeletionDealHold: Decodable, Identifiable {
    static let pageSize = 20

    let deal_id: UUID
    let workspace_id: UUID?
    let campaign_title: String?
    let accepted_at: String
    let active_deal: Bool
    let unresolved_payment: Bool

    var id: UUID { deal_id }
    var title: String {
        let title = campaign_title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return title.isEmpty ? "Accepted deal" : title
    }

    var reason: String {
        if active_deal && unresolved_payment { return "Active deal and unresolved payment" }
        return active_deal ? "Active deal" : "Unresolved payment"
    }

    static func validatePage(_ rows: [Self], before cursor: CreatorDealCursor?) throws {
        let dated = rows.compactMap { row in
            CreatorDealPageRules.timestamp(row.accepted_at).map { (id: row.id, acceptedAt: $0) }
        }
        let ordered = zip(dated, dated.dropFirst()).allSatisfy { previous, next in
            CreatorDealPageRules.isStrictlyDescending(
                previousAcceptedAt: previous.acceptedAt, previousDealID: previous.id,
                nextAcceptedAt: next.acceptedAt, nextDealID: next.id
            )
        }
        guard rows.count <= pageSize + 1, dated.count == rows.count, ordered,
              Set(rows.map(\.id)).count == rows.count,
              rows.allSatisfy({ $0.active_deal || $0.unresolved_payment }) else {
            throw CreatorDealsError.mismatchedResult
        }
        if let cursor {
            guard let before = CreatorDealPageRules.timestamp(cursor.acceptedAt),
                  dated.allSatisfy({ CreatorDealPageRules.precedesCursor(
                    acceptedAt: $0.acceptedAt, dealID: $0.id, cursorAcceptedAt: before, cursorDealID: cursor.dealID
                  ) }) else { throw CreatorDealsError.mismatchedResult }
        }
    }
}

private struct AccountDeletionDealHoldPageParameters: Encodable {
    let p_before_at: String?
    let p_before_id: UUID?
    let p_limit: Int
}

private enum AccountDeletionDealHoldService {
    static func load(ownerID: UUID, before cursor: CreatorDealCursor?) async throws -> [AccountDeletionDealHold] {
        let client = try CosignBackend.client
        let session = try await client.auth.session
        guard session.user.id == ownerID, client.auth.currentSession?.user.id == ownerID else {
            throw CreatorDealsError.accountChanged
        }
        let rows: [AccountDeletionDealHold] = try await CosignBackend.client(accessToken: session.accessToken)
            .rpc("list_my_account_deletion_deal_holds", params: AccountDeletionDealHoldPageParameters(
                p_before_at: cursor?.acceptedAt, p_before_id: cursor?.dealID, p_limit: AccountDeletionDealHold.pageSize + 1
            ))
            .execute()
            .value
        guard client.auth.currentSession?.user.id == ownerID else { throw CreatorDealsError.accountChanged }
        try AccountDeletionDealHold.validatePage(rows, before: cursor)
        return rows
    }
}

private struct AccountLifecycleApplePreparationView: View {
    let identity: EmailRecoverySessionPolicy.Identity
    let mayPrepare: Bool
    let accent: Color
    let muted: Color

    private enum Readiness {
        case checking, needsPreparation, saved, unavailable

        var message: String {
            switch self {
            case .checking: "Checking your saved Apple authorization…"
            case .needsPreparation: "Cosign doesn’t have a saved Apple authorization for this account."
            case .saved: "Cosign saved your Apple authorization for removal when your deletion is processed."
            case .unavailable: "Cosign couldn’t check your saved Apple authorization."
            }
        }
    }

    @Environment(\.scenePhase) private var scenePhase
    @State private var readiness = Readiness.checking
    @State private var feedback: String?
    @State private var lookupID = UUID()
    @State private var preparationID: UUID?

    private var isCurrent: Bool {
        !Task.isCancelled && scenePhase != .background && EmailAuthService.activeRecoveryIdentity == identity
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(readiness.message)
                .font(.caption)
                .foregroundStyle(muted)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("settings-deletion-apple-authorization-status")
            if readiness == .needsPreparation && mayPrepare {
                Button {
                    preparationID = UUID()
                } label: {
                    Text(preparationID == nil ? "Prepare Apple access removal" : "Waiting for Apple…")
                        .frame(minHeight: 44)
                }
                .disabled(preparationID != nil)
                .accessibilityIdentifier("settings-deletion-prepare-apple-access")
            } else if readiness == .unavailable {
                Button {
                    lookupID = UUID()
                } label: {
                    Text("Check Apple authorization").frame(minHeight: 44)
                }
                .disabled(preparationID != nil)
            }
            if let feedback {
                Text(feedback)
                    .font(.caption)
                    .foregroundStyle(muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .buttonStyle(.bordered)
        .tint(accent)
        .task(id: lookupID) { await loadReadiness() }
        .task(id: preparationID) {
            if let preparationID { await prepare(preparationID) }
        }
        .onChange(of: scenePhase) { previous, current in
            if current == .background {
                preparationID = nil
                readiness = .checking
                feedback = nil
            } else if previous == .background && current == .active {
                lookupID = UUID()
            }
        }
    }

    @MainActor
    private func loadReadiness() async {
        guard isCurrent else { return }
        let lookup = lookupID
        readiness = .checking
        feedback = nil
        let saved = try? await NativeAppleRevocationCapture.readiness(expected: identity)
        guard isCurrent, lookupID == lookup, preparationID == nil else { return }
        readiness = saved.map { $0 ? .saved : .needsPreparation } ?? .unavailable
    }

    @MainActor
    private func prepare(_ operation: UUID) async {
        guard isCurrent, mayPrepare, readiness == .needsPreparation, preparationID == operation else { return }
        defer { if preparationID == operation { preparationID = nil } }
        feedback = nil
        do {
            try await NativeAppleRevocationCapture.prepare(expected: identity)
        } catch is CancellationError {
            return
        } catch NativeReauthenticationError.identityMismatch {
            guard isCurrent, preparationID == operation else { return }
            feedback = "Choose the Apple account already linked to Cosign."
            return
        } catch {
            // A lost response can still have stored the grant. Check readback without replaying the code.
        }
        guard isCurrent, preparationID == operation else { return }
        let saved = try? await NativeAppleRevocationCapture.readiness(expected: identity)
        guard isCurrent, preparationID == operation else { return }
        readiness = saved.map { $0 ? .saved : .needsPreparation } ?? .unavailable
        if saved != true { feedback = "Cosign couldn’t confirm that your Apple authorization was saved." }
    }
}

private struct AccountDeletionDealHoldsView: View {
    let ownerID: UUID

    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @State private var holds: [AccountDeletionDealHold] = []
    @State private var cursor: CreatorDealCursor?
    @State private var openedDeal: AccountDeletionDealHold?
    @State private var loading = true
    @State private var failed = false
    @State private var requestGeneration = 0

    private var activeOwnerMatches: Bool {
        (try? CosignBackend.client.auth.currentSession?.user.id) == ownerID
    }

    var body: some View {
        NavigationStack {
            List {
                if activeOwnerMatches, scenePhase != .background {
                    ForEach(holds) { hold in
                        Button {
                            guard activeOwnerMatches, !loading else { return }
                            openedDeal = hold
                        } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(hold.title).font(.headline)
                                Text(hold.reason).font(.subheadline).foregroundStyle(.secondary)
                            }
                            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                            .contentShape(Rectangle())
                        }
                        .disabled(loading)
                        .accessibilityIdentifier("settings-deletion-deal.\(hold.id.uuidString.lowercased())")
                    }
                    if loading {
                        ProgressView("Checking deals…")
                    } else if failed {
                        Button("Retry deals") { Task { await load() } }
                    } else if holds.isEmpty {
                        Text("No deal details are available. Refresh Account and data to check the current holds.")
                            .foregroundStyle(.secondary)
                    } else if cursor != nil {
                        Button("Load earlier deals") { Task { await load(append: true) } }
                    }
                }
            }
            .navigationTitle("Deals and payments")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .refreshable { await load() }
        }
        .sheet(item: $openedDeal, onDismiss: { Task { await load() } }) { hold in
            if activeOwnerMatches {
                if let workspaceID = hold.workspace_id {
                    BrandAcceptedContractHandoffView(dealID: hold.id, workspaceID: workspaceID, expectedOwnerID: ownerID)
                } else {
                    NavigationStack { CreatorDealWorkspaceView(dealID: hold.id, expectedOwnerID: ownerID) }
                }
            }
        }
        .task(id: scenePhase) {
            if scenePhase == .active { await load() }
            if scenePhase == .background {
                requestGeneration += 1
                openedDeal = nil
                holds = []
                cursor = nil
            }
        }
        .task { await watchAuthChanges() }
    }

    @MainActor private func load(append: Bool = false) async {
        guard activeOwnerMatches, scenePhase == .active, !append || (!loading && cursor != nil) else { return }
        let before = append ? cursor : nil
        requestGeneration += 1
        let request = requestGeneration
        loading = true
        failed = false
        defer { if requestGeneration == request { loading = false } }
        do {
            let rows = try await AccountDeletionDealHoldService.load(ownerID: ownerID, before: before)
            guard request == requestGeneration, activeOwnerMatches, scenePhase == .active, !Task.isCancelled else { return }
            let page = rows.prefix(AccountDeletionDealHold.pageSize)
            holds = (append ? holds : []) + page
            cursor = rows.count > AccountDeletionDealHold.pageSize ? page.last.map {
                CreatorDealCursor(acceptedAt: $0.accepted_at, dealID: $0.id)
            } : nil
        } catch {
            guard request == requestGeneration, activeOwnerMatches, scenePhase == .active, !Task.isCancelled else { return }
            if !append {
                holds = []
                cursor = nil
            }
            failed = true
        }
    }

    @MainActor private func watchAuthChanges() async {
        guard let client = try? CosignBackend.client else { return }
        for await (_, session) in client.auth.authStateChanges {
            guard !Task.isCancelled else { return }
            guard session?.user.id == ownerID else {
                requestGeneration += 1
                openedDeal = nil
                holds = []
                cursor = nil
                dismiss()
                return
            }
        }
    }
}

private struct AccountDataExportActivitySheet: UIViewControllerRepresentable {
    enum Outcome { case completed, cancelled, verificationChanged }

    let filename: String
    let loadData: @MainActor @Sendable () async throws -> Data
    let onComplete: @MainActor (Outcome) -> Void

    func makeUIViewController(context: Context) -> UIActivityViewController {
        let provider = DeferredShareItemProvider.make(filename: filename, contentType: .json, loadData: loadData)
        let items = UIActivityItemsConfiguration(itemProviders: [provider])
        let controller = UIActivityViewController(activityItemsConfiguration: items)
        controller.completionWithItemsHandler = { _, completed, _, _ in
            Task { @MainActor in onComplete(completed ? .completed : .cancelled) }
        }
        return controller
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}


private struct AccountLifecycleReauthenticationSheet: View {
    let email: String?
    let expectedUserID: UUID?
    let onAuthenticated: (UUID) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @State private var password = ""
    @State private var busy = false
    @State private var activeProvider: NativeSocialAuthProvider?
    @State private var errorMessage: String?

    private var dark: Bool { colorScheme == .dark }
    private var ink: Color { dark ? CosignTheme.darkInk : CosignTheme.ink }
    private var muted: Color { dark ? CosignTheme.darkMuted : CosignTheme.muted }
    private var accent: Color { CosignTheme.selectionAccent(isDark: dark) }
    private var normalizedEmail: String? {
        guard let email else { return nil }
        let value = email.trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? nil : value
    }
    private var emailSignInAvailable: Bool {
        NativeEmailAuthConfiguration.accountEntryEnabled && normalizedEmail != nil
    }
    private var socialProviders: [NativeSocialAuthProvider] {
        NativeSocialAuthProvider.allCases.filter(NativeSocialAuthConfiguration.isEnabled)
    }

    var body: some View {
        NavigationStack {
            ZStack {
                CosignWorkspaceBackground(isDark: dark)
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Sign in again")
                                .font(.title2.weight(.bold))
                                .foregroundStyle(ink)
                            Text("Confirm it’s you before we continue with this account request.")
                                .font(.subheadline)
                                .foregroundStyle(muted)
                                .fixedSize(horizontal: false, vertical: true)
                        }

                        if emailSignInAvailable, let normalizedEmail {
                            VStack(alignment: .leading, spacing: 10) {
                                Text(normalizedEmail)
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(ink)
                                    .textSelection(.enabled)
                                SecureField("Password", text: $password)
                                    .textContentType(.password)
                                    .textFieldStyle(.roundedBorder)
                                    .textInputAutocapitalization(.never)
                                    .autocorrectionDisabled()
                                    .disabled(busy)
                                    .accessibilityIdentifier("settings-lifecycle-reauth-password")
                                Button {
                                    Task { await signInWithEmail() }
                                } label: {
                                    HStack(spacing: 8) {
                                        if busy && activeProvider == nil {
                                            ProgressView().tint(.white).accessibilityHidden(true)
                                        }
                                        Text("Continue")
                                            .font(.subheadline.weight(.semibold))
                                    }
                                    .frame(maxWidth: .infinity, minHeight: 48)
                                }
                                .buttonStyle(.borderedProminent)
                                .tint(accent)
                                .disabled(busy || password.isEmpty)
                                .accessibilityIdentifier("settings-lifecycle-reauth-submit")
                            }
                        }

                        if !socialProviders.isEmpty {
                            if emailSignInAvailable {
                                HStack(spacing: 12) {
                                    Rectangle().fill(CosignTheme.controlBorder(isDark: dark)).frame(height: 1)
                                    Text("or use")
                                        .font(.caption.weight(.medium))
                                        .foregroundStyle(muted)
                                        .fixedSize()
                                    Rectangle().fill(CosignTheme.controlBorder(isDark: dark)).frame(height: 1)
                                }
                            }
                            ForEach(socialProviders, id: \.rawValue) { provider in
                                Button {
                                    Task { await signInWithProvider(provider) }
                                } label: {
                                    HStack(spacing: 9) {
                                        if busy && activeProvider == provider {
                                            ProgressView().tint(ink).accessibilityHidden(true)
                                        }
                                        Text("Continue with \(provider.displayName)")
                                            .font(.subheadline.weight(.semibold))
                                    }
                                    .frame(maxWidth: .infinity, minHeight: 48)
                                }
                                .buttonStyle(.bordered)
                                .tint(accent)
                                .disabled(busy)
                                .accessibilityIdentifier("settings-lifecycle-reauth-\(provider.rawValue)")
                            }
                        }

                        if !emailSignInAvailable && socialProviders.isEmpty {
                            Text("Sign-in isn’t available in this build. Your account request has not changed.")
                                .font(.subheadline)
                                .foregroundStyle(muted)
                                .fixedSize(horizontal: false, vertical: true)
                        }

                        if let errorMessage {
                            Text(errorMessage)
                                .font(.footnote)
                                .foregroundStyle(dark ? CosignTheme.darkErrorInk : CosignTheme.errorInk)
                                .fixedSize(horizontal: false, vertical: true)
                                .accessibilityIdentifier("settings-lifecycle-reauth-error")
                        }
                    }
                    .frame(maxWidth: 460, alignment: .leading)
                    .padding(22)
                    .frame(maxWidth: .infinity, alignment: .center)
                }
            }
            .navigationTitle("Account confirmation")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                        .disabled(busy)
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .interactiveDismissDisabled(busy)
    }

    @MainActor
    private func signInWithEmail() async {
        guard !busy, emailSignInAvailable, let normalizedEmail, !password.isEmpty else { return }
        guard let expectedUserID else {
            errorMessage = "Reload account details before signing in again."
            return
        }
        busy = true
        activeProvider = nil
        errorMessage = nil
        defer { busy = false }
        do {
            let ownerID = try await EmailAuthService.reauthenticateCurrentUser(
                email: normalizedEmail,
                password: password,
                expectedUserID: expectedUserID
            )
            password = ""
            onAuthenticated(ownerID)
        } catch {
            errorMessage = NativeAuthErrorMessages.emailSignIn(error)
        }
    }

    @MainActor
    private func signInWithProvider(_ provider: NativeSocialAuthProvider) async {
        guard !busy, NativeSocialAuthConfiguration.isEnabled(provider) else { return }
        guard let expectedUserID else {
            errorMessage = "Reload account details before signing in again."
            return
        }
        busy = true
        activeProvider = provider
        errorMessage = nil
        defer { busy = false; activeProvider = nil }
        do {
            let ownerID = try await NativeSocialAuthService.signIn(
                provider,
                forceReauthentication: true,
                expectedUserID: expectedUserID
            )
            onAuthenticated(ownerID)
        } catch is CancellationError {
            errorMessage = nil
        } catch {
            errorMessage = NativeAuthErrorMessages.socialSignIn(provider, error: error)
        }
    }
}
