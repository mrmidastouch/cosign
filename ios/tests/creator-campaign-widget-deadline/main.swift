import Foundation

@main
enum CreatorCampaignWidgetDeadlineTests {
    static func main() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let close = now.addingTimeInterval(3_600)
        let snapshot = CosignCreatorCampaignWidgetSnapshot(
            campaignID: "b2b85cf4-521f-462e-b7ce-e47550d370b1",
            title: "Skincare campaign",
            brandName: "Cosign QA Studio",
            campaignType: "UGC",
            compensation: "$125.00",
            applicationsCloseAt: close,
            updatedAt: now
        )

        expect(snapshot.acceptsApplications(at: now), "an open campaign stays open before its deadline")
        expect(!snapshot.acceptsApplications(at: close), "the exact closing instant is closed")
        expect(!snapshot.acceptsApplications(at: close.addingTimeInterval(1)), "a campaign stays closed after its deadline")
        expect(snapshot.nextApplicationsCloseEntry(after: now) == close, "the widget schedules a closed-state entry at the deadline")
        expect(snapshot.nextApplicationsCloseEntry(after: close) == nil, "an elapsed deadline is not scheduled again")

        let noDeadline = CosignCreatorCampaignWidgetSnapshot(
            campaignID: snapshot.campaignID,
            title: snapshot.title,
            brandName: snapshot.brandName,
            campaignType: snapshot.campaignType,
            compensation: nil,
            applicationsCloseAt: nil,
            updatedAt: now
        )
        expect(noDeadline.acceptsApplications(at: now.addingTimeInterval(10_000)), "an open campaign without a deadline remains open")
        expect(noDeadline.nextApplicationsCloseEntry(after: now) == nil, "an undated campaign adds no close entry")

        let encoded = try JSONEncoder().encode(noDeadline)
        let decoded = try JSONDecoder().decode(CosignCreatorCampaignWidgetSnapshot.self, from: encoded)
        expect(decoded == noDeadline, "deadline metadata survives App Group snapshot encoding")

        let legacyJSON = #"{"campaignID":"b2b85cf4-521f-462e-b7ce-e47550d370b1","title":"Skincare campaign","brandName":"Cosign QA Studio","campaignType":"UGC","compensation":null,"updatedAt":0}"#.data(using: .utf8)!
        let legacy = try JSONDecoder().decode(CosignCreatorCampaignWidgetSnapshot.self, from: legacyJSON)
        expect(legacy.applicationsCloseAt == nil, "existing widget snapshots without a deadline remain readable")

        let privateDeadline = CosignCreatorDeadlineWidgetSnapshot(
            ownerID: "7925863d-9d90-4f8f-aa9a-10715466e8fc",
            dealID: "b2b85cf4-521f-462e-b7ce-e47550d370b1",
            title: "Skincare campaign",
            brandName: "Cosign QA Studio",
            dueAt: close,
            updatedAt: now
        )
        expect(privateDeadline.isValid, "a complete owner-bound deadline is accepted")
        let privateRoundTrip = try JSONDecoder().decode(
            CosignCreatorDeadlineWidgetSnapshot.self,
            from: JSONEncoder().encode(privateDeadline)
        )
        expect(privateRoundTrip == privateDeadline, "private deadline snapshot survives App Group encoding")

        let privateOwnerA = UUID(uuidString: privateDeadline.ownerID)!
        let privateOwnerB = UUID(uuidString: "4f68d2d4-3571-4c8e-8f79-3ed4b4dba4f0")!
        let authSessionA1 = UUID(uuidString: "b3d590ee-a71e-43f8-9e8f-c6f85ad910cf")!
        let authSessionA2 = UUID(uuidString: "3a28e5d9-8b08-45d0-93d1-061eb7047f0e")!
        let authSessionB = UUID(uuidString: "04d7ef54-bf71-49f3-9969-4fab9c6d4683")!
        let progressA = CosignCreatorWidgetSnapshot(
            ownerID: privateOwnerA.uuidString.lowercased(),
            creditsBalance: 45,
            currentRankName: "Starter",
            currentRankCredits: 0,
            nextRankName: "Featured",
            nextRankCredits: 100,
            updatedAt: now
        )
        let deadlineB = CosignCreatorDeadlineWidgetSnapshot(
            ownerID: privateOwnerB.uuidString.lowercased(),
            dealID: "3da54aaf-274e-4f72-8475-536e074d0d9d",
            title: "Travel campaign",
            brandName: "Cosign QA Studio",
            dueAt: close,
            updatedAt: now
        )
        let progressB = CosignCreatorWidgetSnapshot(
            ownerID: privateOwnerB.uuidString.lowercased(),
            creditsBalance: 80,
            currentRankName: "Featured",
            currentRankCredits: 50,
            nextRankName: "Icon",
            nextRankCredits: 150,
            updatedAt: now
        )
        let suiteName = "com.join-cosign.widget-test.\(UUID().uuidString)"
        guard let isolatedDefaults = UserDefaults(suiteName: suiteName) else {
            throw NSError(domain: "CreatorCampaignWidgetDeadlineTests", code: 1)
        }
        isolatedDefaults.removePersistentDomain(forName: suiteName)
        defer { isolatedDefaults.removePersistentDomain(forName: suiteName) }
        isolatedDefaults.set(
            try JSONEncoder().encode(progressA),
            forKey: "cosign.creator-progress-widget.v1"
        )
        isolatedDefaults.set(
            try JSONEncoder().encode(privateDeadline),
            forKey: "cosign.creator-deadline-widget.v1"
        )
        let privateStore = CosignCreatorPrivateWidgetStore(defaults: isolatedDefaults)
        expect(privateStore.activeBinding == nil, "Private widget data needs an explicit active owner binding")
        expect(privateStore.progress() == nil, "Legacy progress without a session binding fails closed")
        expect(privateStore.deadline() == nil, "Legacy deadline without a session binding fails closed")

