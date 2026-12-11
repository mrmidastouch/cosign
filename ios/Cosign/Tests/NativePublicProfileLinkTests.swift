import Foundation

private final class MemoryWorkspaceLinkPersistence: NativeWorkspaceLinkDataPersistence {
    var storedData: Data?
    var failNextDataWrite = false

    func loadData() -> Data? { storedData }

    @discardableResult
    func replaceData(_ data: Data?) -> Bool {
        if data != nil && failNextDataWrite {
            failNextDataWrite = false
            return false
        }
        storedData = data
        return true
    }
}

@main
enum NativePublicProfileLinkTests {
    static func main() {
        precondition(
            NativePublicProfileLink.handle(
                from: URL(string: "https://join-cosign.com/profiles/creator-qa")!
            ) == "creator-qa"
        )
        precondition(
            NativePublicProfileLink.handle(
                from: URL(string: "https://JOIN-COSIGN.COM/profiles/creative%20handle")!
            ) == "creative handle"
        )
        precondition(
            NativePublicProfileLink.handle(
                from: URL(string: "https://join-cosign.com/profiles/%E9%9B%AA")!
            ) == "雪"
        )

        let sharedURL = NativePublicProfileLink.url(for: "creative handle")
        precondition(sharedURL?.absoluteString == "https://join-cosign.com/profiles/creative%20handle")
        precondition(NativePublicProfileLink.handle(from: sharedURL!) == "creative handle")

        let rejectedURLs = [
            "http://join-cosign.com/profiles/creator-qa",
            "https://example.com/profiles/creator-qa",
            "https://www.join-cosign.com/profiles/creator-qa",
            "https://join-cosign.com/profiles/creator-qa/extra",
            "https://join-cosign.com/profiles/creator-qa/",
            "https://join-cosign.com/profiles/a%2Fb",
            "https://join-cosign.com/profiles/a%5Cb",
            "https://join-cosign.com/profiles/creator-qa?campaign=private",
            "https://join-cosign.com/profiles/creator-qa#section",
            "https://join-cosign.com:443/profiles/creator-qa",
        ]
        for rawURL in rejectedURLs {
            guard let url = URL(string: rawURL) else {
                preconditionFailure("Test URL was malformed: \(rawURL)")
            }
            precondition(
                NativePublicProfileLink.handle(from: url) == nil,
                "Unexpectedly accepted a non-canonical public profile link: \(rawURL)"
            )
        }

        for invalidHandle in ["", " ", " leading", "trailing ", ".", "..", "a/b", "a\\b", "a\n"] {
            precondition(NativePublicProfileLink.url(for: invalidHandle) == nil)
        }
        checkWorkspaceLinks()
        checkWorkspaceLinkStore()
    }

    private static func checkWorkspaceLinks() {
        let origin = "https://join-cosign.com"
        let rawID = "12345678-1234-4321-a987-123456789abc"
        let id = UUID(uuidString: rawID)!
        func route(_ rawURL: String) -> NativeWorkspaceLink? {
            NativeWorkspaceLink(url: URL(string: rawURL)!)
        }

        precondition(route("\(origin)/campaigns/\(rawID)") == .campaign(id: id, version: nil))
        precondition(route("\(origin)/campaigns/\(rawID.uppercased())?version=21") == .campaign(id: id, version: 21))
        precondition(route("\(origin)/support") == .support)
        precondition(route("\(origin)/app/support?ticket=\(rawID)") == .supportCase(id))
        precondition(route("\(origin)/app/support?ticket=\(rawID)&mode=contact") == .supportCase(id))

        for url in [
            "http://join-cosign.com/support", "https://join-cosign.com.evil.test/support",
            "https://www.join-cosign.com/support", "https://user:pass@join-cosign.com/support",
            "https://join-cosign.com:443/support", "\(origin)/support#topic",
            "\(origin)/support?ticket=\(rawID)", "\(origin)/campaigns/\(rawID)/extra",
            "\(origin)/campaigns/\(rawID)%2F", "\(origin)/campaigns/not-an-id?version=2",
            "\(origin)/campaigns/\(rawID)?version=01", "\(origin)/campaigns/\(rawID)?version=0",
            "\(origin)/campaigns/\(rawID)?version=2147483648", "\(origin)/campaigns/\(rawID)?version=2&version=3",
            "\(origin)/app/support?ticket=\(rawID)&mode=bug", "\(origin)/app/support?ticket=\(rawID)&ticket=\(rawID)",
            "\(origin)/app/support?mode=contact&ticket=\(rawID)&next=/staff", "\(origin)/app/support?mode=contact",
            "\(origin)/staff/support?mode=contact&ticket=\(rawID)",
        ] {
            precondition(route(url) == nil, "Unexpectedly opened \(url)")
        }

        let ownerA = UUID()
        let ownerB = UUID()
        let signedOutRequest = NativeWorkspaceLinkRequest(link: .supportCase(id), expectedOwnerID: nil)
        precondition(!signedOutRequest.mayResume(verifiedOwnerID: nil, activeOwnerID: nil))
        precondition(!signedOutRequest.mayResume(verifiedOwnerID: ownerA, activeOwnerID: ownerB))
        precondition(signedOutRequest.mayResume(verifiedOwnerID: ownerA, activeOwnerID: ownerA))

        let boundRequest = NativeWorkspaceLinkRequest(link: .supportCase(id), expectedOwnerID: ownerA)
        precondition(boundRequest.mayResume(verifiedOwnerID: ownerA, activeOwnerID: ownerA))
        precondition(!boundRequest.mayResume(verifiedOwnerID: ownerA, activeOwnerID: nil))
        precondition(!boundRequest.mayResume(verifiedOwnerID: ownerB, activeOwnerID: ownerB))
    }

