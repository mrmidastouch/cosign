import Foundation

enum CreatorSafetyReportState: String, Codable, CaseIterable, Identifiable {
    case open
    case reviewing
    case resolved

    var id: String { rawValue }
    var title: String {
        switch self {
        case .open: "Open"
        case .reviewing: "In review"
        case .resolved: "Resolved"
        }
    }
}

enum CreatorSafetyReportFilter: String, CaseIterable, Identifiable {
    case open
    case reviewing
    case resolved
    case all

    var id: String { rawValue }
    var title: String {
        switch self {
        case .open: "Open"
        case .reviewing: "In review"
        case .resolved: "Resolved"
        case .all: "All reports"
        }
    }
}

struct CreatorSafetyReport: Decodable, Identifiable {
    private enum CodingKeys: String, CodingKey {
        case report_id, reporter_handle, target_handle, category, details, state, version, created_at
    }

    let report_id: UUID
    let reporter_handle: String?
    let target_handle: String?
    let category: String
    let details: String
    let state: CreatorSafetyReportState
    let version: Int
    let created_at: String
    // Only the separately authorized and audited content lookup supplies this reference.
    var content: CreatorSafetyReportContent?

    var id: UUID { report_id }

    var categoryTitle: String {
        switch category {
        case "harassment": "Harassment"
        case "spam": "Spam"
        case "impersonation": "Impersonation"
        case "unsafe_content": "Unsafe content"
        case "other": "Other"
        default: category
        }
    }

    func updating(state: CreatorSafetyReportState, version: Int) -> Self {
        Self(report_id: report_id, reporter_handle: reporter_handle, target_handle: target_handle,
             category: category, details: details, state: state, version: version, created_at: created_at,
             content: content)
    }
}

struct CreatorSafetyReportContent: Decodable, Equatable {
    enum Kind: String, Decodable {
        case profile, campaign
        case dealMessage = "deal_message"
        case campaignMessage = "campaign_message"
        case friendMessage = "friend_message"

        var title: String {
            switch self {
            case .profile: "Profile reference"
            case .campaign: "Campaign reference"
            case .dealMessage: "Deal message reference"
            case .campaignMessage: "Campaign Room message reference"
            case .friendMessage: "Friend message reference"
            }
        }

        var contextTitle: String {
            switch self {
            case .dealMessage: "Deal reference"
            case .campaignMessage: "Campaign reference"
            default: "Conversation reference"
            }
        }

        var isMessage: Bool {
            switch self {
            case .dealMessage, .campaignMessage, .friendMessage: true
            case .profile, .campaign: false
            }
        }

        var evidencePresentation: (title: String, action: String, identifier: String) {
            switch self {
            case .profile: ("Current public profile", "Read current profile", "profileEvidence")
            case .campaign: ("Reported brief", "Read reported brief", "campaignEvidence")
            case .friendMessage, .dealMessage, .campaignMessage:
                ("Reported message", "Read reported message", "messageEvidence")
            }
        }
    }

    let report_id: UUID
    let content_kind: Kind
    let content_id: UUID
    let context_id: UUID?
    let content_version: Int?

    var isValid: Bool {
        switch content_kind {
        case .profile: context_id == nil && content_version == nil
        case .campaign: context_id == nil && (content_version ?? 0) > 0
        case .dealMessage, .campaignMessage, .friendMessage:
            context_id != nil && content_version == nil
        }
    }
}

struct CreatorSafetyReportProfileEvidence: Decodable, Equatable {
    enum Kind: String, Decodable {
        case creator, brand

        var title: String { self == .creator ? "Creator" : "Brand" }
    }

    let report_id: UUID
    let profile_id: UUID
    let profile_kind: Kind
    let display_name: String
    let handle: String
    let bio: String?
    let updated_since_report: Bool
}

struct CreatorSafetyReportCampaignEvidence: Decodable, Equatable {
    let report_id: UUID
    let campaign_id: UUID
    let published_version: Int
    let title: String
    let brief: String
}

