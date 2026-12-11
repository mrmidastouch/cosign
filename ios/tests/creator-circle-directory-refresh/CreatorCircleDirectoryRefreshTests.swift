import Foundation
import Synchronization

// The runner inserts the production declarations here.

struct Session: Sendable {
    struct User: Sendable { let id: UUID }
    let user: User
    let accessToken: String
}

struct PostgrestError: Error { let code: String? }

private let creator = UUID(uuidString: "cd120000-0000-4000-8000-000000000001")!
private let sessionID = UUID(uuidString: "cd120000-0000-4000-8000-000000000002")!
private let replacementID = UUID(uuidString: "cd120000-0000-4000-8000-000000000003")!
private let targetCircle = UUID(uuidString: "cd120000-0000-4000-8000-000000000004")!
private let pendingControl = UUID(uuidString: "cd120000-0000-4000-8000-000000000005")!
private let search = "Orbit"
private let directoryRoute = "list_my_creator_circles"
private let searchRoute = "search_creator_circles"
private let joinedRoute = "list_my_joined_creator_circle_page"

private func session(id: UUID = sessionID, revision: Int = 1) -> Session {
    let claims = try! JSONSerialization.data(withJSONObject: ["session_id": id.uuidString, "revision": revision])
    let payload = claims.base64EncodedString()
        .replacingOccurrences(of: "+", with: "-")
        .replacingOccurrences(of: "/", with: "_")
        .replacingOccurrences(of: "=", with: "")
    return Session(user: .init(id: creator), accessToken: "fixture.\(payload).signature")
}

private enum Decision: Sendable {
    case pending, approved, declined
}

private struct CircleRow: Encodable, Sendable {
    let circle_id: UUID
    let name: String
    let focus = "shop"
    let purpose = "Synthetic Creator circle"
    let visibility = "public"
    let invite_policy = "managers_only"
    let member_count: Int
    let my_state: String?
    let my_role: String?
    let can_join: Bool
    let state = "active"
    let joined_at: String?

    init(id: UUID, name: String, decision: Decision, joinedAt: String? = nil) {
        circle_id = id
        self.name = name
        member_count = decision == .approved ? 2 : 1
        my_state = switch decision {
        case .pending: "requested"
        case .approved: "member"
        case .declined: nil
        }
        my_role = decision == .approved ? "member" : nil
        can_join = decision == .declined
        joined_at = joinedAt
    }
}

private let existingMembers: [CircleRow] = (1...23).map { index in
    let id = UUID(uuidString: String(format: "cd120000-0000-4000-8000-0000000001%02d", index))!
    let joinedAt = String(format: "2026-12-10T12:00:%02dZ", 59 - index)
    return CircleRow(id: id, name: "Joined Circle \(index)", decision: .approved, joinedAt: joinedAt)
}

struct Invocation: Sendable {
    let route: String
    let bearer: String?
    let arguments: Data
}

private struct AuthChange: Sendable {
    let route: String
    let session: Session?
}

private enum JoinedReadFailure: Sendable {
    case unavailable, secondPage
}

private struct Transport: Sendable {
    var active: Session? = session()
    var decision: Decision = .pending
    var afterDispatch: AuthChange?
    var beforeResponse: (@Sendable () async -> Void)?
    var joinedReadFailure: JoinedReadFailure?
    var invocations: [Invocation] = []
}

private let transport = Mutex(Transport())

private enum FixtureError: Error {
    case signedOut
    case assertion(String)
    case invalidRPC(String)
}

private enum EmailAuthService {
    // The runner inserts the production Auth identity methods here.
}

struct SupabaseClient {
    struct Auth {
        var currentSession: Session? { transport.withLock { $0.active } }

        var session: Session {
            get async throws {
                guard let currentSession else { throw FixtureError.signedOut }
                return currentSession
            }
        }
    }

    struct Query {
        struct Response<Value> { let value: Value }
        let invocation: Invocation

        func execute<Value: Decodable>() async throws -> Response<Value> {
            let (decision, callback, errorCode) = transport.withLock { state in
                state.invocations.append(invocation)
                let callback = state.beforeResponse
                state.beforeResponse = nil
                let errorCode: String?
                if invocation.route == joinedRoute {
                    switch state.joinedReadFailure {
                    case .unavailable: errorCode = "PGRST202"
                    case .secondPage where state.invocations.filter({ $0.route == joinedRoute }).count == 2:
                        errorCode = "08006"
                    default: errorCode = nil
                    }
                } else {
                    errorCode = nil
                }
                return (state.decision, callback, errorCode)
            }
            await Task.yield()
            await callback?()
            transport.withLock { state in
                if let change = state.afterDispatch, change.route == invocation.route {
                    state.active = change.session
                    state.afterDispatch = nil
                }
            }
            if let errorCode { throw PostgrestError(code: errorCode) }
            let rows = try response(to: invocation, decision: decision)
            return Response(value: try JSONDecoder().decode(Value.self, from: JSONEncoder().encode(rows)))
        }
    }

