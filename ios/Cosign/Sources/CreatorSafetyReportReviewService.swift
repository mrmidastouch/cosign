import Foundation
import Supabase

private struct CreatorSafetyReportPageParameters: Encodable {
    let p_state: String
    let p_before_at: String?
    let p_before_id: UUID?
    let p_limit: Int
}

private struct CreatorSafetyReportTransitionParameters: Encodable {
    let p_report_id: UUID
    let p_expected_version: Int
    let p_next_state: String
    let p_request_id: UUID
}

private struct CreatorSafetyReportContentParameters: Encodable {
    let p_report_ids: [UUID]
}

private struct CreatorSafetyReportEvidenceParameters: Encodable {
    let p_report_id: UUID
}

enum CreatorSafetyReportReviewAvailability {
    static var previewReady: Bool {
        !CosignBackend.isProduction &&
            Bundle.main.object(forInfoDictionaryKey: "COSIGN_ENABLE_CREATOR_SAFETY_REPORTS_PREVIEW") as? String == "YES"
    }

    static var releaseReady: Bool {
        CosignBackend.isProduction && CosignBackend.staffWorkspaceSwitchEnabled &&
            (CosignBackend.creatorCommunityEnabled(.friends) || CosignBackend.publicContentReportingEnabled)
    }

    static var ready: Bool { releaseReady || previewReady }
}

enum CreatorSafetyReportReviewService {
    private struct RequestContext {
        let authClient: SupabaseClient
        let requestClient: SupabaseClient
        let ownerID: UUID
        let sessionSnapshot: StaffSensitiveSessionSnapshot
        let sessionIdentity: EmailRecoverySessionPolicy.Identity
    }

    static func list(
        filter: CreatorSafetyReportFilter,
        before cursor: CreatorSafetyReportCursor? = nil,
        expectedOwnerID: UUID
    ) async throws -> CreatorSafetyReportPage {
        if let cursor, !CreatorSafetyReportReviewPolicy.validTimestamp(cursor.createdAt) {
            throw CreatorSafetyReportReviewError.invalidInput
        }
        do {
            let context = try await requestContext(expectedOwnerID: expectedOwnerID)
            try await verifyActiveOwner(context)
            let rows: [CreatorSafetyReport] = try await context.requestClient
                .rpc("list_creator_safety_reports", params: CreatorSafetyReportPageParameters(
                    p_state: filter.rawValue,
                    p_before_at: cursor?.createdAt,
                    p_before_id: cursor?.reportID,
                    p_limit: 26
                ))
                .execute()
                .value
            try await verifyActiveOwner(context)
            let page = try CreatorSafetyReportReviewPolicy.page(rows: rows, cursor: cursor)
            guard !page.reports.isEmpty else { return page }
            let content: [CreatorSafetyReportContent]
            do {
                content = try await context.requestClient
                    .rpc("list_safety_report_content", params: CreatorSafetyReportContentParameters(
                        p_report_ids: page.reports.map(\.id)
                    ))
                    .execute()
                    .value
            } catch let error as PostgrestError where error.code == "PGRST202" {
                try await verifyActiveOwner(context)
                return page
            }
            try await verifyActiveOwner(context)
            return try CreatorSafetyReportReviewPolicy.attachContent(content, to: page)
        } catch let error as CreatorSafetyReportReviewError {
            throw error
        } catch {
            throw mapped(error)
        }
    }

