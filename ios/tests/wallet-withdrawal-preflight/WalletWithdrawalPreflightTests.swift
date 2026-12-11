import Foundation

@main
enum WalletWithdrawalPreflightTests {
    private static let wallet = PaymentLifecycle.WalletSnapshot(
        walletID: "creator-wallet-1",
        version: 7,
        availableBalance: PaymentLifecycle.Money(amountMinor: 12_500, currencyCode: "USD")
    )
    private static let amount = PaymentLifecycle.Money(amountMinor: 5_000, currencyCode: "USD")
    private static let minimum = PaymentLifecycle.Money(amountMinor: 1_500, currencyCode: "USD")
    private static let cosignFee = PaymentLifecycle.Money(amountMinor: 13, currencyCode: "USD")
    private static let processorFee = PaymentLifecycle.Money(amountMinor: 40, currencyCode: "USD")
    private static let payoutAmount = PaymentLifecycle.Money(amountMinor: 4_947, currencyCode: "USD")
    private static let context = PaymentLifecycle.CommandContext(
        expectedVersion: 7,
        requestID: "a25302cf-1d71-4d4e-94d0-8b37426a2e4e"
    )
    private static let quote = PaymentLifecycle.WithdrawalQuote(
        quoteID: "e937a37d-c970-4f63-aec6-c015e21bf39d",
        walletID: wallet.walletID,
        walletVersion: wallet.version,
        amount: amount,
        cosignFee: cosignFee,
        processorFee: processorFee,
        payoutAmount: payoutAmount,
        expiresAt: "2099-01-01T00:00:00Z"
    )

    static func main() {
        rejectsUnavailableQuote()
        rejectsUnknownCosignFee()
        rejectsUnknownProcessorFee()
        rejectsExpiredQuote()
        rejectsStaleWalletQuote()
        rejectsQuoteForDifferentAmount()
        rejectsFeeCurrencyMismatch()
        rejectsFeesAboveRequestedAmount()
        rejectsIncorrectNetPayout()
        rejectsBelowMinimum()
        rejectsAmountAboveAvailable()
        preparesOnlyWithServerQuotedFeesAndNet()
        acceptsMatchingPayoutProcessResponse()
        rejectsPayoutProcessResponseForDifferentRequest()
        rejectsPayoutProcessResponseWithDifferentAmount()
        rejectsPayoutProcessResponseWithDifferentNetAmount()
        rejectsPayoutProcessResponseWithDifferentCurrency()
        rejectsContradictoryPayoutProcessState()
        rejectsUnconfirmedPayoutProcessResponse()
        print("Wallet withdrawal preflight and payout-response checks passed.")
    }

    private static func rejectsUnavailableQuote() {
        expectFailure(
            prepare(quote: nil),
            expected: .withdrawalQuoteUnavailable,
            message: "A withdrawal cannot proceed without a server-priced quote."
        )
    }

    private static func rejectsUnknownCosignFee() {
        expectFailure(
            prepare(quote: quote(cosignFee: nil)),
            expected: .cosignFeeNotConfigured,
            message: "An unknown Cosign fee must never be treated as zero."
        )
    }

    private static func rejectsUnknownProcessorFee() {
        expectFailure(
            prepare(quote: quote(processorFee: nil)),
            expected: .processorFeeNotConfigured,
            message: "An unknown provider fee must never be treated as zero."
        )
    }

    private static func rejectsExpiredQuote() {
        expectFailure(
            prepare(quote: quote(expiresAt: "2025-01-01T00:00:00Z"), now: Date(timeIntervalSince1970: 1_735_689_600)),
            expected: .withdrawalQuoteExpired,
            message: "An expired quote must not be submitted."
        )
    }

    private static func rejectsStaleWalletQuote() {
        expectFailure(
            prepare(quote: quote(walletVersion: wallet.version - 1)),
            expected: .invalidWithdrawalQuote,
            message: "A quote for an older wallet version must not be submitted."
        )
    }

    private static func rejectsQuoteForDifferentAmount() {
        expectFailure(
            prepare(amount: .init(amountMinor: 6_000, currencyCode: "USD")),
            expected: .invalidWithdrawalQuote,
            message: "The submitted amount must exactly match the server quote."
        )
    }