    let bearer: String?
    let auth = Auth()

    func rpc<Parameters: Encodable>(_ route: String, params: Parameters) throws -> Query {
        Query(invocation: .init(route: route, bearer: bearer, arguments: try JSONEncoder().encode(params)))
    }
}

private enum CosignBackend {
    static var client: SupabaseClient { get throws { SupabaseClient(bearer: nil) } }

    static func client(accessToken: String) throws -> SupabaseClient {
        SupabaseClient(bearer: accessToken)
    }
}

private func response(to invocation: Invocation, decision: Decision) throws -> [CircleRow] {
    guard let parameters = try JSONSerialization.jsonObject(with: invocation.arguments) as? [String: Any] else {
        throw FixtureError.invalidRPC(invocation.route)
    }
    let target = CircleRow(id: targetCircle, name: "Orbit Creator Circle", decision: decision,
                           joinedAt: decision == .approved ? "2026-12-11T12:00:00Z" : nil)
    let sibling = CircleRow(id: pendingControl, name: "Orbit Control Circle", decision: .pending)
    switch invocation.route {
    case directoryRoute:
        try check(parameters["p_limit"] as? Int == 100, "Directory used the wrong limit")
        return [target, sibling]
    case searchRoute:
        try check(parameters["p_query"] as? String == search && parameters["p_limit"] as? Int == 50,
                  "Refresh did not preserve the exact active search")
        return [target, sibling]
    case joinedRoute:
        let joined = decision == .approved ? [target] + existingMembers : existingMembers
        try check(parameters["p_limit"] as? Int == 21, "Joined circles did not request one lookahead row")
        let start: Int
        if let cursor = parameters["p_before_id"] as? String {
            let before = joined[19]
            try check(UUID(uuidString: cursor) == before.circle_id && parameters["p_before_at"] as? String == before.joined_at,
                      "Refresh reused a stale joined-circle cursor")
            start = 20
        } else {
            try check(parameters["p_before_at"] == nil, "Joined cursor contained only a date")
            start = 0
        }
        return Array(joined.dropFirst(start).prefix(21))
    default:
        throw FixtureError.invalidRPC(invocation.route)
    }
}

private func check(_ condition: Bool, _ message: String) throws {
    guard condition else { throw FixtureError.assertion(message) }
}

private func refresh(expected: EmailRecoverySessionPolicy.Identity) async throws -> CreatorCircleDirectorySnapshot? {
    try await CreatorCirclesService.refreshDirectory(
        pendingCircleIDs: [targetCircle, pendingControl], searchQuery: search,
        joinedPageCount: 2, expectedSession: expected
    )
}

private func checkSnapshot(_ snapshot: CreatorCircleDirectorySnapshot?, decision: Decision) throws {
    guard let snapshot else { throw FixtureError.assertion("The membership decision did not refresh the directory") }
    try checkVisibleMembership(snapshot, decision: decision)
    let expectedIDs = (decision == .approved ? [targetCircle] : []) + existingMembers.map(\.circle_id)
    try check(snapshot.joinedCircles?.map(\.circle_id) == expectedIDs && snapshot.joinedCursor == nil,
              "Joined-circle pages lost an item, moved the pending applicant into membership, or duplicated a row")
}

private func checkVisibleMembership(_ snapshot: CreatorCircleDirectorySnapshot, decision: Decision) throws {
    for rows in [snapshot.circles, snapshot.searchResults ?? []] {
        let row = rows.first(where: { $0.circle_id == targetCircle })
        let sibling = rows.first(where: { $0.circle_id == pendingControl })
        try check(sibling?.my_state == "requested", "An unrelated pending request changed")
        switch decision {
        case .pending:
            try check(row?.my_state == "requested" && row?.can_join == false, "Missing pending membership")
        case .approved:
            try check(row?.my_state == "member" && row?.my_role == .member && row?.can_join == false,
                      "Approved request did not become a usable membership")
        case .declined:
            try check(row?.my_state == nil && row?.my_role == nil && row?.can_join == true,
                      "Declined request stayed pending or lost its eligible join action")
        }
    }
}

