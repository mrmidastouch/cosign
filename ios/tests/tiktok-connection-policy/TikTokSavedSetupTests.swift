import Foundation

// Insert production types.

@MainActor private enum NativeTikTokConnectionService {
    private static var operationInProgress = false
    static var isConfigured: Bool { Fixture.profileEnabled }
    static var isPerformanceConfigured: Bool { Fixture.performanceEnabled }

    // Insert production recovery methods.
}

private struct Session {
    struct User { let id: UUID }
    let user: User
    let accessToken: String
}

@MainActor private enum EmailAuthService {
    // Insert production identity methods.
}

private struct PostgrestError: Error { let code: String? }
private enum FixtureError: Error { case unavailable }

@MainActor private enum Fixture {
    struct Read: Equatable {
        let method: String
        let hash: String
        let scopes: [String]
        let target: UUID?
        let backend: URL
        let token: String
    }

    static let backend = URL(string: "https://first.example.test")!
    static let otherBackend = URL(string: "https://second.example.test")!
    static let owner = UUID()
    static let otherOwner = UUID()
    static let sessionID = UUID()
    static let otherSessionID = UUID()
    static let target = UUID()
    static let otherTarget = UUID()
    static let deal = UUID()
    static let otherDeal = UUID()
    static let digest = String(repeating: "ab", count: 32)
    static var profileEnabled = true
    static var performanceEnabled = true
    static var activeBackend = backend
    static var session: Session?
    static var verifySession: (() throws -> Session)?
    static var beforeReceipt: (() async -> Void)?
    static var response: Result<Data, any Error> = .failure(FixtureError.unavailable)
    static var reads: [Read] = []
    static var keychain: [String: Data] = [:]

    static func session(ownerID: UUID = owner, id: UUID? = sessionID, tokenVersion: Int = 1) -> Session {
        var payload: [String: Any] = ["version": tokenVersion]
        if let id { payload["session_id"] = id.uuidString }
        let encoded = try! JSONSerialization.data(withJSONObject: payload, options: .sortedKeys)
            .base64EncodedString().replacingOccurrences(of: "=", with: "")
        return Session(user: .init(id: ownerID), accessToken: "fixture.\(encoded).signature")
    }

    static func saved(
        _ scope: NativeTikTokSetupScope, target: UUID? = nil,
        sessionID: UUID = sessionID, savedAt: Date = Date(), hash: String = digest
    ) -> NativeTikTokSavedCompletion {
        .init(stateHash: hash, scope: scope, targetConnectionID: target, sessionID: sessionID, savedAt: savedAt)
    }

    static func store(
        _ scope: NativeTikTokSetupScope, owner: UUID = owner, backend: URL = backend
    ) -> NativeTikTokSetupKeychain {
        .init(ownerID: owner, backendURL: backend, scope: scope)
    }

    static func reset() {
        profileEnabled = true
        performanceEnabled = true
        activeBackend = backend
        session = self.session()
        verifySession = nil
        beforeReceipt = nil
        response = .failure(FixtureError.unavailable)
        reads = []
        keychain = [:]
    }

    static func respond(_ status: String, connectionID: UUID? = nil) {
        var payload = ["status": status]
        if let connectionID { payload["connection_id"] = connectionID.uuidString }
        response = .success(try! JSONSerialization.data(withJSONObject: payload))
    }
}

@MainActor private struct AuthClient {
    var currentSession: Session? { Fixture.session }
    var session: Session {
        get async throws {
            await Task.yield()
            if let verify = Fixture.verifySession { return try verify() }
            guard let currentSession else { throw FixtureError.unavailable }
            return currentSession
        }
    }
}

@MainActor private struct SupabaseClient {
    let auth = AuthClient()
    var endpoint: URL?
    var bearer: String?

    func rpc(_ name: String, params: NativeTikTokCompletionReceiptParameters) -> ReceiptRequest {
        let encoded = try! JSONEncoder().encode(params)
        let body = try! JSONSerialization.jsonObject(with: encoded) as! [String: Any]
        precondition(Set(body.keys) == Set(
            params.p_expected_target_connection_id == nil
                ? ["p_state_hash", "p_expected_scopes"]
                : ["p_state_hash", "p_expected_scopes", "p_expected_target_connection_id"]
        ), "Resume must send only the saved digest, exact scopes and optional pinned target.")
        Fixture.reads.append(.init(
            method: name, hash: body["p_state_hash"] as! String, scopes: body["p_expected_scopes"] as! [String],
            target: (body["p_expected_target_connection_id"] as? String).flatMap(UUID.init(uuidString:)),
            backend: endpoint!, token: bearer!
        ))
        return ReceiptRequest()
    }
}

