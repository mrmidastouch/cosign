import Foundation

/// Pure, provider-neutral payment preflight rules shared by native payment
/// surfaces. A prepared command is only a client-side proposal: the server
/// must reauthorize the actor, reload canonical state, recheck its version,
/// and commit atomically before reporting success.
///
/// No operation here persists a balance, contacts a processor, holds or moves
/// funds, or decides legal/processor-specific withdrawal behavior.
enum PaymentLifecycle {
    static let maximumSafeMinorUnits: Int64 = 9_007_199_254_740_991
    static let maximumInstallments = 52

    struct Money: Equatable, Sendable {
        let amountMinor: Int64
        let currencyCode: String

        var isValid: Bool {
            amountMinor >= 0 && amountMinor <= PaymentLifecycle.maximumSafeMinorUnits &&
                currencyCode.range(of: "^[A-Z]{3}$", options: .regularExpression) != nil
        }
    }

    /// A value resolved from trusted server data for a signed contract. The
    /// type name documents its source; it is not proof or authorization.
    struct ContractDerivedMoney: Equatable, Sendable {
        let money: Money
        let contractVersionID: String
    }

    enum Status: String, CaseIterable, Sendable {
        case scheduled
        case paymentDue = "payment_due"
        case overdue
        case awaitingFunding = "awaiting_funding"
        case pending
        case available
        case withdrawalRequested = "withdrawal_requested"
        case withdrawalProcessing = "withdrawal_processing"
        case partiallyWithdrawn = "partially_withdrawn"
        case withdrawn
        case failedReturnedToBrand = "failed_returned_to_brand"
        case canceledBeforeWithdrawal = "canceled_before_withdrawal"
        case adjusted
        case disputed
    }

    enum FundingStage: Sendable {
        case notSubmitted
        case awaitingFunding
        case pending
        case available
    }

    struct FundingEvidence: Equatable, Sendable {
        /// Set after the server confirms the Brand's submission.
        let brandSubmittedAt: String?
        /// Set only from a server-verified processor receipt event.
        let processorFundsReceivedAt: String?
        /// Set only after the server confirms funds cleared to the Creator.
        let processorClearedAt: String?
    }

    struct Snapshot: Equatable, Sendable {
        let paymentID: String
        let currencyCode: String
        let status: Status
        let version: Int
        /// True after any withdrawal request has been recorded.
        let withdrawalEverRequested: Bool
        let fundingEvidence: FundingEvidence
    }

    struct CommandContext: Equatable, Sendable {
        let expectedVersion: Int
        /// Create once and preserve unchanged across an uncertain retry.
        let requestID: String
    }

    enum Failure: String, Sendable {
        case invalidPayment = "invalid_payment"
        case invalidCommandContext = "invalid_command_context"
        case staleVersion = "stale_version"
        case invalidState = "invalid_state"
        case invalidContractTerms = "invalid_contract_terms"
        case withdrawalAlreadyStarted = "withdrawal_already_started"
        case invalidMoney = "invalid_money"
        case providerUnavailable = "provider_unavailable"
        case minimumNotConfigured = "minimum_not_configured"
        case withdrawalQuoteUnavailable = "withdrawal_quote_unavailable"
        case invalidWithdrawalQuote = "invalid_withdrawal_quote"
        case withdrawalQuoteExpired = "withdrawal_quote_expired"
        case cosignFeeNotConfigured = "cosign_fee_not_configured"
        case processorFeeNotConfigured = "processor_fee_not_configured"
        case belowMinimum = "below_minimum"
        case exceedsAvailable = "exceeds_available"
        case withdrawalFeesExceedAmount = "withdrawal_fees_exceed_amount"
        case currencyMismatch = "currency_mismatch"
        case invalidAdjustment = "invalid_adjustment"
        case adjustmentRequiresWithdrawnPayment = "adjustment_requires_withdrawn_payment"
        case invalidProviderEvent = "invalid_provider_event"
        case invalidTimestamp = "invalid_timestamp"
        case evidenceOutOfOrder = "evidence_out_of_order"
        case invalidExistingEvidence = "invalid_existing_evidence"
    }

