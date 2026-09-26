import Foundation
import Supabase

enum SupportTicketCategory: String, CaseIterable, Codable, Identifiable {
    case account
    case technical
    case campaign
    case dealPayment = "deal_payment"
    case other

    var id: String { rawValue }
    var title: String {
        switch self {
        case .account: "Account access"
        case .technical: "Technical issue"
        case .campaign: "Campaign"
        case .dealPayment: "Deal or payment"
        case .other: "Other"
        }
    }
}

enum SupportTicketStatus: String, Decodable {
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

struct SupportTicket: Decodable, Identifiable {
    let ticket_id: UUID
    let category: SupportTicketCategory
    let subject: String
    let status: SupportTicketStatus
    let version: Int
    let created_at: String
    let updated_at: String

    var id: UUID { ticket_id }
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
}

struct SupportTicketMessageCursor {
    let createdAt: String
    let messageID: UUID
}

struct SupportTicketMessagePage {
    let items: [SupportTicketMessage]
    let hasMore: Bool
    let nextCursor: SupportTicketMessageCursor?
}

struct SupportTicketCreateAttempt: Codable, Equatable {
    let requestID: UUID
    let category: SupportTicketCategory
    let subject: String
    let body: String
    let clientVersion: String
}

struct SupportTicketReplyAttempt: Codable, Equatable {
    let ticketID: UUID
    let expectedVersion: Int
    let requestID: UUID
    let body: String
}

struct SupportTicketMutationResult: Decodable {
    let status: SupportTicketStatus
    let version: Int
    let updated_at: String
}

struct SupportTicketCreateResult: Decodable {
    let ticket_id: UUID
    let status: SupportTicketStatus
    let version: Int
    let created_at: String
}

enum SupportTicketServiceError: Error, Equatable {
    case invalidInput
    case invalidResult
    case conflict
    case unavailable
    case retryable

    var userMessage: String {
        switch self {
        case .invalidInput: "Check the support details and try again."
        case .invalidResult, .retryable: "Cosign could not confirm that action. Retry the same submission to check its status."
        case .conflict: "This case changed in another session. Refresh it before replying."
        case .unavailable: "Support is unavailable to this account."
        }
    }

