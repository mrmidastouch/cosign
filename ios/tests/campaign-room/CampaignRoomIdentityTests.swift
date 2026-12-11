import Foundation

let campaign = UUID()
let workspace = UUID()
let deal = UUID()
let original = CampaignRoomIdentity(
    campaignID: campaign, workspaceID: workspace, dealID: deal
)

precondition(original == CampaignRoomIdentity(
    campaignID: campaign, workspaceID: workspace, dealID: deal
))
precondition(original != CampaignRoomIdentity(
    campaignID: UUID(), workspaceID: workspace, dealID: deal
))
precondition(original != CampaignRoomIdentity(
    campaignID: campaign, workspaceID: UUID(), dealID: deal
))
precondition(original != CampaignRoomIdentity(
    campaignID: campaign, workspaceID: workspace, dealID: UUID()
))
precondition(original != CampaignRoomIdentity(
    campaignID: campaign, workspaceID: nil, dealID: deal
))

let ownerID = UUID()
precondition(CampaignRoomOwnerPolicy.accepts(
    expectedOwnerID: ownerID, currentOwnerID: ownerID
))
precondition(!CampaignRoomOwnerPolicy.accepts(
    expectedOwnerID: ownerID, currentOwnerID: nil
))
precondition(!CampaignRoomOwnerPolicy.accepts(
    expectedOwnerID: ownerID, currentOwnerID: UUID()
))

print("Campaign room identity routing checks passed")