    /// `.prepared` means local preflight succeeded only. It does not mean the
    /// action is permitted, authorized, persisted, or completed.
    enum Preparation<Command> {
        case prepared(Command)
        case rejected(Failure)
    }

    enum Actor: String, Sendable {
        case system
        case brand
        case creator
    }

    enum ContractStatus: Sendable {
        case signed
        case notSigned
    }

    struct SignedContractTerms: Sendable {
        let status: ContractStatus
        let versionID: String
        /// Must be resolved from the signed schedule by trusted server code.
        let paymentAmount: ContractDerivedMoney
    }

    struct SubmitContractPaymentCommand: Sendable {
        let kind = "submit_contract_payment"
        let paymentID: String
        let contractVersionID: String
        let amount: ContractDerivedMoney
        let submittedAt: String
        let fundingEvidence: FundingEvidence
        let nextStatus: Status = .awaitingFunding
        let actor: Actor = .brand
        let expectedVersion: Int
        let requestID: String
    }

    /// Prepare submission of the locked amount in the signed contract.
    /// Authorization and contract resolution remain server responsibilities.
    static func prepareContractPaymentSubmission(
        payment: Snapshot,
        contract: SignedContractTerms,
        submittedAt: String,
        context: CommandContext
    ) -> Preparation<SubmitContractPaymentCommand> {
        if let failure = validate(payment: payment, context: context) {
            return .rejected(failure)
        }
        let evidence = payment.fundingEvidence
        guard (payment.status == .paymentDue || payment.status == .overdue),
              evidence.brandSubmittedAt == nil,
              evidence.processorFundsReceivedAt == nil,
              evidence.processorClearedAt == nil else {
            return .rejected(.invalidState)
        }
        guard contract.status == .signed,
              isNonempty(contract.versionID),
              isNonempty(contract.paymentAmount.contractVersionID),
              contract.versionID == contract.paymentAmount.contractVersionID,
              contract.paymentAmount.money.isValid,
              contract.paymentAmount.money.amountMinor > 0,
              contract.paymentAmount.money.currencyCode == payment.currencyCode,
              isValidTimestamp(submittedAt) else {
            return .rejected(.invalidContractTerms)
        }
        return .prepared(SubmitContractPaymentCommand(
            paymentID: payment.paymentID,
            contractVersionID: contract.versionID,
            amount: contract.paymentAmount,
            submittedAt: submittedAt,
            fundingEvidence: FundingEvidence(
                brandSubmittedAt: submittedAt,
                processorFundsReceivedAt: nil,
                processorClearedAt: nil
            ),
            expectedVersion: context.expectedVersion,
            requestID: context.requestID
        ))
    }

    struct CancelPreWithdrawalCommand: Sendable {
        let kind = "cancel_pre_withdrawal_payment"
        let paymentID: String
        let expectedVersion: Int
        let requestID: String
    }

    /// A Brand may request cancellation while funds are still awaiting provider
    /// receipt or clearance, and before any Creator withdrawal request. Once
    /// funds are available to the Creator, cancellation would revoke a balance.
    static func preparePreWithdrawalCancellation(
        payment: Snapshot,
        context: CommandContext
    ) -> Preparation<CancelPreWithdrawalCommand> {
        if let failure = validate(payment: payment, context: context) {
            return .rejected(failure)
        }
        guard !payment.withdrawalEverRequested else {
            return .rejected(.withdrawalAlreadyStarted)
        }
        guard payment.status == .awaitingFunding || payment.status == .pending else {
            return .rejected(.invalidState)
        }
        return .prepared(CancelPreWithdrawalCommand(
            paymentID: payment.paymentID,
            expectedVersion: context.expectedVersion,
            requestID: context.requestID
        ))
    }

    struct WalletSnapshot: Sendable {
        let walletID: String
        let version: Int
        /// Canonical combined Creator wallet balance, supplied by the server.
        let availableBalance: Money
    }

    /// A short-lived, server-priced withdrawal quote. Fee fields are optional
    /// in the transport model so an incomplete provider response fails closed;
    /// the client never supplies or calculates authoritative fees.
    struct WithdrawalQuote: Equatable, Sendable {
        let quoteID: String
        let walletID: String
        let walletVersion: Int
        let amount: Money
        let cosignFee: Money?
        let processorFee: Money?
        let payoutAmount: Money?
        let expiresAt: String
    }

