import Foundation

@main
enum PublishedProfileDisplayRulesTests {
    static func main() {
        precondition(PublishedProfileDisplayRules.text(nil) == nil)
        precondition(PublishedProfileDisplayRules.text(" \n\t ") == nil)
        precondition(PublishedProfileDisplayRules.text("  Food & beauty  ") == "Food & beauty")
        precondition(
            PublishedProfileDisplayRules.values([" Food ", "", "Food", "Beauty "]) == ["Food", "Beauty"]
        )

        let portfolio = PublishedProfileDisplayRules.externalURL("  HTTPS://example.com/work  ")
        precondition(portfolio?.scheme?.lowercased() == "https")
        precondition(portfolio?.host == "example.com")
        precondition(PublishedProfileDisplayRules.externalURL("javascript:alert(1)") == nil)
        precondition(PublishedProfileDisplayRules.externalURL("file:///tmp/profile") == nil)
        precondition(PublishedProfileDisplayRules.externalURL("https://user:secret@example.com") == nil)
        precondition(PublishedProfileDisplayRules.externalURL("https:///missing-host") == nil)

        print("Published profile display rules tests passed.")
    }
}
