import Foundation

private enum TechnicalCampaignLoadError: LocalizedError {
    case backendUnavailable

    var errorDescription: String? {
        "Could not find the relation public.campaign_versions in schema cache"
    }
}

@main
enum CampaignEditorLoadErrorPresentationTests {
    static func main() {
        precondition(
            CampaignEditorLoadErrorPresentation.message(for: TechnicalCampaignLoadError.backendUnavailable) ==
                "Campaign details couldn’t load. Try again.",
            "Infrastructure errors must not be shown verbatim in the campaign editor."
        )
        print("Campaign editor load error presentation checks passed.")
    }
}
