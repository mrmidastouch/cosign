import Foundation
import Supabase

enum SupportTicketCategory: String, CaseIterable, Codable, Identifiable {
    case account
    case technical
    case campaign
    case dealPayment = "deal_payment"
    case moderationAppeal = "moderation_appeal"
    case other

    var id: String { rawValue }
    var title: String {
        switch self {
        case .account: "Account access"
        case .technical: "Technical issue"
        case .campaign: "Campaign"
        case .dealPayment: "Deal or payment"
        case .moderationAppeal: "Moderation appeal"
        case .other: "Other"
        }
    }
}

enum SupportTicketStatus: String, Codable {
    case open
    case awaitingSupport = "awaiting_support"
    case awaitingUser = "awaiting_user"
    case resolved

    var title: String {
        switch self {
        case .open: "Open"
        case .awaitingSupport: "Waiting for Cosign"
        case .awaitingUser: "Waiting for you"
        case .resolved: "Resolved"
        }
    }
}

enum SupportTicketMutationVersionPolicy {
    static func canAdvance(expectedVersion: Int) -> Bool {
        expectedVersion > 0 && expectedVersion < Int(Int32.max)
    }

    static func advancesExactlyOnce(expectedVersion: Int, returnedVersion: Int) -> Bool {
        canAdvance(expectedVersion: expectedVersion)
            && returnedVersion == expectedVersion + 1
    }
}

enum SupportTicketReplyResultPolicy {
    static func accepts(status: SupportTicketStatus, returnedVersion: Int, expectedVersion: Int) -> Bool {
        status != .resolved && SupportTicketMutationVersionPolicy.advancesExactlyOnce(
            expectedVersion: expectedVersion,
            returnedVersion: returnedVersion
        )
    }
}

enum SupportTicketTransitionResultPolicy {
    static func accepts(
        status: SupportTicketStatus,
        expectedStatus: SupportTicketStatus,
        returnedVersion: Int,
        expectedVersion: Int
    ) -> Bool {
        (expectedStatus == .awaitingUser || expectedStatus == .resolved)
            && status == expectedStatus
            && SupportTicketMutationVersionPolicy.advancesExactlyOnce(
                expectedVersion: expectedVersion,
                returnedVersion: returnedVersion
            )
    }
}

enum SupportTicketOwnerReviewResultPolicy {
    static func accepts(
        state: SupportTicketOwnerReviewState,
        expectedState: SupportTicketOwnerReviewState,
        returnedVersion: Int,
        expectedVersion: Int
    ) -> Bool {
        guard state == expectedState,
              expectedVersion > 0,
              expectedVersion <= Int(Int32.max) else {
            return false
        }

        switch expectedState {
        case .requested:
            return returnedVersion == expectedVersion
                || SupportTicketMutationVersionPolicy.advancesExactlyOnce(
                    expectedVersion: expectedVersion,
                    returnedVersion: returnedVersion
                )
        case .reviewed:
            return SupportTicketMutationVersionPolicy.advancesExactlyOnce(
                expectedVersion: expectedVersion,
                returnedVersion: returnedVersion
            )
        case .none:
            return false
        }
    }
}

enum SupportTicketOwnerReviewAttemptPolicy {
    static func accepts(nextState: SupportTicketOwnerReviewState, expectedVersion: Int) -> Bool {
        guard expectedVersion > 0, expectedVersion <= Int(Int32.max) else { return false }
        switch nextState {
        case .requested:
            return true
        case .reviewed:
            return SupportTicketMutationVersionPolicy.canAdvance(expectedVersion: expectedVersion)
        case .none:
            return false
        }
    }
}

enum SupportTicketOwnerReviewState: String, Codable, Equatable {
    case none
    case requested
    case reviewed
}

struct SupportTicket: Decodable, Identifiable {
    let ticket_id: UUID
    let category: SupportTicketCategory
    let subject: String
    let status: SupportTicketStatus
    let version: Int
    let created_at: String
    let updated_at: String
    let requester_handle: String?
    let client_version: String?
    let owner_review_state: SupportTicketOwnerReviewState

    var id: UUID { ticket_id }

    init(
        ticket_id: UUID,
        category: SupportTicketCategory,
        subject: String,
        status: SupportTicketStatus,
        version: Int,
        created_at: String,
        updated_at: String,
        requester_handle: String? = nil,
        client_version: String? = nil,
        owner_review_state: SupportTicketOwnerReviewState = .none
    ) {
        self.ticket_id = ticket_id
        self.category = category
        self.subject = subject
        self.status = status
        self.version = version
        self.created_at = created_at
        self.updated_at = updated_at
        self.requester_handle = requester_handle
        self.client_version = client_version
        self.owner_review_state = owner_review_state
    }

    private enum CodingKeys: String, CodingKey {
        case ticket_id, category, subject, status, version, created_at, updated_at
        case requester_handle, client_version, owner_review_state
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        ticket_id = try values.decode(UUID.self, forKey: .ticket_id)
        category = try values.decode(SupportTicketCategory.self, forKey: .category)
        subject = try values.decode(String.self, forKey: .subject)
        status = try values.decode(SupportTicketStatus.self, forKey: .status)
        version = try values.decode(Int.self, forKey: .version)
        created_at = try values.decode(String.self, forKey: .created_at)
        updated_at = try values.decode(String.self, forKey: .updated_at)
        requester_handle = try values.decodeIfPresent(String.self, forKey: .requester_handle)
        client_version = try values.decodeIfPresent(String.self, forKey: .client_version)
        owner_review_state = try values.decodeIfPresent(
            SupportTicketOwnerReviewState.self, forKey: .owner_review_state
        ) ?? .none
    }
}

struct SupportTicketCursor {
    let updatedAt: String
    let ticketID: UUID
}

