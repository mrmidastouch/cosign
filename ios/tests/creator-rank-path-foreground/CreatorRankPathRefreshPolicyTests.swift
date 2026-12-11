import Foundation

@main
private enum CreatorRankPathRefreshPolicyTests {
    static func main() {
        let creatorA = UUID(uuidString: "00000000-0000-0000-0000-000000000001")!
        let creatorB = UUID(uuidString: "00000000-0000-0000-0000-000000000002")!

        precondition(CreatorRankPathOwnerPolicy.matchesOwner(
            expectedOwnerID: creatorA, authenticatedOwnerID: creatorA
        ))
        precondition(!CreatorRankPathOwnerPolicy.matchesOwner(
            expectedOwnerID: creatorA, authenticatedOwnerID: creatorB
        ), "Rank reads must stop when another Creator is signed in.")
        precondition(!CreatorRankPathOwnerPolicy.matchesOwner(
            expectedOwnerID: creatorA, authenticatedOwnerID: nil
        ), "Rank reads must stop after sign-out.")
        precondition(CreatorRankPathOwnerPolicy.acceptsResult(
            requestGeneration: 2, currentGeneration: 2,
            requestOwnerID: creatorA, currentOwnerID: creatorA, loadedOwnerID: creatorA
        ))
        precondition(!CreatorRankPathOwnerPolicy.acceptsResult(
            requestGeneration: 1, currentGeneration: 2,
            requestOwnerID: creatorA, currentOwnerID: creatorA, loadedOwnerID: creatorA
        ), "A superseded rank read cannot update the page.")
        precondition(!CreatorRankPathOwnerPolicy.acceptsResult(
            requestGeneration: 2, currentGeneration: 2,
            requestOwnerID: creatorA, currentOwnerID: creatorB, loadedOwnerID: creatorB
        ), "A previous Creator's rank balance cannot appear in the next Creator's page.")
        precondition(!CreatorRankPathOwnerPolicy.acceptsResult(
            requestGeneration: 2, currentGeneration: 2,
            requestOwnerID: creatorA, currentOwnerID: nil, loadedOwnerID: nil
        ))
        precondition(CreatorRankPathOwnerPolicy.ownerChanged(
            nextOwnerID: creatorB, loadedOwnerID: creatorA
        ))
        precondition(CreatorRankPathOwnerPolicy.ownerChanged(
            nextOwnerID: nil, loadedOwnerID: creatorA
        ))
        precondition(!CreatorRankPathOwnerPolicy.ownerChanged(
            nextOwnerID: creatorA, loadedOwnerID: creatorA
        ))

        precondition(CreatorRankPathRefreshPolicy.shouldRefreshOnForeground(
            wasActive: false, isActive: true
        ), "Returning to the foreground must refresh rank progress.")
        precondition(!CreatorRankPathRefreshPolicy.shouldRefreshOnForeground(
            wasActive: true, isActive: true
        ), "An already-active app must not trigger a duplicate foreground refresh.")
        precondition(!CreatorRankPathRefreshPolicy.shouldRefreshOnForeground(
            wasActive: true, isActive: false
        ), "Moving to the background must not load rank progress.")
        precondition(!CreatorRankPathRefreshPolicy.shouldRefreshOnForeground(
            wasActive: false, isActive: false
        ), "Inactive transitions must not load rank progress.")

        print("Creator rank path foreground refresh checks passed.")
    }
}