@MainActor private struct ReceiptRequest {
    struct Response<T> { let value: T }

    func execute<T: Decodable>() async throws -> Response<T> {
        let result = Fixture.response
        await Task.yield()
        await Fixture.beforeReceipt?()
        return Response(value: try JSONDecoder().decode(T.self, from: result.get()))
    }
}

@MainActor private enum CosignBackend {
    static var authBackendURL: URL? { Fixture.activeBackend }
    static var client: SupabaseClient { get throws { SupabaseClient() } }
    static func client(accessToken: String, session: URLSession) throws -> SupabaseClient {
        precondition(session.configuration.timeoutIntervalForRequest == 2.5)
        return SupabaseClient(endpoint: Fixture.activeBackend, bearer: accessToken)
    }
}

private typealias CFDictionary = [String: Any]
private typealias CFTypeRef = Any
private let kSecClass = "class"
private let kSecClassGenericPassword = "generic-password"
private let kSecAttrService = "service"
private let kSecAttrAccount = "account"
private let kSecValueData = "data"
private let kSecAttrAccessible = "accessibility"
private let kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly = "device-only"
private let kSecReturnData = "return-data"
private let kSecMatchLimit = "match-limit"
private let kSecMatchLimitOne = "one"
private let errSecSuccess = 0
private let errSecItemNotFound = -25_300

private func keychainKey(_ query: CFDictionary) -> String {
    "\(query[kSecAttrService] as! String)/\(query[kSecAttrAccount] as! String)"
}

@MainActor private func SecItemCopyMatching(_ query: CFDictionary, _ value: inout CFTypeRef?) -> Int {
    value = Fixture.keychain[keychainKey(query)]
    return value == nil ? errSecItemNotFound : errSecSuccess
}

@MainActor private func SecItemAdd(_ query: CFDictionary, _: CFTypeRef?) -> Int {
    precondition(query[kSecAttrAccessible] as? String == kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly)
    let key = keychainKey(query)
    guard Fixture.keychain[key] == nil else { return -25_299 }
    Fixture.keychain[key] = query[kSecValueData] as? Data
    return errSecSuccess
}

@MainActor private func SecItemDelete(_ query: CFDictionary) -> Int {
    Fixture.keychain.removeValue(forKey: keychainKey(query)) == nil ? errSecItemNotFound : errSecSuccess
}

@main @MainActor private enum TikTokSavedSetupTests {
    static func main() async throws {
        try await recordScoping()
        try await readOutcomes()
        try await campaignTarget()
        try await sessionFences()
        print("TikTok saved setup recovery checks passed.")
    }

    static func check(_ condition: Bool, _ message: String) {
        precondition(condition, message)
    }

    static func resume(
        _ scope: NativeTikTokSetupScope, owner: UUID = Fixture.owner, allowed: Set<UUID>? = nil
    ) async -> NativeTikTokConnectionOutcome? {
        await NativeTikTokConnectionService.resumeSavedSetup(scope: scope, expectedOwnerID: owner, allowedTargetIDs: allowed)
    }

