import Foundation

@main
private struct CreatorDealWorkspaceOwnerPolicyTests {
    static func main() async {
        let routeOwner = UUID(uuidString: "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa")!
        let otherOwner = UUID(uuidString: "bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb")!

        precondition(CreatorDealWorkspaceServiceOwnerPolicy.mayDispatch(
            expectedOwnerID: routeOwner,
            authenticatedOwnerID: routeOwner
        ), "The workspace read may dispatch for the route's authenticated Creator.")
        precondition(!CreatorDealWorkspaceServiceOwnerPolicy.mayDispatch(
            expectedOwnerID: routeOwner,
            authenticatedOwnerID: otherOwner
        ), "A route opened by another account must not dispatch under the current account.")
        precondition(CreatorDealWorkspaceServiceOwnerPolicy.mayApply(
            expectedOwnerID: routeOwner,
            requestOwnerID: routeOwner,
            activeOwnerID: routeOwner
        ), "A response may apply while the initiating Creator remains signed in.")
        precondition(!CreatorDealWorkspaceServiceOwnerPolicy.mayApply(
            expectedOwnerID: routeOwner,
            requestOwnerID: routeOwner,
            activeOwnerID: otherOwner
        ), "A response must be rejected after an account switch.")
        precondition(!CreatorDealWorkspaceServiceOwnerPolicy.mayApply(
            expectedOwnerID: routeOwner,
            requestOwnerID: routeOwner,
            activeOwnerID: nil
        ), "A response must be rejected after sign-out.")

        await checkShopImages(campaignID: routeOwner, unrelatedCampaignID: otherOwner)
        print("Creator deal workspace owner and pinned photo checks passed.")
    }

    private static func checkShopImages(campaignID: UUID, unrelatedCampaignID: UUID) async {
        let pinnedNames = [1, 3, 7].map { _ in "\(campaignID.uuidString.lowercased())/\(UUID().uuidString.lowercased()).png" }
        let photos = zip([1, 3, 7], pinnedNames).map { position, name in
            CreatorDealWorkspaceImage(position: position, storage_path: "campaign-shop-media/\(name)")
        } + [
            CreatorDealWorkspaceImage(position: 9, storage_path: "campaign-shop-media/\(unrelatedCampaignID)/\(UUID()).png"),
            CreatorDealWorkspaceImage(position: 11, storage_path: "brand-public-media/\(pinnedNames[0])")
        ]
        let urls = (1...3).map { URL(string: "https://assets.example/pinned-\($0)")! }
        var requests: [String] = []
        let result = await CreatorDealWorkspaceService.signShopImages(photos, campaignID: campaignID, mayRead: { true }) { name in
            requests.append(name)
            return name == pinnedNames[1] ? nil : urls[requests.count - 1]
        }
        precondition(requests == pinnedNames, "Only safe paths from the pinned manifest should be requested.")
        precondition(result == [1: urls[0], 7: urls[2]], "A failed photo must not rename or shift any other image.")

        requests = []
        var sameAccount = true
        let afterSwitch = await CreatorDealWorkspaceService.signShopImages(photos, campaignID: campaignID, mayRead: { sameAccount }) { name in
            requests.append(name)
            if requests.count == 2 { sameAccount = false }
            return urls[0]
        }
        precondition(requests == Array(pinnedNames.prefix(2)))
        precondition(afterSwitch.isEmpty, "An account switch must discard even earlier successful signed URLs.")

        let signedOut = await CreatorDealWorkspaceService.signShopImages(photos, campaignID: campaignID, mayRead: { false }) { _ in
            preconditionFailure("A signed-out request reached Storage")
        }
        precondition(signedOut.isEmpty)
    }
}
