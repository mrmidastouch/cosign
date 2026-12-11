import Foundation

@main
enum CampaignReviewRoutingTests {
    static func main() {
        precondition(BrandCampaignApplicantReviewPolicy.includesAllBriefVersions(
            allPendingReviewCount: nil, currentVersionPendingReviewCount: 0
        ), "A missing total must route to all brief versions")
        precondition(BrandCampaignApplicantReviewPolicy.shouldStartInReviewFilter(
            allPendingReviewCount: nil, currentVersionPendingReviewCount: 0
        ), "A missing total must start with pending work visible")
        precondition(BrandCampaignApplicantReviewPolicy.pendingReviewCountLabel(
            allPendingReviewCount: nil, currentVersionPendingReviewCount: 0
        ) == "Unknown", "A missing total must not be shown as zero")
        precondition(BrandCampaignApplicantReviewPolicy.pendingReviewCountLabel(
            allPendingReviewCount: nil, currentVersionPendingReviewCount: 2
        ) == "≥2", "Current-version pending work is a lower bound on the all-version total")

        precondition(BrandCampaignApplicantReviewPolicy.includesAllBriefVersions(
            allPendingReviewCount: 4, currentVersionPendingReviewCount: 2
        ), "Known earlier-version pending work must open the complete queue")
        precondition(BrandCampaignApplicantReviewPolicy.shouldStartInReviewFilter(
            allPendingReviewCount: 4, currentVersionPendingReviewCount: 2
        ), "Known pending work must start in the review filter")
        precondition(!BrandCampaignApplicantReviewPolicy.includesAllBriefVersions(
            allPendingReviewCount: 2, currentVersionPendingReviewCount: 2
        ), "A complete total equal to the current-version count may stay version-scoped")
        precondition(!BrandCampaignApplicantReviewPolicy.shouldStartInReviewFilter(
            allPendingReviewCount: 0, currentVersionPendingReviewCount: 0
        ), "A complete zero total should open the unfiltered queue")
        precondition(BrandCampaignApplicantReviewPolicy.pendingReviewCountLabel(
            allPendingReviewCount: 2, currentVersionPendingReviewCount: 2
        ) == "2", "A complete total should display exactly")
    }
}