struct SupportTicketPage {
    let items: [SupportTicket]
    let hasMore: Bool
    let nextCursor: SupportTicketCursor?
}

enum SupportTicketQueueFilter: String, CaseIterable, Identifiable, Hashable {
    case open
    case awaitingSupport = "awaiting_support"
    case awaitingUser = "awaiting_user"
    case resolved
    case all

    var id: String { rawValue }
    var title: String {
        switch self {
        case .open: "Open"
        case .awaitingSupport: "Waiting for support"
        case .awaitingUser: "Waiting for requester"
        case .resolved: "Resolved"
        case .all: "All cases"
        }
    }
}

enum SupportTicketMessageRole: String, Decodable {
    case requester
    case staff
}

struct SupportTicketMessage: Decodable, Identifiable {
    let message_id: UUID
    let author_role: SupportTicketMessageRole
    let body: String
    let created_at: String

    var id: UUID { message_id }
    var pageCursor: SupportTicketMessageCursor {
        SupportTicketMessageCursor(createdAt: created_at, messageID: message_id)
    }
}

struct SupportTicketMessageCursor: Equatable {
    let createdAt: String
    let messageID: UUID
}

struct SupportTicketMessagePage {
    let items: [SupportTicketMessage]
    let hasMore: Bool
    let nextCursor: SupportTicketMessageCursor?
}

enum SupportTicketConversationHistoryPolicy {
    static func timestamp(_ value: String) -> Date? {
        (try? Date.ISO8601FormatStyle(includingFractionalSeconds: true).parse(value))
            ?? (try? Date.ISO8601FormatStyle().parse(value))
    }

    private static func isOlder(_ lhs: SupportTicketMessageCursor, than rhs: SupportTicketMessageCursor) throws -> Bool {
        guard let lhsDate = timestamp(lhs.createdAt), let rhsDate = timestamp(rhs.createdAt) else {
            throw SupportTicketServiceError.invalidResult
        }
        return lhsDate != rhsDate ? lhsDate < rhsDate : lhs.messageID.uuidString < rhs.messageID.uuidString
    }

    @MainActor static func refreshedSnapshot(
        through oldest: SupportTicketMessageCursor?,
        fetchPage: @MainActor (SupportTicketMessageCursor?) async throws -> SupportTicketMessagePage
    ) async throws -> SupportTicketMessagePage {
        try Task.checkCancellation()
        let latest = try await fetchPage(nil)
        var pages = [latest.items]
        var cursor = latest.nextCursor
        var seen = Set(latest.items.map(\.id))

        while let oldest, let before = cursor, try isOlder(oldest, than: before) {
            try Task.checkCancellation()
            let earlier = try await fetchPage(before)
            guard earlier.nextCursor != before,
                  earlier.items.allSatisfy({ seen.insert($0.id).inserted }) else {
                throw SupportTicketServiceError.invalidResult
            }
            let retained = try earlier.items.drop(while: { try isOlder($0.pageCursor, than: oldest) })
            if retained.count < earlier.items.count {
                cursor = retained.first?.pageCursor ?? before
                pages.append(Array(retained))
                break
            }
            cursor = earlier.nextCursor
            pages.append(earlier.items)
        }
        try Task.checkCancellation()
        return SupportTicketMessagePage(
            items: pages.reversed().flatMap { $0 }, hasMore: cursor != nil, nextCursor: cursor
        )
    }
}

enum SupportTicketComposeMode: String, Codable, Equatable {
    case contact
    case bugReport

    // Older pending requests did not persist their entry point. Bug reports
    // have always used this generated prefix and the technical category.
    static func legacy(category: SupportTicketCategory, subject: String) -> Self {
        category == .technical && subject.hasPrefix("Bug: ") ? .bugReport : .contact
    }
}

struct SupportTicketCreateAttempt: Codable, Equatable {
    let requestID: UUID
    let category: SupportTicketCategory
    let subject: String
    let body: String
    let clientVersion: String
    let composeMode: SupportTicketComposeMode
    let attachmentRequestID: UUID?

    private enum CodingKeys: String, CodingKey {
        case requestID, category, subject, body, clientVersion, composeMode, attachmentRequestID
    }

    init(
        requestID: UUID,
        category: SupportTicketCategory,
        subject: String,
        body: String,
        clientVersion: String,
        composeMode: SupportTicketComposeMode = .contact,
        attachmentRequestID: UUID? = nil
    ) {
        self.requestID = requestID
        self.category = category
        self.subject = subject
        self.body = body
        self.clientVersion = clientVersion
        self.composeMode = composeMode
        self.attachmentRequestID = attachmentRequestID
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        requestID = try values.decode(UUID.self, forKey: .requestID)
        category = try values.decode(SupportTicketCategory.self, forKey: .category)
        subject = try values.decode(String.self, forKey: .subject)
        body = try values.decode(String.self, forKey: .body)
        clientVersion = try values.decode(String.self, forKey: .clientVersion)
        composeMode = try values.decodeIfPresent(SupportTicketComposeMode.self, forKey: .composeMode)
            ?? SupportTicketComposeMode.legacy(category: category, subject: subject)
        attachmentRequestID = try values.decodeIfPresent(UUID.self, forKey: .attachmentRequestID)
    }
}

struct SupportTicketReplyAttempt: Codable, Equatable {
    let ticketID: UUID
    let expectedVersion: Int
    let requestID: UUID
    let body: String
}

struct SupportTicketTransitionAttempt: Codable, Equatable {
    let ticketID: UUID
    let expectedVersion: Int
    let nextStatus: SupportTicketStatus
    let requestID: UUID
}

