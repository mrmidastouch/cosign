import Foundation

@main
private enum ProfileEditorRequestPolicyTests {
    static func main() {
        let creatorID = UUID(uuidString: "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa")!
        let otherActorID = UUID(uuidString: "bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb")!
        let profileID = UUID(uuidString: "cccccccc-cccc-4ccc-8ccc-cccccccccccc")!
        let otherProfileID = UUID(uuidString: "dddddddd-dddd-4ddd-8ddd-dddddddddddd")!

        precondition(ProfileEditorRequestPolicy.actorMatches(
            requestActorID: creatorID, currentActorID: creatorID
        ))
        precondition(!ProfileEditorRequestPolicy.actorMatches(
            requestActorID: creatorID, currentActorID: otherActorID
        ))
        precondition(!ProfileEditorRequestPolicy.actorMatches(
            requestActorID: creatorID, currentActorID: nil
        ))

        precondition(ProfileEditorRequestPolicy.saveMatchesCurrentContext(
            requestProfileID: profileID, currentProfileID: profileID,
            requestActorID: creatorID, currentActorID: creatorID
        ))
        precondition(!ProfileEditorRequestPolicy.saveMatchesCurrentContext(
            requestProfileID: profileID, currentProfileID: otherProfileID,
            requestActorID: creatorID, currentActorID: creatorID
        ))
        precondition(!ProfileEditorRequestPolicy.saveMatchesCurrentContext(
            requestProfileID: profileID, currentProfileID: profileID,
            requestActorID: creatorID, currentActorID: otherActorID
        ))
        precondition(ProfileEditorRequestPolicy.workspaceMatches(
            requestWorkspaceID: profileID, currentWorkspaceID: profileID,
            activeWorkspaceID: profileID
        ))
        precondition(!ProfileEditorRequestPolicy.workspaceMatches(
            requestWorkspaceID: profileID, currentWorkspaceID: profileID,
            activeWorkspaceID: otherProfileID
        ), "A Brand workspace switch must invalidate responses from the previous workspace.")
        precondition(!ProfileEditorRequestPolicy.workspaceMatches(
            requestWorkspaceID: profileID, currentWorkspaceID: otherProfileID,
            activeWorkspaceID: profileID
        ), "A response must still match the selected workspace prop.")
        precondition(!ProfileEditorRequestPolicy.workspaceMatches(
            requestWorkspaceID: profileID, currentWorkspaceID: profileID,
            activeWorkspaceID: nil
        ))

        precondition(ProfileEditorProfileRevisionPolicy.isUsable(1))
        precondition(ProfileEditorProfileRevisionPolicy.isUsable(Int64.max))
        precondition(!ProfileEditorProfileRevisionPolicy.isUsable(0),
                     "An invalid server revision must not enable profile editing or create an unrecoverable save attempt.")
        precondition(!ProfileEditorProfileRevisionPolicy.isUsable(-1))

        precondition(ProfileEditorSavePolicy.canSubmit(
            isReady: true, hasPendingRetry: false, isUploadingMedia: false
        ))
        precondition(ProfileEditorSavePolicy.canSubmit(
            isReady: false, hasPendingRetry: true, isUploadingMedia: false
        ))
        precondition(!ProfileEditorSavePolicy.canSubmit(
            isReady: false, hasPendingRetry: false, isUploadingMedia: false
        ))
        precondition(!ProfileEditorSavePolicy.canSubmit(
            isReady: true, hasPendingRetry: false, isUploadingMedia: true
        ), "Do not save a profile while its new photo or logo is still uploading.")
        precondition(!ProfileEditorSavePolicy.canSubmit(
            isReady: false, hasPendingRetry: true, isUploadingMedia: true
        ), "A media retry must finish before a pending profile save can be retried.")

        let firstSaveRequestID = UUID(uuidString: "eeeeeeee-eeee-4eee-8eee-eeeeeeeeeeee")!
        let duplicateSaveRequestID = UUID(uuidString: "ffffffff-ffff-4fff-8fff-ffffffffffff")!
        let activeSaveRequestID = ProfileEditorSavePolicy.reserveRequestID(
            activeRequestID: nil, requestedRequestID: firstSaveRequestID
        )
        precondition(activeSaveRequestID == firstSaveRequestID)
        precondition(ProfileEditorSavePolicy.reserveRequestID(
            activeRequestID: activeSaveRequestID,
            requestedRequestID: duplicateSaveRequestID
        ) == nil, "A second rapid submit cannot create a new idempotency key for the same revision.")
        precondition(ProfileEditorSavePolicy.reserveRequestID(
            activeRequestID: activeSaveRequestID,
            requestedRequestID: firstSaveRequestID
        ) == nil, "A second retry cannot start while the same request is still in flight.")
        precondition(ProfileEditorSavePolicy.ownsRequest(
            activeRequestID: activeSaveRequestID, requestID: firstSaveRequestID
        ))
        precondition(!ProfileEditorSavePolicy.ownsRequest(
            activeRequestID: activeSaveRequestID, requestID: duplicateSaveRequestID
        ), "An older save completion must not release a newer request's reservation.")
        precondition(!ProfileEditorSavePolicy.canSubmit(
            isReady: true, hasPendingRetry: false, isUploadingMedia: false,
            hasInFlightRequest: true
        ), "Creator and Brand save controls stay closed while a request is in flight.")

        print("Profile editor stale-context and media-save checks passed.")
    }
}
