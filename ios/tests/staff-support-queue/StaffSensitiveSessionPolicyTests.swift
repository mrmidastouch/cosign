import Foundation

@main
struct StaffSensitiveSessionPolicyTests {
    static func main() {
        let owner = UUID(uuidString: "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa")!
        let otherOwner = UUID(uuidString: "bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb")!
        let aal1 = StaffSensitiveSessionSnapshot(ownerID: owner, accessToken: token(assurance: "aal1"))
        let aal2 = StaffSensitiveSessionSnapshot(ownerID: owner, accessToken: token(assurance: "aal2"))
        let sameAAL2 = StaffSensitiveSessionSnapshot(ownerID: owner, accessToken: token(assurance: "aal2"))
        let otherAAL2 = StaffSensitiveSessionSnapshot(ownerID: otherOwner, accessToken: token(assurance: "aal2"))
        let unknownAAL = StaffSensitiveSessionSnapshot(ownerID: owner, accessToken: "not-a-jwt")

        expect(!shouldInvalidate("INITIAL_SESSION", previous: nil, next: aal2),
               "Initial session delivery should only seed the snapshot")
        expect(shouldInvalidate("SIGNED_IN", previous: aal2, next: sameAAL2),
               "Signing in again to the same account must revalidate staff access")
        expect(shouldInvalidate("TOKEN_REFRESHED", previous: aal2, next: aal1),
               "A refreshed token with reduced MFA assurance must clear private data")
        expect(shouldInvalidate("MFA_CHALLENGE_VERIFIED", previous: aal1, next: aal2),
               "MFA verification must reload data under the stronger session")
        expect(shouldInvalidate("TOKEN_REFRESHED", previous: aal2, next: otherAAL2),
               "An account change must clear private data")
        expect(shouldInvalidate("TOKEN_REFRESHED", previous: aal2, next: unknownAAL),
               "An unreadable assurance claim must fail closed")
        expect(!shouldInvalidate("TOKEN_REFRESHED", previous: aal2, next: sameAAL2),
               "An ordinary token refresh must not close a same-assurance case")
        expect(shouldInvalidate("FUTURE_AUTH_EVENT", previous: aal2, next: sameAAL2),
               "Unknown auth events should fail closed")

        print("Staff sensitive-session revalidation policy checks passed.")
    }

    private static func token(assurance: String) -> String {
        let payload = Data("{\"aal\":\"\(assurance)\"}".utf8)
            .base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
        return "header.\(payload).signature"
    }

    private static func shouldInvalidate(
        _ event: String,
        previous: StaffSensitiveSessionSnapshot?,
        next: StaffSensitiveSessionSnapshot
    ) -> Bool {
        StaffSensitiveSessionRefreshPolicy.shouldInvalidatePrivateContent(
            event: event,
            previous: previous,
            next: next
        )
    }

    private static func expect(_ condition: @autoclosure () -> Bool, _ message: String) {
        guard condition() else {
            fputs("FAILED: \(message)\n", stderr)
            exit(1)
        }
    }
}