    private static func rejectsFeeCurrencyMismatch() {
        expectFailure(
            prepare(quote: quote(processorFee: .init(amountMinor: 40, currencyCode: "EUR"))),
            expected: .currencyMismatch,
            message: "The fee quote and withdrawal must use the wallet currency."
        )
    }

    private static func rejectsFeesAboveRequestedAmount() {
        expectFailure(
            prepare(quote: quote(
                cosignFee: .init(amountMinor: 4_000, currencyCode: "USD"),
                processorFee: .init(amountMinor: 1_001, currencyCode: "USD"),
                payoutAmount: .init(amountMinor: 0, currencyCode: "USD")
            )),
            expected: .withdrawalFeesExceedAmount,
            message: "The two quoted fees cannot exceed the requested withdrawal."
        )
    }

    private static func rejectsIncorrectNetPayout() {
        expectFailure(
            prepare(quote: quote(payoutAmount: .init(amountMinor: 4_946, currencyCode: "USD"))),
            expected: .invalidWithdrawalQuote,
            message: "The quoted payout must equal amount minus both quoted fees."
        )
    }

    private static func rejectsBelowMinimum() {
        expectFailure(
            prepare(
                amount: .init(amountMinor: 1_499, currencyCode: "USD"),
                quote: quote(
                    amount: .init(amountMinor: 1_499, currencyCode: "USD"),
                    cosignFee: .init(amountMinor: 4, currencyCode: "USD"),
                    payoutAmount: .init(amountMinor: 1_455, currencyCode: "USD")
                )
            ),
            expected: .belowMinimum,
            message: "A withdrawal below the server-provided minimum must be rejected."
        )
    }

    private static func rejectsAmountAboveAvailable() {
        expectFailure(
            prepare(
                amount: .init(amountMinor: 12_501, currencyCode: "USD"),
                quote: quote(
                    amount: .init(amountMinor: 12_501, currencyCode: "USD"),
                    cosignFee: .init(amountMinor: 31, currencyCode: "USD"),
                    payoutAmount: .init(amountMinor: 12_430, currencyCode: "USD")
                )
            ),
            expected: .exceedsAvailable,
            message: "A withdrawal cannot exceed the canonical available balance."
        )
    }

    private static func preparesOnlyWithServerQuotedFeesAndNet() {
        switch prepare() {
        case let .prepared(command):
            precondition(command.quoteID == quote.quoteID)
            precondition(command.cosignFee == cosignFee)
            precondition(command.processorFee == processorFee)
            precondition(command.payoutAmount == payoutAmount)
            precondition(command.amount.amountMinor == amount.amountMinor)
            precondition(command.expectedVersion == wallet.version)
        case .rejected:
            preconditionFailure("A valid configured withdrawal quote should prepare.")
        }
    }

    private static func acceptsMatchingPayoutProcessResponse() {
        let response = processResponse()
        precondition(PaymentLifecycle.isValidWalletPayoutProcessResponse(
            response,
            expectedRequestID: context.requestID,
            expectedAmount: amount,
            expectedPayoutAmount: payoutAmount
        ), "A response matching the saved payout request should be accepted.")

        let paidResponse = processResponse(status: "paid", payoutState: "paid")
        precondition(PaymentLifecycle.isValidWalletPayoutProcessResponse(
            paidResponse,
            expectedRequestID: context.requestID,
            expectedAmount: amount,
            expectedPayoutAmount: payoutAmount
        ), "A matching provider-confirmed payout should be accepted.")
    }

    private static func rejectsPayoutProcessResponseForDifferentRequest() {
        expectInvalidProcessResponse(
            processResponse(requestID: "d25302cf-1d71-4d4e-94d0-8b37426a2e4e"),
            message: "A payout response for another request must not confirm this withdrawal."
        )
    }

    private static func rejectsPayoutProcessResponseWithDifferentAmount() {
        expectInvalidProcessResponse(
            processResponse(amount: .init(amountMinor: 4_999, currencyCode: "USD")),
            message: "The payout response must match the saved withdrawal amount."
        )
    }

