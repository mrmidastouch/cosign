import Foundation

@main
private struct CreatorDealWorkspaceLinkPolicyTests {
    static func main() {
        precondition(
            CreatorDealWorkspaceLinkPolicy.safeHTTPSURL("https://example.com/work")?.absoluteString
                == "https://example.com/work",
            "A standard HTTPS reference should remain tappable."
        )
        precondition(
            CreatorDealWorkspaceLinkPolicy.safeHTTPSURL("http://example.com/work") == nil,
            "Non-HTTPS references should not open from the deal workspace."
        )
        precondition(
            CreatorDealWorkspaceLinkPolicy.safeHTTPSURL("https://creator:secret@example.com/work") == nil,
            "A campaign reference must not send embedded credentials to an external host."
        )
        precondition(
            CreatorDealWorkspaceLinkPolicy.safeHTTPSURL("https:///work") == nil,
            "A URL without a host should not be treated as a safe reference."
        )
        print("Creator deal workspace HTTPS-link checks passed.")
    }
}