    struct WithdrawalCommand: Sendable {
        let kind = "request_wallet_withdrawal"
        let walletID: String
        let quoteID: String
        let amount: Money
        let cosignFee: Money
        let processorFee: Money
        let payoutAmount: Money
        let nextStatus = "requested"
        let expectedVersion: Int
        let requestID: String
    }

    struct WalletPayoutProcessResponse: Equatable, Sendable {
        let ok: Bool
        let requestID: String
        let status: String
        let payoutState: String
        let amount: Money
        let payoutAmount: Money
    }

    /// Confirms the provider result still describes the exact saved request.
    /// The server remains authoritative; this prevents a mismatched response
    /// from being presented as a successful payout for another amount.
    static func isValidWalletPayoutProcessResponse(
        _ response: WalletPayoutProcessResponse,
        expectedRequestID: String,
        expectedAmount: Money,
        expectedPayoutAmount: Money
    ) -> Bool {
        guard response.ok,
              isUUID(expectedRequestID),
              isUUID(response.requestID),
              response.requestID.lowercased() == expectedRequestID.lowercased(),
              expectedAmount.isValid,
              expectedAmount.amountMinor > 0,
              expectedPayoutAmount.isValid,
              expectedPayoutAmount.amountMinor > 0,
              expectedPayoutAmount.amountMinor <= expectedAmount.amountMinor,
              expectedAmount.currencyCode == expectedPayoutAmount.currencyCode,
              response.amount == expectedAmount,
              response.payoutAmount == expectedPayoutAmount,
              ["requested", "paid"].contains(response.status),
              ["processing", "pending", "failed", "paid"].contains(response.payoutState),
              (response.status == "paid") == (response.payoutState == "paid") else {
            return false
        }
        return true
    }

    /// Client-side eligibility preflight for a partial or full withdrawal from
    /// the combined wallet. The minimum is server-configured (currently a
    /// $15 product rule); it is never a hard-coded client default.
    static func prepareWalletWithdrawal(
        wallet: WalletSnapshot,
        amount: Money,
        quote: WithdrawalQuote?,
        minimumWithdrawal: Money?,
        providerConfigured: Bool,
        context: CommandContext,
        now: Date = Date()
    ) -> Preparation<WithdrawalCommand> {
        guard isNonempty(wallet.walletID), wallet.version > 0,
              wallet.availableBalance.isValid else {
            return .rejected(.invalidPayment)
        }
        guard isValid(context) else { return .rejected(.invalidCommandContext) }
        guard context.expectedVersion == wallet.version else { return .rejected(.staleVersion) }
        guard amount.isValid, amount.amountMinor > 0 else { return .rejected(.invalidMoney) }
        guard minimumWithdrawal == nil ||
                (minimumWithdrawal!.isValid && minimumWithdrawal!.amountMinor > 0) else {
            return .rejected(.invalidMoney)
        }
        guard providerConfigured else { return .rejected(.providerUnavailable) }
        guard let minimumWithdrawal else { return .rejected(.minimumNotConfigured) }
        guard let quote else { return .rejected(.withdrawalQuoteUnavailable) }
        guard isUUID(quote.quoteID), isNonempty(quote.walletID),
              quote.walletID == wallet.walletID,
              quote.walletVersion == wallet.version,
              quote.amount == amount,
              isValidTimestamp(quote.expiresAt) else {
            return .rejected(.invalidWithdrawalQuote)
        }
        guard let expiry = parseTimestamp(quote.expiresAt) else {
            return .rejected(.invalidWithdrawalQuote)
        }
        let fractionalSeconds = Double("0.\(expiry.fractionalNanoseconds)") ?? 0
        guard Double(expiry.epochSeconds) + fractionalSeconds > now.timeIntervalSince1970 else {
            return .rejected(.withdrawalQuoteExpired)
        }
        guard let cosignFee = quote.cosignFee else {
            return .rejected(.cosignFeeNotConfigured)
        }
        guard let processorFee = quote.processorFee else {
            return .rejected(.processorFeeNotConfigured)
        }
        guard let payoutAmount = quote.payoutAmount else {
            return .rejected(.invalidWithdrawalQuote)
        }
        guard cosignFee.isValid, processorFee.isValid, payoutAmount.isValid else {
            return .rejected(.invalidMoney)
        }
        guard amount.currencyCode == wallet.availableBalance.currencyCode,
              amount.currencyCode == minimumWithdrawal.currencyCode,
              amount.currencyCode == cosignFee.currencyCode,
              amount.currencyCode == processorFee.currencyCode,
              amount.currencyCode == payoutAmount.currencyCode else {
            return .rejected(.currencyMismatch)
        }
        guard amount.amountMinor >= minimumWithdrawal.amountMinor else {
            return .rejected(.belowMinimum)
        }
        guard amount.amountMinor <= wallet.availableBalance.amountMinor else {
            return .rejected(.exceedsAvailable)
        }
        guard cosignFee.amountMinor <= amount.amountMinor,
              processorFee.amountMinor <= amount.amountMinor - cosignFee.amountMinor else {
            return .rejected(.withdrawalFeesExceedAmount)
        }
        let expectedPayoutAmount = amount.amountMinor - cosignFee.amountMinor - processorFee.amountMinor
        guard expectedPayoutAmount > 0,
              payoutAmount.amountMinor == expectedPayoutAmount else {
            return .rejected(.invalidWithdrawalQuote)
        }
        return .prepared(WithdrawalCommand(
            walletID: wallet.walletID,
            quoteID: quote.quoteID,
            amount: amount,
            cosignFee: cosignFee,
            processorFee: processorFee,
            payoutAmount: payoutAmount,
            expectedVersion: context.expectedVersion,
            requestID: context.requestID
        ))
    }

