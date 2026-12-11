import SwiftUI
import Supabase
import Security

enum CosignPartnerRelationshipKind: String, CaseIterable, Identifiable, Codable {
    case assigned
    case referred

    var id: String { rawValue }
    var title: String { self == .assigned ? "Assigned" : "Referred" }
}

struct CosignPartnerBrandSummary: Decodable, Identifiable {
    let workspace_id: UUID
    let brand_name: String
    let relationship_kind: CosignPartnerRelationshipKind
    var id: UUID { workspace_id }
}

struct CosignPartnerAssignmentScope: Decodable, Hashable {
    let workspace_id: UUID
    let relationship_kind: CosignPartnerRelationshipKind
}

struct CosignPartnerCampaignSummary: Decodable, Identifiable {
    let campaign_id: UUID
    let workspace_id: UUID
    let brand_name: String
    let campaign_title: String
    let campaign_kind: String
    let campaign_state: String
    let visibility: String
    let created_at: String
    let published_at: String?
    var id: UUID { campaign_id }
}

struct CosignPartnerWorkspaceSummary: Decodable {
    let brands: [CosignPartnerBrandSummary]
    let campaigns: [CosignPartnerCampaignSummary]
    let revision: String?

    static func isValidRevision(_ revision: String) -> Bool {
        revision.utf8.count == 64 && revision.utf8.allSatisfy {
            (48...57).contains($0) || (97...102).contains($0)
        }
    }

    var assignmentScope: Set<CosignPartnerAssignmentScope> {
        Set(brands.map {
            CosignPartnerAssignmentScope(workspace_id: $0.workspace_id, relationship_kind: $0.relationship_kind)
        })
    }

    var isValid: Bool {
        let names = Dictionary(brands.map { ($0.workspace_id, $0.brand_name) }, uniquingKeysWith: { first, _ in first })
        return brands.count <= 2_000 && campaigns.count <= 5_000
            && names.count == brands.count
            && Set(campaigns.map(\.campaign_id)).count == campaigns.count
            && (revision.map(Self.isValidRevision) ?? true)
            && brands.allSatisfy {
                !$0.brand_name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    && $0.brand_name.unicodeScalars.count <= 120
            }
            && campaigns.allSatisfy {
                names[$0.workspace_id] == $0.brand_name
                    && !$0.campaign_title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    && $0.campaign_title.unicodeScalars.count <= 160
                    && $0.brand_name.unicodeScalars.count <= 120
                    && ["tiktok_shop", "ugc", "meta_ads"].contains($0.campaign_kind)
                    && ["draft", "pending_checks", "published", "paused", "filled_or_closed", "archived", "removed"].contains($0.campaign_state)
                    && ["public", "invite_only"].contains($0.visibility)
            }
    }
}

struct CosignPartnerAccessMember: Decodable, Identifiable, Equatable {
    let user_id: UUID
    let email: String
    let active: Bool
    let granted_at: String
    let revoked_at: String?
    let assigned_brand_count: Int
    var id: UUID { user_id }
}

struct CosignPartnerAccessIdentity: Decodable, Equatable {
    let user_id: UUID
    let email: String
}

struct CosignPartnerBrandAssignment: Decodable, Identifiable, Equatable {
    let assignment_id: UUID
    let workspace_id: UUID
    let brand_name: String
    let relationship_kind: CosignPartnerRelationshipKind
    let active: Bool
    var id: UUID { assignment_id }
}

struct CosignPartnerBrandOption: Decodable, Identifiable, Equatable {
    let workspace_id: UUID
    let display_name: String
    var id: UUID { workspace_id }
}

struct PartnerAccessMutationAttempt: Codable, Equatable {
    let partnerUserID: UUID
    let active: Bool
    let requestID: UUID
}

struct PartnerAssignmentMutationAttempt: Codable, Equatable {
    let partnerUserID: UUID
    let workspaceID: UUID
    let relationshipKind: CosignPartnerRelationshipKind
    let active: Bool
    let requestID: UUID
}

private struct PartnerMutationAttemptLedger: Codable {
    let ownerID: UUID
    var access: [PartnerAccessMutationAttempt]
    var assignments: [PartnerAssignmentMutationAttempt]
}

enum PartnerMutationAttemptStoreError: LocalizedError {
    case unavailable(OSStatus)
    case invalidSavedAttempt
    case pendingAttemptConflict

    var errorDescription: String? {
        switch self {
        case .unavailable:
            "Saved Partner changes couldn't be checked. Refresh before trying again."
        case .invalidSavedAttempt:
            "A saved Partner change couldn't be verified. Refresh before trying again."
        case .pendingAttemptConflict:
            "A previous Partner change is still awaiting confirmation. Refresh and retry it before making a different change."
        }
    }
}

enum PartnerMutationAttemptRecoveryPolicy {
    static func matches(
        _ attempt: PartnerAccessMutationAttempt,
        partnerUserID: UUID,
        active: Bool
    ) -> Bool {
        attempt.partnerUserID == partnerUserID && attempt.active == active
    }

    static func matches(
        _ attempt: PartnerAssignmentMutationAttempt,
        partnerUserID: UUID,
        workspaceID: UUID,
        relationshipKind: CosignPartnerRelationshipKind,
        active: Bool
    ) -> Bool {
        attempt.partnerUserID == partnerUserID
            && attempt.workspaceID == workspaceID
            && attempt.relationshipKind == relationshipKind
            && attempt.active == active
    }

}

struct PartnerManagementReceipt: Decodable {
    let user_id: UUID
    let active: Bool
    let workspace_id: UUID?
    let relationship_kind: CosignPartnerRelationshipKind?
    let assignment_id: UUID?

    func confirms(_ attempt: PartnerAccessMutationAttempt) -> Bool {
        user_id == attempt.partnerUserID && active == attempt.active
            && workspace_id == nil && relationship_kind == nil && assignment_id == nil
    }

    func confirms(_ attempt: PartnerAssignmentMutationAttempt) -> Bool {
        user_id == attempt.partnerUserID && active == attempt.active
            && workspace_id == attempt.workspaceID && relationship_kind == attempt.relationshipKind
            && (!active || assignment_id != nil)
    }
}

enum PartnerMutationAttemptStore {
    private static let service = "com.cosign.partner-mutation-attempt"
    private static let maximumAttemptsPerOwner = 2_000

