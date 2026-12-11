import Foundation

struct Session: Sendable {
    struct User: Sendable { let id: UUID }

    let user: User
    let accessToken: String

    init(ownerID: UUID, sessionID: UUID, revision: Int = 1) {
        user = User(id: ownerID)
        let payload = try! JSONEncoder().encode(["session_id": sessionID.uuidString, "revision": String(revision)])
        let encoded = payload.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
        accessToken = "fixture.\(encoded).fixture"
    }
}

enum CalendarFixtureError: Error { case signedOut, unexpectedRPC, failedRead }

struct DeadlineRequest: Decodable, Equatable {
    let p_before_due_at: String?
    let p_before_deal_id: UUID?
    let p_limit: Int

    init(before deadline: DeadlineSeed? = nil) {
        p_before_due_at = deadline?.dueAt
        p_before_deal_id = deadline?.dealID
        p_limit = 31
    }
}

struct DeadlineSeed {
    static let campaignID = UUID()
    static let brandProfileID = UUID()

    let dealID: UUID
    let dueAt: String
    let title: String
    let postTrackingEligible: Bool?
    let platform: String?

    init(
        _ number: Int, dueOrder: Int? = nil, title: String? = nil,
        postTrackingEligible: Bool? = true, platform: String? = "tiktok"
    ) {
        dealID = UUID(uuidString: String(format: "c9100000-0000-4000-8000-%012d", number))!
        let date = Date(timeIntervalSince1970: 1_800_000_000 + Double(dueOrder ?? number) * 60)
        dueAt = date.ISO8601Format()
        self.title = title ?? "Fixture deadline \(number)"
        self.postTrackingEligible = postTrackingEligible
        self.platform = platform
    }

    var row: [String: Any] {
        var fields: [String: Any] = [
            "deal_id": dealID.uuidString, "campaign_id": Self.campaignID.uuidString, "campaign_version": 2,
            "due_at": dueAt, "deal_stage": "in_progress", "title": title,
            "brand_profile_id": Self.brandProfileID.uuidString, "brand_handle": "local-fixture-brand",
            "brand_display_name": "Local Fixture Brand", "linked_post_count": 0,
        ]
        fields["post_tracking_eligible"] = postTrackingEligible
        fields["post_tracking_platform"] = platform
        return fields
    }
}

final class CalendarGateway: @unchecked Sendable {
    // Only one test call is active at a time, and hooks run in that same task.
    static let shared = CalendarGateway()

    var auth: Session?
    var authReads = 0
    var requests: [DeadlineRequest] = []
    var widgetReads = 0
    var requestTokens: [String?] = []
    var responses: [Result<Data, CalendarFixtureError>] = []
    var beforeAuthRead: ((Int) -> Void)?
    var afterClientCreation: (() -> Void)?
    var beforeResponse: ((Int) -> Void)?

    func reset(auth: Session, pages: [[DeadlineSeed]] = []) throws {
        self.auth = auth
        authReads = 0
        requests = []
        widgetReads = 0
        requestTokens = []
        responses = try pages.map { page in .success(try JSONSerialization.data(withJSONObject: page.map(\.row))) }
        beforeAuthRead = nil
        afterClientCreation = nil
        beforeResponse = nil
    }

    func resetWidget(auth: Session, rows: [[String: Any]]) throws {
        try reset(auth: auth)
        responses = [.success(try JSONSerialization.data(withJSONObject: rows))]
    }

    func read(_ params: DeadlineRequest?, token: String?) async throws -> Data {
        if let params {
            requests.append(params)
        } else {
            widgetReads += 1
        }
        requestTokens.append(token)
        let request = requests.count + widgetReads
        await Task.yield()
        beforeResponse?(request)
        guard !responses.isEmpty else { throw CalendarFixtureError.unexpectedRPC }
        return try responses.removeFirst().get()
    }
}

struct MockAuth {
    var currentSession: Session? { CalendarGateway.shared.auth }

    var session: Session {
        get async throws {
            let gateway = CalendarGateway.shared
            gateway.authReads += 1
            gateway.beforeAuthRead?(gateway.authReads)
            guard let currentSession else { throw CalendarFixtureError.signedOut }
            return currentSession
        }
    }
}

struct MockReply<Row: Decodable> {
    let data: Data

    var value: Row {
        get throws { try JSONDecoder().decode(Row.self, from: data) }
    }
}

struct MockRPC {
    let params: DeadlineRequest?
    let token: String?