    struct AdjustmentCommand: Sendable {
        let kind = "append_payment_adjustment"
        let adjustmentID: String
        let originalPaymentID: String
        let direction: AdjustmentDirection
        let amount: Money
        let reason: String
        let effect = "append_only_record"
        let expectedVersion: Int
        let requestID: String
    }

    enum AdjustmentDirection: String, Sendable {
        case credit
        case debit
    }

    /// Record an immutable accounting correction after withdrawal. A debit is
    /// an append-only adjustment and cannot initiate a bank debit or rewrite
    /// the original transaction.
    static func prepareAdjustment(
        originalPayment: Snapshot,
        adjustmentID: String,
        direction: AdjustmentDirection,
        amount: Money,
        reason: String,
        context: CommandContext
    ) -> Preparation<AdjustmentCommand> {
        if let failure = validate(payment: originalPayment, context: context) {
            return .rejected(failure)
        }
        guard originalPayment.status == .withdrawn ||
                originalPayment.status == .partiallyWithdrawn else {
            return .rejected(.adjustmentRequiresWithdrawnPayment)
        }
        let trimmedReason = reason.trimmingCharacters(in: .whitespacesAndNewlines)
        guard isUUID(adjustmentID), amount.isValid, amount.amountMinor > 0,
              amount.currencyCode == originalPayment.currencyCode,
              !trimmedReason.isEmpty, trimmedReason.count <= 1_000 else {
            return .rejected(.invalidAdjustment)
        }
        return .prepared(AdjustmentCommand(
            adjustmentID: adjustmentID,
            originalPaymentID: originalPayment.paymentID,
            direction: direction,
            amount: amount,
            reason: trimmedReason,
            expectedVersion: context.expectedVersion,
            requestID: context.requestID
        ))
    }

    enum ProviderEventKind: String, Equatable, Sendable {
        case fundsReceived = "funds_received"
        case fundsCleared = "funds_cleared"
        case fundingReturnedToBrand = "funding_returned_to_brand"
    }

    /// Construct this value only after a trusted server adapter has verified
    /// the selected provider's signature and event. The value itself is not
    /// proof of verification and must never be accepted from an app client.
    struct VerifiedProviderEvidence: Equatable, Sendable {
        let eventID: String
        let kind: ProviderEventKind
        let occurredAt: String

