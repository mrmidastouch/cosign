import Foundation

@main
enum NativeEmailAuthEntryPolicyTests {
    static func main() {
        precondition(
            NativeEmailAuthEntryPolicy.shouldShowSignupFormDirectly(
                canSignInWithApple: false,
                canSignInWithGoogle: false,
                canSignInWithEmail: false,
                canCreateAccount: true
            ),
            "Signup-only configuration should go straight to the usable account form."
        )
        precondition(
            NativeEmailAuthEntryPolicy.signupReturnDestination(
                canSignInWithApple: false,
                canSignInWithGoogle: false,
                canSignInWithEmail: false
            ) == nil,
            "A signup-only setup must not expose a sign-in destination that cannot work."
        )
        precondition(
            !NativeEmailAuthEntryPolicy.shouldShowSignupFormDirectly(
                canSignInWithApple: false,
                canSignInWithGoogle: false,
                canSignInWithEmail: true,
                canCreateAccount: true
            ),
            "Email sign-in should remain the first route when it is available."
        )
        precondition(
            NativeEmailAuthEntryPolicy.signupReturnDestination(
                canSignInWithApple: false,
                canSignInWithGoogle: false,
                canSignInWithEmail: true
            ) == .emailForm,
            "Returning from signup should open an enabled email sign-in form."
        )
        precondition(
            NativeEmailAuthEntryPolicy.signupReturnDestination(
                canSignInWithApple: false,
                canSignInWithGoogle: true,
                canSignInWithEmail: false
            ) == .providerChoices,
            "Google-only sign-in should return to provider choices, not email credentials."
        )
        precondition(
            NativeEmailAuthEntryPolicy.signupReturnDestination(
                canSignInWithApple: true,
                canSignInWithGoogle: false,
                canSignInWithEmail: false
            ) == .providerChoices,
            "Apple-only sign-in should return to provider choices, not email credentials."
        )
        precondition(
            !NativeEmailAuthEntryPolicy.shouldShowSignupFormDirectly(
                canSignInWithApple: false,
                canSignInWithGoogle: false,
                canSignInWithEmail: false,
                canCreateAccount: false
            ),
            "Unavailable account creation must not open a dead-end signup form."
        )
        let mismatch = "Email or password doesn’t match. Try again or reset your password."
        precondition(
            NativeEmailSignInErrorCopyPolicy.message(
                mismatch,
                recoveryEnabled: true,
                googleSignInAvailable: true,
                appleSignInAvailable: true
            ) == "Email or password doesn’t match. Try again or reset your password. If you usually sign in with Google or Apple, go back to sign-in choices and choose that provider.",
            "Credential errors should direct Google/Apple users to the method chooser without saying whether an account exists."
        )
        precondition(
            NativeEmailSignInErrorCopyPolicy.message(
                mismatch,
                recoveryEnabled: false,
                googleSignInAvailable: true,
                appleSignInAvailable: false
            ) == "Email or password doesn’t match. Check your details and try again. If you usually sign in with Google, go back to sign-in choices and choose Google.",
            "Provider guidance should respect available sign-in methods and the disabled password-recovery gate."
        )
        precondition(
            NativeEmailSignInErrorCopyPolicy.message(
                mismatch,
                recoveryEnabled: true,
                googleSignInAvailable: false,
                appleSignInAvailable: true
            ) == "Email or password doesn’t match. Try again or reset your password. If you usually sign in with Apple, go back to sign-in choices and choose Apple.",
            "Apple-only sign-in should name the available provider and return route."
        )
        precondition(
            NativeEmailSignInErrorCopyPolicy.message(
                "Too many attempts. Wait a few minutes, then try again.",
                recoveryEnabled: true,
                googleSignInAvailable: true,
                appleSignInAvailable: true
            ) == "Too many attempts. Wait a few minutes, then try again.",
            "Provider guidance belongs on credential mismatch copy, not unrelated auth failures."
        )

        let backendURL = URL(string: "HTTPS://Project.Example:443/auth/v1/signup/path")!
        let backendScope = NativeEmailSignupConfirmationPolicy.scope(for: backendURL)
        precondition(
            backendScope == "https://project.example",
            "The signup scope should normalize scheme, host, and default port, and drop paths."
        )
        precondition(
            NativeEmailSignupConfirmationPolicy.canResume(
                storedScope: "https://project.example",
                backendScope: NativeEmailSignupConfirmationPolicy.scope(
                    for: URL(string: "https://PROJECT.example:443/another/path")!
                ),
                signupEnabled: true
            ),
            "A confirmation link should resume for the same canonical backend origin."
        )
        precondition(
            !NativeEmailSignupConfirmationPolicy.canResume(
                storedScope: "https://project.example",
                backendScope: NativeEmailSignupConfirmationPolicy.scope(
                    for: URL(string: "https://other.example/auth/v1")!
                ),
                signupEnabled: true
            ),
            "A confirmation link must not resume against a different backend."
        )
        precondition(
            !NativeEmailSignupConfirmationPolicy.canResume(
                storedScope: "https://project.example",
                backendScope: "https://project.example",
                signupEnabled: false
            ),
            "The signup feature gate must be checked before resuming confirmation."
        )
        precondition(
            !NativeEmailSignupConfirmationPolicy.canResume(
                storedScope: "",
                backendScope: "https://project.example",
                signupEnabled: true
            ),
            "A missing stored backend marker must fail closed."
        )
        precondition(
            !NativeEmailSignupConfirmationPolicy.canResume(
                storedScope: "https://project.example",
                backendScope: nil,
                signupEnabled: true
            ),
            "A missing configured backend must fail closed."
        )
        precondition(
            NativeEmailSignupConfirmationPolicy.scope(
                for: URL(string: "https://user:secret@project.example/auth/v1")!
            ) == nil,
            "Backend scope derivation must reject URLs containing credentials."
        )
        precondition(
            NativeEmailSignupConfirmationPolicy.normalizedEmail("  creator@example.test \n")
                == "creator@example.test",
            "Signup confirmation should trim surrounding whitespace from valid email addresses."
        )
        precondition(
            NativeEmailSignupConfirmationPolicy.normalizedEmail("not-an-email") == nil
                && NativeEmailSignupConfirmationPolicy.normalizedEmail("creator @example.test") == nil
                && NativeEmailSignupConfirmationPolicy.normalizedEmail(" \n ") == nil,
            "Signup confirmation should reject malformed, embedded-whitespace, and empty addresses."
        )
        print("Native email-auth route policy checks passed.")
    }
}
