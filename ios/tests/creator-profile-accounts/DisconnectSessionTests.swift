import Foundation

// Insert production types and methods.

private struct Session {
    struct User { let id: UUID }
    let user: User
    let accessToken: String
}

private enum FunctionsError: Error {
    case httpError(Int, Data)
}

private enum FixtureError: Error {
    case network, configuration
}

@MainActor private enum Fixture {
    struct Invocation: Equatable {
        let route: String
        let body: [String: String]
        let token: String
    }

    static let owner = UUID()
    static let originalID = UUID()
    static let replacementID = UUID()
    static let connectionID = UUID()
    static var currentSession: Session?
    static var chooseAuthResult: (() throws -> Session)?
    static var beforeRequestClient: (() throws -> Void)?
    static var beforeResponse: (() -> Void)?
    static var invocations: [Invocation] = []
    static var result: Result<Data, any Error> = .failure(FixtureError.network)

    static func session(owner: UUID = owner, id: UUID? = originalID, revision: Int = 1) -> Session {
        var claims: [String: Any] = ["revision": revision]
        if let id { claims["session_id"] = id.uuidString }
        let payload = try! JSONSerialization.data(withJSONObject: claims, options: .sortedKeys)
        let encoded = payload.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
        return Session(user: .init(id: owner), accessToken: "fixture.\(encoded).signature")
    }

    static func reset() {
        currentSession = session()
        chooseAuthResult = nil
        beforeRequestClient = nil
        beforeResponse = nil
        invocations = []
        result = .failure(FixtureError.network)
    }

    static func respond(_ providerRevocation: String, state: String = "disconnected", id: UUID = connectionID) {
        let receipt: [String: Any] = [
            "ok": true,
            "connection": ["id": id.uuidString, "state": state],
            "provider_revocation": providerRevocation,
        ]
        result = .success(try! JSONSerialization.data(withJSONObject: receipt))
    }

    static func reject(_ code: String) {
        let data = try! JSONSerialization.data(withJSONObject: ["error": code])
        result = .failure(FunctionsError.httpError(503, data))
    }

    static func assertSingleInvocation(_ provider: Provider, session: Session) {
        precondition(invocations == [.init(
            route: provider.route, body: ["action": "disconnect", "connection_id": connectionID.uuidString],
            token: session.accessToken
        )], "Disconnect must send only the exact route, connection ID, action and pinned current bearer.")
    }
}

@MainActor private struct AuthClient {
    var currentSession: Session? { Fixture.currentSession }
    var session: Session {
        get async throws {
            await Task.yield()
            if let choose = Fixture.chooseAuthResult { return try choose() }
            guard let currentSession else { throw FixtureError.network }
            return currentSession
        }
    }
}

@MainActor private struct SupabaseClient {
    let auth = AuthClient()
    var functions: FunctionsClient
}

private struct InvokeOptions<Body: Encodable> {
    let body: Body
}

@MainActor private struct FunctionsClient {
    let token: String?

    func invoke<Value: Decodable, Body: Encodable>(_ route: String, options: InvokeOptions<Body>) async throws -> Value {
        guard let token else { preconditionFailure("Expected a request client pinned to the verified bearer.") }
        let body = try JSONDecoder().decode([String: String].self, from: JSONEncoder().encode(options.body))
        Fixture.invocations.append(.init(route: route, body: body, token: token))
        let pendingResult = Fixture.result
        await Task.yield()
        Fixture.beforeResponse?()
        return try JSONDecoder().decode(Value.self, from: pendingResult.get())
    }
}

@MainActor private enum CosignBackend {
    static var client: SupabaseClient {
        get throws { SupabaseClient(functions: FunctionsClient(token: nil)) }
    }

    static func client(accessToken: String) throws -> SupabaseClient {
        try Fixture.beforeRequestClient?()
        return SupabaseClient(functions: FunctionsClient(token: accessToken))
    }
}