    func execute<Row: Decodable>() async throws -> MockReply<Row> {
        MockReply(data: try await CalendarGateway.shared.read(params, token: token))
    }
}

struct SupabaseClient {
    let token: String?
    var auth: MockAuth { MockAuth() }

    func rpc<Params: Encodable>(_ name: String, params: Params) throws -> MockRPC {
        guard name == "list_my_creator_campaign_deadlines" else { throw CalendarFixtureError.unexpectedRPC }
        let encoded = try JSONEncoder().encode(params)
        let request = try JSONDecoder().decode(DeadlineRequest.self, from: encoded)
        return MockRPC(params: request, token: token)
    }

    func rpc(_ name: String) throws -> MockRPC {
        guard name == "get_my_creator_deadline_widget" else { throw CalendarFixtureError.unexpectedRPC }
        return MockRPC(params: nil, token: token)
    }
}

enum CosignBackend {
    static var client: SupabaseClient {
        get throws { SupabaseClient(token: nil) }
    }

    static func client(accessToken: String) throws -> SupabaseClient {
        CalendarGateway.shared.afterClientCreation?()
        return SupabaseClient(token: accessToken)
    }
}

@main
enum CreatorCalendarRefreshTests {
    private static let ownerID = UUID()
    private static let sessionID = UUID()
    private static let auth = Session(ownerID: ownerID, sessionID: sessionID)
    private static let identity = EmailAuthService.recoveryIdentity(auth)
    private static let gateway = CalendarGateway.shared

    static func main() async throws {
        try await reloadReplacesLoadedPagesAndContinuation()
        try await shortAndEmptyListsStopAtTheirRealEnd()
        try await duplicateOrReadFailureReturnsNoPartialSnapshot()
        try await eachPageUsesTheExactSession()
        try await widgetReadValidatesItsSingleRow()
        try await widgetReadUsesTheExactSession()
        try await matchedPostRouteRequiresCurrentEligibleDeadline()
        print("Creator Calendar refresh passed for paging, deadline movement, failures, exact Auth sessions, and matched-post availability.")
        print("Creator deadline widget read validates its no-argument response and exact Auth session before and after dispatch.")
    }

    private static func reloadReplacesLoadedPagesAndContinuation() async throws {
        let original = (1...63).map { DeadlineSeed($0) }
        try gateway.reset(auth: auth, pages: serverPages(from: original))
        let cached = try await reload(2)
        precondition(cached.pagesRead == 2 && cached.page.deadlines.count == 60)
        precondition(cached.page.nextCursor?.dealID == original[59].dealID)

        let moved = DeadlineSeed(43, dueOrder: 1, title: "Moved into first page")
        let edited = DeadlineSeed(51, title: "Edited deep deadline")
        let retained = (2...63).filter { $0 != 43 }.map { number in number == 51 ? edited : DeadlineSeed(number) }
        let updated = [moved] + retained
        try gateway.reset(auth: auth, pages: serverPages(from: updated))
        let refreshed = try await reload(2)
        precondition(refreshed.pagesRead == 2)
        precondition(refreshed.page.deadlines.map(\.deal_id) == updated.prefix(60).map(\.dealID))
        precondition(refreshed.page.deadlines.first?.title == moved.title)
        precondition(refreshed.page.deadlines.first(where: { $0.deal_id == edited.dealID })?.title == edited.title)
        precondition(!refreshed.page.deadlines.contains(where: { $0.deal_id == original[0].dealID }))
        precondition(refreshed.page.nextCursor?.dealID == updated[59].dealID)
        precondition(refreshed.page.nextCursor?.dueAt == updated[59].dueAt)
        precondition(refreshed.page.nextCursor?.dealID != cached.page.nextCursor?.dealID)
        precondition(gateway.requests == [DeadlineRequest(), DeadlineRequest(before: updated[29])])
    }

    private static func shortAndEmptyListsStopAtTheirRealEnd() async throws {
        for count in [0, 19, 30] {
            let rows = (0..<count).map { DeadlineSeed($0 + 1) }
            try gateway.reset(auth: auth, pages: [rows])
            let result = try await reload(3)
            precondition(result.pagesRead == 1 && result.page.deadlines.count == count && result.page.nextCursor == nil)
            precondition(gateway.requests == [DeadlineRequest()])
        }

        let start = (1...30).map { DeadlineSeed($0) }
        let tied = DeadlineSeed(31, dueOrder: 30)
        try gateway.reset(auth: auth, pages: [start + [tied], [tied]])
        let result = try await reload(2)
        precondition(result.page.deadlines.last?.deal_id == tied.dealID && result.page.nextCursor == nil)
        precondition(gateway.requests.last?.p_before_due_at == tied.dueAt)
        precondition(gateway.requests.last?.p_before_deal_id == start.last?.dealID)
    }