    static func recordScoping() async throws {
        Fixture.reset()
        let profile = Fixture.saved(.profile)
        let profileStore = Fixture.store(.profile)
        try profileStore.save(profile)
        try Fixture.store(.performance).save(Fixture.saved(.performance, target: Fixture.target))
        try Fixture.store(.campaign(Fixture.deal)).save(Fixture.saved(.campaign(Fixture.deal), target: Fixture.target))
        check(try profileStore.load() == profile, "The real Keychain record must round-trip.")
        check(try Fixture.store(.profile, owner: Fixture.otherOwner).load() == nil, "Owner isolation")
        check(try Fixture.store(.profile, backend: Fixture.otherBackend).load() == nil, "Backend isolation")
        check(try Fixture.store(.campaign(Fixture.otherDeal)).load() == nil, "Deal isolation")
        check(Fixture.keychain.count == 3, "Profile, Performance and campaign use separate keys.")
        try profileStore.clear(Fixture.saved(.profile, hash: String(repeating: "cd", count: 32)))
        check(try profileStore.load() == profile, "Clearing a stale record cannot delete the current digest.")
        let now = Date.now
        check(Fixture.saved(.profile, savedAt: now - 780).canResume(in: .profile, sessionID: Fixture.sessionID, now: now),
              "Keep the last possible server completion receipt until the local 13-minute boundary.")
        check(!Fixture.saved(.profile, savedAt: now - 781).canResume(in: .profile, sessionID: Fixture.sessionID, now: now),
              "Expired saved setup is ineligible.")
        check(!Fixture.saved(.profile, savedAt: now + 1).canResume(in: .profile, sessionID: Fixture.sessionID, now: now),
              "Future-dated setup is ineligible.")
        check(!Fixture.saved(.profile, target: Fixture.target).canResume(in: .profile, sessionID: Fixture.sessionID),
              "Profile setup cannot acquire a reauthorization target.")
        check(!Fixture.saved(.campaign(Fixture.deal)).canResume(in: .campaign(Fixture.deal), sessionID: Fixture.sessionID),
              "Campaign setup cannot restore without its pinned target.")
        Fixture.activeBackend = Fixture.otherBackend
        check(await resume(.profile) == nil && Fixture.reads.isEmpty, "Changing backend cannot read the old setup.")
        Fixture.activeBackend = Fixture.backend
        check(await resume(.profile, owner: Fixture.otherOwner) == nil && Fixture.reads.isEmpty, "Wrong owner cannot check a setup.")
        check(!NativeTikTokConnectionService.discardSavedSetup(scope: .profile, expectedOwnerID: Fixture.otherOwner),
              "Wrong owner cannot discard a setup.")
        check(NativeTikTokConnectionService.discardSavedSetup(scope: .profile, expectedOwnerID: Fixture.owner),
              "Owner can discard the local setup.")
        check(try profileStore.load() == nil && Fixture.keychain.count == 2, "Discard affects only the exact key.")
        for bad in [Fixture.saved(.profile, hash: Fixture.digest.uppercased()), Fixture.saved(.profile, hash: "raw-state"),
                    Fixture.saved(.profile, savedAt: Date.now - 781)] {
            try profileStore.save(bad)
            check(await resume(.profile) == nil, "Malformed or expired setup should be rejected locally.")
            check(try profileStore.load() == nil && Fixture.reads.isEmpty, "Invalid setup cannot reach the server.")
        }
    }

    static func readOutcomes() async throws {
        Fixture.reset()
        let store = Fixture.store(.profile)
        let saved = Fixture.saved(.profile)
        try store.save(saved)
        for status in ["pending", "processing", "unknown"] {
            Fixture.respond(status)
            check(await resume(.profile) == .completionUnconfirmed, "An unresolved receipt stays unconfirmed.")
            check(try store.load() == saved, "Preserve the exact original digest and timestamp.")
        }
        Fixture.response = .failure(PostgrestError(code: "PGRST202"))
        check(await resume(.profile) == .completionUnconfirmed, "An older schema must preserve the receipt.")
        Fixture.response = .failure(FixtureError.unavailable)
        check(await resume(.profile) == .completionUnconfirmed, "A network failure must preserve the receipt.")
        check(try store.load() == saved, "Unconfirmed results must leave the stored setup unchanged.")
        let bearer = Fixture.session!.accessToken
        check(Fixture.reads == Array(repeating: .init(
            method: "get_my_tiktok_oauth_completion_receipt", hash: Fixture.digest, scopes: ["user.info.basic"],
            target: nil, backend: Fixture.backend, token: bearer
        ), count: 5), "Each resume issues only one original owner-authenticated read RPC.")
        for status in ["failed", "cancelled", "unavailable"] {
            if try store.load() == nil { try store.save(saved) }
            Fixture.respond(status)
            check(await resume(.profile) == .failed, "Definitive failure should release the local record.")
            check(try store.load() == nil, "Definitive terminal receipt should clear the exact saved setup.")
        }
        try store.save(saved)
        Fixture.respond("completed", connectionID: Fixture.target)
        check(await resume(.profile) == .recoveredConnection(connectionID: Fixture.target), "First link uses the connection ID from its exact receipt.")
        check(try store.load() == nil, "A confirmed first link clears the setup without reopening TikTok.")
    }

