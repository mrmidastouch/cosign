import Foundation

@main
enum BrandCampaignApplicantSummaryAccessibilityTests {
    static func main() {
        precondition(
            BrandCampaignApplicantSummaryAccessibility.label(
                applicantCount: 1, pendingReviewCount: 1
            ) == "1 applicant, 1 application to review",
            "VoiceOver should use singular nouns when each campaign count is one."
        )
        precondition(
            BrandCampaignApplicantSummaryAccessibility.label(
                applicantCount: 2, pendingReviewCount: 3
            ) == "2 applicants, 3 applications to review",
            "VoiceOver should use plural nouns when campaign counts exceed one."
        )
        precondition(
            BrandCampaignApplicantSummaryAccessibility.label(
                applicantCount: 0, pendingReviewCount: 0
            ) == "0 applicants, 0 applications to review",
            "Zero counts should remain explicit for assistive technology."
        )
        print("Brand campaign applicant accessibility labels passed.")
    }
}