        init(serverVerifiedEventID eventID: String, kind: ProviderEventKind, occurredAt: String) {
            self.eventID = eventID
            self.kind = kind
            self.occurredAt = occurredAt
        }
    }

    enum ProviderEvidenceAssessment: Sendable {
        case duplicate(status: Status, fundingEvidence: FundingEvidence)
        case prepared(status: Status, fundingEvidence: FundingEvidence,
                      expectedVersion: Int, providerEventID: String)
        case rejected(Failure)
    }

    /// Assess one normalized verified provider event. Receipt must precede
    /// clearing; returned funds cannot follow availability or withdrawal.
    /// A replay is idempotent only when the stored normalized event matches.
    /// Caller must record the event and apply the result transactionally.
    static func assessProviderEvidence(
        payment: Snapshot,
        event: VerifiedProviderEvidence,
        seenProviderEvents: [VerifiedProviderEvidence]
    ) -> ProviderEvidenceAssessment {
        guard isValid(payment) else { return .rejected(.invalidPayment) }
        guard isNonempty(event.eventID), isValidTimestamp(event.occurredAt),
              seenProviderEvents.allSatisfy({
                  isNonempty($0.eventID) && isValidTimestamp($0.occurredAt)
              }),
              Set(seenProviderEvents.map(\.eventID)).count == seenProviderEvents.count else {
            return .rejected(.invalidProviderEvent)
        }
        guard let stage = fundingStage(for: payment.fundingEvidence) else {
            return .rejected(.invalidExistingEvidence)
        }
        if let recordedEvent = seenProviderEvents.first(where: { $0.eventID == event.eventID }) {
            guard recordedEvent.kind == event.kind,
                  recordedEvent.occurredAt == event.occurredAt else {
                return .rejected(.invalidProviderEvent)
            }
            return .duplicate(status: payment.status, fundingEvidence: payment.fundingEvidence)
        }

        let evidence = payment.fundingEvidence
        switch event.kind {
        case .fundsReceived:
            guard payment.status == .awaitingFunding, stage == .awaitingFunding,
                  let submittedAt = evidence.brandSubmittedAt,
                  evidence.processorFundsReceivedAt == nil,
                  evidence.processorClearedAt == nil else {
                return .rejected(.invalidState)
            }
            guard let order = compareTimestamps(event.occurredAt, submittedAt) else {
                return .rejected(.invalidTimestamp)
            }
            guard order >= 0 else { return .rejected(.evidenceOutOfOrder) }
            return .prepared(
                status: .pending,
                fundingEvidence: FundingEvidence(
                    brandSubmittedAt: submittedAt,
                    processorFundsReceivedAt: event.occurredAt,
                    processorClearedAt: nil
                ),
                expectedVersion: payment.version,
                providerEventID: event.eventID
            )
        case .fundsCleared:
            guard payment.status == .pending, stage == .pending,
                  let submittedAt = evidence.brandSubmittedAt,
                  let receivedAt = evidence.processorFundsReceivedAt,
                  evidence.processorClearedAt == nil else {
                return .rejected(.invalidState)
            }
            guard let order = compareTimestamps(event.occurredAt, receivedAt) else {
                return .rejected(.invalidTimestamp)
            }
            guard order >= 0 else { return .rejected(.evidenceOutOfOrder) }
            return .prepared(
                status: .available,
                fundingEvidence: FundingEvidence(
                    brandSubmittedAt: submittedAt,
                    processorFundsReceivedAt: receivedAt,
                    processorClearedAt: event.occurredAt
                ),
                expectedVersion: payment.version,
                providerEventID: event.eventID
            )
        case .fundingReturnedToBrand:
            guard (payment.status == .awaitingFunding || payment.status == .pending),
                  !payment.withdrawalEverRequested,
                  let submittedAt = evidence.brandSubmittedAt,
                  stage != .notSubmitted, stage != .available else {
                return .rejected(.invalidState)
            }
            guard let submittedOrder = compareTimestamps(event.occurredAt, submittedAt) else {
                return .rejected(.invalidTimestamp)
            }
            guard submittedOrder >= 0 else { return .rejected(.evidenceOutOfOrder) }
            if let receivedAt = evidence.processorFundsReceivedAt {
                guard let receivedOrder = compareTimestamps(event.occurredAt, receivedAt) else {
                    return .rejected(.invalidTimestamp)
                }
                guard receivedOrder >= 0 else { return .rejected(.evidenceOutOfOrder) }
            }
            return .prepared(
                status: .failedReturnedToBrand,
                fundingEvidence: evidence,
                expectedVersion: payment.version,
                providerEventID: event.eventID
            )
        }
    }

