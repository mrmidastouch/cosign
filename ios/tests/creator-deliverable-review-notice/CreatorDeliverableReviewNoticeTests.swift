import Foundation

@main
enum CreatorDeliverableReviewNoticeTests {
    private static let notificationID = UUID()
    private static let ownerID = UUID()
    private static let campaignID = UUID()
    private static let dealID = UUID()
    private static let deliverableID = UUID()
    private static let oldRequestID = UUID()
    private static let recentRequestID = UUID()
    private static let approvalRequestID = UUID()
    private static let zeroID = UUID(uuidString: "00000000-0000-0000-0000-000000000000")!
    private static let noticePath = "/deals/\(dealID.uuidString.lowercased())#deliverable-\(deliverableID.uuidString.lowercased())"

    static func main() throws {
        try parsesExactCreatorNotice()
        try resolvesHistoricalRevisionAndApproval()
        try rejectsAmbiguousAndUnavailableDecisions()
        try checksQueuedNoticeIdentityAndOwner()
        print("Creator deliverable review notices passed exact routing, historical decisions, and ambiguity checks.")
    }

    private static func parsesExactCreatorNotice() throws {
        let notice = try target(notification(event: "revision_requested", requestID: oldRequestID))
        precondition(notice.notificationID == notificationID && notice.dealID == dealID)
        precondition(notice.deliverableID == deliverableID && notice.requestID == oldRequestID && notice.event == .revisionRequested)
        let approval = try target(notification(event: "deliverable_approved", requestID: approvalRequestID))
        precondition(approval.requestID == approvalRequestID && approval.event == .deliverableApproved)

        let invalidRows = try [
            ("missing deal", notification(event: "revision_requested", requestID: oldRequestID, structuredDealID: nil)),
            ("conflicting deal", notification(event: "revision_requested", requestID: oldRequestID, structuredDealID: UUID())),
            ("second fragment", notification(event: "revision_requested", requestID: oldRequestID, path: noticePath + "#extra")),
            ("unexpected query", notification(event: "revision_requested", requestID: oldRequestID,
                path: noticePath.replacingOccurrences(of: "#", with: "?other=1#"))),
            ("bad anchor", notification(event: "revision_requested", requestID: oldRequestID,
                path: noticePath.replacingOccurrences(of: "#deliverable-", with: "#other-"))),
            ("encoded ID", notification(event: "revision_requested", requestID: oldRequestID,
                path: noticePath.replacingOccurrences(of: "#deliverable-", with: "#deliverable-%7B"))),
            ("Brand submission", notification(event: "deliverable_submitted", requestID: oldRequestID)),
            ("unknown event", notification(event: "future_deliverable_decision", requestID: oldRequestID)),
        ]
        for (reason, malformed) in invalidRows {
            precondition(malformed.target(for: .creator) == nil, "An invalid notice must not route: \(reason).")
        }
        let creatorOnly = try notification(event: "revision_requested", requestID: oldRequestID)
        precondition(creatorOnly.target(for: .brand) == nil)

        let workspaceID = UUID()
        let brandPath = "/brand/inbox/\(dealID.uuidString)?workspace=\(workspaceID.uuidString)#deliverable-\(deliverableID.uuidString)"
        let brand = try notification(event: "deliverable_submitted", requestID: oldRequestID, path: brandPath)
        guard case .brandDeliverable(let target) = brand.target(for: .brand) else {
            preconditionFailure("Brand submission notices should retain their existing workspace route.")
        }
        precondition(target.workspaceID == workspaceID && target.deliverableID == deliverableID)
        precondition(brand.target(for: .creator) == nil)
    }

    private static func resolvesHistoricalRevisionAndApproval() throws {
        let revision = try target(notification(event: "revision_requested", requestID: oldRequestID))
        let approval = try target(notification(event: "deliverable_approved", requestID: approvalRequestID))
        let earlier = event("revision_requested", version: 1, requestID: oldRequestID, feedback: "Add the logo at the start.")
        let later = event("revision_requested", version: 2, requestID: recentRequestID, feedback: "Replace the final frame.")
        let final = event("approved", version: 3, requestID: approvalRequestID)
        let submitted = try deliverable(state: .revisionRequested, currentVersion: 2, reviews: [earlier, later])
        let completed = try deliverable(state: .approved, currentVersion: 3, reviews: [earlier, later, final])

        for current in [submitted, completed] {
            let historical = revision.review(in: [current], dealID: dealID)
            precondition(historical?.version == 1 && historical?.request_id == oldRequestID && historical?.event == "revision_requested")
            precondition(historical?.feedback == "Add the logo at the start.")
            precondition(current.review_history[1].feedback == "Replace the final frame.")
        }
        let confirmed = approval.review(in: [completed], dealID: dealID)
        precondition(confirmed?.version == 3 && confirmed?.request_id == approvalRequestID && confirmed?.event == "approved")
        precondition(confirmed?.feedback == nil, "An approval does not need feedback to resolve.")
        precondition(approval.review(in: [submitted], dealID: dealID) == nil)
    }

