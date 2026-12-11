import Foundation

@main
enum ProfileEditorDismissalPolicyTests {
    static func main() {
        precondition(!ProfileEditorDismissalPolicy.requiresConfirmation(
            isDirty: false, hasPendingSave: false, hasPendingMedia: false
        ), "A clean editor should close directly")
        precondition(ProfileEditorDismissalPolicy.requiresConfirmation(
            isDirty: true, hasPendingSave: false, hasPendingMedia: false
        ), "Unsaved profile edits must be confirmed before leaving")
        precondition(ProfileEditorDismissalPolicy.requiresConfirmation(
            isDirty: false, hasPendingSave: true, hasPendingMedia: false
        ), "An uncertain save must be explained before leaving")
        precondition(ProfileEditorDismissalPolicy.requiresConfirmation(
            isDirty: false, hasPendingSave: false, hasPendingMedia: true
        ), "A pending photo must be explained before leaving")

        print("Profile editor dismissal policy tests passed.")
    }
}