    private static func baseQuery(ownerID: UUID) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: ownerID.uuidString.lowercased()
        ]
    }

    static func accessAttempt(
        ownerID: UUID,
        partnerUserID: UUID,
        active: Bool
    ) throws -> PartnerAccessMutationAttempt {
        var ledger = try load(ownerID: ownerID)
        if let existing = ledger.access.first(where: { $0.partnerUserID == partnerUserID }) {
            guard PartnerMutationAttemptRecoveryPolicy.matches(
                existing, partnerUserID: partnerUserID, active: active
            ) else { throw PartnerMutationAttemptStoreError.pendingAttemptConflict }
            return existing
        }
        guard ledger.access.count < maximumAttemptsPerOwner else {
            throw PartnerMutationAttemptStoreError.invalidSavedAttempt
        }
        let attempt = PartnerAccessMutationAttempt(
            partnerUserID: partnerUserID, active: active, requestID: UUID()
        )
        ledger.access.append(attempt)
        try save(ledger)
        return attempt
    }

    static func assignmentAttempt(
        ownerID: UUID,
        partnerUserID: UUID,
        workspaceID: UUID,
        relationshipKind: CosignPartnerRelationshipKind,
        active: Bool
    ) throws -> PartnerAssignmentMutationAttempt {
        var ledger = try load(ownerID: ownerID)
        if let existing = ledger.assignments.first(where: {
            $0.partnerUserID == partnerUserID && $0.workspaceID == workspaceID
        }) {
            guard PartnerMutationAttemptRecoveryPolicy.matches(
                existing,
                partnerUserID: partnerUserID,
                workspaceID: workspaceID,
                relationshipKind: relationshipKind,
                active: active
            ) else { throw PartnerMutationAttemptStoreError.pendingAttemptConflict }
            return existing
        }
        guard ledger.assignments.count < maximumAttemptsPerOwner else {
            throw PartnerMutationAttemptStoreError.invalidSavedAttempt
        }
        let attempt = PartnerAssignmentMutationAttempt(
            partnerUserID: partnerUserID,
            workspaceID: workspaceID,
            relationshipKind: relationshipKind,
            active: active,
            requestID: UUID()
        )
        ledger.assignments.append(attempt)
        try save(ledger)
        return attempt
    }

    static func accessAttempts(ownerID: UUID) throws -> [PartnerAccessMutationAttempt] {
        try load(ownerID: ownerID).access
    }

    static func assignmentAttempts(
        ownerID: UUID,
        partnerUserID: UUID
    ) throws -> [PartnerAssignmentMutationAttempt] {
        try load(ownerID: ownerID).assignments.filter { $0.partnerUserID == partnerUserID }
    }

    static func clearAccess(
        ownerID: UUID,
        partnerUserID: UUID,
        requestID: UUID
    ) throws {
        var ledger = try load(ownerID: ownerID)
        ledger.access.removeAll {
            $0.partnerUserID == partnerUserID && $0.requestID == requestID
        }
        try save(ledger)
    }

    static func clearAssignment(
        ownerID: UUID,
        partnerUserID: UUID,
        workspaceID: UUID,
        requestID: UUID
    ) throws {
        var ledger = try load(ownerID: ownerID)
        ledger.assignments.removeAll {
            $0.partnerUserID == partnerUserID
                && $0.workspaceID == workspaceID
                && $0.requestID == requestID
        }
        try save(ledger)
    }

    private static func load(ownerID: UUID) throws -> PartnerMutationAttemptLedger {
        var query = baseQuery(ownerID: ownerID)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecItemNotFound {
            return PartnerMutationAttemptLedger(ownerID: ownerID, access: [], assignments: [])
        }
        guard status == errSecSuccess else {
            throw PartnerMutationAttemptStoreError.unavailable(status)
        }
        guard let data = item as? Data,
              let ledger = try? JSONDecoder().decode(PartnerMutationAttemptLedger.self, from: data),
              ledger.ownerID == ownerID,
              ledger.access.count <= maximumAttemptsPerOwner,
              ledger.assignments.count <= maximumAttemptsPerOwner,
              Set(ledger.access.map(\.partnerUserID)).count == ledger.access.count,
              Set(ledger.assignments.map { "\($0.partnerUserID):\($0.workspaceID)" }).count
                == ledger.assignments.count,
              Set(ledger.access.map(\.requestID)).count == ledger.access.count,
              Set(ledger.assignments.map(\.requestID)).count == ledger.assignments.count else {
            throw PartnerMutationAttemptStoreError.invalidSavedAttempt
        }
        return ledger
    }

    private static func save(_ ledger: PartnerMutationAttemptLedger) throws {
        let base = baseQuery(ownerID: ledger.ownerID)
        if ledger.access.isEmpty && ledger.assignments.isEmpty {
            let status = SecItemDelete(base as CFDictionary)
            guard status == errSecSuccess || status == errSecItemNotFound else {
                throw PartnerMutationAttemptStoreError.unavailable(status)
            }
            return
        }
        let data = try JSONEncoder().encode(ledger)
        let updateStatus = SecItemUpdate(
            base as CFDictionary,
            [kSecValueData as String: data] as CFDictionary
        )
        if updateStatus == errSecSuccess { return }
        guard updateStatus == errSecItemNotFound else {
            throw PartnerMutationAttemptStoreError.unavailable(updateStatus)
        }
        var add = base
        add[kSecValueData as String] = data
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let addStatus = SecItemAdd(add as CFDictionary, nil)
        guard addStatus == errSecSuccess else {
            throw PartnerMutationAttemptStoreError.unavailable(addStatus)
        }
    }
}

private struct PartnerSummaryEnvelope: Decodable {
    let brands: [CosignPartnerBrandSummary]
    let campaigns: [CosignPartnerCampaignSummary]
    let revision: String?
}

private struct PartnerIdentityLookupParameters: Encodable {
    let p_email: String
}

private struct PartnerAccessMutationParameters: Encodable {
    let p_subject_user_id: UUID
    let p_active: Bool
    let p_request_id: UUID
}

private struct PartnerAssignmentListParameters: Encodable {
    let p_partner_user_id: UUID
}

private struct PartnerAssignmentMutationParameters: Encodable {
    let p_partner_user_id: UUID
    let p_workspace_id: UUID
    let p_relationship_kind: String
    let p_active: Bool
    let p_request_id: UUID
}

private struct PartnerManagementReceiptParameters: Encodable {
    enum Operation: String, Encodable {
        case access
        case assignment
    }

    let p_operation: Operation
    let p_request_id: UUID
}

private struct PartnerAccessMutationResult: Decodable {
    let user_id: UUID
    let active: Bool
}

private struct PartnerAssignmentMutationResult: Decodable {
    let assignment_id: UUID?
    let active: Bool
}

enum PartnerWorkspaceServiceError: LocalizedError {
    case ownerChanged
    case invalidInput
    case invalidResponse
    case unavailable

    var errorDescription: String? {
        switch self {
        case .ownerChanged:
            "The signed-in account changed. Reload Partner access before continuing."
        case .invalidInput:
            "Check the account email and Brand assignment."
        case .invalidResponse:
            "Cosign couldn’t verify the Partner update. Refresh before continuing."
        case .unavailable:
            "Partner access is unavailable for this account or session."
        }
    }
}

enum PartnerWorkspaceService {
    private struct RequestContext {
        let authClient: SupabaseClient
        let requestClient: SupabaseClient
        let ownerID: UUID
    }

    static func loadSummary(expectedOwnerID: UUID) async throws -> CosignPartnerWorkspaceSummary {
        let context = try await requestContext(expectedOwnerID: expectedOwnerID)
        do {
            let response: (envelope: PartnerSummaryEnvelope, versioned: Bool)
            do {
                let envelope: PartnerSummaryEnvelope = try await context.requestClient
                    .rpc("get_my_partner_summary_snapshot").execute().value
                response = (envelope, true)
            } catch let error as PostgrestError where error.code == "PGRST202" {
                try await verifyOwner(context, expectedOwnerID: expectedOwnerID)
                let envelope: PartnerSummaryEnvelope = try await context.requestClient
                    .rpc("get_my_partner_summary").execute().value
                response = (envelope, false)
            }
            try await verifyOwner(context, expectedOwnerID: expectedOwnerID)
            let revision = response.versioned ? response.envelope.revision : nil
            guard !response.versioned || revision != nil else { throw PartnerWorkspaceServiceError.invalidResponse }
            let summary = CosignPartnerWorkspaceSummary(
                brands: response.envelope.brands,
                campaigns: response.envelope.campaigns,
                revision: revision
            )
            guard summary.isValid else { throw PartnerWorkspaceServiceError.invalidResponse }
            return summary
        } catch let error as PartnerWorkspaceServiceError {
            throw error
        } catch {
            throw PartnerWorkspaceServiceError.unavailable
        }
    }

    static func summaryRevision(expectedOwnerID: UUID) async throws -> String? {
        let context = try await requestContext(expectedOwnerID: expectedOwnerID)
        let revision: String
        do {
            revision = try await context.requestClient
                .rpc("get_my_partner_summary_revision").execute().value
        } catch let error as PostgrestError where error.code == "PGRST202" {
            try await verifyOwner(context, expectedOwnerID: expectedOwnerID)
            return nil
        }
        try await verifyOwner(context, expectedOwnerID: expectedOwnerID)
        guard CosignPartnerWorkspaceSummary.isValidRevision(revision) else {
            throw PartnerWorkspaceServiceError.invalidResponse
        }
        return revision
    }

    static func assignmentScope(expectedOwnerID: UUID) async throws -> Set<CosignPartnerAssignmentScope>? {
        let context = try await requestContext(expectedOwnerID: expectedOwnerID)
        let rows: [CosignPartnerAssignmentScope]
        do {
            rows = try await context.requestClient
                .rpc("get_my_partner_assignment_scope")
                .execute().value
        } catch let error as PostgrestError where error.code == "PGRST202" {
            try await verifyOwner(context, expectedOwnerID: expectedOwnerID)
            return nil
        }
        try await verifyOwner(context, expectedOwnerID: expectedOwnerID)
        guard rows.count <= 2_000, Set(rows.map(\.workspace_id)).count == rows.count else {
            throw PartnerWorkspaceServiceError.invalidResponse
        }
        return Set(rows)
    }