    private static func rejectsPayoutProcessResponseWithDifferentNetAmount() {
        expectInvalidProcessResponse(
            processResponse(payoutAmount: .init(amountMinor: 4_946, currencyCode: "USD")),
            message: "The payout response must match the saved net payout."
        )
    }

    private static func rejectsPayoutProcessResponseWithDifferentCurrency() {
        expectInvalidProcessResponse(
            processResponse(
                amount: .init(amountMinor: amount.amountMinor, currencyCode: "EUR"),
                payoutAmount: .init(amountMinor: payoutAmount.amountMinor, currencyCode: "EUR")
            ),
            message: "The payout response must match the saved currency."
        )
    }

    private static func rejectsContradictoryPayoutProcessState() {
        expectInvalidProcessResponse(
            processResponse(status: "paid", payoutState: "pending"),
            message: "A paid request cannot report a non-final provider state."
        )
    }

    private static func rejectsUnconfirmedPayoutProcessResponse() {
        expectInvalidProcessResponse(
            processResponse(ok: false),
            message: "An unsuccessful response cannot confirm a payout."
        )
    }

    private static func processResponse(
        ok: Bool = true,
        requestID: String = context.requestID,
        status: String = "requested",
        payoutState: String = "processing",
        amount: PaymentLifecycle.Money = WalletWithdrawalPreflightTests.amount,
        payoutAmount: PaymentLifecycle.Money = WalletWithdrawalPreflightTests.payoutAmount
    ) -> PaymentLifecycle.WalletPayoutProcessResponse {
        PaymentLifecycle.WalletPayoutProcessResponse(
            ok: ok,
            requestID: requestID,
            status: status,
            payoutState: payoutState,
            amount: amount,
            payoutAmount: payoutAmount
        )
    }

    private static func expectInvalidProcessResponse(
        _ response: PaymentLifecycle.WalletPayoutProcessResponse,
        message: String
    ) {
        precondition(!PaymentLifecycle.isValidWalletPayoutProcessResponse(
            response,
            expectedRequestID: context.requestID,
            expectedAmount: amount,
            expectedPayoutAmount: payoutAmount
        ), message)
    }

    private static func prepare(
        amount: PaymentLifecycle.Money? = nil,
        quote: PaymentLifecycle.WithdrawalQuote? = quote,
        now: Date = Date(timeIntervalSince1970: 1_735_689_600)
    ) -> PaymentLifecycle.Preparation<PaymentLifecycle.WithdrawalCommand> {
        PaymentLifecycle.prepareWalletWithdrawal(
            wallet: wallet,
            amount: amount ?? self.amount,
            quote: quote,
            minimumWithdrawal: minimum,
            providerConfigured: true,
            context: context,
            now: now
        )
    }

    private static func quote(
        walletVersion: Int? = nil,
        amount: PaymentLifecycle.Money? = nil,
        cosignFee: PaymentLifecycle.Money? = WalletWithdrawalPreflightTests.cosignFee,
        processorFee: PaymentLifecycle.Money? = WalletWithdrawalPreflightTests.processorFee,
        payoutAmount: PaymentLifecycle.Money? = WalletWithdrawalPreflightTests.payoutAmount,
        expiresAt: String? = nil
    ) -> PaymentLifecycle.WithdrawalQuote {
        PaymentLifecycle.WithdrawalQuote(
            quoteID: quote.quoteID,
            walletID: quote.walletID,
            walletVersion: walletVersion ?? quote.walletVersion,
            amount: amount ?? quote.amount,
            cosignFee: cosignFee,
            processorFee: processorFee,
            payoutAmount: payoutAmount,
            expiresAt: expiresAt ?? quote.expiresAt
        )
    }

    private static func expectFailure(
        _ preparation: PaymentLifecycle.Preparation<PaymentLifecycle.WithdrawalCommand>,
        expected: PaymentLifecycle.Failure,
        message: String
    ) {
        switch preparation {
        case .prepared:
            preconditionFailure(message)
        case let .rejected(actual):
            precondition(actual.rawValue == expected.rawValue, message)
        }
    }
}