    private static func duplicateOrReadFailureReturnsNoPartialSnapshot() async throws {
        let opening = (1...31).map { DeadlineSeed($0) }
        let movedDuplicate = DeadlineSeed(1, dueOrder: 32)
        try gateway.reset(auth: auth, pages: [opening, [movedDuplicate, DeadlineSeed(33)]])
        do {
            _ = try await reload(2)
            preconditionFailure("A cross-page duplicate must discard the assembled snapshot.")
        } catch CreatorDealsError.mismatchedResult {
            precondition(gateway.requests.count == 2)
        }

        let cachedRow = DeadlineSeed(80, title: "Last complete calendar")
        try gateway.reset(auth: auth, pages: [[cachedRow]])
        var visible = try await reload(1).page
        try gateway.reset(auth: auth, pages: [opening])
        gateway.responses.append(.failure(.failedRead))
        do {
            visible = try await reload(2).page
            preconditionFailure("A failed deeper read must not return a partial page.")
        } catch CalendarFixtureError.failedRead {
            precondition(visible.deadlines.map(\.deal_id) == [cachedRow.dealID] && visible.nextCursor == nil)
            precondition(gateway.requests.count == 2)
        }
    }

    private static func eachPageUsesTheExactSession() async throws {
        let rows = (1...45).map { DeadlineSeed($0) }
        let pages = serverPages(from: rows)
        let replacement = Session(ownerID: ownerID, sessionID: UUID())
        try gateway.reset(auth: auth, pages: pages)
        gateway.beforeAuthRead = { read in
            if read == 2 { gateway.auth = replacement }
        }
        do {
            _ = try await reload(2)
            preconditionFailure("A new session for the same Creator cannot read the next page.")
        } catch CreatorDealsError.accountChanged {
            precondition(gateway.requests.count == 1)
        }

        try gateway.reset(auth: auth, pages: pages)
        gateway.beforeResponse = { read in
            if read == 2 { gateway.auth = replacement }
        }
        do {
            _ = try await reload(2)
            preconditionFailure("A response for a replaced session cannot publish the assembled calendar.")
        } catch CreatorDealsError.accountChanged {
            precondition(gateway.requests.count == 2 && gateway.requestTokens.last == auth.accessToken)
        }

        let rotated = Session(ownerID: ownerID, sessionID: sessionID, revision: 2)
        try gateway.reset(auth: auth, pages: pages)
        gateway.beforeResponse = { read in
            if read == 1 { gateway.auth = rotated }
        }
        let refreshed = try await reload(2)
        precondition(refreshed.page.deadlines.count == 45)
        precondition(gateway.requestTokens == [auth.accessToken, rotated.accessToken])
    }

    private static func matchedPostRouteRequiresCurrentEligibleDeadline() async throws {
        let original = DeadlineSeed(1)
        let route = CreatorCampaignPostTrackingRoute(dealID: original.dealID, platform: "tiktok", session: identity)
        let revisedPages: [([DeadlineSeed], Bool)] = [
            ([original], true),
            ([DeadlineSeed(1, dueOrder: 20, title: "Still eligible")], true),
            ([DeadlineSeed(1, platform: nil)], true),
            ([DeadlineSeed(1, postTrackingEligible: false)], false),
            ([DeadlineSeed(1, postTrackingEligible: nil)], false),
            ([DeadlineSeed(1, platform: "instagram")], false),
            ([DeadlineSeed(2)], false),
            ([], false),
        ]
        for (rows, expected) in revisedPages {
            try gateway.reset(auth: auth, pages: [rows])
            let result = try await reload(1)
            precondition(result.page.deadlines.contains(where: route.matches) == expected)
        }
    }

