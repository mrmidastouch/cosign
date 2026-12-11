import Foundation

@main
enum CreatorRankPathSnapshotTests {
    static func main() {
        let outOfSequenceSortOrders = CreatorRankPathSnapshot(
            credits_balance: 25,
            private_campaign_access: false,
            rank_path: [
                CreatorRankMilestone(
                    rank_key: "starter", display_name: "Starter", credits_required: 0,
                    sort_order: 20, private_campaign_access: false
                ),
                CreatorRankMilestone(
                    rank_key: "rising", display_name: "Rising", credits_required: 100,
                    sort_order: 5, private_campaign_access: true
                ),
            ]
        )
        precondition(
            outOfSequenceSortOrders.isValid,
            "Credit-ordered ranks with unique sort-order values must match the server contract."
        )

        let duplicatedSortOrder = CreatorRankPathSnapshot(
            credits_balance: 25,
            private_campaign_access: false,
            rank_path: [
                CreatorRankMilestone(
                    rank_key: "starter", display_name: "Starter", credits_required: 0,
                    sort_order: 1, private_campaign_access: false
                ),
                CreatorRankMilestone(
                    rank_key: "rising", display_name: "Rising", credits_required: 100,
                    sort_order: 1, private_campaign_access: true
                ),
            ]
        )
        precondition(!duplicatedSortOrder.isValid)

        let outOfSequenceThresholds = CreatorRankPathSnapshot(
            credits_balance: 25,
            private_campaign_access: false,
            rank_path: [
                CreatorRankMilestone(
                    rank_key: "starter", display_name: "Starter", credits_required: 100,
                    sort_order: 1, private_campaign_access: false
                ),
                CreatorRankMilestone(
                    rank_key: "rising", display_name: "Rising", credits_required: 0,
                    sort_order: 2, private_campaign_access: true
                ),
            ]
        )
        precondition(!outOfSequenceThresholds.isValid)

        print("Creator rank path snapshot tests passed.")
    }
}