private func checkRequests(bearer: String, joinedPages: Int) throws {
    let calls = transport.withLock { state in
        defer { state.invocations.removeAll() }
        return state.invocations
    }
    let expectedRoutes = [directoryRoute, searchRoute] + Array(repeating: joinedRoute, count: joinedPages)
    try check(calls.map(\.route).sorted() == expectedRoutes.sorted(),
              "Expected one directory read, one search read and \(joinedPages) joined-page reads")
    try check(calls.allSatisfy { $0.bearer == bearer }, "A read switched away from its initiating bearer")
}

private enum ScenePhase { case active, inactive }

private enum CreatorCircleMessageRefreshPolicy {
    // Only the fixture shortens the sleep. The extracted loop still awaits each read.
    static let fallbackRefreshIntervalNanoseconds: UInt64 = 10_000_000
}

@MainActor
private final class OpenCircleDirectory {
    var scenePhase = ScenePhase.active
    var isVisible = true
    var userID: UUID? = creator
    var selectedCircleID: UUID?
    var accountVerified = true
    var hasLoadedDirectory = true
    var directoryLoading = false
    var circleSearchLoading = false
    var joinedLoading = false
    var busy = false
    var directoryRequestID = UUID()
    var circleSearchRequestID = UUID()
    var joinedPagesLoaded = 2
    var circleSearchResultQuery: String? = search
    var joinedFailed = false
    var joinedCursor: CreatorJoinedCircleCursor?
    var circles: [CreatorCircle]
    var circleSearchResults: [CreatorCircle]?
    var joinedCircles: [CreatorCircle]?

    init(joinedPages: Int = 2) throws {
        let rows = [
            CircleRow(id: targetCircle, name: "Orbit Creator Circle", decision: .pending),
            CircleRow(id: pendingControl, name: "Orbit Control Circle", decision: .pending),
        ]
        circles = try JSONDecoder().decode([CreatorCircle].self, from: JSONEncoder().encode(rows))
        circleSearchResults = circles
        joinedPagesLoaded = joinedPages
        if joinedPages > 0 {
            joinedCircles = try JSONDecoder().decode([CreatorCircle].self, from: JSONEncoder().encode(existingMembers))
        }
    }

    // The runner inserts the production panel refresh methods here.

    func pollWhileOpen() async { await refreshDirectoryWhilePending() }
    func refreshWhileOpen() async { await refreshPendingMemberships(expectedOwnerID: creator) }
    func replaceSearchRequest() { circleSearchRequestID = UUID() }

    var snapshot: CreatorCircleDirectorySnapshot {
        CreatorCircleDirectorySnapshot(
            circles: circles, searchResults: circleSearchResults, joinedCircles: joinedCircles, joinedCursor: joinedCursor
        )
    }
}

@main
private enum CreatorCircleDirectoryRefreshTests {
    static func main() async {
        do {
            try await run()
            print("Creator Circle open-directory polling, approval, decline, pagination, and exact session checks passed.")
        } catch {
            print("Creator Circle directory refresh test failed: \(error)")
            exit(EXIT_FAILURE)
        }
    }

