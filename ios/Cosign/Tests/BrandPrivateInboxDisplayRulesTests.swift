import Foundation

private struct InboxItem: Equatable {
    let id: Int
    let value: String
}

@main
enum BrandPrivateInboxDisplayRulesTests {
    static func main() {
        precondition(
            BrandPrivateInboxDisplayRules.requiresInitialLoading(
                hasConversations: false,
                hasCampaignRooms: false
            )
        )
        precondition(
            !BrandPrivateInboxDisplayRules.requiresInitialLoading(
                hasConversations: true,
                hasCampaignRooms: false
            )
        )
        precondition(
            !BrandPrivateInboxDisplayRules.requiresInitialLoading(
                hasConversations: false,
                hasCampaignRooms: true
            )
        )

        let existing = [InboxItem(id: 1, value: "first"), InboxItem(id: 1, value: "duplicate")]
        let incoming = [InboxItem(id: 1, value: "overlap"), InboxItem(id: 2, value: "next"), InboxItem(id: 2, value: "duplicate page row")]
        let merged = BrandPrivateInboxDisplayRules.appendingUnique(incoming, to: existing, id: \.id)
        precondition(merged == [InboxItem(id: 1, value: "first"), InboxItem(id: 2, value: "next")])

        print("Brand private inbox display rules tests passed.")
    }
}