struct SupportTicketOwnerReviewAttempt: Codable, Equatable {
    let ticketID: UUID
    let expectedVersion: Int
    let nextState: SupportTicketOwnerReviewState
    let requestID: UUID
}

struct SupportTicketMutationResult: Decodable {
    let status: SupportTicketStatus
    let owner_review_state: SupportTicketOwnerReviewState?
    let version: Int
    let updated_at: String
}

private struct SupportTicketOwnerReviewStateRow: Decodable {
    let ticket_id: UUID
    let owner_review_state: SupportTicketOwnerReviewState
    let version: Int
    let updated_at: String
}

struct SupportTicketCreateResult: Decodable {
    let ticket_id: UUID
    let status: SupportTicketStatus
    let version: Int
    let created_at: String
}

struct SupportTicketAttachmentPreview: Identifiable {
    let attachment_id: UUID
    let url: URL
    let uploaded_at: String

    var id: UUID { attachment_id }
}

private struct SupportTicketAttachmentIntent: Decodable {
    let attachment_id: UUID
    let bucket_id: String
    let object_name: String
}

private struct SupportTicketAttachmentRow: Decodable {
    let attachment_id: UUID
    let bucket_id: String
    let object_name: String
    let content_type: String
    let byte_count: Int
    let uploaded_at: String
}

private struct SupportTicketAttachmentRegistrationResult: Decodable {
    let attachment_id: UUID
    let bucket_id: String
    let object_name: String
    let content_type: String
    let uploaded_at: String
}

enum SupportTicketServiceError: Error, Equatable {
    case invalidInput
    case invalidResult
    case conflict
    case unavailable
    case signedInAccountChanged
    case retryable

    var userMessage: String {
        switch self {
        case .invalidInput: "Check the support details and try again."
        case .invalidResult, .retryable: "Cosign could not confirm that action. Retry the same submission to check its status."
        case .conflict: "This case changed while you were viewing it. Refresh it before replying."
        case .unavailable: "Support isn’t available for this account."
        case .signedInAccountChanged: "Your signed-in account changed. Refresh support before trying again."
        }
    }

    var shouldDiscardAttempt: Bool {
        switch self {
        case .invalidInput, .conflict, .unavailable: true
        case .invalidResult, .signedInAccountChanged, .retryable: false
        }
    }

    static func mapped(_ error: Error) -> Self {
        guard let error = error as? PostgrestError else { return .retryable }
        return switch error.code {
        case "22023", "23505": .invalidInput
        case "40001": .conflict
        case "42501": .unavailable
        default: .retryable
        }
    }
}

private struct SupportCreateParameters: Encodable {
    let p_request_id: UUID
    let p_category: String
    let p_subject: String
    let p_message: String
    let p_client_version: String
}

private struct SupportTicketAttachmentIntentParameters: Encodable {
    let p_ticket_id: UUID
    let p_request_id: UUID
    let p_content_type: String
    let p_expected_bytes: Int
    let p_consent: Bool
}

private struct SupportTicketAttachmentRegisterParameters: Encodable {
    let p_attachment_id: UUID
    let p_request_id: UUID
}

private struct SupportTicketAttachmentListParameters: Encodable {
    let p_ticket_id: UUID
}

private struct SupportTicketPageParameters: Encodable {
    let p_before_at: String?
    let p_before_id: UUID?
    let p_limit: Int
}

private struct SupportTicketLookupParameters: Encodable {
    let p_ticket_id: UUID
}

private struct StaffSupportTicketPageParameters: Encodable {
    let p_status: String
    let p_before_at: String?
    let p_before_id: UUID?
    let p_limit: Int
}

private struct StaffSupportTicketScopeParameters: Encodable {
    let p_ticket_ids: [UUID]
}

struct StaffSupportTicketScope: Decodable {
    let ticket_ids: [UUID]
    let can_manage_assignments: Bool
}

private struct SupportMessagePageParameters: Encodable {
    let p_ticket_id: UUID
    let p_before_at: String?
    let p_before_id: UUID?
    let p_limit: Int
}

private struct SupportReplyParameters: Encodable {
    let p_ticket_id: UUID
    let p_expected_version: Int
    let p_message: String
    let p_request_id: UUID
}

private struct SupportTransitionParameters: Encodable {
    let p_ticket_id: UUID
    let p_expected_version: Int
    let p_next_status: String
    let p_request_id: UUID
}

private struct SupportOwnerReviewParameters: Encodable {
    let p_ticket_id: UUID
    let p_expected_version: Int
    let p_next_state: String
    let p_request_id: UUID
}

private struct SupportOwnerReviewListParameters: Encodable {
    let p_ticket_ids: [UUID]
}

enum SupportTicketsService {
    private static let attachmentBucketID = "private-support-attachments"
    private static let maxAttachmentBytes = 2 * 1024 * 1024

    private struct OwnerRequestContext {
        let authClient: SupabaseClient
        let requestClient: SupabaseClient
        let ownerID: UUID
    }

    private struct PageKey {
        let date: Date
        let id: UUID
    }