struct CreatorSafetyReportMessageEvidence: Decodable, Equatable {
    let report_id: UUID
    let content_kind: CreatorSafetyReportContent.Kind
    let content_id: UUID
    let context_id: UUID
    let body: String
}

enum CreatorSafetyReportEvidence {
    case profile(CreatorSafetyReportProfileEvidence)
    case campaign(CreatorSafetyReportCampaignEvidence)
    case message(CreatorSafetyReportMessageEvidence)
}

struct CreatorSafetyReportCursor: Equatable {
    let createdAt: String
    let reportID: UUID
}

struct CreatorSafetyReportPage {
    let reports: [CreatorSafetyReport]
    let hasMore: Bool
    let nextCursor: CreatorSafetyReportCursor?
}

struct CreatorSafetyReportTransitionAttempt: Codable, Equatable {
    let reportID: UUID
    let expectedVersion: Int
    let nextState: CreatorSafetyReportState
    let requestID: UUID
}

struct CreatorSafetyReportTransitionResult: Decodable {
    let state: CreatorSafetyReportState
    let version: Int
}

enum CreatorSafetyReportReviewError: Error, Equatable {
    case invalidInput
    case invalidResult
    case conflict
    case unavailable
    case actorChanged
    case retryable

    var userMessage: String {
        switch self {
        case .invalidInput: "That report can’t be updated with this action. Refresh the queue and try again."
        case .invalidResult, .retryable: "Cosign couldn’t confirm the update. Retry the same action to check its status."
        case .conflict: "This report changed in another session. Refresh the queue before updating it."
        case .unavailable: "Safety report review is unavailable to this account."
        case .actorChanged: "Sign in to the staff account that started this review action."
        }
    }

    var shouldDiscardAttempt: Bool {
        switch self {
        case .invalidInput, .conflict, .unavailable: true
        case .actorChanged, .invalidResult, .retryable: false
        }
    }
}

enum CreatorSafetyReportReviewPolicy {
    private struct PageKey {
        let date: Date
        let id: String
    }

    static func page(
        rows: [CreatorSafetyReport], cursor: CreatorSafetyReportCursor?
    ) throws -> CreatorSafetyReportPage {
        let keys = rows.compactMap { pageKey(timestamp: $0.created_at, id: $0.report_id) }
        let boundary = cursor.flatMap { pageKey(timestamp: $0.createdAt, id: $0.reportID) }
        guard rows.count <= 26,
              Set(rows.map(\.report_id)).count == rows.count,
              keys.count == rows.count,
              isNewestFirst(keys),
              boundary.map({ bound in keys.allSatisfy { isOlder($0, than: bound) } }) ?? true,
              rows.allSatisfy(validReport) else {
            throw CreatorSafetyReportReviewError.invalidResult
        }
        let items = Array(rows.prefix(25))
        let nextCursor = rows.count > 25 ? items.last.map {
            CreatorSafetyReportCursor(createdAt: $0.created_at, reportID: $0.report_id)
        } : nil
        return CreatorSafetyReportPage(reports: items, hasMore: rows.count > 25, nextCursor: nextCursor)
    }

    static func validTransition(_ attempt: CreatorSafetyReportTransitionAttempt) -> Bool {
        attempt.expectedVersion > 0
            && (attempt.nextState == .reviewing || attempt.nextState == .resolved)
    }

    static func attachContent(
        _ rows: [CreatorSafetyReportContent], to page: CreatorSafetyReportPage
    ) throws -> CreatorSafetyReportPage {
        let reportIDs = Set(page.reports.map(\.id))
        var contentByID: [UUID: CreatorSafetyReportContent] = [:]
        for row in rows {
            guard reportIDs.contains(row.report_id), row.isValid, contentByID[row.report_id] == nil else {
                throw CreatorSafetyReportReviewError.invalidResult
            }
            contentByID[row.report_id] = row
        }
        let reports = page.reports.map { report in
            var enriched = report
            enriched.content = contentByID[report.id]
            return enriched
        }
        return CreatorSafetyReportPage(reports: reports, hasMore: page.hasMore, nextCursor: page.nextCursor)
    }

