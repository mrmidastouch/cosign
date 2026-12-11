import Foundation

@main
struct CampaignEditorHTTPURLRulesTests {
    static func main() {
        let validURLs = [
            "https://shop.example/products/item",
            "https://shop.example?product=123&campaign=summer",
            "http://shop.example#details",
            "https://shop.example:8443/products/item?variant=blue",
            "  https://shop.example/products/item  "
        ]
        for value in validURLs {
            assert(CampaignEditorURLRules.isValidHTTPURL(value), "Expected valid URL: \(value)")
        }
        assert(CampaignEditorURLRules.optionalHTTPURLIssue("", label: "Video example 1") == nil,
               "Optional video and reference links may be left blank.")
        assert(CampaignEditorURLRules.optionalHTTPURLIssue("  \n ", label: "Product video URL") == nil,
               "Whitespace-only optional links should be treated as empty.")
        assert(CampaignEditorURLRules.optionalHTTPURLIssue(
            " https://video.example/watch?id=7 ", label: "Product video URL"
        ) == nil, "Optional links should accept the same valid HTTP URLs as required links.")
        assert(CampaignEditorURLRules.optionalHTTPURLIssue(
            "javascript:alert(1)", label: "Video example 2"
        ) == "Video example 2 must be an HTTP or HTTPS link.",
               "Invalid optional links should identify their field for inline feedback.")

        let invalidURLs = [
            "",
            "/products/item",
            "ftp://shop.example/products/item",
            "https://",
            "https://shop.example/a product",
            "https://creator:secret@shop.example/products/item"
        ]
        for value in invalidURLs {
            assert(!CampaignEditorURLRules.isValidHTTPURL(value), "Expected invalid URL: \(value)")
        }

        print("Campaign editor HTTP URL rules tests passed.")
    }
}