    static func listAccess(expectedOwnerID: UUID) async throws -> [CosignPartnerAccessMember] {
        let context = try await requestContext(expectedOwnerID: expectedOwnerID)
        do {
            let rows: [CosignPartnerAccessMember] = try await context.requestClient
                .rpc("list_cosign_partner_access")
                .execute()
                .value
            try await verifyOwner(context, expectedOwnerID: expectedOwnerID)
            guard rows.count <= 500,
                  Set(rows.map(\.user_id)).count == rows.count,
                  rows.allSatisfy({ $0.email.unicodeScalars.count <= 320
                      && $0.email.contains("@") && $0.assigned_brand_count >= 0 }) else {
                throw PartnerWorkspaceServiceError.invalidResponse
            }
            return rows
        } catch let error as PartnerWorkspaceServiceError {
            throw error
        } catch {
            throw PartnerWorkspaceServiceError.unavailable
        }
    }

    static func checkManagementAccess(expectedOwnerID: UUID) async throws -> Bool {
        let context = try await requestContext(expectedOwnerID: expectedOwnerID)
        let allowed: Bool
        do {
            allowed = try await context.requestClient
                .rpc("check_my_partner_management_access")
                .execute().value
        } catch let error as PostgrestError where error.code == "PGRST202" {
            try await verifyOwner(context, expectedOwnerID: expectedOwnerID)
            return false
        }
        try await verifyOwner(context, expectedOwnerID: expectedOwnerID)
        guard allowed else { throw PartnerWorkspaceServiceError.unavailable }
        return true
    }

    static func findConfirmedIdentity(
        email: String, expectedOwnerID: UUID
    ) async throws -> CosignPartnerAccessIdentity {
        let normalized = email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard normalized.unicodeScalars.count <= 320,
              normalized.range(of: "^[^\\s@]+@[^\\s@]+\\.[^\\s@]+$", options: .regularExpression) != nil else {
            throw PartnerWorkspaceServiceError.invalidInput
        }
        let context = try await requestContext(expectedOwnerID: expectedOwnerID)
        do {
            let rows: [CosignPartnerAccessIdentity] = try await context.requestClient
                .rpc("find_confirmed_account_for_partner_access", params:
                    PartnerIdentityLookupParameters(p_email: normalized))
                .execute()
                .value
            try await verifyOwner(context, expectedOwnerID: expectedOwnerID)
            guard rows.count == 1, let identity = rows.first,
                  identity.email.caseInsensitiveCompare(normalized) == .orderedSame else {
                throw PartnerWorkspaceServiceError.invalidResponse
            }
            return identity
        } catch let error as PartnerWorkspaceServiceError {
            throw error
        } catch {
            throw PartnerWorkspaceServiceError.unavailable
        }
    }

    static func setAccess(
        _ attempt: PartnerAccessMutationAttempt, retry: Bool, expectedOwnerID: UUID
    ) async throws {
        let context = try await requestContext(expectedOwnerID: expectedOwnerID)
        do {
            if retry, let receipt = try await managementReceipt(
                .access, requestID: attempt.requestID, context: context
            ) {
                guard receipt.confirms(attempt) else { throw PartnerWorkspaceServiceError.invalidResponse }
                return
            }
            try Task.checkCancellation()
            let rows: [PartnerAccessMutationResult] = try await context.requestClient
                .rpc("set_cosign_partner_access", params: PartnerAccessMutationParameters(
                    p_subject_user_id: attempt.partnerUserID,
                    p_active: attempt.active,
                    p_request_id: attempt.requestID
                ))
                .execute()
                .value
            try await verifyOwner(context, expectedOwnerID: expectedOwnerID)
            guard rows.count == 1, rows.first?.user_id == attempt.partnerUserID,
                  rows.first?.active == attempt.active else {
                throw PartnerWorkspaceServiceError.invalidResponse
            }
        } catch let error as PartnerWorkspaceServiceError {
            throw error
        } catch {
            throw PartnerWorkspaceServiceError.unavailable
        }
    }

    static func listBrandOptions(expectedOwnerID: UUID) async throws -> [CosignPartnerBrandOption] {
        let context = try await requestContext(expectedOwnerID: expectedOwnerID)
        do {
            let rows: [CosignPartnerBrandOption] = try await context.requestClient
                .rpc("list_partner_assignable_brand_workspaces")
                .execute()
                .value
            try await verifyOwner(context, expectedOwnerID: expectedOwnerID)
            guard rows.count <= 2_000, Set(rows.map(\.workspace_id)).count == rows.count,
                  rows.allSatisfy({ !$0.display_name.isEmpty && $0.display_name.unicodeScalars.count <= 120 }) else {
                throw PartnerWorkspaceServiceError.invalidResponse
            }
            return rows
        } catch let error as PartnerWorkspaceServiceError {
            throw error
        } catch {
            throw PartnerWorkspaceServiceError.unavailable
        }
    }

    static func listAssignments(
        partnerUserID: UUID, expectedOwnerID: UUID
    ) async throws -> [CosignPartnerBrandAssignment] {
        let context = try await requestContext(expectedOwnerID: expectedOwnerID)
        do {
            let rows: [CosignPartnerBrandAssignment] = try await context.requestClient
                .rpc("list_cosign_partner_brand_assignments", params:
                    PartnerAssignmentListParameters(p_partner_user_id: partnerUserID))
                .execute()
                .value
            try await verifyOwner(context, expectedOwnerID: expectedOwnerID)
            guard rows.count <= 2_000, Set(rows.map(\.assignment_id)).count == rows.count,
                  rows.allSatisfy({ $0.brand_name.unicodeScalars.count <= 120 }) else {
                throw PartnerWorkspaceServiceError.invalidResponse
            }
            return rows
        } catch let error as PartnerWorkspaceServiceError {
            throw error
        } catch {
            throw PartnerWorkspaceServiceError.unavailable
        }
    }

    static func setAssignment(
        _ attempt: PartnerAssignmentMutationAttempt,
        retry: Bool,
        expectedOwnerID: UUID
    ) async throws {
        let context = try await requestContext(expectedOwnerID: expectedOwnerID)
        do {
            if retry, let receipt = try await managementReceipt(
                .assignment, requestID: attempt.requestID, context: context
            ) {
                guard receipt.confirms(attempt) else { throw PartnerWorkspaceServiceError.invalidResponse }
                return
            }
            try Task.checkCancellation()
            let rows: [PartnerAssignmentMutationResult] = try await context.requestClient
                .rpc("set_cosign_partner_brand_assignment", params:
                    PartnerAssignmentMutationParameters(
                        p_partner_user_id: attempt.partnerUserID,
                        p_workspace_id: attempt.workspaceID,
                        p_relationship_kind: attempt.relationshipKind.rawValue,
                        p_active: attempt.active,
                        p_request_id: attempt.requestID
                    ))
                .execute()
                .value
            try await verifyOwner(context, expectedOwnerID: expectedOwnerID)
            guard rows.count == 1, rows.first?.active == attempt.active,
                  (!attempt.active || rows.first?.assignment_id != nil) else {
                throw PartnerWorkspaceServiceError.invalidResponse
            }
        } catch let error as PartnerWorkspaceServiceError {
            throw error
        } catch {
            throw PartnerWorkspaceServiceError.unavailable
        }
    }

    private static func managementReceipt(
        _ operation: PartnerManagementReceiptParameters.Operation,
        requestID: UUID,
        context: RequestContext
    ) async throws -> PartnerManagementReceipt? {
        let receipt: PartnerManagementReceipt?
        do {
            receipt = try await context.requestClient
                .rpc("get_my_partner_management_receipt", params: PartnerManagementReceiptParameters(
                    p_operation: operation, p_request_id: requestID
                ))
                .execute().value
        } catch let error as PostgrestError where error.code == "PGRST202" {
            try await verifyOwner(context, expectedOwnerID: context.ownerID)
            return nil
        }
        try await verifyOwner(context, expectedOwnerID: context.ownerID)
        return receipt
    }

