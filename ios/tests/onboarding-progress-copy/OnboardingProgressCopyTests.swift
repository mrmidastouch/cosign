import Foundation

@main
enum OnboardingProgressCopyTests {
    static func main() {
        precondition(
            OnboardingProgressCopy.brandSavedMessage(workEmailVerificationAvailable: true)
                == "Your profile is saved. Verify your work email to finish setup."
        )
        precondition(
            OnboardingProgressCopy.brandSavedMessage(workEmailVerificationAvailable: false)
                == "Your profile is saved. Work-email verification isn’t available yet."
        )
        print("Onboarding progress copy checks passed.")
    }
}