    @MainActor static func run() async throws {
        let original = session()
        let rotated = session(revision: 2)
        let replacement = session(id: replacementID)
        let expected = EmailAuthService.recoveryIdentity(original)
        try check(expected.sessionID == sessionID, "Fixture requires a valid Auth session identity")

        for decision in [Decision.approved, .declined] {
            transport.withLock { $0 = Transport(active: original) }
            let pending = try await refresh(expected: expected)
            try check(pending == nil, "The unchanged pending directory produced an unnecessary update")
            try checkRequests(bearer: original.accessToken, joinedPages: 0)
            transport.withLock { $0.decision = decision }
            try await checkSnapshot(refresh(expected: expected), decision: decision)
            try checkRequests(bearer: original.accessToken, joinedPages: 2)

            transport.withLock { $0 = Transport(active: original) }
            let panel = try OpenCircleDirectory()
            let task = Task { await panel.pollWhileOpen() }
            defer { task.cancel() }
            for _ in 0..<200 {
                if transport.withLock({ $0.invocations.contains { $0.route == searchRoute } }) { break }
                try await Task.sleep(for: .milliseconds(10))
            }
            let pendingCalls = transport.withLock { $0.invocations }
            try check(pendingCalls.contains { $0.route == searchRoute }, "The open pending directory did not poll")
            try check(!pendingCalls.contains { $0.route == joinedRoute }, "A pending request triggered an unnecessary joined refresh")
            try checkSnapshot(panel.snapshot, decision: .pending)
            transport.withLock { $0.decision = decision }
            for _ in 0..<200 {
                if panel.circles.first?.my_state != "requested" { break }
                try await Task.sleep(for: .milliseconds(10))
            }
            try checkSnapshot(panel.snapshot, decision: decision)
            try check(panel.selectedCircleID == nil, "Automatic refresh navigated away from the directory")
            task.cancel()
            await task.value
            let calls = transport.withLock { $0.invocations }
            try check(calls.contains { $0.route == joinedRoute }, "Visible polling missed the joined read after a decision")
        }

        transport.withLock { $0 = Transport(active: rotated, decision: .approved) }
        try await checkSnapshot(refresh(expected: expected), decision: .approved)
        try checkRequests(bearer: rotated.accessToken, joinedPages: 2)

        transport.withLock {
            $0 = Transport(active: original, decision: .approved,
                           afterDispatch: .init(route: directoryRoute, session: rotated))
        }
        try await checkSnapshot(refresh(expected: expected), decision: .approved)
        try checkRequests(bearer: original.accessToken, joinedPages: 2)

        transport.withLock { $0 = Transport(active: replacement) }
        do {
            _ = try await refresh(expected: expected)
            throw FixtureError.assertion("A same-owner replacement session reused the stale directory context")
        } catch CreatorCircleServiceError.ownerChanged {
            try check(transport.withLock { $0.invocations.isEmpty }, "A replacement session dispatched an old directory read")
        }

        for nextSession in [replacement, nil] {
            transport.withLock {
                $0 = Transport(active: original, decision: .approved,
                               afterDispatch: .init(route: directoryRoute, session: nextSession))
            }
            do {
                _ = try await refresh(expected: expected)
                throw FixtureError.assertion("A successful old directory read survived replacement or sign-out")
            } catch CreatorCircleServiceError.ownerChanged {
                let calls = transport.withLock { $0.invocations }
                try check(calls.contains { $0.route == directoryRoute }, "The late-result check missed its in-flight directory read")
                try check(calls.allSatisfy { $0.bearer == original.accessToken }, "An in-flight read switched its bearer")
            }
        }

        let openPanel = try OpenCircleDirectory()
        transport.withLock {
            $0 = Transport(active: original, decision: .approved, beforeResponse: {
                await openPanel.replaceSearchRequest()
            })
        }
        await openPanel.refreshWhileOpen()
        try checkSnapshot(openPanel.snapshot, decision: .pending)
        try checkRequests(bearer: original.accessToken, joinedPages: 2)

        for (phase, room) in [(ScenePhase.inactive, nil), (.active, targetCircle)] {
            openPanel.scenePhase = phase
            openPanel.selectedCircleID = room
            await openPanel.pollWhileOpen()
            try check(transport.withLock { $0.invocations.isEmpty }, "An inactive directory or open room started polling")
        }

        openPanel.scenePhase = .active
        openPanel.selectedCircleID = nil
        openPanel.isVisible = false
        await openPanel.pollWhileOpen()
        await openPanel.refreshWhileOpen()
        try check(transport.withLock { $0.invocations.isEmpty }, "The mounted Circles tab polled while Friends was visible")

        for (failure, joinedReads) in [(JoinedReadFailure.secondPage, 2), (.unavailable, 1)] {
            transport.withLock { $0 = Transport(active: original, decision: .approved, joinedReadFailure: failure) }
            let panel = try OpenCircleDirectory()
            await panel.refreshWhileOpen()
            try checkSnapshot(panel.snapshot, decision: .pending)
            try checkRequests(bearer: original.accessToken, joinedPages: joinedReads)

            transport.withLock { $0.joinedReadFailure = nil }
            await panel.refreshWhileOpen()
            try checkSnapshot(panel.snapshot, decision: .approved)
            try checkRequests(bearer: original.accessToken, joinedPages: 2)
        }

        transport.withLock { $0 = Transport(active: original, decision: .approved, joinedReadFailure: .unavailable) }
        let olderBackendPanel = try OpenCircleDirectory(joinedPages: 0)
        await olderBackendPanel.refreshWhileOpen()
        try checkVisibleMembership(olderBackendPanel.snapshot, decision: .approved)
        try check(olderBackendPanel.joinedCircles == nil && olderBackendPanel.joinedPagesLoaded == 0,
                  "The absent legacy Joined RPC must keep the directory fallback active")
        try checkRequests(bearer: original.accessToken, joinedPages: 1)
    }
}
