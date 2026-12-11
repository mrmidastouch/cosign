import Foundation

private func report(
    _ suffix: Int,
    createdAt: String = "2026-10-20T12:00:00.000Z",
    state: CreatorSafetyReportState = .open,
    version: Int = 1,
    details: String = "A report detail"
) -> CreatorSafetyReport {
    let id = UUID(uuidString: String(format: "00000000-0000-0000-0000-%012d", suffix))!
    return CreatorSafetyReport(
        report_id: id,
        reporter_handle: "reporter",
        target_handle: "target",
        category: "harassment",
        details: details,
        state: state,
        version: version,
        created_at: createdAt
    )
}

private func expectInvalidPage(_ rows: [CreatorSafetyReport], cursor: CreatorSafetyReportCursor? = nil) {
    do {
        _ = try CreatorSafetyReportReviewPolicy.page(rows: rows, cursor: cursor)
        fatalError("Expected invalid report page")
    } catch CreatorSafetyReportReviewError.invalidResult {
        // Expected.
    } catch {
        fatalError("Unexpected page error: \(error)")
    }
}

private func expectRejectedCampaignEvidence(
    _ rows: [CreatorSafetyReportCampaignEvidence], for content: CreatorSafetyReportContent,
    error expected: CreatorSafetyReportReviewError
) {
    do {
        _ = try CreatorSafetyReportReviewPolicy.campaignEvidence(rows, for: content)
        preconditionFailure("Expected rejected campaign evidence")
    } catch let error as CreatorSafetyReportReviewError {
        precondition(error == expected, "Unexpected campaign evidence error: \(error)")
    } catch {
        preconditionFailure("Unexpected campaign evidence error: \(error)")
    }
}

private func verifyCampaignEvidence() throws {
    let reportID = report(2).id
    let campaignID = UUID()
    let target = CreatorSafetyReportContent(report_id: reportID, content_kind: .campaign,
                                            content_id: campaignID, context_id: nil, content_version: 3)
    let title = "A historical campaign — version 3"
    let brief = "  First line.\nSecond line.  "
    let row = try JSONDecoder().decode(CreatorSafetyReportCampaignEvidence.self, from: Data("""
        {"report_id":"\(reportID)","campaign_id":"\(campaignID)","published_version":3,
         "title":"\(title)","brief":"  First line.\\nSecond line.  "}
        """.utf8))
    let exact = try CreatorSafetyReportReviewPolicy.campaignEvidence([row], for: target)
    precondition(exact == row && exact?.title == title && exact?.brief == brief,
                 "Evidence preserves the exact reported campaign version and its original text.")
    let absent = try CreatorSafetyReportReviewPolicy.campaignEvidence([], for: target)
    precondition(absent == nil, "An unavailable historical version has no evidence and never falls back to the latest version.")

    func evidence(
        reportID: UUID? = nil, campaignID: UUID? = nil, version: Int? = nil,
        title: String? = nil, brief: String? = nil
    ) -> CreatorSafetyReportCampaignEvidence {
        CreatorSafetyReportCampaignEvidence(report_id: reportID ?? row.report_id,
                                            campaign_id: campaignID ?? row.campaign_id,
                                            published_version: version ?? row.published_version,
                                            title: title ?? row.title, brief: brief ?? row.brief)
    }
    for rows in [
        [row, row],
        [evidence(reportID: report(1).id)],
        [evidence(campaignID: UUID())],
        [evidence(version: 2)],
        [evidence(version: 4)],
        [row, evidence(version: 4)],
        [evidence(title: "")],
        [evidence(title: "\t \n")],
        [evidence(brief: "")],
        [evidence(brief: " \n\t ")],
    ] {
        expectRejectedCampaignEvidence(rows, for: target, error: .invalidResult)
    }

    let invalidTargets = [
        CreatorSafetyReportContent(report_id: reportID, content_kind: .profile,
                                   content_id: campaignID, context_id: nil, content_version: nil),
        CreatorSafetyReportContent(report_id: reportID, content_kind: .campaignMessage,
                                   content_id: campaignID, context_id: UUID(), content_version: nil),
        CreatorSafetyReportContent(report_id: reportID, content_kind: .campaign,
                                   content_id: campaignID, context_id: nil, content_version: nil),
        CreatorSafetyReportContent(report_id: reportID, content_kind: .campaign,
                                   content_id: campaignID, context_id: nil, content_version: 0),
        CreatorSafetyReportContent(report_id: reportID, content_kind: .campaign,
                                   content_id: campaignID, context_id: UUID(), content_version: 3),
    ]
    for invalid in invalidTargets {
        expectRejectedCampaignEvidence([], for: invalid, error: .invalidInput)
        expectRejectedCampaignEvidence([row], for: invalid, error: .invalidInput)
    }
}

