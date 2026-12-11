import Foundation

func creator(_ suffix: String, at timestamp: String)
    -> (profileID: UUID, publishedAt: String) {
    let id = UUID(uuidString: "90000000-0000-0000-0000-000000000\(suffix)")!
    return (profileID: id, publishedAt: timestamp)
}

let newest = creator("003", at: "2026-10-17T10:00:00Z")
let tieBreakHigh = creator("002", at: "2026-10-17T09:00:00Z")
let tieBreakLow = creator("001", at: "2026-10-17T09:00:00Z")

precondition(BrandCreatorDiscoveryPageValidation.isValidPage(
    rows: [newest, tieBreakHigh], before: nil
))
precondition(BrandCreatorDiscoveryPageValidation.isValidPage(
    rows: [tieBreakLow],
    before: (profileID: tieBreakHigh.profileID,
             publishedAt: tieBreakHigh.publishedAt)
))
precondition(BrandCreatorDiscoveryPageValidation.isValidPage(
    rows: [], before: (profileID: tieBreakLow.profileID,
                       publishedAt: tieBreakLow.publishedAt)
))

precondition(!BrandCreatorDiscoveryPageValidation.isValidPage(
    rows: [tieBreakHigh, newest], before: nil
))
precondition(!BrandCreatorDiscoveryPageValidation.isValidPage(
    rows: [tieBreakHigh, tieBreakHigh], before: nil
))
precondition(!BrandCreatorDiscoveryPageValidation.isValidPage(
    rows: [tieBreakHigh],
    before: (profileID: tieBreakHigh.profileID,
             publishedAt: tieBreakHigh.publishedAt)
))
precondition(!BrandCreatorDiscoveryPageValidation.isValidPage(
    rows: [newest],
    before: (profileID: tieBreakHigh.profileID,
             publishedAt: tieBreakHigh.publishedAt)
))
precondition(!BrandCreatorDiscoveryPageValidation.isValidPage(
    rows: [creator("004", at: "not-a-date")], before: nil
))

let rankedNewest = BrandCreatorDiscoveryPageValidation.RankedEntry(
    profileID: creator("003", at: "2026-10-17T10:00:00Z").profileID,
    publishedAt: "2026-10-17T10:00:00Z",
    fitScore: 95,
    fitSortScore: 95,
    rotationKey: "00000000000000000000000000000001"
)
let rankedTie = BrandCreatorDiscoveryPageValidation.RankedEntry(
    profileID: creator("002", at: "2026-10-17T09:00:00Z").profileID,
    publishedAt: "2026-10-17T09:00:00Z",
    fitScore: 95,
    fitSortScore: 95,
    rotationKey: "00000000000000000000000000000002"
)
let rankedLower = BrandCreatorDiscoveryPageValidation.RankedEntry(
    profileID: creator("001", at: "2026-10-17T11:00:00Z").profileID,
    publishedAt: "2026-10-17T11:00:00Z",
    fitScore: 65,
    fitSortScore: 65,
    rotationKey: "00000000000000000000000000000000"
)
let rankedUnavailable = BrandCreatorDiscoveryPageValidation.RankedEntry(
    profileID: creator("004", at: "2026-10-17T12:00:00Z").profileID,
    publishedAt: "2026-10-17T12:00:00Z",
    fitScore: nil,
    fitSortScore: -1,
    rotationKey: "ffffffffffffffffffffffffffffffff"
)
let rankedCursor = BrandCreatorDiscoveryPageValidation.RankedCursor(
    fitSortScore: 95,
    rotationKey: rankedNewest.rotationKey,
    publishedAt: rankedNewest.publishedAt,
    profileID: rankedNewest.profileID
)
precondition(BrandCreatorDiscoveryPageValidation.isValidRankedPage(
    rows: [rankedNewest, rankedTie, rankedLower, rankedUnavailable], before: nil
))
precondition(BrandCreatorDiscoveryPageValidation.isValidRankedPage(
    rows: [rankedTie, rankedLower], before: rankedCursor
))
precondition(!BrandCreatorDiscoveryPageValidation.isValidRankedPage(
    rows: [rankedLower, rankedTie], before: nil
))
precondition(!BrandCreatorDiscoveryPageValidation.isValidRankedPage(
    rows: [rankedNewest, rankedNewest], before: nil
))
precondition(!BrandCreatorDiscoveryPageValidation.isValidRankedPage(
    rows: [BrandCreatorDiscoveryPageValidation.RankedEntry(
        profileID: rankedNewest.profileID,
        publishedAt: rankedNewest.publishedAt,
        fitScore: 94,
        fitSortScore: 95,
        rotationKey: rankedNewest.rotationKey
    )], before: nil
))
precondition(!BrandCreatorDiscoveryPageValidation.isValidRankedPage(
    rows: [BrandCreatorDiscoveryPageValidation.RankedEntry(
        profileID: rankedNewest.profileID,
        publishedAt: rankedNewest.publishedAt,
        fitScore: 101,
        fitSortScore: 101,
        rotationKey: rankedNewest.rotationKey
    )], before: nil
))
precondition(!BrandCreatorDiscoveryPageValidation.isValidRankedPage(
    rows: [BrandCreatorDiscoveryPageValidation.RankedEntry(
        profileID: rankedNewest.profileID,
        publishedAt: rankedNewest.publishedAt,
        fitScore: 95,
        fitSortScore: 95,
        rotationKey: "not-a-rotation-key"
    )], before: nil
))
precondition(!BrandCreatorDiscoveryPageValidation.isValidRankedPage(
    rows: [rankedNewest],
    before: BrandCreatorDiscoveryPageValidation.RankedCursor(
        fitSortScore: 65,
        rotationKey: rankedLower.rotationKey,
        publishedAt: rankedLower.publishedAt,
        profileID: rankedLower.profileID
    )
))