    static func create(
        _ attempt: SupportTicketCreateAttempt, expectedOwnerID: UUID
    ) async throws -> SupportTicketCreateResult {
        let subject = attempt.subject.trimmingCharacters(in: .whitespacesAndNewlines)
        let body = attempt.body.trimmingCharacters(in: .whitespacesAndNewlines)
        let clientVersion = attempt.clientVersion.trimmingCharacters(in: .whitespacesAndNewlines)
        guard subject == attempt.subject, body == attempt.body,
              subject.unicodeScalars.count >= 5, subject.unicodeScalars.count <= 140,
              body.unicodeScalars.count >= 10, body.unicodeScalars.count <= 4000,
              !clientVersion.isEmpty, clientVersion.unicodeScalars.count <= 64 else {
            throw SupportTicketServiceError.invalidInput
        }
        do {
            let context = try await ownerRequestContext(expectedOwnerID: expectedOwnerID)
            let rows: [SupportTicketCreateResult] = try await context.requestClient
                .rpc("create_support_ticket", params: SupportCreateParameters(
                    p_request_id: attempt.requestID,
                    p_category: attempt.category.rawValue,
                    p_subject: subject,
                    p_message: body,
                    p_client_version: clientVersion
                ))
                .execute()
                .value
            try verifyOwner(context, expectedOwnerID: expectedOwnerID)
            guard rows.count == 1, let row = rows.first,
                  row.version >= 1, validTimestamp(row.created_at) else {
                throw SupportTicketServiceError.invalidResult
            }
            return row
        } catch let error as SupportTicketServiceError {
            throw error
        } catch {
            throw SupportTicketServiceError.mapped(error)
        }
    }

    static func supportAttachmentsAvailable(expectedOwnerID: UUID) async throws -> Bool {
        do {
            let context = try await ownerRequestContext(expectedOwnerID: expectedOwnerID)
            let available: Bool = try await context.requestClient
                .rpc("support_ticket_attachments_available")
                .execute()
                .value
            try verifyOwner(context, expectedOwnerID: expectedOwnerID)
            return available
        } catch let error as SupportTicketServiceError {
            throw error
        } catch {
            throw SupportTicketServiceError.mapped(error)
        }
    }

    static func attachScreenshot(
        _ data: Data,
        ticketID: UUID,
        requestID: UUID,
        consented: Bool,
        expectedOwnerID: UUID
    ) async throws {
        guard consented, (1...maxAttachmentBytes).contains(data.count) else {
            throw SupportTicketServiceError.invalidInput
        }
        do {
            let context = try await ownerRequestContext(expectedOwnerID: expectedOwnerID)
            let intents: [SupportTicketAttachmentIntent] = try await context.requestClient
                .rpc("create_support_ticket_attachment_intent", params: SupportTicketAttachmentIntentParameters(
                    p_ticket_id: ticketID,
                    p_request_id: requestID,
                    p_content_type: "image/jpeg",
                    p_expected_bytes: data.count,
                    p_consent: true
                ))
                .execute()
                .value
            try verifyOwner(context, expectedOwnerID: expectedOwnerID)
            guard intents.count == 1, let intent = intents.first,
                  intent.bucket_id == attachmentBucketID,
                  intent.object_name == "\(ticketID.uuidString.lowercased())/\(requestID.uuidString.lowercased()).jpg" else {
                throw SupportTicketServiceError.invalidResult
            }

            do {
                let uploaded = try await context.requestClient.storage
                    .from(attachmentBucketID)
                    .upload(intent.object_name, data: data, options: FileOptions(
                        contentType: "image/jpeg", upsert: false
                    ))
                try verifyOwner(context, expectedOwnerID: expectedOwnerID)
                guard uploaded.fullPath == "\(attachmentBucketID)/\(intent.object_name)" else {
                    throw SupportTicketServiceError.invalidResult
                }
            } catch {
                let uploadError = error
                // An upload can commit while its response is lost. Registration
                // confirms that exact immutable object before an exact retry.
                do {
                    try await registerAttachment(
                        attachmentID: intent.attachment_id,
                        requestID: requestID,
                        context: context,
                        expectedOwnerID: expectedOwnerID
                    )
                    return
                } catch {
                    throw uploadError
                }
            }
            try await registerAttachment(
                attachmentID: intent.attachment_id,
                requestID: requestID,
                context: context,
                expectedOwnerID: expectedOwnerID
            )
        } catch let error as SupportTicketServiceError {
            throw error
        } catch {
            throw SupportTicketServiceError.mapped(error)
        }
    }

    private static func registerAttachment(
        attachmentID: UUID,
        requestID: UUID,
        context: OwnerRequestContext,
        expectedOwnerID: UUID
    ) async throws {
        let rows: [SupportTicketAttachmentRegistrationResult] = try await context.requestClient
            .rpc("register_support_ticket_attachment", params: SupportTicketAttachmentRegisterParameters(
                p_attachment_id: attachmentID,
                p_request_id: requestID
            ))
            .execute()
            .value
        try verifyOwner(context, expectedOwnerID: expectedOwnerID)
        guard rows.count == 1, let row = rows.first,
              row.attachment_id == attachmentID,
              row.bucket_id == attachmentBucketID,
              row.content_type == "image/jpeg",
              row.object_name.hasSuffix("/\(requestID.uuidString.lowercased()).jpg"),
              validTimestamp(row.uploaded_at) else {
            throw SupportTicketServiceError.invalidResult
        }
    }

    static func listAttachments(
        ticketID: UUID, expectedOwnerID: UUID
    ) async throws -> [SupportTicketAttachmentPreview] {
        do {
            let context = try await ownerRequestContext(expectedOwnerID: expectedOwnerID)
            let rows = try await attachmentRows(ticketID: ticketID, context: context)
            var previews: [SupportTicketAttachmentPreview] = []
            for row in rows {
                let url = try await context.requestClient.storage
                    .from(attachmentBucketID)
                    .createSignedURL(path: row.object_name, expiresIn: 300)
                try verifyOwner(context, expectedOwnerID: expectedOwnerID)
                previews.append(SupportTicketAttachmentPreview(
                    attachment_id: row.attachment_id, url: url, uploaded_at: row.uploaded_at
                ))
            }
            return previews
        } catch let error as SupportTicketServiceError {
            throw error
        } catch {
            throw mapCaseFailure(error)
        }
    }