private func verifyMessageEvidence() throws {
    let reportID = report(2).id
    let messageID = UUID()
    let contextID = UUID()
    let body = "First line\nSecond line 👋"

    for kind: CreatorSafetyReportContent.Kind in [.dealMessage, .campaignMessage, .friendMessage] {
        let target = CreatorSafetyReportContent(report_id: reportID, content_kind: kind,
                                                content_id: messageID, context_id: contextID, content_version: nil)
        let row = CreatorSafetyReportMessageEvidence(report_id: reportID, content_kind: kind,
                                                     content_id: messageID, context_id: contextID, body: body)
        let exact = try CreatorSafetyReportReviewPolicy.messageEvidence([row], for: target)
        let absent = try CreatorSafetyReportReviewPolicy.messageEvidence([], for: target)
        precondition(exact?.body == body && absent == nil)

        let invalidRows = [
            [row, row],
            [CreatorSafetyReportMessageEvidence(report_id: UUID(), content_kind: kind,
                                                 content_id: messageID, context_id: contextID, body: body)],
            [CreatorSafetyReportMessageEvidence(report_id: reportID, content_kind: .campaign,
                                                 content_id: messageID, context_id: contextID, body: body)],
            [CreatorSafetyReportMessageEvidence(report_id: reportID, content_kind: kind,
                                                 content_id: UUID(), context_id: contextID, body: body)],
            [CreatorSafetyReportMessageEvidence(report_id: reportID, content_kind: kind,
                                                 content_id: messageID, context_id: UUID(), body: body)],
            [CreatorSafetyReportMessageEvidence(report_id: reportID, content_kind: kind,
                                                 content_id: messageID, context_id: contextID,
                                                 body: "[Message removed after account deletion]")]
        ]
        for rows in invalidRows {
            do {
                _ = try CreatorSafetyReportReviewPolicy.messageEvidence(rows, for: target)
                preconditionFailure("Invalid message evidence was accepted")
            } catch CreatorSafetyReportReviewError.invalidResult {
                // Expected.
            }
        }
    }
}

let newestFirst = [report(3), report(2), report(1)]
let firstPage = try CreatorSafetyReportReviewPolicy.page(rows: newestFirst, cursor: nil)
precondition(firstPage.reports.map(\.report_id) == newestFirst.map(\.report_id))
precondition(!firstPage.hasMore && firstPage.nextCursor == nil)

let messageID = UUID()
let dealID = UUID()
let context = CreatorSafetyReportContent(
    report_id: report(2).id, content_kind: .dealMessage, content_id: messageID,
    context_id: dealID, content_version: nil
)
let enrichedPage = try CreatorSafetyReportReviewPolicy.attachContent([context], to: firstPage)
precondition(enrichedPage.reports[0].content == nil && enrichedPage.reports[2].content == nil)
precondition(enrichedPage.reports[1].content == context)
precondition(enrichedPage.reports[1].updating(state: .reviewing, version: 2).content == context)
let queueRow = try JSONDecoder().decode(CreatorSafetyReport.self, from: Data("""
    {"report_id":"\(report(2).id)","category":"spam","details":"Review this message",
     "state":"open","version":1,"created_at":"2026-10-20T12:00:00Z","content":"ignored"}
    """.utf8))
precondition(queueRow.content == nil, "Only the audited lookup may supply a content reference")

for invalid in [
    [context, context],
    [CreatorSafetyReportContent(
        report_id: report(4).id, content_kind: .dealMessage, content_id: messageID,
        context_id: dealID, content_version: nil
    )],
    [CreatorSafetyReportContent(
        report_id: report(2).id, content_kind: .campaignMessage, content_id: messageID,
        context_id: nil, content_version: nil
    )],
    [CreatorSafetyReportContent(
        report_id: report(2).id, content_kind: .campaign, content_id: messageID,
        context_id: nil, content_version: 0
    )]
] {
    do {
        _ = try CreatorSafetyReportReviewPolicy.attachContent(invalid, to: firstPage)
        fatalError("Expected invalid report content")
    } catch CreatorSafetyReportReviewError.invalidResult {
        // Expected.
    }
}

try verifyCampaignEvidence()
try verifyMessageEvidence()

let descending = (1...26).reversed().map { report($0) }
let cappedPage = try CreatorSafetyReportReviewPolicy.page(rows: descending, cursor: nil)
precondition(cappedPage.reports.count == 25 && cappedPage.hasMore)
precondition(cappedPage.nextCursor?.reportID == descending[24].report_id)

let olderCursor = CreatorSafetyReportCursor(createdAt: "2026-10-20T12:00:00.000Z", reportID: report(9).id)
let olderRows = [report(8), report(7)]
let olderPage = try CreatorSafetyReportReviewPolicy.page(rows: olderRows, cursor: olderCursor)
precondition(olderPage.reports.count == 2)

expectInvalidPage([report(2), report(2)])
expectInvalidPage([report(1), report(2)])
expectInvalidPage((1...27).reversed().map { report($0) })
expectInvalidPage([report(1, createdAt: "not-a-time")])
expectInvalidPage([report(9)], cursor: CreatorSafetyReportCursor(
    createdAt: "2026-10-20T12:00:00.000Z", reportID: report(9).id
))
expectInvalidPage([report(1, details: " detail ")])
expectInvalidPage([report(1, details: String(repeating: "x", count: 2001))])

let attempt = CreatorSafetyReportTransitionAttempt(
    reportID: report(1).id,
    expectedVersion: 4,
    nextState: .resolved,
    requestID: UUID()
)
precondition(CreatorSafetyReportReviewPolicy.validTransition(attempt))
precondition(CreatorSafetyReportReviewPolicy.validTransitionResult(
    CreatorSafetyReportTransitionResult(state: .resolved, version: 5), for: attempt
))
precondition(!CreatorSafetyReportReviewPolicy.validTransitionResult(
    CreatorSafetyReportTransitionResult(state: .reviewing, version: 5), for: attempt
))
precondition(!CreatorSafetyReportReviewPolicy.validTransitionResult(
    CreatorSafetyReportTransitionResult(state: .resolved, version: 4), for: attempt
))
precondition(!CreatorSafetyReportReviewPolicy.validTransition(CreatorSafetyReportTransitionAttempt(
    reportID: report(1).id, expectedVersion: 0, nextState: .reviewing, requestID: UUID()
)))
precondition(!CreatorSafetyReportReviewPolicy.validTransition(CreatorSafetyReportTransitionAttempt(
    reportID: report(1).id, expectedVersion: 1, nextState: .open, requestID: UUID()
)))

print("Creator safety report paging, brief and message evidence, content references, and versioned transition policies passed.")
