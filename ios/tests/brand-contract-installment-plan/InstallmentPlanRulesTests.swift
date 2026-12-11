import Foundation

@main
private struct InstallmentPlanRulesTests {
    static func main() {
        let newYork = TimeZone(identifier: "America/New_York")!
        precondition(TimeZone.current.identifier == newYork.identifier,
                     "Run the date-only regression in its declared timezone")

        var gregorian = Calendar(identifier: .gregorian)
        gregorian.timeZone = newYork

        let afterUTCDateChange = ISO8601DateFormatter().date(
            from: "2027-02-01T01:00:00Z"
        )!
        let newYorkMinimum = BrandContractInstallmentPlanRules.firstDueDateMinimum(
            now: afterUTCDateChange, timeZone: newYork
        )
        let minimumComponents = gregorian.dateComponents(
            [.year, .month, .day], from: newYorkMinimum
        )
        precondition(minimumComponents.year == 2027
                     && minimumComponents.month == 2
                     && minimumComponents.day == 1,
                     "A local picker must not allow a date the UTC server already considers past")
        let savedPastDate = BrandContractInstallmentPlanRules.parseDate("2027-01-31")!
        precondition(BrandContractInstallmentPlanRules.datePickerMinimum(
            savedFirstDueDate: savedPastDate, now: afterUTCDateChange, timeZone: newYork
        ) == savedPastDate, "Opening a saved draft must preserve its original date after rollover")
        precondition(BrandContractInstallmentPlanRules.datePickerMinimum(
            savedFirstDueDate: nil, now: afterUTCDateChange, timeZone: newYork
        ) == newYorkMinimum, "A new draft must use the current valid date range")
        precondition(!BrandContractInstallmentPlanRules.canSaveFirstDueDate(
            savedPastDate, now: afterUTCDateChange, timeZone: newYork
        ), "Changing a draft must not attempt to save an expired first date")
        precondition(BrandContractInstallmentPlanRules.canSaveFirstDueDate(
            newYorkMinimum, now: afterUTCDateChange, timeZone: newYork
        ), "The client must accept the first valid date")

        let monthEnd = gregorian.date(from: DateComponents(
            year: 2027, month: 1, day: 31, hour: 12
        ))!
        let monthly = BrandContractInstallmentPlanRules.makeDueDates(
            schedule: .monthly, count: 4, firstDueDate: monthEnd
        )
        precondition(monthly == [
            "2027-01-31", "2027-02-28", "2027-03-31", "2027-04-30"
        ], "Monthly cycle dates must remain Gregorian and preserve month-end behavior")

        let beforeDST = gregorian.date(from: DateComponents(
            year: 2027, month: 3, day: 7, hour: 12
        ))!
        let weekly = BrandContractInstallmentPlanRules.makeDueDates(
            schedule: .weekly, count: 3, firstDueDate: beforeDST
        )
        precondition(weekly == ["2027-03-07", "2027-03-14", "2027-03-21"],
                     "Weekly cycles must preserve local date across daylight-saving changes")

        let first = UUID(uuidString: "00000000-0000-0000-0000-000000000001")!
        let second = UUID(uuidString: "00000000-0000-0000-0000-000000000002")!
        let validPlan = [
            BrandContractInstallmentTerm(
                sequence: 1, amount_minor: 5_000, due_on: monthly[0], deliverable_ids: [first]
            ),
            BrandContractInstallmentTerm(
                sequence: 2, amount_minor: 5_000, due_on: monthly[1], deliverable_ids: [second]
            ),
        ]
        let available = Set([first, second])
        precondition(BrandContractInstallmentPlanRules.isValid(
            validPlan, schedule: .monthly, totalMinor: 10_000,
            availableDeliverableIDs: available
        ), "A fully allocated plan with exact total and cadence must be valid")

        let actorID = UUID()
        let dealID = UUID()
        let requestID = UUID()
        let savedAttempt = BrandContractDraftAttempt(
            actorUserID: actorID, dealID: dealID, expectedVersion: 4, requestID: requestID,
            paymentSchedule: .monthly, paymentInstallments: validPlan, additionalTerms: "Approved QA notes"
        )
        let reopenedAttempt = try! JSONDecoder().decode(
            BrandContractDraftAttempt.self, from: JSONEncoder().encode(savedAttempt)
        )
        precondition(reopenedAttempt.isValid && reopenedAttempt == savedAttempt,
                     "Reopening must restore the exact actor, deal, version, request, amounts, dates, assignments, and notes")
        let unsupportedAttempt = BrandContractDraftAttempt(
            actorUserID: actorID, dealID: dealID, expectedVersion: 4, requestID: requestID,
            paymentSchedule: .onCompletion, paymentInstallments: validPlan, additionalTerms: ""
        )
        precondition(!unsupportedAttempt.isValid, "An inconsistent saved schedule must never be replayed")

        let splitDeliverablePlan = [
            BrandContractInstallmentTerm(
                sequence: 1, amount_minor: 5_000, due_on: monthly[0], deliverable_ids: [first]
            ),
            BrandContractInstallmentTerm(
                sequence: 2, amount_minor: 5_000, due_on: monthly[1], deliverable_ids: [first, second]
            ),
        ]
        precondition(BrandContractInstallmentPlanRules.isValid(
            splitDeliverablePlan, schedule: .monthly, totalMinor: 10_000,
            availableDeliverableIDs: available
        ), "A deliverable may be funded across more than one approved cycle")

        precondition(!BrandContractInstallmentPlanRules.isValid(
            validPlan, schedule: .monthly, totalMinor: 9_999,
            availableDeliverableIDs: available
        ), "Installment amounts must equal the signed campaign total")
        precondition(!BrandContractInstallmentPlanRules.isValid(
            [validPlan[0], BrandContractInstallmentTerm(
                sequence: 3, amount_minor: 5_000, due_on: monthly[1], deliverable_ids: [second]
            )], schedule: .monthly, totalMinor: 10_000,
            availableDeliverableIDs: available
        ), "Cycle sequence must be contiguous")
        precondition(!BrandContractInstallmentPlanRules.isValid(
            [validPlan[0], BrandContractInstallmentTerm(
                sequence: 2, amount_minor: 5_000, due_on: "2027-03-01", deliverable_ids: [second]
            )], schedule: .monthly, totalMinor: 10_000,
            availableDeliverableIDs: available
        ), "Dates must match the selected monthly cadence")

        print("Installment UTC minimum-date, cadence, month-end, DST, allocation, and total checks passed.")
    }
}
