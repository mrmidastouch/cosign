import Foundation

@main
enum CreatorPerformanceCachedAccountsRefreshPolicyTests {
    static func main() {
        let creator = UUID(uuidString: "A5118CC9-3A10-4BE6-939B-0137DF11BDC8")!
        let otherCreator = UUID(uuidString: "B5118CC9-3A10-4BE6-939B-0137DF11BDC8")!

        precondition(CreatorPerformanceCachedAccountsRefreshPolicy.shouldPreserve(
            hasCachedAccounts: true,
            expectedOwnerID: creator,
            cachedOwnerID: creator,
            activeOwnerID: creator,
            isAccountChange: false
        ))
        precondition(!CreatorPerformanceCachedAccountsRefreshPolicy.shouldPreserve(
            hasCachedAccounts: true,
            expectedOwnerID: creator,
            cachedOwnerID: creator,
            activeOwnerID: otherCreator,
            isAccountChange: false
        ))
        precondition(!CreatorPerformanceCachedAccountsRefreshPolicy.shouldPreserve(
            hasCachedAccounts: true,
            expectedOwnerID: creator,
            cachedOwnerID: creator,
            activeOwnerID: creator,
            isAccountChange: true
        ))
        precondition(!CreatorPerformanceCachedAccountsRefreshPolicy.shouldPreserve(
            hasCachedAccounts: false,
            expectedOwnerID: creator,
            cachedOwnerID: creator,
            activeOwnerID: creator,
            isAccountChange: false
        ))
        precondition(!CreatorPerformanceCachedAccountsRefreshPolicy.shouldPreserve(
            hasCachedAccounts: true,
            expectedOwnerID: nil,
            cachedOwnerID: creator,
            activeOwnerID: creator,
            isAccountChange: false
        ))

        print("Creator Performance cached-account refresh policy tests passed.")
    }
}
