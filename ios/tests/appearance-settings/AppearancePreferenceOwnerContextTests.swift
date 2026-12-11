import Foundation

@main
enum AppearancePreferenceOwnerContextTests {
    static func main() {
        let firstOwner = UUID()
        let secondOwner = UUID()
        let firstSave = UUID()
        let secondSave = UUID()

        precondition(AppearancePreferenceOwnerContext.mayApply(
            expectedOwnerID: firstOwner,
            activeOwnerID: firstOwner
        ))
        precondition(!AppearancePreferenceOwnerContext.mayApply(
            expectedOwnerID: firstOwner,
            activeOwnerID: secondOwner
        ))
        precondition(!AppearancePreferenceOwnerContext.mayApply(
            expectedOwnerID: firstOwner,
            activeOwnerID: nil
        ))

        precondition(!AppearancePreferenceOwnerContext.requiresReset(
            activeOwnerID: firstOwner,
            loadedOwnerID: firstOwner
        ))
        precondition(AppearancePreferenceOwnerContext.requiresReset(
            activeOwnerID: secondOwner,
            loadedOwnerID: firstOwner
        ))
        precondition(AppearancePreferenceOwnerContext.requiresReset(
            activeOwnerID: nil,
            loadedOwnerID: firstOwner
        ))
        precondition(AppearancePreferenceOwnerContext.requiresReset(
            activeOwnerID: firstOwner,
            loadedOwnerID: nil
        ))

        precondition(AppearancePreferenceOwnerContext.saveAttemptMayFinish(
            requestID: firstSave,
            activeRequestID: firstSave
        ))
        precondition(!AppearancePreferenceOwnerContext.saveAttemptMayFinish(
            requestID: firstSave,
            activeRequestID: secondSave
        ), "A stale save must not clear a newer account's saving state.")

        print("Appearance preference owner-context tests passed.")
    }
}
