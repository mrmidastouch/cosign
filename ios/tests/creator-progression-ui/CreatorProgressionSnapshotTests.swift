import Foundation

@main
struct CreatorProgressionSnapshotTests {
    static func main() throws {
        func snapshot(_ json: String) throws -> CreatorProgressionSnapshot {
            try JSONDecoder().decode(CreatorProgressionSnapshot.self, from: Data(json.utf8))
        }
        let startingOnly = """
        {"credits_balance":0,"rank_configured":true,"current_rank_key":"starter",
         "current_rank_name":"Starter","current_rank_credits":0,"next_rank_key":null,
         "next_rank_name":null,"next_rank_credits":null,"credits_to_next_rank":null,
         "milestones_completed":0,"milestones_total":0,"private_campaign_access":false}
        """
        let valid = try snapshot(startingOnly)
        precondition(valid.isValid)
        let invalid = startingOnly.replacingOccurrences(of: "\"current_rank_credits\":0", with: "\"current_rank_credits\":1")
        let rejected = try snapshot(invalid)
        precondition(!rejected.isValid)
        print("Creator progression snapshot tests passed.")
    }
}