        expect(privateStore.activate(ownerID: privateOwnerA, authSessionID: authSessionA1),
               "The first confirmed identity establishes a private widget session")
        guard let bindingA1 = privateStore.activeBinding else {
            throw NSError(domain: "CreatorCampaignWidgetDeadlineTests", code: 2)
        }
        expect(bindingA1.ownerID == privateOwnerA && bindingA1.authSessionID == authSessionA1,
               "The private widget binding records the exact owner and auth session")
        expect(isolatedDefaults.data(forKey: "cosign.creator-progress-widget.v1") == nil,
               "Activating an owner removes unbound legacy progress")
        expect(isolatedDefaults.data(forKey: "cosign.creator-deadline-widget.v1") == nil,
               "Activating an owner removes unbound legacy deadline")
        expect(privateStore.saveProgress(progressA, binding: bindingA1), "Owner A progress can be saved under its active binding")
        expect(privateStore.saveDeadline(privateDeadline, binding: bindingA1), "Owner A deadline can be saved under its active binding")
        expect(privateStore.progress() == progressA, "Owner A progress round-trips through the injected suite")
        expect(privateStore.deadline() == privateDeadline, "Owner A deadline round-trips through the injected suite")
        expect(!privateStore.activate(ownerID: privateOwnerA, authSessionID: authSessionA1),
               "Reactivating the same owner and auth session does not clear stable snapshots")
        expect(privateStore.activeBinding == bindingA1, "The same identity keeps its stable generation")
        expect(privateStore.progress() == progressA && privateStore.deadline() == privateDeadline,
               "Same-owner activation preserves both private snapshots")

        expect(privateStore.activate(ownerID: privateOwnerA, authSessionID: authSessionA2),
               "A replacement auth session for the same owner creates a new binding")
        guard let bindingA2 = privateStore.activeBinding else {
            throw NSError(domain: "CreatorCampaignWidgetDeadlineTests", code: 3)
        }
        expect(bindingA2.ownerID == privateOwnerA && bindingA2.authSessionID == authSessionA2
               && bindingA2.generation != bindingA1.generation,
               "Same-owner auth replacement receives a distinct generation")
        expect(privateStore.progress() == nil && privateStore.deadline() == nil,
               "Replacing the owner’s auth session drops both private snapshots")
        expect(!privateStore.saveProgress(progressA, binding: bindingA1),
               "A late write from the superseded same-owner session is rejected")
        expect(!privateStore.saveDeadline(privateDeadline, binding: bindingA1),
               "A late deadline from the superseded same-owner session is rejected")
        expect(!privateStore.clearDeadline(binding: bindingA1),
               "A stale same-owner session cannot clear the current binding")
        expect(privateStore.saveProgress(progressA, binding: bindingA2),
               "The replacement session can save progress")
        expect(privateStore.saveDeadline(privateDeadline, binding: bindingA2),
               "The replacement session can save a deadline")

        expect(privateStore.activate(ownerID: privateOwnerB, authSessionID: authSessionB),
               "Switching owners replaces the private session binding")
        guard let bindingB = privateStore.activeBinding else {
            throw NSError(domain: "CreatorCampaignWidgetDeadlineTests", code: 4)
        }
        expect(bindingB.ownerID == privateOwnerB && bindingB.authSessionID == authSessionB,
               "Owner B becomes the only active widget session")
        expect(privateStore.progress() == nil && privateStore.deadline() == nil,
               "Rejected stale writes cannot repopulate private widget state")
        expect(!privateStore.saveProgress(progressA, binding: bindingA2),
               "A late prior-owner progress write is rejected after switching")
        expect(!privateStore.saveDeadline(privateDeadline, binding: bindingA2),
               "A late prior-owner deadline write is rejected after switching")
        expect(!privateStore.clearDeadline(binding: bindingA2),
               "A prior owner cannot clear the current owner’s deadline")