    static func staffScreenshot(
        ticketID: UUID, identity: EmailRecoverySessionPolicy.Identity
    ) async throws -> Data? {
        let authClient = try CosignBackend.client
        let session = try await authClient.auth.session
        try verifyStaffScreenshotSession(identity, authClient: authClient)
        guard EmailAuthService.recoveryIdentity(session) == identity,
              StaffSupportVerificationPolicy.isElevated(session) else {
            throw SupportTicketServiceError.signedInAccountChanged
        }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.urlCache = nil
        let downloadSession = URLSession(configuration: configuration)
        defer { downloadSession.invalidateAndCancel() }
        let requestClient = try CosignBackend.client(accessToken: session.accessToken, session: downloadSession)
        let context = OwnerRequestContext(authClient: authClient, requestClient: requestClient, ownerID: identity.ownerID)
        do {
            let rows = try await attachmentRows(ticketID: ticketID, context: context)
            try verifyStaffScreenshotSession(identity, authClient: authClient)
            guard let row = rows.first else { return nil }
            let data = try await requestClient.storage.from(attachmentBucketID).download(path: row.object_name)
            try verifyStaffScreenshotSession(identity, authClient: authClient)
            guard data.count == row.byte_count, data.starts(with: [0xFF, 0xD8, 0xFF]) else {
                throw SupportTicketServiceError.invalidResult
            }
            return data
        } catch let error as SupportTicketServiceError {
            throw error
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw mapCaseFailure(error)
        }
    }

    private static func attachmentRows(
        ticketID: UUID, context: OwnerRequestContext
    ) async throws -> [SupportTicketAttachmentRow] {
        let rows: [SupportTicketAttachmentRow] = try await context.requestClient
            .rpc("list_support_ticket_attachments", params: SupportTicketAttachmentListParameters(p_ticket_id: ticketID))
            .execute()
            .value
        try verifyOwner(context, expectedOwnerID: context.ownerID)
        guard rows.count <= 1, rows.allSatisfy({ row in
            let parts = row.object_name.split(separator: "/", omittingEmptySubsequences: false)
            return row.bucket_id == attachmentBucketID && row.content_type == "image/jpeg"
                && (1...maxAttachmentBytes).contains(row.byte_count)
                && parts.count == 2 && parts[0] == ticketID.uuidString.lowercased()
                && parts[1].hasSuffix(".jpg") && UUID(uuidString: String(parts[1].dropLast(4))) != nil
                && validTimestamp(row.uploaded_at)
        }) else { throw SupportTicketServiceError.invalidResult }
        return rows
    }

    private static func verifyStaffScreenshotSession(
        _ identity: EmailRecoverySessionPolicy.Identity, authClient: SupabaseClient
    ) throws {
        try Task.checkCancellation()
        guard identity.sessionID != nil, let session = authClient.auth.currentSession,
              EmailAuthService.recoveryIdentity(session) == identity,
              StaffSupportVerificationPolicy.isElevated(session) else {
            throw SupportTicketServiceError.signedInAccountChanged
        }
    }

    static func mine(ticketID: UUID, expectedOwnerID: UUID) async throws -> SupportTicket? {
        do {
            let context = try await ownerRequestContext(expectedOwnerID: expectedOwnerID)
            let rows: [SupportTicket]
            do {
                rows = try await context.requestClient
                    .rpc("get_my_support_ticket", params: SupportTicketLookupParameters(p_ticket_id: ticketID))
                    .execute().value
            } catch let error as PostgrestError where error.code == "PGRST202" {
                // Older Staging schemas still expose the authorized history RPC.
                try verifyOwner(context, expectedOwnerID: expectedOwnerID)
                return try await findInHistory(ticketID: ticketID, expectedOwnerID: expectedOwnerID)
            }
            try verifyOwner(context, expectedOwnerID: expectedOwnerID)
            guard rows.count <= 1, rows.allSatisfy({
                $0.ticket_id == ticketID && validTicket($0)
                    && $0.requester_handle == nil && $0.client_version == nil
            }) else {
                throw SupportTicketServiceError.invalidResult
            }
            return try await attachOwnerReviewStates(rows, context: context).first
        } catch let error as SupportTicketServiceError {
            throw error
        } catch {
            throw mapCaseFailure(error)
        }
    }

    private static func findInHistory(ticketID: UUID, expectedOwnerID: UUID) async throws -> SupportTicket? {
        var cursor: SupportTicketCursor?
        repeat {
            try Task.checkCancellation()
            let page = try await listMine(expectedOwnerID: expectedOwnerID, before: cursor)
            if let ticket = page.items.first(where: { $0.ticket_id == ticketID }) {
                return ticket
            }
            cursor = page.nextCursor
        } while cursor != nil
        return nil
    }

    static func listMine(
        expectedOwnerID: UUID, before cursor: SupportTicketCursor? = nil
    ) async throws -> SupportTicketPage {
        if let cursor, !validTimestamp(cursor.updatedAt) {
            throw SupportTicketServiceError.invalidInput
        }
        do {
            let context = try await ownerRequestContext(expectedOwnerID: expectedOwnerID)
            let rows: [SupportTicket] = try await context.requestClient
                .rpc("list_my_support_tickets", params: SupportTicketPageParameters(
                    p_before_at: cursor?.updatedAt,
                    p_before_id: cursor?.ticketID,
                    p_limit: 26
                ))
                .execute()
                .value
            try verifyOwner(context, expectedOwnerID: expectedOwnerID)
            let keys = rows.compactMap { pageKey(timestamp: $0.updated_at, id: $0.ticket_id) }
            let boundary = cursor.flatMap { pageKey(timestamp: $0.updatedAt, id: $0.ticketID) }
            guard rows.count <= 26, Set(rows.map(\.ticket_id)).count == rows.count,
                  keys.count == rows.count, isNewestFirst(keys),
                  boundary.map({ boundary in keys.allSatisfy { isNewer(boundary, than: $0) } }) ?? true,
                  rows.allSatisfy(validTicket) else {
                throw SupportTicketServiceError.invalidResult
            }
            let items = Array(rows.prefix(25))
            let currentItems = try await attachOwnerReviewStates(items, context: context)
            let next = rows.count > 25 ? items.last.map {
                SupportTicketCursor(updatedAt: $0.updated_at, ticketID: $0.ticket_id)
            } : nil
            return SupportTicketPage(items: currentItems, hasMore: rows.count > 25, nextCursor: next)
        } catch let error as SupportTicketServiceError {
            throw error
        } catch {
            throw mapCaseFailure(error)
        }
    }