    private static func requestContext(expectedOwnerID: UUID) async throws -> RequestContext {
        do {
            let authClient = try CosignBackend.client
            let session = try await authClient.auth.session
            guard session.user.id == expectedOwnerID else {
                throw PartnerWorkspaceServiceError.ownerChanged
            }
            let context = RequestContext(
                authClient: authClient,
                requestClient: try CosignBackend.client(accessToken: session.accessToken),
                ownerID: session.user.id
            )
            try await verifyOwner(context, expectedOwnerID: expectedOwnerID)
            return context
        } catch let error as PartnerWorkspaceServiceError {
            throw error
        } catch {
            throw PartnerWorkspaceServiceError.unavailable
        }
    }

    private static func verifyOwner(
        _ context: RequestContext, expectedOwnerID: UUID
    ) async throws {
        do {
            guard context.ownerID == expectedOwnerID,
                  context.authClient.auth.currentSession?.user.id == expectedOwnerID else {
                throw PartnerWorkspaceServiceError.ownerChanged
            }
        } catch let error as PartnerWorkspaceServiceError {
            throw error
        } catch {
            throw PartnerWorkspaceServiceError.unavailable
        }
    }
}

enum PartnerWorkspaceAvailability {
    static var enabled: Bool {
        let value = Bundle.main.object(forInfoDictionaryKey: "COSIGN_ENABLE_PARTNER_WORKSPACE")
        return value as? String == "YES" || value as? Bool == true
    }
}

struct PartnerWorkspaceSummaryView: View {
    let appearance: CosignAppearance
    let onSignOutRequested: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.scenePhase) private var scenePhase
    @State private var ownerID: UUID?
    @State private var authSessionSnapshot: StaffSensitiveSessionSnapshot?
    @State private var authSessionGeneration = 0
    @State private var summary: CosignPartnerWorkspaceSummary?
    @State private var isLoading = true
    @State private var errorMessage: String?
    @State private var scopeLookupAvailable = true

    private var dark: Bool { appearance == .dark || (appearance == .system && colorScheme == .dark) }
    private var ink: Color { dark ? CosignTheme.darkInk : CosignTheme.ink }
    private var muted: Color { dark ? CosignTheme.darkMuted : CosignTheme.muted }
    private var surface: Color { dark ? CosignTheme.darkSurface : CosignTheme.softSurface }
    private var border: Color { CosignTheme.controlBorder(isDark: dark) }

    var body: some View {
        ZStack {
            CosignWorkspaceBackground(isDark: dark)
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    header
                    Text("You can view only the Brands and campaign summaries assigned to your Partner account. Private campaign details and payment information stay with Cosign and the account owners.")
                        .font(.subheadline)
                        .foregroundStyle(muted)
                        .fixedSize(horizontal: false, vertical: true)
                    if let errorMessage {
                        statusCard(errorMessage, icon: "exclamationmark.circle")
                    } else if isLoading {
                        ProgressView("Loading assigned summaries…")
                            .tint(CosignTheme.selectionAccent(isDark: dark))
                            .frame(maxWidth: .infinity, minHeight: 100)
                    } else if scenePhase == .active, let summary, ownerID == partnerCurrentUserID() {
                        brandSection(summary.brands)
                        campaignSection(summary.campaigns)
                    }
                }
                .frame(maxWidth: 640, alignment: .leading)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, CosignTheme.mobileContentInset)
                .padding(.top, 22)
                .padding(.bottom, 32)
            }
            .scrollIndicators(.hidden)
            .refreshable { await load() }
        }
        .task(id: scenePhase) { await watchAssignmentScope() }
        .task { await watchAuthChanges() }
        .preferredColorScheme(dark ? .dark : appearance == .light ? .light : nil)
    }

    private var header: some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 12) {
                CosignWordmarkArtwork(isDark: dark, width: 118)
                Text("PARTNER ACCESS")
                    .font(.caption.weight(.bold))
                    .tracking(1.15)
                    .foregroundStyle(CosignTheme.selectionAccent(isDark: dark))
                Text("Assigned summaries")
                    .font(.system(.largeTitle, design: .rounded, weight: .bold))
                    .tracking(-0.5)
                    .foregroundStyle(ink)
                    .accessibilityAddTraits(.isHeader)
            }
            Spacer(minLength: 8)
            Button("Sign out", action: onSignOutRequested)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(CosignTheme.selectionAccent(isDark: dark))
                .frame(minHeight: 44)
                .accessibilityIdentifier("partnerWorkspace.signOut")
        }
    }

    private func brandSection(_ brands: [CosignPartnerBrandSummary]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionHeading("Brands", count: brands.count)
            if brands.isEmpty {
                statusCard("No Brands have been assigned yet.", icon: "building.2")
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(brands.enumerated()), id: \.element.id) { index, brand in
                        HStack(spacing: 12) {
                            Image(systemName: "building.2")
                                .foregroundStyle(CosignTheme.selectionAccent(isDark: dark))
                                .frame(width: 34, height: 34)
                                .background(dark ? CosignTheme.darkSoftSurface : CosignTheme.selectionSurface(isDark: false), in: Circle())
                            VStack(alignment: .leading, spacing: 3) {
                                Text(brand.brand_name).font(.subheadline.weight(.semibold)).foregroundStyle(ink)
                                Text(brand.relationship_kind.title).font(.caption).foregroundStyle(muted)
                            }
                            Spacer(minLength: 0)
                        }
                        .padding(14)
                        if index < brands.count - 1 { Divider().overlay(border).padding(.leading, 58) }
                    }
                }
                .partnerCard(surface: surface, border: border)
            }
        }
    }

    private func campaignSection(_ campaigns: [CosignPartnerCampaignSummary]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionHeading("Campaigns", count: campaigns.count)
            if campaigns.isEmpty {
                statusCard("Assigned Brands don’t have campaign summaries yet.", icon: "rectangle.stack")
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(campaigns.enumerated()), id: \.element.id) { index, campaign in
                        VStack(alignment: .leading, spacing: 6) {
                            HStack(alignment: .firstTextBaseline) {
                                Text(campaign.campaign_title)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(ink)
                                    .fixedSize(horizontal: false, vertical: true)
                                Spacer(minLength: 6)
                                Text(campaign.campaign_state.replacingOccurrences(of: "_", with: " ").capitalized)
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(CosignTheme.selectionAccent(isDark: dark))
                                    .multilineTextAlignment(.trailing)
                            }
                            Text("\(campaign.brand_name) · \(campaign.campaign_kind.replacingOccurrences(of: "_", with: " ").uppercased())")
                                .font(.caption)
                                .foregroundStyle(muted)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(14)
                        if index < campaigns.count - 1 { Divider().overlay(border).padding(.leading, 14) }
                    }
                }
                .partnerCard(surface: surface, border: border)
            }
        }
    }

    private func sectionHeading(_ title: String, count: Int) -> some View {
        HStack {
            Text(title).font(.headline).foregroundStyle(ink).accessibilityAddTraits(.isHeader)
            Spacer()
            Text("\(count)").font(.caption.weight(.semibold)).foregroundStyle(muted)
        }
    }

    private func statusCard(_ message: String, icon: String) -> some View {
        Label(message, systemImage: icon)
            .font(.subheadline)
            .foregroundStyle(muted)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
            .partnerCard(surface: surface, border: border)
    }

    @MainActor
    private func load() async {
        guard scenePhase == .active, !Task.isCancelled else { return }
        guard let activeOwner = partnerCurrentUserID() else {
            authSessionGeneration &+= 1
            ownerID = nil
            summary = nil
            isLoading = false
            errorMessage = "Sign in with an active Partner account to view assigned summaries."
            return
        }
        if ownerID != activeOwner {
            authSessionGeneration &+= 1
            ownerID = activeOwner
            summary = nil
        }
        authSessionGeneration &+= 1
        let requestGeneration = authSessionGeneration
        isLoading = true
        do {
            let loaded = try await PartnerWorkspaceService.loadSummary(expectedOwnerID: activeOwner)
            guard scenePhase == .active, !Task.isCancelled,
                  requestGeneration == authSessionGeneration else { return }
            guard partnerCurrentUserID() == activeOwner else {
                authSessionGeneration &+= 1
                ownerID = nil
                summary = nil
                return
            }
            summary = loaded
            errorMessage = nil
        } catch {
            guard scenePhase == .active, !Task.isCancelled,
                  requestGeneration == authSessionGeneration, partnerCurrentUserID() == activeOwner else {
                return
            }
            summary = nil
            errorMessage = (error as? LocalizedError)?.errorDescription
                ?? PartnerWorkspaceServiceError.unavailable.localizedDescription
        }
        if requestGeneration == authSessionGeneration { isLoading = false }
    }

    @MainActor
    private func watchAssignmentScope() async {
        guard !Task.isCancelled else { return }
        guard scenePhase == .active else {
            authSessionGeneration &+= 1
            summary = nil
            errorMessage = nil
            isLoading = true
            return
        }
        scopeLookupAvailable = true
        await load()
        while !Task.isCancelled && scenePhase == .active {
            do { try await Task.sleep(for: .seconds(scopeLookupAvailable ? 20 : 60)) }
            catch { return }
            if scopeLookupAvailable {
                await revalidateAssignmentScope()
            } else {
                await load()
            }
        }
    }

    @MainActor
    private func revalidateAssignmentScope() async {
        guard scenePhase == .active, !Task.isCancelled, !isLoading else { return }
        guard let activeOwner = ownerID, partnerCurrentUserID() == activeOwner, let summary else {
            await load()
            return
        }
        authSessionGeneration &+= 1
        let requestGeneration = authSessionGeneration
        do {
            if let summaryRevision = summary.revision {
                let currentRevision = try await PartnerWorkspaceService.summaryRevision(expectedOwnerID: activeOwner)
                guard canApplyScope(requestGeneration, ownerID: activeOwner) else { return }
                if currentRevision == summaryRevision { return }
            } else {
                let currentScope = try await PartnerWorkspaceService.assignmentScope(expectedOwnerID: activeOwner)
                guard canApplyScope(requestGeneration, ownerID: activeOwner) else { return }
                if let currentScope, currentScope == summary.assignmentScope { return }
                if currentScope == nil { scopeLookupAvailable = false }
            }
            self.summary = nil
            await load()
        } catch {
            guard canApplyScope(requestGeneration, ownerID: activeOwner) else { return }
            self.summary = nil
            errorMessage = PartnerWorkspaceServiceError.unavailable.localizedDescription
        }
    }

    private func canApplyScope(_ requestGeneration: Int, ownerID: UUID) -> Bool {
        scenePhase == .active && !Task.isCancelled && requestGeneration == authSessionGeneration
            && self.ownerID == ownerID && partnerCurrentUserID() == ownerID
    }

    @MainActor
    private func watchAuthChanges() async {
        guard let client = try? CosignBackend.client else { return }
        for await (event, session) in client.auth.authStateChanges {
            guard !Task.isCancelled else { return }
            let nextSnapshot = StaffSensitiveSessionSnapshot(
                ownerID: session?.user.id,
                accessToken: session?.accessToken
            )
            let shouldInvalidate = StaffSensitiveSessionRefreshPolicy.shouldInvalidatePrivateContent(
                event: event.rawValue,
                previous: authSessionSnapshot,
                next: nextSnapshot
            )
            authSessionSnapshot = nextSnapshot
            guard shouldInvalidate else { continue }

            authSessionGeneration &+= 1
            ownerID = nil
            summary = nil
            errorMessage = nil
            isLoading = true
            await load()
        }
    }
}