    private static func widgetReadValidatesItsSingleRow() async throws {
        let seed = DeadlineSeed(4, title: "Widget deadline")
        let row: [String: Any] = [
            "deal_id": seed.dealID.uuidString, "due_at": seed.dueAt,
            "brand_display_name": "Fixture Brand", "title": seed.title,
        ]
        try gateway.resetWidget(auth: auth, rows: [row])
        let record = try await CreatorCampaignCalendarService.widgetDeadline(expectedSession: identity)
        precondition(record?.deal_id == seed.dealID && record?.title == seed.title && record?.dueDate != nil)
        precondition(gateway.widgetReads == 1 && gateway.requests.isEmpty && gateway.requestTokens == [auth.accessToken])

        try gateway.resetWidget(auth: auth, rows: [])
        let absent = try await CreatorCampaignCalendarService.widgetDeadline(expectedSession: identity)
        precondition(absent == nil && gateway.widgetReads == 1)

        let missingTitle = row.filter { $0.key != "title" }
        try gateway.resetWidget(auth: auth, rows: [missingTitle])
        let untitled = try await CreatorCampaignCalendarService.widgetDeadline(expectedSession: identity)
        precondition(untitled?.deal_id == seed.dealID && untitled?.title == nil)

        let invalidDate = row.merging(["due_at": "invalid"]) { _, new in new }
        let blankBrand = row.merging(["brand_display_name": " \n"]) { _, new in new }
        for invalidRows in [[row, row], [invalidDate], [blankBrand]] {
            try gateway.resetWidget(auth: auth, rows: invalidRows)
            do {
                _ = try await CreatorCampaignCalendarService.widgetDeadline(expectedSession: identity)
                preconditionFailure("Invalid widget content must not become an authoritative empty result.")
            } catch CreatorDealsError.mismatchedResult {
                precondition(gateway.widgetReads == 1)
            }
        }
    }

    private static func widgetReadUsesTheExactSession() async throws {
        let replacement = Session(ownerID: ownerID, sessionID: UUID())
        let otherOwner = Session(ownerID: UUID(), sessionID: UUID())
        let rotated = Session(ownerID: ownerID, sessionID: sessionID, revision: 2)

        for session in [replacement, otherOwner] {
            try gateway.resetWidget(auth: session, rows: [])
            try await expectWidgetSessionChanged()
            precondition(gateway.widgetReads == 0 && gateway.authReads == 0)
        }
        try gateway.resetWidget(auth: auth, rows: [])
        gateway.beforeAuthRead = { _ in gateway.auth = replacement }
        try await expectWidgetSessionChanged()
        precondition(gateway.widgetReads == 0)

        try gateway.resetWidget(auth: auth, rows: [])
        gateway.afterClientCreation = { gateway.auth = replacement }
        try await expectWidgetSessionChanged()
        precondition(gateway.widgetReads == 0)

        for reply in [Result<Data, CalendarFixtureError>.success(Data("[]".utf8)), .failure(.failedRead)] {
            try gateway.resetWidget(auth: auth, rows: [])
            gateway.responses = [reply]
            gateway.beforeResponse = { _ in gateway.auth = replacement }
            try await expectWidgetSessionChanged()
            precondition(gateway.widgetReads == 1 && gateway.requestTokens == [auth.accessToken])
        }

        try gateway.resetWidget(auth: auth, rows: [])
        gateway.responses = [.failure(.failedRead)]
        do {
            _ = try await CreatorCampaignCalendarService.widgetDeadline(expectedSession: identity)
            preconditionFailure("The underlying error must remain available to the active session.")
        } catch CalendarFixtureError.failedRead {}

        try gateway.resetWidget(auth: auth, rows: [])
        gateway.beforeResponse = { _ in gateway.auth = rotated }
        let current = try await CreatorCampaignCalendarService.widgetDeadline(expectedSession: identity)
        precondition(current == nil && gateway.requestTokens == [auth.accessToken])
        try gateway.resetWidget(auth: rotated, rows: [])
        _ = try await CreatorCampaignCalendarService.widgetDeadline(expectedSession: identity)
        precondition(gateway.requestTokens == [rotated.accessToken])
    }

    private static func expectWidgetSessionChanged() async throws {
        do {
            _ = try await CreatorCampaignCalendarService.widgetDeadline(expectedSession: identity)
            preconditionFailure("A replaced session cannot dispatch or return a widget read.")
        } catch CreatorDealsError.accountChanged {}
    }

    private static func reload(_ pages: Int) async throws -> (page: CreatorCampaignDeadlinePage, pagesRead: Int) {
        try await CreatorCampaignCalendarService.reload(pages: pages, expectedSession: identity)
    }

    private static func serverPages(from rows: [DeadlineSeed]) -> [[DeadlineSeed]] {
        stride(from: 0, to: rows.count, by: 30).map { start in Array(rows.dropFirst(start).prefix(31)) }
    }
}