let ownerA = UUID(uuidString: "10000000-0000-0000-0000-000000000001")!
let ownerB = UUID(uuidString: "10000000-0000-0000-0000-000000000002")!
precondition(BrandCreatorDiscoveryOwnerPolicy.matches(
    expectedOwnerID: ownerA, activeOwnerID: ownerA
))
precondition(!BrandCreatorDiscoveryOwnerPolicy.matches(
    expectedOwnerID: ownerA, activeOwnerID: ownerB
))
precondition(!BrandCreatorDiscoveryOwnerPolicy.matches(
    expectedOwnerID: ownerA, activeOwnerID: nil
))

func rankedPayload(_ request: BrandCreatorDiscoveryFitParameters) -> NSDictionary {
    let payload = try! JSONEncoder().encode(request)
    return try! JSONSerialization.jsonObject(with: payload) as! NSDictionary
}

let workspaceID = UUID()
let campaignID = UUID()
let firstPage = rankedPayload(BrandCreatorDiscoveryFitParameters(
    p_workspace_id: workspaceID, p_campaign_id: campaignID, p_campaign_version: 7,
    p_search: nil, p_campaign_type: nil,
    p_before_fit_sort_score: nil, p_before_fit_rotation_key: nil, p_before_at: nil, p_before_id: nil,
    p_limit: 21
))
precondition(firstPage.isEqual(to: [
    "p_workspace_id": workspaceID.uuidString, "p_campaign_id": campaignID.uuidString, "p_campaign_version": 7,
    "p_search": NSNull(), "p_campaign_type": NSNull(),
    "p_before_fit_sort_score": NSNull(), "p_before_fit_rotation_key": NSNull(), "p_before_at": NSNull(), "p_before_id": NSNull(),
    "p_limit": 21,
]), "The first ranked page must send all ten named RPC arguments and encode missing filters and cursor as null")

let nextPage = rankedPayload(BrandCreatorDiscoveryFitParameters(
    p_workspace_id: workspaceID, p_campaign_id: campaignID, p_campaign_version: 7,
    p_search: "ceramics", p_campaign_type: "ugc",
    p_before_fit_sort_score: rankedCursor.fitSortScore, p_before_fit_rotation_key: rankedCursor.rotationKey,
    p_before_at: rankedCursor.publishedAt, p_before_id: rankedCursor.profileID,
    p_limit: 21
))
precondition(nextPage.isEqual(to: [
    "p_workspace_id": workspaceID.uuidString, "p_campaign_id": campaignID.uuidString, "p_campaign_version": 7,
    "p_search": "ceramics", "p_campaign_type": "ugc",
    "p_before_fit_sort_score": rankedCursor.fitSortScore, "p_before_fit_rotation_key": rankedCursor.rotationKey,
    "p_before_at": rankedCursor.publishedAt, "p_before_id": rankedCursor.profileID.uuidString,
    "p_limit": 21,
]), "Later ranked pages must preserve the exact brief, search, filters, and all four cursor fields")

print("Brand Creator ranked RPC request encoding passed for the first and subsequent pages")
print("Brand Creator discovery page and owner checks passed")