    static func prepareStatusTransition(
        payment: Snapshot,
        to newStatus: Status,
        actor: Actor,
        context: CommandContext
    ) -> Preparation<StatusTransitionCommand> {
        if let failure = validate(payment: payment, context: context) {
            return .rejected(failure)
        }
        let allowed =
            (payment.status == .scheduled && newStatus == .paymentDue && actor == .system) ||
            (payment.status == .paymentDue && newStatus == .overdue && actor == .system) ||
            ((payment.status == .awaitingFunding || payment.status == .pending) &&
             newStatus == .canceledBeforeWithdrawal &&
             actor == .brand && !payment.withdrawalEverRequested)
        guard allowed else {
            if newStatus == .canceledBeforeWithdrawal && payment.withdrawalEverRequested {
                return .rejected(.withdrawalAlreadyStarted)
            }
            return .rejected(.invalidState)
        }
        return .prepared(StatusTransitionCommand(
            paymentID: payment.paymentID,
            from: payment.status,
            to: newStatus,
            actor: actor,
            expectedVersion: context.expectedVersion,
            requestID: context.requestID
        ))
    }

    struct StatusTransitionCommand: Sendable {
        let kind = "transition_payment_status"
        let paymentID: String
        let from: Status
        let to: Status
        let actor: Actor
        let expectedVersion: Int
        let requestID: String
    }

    private static func validate(payment: Snapshot, context: CommandContext) -> Failure? {
        guard isValid(payment) else { return .invalidPayment }
        guard isValid(context) else { return .invalidCommandContext }
        guard context.expectedVersion == payment.version else { return .staleVersion }
        return nil
    }

    private static func isValid(_ payment: Snapshot) -> Bool {
        guard isNonempty(payment.paymentID),
              payment.currencyCode.range(of: "^[A-Z]{3}$", options: .regularExpression) != nil,
              payment.version > 0,
              let stage = fundingStage(for: payment.fundingEvidence) else { return false }
        switch payment.status {
        case .scheduled, .paymentDue, .overdue:
            return stage == .notSubmitted && !payment.withdrawalEverRequested
        case .awaitingFunding:
            return stage == .awaitingFunding && !payment.withdrawalEverRequested
        case .pending:
            return stage == .pending && !payment.withdrawalEverRequested
        case .available:
            return stage == .available && !payment.withdrawalEverRequested
        case .withdrawalRequested, .withdrawalProcessing, .partiallyWithdrawn, .withdrawn:
            return stage == .available && payment.withdrawalEverRequested
        case .failedReturnedToBrand:
            return !payment.withdrawalEverRequested &&
                (stage == .awaitingFunding || stage == .pending)
        case .canceledBeforeWithdrawal:
            return !payment.withdrawalEverRequested &&
                (stage == .awaitingFunding || stage == .pending)
        case .adjusted, .disputed:
            // These require a separate server-backed adjustment or dispute
            // record. Keep them displayable, but reject them as mutation inputs.
            return false
        }
    }

    private static func fundingStage(for evidence: FundingEvidence) -> FundingStage? {
        let submitted = evidence.brandSubmittedAt
        let received = evidence.processorFundsReceivedAt
        let cleared = evidence.processorClearedAt
        if let submitted, !isValidTimestamp(submitted) { return nil }
        if let received, !isValidTimestamp(received) { return nil }
        if let cleared, !isValidTimestamp(cleared) { return nil }
        guard let submitted else {
            return received == nil && cleared == nil ? .notSubmitted : nil
        }
        guard let received else { return cleared == nil ? .awaitingFunding : nil }
        guard let receiveOrder = compareTimestamps(received, submitted), receiveOrder >= 0 else {
            return nil
        }
        guard let cleared else { return .pending }
        guard let clearOrder = compareTimestamps(cleared, received), clearOrder >= 0 else {
            return nil
        }
        return .available
    }