    static func listForStaff(
        status: SupportTicketQueueFilter, expectedOwnerID: UUID,
        before cursor: SupportTicketCursor? = nil
    ) async throws -> SupportTicketPage {
        if let cursor, !validTimestamp(cursor.updatedAt) {
            throw SupportTicketServiceError.invalidInput
        }
        do {
            let context = try await ownerRequestContext(expectedOwnerID: expectedOwnerID)
            let rows: [SupportTicket] = try await context.requestClient
                .rpc("list_support_tickets", params: StaffSupportTicketPageParameters(
                    p_status: status.rawValue,
                    p_before_at: cursor?.updatedAt,
                    p_before_id: cursor?.ticketID,
                    p_limit: 26
                ))
                .execute()
                .value
            try verifyOwner(context, expectedOwnerID: expectedOwnerID)
            let keys = rows.compactMap { pageKey(timestamp: $0.updated_at, id: $0.ticket_id) }
            let boundary = cursor.flatMap { pageKey(timestamp: $0.updatedAt, id: $0.ticketID) }
            guard rows.count <= 26, Set(rows.map(\.ticket_id)).count == rows.count,
                  keys.count == rows.count, isNewestFirst(keys),
                  boundary.map({ boundary in keys.allSatisfy { isNewer(boundary, than: $0) } }) ?? true,
                  rows.allSatisfy(validStaffTicket) else {
                throw SupportTicketServiceError.invalidResult
            }
            let items = Array(rows.prefix(25))
            let currentItems = try await attachOwnerReviewStates(items, context: context)
            let next = rows.count > 25 ? items.last.map {
                SupportTicketCursor(updatedAt: $0.updated_at, ticketID: $0.ticket_id)
            } : nil
            return SupportTicketPage(items: currentItems, hasMore: rows.count > 25, nextCursor: next)
        } catch let error as SupportTicketServiceError {
            throw error
        } catch {
            throw SupportTicketServiceError.mapped(error)
        }
    }

    static func currentStaffTicketScope(
        ticketIDs: Set<UUID>, expectedOwnerID: UUID
    ) async throws -> StaffSupportTicketScope? {
        let requestedIDs = Array(ticketIDs)
        let batchLimit = 100
        do {
            let context = try await ownerRequestContext(expectedOwnerID: expectedOwnerID)
            var allowedIDs: Set<UUID> = []
            var canManageAssignments: Bool?
            for start in stride(from: 0, to: requestedIDs.count, by: batchLimit) {
                try Task.checkCancellation()
                let end = min(start + batchLimit, requestedIDs.count)
                let batch = Array(requestedIDs[start..<end])
                let scope: StaffSupportTicketScope = try await context.requestClient
                    .rpc("get_my_staff_support_ticket_scope", params: StaffSupportTicketScopeParameters(
                        p_ticket_ids: batch
                    ))
                    .execute()
                    .value
                try verifyOwner(context, expectedOwnerID: expectedOwnerID)
                let allowed = Set(scope.ticket_ids)
                guard allowed.count == scope.ticket_ids.count, allowed.isSubset(of: batch),
                      canManageAssignments == nil || canManageAssignments == scope.can_manage_assignments else {
                    throw SupportTicketServiceError.invalidResult
                }
                allowedIDs.formUnion(allowed)
                canManageAssignments = scope.can_manage_assignments
            }
            return StaffSupportTicketScope(
                ticket_ids: Array(allowedIDs), can_manage_assignments: canManageAssignments ?? false
            )
        } catch let error as PostgrestError where error.code == "PGRST202" {
            return nil
        } catch let error as SupportTicketServiceError {
            throw error
        } catch {
            throw SupportTicketServiceError.mapped(error)
        }
    }

    static func messages(
        ticketID: UUID, expectedOwnerID: UUID,
        before cursor: SupportTicketMessageCursor? = nil
    ) async throws -> SupportTicketMessagePage {
        if let cursor, !validTimestamp(cursor.createdAt) {
            throw SupportTicketServiceError.invalidInput
        }
        do {
            let context = try await ownerRequestContext(expectedOwnerID: expectedOwnerID)
            let rows: [SupportTicketMessage] = try await context.requestClient
                .rpc("list_support_ticket_messages", params: SupportMessagePageParameters(
                    p_ticket_id: ticketID,
                    p_before_at: cursor?.createdAt,
                    p_before_id: cursor?.messageID,
                    p_limit: 26
                ))
                .execute()
                .value
            try verifyOwner(context, expectedOwnerID: expectedOwnerID)
            let keys = rows.compactMap { pageKey(timestamp: $0.created_at, id: $0.message_id) }
            let boundary = cursor.flatMap { pageKey(timestamp: $0.createdAt, id: $0.messageID) }
            guard rows.count <= 26,
                  Set(rows.map(\.message_id)).count == rows.count,
                  keys.count == rows.count, isNewestFirst(keys),
                  boundary.map({ boundary in keys.allSatisfy { isNewer(boundary, than: $0) } }) ?? true,
                  rows.allSatisfy({ !$0.body.isEmpty && $0.body.unicodeScalars.count <= 4000
                    && validTimestamp($0.created_at) }) else {
                throw SupportTicketServiceError.invalidResult
            }
            let descendingItems = Array(rows.prefix(25))
            let next = rows.count > 25 ? descendingItems.last?.pageCursor : nil
            return SupportTicketMessagePage(
                items: Array(descendingItems.reversed()), hasMore: rows.count > 25, nextCursor: next
            )
        } catch let error as SupportTicketServiceError {
            throw error
        } catch {
            throw mapCaseFailure(error)
        }
    }

