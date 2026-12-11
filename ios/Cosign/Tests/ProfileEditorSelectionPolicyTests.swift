import Foundation

@main
enum ProfileEditorSelectionPolicyTests {
    static func main() {
        let oneRequiredCampaign = ["ugc"]
        precondition(!ProfileEditorSelectionPolicy.allowsToggle(
            value: "ugc", in: oneRequiredCampaign, minimum: 1, maximum: 3, locked: false
        ))
        precondition(ProfileEditorSelectionPolicy.toggled(
            "ugc", in: oneRequiredCampaign, minimum: 1, maximum: 3
        ) == nil)

        precondition(ProfileEditorSelectionPolicy.toggled(
            "meta_ads", in: oneRequiredCampaign, minimum: 1, maximum: 3
        ) == ["ugc", "meta_ads"])

        let threeRequiredTraits = ["natural", "bold", "playful"]
        precondition(!ProfileEditorSelectionPolicy.allowsToggle(
            value: "natural", in: threeRequiredTraits, minimum: 3, maximum: 5, locked: false
        ))
        precondition(ProfileEditorSelectionPolicy.toggled(
            "natural", in: threeRequiredTraits, minimum: 3, maximum: 5
        ) == nil)

        let fourTraits = threeRequiredTraits + ["editorial"]
        precondition(ProfileEditorSelectionPolicy.toggled(
            "natural", in: fourTraits, minimum: 3, maximum: 5
        ) == ["bold", "playful", "editorial"])

        let maximumCampaigns = ["ugc", "meta_ads", "tiktok_shop"]
        precondition(!ProfileEditorSelectionPolicy.allowsToggle(
            value: "beauty", in: maximumCampaigns, minimum: 1, maximum: 3, locked: false
        ))
        precondition(!ProfileEditorSelectionPolicy.allowsToggle(
            value: "ugc", in: maximumCampaigns, minimum: 1, maximum: 3, locked: true
        ))
        precondition(!ProfileEditorSelectionPolicy.allowsToggle(
            value: "ugc", in: oneRequiredCampaign, minimum: 3, maximum: 1, locked: false
        ))

        print("Profile editor selection policy tests passed.")
    }
}