    static func evidence(
        for content: CreatorSafetyReportContent, expectedOwnerID: UUID
    ) async throws -> CreatorSafetyReportEvidence? {
        guard content.isValid else {
            throw CreatorSafetyReportReviewError.invalidInput
        }
        do {
            let context = try await requestContext(expectedOwnerID: expectedOwnerID)
            guard context.sessionSnapshot.assuranceLevel == "aal2" else {
                throw CreatorSafetyReportReviewError.unavailable
            }
            try await verifyActiveOwner(context)
            let parameters = CreatorSafetyReportEvidenceParameters(p_report_id: content.report_id)
            if content.content_kind == .profile {
                let rows: [CreatorSafetyReportProfileEvidence]
                do {
                    rows = try await context.requestClient
                        .rpc("get_staff_safety_report_profile_evidence", params: parameters)
                        .execute()
                        .value
                } catch let error as PostgrestError where error.code == "PGRST202" {
                    try await verifyActiveOwner(context)
                    return nil
                }
                try await verifyActiveOwner(context)
                return try CreatorSafetyReportReviewPolicy.profileEvidence(rows, for: content).map(
                    CreatorSafetyReportEvidence.profile
                )
            }
            if content.content_kind.isMessage {
                let rows: [CreatorSafetyReportMessageEvidence] = try await context.requestClient
                    .rpc("get_staff_safety_report_message_evidence", params: parameters)
                    .execute()
                    .value
                try await verifyActiveOwner(context)
                return try CreatorSafetyReportReviewPolicy.messageEvidence(rows, for: content).map(
                    CreatorSafetyReportEvidence.message
                )
            }
            let rows: [CreatorSafetyReportCampaignEvidence] = try await context.requestClient
                .rpc("get_staff_safety_report_campaign_evidence", params: parameters)
                .execute()
                .value
            try await verifyActiveOwner(context)
            return try CreatorSafetyReportReviewPolicy.campaignEvidence(rows, for: content).map(
                CreatorSafetyReportEvidence.campaign
            )
        } catch {
            throw mapped(error)
        }
    }

    static func transition(
        _ attempt: CreatorSafetyReportTransitionAttempt,
        expectedOwnerID: UUID
    ) async throws -> CreatorSafetyReportTransitionResult {
        guard CreatorSafetyReportReviewPolicy.validTransition(attempt) else {
            throw CreatorSafetyReportReviewError.invalidInput
        }
        do {
            let context = try await requestContext(expectedOwnerID: expectedOwnerID)
            try await verifyActiveOwner(context)
            let rows: [CreatorSafetyReportTransitionResult] = try await context.requestClient
                .rpc("transition_creator_safety_report", params: CreatorSafetyReportTransitionParameters(
                    p_report_id: attempt.reportID,
                    p_expected_version: attempt.expectedVersion,
                    p_next_state: attempt.nextState.rawValue,
                    p_request_id: attempt.requestID
                ))
                .execute()
                .value
            try await verifyActiveOwner(context)
            guard rows.count == 1, let row = rows.first,
                  CreatorSafetyReportReviewPolicy.validTransitionResult(row, for: attempt) else {
                throw CreatorSafetyReportReviewError.invalidResult
            }
            return row
        } catch let error as CreatorSafetyReportReviewError {
            throw error
        } catch {
            throw mapped(error)
        }
    }

    private static func mapped(_ error: Error) -> CreatorSafetyReportReviewError {
        if let error = error as? CreatorSafetyReportReviewError { return error }
        guard let error = error as? PostgrestError else { return .retryable }
        return switch error.code {
        case "22023": .invalidInput
        case "40001": .conflict
        case "42501": .unavailable
        default: .retryable
        }
    }

    private static func requestContext(expectedOwnerID: UUID) async throws -> RequestContext {
        let authClient = try CosignBackend.client
        let session = try await authClient.auth.session
        let identity = EmailAuthService.recoveryIdentity(session)
        guard !session.accessToken.isEmpty, session.user.id == expectedOwnerID, identity.sessionID != nil else {
            throw CreatorSafetyReportReviewError.actorChanged
        }
        return RequestContext(
            authClient: authClient,
            requestClient: try CosignBackend.client(accessToken: session.accessToken),
            ownerID: session.user.id,
            sessionSnapshot: StaffSensitiveSessionSnapshot(ownerID: session.user.id, accessToken: session.accessToken),
            sessionIdentity: identity
        )
    }

    private static func verifyActiveOwner(_ context: RequestContext) async throws {
        guard let session = context.authClient.auth.currentSession,
              session.user.id == context.ownerID,
              EmailAuthService.recoveryIdentity(session) == context.sessionIdentity,
              StaffSensitiveSessionSnapshot(ownerID: session.user.id, accessToken: session.accessToken)
                == context.sessionSnapshot else {
            throw CreatorSafetyReportReviewError.actorChanged
        }
    }
}
