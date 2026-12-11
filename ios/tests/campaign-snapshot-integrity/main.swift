import Foundation

let campaignID = UUID(uuidString: "b2b85cf4-521f-462e-b7ce-e47550d370b1")!
let otherCampaignID = UUID(uuidString: "f74fed86-c344-44fd-a62a-26b2174738fc")!

func expect(_ value: Bool, _ message: String) {
    guard value else {
        fputs("FAIL: \(message)\n", stderr)
        exit(1)
    }
}

expect(CampaignSnapshotIntegrityRules.matches(
    requestedCampaignID: campaignID,
    campaignRecordID: campaignID,
    versionCampaignID: campaignID,
    expectedVersion: 4,
    returnedVersion: 4,
    campaignKind: "ugc",
    versionKind: "ugc"
), "a matching campaign version should load")
expect(!CampaignSnapshotIntegrityRules.matches(
    requestedCampaignID: campaignID,
    campaignRecordID: otherCampaignID,
    versionCampaignID: otherCampaignID,
    expectedVersion: 4,
    returnedVersion: 4,
    campaignKind: "ugc",
    versionKind: "ugc"
), "a row for another campaign must not load")
expect(!CampaignSnapshotIntegrityRules.matches(
    requestedCampaignID: campaignID,
    campaignRecordID: campaignID,
    versionCampaignID: otherCampaignID,
    expectedVersion: 4,
    returnedVersion: 4,
    campaignKind: "ugc",
    versionKind: "ugc"
), "a version row for another campaign must not load")
expect(!CampaignSnapshotIntegrityRules.matches(
    requestedCampaignID: campaignID,
    campaignRecordID: campaignID,
    versionCampaignID: campaignID,
    expectedVersion: 4,
    returnedVersion: 3,
    campaignKind: "ugc",
    versionKind: "ugc"
), "a stale version must not load")
expect(!CampaignSnapshotIntegrityRules.matches(
    requestedCampaignID: campaignID,
    campaignRecordID: campaignID,
    versionCampaignID: campaignID,
    expectedVersion: 4,
    returnedVersion: 4,
    campaignKind: "tiktok_shop",
    versionKind: "meta_ads"
), "mismatched campaign and version kinds must not load")
expect(!CampaignSnapshotIntegrityRules.matches(
    requestedCampaignID: campaignID,
    campaignRecordID: campaignID,
    versionCampaignID: campaignID,
    expectedVersion: 0,
    returnedVersion: 0,
    campaignKind: "ugc",
    versionKind: "ugc"
), "nonpositive versions must not load")

expect(CampaignSnapshotIntegrityRules.hasUniquePositivePositions([1, 2, 3]),
    "ordered positions should be accepted")
expect(!CampaignSnapshotIntegrityRules.hasUniquePositivePositions([1, 1]),
    "duplicate positions must be rejected")
expect(!CampaignSnapshotIntegrityRules.hasUniquePositivePositions([0, 2]),
    "nonpositive positions must be rejected")

let fixture = """
    {"campaign_id":"\(campaignID)","campaign_version":4,"flat_pay_minor":14500,"currency_code":"USD",
     "commission_terms":null,"product_terms":"Brand supplies the sample","reimbursement_terms":null,
     "planned_ad_budget_minor":20000,"ad_budget_currency_code":"USD"}
    """
let terms = try JSONDecoder().decode(CampaignFinancialTerms.self, from: Data(fixture.utf8))
let confirmed = try CampaignFinancialTerms.validated([terms], campaignID: campaignID, version: 4)
expect(confirmed == terms, "the exact authorized terms should load")
expect(confirmed?.flat_pay_minor == 14500 && confirmed?.planned_ad_budget_minor == 20000,
       "payout and Meta ad budget must remain distinct")
let missing = try CampaignFinancialTerms.validated([], campaignID: campaignID, version: 4)
expect(missing == nil, "a denied version must never become a blank editable finance form")
for (rows, id, version) in [([terms, terms], campaignID, 4), ([terms], otherCampaignID, 4), ([terms], campaignID, 3)] {
    do {
        _ = try CampaignFinancialTerms.validated(rows, campaignID: id, version: version)
        expect(false, "duplicate or mismatched terms loaded")
    } catch CampaignSnapshotServiceError.mismatchedResult {}
}
let badAmount = try JSONDecoder().decode(CampaignFinancialTerms.self, from: Data(
    fixture.replacingOccurrences(of: "20000", with: "-1").utf8
))
do {
    _ = try CampaignFinancialTerms.validated([badAmount], campaignID: campaignID, version: 4)
    expect(false, "invalid amount loaded")
} catch CampaignSnapshotServiceError.mismatchedResult {}

print("Campaign snapshot integrity and financial terms checks passed")
