import Foundation

@main
enum CreatorStripeStatusRefreshPolicyTests {
    static func main() {
        let creator = UUID(uuidString: "A5118CC9-3A10-4BE6-939B-0137DF11BDC8")!
        let otherCreator = UUID(uuidString: "B5118CC9-3A10-4BE6-939B-0137DF11BDC8")!

        precondition(CreatorStripeConnectStatusRefreshPolicy.shouldPreserveCachedStatus(
            expectedOwnerID: creator,
            cachedOwnerID: creator,
            activeOwnerID: creator,
            isAuthenticationFailure: false
        ))
        precondition(!CreatorStripeConnectStatusRefreshPolicy.shouldPreserveCachedStatus(
            expectedOwnerID: creator,
            cachedOwnerID: creator,
            activeOwnerID: otherCreator,
            isAuthenticationFailure: false
        ))
        precondition(!CreatorStripeConnectStatusRefreshPolicy.shouldPreserveCachedStatus(
            expectedOwnerID: creator,
            cachedOwnerID: creator,
            activeOwnerID: nil,
            isAuthenticationFailure: false
        ))
        precondition(!CreatorStripeConnectStatusRefreshPolicy.shouldPreserveCachedStatus(
            expectedOwnerID: creator,
            cachedOwnerID: creator,
            activeOwnerID: creator,
            isAuthenticationFailure: true
        ))
        precondition(!CreatorStripeConnectStatusRefreshPolicy.shouldPreserveCachedStatus(
            expectedOwnerID: nil,
            cachedOwnerID: creator,
            activeOwnerID: creator,
            isAuthenticationFailure: false
        ))

        print("Creator Stripe status refresh policy tests passed.")
    }
}
