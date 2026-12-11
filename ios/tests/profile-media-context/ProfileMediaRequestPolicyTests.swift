import Foundation

private func expect(_ condition: @autoclosure () -> Bool, _ message: String) {
    guard condition() else {
        fputs("FAIL: \(message)\n", stderr)
        exit(1)
    }
}

@main
private struct ProfileMediaRequestPolicyTests {
    static func main() {
        let profileID = UUID()
        let actorID = UUID()
        let uploadID = UUID()

        expect(ProfileMediaRequestPolicy.responseBelongsToCurrentContext(
            requestGeneration: 8, currentGeneration: 8,
            requestProfileID: profileID, currentProfileID: profileID,
            requestActorID: actorID, currentActorID: actorID, authenticatedActorID: actorID,
            requestID: uploadID, currentRequestID: uploadID
        ), "The active media response should apply")

        expect(!ProfileMediaRequestPolicy.responseBelongsToCurrentContext(
            requestGeneration: 8, currentGeneration: 9,
            requestProfileID: profileID, currentProfileID: profileID,
            requestActorID: actorID, currentActorID: actorID, authenticatedActorID: actorID,
            requestID: uploadID, currentRequestID: uploadID
        ), "An older media request generation must be ignored")

        expect(!ProfileMediaRequestPolicy.responseBelongsToCurrentContext(
            requestGeneration: 8, currentGeneration: 8,
            requestProfileID: profileID, currentProfileID: UUID(),
            requestActorID: actorID, currentActorID: actorID, authenticatedActorID: actorID,
            requestID: uploadID, currentRequestID: uploadID
        ), "A response for another profile must be ignored")

        expect(!ProfileMediaRequestPolicy.responseBelongsToCurrentContext(
            requestGeneration: 8, currentGeneration: 8,
            requestProfileID: profileID, currentProfileID: profileID,
            requestActorID: actorID, currentActorID: actorID, authenticatedActorID: UUID(),
            requestID: uploadID, currentRequestID: uploadID
        ), "A response must be ignored if the live signed-in actor changed, even while editor state is stale")

        expect(!ProfileMediaRequestPolicy.responseBelongsToCurrentContext(
            requestGeneration: 8, currentGeneration: 8,
            requestProfileID: profileID, currentProfileID: profileID,
            requestActorID: actorID, currentActorID: actorID, authenticatedActorID: nil,
            requestID: uploadID, currentRequestID: uploadID
        ), "A response must not apply after sign-out")

        expect(!ProfileMediaRequestPolicy.responseBelongsToCurrentContext(
            requestGeneration: 8, currentGeneration: 8,
            requestProfileID: profileID, currentProfileID: profileID,
            requestActorID: actorID, currentActorID: actorID, authenticatedActorID: actorID,
            requestID: uploadID, currentRequestID: UUID()
        ), "A response for a replaced upload plan must be ignored")

        expect(ProfileMediaRequestPolicy.responseBelongsToCurrentContext(
            requestGeneration: 8, currentGeneration: 8,
            requestProfileID: profileID, currentProfileID: profileID,
            requestActorID: actorID, currentActorID: actorID, authenticatedActorID: actorID
        ), "A preview request without an upload plan should match the profile context")

        print("Profile media stale-response checks passed.")
    }
}
