import Foundation

@main
enum UGCCampaignPostingModelSuggestionTests {
    static func main() {
        let expected = [
            "Creator posts to an existing account",
            "Creator creates a new account for this campaign",
            "Creator posts from a Brand-authorized account",
            "Creator delivers content without posting"
        ]
        let actual = UGCCampaignPostingModelSuggestion.allCases.map(\.rawValue)
        precondition(actual == expected, "UGC posting model suggestions should match the supported workflow choices.")
        precondition(Set(actual).count == actual.count, "Each suggestion needs a distinct saved value.")
        precondition(actual.allSatisfy { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty })
        print("UGC campaign posting model suggestions passed.")
    }
}
