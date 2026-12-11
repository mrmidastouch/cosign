import Foundation

@main
enum BrandCampaignEditorAuthContextTests {
    static func main() {
        let owner = UUID(uuidString: "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa")!
        let otherOwner = UUID(uuidString: "bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb")!

        precondition(!CampaignEditorAuthContextPolicy.didChangeIdentity(
            previousOwnerID: owner, nextOwnerID: owner
        ), "Refreshing a token for the same owner must keep the editor state.")
        precondition(CampaignEditorAuthContextPolicy.didChangeIdentity(
            previousOwnerID: owner, nextOwnerID: otherOwner
        ), "Switching accounts must invalidate private campaign state.")
        precondition(CampaignEditorAuthContextPolicy.didChangeIdentity(
            previousOwnerID: owner, nextOwnerID: nil
        ), "Signing out must invalidate private campaign state.")
        precondition(CampaignEditorAuthContextPolicy.didChangeIdentity(
            previousOwnerID: nil, nextOwnerID: owner
        ), "Signing in while the editor is open must reload owner-scoped data.")
        precondition(!CampaignEditorAuthContextPolicy.didChangeIdentity(
            previousOwnerID: nil, nextOwnerID: nil
        ), "An unchanged signed-out state needs no reload.")

        print("Brand campaign editor auth-context tests passed.")
    }
}