    private static func rejectsAmbiguousAndUnavailableDecisions() throws {
        let notice = try target(notification(event: "revision_requested", requestID: oldRequestID))
        let decision = event("revision_requested", version: 1, requestID: oldRequestID, feedback: "One revision")
        let duplicate = event("revision_requested", version: 2, requestID: oldRequestID, feedback: "Duplicate request")
        let conflict = event("approved", version: 2, requestID: oldRequestID)
        let selfDecision = event("revision_requested", version: 1, requestID: oldRequestID, feedback: "Same actor", byMe: true)
        let otherRequest = event("revision_requested", version: 2, requestID: recentRequestID, feedback: "A different request")
        let good = try deliverable(reviews: [decision])
        let wrongItem = try deliverable(id: UUID(), reviews: [decision])
        precondition(notice.review(in: [good], dealID: UUID()) == nil)
        precondition(notice.review(in: [wrongItem], dealID: dealID) == nil)
        precondition(notice.review(in: [], dealID: dealID) == nil)
        precondition(notice.review(in: [good, good], dealID: dealID) == nil, "A duplicate deliverable makes the target ambiguous.")

        for reviews in [[duplicate, decision], [decision, conflict], [conflict], [selfDecision], [otherRequest], []] {
            let item = try deliverable(reviews: reviews)
            precondition(notice.review(in: [item], dealID: dealID) == nil, "The notice must not substitute another decision.")
        }
        let unsupported = CreatorDeliverableNoticeTarget(
            notificationID: notificationID, dealID: dealID, deliverableID: deliverableID,
            requestID: oldRequestID, event: .deliverableSubmitted
        )
        precondition(unsupported.review(in: [good], dealID: dealID) == nil)

        let zeroRequest = try target(notification(event: "revision_requested", requestID: zeroID))
        let zeroDecision = event("revision_requested", version: 1, requestID: zeroID, feedback: "Exact zero-valued request")
        let zeroItem = try deliverable(reviews: [zeroDecision])
        precondition(zeroRequest.review(in: [good], dealID: dealID) == nil)
        precondition(zeroRequest.review(in: [zeroItem], dealID: dealID)?.request_id == zeroID)
    }

    private static func checksQueuedNoticeIdentityAndOwner() throws {
        let original = try notification(event: "revision_requested", requestID: oldRequestID)
        let replacement = try notification(event: "revision_requested", requestID: recentRequestID)
        let approved = try notification(event: "deliverable_approved", requestID: oldRequestID)
        let enabled = InAppNotificationInteractionPolicy.ReleaseDestinations(
            marketplace: false, dealCommunication: false, support: false, deliverables: true
        )
        let disabled = InAppNotificationInteractionPolicy.ReleaseDestinations(
            marketplace: false, dealCommunication: false, support: false
        )
        let route = CosignNotificationTarget.creatorDeliverable(target(original))
        let queued = InAppNotificationInteractionPolicy.QueuedOpen(notificationID: notificationID, ownerID: ownerID, target: route)
        precondition(queued.resolve(in: [original], ownerID: ownerID, role: .creator, release: enabled)?.id == notificationID)
        precondition(queued.resolve(in: [original], ownerID: UUID(), role: .creator, release: enabled) == nil)
        precondition(queued.resolve(in: [original], ownerID: ownerID, role: .creator, release: disabled) == nil)
        precondition(queued.resolve(in: [replacement], ownerID: ownerID, role: .creator, release: enabled) == nil)
        precondition(queued.resolve(in: [approved], ownerID: ownerID, role: .creator, release: enabled) == nil)
    }

    private static func target(_ row: InAppNotificationRow) -> CreatorDeliverableNoticeTarget {
        guard case .creatorDeliverable(let notice) = row.target(for: .creator) else {
            preconditionFailure("Expected a Creator deliverable review route.")
        }
        return notice
    }

    private static func notification(
        event: String, requestID: UUID, path: String = noticePath, structuredDealID: UUID? = dealID
    ) throws -> InAppNotificationRow {
        var outcome: [String: Any] = [
            "notification_id": notificationID.uuidString, "event_type": event,
            "source_message_id": requestID.uuidString, "campaign_id": campaignID.uuidString,
            "target_path": path, "created_at": "2026-11-30T16:00:00Z",
        ]
        outcome["deal_id"] = structuredDealID?.uuidString
        return try decode(InAppNotificationRow.self, outcome)
    }

    private static func event(
        _ event: String, version: Int, requestID: UUID, feedback: String? = nil, byMe: Bool = false
    ) -> [String: Any] {
        var row: [String: Any] = [
            "event": event, "version": version, "request_id": requestID.uuidString,
            "occurred_at": "2026-11-29T12:00:00Z", "by_me": byMe,
        ]
        row["feedback"] = feedback
        return row
    }

    private static func deliverable(
        id: UUID = deliverableID, state: DealDeliverableState = .revisionRequested,
        currentVersion: Int = 2, reviews: [[String: Any]]
    ) throws -> DealDeliverable {
        let submissionRequestID = UUID()
        let submittedAt = "2026-11-29T09:00:00Z"
        func submissionURL(version: Int) -> String { "https://example.test/product-video/\(version)" }
        let submissions: [[String: Any]] = (1...currentVersion).reversed().map { version in
            ["version": version, "url": submissionURL(version: version), "submitted_at": submittedAt,
             "request_id": (version == currentVersion ? submissionRequestID : UUID()).uuidString, "submitted_by_me": true]
        }
        return try decode(DealDeliverable.self, [
            "deliverable_id": id.uuidString, "campaign_item_id": UUID().uuidString,
            "item_position": 1, "title": "Product video", "state": state.rawValue,
            "current_version": currentVersion, "workflow_open": true, "reviewed_version": currentVersion,
            "review_started_at": "2026-11-29T12:00:00Z", "current_url": submissionURL(version: currentVersion),
            "current_request_id": submissionRequestID.uuidString, "current_submitted_at": submittedAt,
            "current_submitted_by_me": true, "submission_history": submissions, "review_history": reviews,
        ])
    }

    private static func decode<Value: Decodable>(_ type: Value.Type, _ payload: [String: Any]) throws -> Value {
        try JSONDecoder().decode(type, from: JSONSerialization.data(withJSONObject: payload))
    }
}
