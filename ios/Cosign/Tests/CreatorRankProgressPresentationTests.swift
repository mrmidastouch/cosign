import Foundation

@main
enum CreatorRankProgressPresentationTests {
    static func main() {
        precondition(CreatorRankProgressPresentation.targetThreshold(
            creditsBalance: 0, configuredThresholds: [0, 100, 300]
        ) == 100)
        precondition(CreatorRankProgressPresentation.targetThreshold(
            creditsBalance: 99, configuredThresholds: [0, 100, 300]
        ) == 100)
        precondition(CreatorRankProgressPresentation.targetThreshold(
            creditsBalance: 100, configuredThresholds: [0, 100, 300]
        ) == 300)
        precondition(CreatorRankProgressPresentation.targetThreshold(
            creditsBalance: 300, configuredThresholds: [0, 100, 300]
        ) == 300, "At the final threshold the chart remains anchored to the top configured rank.")
        precondition(CreatorRankProgressPresentation.targetThreshold(
            creditsBalance: 25, configuredThresholds: []
        ) == nil)

        precondition(CreatorRankProgressPresentation.fraction(
            creditsBalance: 0, threshold: 100
        ) == 0)
        precondition(CreatorRankProgressPresentation.fraction(
            creditsBalance: 25, threshold: 100
        ) == 0.25)
        precondition(CreatorRankProgressPresentation.fraction(
            creditsBalance: 75, threshold: 100
        ) == 0.75)
        precondition(CreatorRankProgressPresentation.fraction(
            creditsBalance: 125, threshold: 100
        ) == 1)
        precondition(CreatorRankProgressPresentation.fraction(
            creditsBalance: 0, threshold: 0
        ) == 1, "A configured zero-Credit threshold is reached at zero balance.")
        precondition(CreatorRankProgressPresentation.remainingCredits(
            creditsBalance: 25, threshold: 100
        ) == 75)
        precondition(CreatorRankProgressPresentation.remainingCredits(
            creditsBalance: 100, threshold: 100
        ) == 0)
        precondition(CreatorRankProgressPresentation.remainingCredits(
            creditsBalance: 150, threshold: 100
        ) == 0)

        print("Creator rank next-threshold presentation tests passed.")
    }
}