    static func campaignTarget() async throws {
        Fixture.reset()
        let scope = NativeTikTokSetupScope.campaign(Fixture.deal)
        let store = Fixture.store(scope)
        let saved = Fixture.saved(scope, target: Fixture.target)
        try store.save(saved)
        check(await resume(.campaign(Fixture.otherDeal), allowed: [Fixture.target]) == nil, "No receipt for another deal.")
        check(await resume(scope) == nil && Fixture.reads.isEmpty, "Wait for authorized target context.")
        check(try store.load() == saved, "Missing target context must preserve setup.")
        Fixture.respond("completed", connectionID: Fixture.otherTarget)
        check(await resume(scope, allowed: [Fixture.target]) == .completionUnconfirmed, "Substituted result must fail closed.")
        check(try store.load() == saved, "A mismatched reply cannot settle the original setup.")
        Fixture.respond("completed", connectionID: Fixture.target)
        check(await resume(scope, allowed: [Fixture.target]) == .recoveredConnection(connectionID: Fixture.target),
              "Exact targeted recovery succeeds through the receipt alone.")
        check(Fixture.reads.count == 2 && Fixture.reads.allSatisfy {
            $0.method == "get_my_tiktok_oauth_completion_receipt" && $0.hash == Fixture.digest
                && $0.target == Fixture.target && $0.scopes == ["user.info.basic", "video.list"]
        }, "Both campaign checks must send the fixed target and only approved read scopes.")
        check(try store.load() == nil, "Successful recovery clears the original setup.")
        try store.save(saved)
        check(await resume(scope, allowed: [Fixture.otherTarget]) == .failed && Fixture.reads.count == 2,
              "A target no longer authorized for this deal must be rejected without a request.")
        check(try store.load() == nil, "A no-longer-authorized target cannot be resumed later.")
    }

    static func sessionFences() async throws {
        Fixture.reset()
        let store = Fixture.store(.performance)
        let saved = Fixture.saved(.performance, target: Fixture.target)
        try store.save(saved)
        Fixture.session = Fixture.session(id: nil)
        check(await resume(.performance) == nil && Fixture.reads.isEmpty, "Require a verifiable session ID.")
        check(try store.load() == saved, "An unverified session cannot modify another session's setup.")
        Fixture.session = Fixture.session()
        Fixture.verifySession = { throw FixtureError.unavailable }
        check(await resume(.performance) == .signInRequired && Fixture.reads.isEmpty, "Failed session refresh issues no receipt.")
        check(try store.load() == saved, "Session refresh failure cannot clear the setup.")
        let originalSession = Fixture.session()
        Fixture.verifySession = {
            Fixture.session = Fixture.session(id: Fixture.otherSessionID)
            return originalSession
        }
        check(await resume(.performance) == .signInRequired && Fixture.reads.isEmpty,
              "A same-owner replacement during session refresh cannot dispatch the stale request.")
        check(try store.load() == saved, "An old session at dispatch cannot settle the setup.")
        Fixture.verifySession = nil
        Fixture.session = originalSession
        Fixture.respond("completed", connectionID: Fixture.target)
        Fixture.beforeReceipt = {
            Fixture.session = Fixture.session(id: Fixture.otherSessionID)
        }
        check(await resume(.performance) == .signInRequired, "Same-owner replacement must fence delayed receipt results.")
        check(try store.load() == saved, "An old request cannot settle a record after session replacement.")
        check(await resume(.performance) == nil && Fixture.reads.count == 1, "A new same-owner session cannot read the old digest.")
        check(try store.load() == nil, "An obsolete setup can be cleared only locally.")

        Fixture.reset()
        try store.save(saved)
        let refreshed = Fixture.session(tokenVersion: 2)
        Fixture.verifySession = {
            Fixture.session = refreshed
            return refreshed
        }
        Fixture.beforeReceipt = {
            Fixture.session = Fixture.session(tokenVersion: 3)
            check(await resume(.performance) == .completionUnconfirmed, "Concurrent read must stay serialized.")
            check(!NativeTikTokConnectionService.discardSavedSetup(scope: .performance, expectedOwnerID: Fixture.owner),
                  "Discard cannot race the read.")
        }
        Fixture.respond("completed", connectionID: Fixture.target)
        check(await resume(.performance) == .recoveredConnection(connectionID: Fixture.target),
              "Token rotation for the same session still allows exact recovery.")
        check(Fixture.reads.count == 1 && Fixture.reads[0].token == refreshed.accessToken,
              "Read with the refreshed token captured before the RPC.")
        check(try store.load() == nil, "Only the exact confirmed setup settles after token rotation.")
    }
}
