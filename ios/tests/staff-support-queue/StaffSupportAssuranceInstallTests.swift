import Foundation

private final class MemoryAuthStorage: AuthLocalStorage {
    private var values: [String: Data] = [:]

    func store(key: String, value: Data) throws { values[key] = value }
    func retrieve(key: String) throws -> Data? { values[key] }
    func remove(key: String) throws { values.removeValue(forKey: key) }
}

@main
struct StaffSupportAssuranceInstallTests {
    static func main() throws {
        let owner = UUID(uuidString: "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa")!
        let otherOwner = UUID(uuidString: "bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb")!
        let sessionID = UUID(uuidString: "cccccccc-cccc-4ccc-8ccc-cccccccccccc")!
        let previousSessionID = UUID(uuidString: "dddddddd-dddd-4ddd-8ddd-dddddddddddd")!
        let storageKey = "auth-session"

        let current = session(owner: owner, sessionID: sessionID, aal: "aal1")
        let verified = session(owner: owner, sessionID: sessionID, aal: "aal2", refreshToken: "rotated-refresh")
        let expected = EmailAuthService.recoveryIdentity(current)

        do {
            let (storage, appStorage) = appStorage(seed: current, key: storageKey)
            expect(try! appStorage.installStaffAssurance(verified, key: storageKey, expected: expected),
                   "same owner and same Auth session should accept an unexpired AAL2 result")
            expect(try! storedSession(storage, key: storageKey) == verified,
                   "accepted verification should persist the returned session")
        }

        reject(
            current: current,
            verified: session(owner: otherOwner, sessionID: sessionID, aal: "aal2"),
            expected: expected,
            key: storageKey,
            message: "different owner must be rejected"
        )
        reject(
            current: current,
            verified: session(owner: owner, sessionID: previousSessionID, aal: "aal2"),
            expected: expected,
            key: storageKey,
            message: "a prior same-user Auth session must be rejected"
        )
        reject(
            current: current,
            verified: session(owner: owner, sessionID: sessionID, aal: "aal2", expired: true),
            expected: expected,
            key: storageKey,
            message: "expired AAL2 result must be rejected"
        )
        reject(
            current: current,
            verified: session(owner: owner, sessionID: sessionID, aal: "aal1"),
            expected: expected,
            key: storageKey,
            message: "AAL1 result must be rejected"
        )

        do {
            let (storage, appStorage) = appStorage(seed: current, key: storageKey)
            let beforeSignOut = try JSONEncoder().encode(current)
            try storage.remove(key: storageKey)
            expect(!(try! appStorage.installStaffAssurance(verified, key: storageKey, expected: expected)),
                   "sign-out before installation must leave no session to elevate")
            expect((try? storage.retrieve(key: storageKey)) == nil,
                   "a rejected post-sign-out verification must not restore a session")
            let verifiedBytes = try JSONEncoder().encode(verified)
            expect(beforeSignOut != verifiedBytes,
                   "test sessions should contain distinct first- and second-factor tokens")
        }

        do {
            let alreadyElevated = session(owner: owner, sessionID: sessionID, aal: "aal2", refreshToken: "existing-refresh")
            let (storage, appStorage) = appStorage(seed: alreadyElevated, key: storageKey)
            let savedBefore = try storage.retrieve(key: storageKey)
            expect(try! appStorage.installStaffAssurance(alreadyElevated, key: storageKey, expected: expected),
                   "a matching already-elevated session should remain valid")
            expect((try? storage.retrieve(key: storageKey)) == savedBefore,
                   "a valid AAL2 session should be preserved byte-for-byte")
        }

        let noSessionIdentity = EmailRecoverySessionPolicy.Identity(ownerID: owner, sessionID: nil)
        do {
            let (storage, appStorage) = appStorage(seed: current, key: storageKey)
            expect(!(try! appStorage.installStaffAssurance(verified, key: storageKey, expected: noSessionIdentity)),
                   "an identity without an Auth session ID must be rejected")
            expect(try! storedSession(storage, key: storageKey) == current,
                   "rejected identity must preserve the first-factor session")
        }

        print("Staff Support assurance session-install checks passed.")
    }

    private static func appStorage(seed session: Session?, key: String) -> (MemoryAuthStorage, AppAuthStorage) {
        let storage = MemoryAuthStorage()
        if let session, let encoded = try? JSONEncoder().encode(session) {
            try? storage.store(key: key, value: encoded)
        }
        return (storage, AppAuthStorage(storage: storage, emailVerifierStorage: MemoryAuthStorage()))
    }

    private static func reject(
        current: Session,
        verified: Session,
        expected: EmailRecoverySessionPolicy.Identity,
        key: String,
        message: String
    ) {
        let (storage, appStorage) = appStorage(seed: current, key: key)
        let before = try? storage.retrieve(key: key)
        expect(!(try! appStorage.installStaffAssurance(verified, key: key, expected: expected)), message)
        expect((try? storage.retrieve(key: key)) == before, "\(message): rejection must preserve stored session")
    }

    private static func storedSession(_ storage: MemoryAuthStorage, key: String) throws -> Session? {
        try storage.retrieve(key: key).map { try JSONDecoder().decode(Session.self, from: $0) }
    }

    private static func session(
        owner: UUID,
        sessionID: UUID,
        aal: String,
        refreshToken: String = "refresh-token",
        expired: Bool = false
    ) -> Session {
        let expiry = Date().addingTimeInterval(expired ? -60 : 3600).timeIntervalSince1970
        let payload = "{\"session_id\":\"\(sessionID.uuidString)\",\"aal\":\"\(aal)\",\"exp\":\(Int(expiry))}"
        let encodedPayload = Data(payload.utf8)
            .base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
        return Session(
            accessToken: "header.\(encodedPayload).signature",
            refreshToken: refreshToken,
            expiresAt: expiry,
            user: User(id: owner)
        )
    }

    private static func expect(_ condition: Bool, _ message: String) {
        guard condition else {
            fputs("FAILED: \(message)\n", stderr)
            exit(1)
        }
    }
}