    static func reply(
        _ attempt: SupportTicketReplyAttempt, expectedOwnerID: UUID
    ) async throws -> SupportTicketMutationResult {
        let body = attempt.body.trimmingCharacters(in: .whitespacesAndNewlines)
        guard body == attempt.body, !body.isEmpty, body.unicodeScalars.count <= 4000,
              SupportTicketMutationVersionPolicy.canAdvance(expectedVersion: attempt.expectedVersion) else {
            throw SupportTicketServiceError.invalidInput
        }
        do {
            let context = try await ownerRequestContext(expectedOwnerID: expectedOwnerID)
            let rows: [SupportTicketMutationResult] = try await context.requestClient
                .rpc("reply_to_support_ticket", params: SupportReplyParameters(
                    p_ticket_id: attempt.ticketID,
                    p_expected_version: attempt.expectedVersion,
                    p_message: body,
                    p_request_id: attempt.requestID
                ))
                .execute()
                .value
            try verifyOwner(context, expectedOwnerID: expectedOwnerID)
            guard rows.count == 1, let row = rows.first,
                  SupportTicketReplyResultPolicy.accepts(
                    status: row.status,
                    returnedVersion: row.version,
                    expectedVersion: attempt.expectedVersion
                  ),
                  validTimestamp(row.updated_at) else {
                throw SupportTicketServiceError.invalidResult
            }
            return row
        } catch let error as SupportTicketServiceError {
            throw error
        } catch {
            throw mapCaseFailure(error)
        }
    }

    static func transition(
        _ attempt: SupportTicketTransitionAttempt, expectedOwnerID: UUID
    ) async throws -> SupportTicketMutationResult {
        guard SupportTicketMutationVersionPolicy.canAdvance(expectedVersion: attempt.expectedVersion),
              attempt.nextStatus == .awaitingUser || attempt.nextStatus == .resolved else {
            throw SupportTicketServiceError.invalidInput
        }
        do {
            let context = try await ownerRequestContext(expectedOwnerID: expectedOwnerID)
            let rows: [SupportTicketMutationResult] = try await context.requestClient
                .rpc("transition_support_ticket", params: SupportTransitionParameters(
                    p_ticket_id: attempt.ticketID,
                    p_expected_version: attempt.expectedVersion,
                    p_next_status: attempt.nextStatus.rawValue,
                    p_request_id: attempt.requestID
                ))
                .execute()
                .value
            try verifyOwner(context, expectedOwnerID: expectedOwnerID)
            guard rows.count == 1, let row = rows.first,
                  SupportTicketTransitionResultPolicy.accepts(
                    status: row.status,
                    expectedStatus: attempt.nextStatus,
                    returnedVersion: row.version,
                    expectedVersion: attempt.expectedVersion
                  ),
                  validTimestamp(row.updated_at) else {
                throw SupportTicketServiceError.invalidResult
            }
            return row
        } catch let error as SupportTicketServiceError {
            throw error
        } catch {
            throw SupportTicketServiceError.mapped(error)
        }
    }

    static func transitionOwnerReview(
        _ attempt: SupportTicketOwnerReviewAttempt, expectedOwnerID: UUID
    ) async throws -> SupportTicketMutationResult {
        guard SupportTicketOwnerReviewAttemptPolicy.accepts(
            nextState: attempt.nextState,
            expectedVersion: attempt.expectedVersion
        ) else {
            throw SupportTicketServiceError.invalidInput
        }
        do {
            let context = try await ownerRequestContext(expectedOwnerID: expectedOwnerID)
            let rows: [SupportTicketMutationResult] = try await context.requestClient
                .rpc("transition_support_ticket_owner_review", params: SupportOwnerReviewParameters(
                    p_ticket_id: attempt.ticketID,
                    p_expected_version: attempt.expectedVersion,
                    p_next_state: attempt.nextState.rawValue,
                    p_request_id: attempt.requestID
                ))
                .execute()
                .value
            try verifyOwner(context, expectedOwnerID: expectedOwnerID)
            guard rows.count == 1, let row = rows.first,
                  let state = row.owner_review_state,
                  SupportTicketOwnerReviewResultPolicy.accepts(
                    state: state,
                    expectedState: attempt.nextState,
                    returnedVersion: row.version,
                    expectedVersion: attempt.expectedVersion
                  ),
                  validTimestamp(row.updated_at) else {
                throw SupportTicketServiceError.invalidResult
            }
            return row
        } catch let error as SupportTicketServiceError {
            throw error
        } catch {
            throw SupportTicketServiceError.mapped(error)
        }
    }