    private static func isValid(_ context: CommandContext) -> Bool {
        context.expectedVersion > 0 && isUUID(context.requestID)
    }

    private static func isNonempty(_ value: String) -> Bool {
        !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private static func isUUID(_ value: String) -> Bool {
        value.range(
            of: "^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[1-8][0-9a-fA-F]{3}-[89aAbB][0-9a-fA-F]{3}-[0-9a-fA-F]{12}$",
            options: .regularExpression
        ) != nil
    }

    private struct ParsedTimestamp {
        let epochSeconds: Int64
        let fractionalNanoseconds: String
    }

    private static func parseTimestamp(_ value: String) -> ParsedTimestamp? {
        let pattern = "^(\\d{4})-(\\d{2})-(\\d{2})T(\\d{2}):(\\d{2}):(\\d{2})(?:\\.(\\d{1,9}))?(Z|([+-])(\\d{2}):(\\d{2}))$"
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else {
            return nil
        }
        let nsValue = value as NSString
        let fullRange = NSRange(location: 0, length: nsValue.length)
        guard let match = regex.firstMatch(in: value, range: fullRange), match.range == fullRange else {
            return nil
        }
        func capture(_ index: Int) -> String? {
            let range = match.range(at: index)
            guard range.location != NSNotFound else { return nil }
            return nsValue.substring(with: range)
        }
        guard let yearText = capture(1), let year = Int(yearText), year > 0,
              let month = capture(2).flatMap(Int.init),
              let day = capture(3).flatMap(Int.init),
              let hour = capture(4).flatMap(Int.init),
              let minute = capture(5).flatMap(Int.init),
              let second = capture(6).flatMap(Int.init),
              (1...12).contains(month), hour <= 23, minute <= 59, second <= 59 else {
            return nil
        }
        let leap = year.isMultiple(of: 4) && (!year.isMultiple(of: 100) || year.isMultiple(of: 400))
        let daysInMonth = [31, leap ? 29 : 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31][month - 1]
        guard (1...daysInMonth).contains(day) else { return nil }

        let offsetHour = capture(10).flatMap(Int.init) ?? 0
        let offsetMinute = capture(11).flatMap(Int.init) ?? 0
        guard offsetHour <= 23, offsetMinute <= 59 else { return nil }
        let direction = capture(9) == "-" ? -1 : 1
        let offsetSeconds = direction * (offsetHour * 60 + offsetMinute) * 60

        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        var components = DateComponents()
        components.calendar = calendar
        components.timeZone = calendar.timeZone
        components.year = year
        components.month = month
        components.day = day
        components.hour = hour
        components.minute = minute
        components.second = second
        guard let date = calendar.date(from: components) else { return nil }
        let actual = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        guard actual.year == year, actual.month == month, actual.day == day,
              actual.hour == hour, actual.minute == minute, actual.second == second else {
            return nil
        }
        let seconds = date.timeIntervalSince1970 - Double(offsetSeconds)
        guard seconds.isFinite, let epochSeconds = Int64(exactly: seconds) else { return nil }
        let fraction = (capture(7) ?? "").padding(toLength: 9, withPad: "0", startingAt: 0)
        return ParsedTimestamp(epochSeconds: epochSeconds, fractionalNanoseconds: fraction)
    }

    private static func isValidTimestamp(_ value: String) -> Bool {
        parseTimestamp(value) != nil
    }

    /// Returns nil only when either strict timestamp is malformed.
    private static func compareTimestamps(_ first: String, _ second: String) -> Int? {
        guard let lhs = parseTimestamp(first), let rhs = parseTimestamp(second) else { return nil }
        if lhs.epochSeconds < rhs.epochSeconds { return -1 }
        if lhs.epochSeconds > rhs.epochSeconds { return 1 }
        if lhs.fractionalNanoseconds < rhs.fractionalNanoseconds { return -1 }
        if lhs.fractionalNanoseconds > rhs.fractionalNanoseconds { return 1 }
        return 0
    }
}
