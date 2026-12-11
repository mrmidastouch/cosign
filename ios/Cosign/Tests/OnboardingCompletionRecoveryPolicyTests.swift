@main
enum OnboardingCompletionRecoveryPolicyTests {
    static func main() {
        precondition(OnboardingCompletionRecoveryPolicy.shouldReloadDraft(
            postgresCode: "40001",
            message: "onboarding_draft_changed"
        ))
        precondition(OnboardingCompletionRecoveryPolicy.shouldReloadDraft(
            postgresCode: "23505",
            message: "onboarding_already_complete"
        ))
        precondition(OnboardingCompletionRecoveryPolicy.shouldReloadDraft(
            postgresCode: "22023",
            message: "brand_onboarding_incomplete"
        ), "A stale Brand review must reload the authoritative draft and verification status.")
        precondition(!OnboardingCompletionRecoveryPolicy.shouldReloadDraft(
            postgresCode: "22023",
            message: "invalid_completion_request"
        ), "Unrelated completion errors must remain visible as errors.")
        precondition(!OnboardingCompletionRecoveryPolicy.shouldReloadDraft(
            postgresCode: "22023",
            message: "creator_onboarding_incomplete"
        ), "Do not mask unrelated Creator completion failures as Brand state changes.")
    }
}
