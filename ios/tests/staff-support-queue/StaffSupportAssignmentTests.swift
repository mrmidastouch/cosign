import Foundation

@main
struct StaffSupportAssignmentTests {
    static func main() throws {
        let ticket = UUID(uuidString: "10000000-0000-0000-0000-000000000001")!
        let request = UUID(uuidString: "10000000-0000-0000-0000-000000000002")!
        let originalRevision = UUID(uuidString: "10000000-0000-0000-0000-000000000003")!
        let currentRevision = UUID(uuidString: "10000000-0000-0000-0000-000000000004")!
        let selectedReviewer = UUID(uuidString: "10000000-0000-0000-0000-000000000005")!
        let currentReviewer = UUID(uuidString: "10000000-0000-0000-0000-000000000006")!
        let decoder = JSONDecoder()
        let encoder = JSONEncoder()

        let unassign = StaffSupportAssignmentAttempt(
            ticketID: ticket, assigneeUserID: nil, expectedRevision: originalRevision, requestID: request
        )
        let firstAssignment = StaffSupportAssignmentAttempt(
            ticketID: ticket, assigneeUserID: selectedReviewer, expectedRevision: nil, requestID: request
        )
        for attempt in [unassign, firstAssignment] {
            let restored = try decoder.decode(
                StaffSupportAssignmentAttempt.self, from: encoder.encode(attempt)
            )
            precondition(restored == attempt, "A restored retry must preserve the original assignment intent")
            let payload = try encoder.encode(CosignStaffAssignmentParameters(attempt: restored))
            let fields = try JSONSerialization.jsonObject(with: payload) as! [String: Any]
            precondition(fields.count == 4, "The assignment RPC must receive all four arguments")
            precondition(fields["p_ticket_id"] as? String == ticket.uuidString)
            precondition(fields["p_request_id"] as? String == request.uuidString)
            if let assignee = attempt.assigneeUserID {
                precondition(fields["p_assignee_user_id"] as? String == assignee.uuidString)
            } else {
                precondition(fields["p_assignee_user_id"] is NSNull, "Unassign must send an explicit null")
            }
            if let revision = attempt.expectedRevision {
                precondition(fields["p_expected_revision"] as? String == revision.uuidString)
            } else {
                precondition(fields["p_expected_revision"] is NSNull, "An untouched case must send a null revision")
            }
        }

        let untouchedRow: [String: Any] = [
            "ticket_id": ticket.uuidString, "revision": NSNull(), "assignee_user_id": NSNull()
        ]
        let untouched = try decoder.decode(StaffSupportAssignmentState.self, from: json(untouchedRow))
        precondition(untouched.ticket_id == ticket && untouched.revision == nil && untouched.assignee_user_id == nil)

        let replayRow: [String: Any] = [
            "ticket_id": ticket.uuidString,
            "revision": currentRevision.uuidString,
            "assignee_user_id": currentReviewer.uuidString,
            "outcome": "replayed"
        ]
        let replay = try decoder.decode(StaffSupportAssignmentResult.self, from: json(replayRow))
        precondition(replay.outcome == .replayed && replay.state.ticket_id == firstAssignment.ticketID)
        precondition(replay.state.revision == currentRevision && replay.state.assignee_user_id == currentReviewer,
                     "A replay must expose the latest server assignment, including a different reviewer")

        for key in ["revision", "assignee_user_id"] {
            let malformedRow = untouchedRow.filter { $0.key != key }
            try expectMissingField(StaffSupportAssignmentState.self, json(malformedRow), key: key, decoder: decoder)
            let malformedReplay = replayRow.filter { $0.key != key }
            try expectMissingField(StaffSupportAssignmentResult.self, json(malformedReplay), key: key, decoder: decoder)
        }

        var unknown = replayRow
        unknown["outcome"] = "confirmed"
        do {
            _ = try decoder.decode(StaffSupportAssignmentResult.self, from: json(unknown))
            preconditionFailure("An unknown assignment outcome must fail decoding")
        } catch DecodingError.dataCorrupted(let context) {
            precondition(context.codingPath.last?.stringValue == "outcome")
        }

        print("Staff assignment payload, durable intent, and current-state reply checks passed.")
    }

    private static func json(_ fields: [String: Any]) throws -> Data {
        try JSONSerialization.data(withJSONObject: fields)
    }

    private static func expectMissingField<T: Decodable>(
        _ type: T.Type, _ data: Data, key: String, decoder: JSONDecoder
    ) throws {
        do {
            _ = try decoder.decode(type, from: data)
            preconditionFailure("The assignment response must contain \(key), even when null")
        } catch DecodingError.keyNotFound(let missing, _) {
            precondition(missing.stringValue == key)
        }
    }
}