    var shouldDiscardAttempt: Bool {
        switch self {
        case .invalidInput, .conflict, .unavailable: true
        case .invalidResult, .retryable: false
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

private struct SupportTicketPageParameters: Encodable {
    let p_before_at: String?
    let p_before_id: UUID?
    let p_limit: Int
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

enum SupportTicketsService {
    static func create(_ attempt: SupportTicketCreateAttempt) async throws -> SupportTicketCreateResult {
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
            let rows: [SupportTicketCreateResult] = try await CosignBackend.client
                .rpc("create_support_ticket", params: SupportCreateParameters(
                    p_request_id: attempt.requestID,
                    p_category: attempt.category.rawValue,
                    p_subject: subject,
                    p_message: body,
                    p_client_version: clientVersion
                ))
                .execute()
                .value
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

    static func listMine(before cursor: SupportTicketCursor? = nil) async throws -> SupportTicketPage {
        if let cursor, !validTimestamp(cursor.updatedAt) {
            throw SupportTicketServiceError.invalidInput
        }
        do {
            let rows: [SupportTicket] = try await CosignBackend.client
                .rpc("list_my_support_tickets", params: SupportTicketPageParameters(
                    p_before_at: cursor?.updatedAt,
                    p_before_id: cursor?.ticketID,
                    p_limit: 26
                ))
                .execute()
                .value
            guard rows.count <= 26, Set(rows.map(\.ticket_id)).count == rows.count,
                  rows.allSatisfy(validTicket) else {
                throw SupportTicketServiceError.invalidResult
            }
            let items = Array(rows.prefix(25))
            let next = rows.count > 25 ? items.last.map {
                SupportTicketCursor(updatedAt: $0.updated_at, ticketID: $0.ticket_id)
            } : nil
            return SupportTicketPage(items: items, hasMore: rows.count > 25, nextCursor: next)
        } catch let error as SupportTicketServiceError {
            throw error
        } catch {
            throw SupportTicketServiceError.mapped(error)
        }
    }

    static func messages(
        ticketID: UUID, before cursor: SupportTicketMessageCursor? = nil
    ) async throws -> SupportTicketMessagePage {
        if let cursor, !validTimestamp(cursor.createdAt) {
            throw SupportTicketServiceError.invalidInput
        }
        do {
            let rows: [SupportTicketMessage] = try await CosignBackend.client
                .rpc("list_support_ticket_messages", params: SupportMessagePageParameters(
                    p_ticket_id: ticketID,
                    p_before_at: cursor?.createdAt,
                    p_before_id: cursor?.messageID,
                    p_limit: 26
                ))
                .execute()
                .value
            guard rows.count <= 26,
                  Set(rows.map(\.message_id)).count == rows.count,
                  rows.allSatisfy({ !$0.body.isEmpty && $0.body.unicodeScalars.count <= 4000
                    && validTimestamp($0.created_at) }) else {
                throw SupportTicketServiceError.invalidResult
            }
            let descendingItems = Array(rows.prefix(25))
            let next = rows.count > 25 ? descendingItems.last.map {
                SupportTicketMessageCursor(createdAt: $0.created_at, messageID: $0.message_id)
            } : nil
            return SupportTicketMessagePage(
                items: Array(descendingItems.reversed()), hasMore: rows.count > 25, nextCursor: next
            )
        } catch let error as SupportTicketServiceError {
            throw error
        } catch {
            throw SupportTicketServiceError.mapped(error)
        }
    }

    static func reply(_ attempt: SupportTicketReplyAttempt) async throws -> SupportTicketMutationResult {
        let body = attempt.body.trimmingCharacters(in: .whitespacesAndNewlines)
        guard body == attempt.body, !body.isEmpty, body.unicodeScalars.count <= 4000,
              attempt.expectedVersion > 0 else {
            throw SupportTicketServiceError.invalidInput
        }
        do {
            let rows: [SupportTicketMutationResult] = try await CosignBackend.client
                .rpc("reply_to_support_ticket", params: SupportReplyParameters(
                    p_ticket_id: attempt.ticketID,
                    p_expected_version: attempt.expectedVersion,
                    p_message: body,
                    p_request_id: attempt.requestID
                ))
                .execute()
                .value
            guard rows.count == 1, let row = rows.first,
                  row.version > attempt.expectedVersion, validTimestamp(row.updated_at) else {
                throw SupportTicketServiceError.invalidResult
            }
            return row
        } catch let error as SupportTicketServiceError {
            throw error
        } catch {
            throw SupportTicketServiceError.mapped(error)
        }
    }

    private static func validTicket(_ ticket: SupportTicket) -> Bool {
        ticket.version >= 1 && ticket.subject.unicodeScalars.count >= 5
            && ticket.subject.unicodeScalars.count <= 140
            && validTimestamp(ticket.created_at) && validTimestamp(ticket.updated_at)
    }

    private static func validTimestamp(_ value: String) -> Bool {
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return fractional.date(from: value) != nil ||
            ISO8601DateFormatter().date(from: value) != nil
    }
}

enum SupportTicketsAvailability {
    static var previewReady: Bool {
        enabled("COSIGN_ENABLE_SUPPORT_TICKETS_PREVIEW")
            && enabled("COSIGN_ENABLE_EMAIL_AUTH_PREVIEW")
    }

    static var clientVersion: String {
        let info = Bundle.main.infoDictionary ?? [:]
        let shortVersion = info["CFBundleShortVersionString"] as? String ?? "iOS"
        let build = info["CFBundleVersion"] as? String ?? "preview"
        let value = "\(shortVersion) (\(build))"
        return String(value.prefix(64))
    }

    private static func enabled(_ key: String) -> Bool {
        let value = Bundle.main.object(forInfoDictionaryKey: key)
        return value as? String == "YES" || value as? Bool == true
    }
}
