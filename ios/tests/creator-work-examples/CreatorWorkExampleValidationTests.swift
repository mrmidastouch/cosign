import Foundation

struct CreatorOnboardingDraftFields {
    let experience: String?
    let campaignTypes: [String]
    let niches: [String]
    let creativeSignature: [String]
    let workExampleURLs: [String]
}

struct BrandOnboardingDraftFields {
    let logoPath: String?
    let workEmail: String?
    let industry: String?
    let website: String?
    let yearsInBusiness: Int?
    let campaignTypes: [String]
}

private func expect(_ condition: @autoclosure () -> Bool, _ message: String) {
    guard condition() else { fatalError(message) }
}

@main
enum CreatorWorkExampleValidationTests {
    static func main() {
        let savedPlaceholders = [
            "https://example.com/creator-qa/work-1",
            "https://example.com/creator-qa/work-2",
            "https://example.com/creator-qa/work-3",
        ]
        let savedDraft = CreatorOnboardingDraftFields(
            experience: "Product videos",
            campaignTypes: ["ugc"],
            niches: ["Beauty"],
            creativeSignature: ["Warm", "Clear", "Playful"],
            workExampleURLs: savedPlaceholders
        )
        let placeholderIssues = OnboardingValidation.creator(savedDraft, screen: "CON-ONB-004")
        expect(savedDraft.workExampleURLs == savedPlaceholders, "Validation must preserve saved draft URLs.")
        expect(placeholderIssues.map(\.field) == [
            "work_example_urls.0",
            "work_example_urls.1",
            "work_example_urls.2",
            "work_example_urls",
        ], "Reserved example.com links must not satisfy the three required links.")
        expect(placeholderIssues.contains(where: {
            $0.field == "work_example_urls.0" && $0.message.contains("example.com is a placeholder")
        }),
               "The field error should explain how to replace a placeholder.")

        let duplicatedWorkDraft = CreatorOnboardingDraftFields(
            experience: "Product videos",
            campaignTypes: ["ugc"],
            niches: ["Beauty"],
            creativeSignature: ["Warm", "Clear", "Playful"],
            workExampleURLs: [
                "https://portfolio.test/work",
                "HTTPS://PORTFOLIO.TEST:443/work",
                "https://portfolio.test/another-work",
            ]
        )
        let duplicatedWorkIssues = OnboardingValidation.creator(
            duplicatedWorkDraft, screen: "CON-ONB-004"
        )
        expect(OnboardingValidation.shareableDistinctWorkExampleCount(
            duplicatedWorkDraft.workExampleURLs
        ) == 2, "The visible progress count must match validation when two links are equivalent.")
        expect(duplicatedWorkIssues.map(\.field) == ["work_example_urls.1", "work_example_urls"],
               "Equivalent links must not satisfy the three distinct work sample requirement.")
        expect(duplicatedWorkIssues.first?.message == "Use a different link for each work sample.",
               "The duplicate field should tell the Creator how to fix the link.")

        expect(OnboardingValidation.isPlaceholderWorkExampleURL("https://sub.example.com/work"),
               "Subdomains of example.com are placeholders too.")
        expect(OnboardingValidation.isPlaceholderWorkExampleURL("https://example.com./work"),
               "A trailing DNS dot must not bypass placeholder detection.")
        expect(!OnboardingValidation.isPlaceholderWorkExampleURL("https://example.com.attacker.test/work"),
               "Only example.com and its subdomains should be treated as placeholders.")

        expect(OnboardingValidation.initialVisibleWorkExampleFieldCount([]) == 3,
               "A new work step should show only its three required link fields.")
        expect(OnboardingValidation.initialVisibleWorkExampleFieldCount(["mm", "", "", "", "", ""]) == 3,
               "An invalid required link must not reveal empty optional fields.")
        expect(OnboardingValidation.initialVisibleWorkExampleFieldCount([
            "https://www.tiktok.com/@creator/video/1", "", "", "", "https://portfolio.test/work", ""
        ]) == 5, "Saved optional links must remain visible through the last populated field.")
        expect(OnboardingValidation.initialVisibleWorkExampleFieldCount([
            "", "", "", "", "", "https://example.com/creator-qa/work"
        ]) == 3, "An unused example.com placeholder must not expand the visible form.")

        let realDraft = CreatorOnboardingDraftFields(
            experience: "Product videos",
            campaignTypes: ["ugc"],
            niches: ["Beauty"],
            creativeSignature: ["Warm", "Clear", "Playful"],
            workExampleURLs: [
                "https://www.tiktok.com/@creator/video/1",
                "https://www.instagram.com/reel/2",
                "https://www.youtube.com/watch?v=3",
            ]
        )
        expect(OnboardingValidation.shareableDistinctWorkExampleCount([]) == 0,
               "An empty Work Samples step should show zero shareable links added.")
        expect(OnboardingValidation.shareableDistinctWorkExampleCount(
            realDraft.workExampleURLs
        ) == 3, "Three distinct public links should show the complete required count.")
        expect(OnboardingValidation.creator(realDraft, screen: "CON-ONB-004").isEmpty,
               "Three real shareable links should continue to pass.")

        print("Creator work example validation tests passed.")
    }
}