        expect(privateStore.saveProgress(progressB, binding: bindingB), "Owner B progress can be saved under its active binding")
        expect(privateStore.saveDeadline(deadlineB, binding: bindingB), "Owner B deadline can be saved under its active binding")
        expect(!privateStore.clearDeadline(binding: bindingA2),
               "A late Owner A empty result cannot clear Owner B’s deadline")
        expect(privateStore.deadline() == deadlineB,
               "A wrong-owner clear leaves the active owner’s deadline intact")
        expect(privateStore.clearDeadline(binding: bindingB),
               "The active owner can clear its own confirmed empty deadline list")
        expect(privateStore.deadline() == nil, "Clearing a deadline removes only the deadline snapshot")
        expect(privateStore.progress() == progressB, "Clearing the deadline preserves Owner B progress")
        privateStore.invalidate()
        expect(privateStore.activeBinding == nil, "Invalidation removes the active owner binding")
        expect(privateStore.progress() == nil && privateStore.deadline() == nil,
               "Invalidation drops both private snapshots")
        expect(isolatedDefaults.data(forKey: "cosign.creator-progress-widget.v1") == nil
               && isolatedDefaults.data(forKey: "cosign.creator-deadline-widget.v1") == nil,
               "Invalidation leaves no legacy private snapshot behind")
        expect(privateStore.activate(ownerID: privateOwnerB, authSessionID: authSessionB),
               "The same auth session can be reactivated after invalidation")
        guard let bindingBAfterReactivation = privateStore.activeBinding else {
            throw NSError(domain: "CreatorCampaignWidgetDeadlineTests", code: 5)
        }
        expect(bindingBAfterReactivation != bindingB,
               "Invalidate and reactivate issues a fresh local generation")
        expect(privateStore.saveProgress(progressB, binding: bindingBAfterReactivation),
               "The reactivated generation accepts current progress")
        expect(privateStore.saveDeadline(deadlineB, binding: bindingBAfterReactivation),
               "The reactivated generation accepts current deadlines")
        expect(!privateStore.saveProgress(progressB, binding: bindingB),
               "A pre-invalidation same-session fetch cannot write after reactivation")
        expect(!privateStore.saveDeadline(deadlineB, binding: bindingB),
               "A pre-invalidation same-session deadline cannot write after reactivation")
        expect(!privateStore.clearDeadline(binding: bindingB),
               "A pre-invalidation same-session empty fetch cannot clear after reactivation")
        expect(privateStore.deadline() == deadlineB,
               "A stale clear leaves the reactivated session’s deadline intact")
        expect(privateStore.progress() == progressB,
               "Stale writes leave reactivated session progress intact")
        privateStore.invalidate()

        let invalidOwner = CosignCreatorDeadlineWidgetSnapshot(
            ownerID: "not-an-owner",
            dealID: privateDeadline.dealID,
            title: privateDeadline.title,
            brandName: privateDeadline.brandName,
            dueAt: close,
            updatedAt: now
        )
        expect(!invalidOwner.isValid, "a snapshot without a valid owner is rejected")
        let unsafeText = CosignCreatorDeadlineWidgetSnapshot(
            ownerID: privateDeadline.ownerID,
            dealID: privateDeadline.dealID,
            title: "Campaign\nfor another account",
            brandName: privateDeadline.brandName,
            dueAt: close,
            updatedAt: now
        )
        expect(!unsafeText.isValid, "control characters are rejected from private widget copy")

        let calendarURL = URL(string: "com.join-cosign.ios://creator-calendar")!
        expect(CosignCreatorDeadlineWidgetSnapshotStore.isCalendarURL(calendarURL), "the Calendar deep link is accepted")
        expect(!CosignCreatorDeadlineWidgetSnapshotStore.isCalendarURL(
            URL(string: "com.join-cosign.ios://creator-calendar?owner=7925863d-9d90-4f8f-aa9a-10715466e8fc")!
        ), "a Calendar deep link cannot carry owner data")
        expect(!CosignCreatorDeadlineWidgetSnapshotStore.isCalendarURL(
            URL(string: "com.join-cosign.ios://creator-board")!
        ), "another widget destination cannot route into Calendar")
        expect(!CosignCreatorDeadlineWidgetSnapshotStore.isCalendarURL(
            URL(string: "https://join-cosign.com/creator-calendar")!
        ), "a web URL cannot impersonate the native Calendar route")

        print("Creator widgets, owner-bound sessions, and deadline privacy checks passed")
    }

    private static func expect(_ condition: @autoclosure () -> Bool, _ message: String) {
        guard condition() else {
            fputs("FAIL: \(message)\n", stderr)
            exit(1)
        }
    }
}
