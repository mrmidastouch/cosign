import Foundation

@main
enum CreatorDealPageRulesTests {
    static func main() async throws {
        let formatter = ISO8601DateFormatter()
        let newest = formatter.date(from: "2026-10-21T10:00:00Z")!
        let older = formatter.date(from: "2026-10-20T10:00:00Z")!
        let firstID = UUID(uuidString: "00000000-0000-0000-0000-000000000001")!
        let secondID = UUID(uuidString: "00000000-0000-0000-0000-000000000002")!

        precondition(CreatorDealPageRules.timestamp("2026-10-21T10:00:00.123Z") != nil)
        precondition(CreatorDealPageRules.timestamp("not-a-date") == nil)
        let microsecondBefore = CreatorDealPageRules.timestamp("2026-10-21T10:00:00.123401Z")!
        let microsecondAfter = CreatorDealPageRules.timestamp("2026-10-21T11:00:00.123402+01:00")!
        precondition(microsecondBefore < microsecondAfter,
                     "Distinct PostgreSQL microseconds must sort before the UUID tie break.")

        precondition(CreatorDealPageRules.isStrictlyDescending(
            previousAcceptedAt: newest,
            previousDealID: secondID,
            nextAcceptedAt: older,
            nextDealID: firstID
        ))
        precondition(CreatorDealPageRules.isStrictlyDescending(
            previousAcceptedAt: newest,
            previousDealID: secondID,
            nextAcceptedAt: newest,
            nextDealID: firstID
        ))
        precondition(!CreatorDealPageRules.isStrictlyDescending(
            previousAcceptedAt: newest,
            previousDealID: firstID,
            nextAcceptedAt: newest,
            nextDealID: secondID
        ), "Equal timestamps must follow descending UUID order.")
        precondition(!CreatorDealPageRules.isStrictlyDescending(
            previousAcceptedAt: newest,
            previousDealID: firstID,
            nextAcceptedAt: newest,
            nextDealID: firstID
        ), "A duplicate row must not be accepted as the next row.")

        precondition(CreatorDealPageRules.precedesCursor(
            acceptedAt: older,
            dealID: secondID,
            cursorAcceptedAt: newest,
            cursorDealID: firstID
        ))
        precondition(CreatorDealPageRules.precedesCursor(
            acceptedAt: newest,
            dealID: firstID,
            cursorAcceptedAt: newest,
            cursorDealID: secondID
        ))
        precondition(!CreatorDealPageRules.precedesCursor(
            acceptedAt: newest,
            dealID: secondID,
            cursorAcceptedAt: newest,
            cursorDealID: secondID
        ), "Rows must strictly advance beyond the current cursor.")

        try await verifyRefreshedSnapshots()
        print("Creator deal order, cursor, and retained-page refresh checks passed.")
    }

    @MainActor private static func verifyRefreshedSnapshots() async throws {
        let original = (11...50).reversed().map(card)
        let history = (1...52).reversed().map(card)
        let boundary = CreatorDealPage(deals: original, nextCursor: nil).oldestDealCursor

        var fetches = 0
        let refreshed = try await CreatorDealPageRules.refreshedSnapshot(through: boundary) { before in
            fetches += 1
            return page(from: history, before: before)
        }
        precondition(fetches == 3, "Two new arrivals push the previous oldest deal into page three.")
        precondition(refreshed.deals.map(\.deal_id) == history.map(\.deal_id),
                     "Refresh must preserve the old browsing range and include the new deals.")

        let sameHead = Array(history.dropFirst(2))
        let unchanged = try await CreatorDealPageRules.refreshedSnapshot(through: boundary) { before in
            page(from: sameHead, before: before)
        }
        precondition(unchanged.deals.map(\.deal_id) == original.map(\.deal_id))
        precondition(unchanged.nextCursor == boundary, "Keep the cursor for untouched older pages.")

        let hiddenBoundary = history.filter { $0.deal_id != boundary?.dealID }
        let crossed = try await CreatorDealPageRules.refreshedSnapshot(through: boundary) { before in
            page(from: hiddenBoundary, before: before)
        }
        precondition(crossed.deals.map(\.deal_id) == hiddenBoundary.map(\.deal_id),
                     "A removed boundary must not block refresh from crossing its position.")

        let noPriorPages = try await CreatorDealPageRules.refreshedSnapshot(through: nil) { before in
            precondition(before == nil)
            return page(from: history, before: before)
        }
        precondition(noPriorPages.deals.count == 20 && noPriorPages.nextCursor != nil)

        var retained = original
        do {
            let partial = try await CreatorDealPageRules.refreshedSnapshot(through: boundary) { before in
                if before != nil { throw TestError.laterPageFailed }
                return page(from: history, before: before)
            }
            retained = partial.deals
            preconditionFailure("A later-page failure must not return a partial replacement.")
        } catch TestError.laterPageFailed {
            precondition(retained.map(\.deal_id) == original.map(\.deal_id))
        }

        do {
            _ = try await CreatorDealPageRules.refreshedSnapshot(through: boundary) { before in
                if before != nil { throw CreatorDealsError.accountChanged }
                return page(from: history, before: before)
            }
            preconditionFailure("An owner change must abort the entire snapshot.")
        } catch CreatorDealsError.accountChanged {}

        do {
            _ = try await CreatorDealPageRules.refreshedSnapshot(through: boundary) { _ in
                page(from: history, before: nil)
            }
            preconditionFailure("A repeated cursor must not leave refresh looping.")
        } catch CreatorDealsError.mismatchedResult {}
    }

    private enum TestError: Error {
        case laterPageFailed
    }

    private static func page(from history: [CreatorDealCard], before: CreatorDealCursor?) -> CreatorDealPage {
        let start = before.flatMap { cursor in
            history.firstIndex { $0.deal_id == cursor.dealID }.map { $0 + 1 }
        } ?? 0
        let rows = Array(history.dropFirst(start).prefix(20))
        let next = start + rows.count < history.count ? rows.last.map {
            CreatorDealCursor(acceptedAt: $0.accepted_at, dealID: $0.deal_id)
        } : nil
        return CreatorDealPage(deals: rows, nextCursor: next)
    }

    private static func card(_ number: Int) -> CreatorDealCard {
        let id = UUID(uuidString: String(format: "00000000-0000-0000-0000-%012d", number))!
        return CreatorDealCard(
            deal_id: id, campaign_id: id, campaign_version: 1,
            accepted_at: "2026-11-25T10:00:00.123401Z", deal_stage: .contractPending,
            deal_origin: .campaignApplication, campaign_type: .ugc,
            title: "QA campaign", brand_profile_id: id, brand_handle: "qa-brand",
            brand_display_name: "QA Brand", brand_avatar_path: nil,
            outreach_offer_state: nil, creator_response: nil, outreach_expires_at: nil
        )
    }
}