    private static func checkWorkspaceLinkStore() {
        let campaignID = UUID(uuidString: "12345678-1234-4321-a987-123456789abc")!
        let ownerID = UUID(uuidString: "abcdefab-cdef-4abc-8def-abcdefabcdef")!
        let campaignRequest = NativeWorkspaceLinkRequest(
            link: .campaign(id: campaignID, version: 21), expectedOwnerID: ownerID
        )
        let campaignData = NativeWorkspaceLinkStore.encode(campaignRequest)!
        let campaignObject = try! JSONSerialization.jsonObject(with: campaignData) as! [String: Any]
        precondition(Set(campaignObject.keys) == ["url", "expected_owner_id"])
        precondition(campaignObject["url"] as? String ==
            "https://join-cosign.com/campaigns/12345678-1234-4321-a987-123456789abc?version=21")
        precondition(campaignObject["expected_owner_id"] as? String == ownerID.uuidString.lowercased())
        let encodedText = String(data: campaignData, encoding: .utf8)!
        precondition(!encodedText.contains("token") && !encodedText.contains("credential"))
        let restoredCampaign = NativeWorkspaceLinkStore.decode(campaignData)!
        precondition(restoredCampaign.link == .campaign(id: campaignID, version: 21))
        precondition(restoredCampaign.expectedOwnerID == ownerID)
        precondition(restoredCampaign.mayResume(verifiedOwnerID: ownerID, activeOwnerID: ownerID))
        precondition(!restoredCampaign.mayResume(verifiedOwnerID: ownerID, activeOwnerID: UUID()))

        let supportData = NativeWorkspaceLinkStore.encode(
            NativeWorkspaceLinkRequest(link: .support, expectedOwnerID: nil)
        )!
        let supportObject = try! JSONSerialization.jsonObject(with: supportData) as! [String: Any]
        precondition(supportObject["url"] as? String == "https://join-cosign.com/support")
        precondition(supportObject["expected_owner_id"] is NSNull)
        precondition(NativeWorkspaceLinkStore.decode(supportData)?.link == .support)

        let caseID = UUID(uuidString: "fedcba98-7654-4321-a987-123456789abc")!
        let caseRequest = NativeWorkspaceLinkRequest(link: .supportCase(caseID), expectedOwnerID: nil)
        let caseData = NativeWorkspaceLinkStore.encode(caseRequest)!
        let caseObject = try! JSONSerialization.jsonObject(with: caseData) as! [String: Any]
        precondition(caseObject["url"] as? String ==
            "https://join-cosign.com/app/support?ticket=fedcba98-7654-4321-a987-123456789abc")
        precondition(NativeWorkspaceLinkStore.decode(caseData)?.link == .supportCase(caseID))

        for invalidRecord: [String: Any] in [
            ["url": "https://join-cosign.com/support", "expected_owner_id": NSNull(), "extra": "unknown"],
            ["url": "https://join-cosign.com/staff/support?ticket=\(caseID)", "expected_owner_id": NSNull()],
            ["url": "https://join-cosign.com/campaigns/\(campaignID)?version=21&token=secret", "expected_owner_id": NSNull()],
            ["url": "https://join-cosign.com/support", "expected_owner_id": "not-a-uuid"],
        ] {
            let invalidData = try! JSONSerialization.data(withJSONObject: invalidRecord)
            precondition(NativeWorkspaceLinkStore.decode(invalidData) == nil)
        }
        precondition(NativeWorkspaceLinkStore.decode(Data("not-json".utf8)) == nil)

        let persistence = MemoryWorkspaceLinkPersistence()
        NativeWorkspaceLinkStore.replace(campaignRequest, using: persistence)
        precondition(NativeWorkspaceLinkStore.load(using: persistence)?.link == campaignRequest.link)
        NativeWorkspaceLinkStore.replace(caseRequest, using: persistence)
        precondition(NativeWorkspaceLinkStore.load(using: persistence)?.link == caseRequest.link)
        precondition(NativeWorkspaceLinkStore.load(using: persistence)?.expectedOwnerID == nil)
        NativeWorkspaceLinkStore.replace(nil, using: persistence)
        precondition(persistence.storedData == nil)
        precondition(NativeWorkspaceLinkStore.load(using: persistence) == nil)

        persistence.storedData = Data("malformed".utf8)
        precondition(NativeWorkspaceLinkStore.load(using: persistence) == nil)
        precondition(persistence.storedData == nil, "Malformed storage must not remain as a stale request.")
        persistence.storedData = campaignData
        persistence.failNextDataWrite = true
        NativeWorkspaceLinkStore.replace(caseRequest, using: persistence)
        precondition(persistence.storedData == nil, "A failed replacement should best-effort remove the prior request.")

        let stagingHost = SupabaseBackendHostPolicy.stagingProjectHost
        let productionHost = SupabaseBackendHostPolicy.productionProjectHost
        let stagingAccount = NativeWorkspaceLinkStore.keychainAccount(info: [
            "COSIGN_BACKEND_ENVIRONMENT": "staging",
            "COSIGN_SUPABASE_URL": "https://\(stagingHost)",
        ])
        let productionAccount = NativeWorkspaceLinkStore.keychainAccount(info: [
            "COSIGN_BACKEND_ENVIRONMENT": "production",
            "COSIGN_SUPABASE_URL": "https://\(productionHost)",
        ])
        precondition(stagingAccount == "pending-workspace-link.staging.https-\(stagingHost)")
        precondition(productionAccount == "pending-workspace-link.production.https-\(productionHost)")
        precondition(stagingAccount != productionAccount)
        let localHostAccount = NativeWorkspaceLinkStore.keychainAccount(info: [
            "COSIGN_BACKEND_ENVIRONMENT": "development",
            "COSIGN_SUPABASE_URL": "http://localhost:54321",
        ])
        let localIPAddressAccount = NativeWorkspaceLinkStore.keychainAccount(info: [
            "COSIGN_BACKEND_ENVIRONMENT": "development",
            "COSIGN_SUPABASE_URL": "http://127.0.0.1:54321",
        ])
        let otherRelayPortAccount = NativeWorkspaceLinkStore.keychainAccount(info: [
            "COSIGN_BACKEND_ENVIRONMENT": "development",
            "COSIGN_SUPABASE_URL": "http://localhost:54322",
        ])
        precondition(localHostAccount == "pending-workspace-link.development.http-localhost-54321")
        precondition(localIPAddressAccount == "pending-workspace-link.development.http-127.0.0.1-54321")
        precondition(otherRelayPortAccount == "pending-workspace-link.development.http-localhost-54322")
        precondition(localHostAccount != otherRelayPortAccount)
        precondition(NativeWorkspaceLinkStore.keychainAccount(info: [
            "COSIGN_BACKEND_ENVIRONMENT": "production",
            "COSIGN_SUPABASE_URL": "https://\(stagingHost)",
        ]) == nil)
        precondition(NativeWorkspaceLinkStore.keychainAccount(info: [
            "COSIGN_BACKEND_ENVIRONMENT": "staging",
            "COSIGN_SUPABASE_URL": "https://user:password@\(stagingHost)/?token=secret",
        ]) == nil)
    }
}
