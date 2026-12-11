import Foundation

@main
enum BrandProfileAuthContextPolicyTests {
    static func main() {
        let firstActor = UUID(uuidString: "00000000-0000-0000-0000-000000000001")!
        let secondActor = UUID(uuidString: "00000000-0000-0000-0000-000000000002")!

        precondition(!ProfileEditorAuthContextPolicy.shouldReset(
            isInitialSession: true, previousActorID: nil, nextActorID: firstActor
        ), "The initial session event must not race the editor's own profile load.")
        precondition(!ProfileEditorAuthContextPolicy.shouldReset(
            isInitialSession: false, previousActorID: firstActor, nextActorID: firstActor
        ), "A same-account token refresh should preserve the current profile editor.")
        precondition(ProfileEditorAuthContextPolicy.shouldReset(
            isInitialSession: false, previousActorID: firstActor, nextActorID: secondActor
        ), "Switching accounts must clear and reload Brand profile state.")
        precondition(ProfileEditorAuthContextPolicy.shouldReset(
            isInitialSession: false, previousActorID: firstActor, nextActorID: nil
        ), "Signing out must clear the previous account's Brand profile state.")
        precondition(ProfileEditorAuthContextPolicy.shouldReset(
            isInitialSession: false, previousActorID: nil, nextActorID: firstActor
        ), "Signing into an account while the editor remains open must load its profile.")
        precondition(!ProfileEditorAuthContextPolicy.shouldReset(
            isInitialSession: false, previousActorID: nil, nextActorID: nil
        ), "An unchanged signed-out state must not trigger repeated resets.")

        print("Brand profile auth-context policy tests passed.")
    }
}