private enum Provider: String, CaseIterable {
    case instagram, tiktok, youtube

    var route: String { rawValue + "-connection" }

    var platform: CosignSocialPlatform {
        switch self {
        case .instagram: .instagram
        case .tiktok: .tiktok
        case .youtube: .youtube
        }
    }

    var fallback: (receipt: String, outcome: String) {
        switch self {
        case .instagram: ("user_action_required", "disconnected")
        case .tiktok: ("pending", "revocationPending")
        case .youtube: ("manual", "manualRevocation")
        }
    }

    var revoked: (receipt: String, state: String) {
        switch self {
        case .instagram: ("user_action_required", "revoked")
        case .tiktok: ("complete", "revoked")
        case .youtube: ("revoked", "disconnected")
        }
    }

    @MainActor func disconnect(
        _ identity: EmailRecoverySessionPolicy.Identity,
        as selectedPlatform: CosignSocialPlatform? = nil
    ) async -> String {
        let connection = CreatorAccountSettingsConnection(
            connection_id: Fixture.connectionID, platform: selectedPlatform ?? platform,
            display_handle: nil, provider_display_name: nil, state: .connected,
            ownership_verified_at: nil, last_synced_at: nil, is_featured: false
        )
        switch self {
        case .instagram:
            return String(describing: await NativeInstagramConnectionService.disconnect(connection, expectedSession: identity))
        case .tiktok:
            return String(describing: await NativeTikTokConnectionService.disconnect(connection, expectedSession: identity))
        case .youtube:
            return String(describing: await NativeYouTubeConnectionService.disconnect(connection, expectedSession: identity))
        }
    }
}

@main @MainActor private enum DisconnectSessionTests {
    static func main() async {
        for provider in Provider.allCases {
            await refusesStaleSession(provider)
            await acceptsRefreshedSession(provider)
            await ignoresLateResults(provider)
            await ignoresCancelledResults(provider)
            await preservesReceiptOutcomes(provider)
        }
        print("Instagram, TikTok and YouTube disconnect matched exact sessions, routes and fallback receipts.")
    }

    static var originalIdentity: EmailRecoverySessionPolicy.Identity {
        EmailAuthService.recoveryIdentity(Fixture.session())
    }

    static func check(_ condition: Bool, _ provider: Provider, _ caseName: String) {
        guard condition else {
            print("Disconnect regression failed for \(provider.rawValue): \(caseName)")
            exit(EXIT_FAILURE)
        }
    }

    static func refusesStaleSession(_ provider: Provider) async {
        let expected = originalIdentity
        for changed in [Fixture.session(id: Fixture.replacementID), Fixture.session(id: nil), Fixture.session(owner: UUID())] {
            Fixture.reset()
            Fixture.currentSession = changed
            check(await provider.disconnect(expected) == "signInRequired", provider, "changed session before start")
            check(Fixture.invocations.isEmpty, provider, "changed session cannot send a request")
        }
        Fixture.reset()
        let unidentified = Fixture.session(id: nil)
        Fixture.currentSession = unidentified
        check(await provider.disconnect(EmailAuthService.recoveryIdentity(unidentified)) == "signInRequired",
              provider, "exact owner equality cannot substitute for a missing session identifier")
        check(Fixture.invocations.isEmpty, provider, "missing session identifier cannot send a request")

        Fixture.reset()
        let captured = Fixture.session()
        Fixture.chooseAuthResult = {
            Fixture.currentSession = Fixture.session(id: Fixture.replacementID)
            return captured
        }
        check(await provider.disconnect(expected) == "signInRequired", provider, "session replaced during verified Auth read")
        check(Fixture.invocations.isEmpty, provider, "stale verified Auth response cannot send a request")

        Fixture.reset()
        Fixture.chooseAuthResult = { Fixture.session(id: Fixture.replacementID) }
        check(await provider.disconnect(expected) == "signInRequired", provider, "verified session must match the displayed identity")
        check(Fixture.invocations.isEmpty, provider, "an inexact verified session cannot send a request")

        for throwsFromConfiguration in [false, true] {
            Fixture.reset()
            Fixture.beforeRequestClient = {
                Fixture.currentSession = Fixture.session(id: Fixture.replacementID)
                if throwsFromConfiguration { throw FixtureError.configuration }
            }
            check(await provider.disconnect(expected) == "signInRequired", provider, "session replaced while preparing pinned client")
            check(Fixture.invocations.isEmpty, provider, "replacement after client preparation cannot send a request")
        }
    }

