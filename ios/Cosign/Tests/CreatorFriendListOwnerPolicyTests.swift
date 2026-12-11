import Foundation

@main
enum CreatorFriendListOwnerPolicyTests {
    static func main() {
        let ownerID = UUID(uuidString: "00000000-0000-0000-0000-000000000001")!
        let nextOwnerID = UUID(uuidString: "00000000-0000-0000-0000-000000000002")!

        precondition(CreatorFriendListOwnerPolicy.accepts(
            expectedOwnerID: ownerID,
            displayedOwnerID: ownerID,
            authenticatedOwnerID: ownerID
        ))
        precondition(!CreatorFriendListOwnerPolicy.accepts(
            expectedOwnerID: ownerID,
            displayedOwnerID: ownerID,
            authenticatedOwnerID: nextOwnerID
        ), "A delayed list response must not commit after the authenticated Creator changes.")
        precondition(!CreatorFriendListOwnerPolicy.accepts(
            expectedOwnerID: ownerID,
            displayedOwnerID: nextOwnerID,
            authenticatedOwnerID: ownerID
        ), "A prior Creator's result must not commit after the screen changes owners.")
        precondition(!CreatorFriendListOwnerPolicy.accepts(
            expectedOwnerID: ownerID,
            displayedOwnerID: ownerID,
            authenticatedOwnerID: nil
        ), "Unverified account access must fail closed for private friend rows.")

        print("Creator friend list owner-scope checks passed.")
    }
}