    private static func attachOwnerReviewStates(
        _ tickets: [SupportTicket], context: OwnerRequestContext
    ) async throws -> [SupportTicket] {
        guard !tickets.isEmpty else { return [] }
        let rows: [SupportTicketOwnerReviewStateRow] = try await context.requestClient
            .rpc("list_support_ticket_owner_review_states", params: SupportOwnerReviewListParameters(
                p_ticket_ids: tickets.map(\.ticket_id)
            ))
            .execute()
            .value
        try verifyOwner(context, expectedOwnerID: context.ownerID)
        guard rows.count == tickets.count,
              Set(rows.map(\.ticket_id)).count == rows.count,
              Set(rows.map(\.ticket_id)) == Set(tickets.map(\.ticket_id)) else {
            throw SupportTicketServiceError.invalidResult
        }
        let byID = Dictionary(uniqueKeysWithValues: rows.map { ($0.ticket_id, $0) })
        return try tickets.map { ticket in
            guard let row = byID[ticket.ticket_id], row.version == ticket.version,
                  validTimestamp(row.updated_at),
                  pageDate(row.updated_at) == pageDate(ticket.updated_at) else {
                throw SupportTicketServiceError.conflict
            }
            return SupportTicket(
                ticket_id: ticket.ticket_id,
                category: ticket.category,
                subject: ticket.subject,
                status: ticket.status,
                version: ticket.version,
                created_at: ticket.created_at,
                updated_at: ticket.updated_at,
                requester_handle: ticket.requester_handle,
                client_version: ticket.client_version,
                owner_review_state: row.owner_review_state
            )
        }
    }

    private static func ownerRequestContext(
        expectedOwnerID: UUID
    ) async throws -> OwnerRequestContext {
        let authClient = try CosignBackend.client
        let session = try await authClient.auth.session
        guard session.user.id == expectedOwnerID else {
            throw SupportTicketServiceError.signedInAccountChanged
        }
        let requestClient = try CosignBackend.client(accessToken: session.accessToken)
        let context = OwnerRequestContext(
            authClient: authClient, requestClient: requestClient, ownerID: session.user.id
        )
        try verifyOwner(context, expectedOwnerID: expectedOwnerID)
        return context
    }

    private static func verifyOwner(
        _ context: OwnerRequestContext, expectedOwnerID: UUID
    ) throws {
        guard context.ownerID == expectedOwnerID,
              context.authClient.auth.currentSession?.user.id == expectedOwnerID else {
            throw SupportTicketServiceError.signedInAccountChanged
        }
    }

    private static func validTicket(_ ticket: SupportTicket) -> Bool {
        ticket.version >= 1 && ticket.subject.unicodeScalars.count >= 5
            && ticket.subject.unicodeScalars.count <= 140
            && validTimestamp(ticket.created_at) && validTimestamp(ticket.updated_at)
    }

    private static func validStaffTicket(_ ticket: SupportTicket) -> Bool {
        guard validTicket(ticket),
              let clientVersion = ticket.client_version,
              !clientVersion.isEmpty, clientVersion.unicodeScalars.count <= 64 else {
            return false
        }
        if let handle = ticket.requester_handle {
            return handle.range(of: "^[A-Za-z0-9_]{1,40}$", options: .regularExpression) != nil
        }
        return true
    }

    private static func validTimestamp(_ value: String) -> Bool {
        pageDate(value) != nil
    }

    private static func mapCaseFailure(_ error: Error) -> SupportTicketServiceError {
        if let auth = error as? AuthError,
           [.sessionNotFound, .sessionExpired, .refreshTokenNotFound].contains(auth.errorCode) {
            return .unavailable
        }
        if let error = error as? PostgrestError {
            if let code = error.code, ["28000", "PGRST301", "PGRST302", "PGRST303"].contains(code) {
                return .unavailable
            }
            if error.code == "42501" {
                return ["support_ticket_unavailable", "support_ticket_auth_required", "support_attachment_auth_required"]
                    .contains(error.message) ? .unavailable : .retryable
            }
        }
        return SupportTicketServiceError.mapped(error)
    }

    private static func pageKey(timestamp: String, id: UUID) -> PageKey? {
        guard let date = pageDate(timestamp) else { return nil }
        return PageKey(date: date, id: id)
    }

    private static func pageDate(_ value: String) -> Date? {
        SupportTicketConversationHistoryPolicy.timestamp(value)
    }

    private static func isNewestFirst(_ keys: [PageKey]) -> Bool {
        zip(keys, keys.dropFirst()).allSatisfy { pair in
            isNewer(pair.0, than: pair.1)
        }
    }

    private static func isNewer(_ lhs: PageKey, than rhs: PageKey) -> Bool {
        if lhs.date != rhs.date { return lhs.date > rhs.date }
        return lhs.id.uuidString.lowercased() > rhs.id.uuidString.lowercased()
    }
}

enum SupportTicketsAvailability {
    static var ready: Bool {
        isAvailable(
            info: Bundle.main.infoDictionary ?? [:],
            productionAuthAvailable: CosignBackend.productionAuthAvailable
        )
    }

    static var previewReady: Bool {
        previewEnabled(info: Bundle.main.infoDictionary ?? [:])
    }

    static func isAvailable(info: [String: Any], productionAuthAvailable: Bool) -> Bool {
        if info["COSIGN_BACKEND_ENVIRONMENT"] as? String == "production" {
            return productionAuthAvailable && info["COSIGN_ENABLE_SUPPORT_TICKETS"] as? String == "YES"
        }
        return previewEnabled(info: info)
    }

    static var clientVersion: String {
        let info = Bundle.main.infoDictionary ?? [:]
        let shortVersion = info["CFBundleShortVersionString"] as? String ?? "iOS"
        let build = info["CFBundleVersion"] as? String ?? "preview"
        let value = "\(shortVersion) (\(build))"
        return String(value.prefix(64))
    }

    private static func previewEnabled(info: [String: Any]) -> Bool {
        guard let environment = info["COSIGN_BACKEND_ENVIRONMENT"] as? String,
              environment == "staging" || environment == "development" else { return false }
        let value = info["COSIGN_ENABLE_SUPPORT_TICKETS_PREVIEW"]
        return value as? String == "YES" || value as? Bool == true
    }
}