    static func acceptsRefreshedSession(_ provider: Provider) async {
        Fixture.reset()
        let refreshed = Fixture.session(revision: 2)
        Fixture.chooseAuthResult = {
            Fixture.currentSession = refreshed
            return refreshed
        }
        Fixture.beforeResponse = { Fixture.currentSession = Fixture.session(revision: 3) }
        Fixture.respond(provider.fallback.receipt)
        check(await provider.disconnect(originalIdentity) == provider.fallback.outcome,
              provider, "same session can refresh both before the request and while it is in flight")
        Fixture.assertSingleInvocation(provider, session: refreshed)
    }

    static func ignoresLateResults(_ provider: Provider) async {
        let captured = Fixture.session()
        for makeResponse in [
            { Fixture.respond(provider.fallback.receipt) },
            { Fixture.reject("connection_unavailable") },
            { Fixture.result = .failure(FixtureError.network) },
        ] {
            Fixture.reset()
            makeResponse()
            Fixture.beforeResponse = { Fixture.currentSession = Fixture.session(id: Fixture.replacementID) }
            check(await provider.disconnect(originalIdentity) == "signInRequired",
                  provider, "late success, HTTP error or transport failure under another session must be discarded")
            Fixture.assertSingleInvocation(provider, session: captured)
        }
    }

    static func ignoresCancelledResults(_ provider: Provider) async {
        Fixture.reset()
        Fixture.respond(provider.fallback.receipt)
        let expected = originalIdentity
        let operation = Task { await provider.disconnect(expected) }
        Fixture.beforeResponse = { operation.cancel() }
        check(await operation.value == "signInRequired", provider, "cancelled task cannot publish late provider success")
        Fixture.assertSingleInvocation(provider, session: Fixture.session())
    }

    static func preservesReceiptOutcomes(_ provider: Provider) async {
        Fixture.reset()
        check(await provider.disconnect(originalIdentity, as: .facebook) == "unavailable",
              provider, "another provider's connection cannot be routed to this service")
        check(Fixture.invocations.isEmpty, provider, "wrong platform cannot send a request")

        let captured = Fixture.session()
        for (receipt, state, expected) in [
            (provider.fallback.receipt, "disconnected", provider.fallback.outcome),
            (provider.revoked.receipt, provider.revoked.state, "revoked"),
            (provider.fallback.receipt, "connected", "failed"),
            ("unknown", "disconnected", "failed"),
        ] {
            Fixture.reset()
            Fixture.respond(receipt, state: state)
            check(await provider.disconnect(originalIdentity) == expected, provider, "established receipt outcome: " + expected)
            Fixture.assertSingleInvocation(provider, session: captured)
        }
        Fixture.reset()
        Fixture.respond(provider.fallback.receipt, id: UUID())
        check(await provider.disconnect(originalIdentity) == "failed", provider, "another connection receipt cannot settle this row")
        Fixture.assertSingleInvocation(provider, session: captured)

        for (code, expected) in [("connection_unavailable", "unavailable"), ("auth_required", "signInRequired")] {
            Fixture.reset()
            Fixture.reject(code)
            check(await provider.disconnect(originalIdentity) == expected, provider, "established HTTP outcome: " + code)
            Fixture.assertSingleInvocation(provider, session: captured)
        }
    }
}