private extension View {
    func partnerCard(surface: Color, border: Color) -> some View {
        background(surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(border, lineWidth: 1))
    }
}

struct PartnerAccessManagementView: View {
    let appearance: CosignAppearance

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.scenePhase) private var scenePhase
    @State private var ownerID: UUID?
    @State private var authSessionSnapshot: StaffSensitiveSessionSnapshot?
    @State private var authSessionGeneration = 0
    @State private var partners: [CosignPartnerAccessMember] = []
    @State private var brandOptions: [CosignPartnerBrandOption] = []
    @State private var assignments: [UUID: [CosignPartnerBrandAssignment]] = [:]
    @State private var selectedPartnerID: UUID?
    @State private var selectedWorkspaceID: UUID?
    @State private var relationship: CosignPartnerRelationshipKind = .assigned
    @State private var email = ""
    @State private var candidate: CosignPartnerAccessIdentity?
    @State private var pendingAccessAttempts: [UUID: PartnerAccessMutationAttempt] = [:]
    @State private var pendingAssignmentAttempts: [UUID: [PartnerAssignmentMutationAttempt]] = [:]
    @State private var revokingPartner: CosignPartnerAccessMember?
    @State private var isLoading = true
    @State private var isBusy = false
    @State private var errorMessage: String?
    @State private var notice: String?

    private var dark: Bool { appearance == .dark || (appearance == .system && colorScheme == .dark) }
    private var ink: Color { dark ? CosignTheme.darkInk : CosignTheme.ink }
    private var muted: Color { dark ? CosignTheme.darkMuted : CosignTheme.muted }
    private var surface: Color { dark ? CosignTheme.darkSurface : CosignTheme.softSurface }
    private var border: Color { CosignTheme.controlBorder(isDark: dark) }
    private var accent: Color { CosignTheme.selectionAccent(isDark: dark) }

    var body: some View {
        ZStack {
            CosignWorkspaceBackground(isDark: dark)
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Label("Only an AAL2 staff administrator with Staff access permission can manage Partners. The account must already exist and be email-confirmed. This screen never sends an invitation or email.", systemImage: "lock.shield")
                        .font(.caption)
                        .foregroundStyle(muted)
                        .fixedSize(horizontal: false, vertical: true)
                    if let errorMessage { stateMessage(errorMessage, isError: true) }
                    if scenePhase == .active {
                        if let notice { stateMessage(notice, isError: false) }
                        if ownerID != nil && ownerID == partnerCurrentUserID() {
                            addPartnerCard
                            pendingPartnerMutationsCard
                            partnerList
                        } else if isLoading {
                            ProgressView("Checking Partner management access…")
                                .tint(accent)
                        }
                    }
                }
                .frame(maxWidth: 620, alignment: .leading)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, CosignTheme.mobileContentInset)
                .padding(.top, 16)
                .padding(.bottom, 30)
            }
            .scrollIndicators(.hidden)
            .refreshable { await load() }
        }
        .navigationTitle("Partner access")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { Task { await load() } } label: { Image(systemName: "arrow.clockwise") }
                    .disabled(isLoading || isBusy)
                    .accessibilityLabel("Refresh Partner access")
            }
        }
        .confirmationDialog(
            "Revoke Partner access?",
            isPresented: Binding(
                get: { revokingPartner != nil },
                set: { if !$0 { revokingPartner = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("Revoke access", role: .destructive) {
                if let partner = revokingPartner { Task { await setPartner(partner, active: false) } }
                revokingPartner = nil
            }
            Button("Cancel", role: .cancel) { revokingPartner = nil }
        } message: {
            Text("Their assigned Brand summaries will stop loading immediately.")
        }
        .task(id: scenePhase) { await watchManagementAccess() }
        .task { await watchAuthChanges() }
        .preferredColorScheme(dark ? .dark : appearance == .light ? .light : nil)
    }

    private var addPartnerCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Add an existing account")
                .font(.headline).foregroundStyle(ink).accessibilityAddTraits(.isHeader)
            TextField("Confirmed account email", text: $email)
                .textContentType(.emailAddress)
                .keyboardType(.emailAddress)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .padding(.horizontal, 14)
                .frame(minHeight: 48)
                .background(dark ? CosignTheme.darkCanvas : CosignTheme.canvas,
                            in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 13, style: .continuous).strokeBorder(border, lineWidth: 1))
                .disabled(isBusy)
                .accessibilityLabel("Confirmed account email")
                .onChange(of: email) { _, newValue in
                    guard let candidate else { return }
                    let enteredEmail = newValue.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                    let candidateEmail = candidate.email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                    if enteredEmail != candidateEmail { self.candidate = nil }
                }
            Button(isBusy ? "Checking account…" : "Find account") {
                Task { await findAccount() }
            }
            .font(.subheadline.weight(.semibold))
            .frame(maxWidth: .infinity, minHeight: 44)
            .foregroundStyle(candidate == nil
                ? CosignTheme.primaryActionForeground(isEnabled: true, isDark: dark)
                : accent)
            .background(candidate == nil ? CosignTheme.purple : surface, in: Capsule())
            .overlay(Capsule().strokeBorder(candidate == nil ? Color.clear : border, lineWidth: 1))
            .disabled(isBusy || email.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            .accessibilityIdentifier("partnerAccess.findAccount")
            if let candidate {
                VStack(alignment: .leading, spacing: 10) {
                    Text(candidate.email).font(.subheadline.weight(.semibold)).foregroundStyle(ink).textSelection(.enabled)
                    let savedAttempt = pendingAccessAttempts[candidate.user_id]
                    Button(isBusy ? "Saving…" : accessActionTitle(savedAttempt)) {
                        Task { await setPartner(candidate.user_id, active: savedAttempt?.active ?? true) }
                    }
                    .font(.subheadline.weight(.bold))
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .foregroundStyle(CosignTheme.primaryActionForeground(isEnabled: true, isDark: dark))
                    .background(CosignTheme.purple, in: Capsule())
                    .disabled(isBusy)
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(dark ? CosignTheme.darkSoftSurface : CosignTheme.selectionSurface(isDark: false),
                            in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .partnerCard(surface: surface, border: border)
    }

    private var partnerList: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Partner accounts").font(.headline).foregroundStyle(ink).accessibilityAddTraits(.isHeader)
                Spacer()
                Text("\(partners.count)").font(.caption.weight(.semibold)).foregroundStyle(muted)
            }
            if isLoading && partners.isEmpty {
                ProgressView("Loading Partner access…").tint(accent).frame(maxWidth: .infinity, minHeight: 84)
            } else if partners.isEmpty && errorMessage == nil {
                Text("No Partner accounts have been provisioned.")
                    .font(.subheadline).foregroundStyle(muted).frame(maxWidth: .infinity, alignment: .leading)
                    .padding(15).partnerCard(surface: surface, border: border)
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(partners.enumerated()), id: \.element.id) { index, partner in
                        partnerRow(partner)
                        if index < partners.count - 1 { Divider().overlay(border).padding(.leading, 14) }
                    }
                }
                .partnerCard(surface: surface, border: border)
            }
        }
    }

    private var pendingPartnerMutationsCard: some View {
        let listedPartnerIDs = Set(partners.map(\.user_id))
        let unlistedAttempts = pendingAccessAttempts.values
            .filter {
                !listedPartnerIDs.contains($0.partnerUserID)
                    && candidate?.user_id != $0.partnerUserID
            }
            .sorted { $0.partnerUserID.uuidString < $1.partnerUserID.uuidString }
        return Group {
            if !unlistedAttempts.isEmpty {
                VStack(alignment: .leading, spacing: 12) {
                    Text("Saved Partner changes")
                        .font(.headline).foregroundStyle(ink).accessibilityAddTraits(.isHeader)
                    ForEach(unlistedAttempts, id: \.requestID) { attempt in
                        VStack(alignment: .leading, spacing: 6) {
                            Text(attempt.active ? "Partner grant awaiting confirmation" : "Partner revocation awaiting confirmation")
                                .font(.subheadline.weight(.semibold)).foregroundStyle(ink)
                            Text("Account ID ending \(partnerAttemptIDSuffix(attempt.partnerUserID))")
                                .font(.caption).foregroundStyle(muted)
                            Text("This account isn't in the current Partner list. Retry the original change to confirm its result.")
                                .font(.caption).foregroundStyle(muted).fixedSize(horizontal: false, vertical: true)
                            Button(isBusy ? "Saving…" : accessActionTitle(attempt)) {
                                Task { await setPartner(attempt.partnerUserID, active: attempt.active) }
                            }
                            .font(.caption.weight(.semibold)).foregroundStyle(accent)
                            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                            .contentShape(Rectangle())
                            .disabled(isBusy)
                            .accessibilityLabel(attempt.active
                                ? "Retry saved Partner grant for account ID ending \(partnerAttemptIDSuffix(attempt.partnerUserID))"
                                : "Retry saved Partner revocation for account ID ending \(partnerAttemptIDSuffix(attempt.partnerUserID))")
                            .accessibilityHint("Retries the same saved access change.")
                            .accessibilityIdentifier("partnerAccess.retry.\(attempt.partnerUserID.uuidString)")
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(12)
                        .background(dark ? CosignTheme.darkCanvas : CosignTheme.canvas,
                                    in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .partnerCard(surface: surface, border: border)
            }
        }
    }

    private func partnerRow(_ partner: CosignPartnerAccessMember) -> some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack(alignment: .top, spacing: 10) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(partner.email).font(.subheadline.weight(.semibold)).foregroundStyle(ink)
                        .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                    Text(partner.active ? "Active · \(partner.assigned_brand_count) assigned Brands" : "Revoked")
                        .font(.caption).foregroundStyle(partner.active ? accent : muted)
                }
                Spacer(minLength: 4)
                Button(selectedPartnerID == partner.user_id ? "Done" : "Assignments") {
                    Task { await selectPartner(partner) }
                }
                .font(.caption.weight(.semibold)).frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
                .foregroundStyle(accent)
                .disabled(isBusy)
                .accessibilityLabel("\(selectedPartnerID == partner.user_id ? "Close" : "Manage") assignments for \(partner.email)")
            }
            if selectedPartnerID == partner.user_id { assignmentEditor(partner) }
            if let savedAttempt = pendingAccessAttempts[partner.user_id] {
                VStack(alignment: .leading, spacing: 6) {
                    Text(savedAttempt.active
                        ? "A saved access grant still needs confirmation."
                        : "A saved access revocation still needs confirmation.")
                        .font(.caption).foregroundStyle(muted).fixedSize(horizontal: false, vertical: true)
                    Button(isBusy ? "Saving…" : accessActionTitle(savedAttempt)) {
                        Task { await setPartner(partner.user_id, active: savedAttempt.active) }
                    }
                    .font(.caption.weight(.semibold)).foregroundStyle(accent)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
                    .disabled(isBusy)
                    .accessibilityLabel(savedAttempt.active
                        ? "Retry saved Partner grant for \(partner.email)"
                        : "Retry saved Partner revocation for \(partner.email)")
                    .accessibilityHint("Retries the same saved access change.")
                }
            }
            if partner.active {
                Button("Revoke Partner access", role: .destructive) { revokingPartner = partner }
                    .font(.caption.weight(.semibold))
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
                    .disabled(isBusy || pendingAccessAttempts[partner.user_id] != nil)
                    .accessibilityIdentifier("partnerAccess.revoke.\(partner.user_id.uuidString)")
            } else {
                Button(isBusy ? "Updating…" : "Reactivate Partner") {
                    Task { await setPartner(partner, active: true) }
                }
                .font(.caption.weight(.semibold)).foregroundStyle(accent)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
                .disabled(isBusy || pendingAccessAttempts[partner.user_id] != nil)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
    }

    private func assignmentEditor(_ partner: CosignPartnerAccessMember) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            if assignments[partner.user_id] == nil {
                ProgressView("Loading assignments…").tint(accent)
            } else if assignments[partner.user_id, default: []].isEmpty {
                Text("No Brand assignments yet.").font(.caption).foregroundStyle(muted)
            } else {
                ForEach(assignments[partner.user_id, default: []]) { assignment in
                    HStack(spacing: 8) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(assignment.brand_name).font(.caption.weight(.semibold)).foregroundStyle(ink)
                            Text("\(assignment.relationship_kind.title) · \(assignment.active ? "active" : "revoked")")
                                .font(.caption2).foregroundStyle(muted)
                        }
                        Spacer(minLength: 0)
                        Button(assignment.active ? "Remove" : "Restore") {
                            Task { await setAssignment(partner, workspaceID: assignment.workspace_id,
                                                      kind: assignment.relationship_kind, active: !assignment.active) }
                        }
                        .font(.caption.weight(.semibold)).foregroundStyle(assignment.active ? CosignTheme.errorInk : accent)
                        .frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
                        .disabled(isBusy || !partner.active || hasPendingAssignment(
                            partnerUserID: partner.user_id, workspaceID: assignment.workspace_id
                        ))
                    }
                }
            }
            ForEach(pendingAssignmentAttempts[partner.user_id, default: []], id: \.requestID) { attempt in
                let brandName = assignmentBrandName(attempt.workspaceID)
                VStack(alignment: .leading, spacing: 6) {
                    Text("Saved \(attempt.active ? "assignment" : "removal") for \(brandName) still needs confirmation.")
                        .font(.caption).foregroundStyle(muted).fixedSize(horizontal: false, vertical: true)
                    Button(isBusy ? "Saving…" : attempt.active ? "Retry saved assignment" : "Retry saved removal") {
                        Task {
                            await setAssignment(
                                partner,
                                workspaceID: attempt.workspaceID,
                                kind: attempt.relationshipKind,
                                active: attempt.active
                            )
                        }
                    }
                    .font(.caption.weight(.semibold)).foregroundStyle(accent)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
                    .disabled(isBusy)
                    .accessibilityLabel(attempt.active
                        ? "Retry saved Brand assignment for \(brandName)"
                        : "Retry saved Brand access removal for \(brandName)")
                    .accessibilityHint("Retries the same saved assignment change.")
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(10)
                .background(dark ? CosignTheme.darkSoftSurface : CosignTheme.selectionSurface(isDark: false),
                            in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            if partner.active {
                Picker("Brand", selection: $selectedWorkspaceID) {
                    Text("Choose a Brand").tag(Optional<UUID>.none)
                    ForEach(brandOptions) { option in
                        Text(option.display_name).tag(Optional(option.workspace_id))
                    }
                }
                .disabled(isBusy || brandOptions.isEmpty)
                Picker("Relationship", selection: $relationship) {
                    ForEach(CosignPartnerRelationshipKind.allCases) { kind in
                        Text(kind.title).tag(kind)
                    }
                }
                .pickerStyle(.segmented)
                .disabled(isBusy)
                Button(isBusy ? "Saving…" : "Assign Brand") {
                    guard let selectedWorkspaceID else { return }
                    Task { await setAssignment(partner, workspaceID: selectedWorkspaceID,
                                               kind: relationship, active: true) }
                }
                .font(.caption.weight(.bold)).frame(maxWidth: .infinity, minHeight: 44)
                .foregroundStyle(CosignTheme.primaryActionForeground(isEnabled: true, isDark: dark))
                .background(CosignTheme.purple, in: Capsule())
                .contentShape(Capsule())
                .disabled(isBusy || selectedWorkspaceID == nil || selectedWorkspaceID.map {
                    hasPendingAssignment(partnerUserID: partner.user_id, workspaceID: $0)
                } == true)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(dark ? CosignTheme.darkCanvas : CosignTheme.canvas,
                    in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private func stateMessage(_ text: String, isError: Bool) -> some View {
        Label(text, systemImage: isError ? "exclamationmark.circle" : "checkmark.circle")
            .font(.subheadline)
            .foregroundStyle(isError ? (dark ? CosignTheme.darkErrorInk : CosignTheme.errorInk)
                : (dark ? CosignTheme.darkSuccessInk : CosignTheme.successInk))
            .fixedSize(horizontal: false, vertical: true)
    }

    private func accessActionTitle(_ attempt: PartnerAccessMutationAttempt?) -> String {
        guard let attempt else { return "Grant Partner access" }
        return attempt.active ? "Retry saved grant" : "Retry saved revocation"
    }

    private func partnerAttemptIDSuffix(_ partnerUserID: UUID) -> String {
        String(partnerUserID.uuidString.suffix(8))
    }

    private func hasPendingAssignment(partnerUserID: UUID, workspaceID: UUID) -> Bool {
        pendingAssignmentAttempts[partnerUserID, default: []]
            .contains { $0.workspaceID == workspaceID }
    }

    private func assignmentBrandName(_ workspaceID: UUID) -> String {
        assignments.values.lazy.flatMap { $0 }
            .first { $0.workspace_id == workspaceID }?.brand_name
            ?? brandOptions.first { $0.workspace_id == workspaceID }?.display_name
            ?? "Brand workspace"
    }

    @MainActor
    private func load() async {
        guard scenePhase == .active, !Task.isCancelled, !isBusy else { return }
        guard let activeOwner = partnerCurrentUserID() else {
            clearOwnerData()
            errorMessage = "Sign in with an authorized staff administrator to manage Partner access."
            isLoading = false
            return
        }
        if ownerID != activeOwner { clearOwnerData() }
        authSessionGeneration &+= 1
        let requestGeneration = authSessionGeneration
        isLoading = true
        do {
            async let loadedPartners = PartnerWorkspaceService.listAccess(expectedOwnerID: activeOwner)
            async let loadedBrands = PartnerWorkspaceService.listBrandOptions(expectedOwnerID: activeOwner)
            let refreshedPartners = try await loadedPartners
            let refreshedBrands = try await loadedBrands
            guard requestGeneration == authSessionGeneration, !Task.isCancelled,
                  scenePhase == .active else { return }
            guard partnerCurrentUserID() == activeOwner else { clearOwnerData(); return }
            let savedAttempts = try PartnerMutationAttemptStore.accessAttempts(ownerID: activeOwner)
            pendingAccessAttempts = Dictionary(
                uniqueKeysWithValues: savedAttempts.map { ($0.partnerUserID, $0) }
            )
            partners = refreshedPartners
            brandOptions = refreshedBrands
            ownerID = activeOwner
            errorMessage = nil
        } catch {
            guard requestGeneration == authSessionGeneration, !Task.isCancelled,
                  scenePhase == .active else { return }
            clearOwnerData()
            isLoading = false
            errorMessage = (error as? LocalizedError)?.errorDescription
                ?? PartnerWorkspaceServiceError.unavailable.localizedDescription
        }
        if requestGeneration == authSessionGeneration { isLoading = false }
    }

    @MainActor
    private func findAccount() async {
        guard scenePhase == .active, let ownerID, !isBusy, !isLoading else { return }
        let requestGeneration = authSessionGeneration
        isBusy = true
        errorMessage = nil
        notice = nil
        do {
            let identity = try await PartnerWorkspaceService.findConfirmedIdentity(email: email, expectedOwnerID: ownerID)
            guard requestGeneration == authSessionGeneration else { return }
            guard partnerCurrentUserID() == ownerID else { clearOwnerData(); return }
            candidate = identity
        } catch {
            guard requestGeneration == authSessionGeneration else { return }
            candidate = nil
            errorMessage = (error as? LocalizedError)?.errorDescription
                ?? PartnerWorkspaceServiceError.unavailable.localizedDescription
        }
        if requestGeneration == authSessionGeneration { isBusy = false }
    }

    @MainActor
    private func setPartner(_ partner: CosignPartnerAccessMember, active: Bool) async {
        await setPartner(partner.user_id, active: active)
    }

    @MainActor
    private func setPartner(_ userID: UUID, active: Bool) async {
        guard scenePhase == .active, let ownerID, !isBusy, !isLoading else { return }
        let requestGeneration = authSessionGeneration
        isBusy = true
        errorMessage = nil
        notice = nil
        do {
            let retry = pendingAccessAttempts[userID] != nil
            let attempt = try PartnerMutationAttemptStore.accessAttempt(
                ownerID: ownerID, partnerUserID: userID, active: active
            )
            pendingAccessAttempts[userID] = attempt
            try await PartnerWorkspaceService.setAccess(
                attempt, retry: retry, expectedOwnerID: ownerID
            )
            guard requestGeneration == authSessionGeneration else { return }
            guard partnerCurrentUserID() == ownerID else { clearOwnerData(); return }
            candidate = nil
            email = ""
            notice = active ? "Partner access was granted." : "Partner access and Brand assignments were revoked."
            do {
                try PartnerMutationAttemptStore.clearAccess(
                    ownerID: ownerID, partnerUserID: userID, requestID: attempt.requestID
                )
                pendingAccessAttempts.removeValue(forKey: userID)
                try await reloadManagerLists(ownerID: ownerID)
            } catch {
                guard requestGeneration == authSessionGeneration else { return }
                errorMessage = "The access change was confirmed, but its saved retry or current list couldn't be cleared. Refresh to verify the latest state."
            }
        } catch {
            guard requestGeneration == authSessionGeneration else { return }
            if let attempts = try? PartnerMutationAttemptStore.accessAttempts(ownerID: ownerID) {
                pendingAccessAttempts = Dictionary(
                    uniqueKeysWithValues: attempts.map { ($0.partnerUserID, $0) }
                )
            }
            errorMessage = (error as? LocalizedError)?.errorDescription
                ?? PartnerWorkspaceServiceError.unavailable.localizedDescription
        }
        if requestGeneration == authSessionGeneration { isBusy = false }
    }

    @MainActor
    private func selectPartner(_ partner: CosignPartnerAccessMember) async {
        guard scenePhase == .active, let ownerID, !isBusy, !isLoading else { return }
        guard selectedPartnerID != partner.user_id else {
            selectedPartnerID = nil
            return
        }
        selectedPartnerID = partner.user_id
        assignments[partner.user_id] = nil
        let requestGeneration = authSessionGeneration
        isBusy = true
        defer {
            if requestGeneration == authSessionGeneration { isBusy = false }
        }
        do {
            let rows = try await PartnerWorkspaceService.listAssignments(
                partnerUserID: partner.user_id, expectedOwnerID: ownerID
            )
            guard requestGeneration == authSessionGeneration,
                  partnerCurrentUserID() == ownerID,
                  selectedPartnerID == partner.user_id else { return }
            pendingAssignmentAttempts[partner.user_id] =
                try PartnerMutationAttemptStore.assignmentAttempts(
                    ownerID: ownerID, partnerUserID: partner.user_id
                )
            assignments[partner.user_id] = rows
        } catch {
            guard requestGeneration == authSessionGeneration else { return }
            selectedPartnerID = nil
            errorMessage = (error as? LocalizedError)?.errorDescription
                ?? PartnerWorkspaceServiceError.unavailable.localizedDescription
        }
    }

    @MainActor
    private func setAssignment(
        _ partner: CosignPartnerAccessMember,
        workspaceID: UUID,
        kind: CosignPartnerRelationshipKind,
        active: Bool
    ) async {
        guard scenePhase == .active, let ownerID, !isBusy, !isLoading else { return }
        let requestGeneration = authSessionGeneration
        isBusy = true
        errorMessage = nil
        notice = nil
        do {
            let retry = hasPendingAssignment(partnerUserID: partner.user_id, workspaceID: workspaceID)
            let attempt = try PartnerMutationAttemptStore.assignmentAttempt(
                ownerID: ownerID,
                partnerUserID: partner.user_id,
                workspaceID: workspaceID,
                relationshipKind: kind,
                active: active
            )
            var savedAttempts = pendingAssignmentAttempts[partner.user_id, default: []]
            savedAttempts.removeAll {
                $0.workspaceID == workspaceID && $0.requestID != attempt.requestID
            }
            if !savedAttempts.contains(where: { $0.requestID == attempt.requestID }) {
                savedAttempts.append(attempt)
            }
            pendingAssignmentAttempts[partner.user_id] = savedAttempts
            try await PartnerWorkspaceService.setAssignment(
                attempt, retry: retry, expectedOwnerID: ownerID
            )
            guard requestGeneration == authSessionGeneration else { return }
            guard partnerCurrentUserID() == ownerID else { clearOwnerData(); return }
            notice = active ? "Brand summary assigned." : "Brand summary access removed."
            do {
                try PartnerMutationAttemptStore.clearAssignment(
                    ownerID: ownerID,
                    partnerUserID: partner.user_id,
                    workspaceID: workspaceID,
                    requestID: attempt.requestID
                )
                pendingAssignmentAttempts[partner.user_id, default: []].removeAll {
                    $0.requestID == attempt.requestID
                }
                let refreshedAssignments = try await PartnerWorkspaceService.listAssignments(
                    partnerUserID: partner.user_id, expectedOwnerID: ownerID
                )
                guard requestGeneration == authSessionGeneration,
                      partnerCurrentUserID() == ownerID else { return }
                assignments[partner.user_id] = refreshedAssignments
                pendingAssignmentAttempts[partner.user_id] =
                    try PartnerMutationAttemptStore.assignmentAttempts(
                        ownerID: ownerID, partnerUserID: partner.user_id
                    )
                try await reloadManagerLists(ownerID: ownerID)
            } catch {
                guard requestGeneration == authSessionGeneration else { return }
                errorMessage = "The assignment change was confirmed, but its saved retry or current list couldn't be cleared. Refresh to verify the latest state."
            }
        } catch {
            guard requestGeneration == authSessionGeneration else { return }
            if let attempts = try? PartnerMutationAttemptStore.assignmentAttempts(
                ownerID: ownerID, partnerUserID: partner.user_id
            ) {
                pendingAssignmentAttempts[partner.user_id] = attempts
            }
            errorMessage = (error as? LocalizedError)?.errorDescription
                ?? PartnerWorkspaceServiceError.unavailable.localizedDescription
        }
        if requestGeneration == authSessionGeneration { isBusy = false }
    }

    @MainActor
    private func reloadManagerLists(ownerID: UUID) async throws {
        let requestGeneration = authSessionGeneration
        async let loadedPartners = PartnerWorkspaceService.listAccess(expectedOwnerID: ownerID)
        async let loadedBrands = PartnerWorkspaceService.listBrandOptions(expectedOwnerID: ownerID)
        let refreshedPartners = try await loadedPartners
        let refreshedBrands = try await loadedBrands
        guard requestGeneration == authSessionGeneration else { return }
        guard partnerCurrentUserID() == ownerID else { clearOwnerData(); return }
        let savedAttempts = try PartnerMutationAttemptStore.accessAttempts(ownerID: ownerID)
        pendingAccessAttempts = Dictionary(
            uniqueKeysWithValues: savedAttempts.map { ($0.partnerUserID, $0) }
        )
        partners = refreshedPartners
        brandOptions = refreshedBrands
    }

    @MainActor
    private func watchManagementAccess() async {
        guard !Task.isCancelled else { return }
        guard scenePhase == .active else {
            clearOwnerData()
            isLoading = true
            return
        }
        await load()
        while !Task.isCancelled && scenePhase == .active {
            do { try await Task.sleep(for: .seconds(20)) }
            catch { return }
            guard !isLoading, let ownerID, ownerID == partnerCurrentUserID() else { continue }
            let requestGeneration = authSessionGeneration
            do {
                let available = try await PartnerWorkspaceService.checkManagementAccess(expectedOwnerID: ownerID)
                if !available { return }
            } catch {
                guard scenePhase == .active, !Task.isCancelled, requestGeneration == authSessionGeneration,
                      ownerID == partnerCurrentUserID() else { continue }
                clearOwnerData()
                isLoading = false
                errorMessage = PartnerWorkspaceServiceError.unavailable.localizedDescription
            }
        }
    }

    @MainActor
    private func watchAuthChanges() async {
        guard let client = try? CosignBackend.client else { return }
        for await (event, session) in client.auth.authStateChanges {
            guard !Task.isCancelled else { return }
            let nextSnapshot = StaffSensitiveSessionSnapshot(
                ownerID: session?.user.id,
                accessToken: session?.accessToken
            )
            let shouldInvalidate = StaffSensitiveSessionRefreshPolicy.shouldInvalidatePrivateContent(
                event: event.rawValue,
                previous: authSessionSnapshot,
                next: nextSnapshot
            )
            authSessionSnapshot = nextSnapshot
            guard shouldInvalidate else { continue }

            clearOwnerData()
            errorMessage = nil
            await load()
        }
    }

    @MainActor
    private func clearOwnerData() {
        authSessionGeneration &+= 1
        isBusy = false
        ownerID = nil
        partners = []
        brandOptions = []
        assignments = [:]
        selectedPartnerID = nil
        selectedWorkspaceID = nil
        revokingPartner = nil
        notice = nil
        candidate = nil
        email = ""
        pendingAccessAttempts = [:]
        pendingAssignmentAttempts = [:]
    }
}

private func partnerCurrentUserID() -> UUID? {
    guard let client = try? CosignBackend.client else { return nil }
    return client.auth.currentSession?.user.id
}