    static func profileEvidence(
        _ rows: [CreatorSafetyReportProfileEvidence], for content: CreatorSafetyReportContent
    ) throws -> CreatorSafetyReportProfileEvidence? {
        guard content.isValid, content.content_kind == .profile else {
            throw CreatorSafetyReportReviewError.invalidInput
        }
        guard let row = rows.first else { return nil }
        guard rows.count == 1, row.report_id == content.report_id, row.profile_id == content.content_id,
              (1...120).contains(row.display_name.unicodeScalars.count),
              (1...80).contains(row.handle.unicodeScalars.count),
              !row.display_name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !row.handle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw CreatorSafetyReportReviewError.invalidResult
        }
        return row
    }

    static func campaignEvidence(
        _ rows: [CreatorSafetyReportCampaignEvidence], for content: CreatorSafetyReportContent
    ) throws -> CreatorSafetyReportCampaignEvidence? {
        guard content.isValid, content.content_kind == .campaign else {
            throw CreatorSafetyReportReviewError.invalidInput
        }
        guard let row = rows.first else { return nil }
        guard rows.count == 1, row.report_id == content.report_id, row.campaign_id == content.content_id,
              row.published_version == content.content_version,
              !row.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !row.brief.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw CreatorSafetyReportReviewError.invalidResult
        }
        return row
    }

    static func messageEvidence(
        _ rows: [CreatorSafetyReportMessageEvidence], for content: CreatorSafetyReportContent
    ) throws -> CreatorSafetyReportMessageEvidence? {
        guard content.isValid, content.content_kind.isMessage else {
            throw CreatorSafetyReportReviewError.invalidInput
        }
        guard let row = rows.first else { return nil }
        guard rows.count == 1, row.report_id == content.report_id, row.content_kind == content.content_kind,
              row.content_id == content.content_id, row.context_id == content.context_id,
              (1...4000).contains(row.body.unicodeScalars.count),
              !row.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              row.body != "[Message removed after account deletion]" else {
            throw CreatorSafetyReportReviewError.invalidResult
        }
        return row
    }

    static func validTransitionResult(
        _ result: CreatorSafetyReportTransitionResult,
        for attempt: CreatorSafetyReportTransitionAttempt
    ) -> Bool {
        result.state == attempt.nextState && result.version > attempt.expectedVersion
    }

    static func validTimestamp(_ value: String) -> Bool { date(value) != nil }

    private static func validReport(_ report: CreatorSafetyReport) -> Bool {
        let categories = Set(["harassment", "spam", "impersonation", "unsafe_content", "other"])
        return report.version >= 1
            && categories.contains(report.category)
            && report.details.unicodeScalars.count <= 2000
            && report.details == report.details.trimmingCharacters(in: .whitespacesAndNewlines)
            && validHandle(report.reporter_handle)
            && validHandle(report.target_handle)
            && validTimestamp(report.created_at)
    }

    private static func validHandle(_ value: String?) -> Bool {
        guard let value else { return true }
        return !value.isEmpty && value.unicodeScalars.count <= 64
            && value == value.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func pageKey(timestamp: String, id: UUID) -> PageKey? {
        guard let date = date(timestamp) else { return nil }
        return PageKey(date: date, id: id.uuidString.lowercased())
    }

    private static func isNewestFirst(_ values: [PageKey]) -> Bool {
        zip(values, values.dropFirst()).allSatisfy { current, next in
            isOlder(next, than: current)
        }
    }

    private static func isOlder(_ value: PageKey, than other: PageKey) -> Bool {
        value.date < other.date || (value.date == other.date && value.id < other.id)
    }

    private static func date(_ value: String) -> Date? {
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return fractional.date(from: value) ?? ISO8601DateFormatter().date(from: value)
    }
}
