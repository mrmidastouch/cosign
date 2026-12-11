import Foundation

@main
struct PartnerMutationAttemptRecoveryTests {
    static func main() throws {
        let ownerID = UUID()
        let otherOwnerID = UUID()
        let partnerID = UUID()
        let otherPartnerID = UUID()
        let workspaceID = UUID()
        let otherWorkspaceID = UUID()

        let assigned = CosignPartnerBrandSummary(
            workspace_id: workspaceID, brand_name: "Assigned QA Brand", relationship_kind: .assigned
        )
        let campaign = CosignPartnerCampaignSummary(
            campaign_id: UUID(), workspace_id: workspaceID, brand_name: assigned.brand_name,
            campaign_title: "QA campaign", campaign_kind: "ugc", campaign_state: "draft",
            visibility: "invite_only", created_at: "2026-11-25T12:00:00Z", published_at: nil
        )
        let revision = String(repeating: "0123456789abcdef", count: 4)
        let summary = CosignPartnerWorkspaceSummary(brands: [assigned], campaigns: [campaign], revision: revision)
        try expect(summary.isValid, "A campaign in the assigned workspace can be presented")
        try expect(summary.assignmentScope == [
            CosignPartnerAssignmentScope(workspace_id: workspaceID, relationship_kind: .assigned)
        ], "The scope binds the relationship to the workspace")
        try expect(summary.assignmentScope != [
            CosignPartnerAssignmentScope(workspace_id: workspaceID, relationship_kind: .referred)
        ], "A changed relationship invalidates the cached summary")
        try expect(!CosignPartnerWorkspaceSummary(brands: [], campaigns: [campaign], revision: revision).isValid,
                   "A campaign outside the assigned Brand list must not be shown")
        for invalidRevision in ["", String(revision.dropLast()), revision + "0", revision.uppercased(),
                                String(repeating: "g", count: 64), String(repeating: "ａ", count: 64)] {
            try expect(!CosignPartnerWorkspaceSummary(brands: [assigned], campaigns: [campaign], revision: invalidRevision).isValid,
                       "Only a lowercase, 64-byte hexadecimal revision is valid")
        }
        let renamedBrand = CosignPartnerBrandSummary(
            workspace_id: workspaceID, brand_name: "Other Brand", relationship_kind: .assigned
        )
        let sameNameDifferentWorkspace = CosignPartnerBrandSummary(
            workspace_id: otherWorkspaceID, brand_name: assigned.brand_name, relationship_kind: .assigned
        )
        for brands in [[renamedBrand], [sameNameDifferentWorkspace], [assigned, renamedBrand]] {
            try expect(!CosignPartnerWorkspaceSummary(brands: brands, campaigns: [campaign], revision: revision).isValid,
                       "A campaign must name its exact assigned workspace, whose ID can appear only once")
        }
        try expect(!CosignPartnerWorkspaceSummary(brands: [assigned], campaigns: [campaign, campaign], revision: revision).isValid,
                   "Duplicate campaign IDs cannot be presented")
        let legacy = try JSONDecoder().decode(PartnerSummaryEnvelope.self, from: Data("""
            {
              "brands":[{"workspace_id":"\(workspaceID)","brand_name":"Assigned QA Brand","relationship_kind":"assigned"}],
              "campaigns":[{
                "campaign_id":"\(campaign.id)","workspace_id":"\(workspaceID)","brand_name":"Assigned QA Brand",
                "campaign_title":"QA campaign","campaign_kind":"ugc","campaign_state":"draft",
                "visibility":"invite_only","created_at":"2026-11-25T12:00:00Z","published_at":null
              }]
            }
            """.utf8))
        let legacySummary = CosignPartnerWorkspaceSummary(
            brands: legacy.brands, campaigns: legacy.campaigns, revision: legacy.revision
        )
        try expect(legacySummary.revision == nil && legacySummary.isValid && legacySummary.assignmentScope == summary.assignmentScope,
                   "Legacy envelopes without a revision retain exact scoped rows")
        print("Partner snapshot revision, exact Brand binding, and legacy decoding tests passed.")

        let access = try PartnerMutationAttemptStore.accessAttempt(
            ownerID: ownerID, partnerUserID: partnerID, active: true
        )
        defer {
            try? PartnerMutationAttemptStore.clearAccess(
                ownerID: ownerID, partnerUserID: partnerID, requestID: access.requestID
            )
        }
        let decoder = JSONDecoder()
        let accessReceipt = try decoder.decode(PartnerManagementReceipt.self, from: Data("""
            {"user_id":"\(partnerID)","active":true}
            """.utf8))
        try expect(accessReceipt.confirms(access), "The exact saved access grant can be confirmed")
        try expect(!accessReceipt.confirms(PartnerAccessMutationAttempt(
            partnerUserID: otherPartnerID, active: true, requestID: access.requestID
        )), "An access receipt for a different Partner must fail")
        try expect(!accessReceipt.confirms(PartnerAccessMutationAttempt(
            partnerUserID: partnerID, active: false, requestID: access.requestID
        )), "An access receipt for the opposite action must fail")
        try expect(try decoder.decode(PartnerManagementReceipt?.self, from: Data("null".utf8)) == nil,
                   "A missing server receipt decodes as nil")
        try expect(
            try PartnerMutationAttemptStore.accessAttempts(ownerID: ownerID) == [access],
            "saved access intent must survive reading current server state"
        )
        try expect(
            try PartnerMutationAttemptStore.accessAttempt(
                ownerID: ownerID, partnerUserID: partnerID, active: true
            ) == access,
            "access retries must reuse the saved request ID"
        )
        try expectThrows(PartnerMutationAttemptStoreError.pendingAttemptConflict) {
            _ = try PartnerMutationAttemptStore.accessAttempt(
                ownerID: ownerID, partnerUserID: partnerID, active: false
            )
        }
        let wrongAccessRequestID = UUID()
        try PartnerMutationAttemptStore.clearAccess(
            ownerID: ownerID, partnerUserID: partnerID, requestID: wrongAccessRequestID
        )
        try expect(
            try PartnerMutationAttemptStore.accessAttempt(
                ownerID: ownerID, partnerUserID: partnerID, active: true
            ) == access,
            "a stale cleanup must not clear the current access request"
        )
        try PartnerMutationAttemptStore.clearAccess(
            ownerID: ownerID, partnerUserID: partnerID, requestID: access.requestID
        )
        let revocation = try PartnerMutationAttemptStore.accessAttempt(
            ownerID: ownerID, partnerUserID: partnerID, active: false
        )
        defer {
            try? PartnerMutationAttemptStore.clearAccess(
                ownerID: ownerID, partnerUserID: partnerID, requestID: revocation.requestID
            )
        }
        try expect(revocation.requestID != access.requestID,
                   "a confirmed access retry permits a new opposite action")
        try expect(
            try PartnerMutationAttemptStore.accessAttempts(ownerID: ownerID) == [revocation],
            "refreshing state alone must retain an uncertain revocation request"
        )
        try expect(
            try PartnerMutationAttemptStore.accessAttempt(
                ownerID: ownerID, partnerUserID: partnerID, active: false
            ) == revocation,
            "a revocation retry must keep its original request ID after a read"
        )
        let otherOwnerAccess = try PartnerMutationAttemptStore.accessAttempt(
            ownerID: otherOwnerID, partnerUserID: partnerID, active: true
        )
        defer {
            try? PartnerMutationAttemptStore.clearAccess(
                ownerID: otherOwnerID, partnerUserID: partnerID, requestID: otherOwnerAccess.requestID
            )
        }
        try expect(otherOwnerAccess.requestID != revocation.requestID,
                   "access attempts must be scoped to the acting owner")

        let assignment = try PartnerMutationAttemptStore.assignmentAttempt(
            ownerID: ownerID,
            partnerUserID: partnerID,
            workspaceID: workspaceID,
            relationshipKind: .assigned,
            active: true
        )
        defer {
            try? PartnerMutationAttemptStore.clearAssignment(
                ownerID: ownerID,
                partnerUserID: partnerID,
                workspaceID: workspaceID,
                requestID: assignment.requestID
            )
        }
        let assignmentReceipt = try decoder.decode(PartnerManagementReceipt.self, from: Data("""
            {"user_id":"\(partnerID)","active":true,"workspace_id":"\(workspaceID)",
             "relationship_kind":"assigned","assignment_id":"\(UUID())"}
            """.utf8))
        try expect(assignmentReceipt.confirms(assignment), "The exact saved Brand assignment can be confirmed")
        try expect(!assignmentReceipt.confirms(access), "An assignment receipt cannot confirm a grant")
        try expect(!assignmentReceipt.confirms(PartnerAssignmentMutationAttempt(
            partnerUserID: partnerID, workspaceID: otherWorkspaceID,
            relationshipKind: .assigned, active: true, requestID: assignment.requestID
        )), "A receipt for a different Brand must fail")
        try expect(!assignmentReceipt.confirms(PartnerAssignmentMutationAttempt(
            partnerUserID: partnerID, workspaceID: workspaceID,
            relationshipKind: .referred, active: true, requestID: assignment.requestID
        )), "A receipt for a different relationship must fail")
        let receiptWithoutAssignmentID = try decoder.decode(PartnerManagementReceipt.self, from: Data("""
            {"user_id":"\(partnerID)","active":true,"workspace_id":"\(workspaceID)",
             "relationship_kind":"assigned","assignment_id":null}
            """.utf8))
        try expect(!receiptWithoutAssignmentID.confirms(assignment),
                   "A successful grant must identify the assignment")
        try expect(
            try PartnerMutationAttemptStore.assignmentAttempts(
                ownerID: ownerID, partnerUserID: partnerID
            ) == [assignment],
            "saved assignment intent must survive reading current assignment state"
        )
        try expect(
            try PartnerMutationAttemptStore.assignmentAttempt(
                ownerID: ownerID,
                partnerUserID: partnerID,
                workspaceID: workspaceID,
                relationshipKind: .assigned,
                active: true
            ) == assignment,
            "assignment retries must reuse the saved request ID"
        )
        try expectThrows(PartnerMutationAttemptStoreError.pendingAttemptConflict) {
            _ = try PartnerMutationAttemptStore.assignmentAttempt(
                ownerID: ownerID,
                partnerUserID: partnerID,
                workspaceID: workspaceID,
                relationshipKind: .referred,
                active: true
            )
        }
        try expectThrows(PartnerMutationAttemptStoreError.pendingAttemptConflict) {
            _ = try PartnerMutationAttemptStore.assignmentAttempt(
                ownerID: ownerID,
                partnerUserID: partnerID,
                workspaceID: workspaceID,
                relationshipKind: .assigned,
                active: false
            )
        }
        let otherPartnerAssignment = try PartnerMutationAttemptStore.assignmentAttempt(
            ownerID: ownerID,
            partnerUserID: otherPartnerID,
            workspaceID: workspaceID,
            relationshipKind: .assigned,
            active: true
        )
        defer {
            try? PartnerMutationAttemptStore.clearAssignment(
                ownerID: ownerID,
                partnerUserID: otherPartnerID,
                workspaceID: workspaceID,
                requestID: otherPartnerAssignment.requestID
            )
        }
        try expect(otherPartnerAssignment.requestID != assignment.requestID,
                   "assignment attempts must be scoped to the Partner")
        let otherWorkspaceAssignment = try PartnerMutationAttemptStore.assignmentAttempt(
            ownerID: ownerID,
            partnerUserID: partnerID,
            workspaceID: otherWorkspaceID,
            relationshipKind: .assigned,
            active: true
        )
        defer {
            try? PartnerMutationAttemptStore.clearAssignment(
                ownerID: ownerID,
                partnerUserID: partnerID,
                workspaceID: otherWorkspaceID,
                requestID: otherWorkspaceAssignment.requestID
            )
        }
        try expect(otherWorkspaceAssignment.requestID != assignment.requestID,
                   "assignment attempts must be scoped to the Brand workspace")

        let wrongAssignmentRequestID = UUID()
        try PartnerMutationAttemptStore.clearAssignment(
            ownerID: ownerID,
            partnerUserID: partnerID,
            workspaceID: workspaceID,
            requestID: wrongAssignmentRequestID
        )
        try expect(
            try PartnerMutationAttemptStore.assignmentAttempt(
                ownerID: ownerID,
                partnerUserID: partnerID,
                workspaceID: workspaceID,
                relationshipKind: .assigned,
                active: true
            ) == assignment,
            "a stale cleanup must not clear the current assignment request"
        )
        try PartnerMutationAttemptStore.clearAssignment(
            ownerID: ownerID,
            partnerUserID: partnerID,
            workspaceID: workspaceID,
            requestID: assignment.requestID
        )
        let removal = try PartnerMutationAttemptStore.assignmentAttempt(
            ownerID: ownerID,
            partnerUserID: partnerID,
            workspaceID: workspaceID,
            relationshipKind: .assigned,
            active: false
        )
        defer {
            try? PartnerMutationAttemptStore.clearAssignment(
                ownerID: ownerID,
                partnerUserID: partnerID,
                workspaceID: workspaceID,
                requestID: removal.requestID
            )
        }
        try expect(removal.requestID != assignment.requestID,
                   "a confirmed assignment retry permits a new opposite action")
        try expect(
            try PartnerMutationAttemptStore.assignmentAttempts(
                ownerID: ownerID, partnerUserID: partnerID
            ).contains(removal),
            "refreshing state alone must retain an uncertain assignment removal"
        )
        try expect(
            try PartnerMutationAttemptStore.assignmentAttempt(
                ownerID: ownerID,
                partnerUserID: partnerID,
                workspaceID: workspaceID,
                relationshipKind: .assigned,
                active: false
            ) == removal,
            "a removal retry must keep its original request ID after a read"
        )

        print("Partner access and assignment recovery tests passed.")
    }

    private static func expect(_ condition: @autoclosure () throws -> Bool, _ message: String) throws {
        guard try condition() else { throw TestFailure(message: message) }
    }

    private static func expectThrows(
        _ expected: PartnerMutationAttemptStoreError,
        _ body: () throws -> Void
    ) throws {
        do {
            try body()
        } catch let error as PartnerMutationAttemptStoreError {
            switch (expected, error) {
            case (.pendingAttemptConflict, .pendingAttemptConflict): return
            default: throw TestFailure(message: "Unexpected store error: \(error)")
            }
        }
        throw TestFailure(message: "Expected pending-attempt conflict.")
    }
}

private struct TestFailure: Error, CustomStringConvertible {
    let message: String
    var description: String { message }
}
