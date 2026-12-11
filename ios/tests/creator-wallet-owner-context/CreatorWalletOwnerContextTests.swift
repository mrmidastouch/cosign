import Foundation

@main
enum CreatorWalletOwnerContextTests {
    static func main() throws {
        let firstOwner = UUID()
        let secondOwner = UUID()

        precondition(CreatorWalletRequestContext.scopedOwner(activeOwnerID: firstOwner, expectedOwnerID: firstOwner) == firstOwner)
        precondition(CreatorWalletRequestContext.scopedOwner(activeOwnerID: secondOwner, expectedOwnerID: firstOwner) == nil)
        precondition(CreatorWalletRequestContext.scopedOwner(activeOwnerID: nil, expectedOwnerID: firstOwner) == nil)
        precondition(CreatorWalletRequestContext.scopedOwner(activeOwnerID: secondOwner, expectedOwnerID: nil) == secondOwner)

        precondition(!CreatorWalletRequestContext.requiresReset(
            activeOwnerID: firstOwner, loadedOwnerID: firstOwner
        ))
        precondition(CreatorWalletRequestContext.requiresReset(
            activeOwnerID: secondOwner, loadedOwnerID: firstOwner
        ))
        precondition(CreatorWalletRequestContext.requiresReset(
            activeOwnerID: nil, loadedOwnerID: firstOwner
        ))
        precondition(CreatorWalletRequestContext.requiresReset(
            activeOwnerID: firstOwner, loadedOwnerID: nil
        ))

        precondition(CreatorWalletRequestContext.acceptsResponse(
            ownerID: firstOwner,
            currentOwnerID: firstOwner,
            listOwnerID: firstOwner,
            requestGeneration: 4,
            activeGeneration: 4
        ))
        precondition(!CreatorWalletRequestContext.acceptsResponse(
            ownerID: firstOwner,
            currentOwnerID: secondOwner,
            listOwnerID: firstOwner,
            requestGeneration: 4,
            activeGeneration: 4
        ))
        precondition(!CreatorWalletRequestContext.acceptsResponse(
            ownerID: firstOwner,
            currentOwnerID: firstOwner,
            listOwnerID: secondOwner,
            requestGeneration: 4,
            activeGeneration: 4
        ))
        precondition(!CreatorWalletRequestContext.acceptsResponse(
            ownerID: firstOwner,
            currentOwnerID: firstOwner,
            listOwnerID: firstOwner,
            requestGeneration: 4,
            activeGeneration: 5
        ))

        try checkTestBalances()
        try checkActivity()
        try checkWithdrawalReceiptMatching()
        checkWithdrawalBuildModes()
        print("Creator Wallet owner context and activity tests passed.")
    }

    private static func checkTestBalances() throws {
        func balances(_ json: String) throws -> [CreatorWalletLedgerBalance] {
            let rows = try JSONDecoder().decode([CreatorWalletTestBalance].self, from: Data(json.utf8))
            return try CreatorWalletTestBalance.ledgerBalances(from: rows)
        }

        let empty = try balances("[]")
        precondition(empty.isEmpty)
        let available = try balances(#"[{"currency_code":"USD","amount_minor":2500},{"currency_code":"CAD","amount_minor":0}]"#)
        precondition(available == [
            CreatorWalletLedgerBalance(currency_code: "USD", balance_minor: 2500),
            CreatorWalletLedgerBalance(currency_code: "CAD", balance_minor: 0)
        ])
        for invalid in [
            #"[{"currency_code":"USD","amount_minor":-1}]"#,
            #"[{"currency_code":"usd","amount_minor":1}]"#,
            #"[{"currency_code":"USD","amount_minor":1},{"currency_code":"USD","amount_minor":2}]"#,
            #"[{"currency_code":"USD","balance_minor":2500}]"#
        ] {
            do {
                _ = try balances(invalid)
                preconditionFailure("Invalid or Live-shaped data must fail closed")
            } catch is CreatorWalletWithdrawalError {
                continue
            } catch is DecodingError {
                continue
            }
        }
    }

    private static func checkWithdrawalReceiptMatching() throws {
        let ownerID = UUID()
        let requestID = UUID()
        let quoteID = UUID()
        let timestamp = "2026-11-27T17:53:10.123456+00:00"
        let quote = CreatorWalletWithdrawalQuote(
            quote_id: quoteID,
            wallet_id: UUID(),
            wallet_version: 7,
            currency_code: "USD",
            amount_minor: 5_000,
            cosign_fee_minor: 200,
            stripe_fee_minor: 40,
            payout_amount_minor: 4_760,
            available_balance_minor: 8_000,
            minimum_amount_minor: 1_000,
            fee_schedule_reference: "qa-fees-v1",
            expires_at: timestamp,
            provider_mode: nil
        )
        precondition(quote.isValid)
        let attempt = CreatorWalletWithdrawalAttempt(ownerID: ownerID, requestID: requestID, quote: quote)
        let receipt = makeWithdrawalRecord(
            requestID: requestID,
            quoteID: quoteID,
            currency: "USD",
            amount: 5_000,
            cosignFee: 200,
            stripeFee: 40,
            payout: 4_760,
            requestedAt: timestamp
        )
        precondition(receipt.matches(attempt), "An exact owner-scoped withdrawal receipt matches the saved attempt")
        let legacyData = try JSONEncoder().encode(attempt)
        let legacyAttempt = try JSONDecoder().decode(CreatorWalletWithdrawalAttempt.self, from: legacyData)
        precondition(legacyAttempt == attempt && legacyAttempt.quote.providerMode == .test,
                     "Persisted Test attempts without a provider mode remain recoverable")

        var liveQuoteJSON = try JSONSerialization.jsonObject(with: JSONEncoder().encode(quote)) as! [String: Any]
        liveQuoteJSON["provider_mode"] = "live"
        let liveQuote = try JSONDecoder().decode(CreatorWalletWithdrawalQuote.self,
                                                 from: JSONSerialization.data(withJSONObject: liveQuoteJSON))
        let liveAttempt = CreatorWalletWithdrawalAttempt(ownerID: ownerID, requestID: requestID, quote: liveQuote)
        let liveReceipt = makeWithdrawalRecord(
            requestID: requestID, quoteID: quoteID, currency: "USD", amount: 5_000,
            cosignFee: 200, stripeFee: 40, payout: 4_760, requestedAt: timestamp, mode: "live"
        )
        precondition(liveQuote.isValid && liveQuote.providerMode == .live)
        precondition(liveReceipt.matches(liveAttempt))
        precondition(!liveReceipt.matches(attempt) && !receipt.matches(liveAttempt))
        liveQuoteJSON["provider_mode"] = "unsupported"
        let unknownQuote = try JSONDecoder().decode(CreatorWalletWithdrawalQuote.self,
                                                    from: JSONSerialization.data(withJSONObject: liveQuoteJSON))
        precondition(!unknownQuote.isValid && unknownQuote.providerMode == nil)

        precondition(!makeWithdrawalRecord(
            requestID: UUID(), quoteID: quoteID, currency: "USD", amount: 5_000,
            cosignFee: 200, stripeFee: 40, payout: 4_760, requestedAt: timestamp
        ).matches(attempt), "A receipt for a different request ID is rejected")
        precondition(!makeWithdrawalRecord(
            requestID: requestID, quoteID: UUID(), currency: "USD", amount: 5_000,
            cosignFee: 200, stripeFee: 40, payout: 4_760, requestedAt: timestamp
        ).matches(attempt), "A receipt for a different quote is rejected")
        precondition(!makeWithdrawalRecord(
            requestID: requestID, quoteID: quoteID, currency: "CAD", amount: 5_000,
            cosignFee: 200, stripeFee: 40, payout: 4_760, requestedAt: timestamp
        ).matches(attempt), "A receipt in a different currency is rejected")
        precondition(!makeWithdrawalRecord(
            requestID: requestID, quoteID: quoteID, currency: "USD", amount: 5_100,
            cosignFee: 200, stripeFee: 40, payout: 4_860, requestedAt: timestamp
        ).matches(attempt), "A receipt with a different gross amount is rejected")
        precondition(!makeWithdrawalRecord(
            requestID: requestID, quoteID: quoteID, currency: "USD", amount: 5_000,
            cosignFee: 210, stripeFee: 40, payout: 4_750, requestedAt: timestamp
        ).matches(attempt), "A receipt with a different Cosign fee is rejected")
        precondition(!makeWithdrawalRecord(
            requestID: requestID, quoteID: quoteID, currency: "USD", amount: 5_000,
            cosignFee: 200, stripeFee: 50, payout: 4_750, requestedAt: timestamp
        ).matches(attempt), "A receipt with a different transfer fee is rejected")
        precondition(!makeWithdrawalRecord(
            requestID: requestID, quoteID: quoteID, currency: "USD", amount: 5_000,
            cosignFee: 200, stripeFee: 40, payout: 4_750, requestedAt: timestamp
        ).matches(attempt), "A receipt with a different net payout is rejected")
        let liveReview = makeWithdrawalRecord(
            requestID: requestID, quoteID: quoteID, currency: "USD", amount: 5_000,
            cosignFee: 200, stripeFee: 40, payout: 4_760, requestedAt: timestamp,
            mode: "live", state: "processing", requiresReview: true
        )
        precondition(liveReview.isValid && liveReview.needsLivePayoutReview)
        let testReview = makeWithdrawalRecord(
            requestID: requestID, quoteID: quoteID, currency: "USD", amount: 5_000,
            cosignFee: 200, stripeFee: 40, payout: 4_760, requestedAt: timestamp,
            mode: "test", state: "processing", requiresReview: true
        )
        precondition(!testReview.isValid && !testReview.needsLivePayoutReview)
        precondition(!liveReceipt.isHeldForPaymentDispute, "An older Live receipt can omit the dispute flag")
        for (mode, state, held) in [("live", "not_started", true), ("live", "processing", true),
                                    ("live", "pending", false), ("test", "not_started", false)] {
            let record = makeWithdrawalRecord(
                requestID: requestID, quoteID: quoteID, currency: "USD", amount: 5_000,
                cosignFee: 200, stripeFee: 40, payout: 4_760, requestedAt: timestamp,
                mode: mode, state: state, paymentDisputeHold: true
            )
            precondition(record.isValid == held && record.isHeldForPaymentDispute == held)
        }
    }

    private static func makeWithdrawalRecord(
        requestID: UUID,
        quoteID: UUID,
        currency: String,
        amount: Int64,
        cosignFee: Int64,
        stripeFee: Int64,
        payout: Int64,
        requestedAt: String,
        mode: String? = nil,
        state: String = "not_started",
        requiresReview: Bool? = nil,
        paymentDisputeHold: Bool? = nil
    ) -> CreatorWalletWithdrawalRecord {
        CreatorWalletWithdrawalRecord(
            withdrawal_id: UUID(),
            request_id: requestID,
            quote_id: quoteID,
            currency_code: currency,
            amount_minor: amount,
            cosign_fee_minor: cosignFee,
            stripe_fee_minor: stripeFee,
            payout_amount_minor: payout,
            status: "requested",
            payout_state: state,
            provider_error_code: nil,
            requested_at: requestedAt,
            cancelled_at: nil,
            paid_at: nil,
            provider_mode: mode,
            requires_review: requiresReview,
            payment_dispute_hold: paymentDisputeHold
        )
    }

    private static func checkWithdrawalBuildModes() {
        let testSettings: [String: Any] = [
            "CFBundleIdentifier": "com.join-cosign.ios",
            "COSIGN_BACKEND_ENVIRONMENT": "staging",
            "COSIGN_SUPABASE_URL": "https://uezrfdruqotvwzlzglqi.supabase.co",
            "COSIGN_ENABLE_STRIPE_TEST_CONNECT_PREVIEW": "YES",
            "COSIGN_ENABLE_CREATOR_WALLET_WITHDRAWAL_PREVIEW": "YES",
            "COSIGN_ENABLE_CREATOR_WALLET_LIVE_WITHDRAWALS": "YES",
        ]
        precondition(CreatorWalletWithdrawalBuildGate.mode(info: testSettings) == .test)
        var liveSettings: [String: Any] = [
            "CFBundleIdentifier": "com.join-cosign.ios",
            "COSIGN_BACKEND_ENVIRONMENT": "production",
            "COSIGN_SUPABASE_URL": "https://hecmarjdbxnconcipnxp.supabase.co",
            "COSIGN_ENABLE_IOS_WORKSPACES": "YES",
            "COSIGN_ENABLE_STRIPE_LIVE_CONNECT": "YES",
            "COSIGN_ENABLE_CREATOR_WALLET_LIVE_WITHDRAWALS": "NO",
        ]
        precondition(CreatorWalletWithdrawalBuildGate.mode(info: liveSettings) == nil)
        liveSettings["COSIGN_ENABLE_CREATOR_WALLET_LIVE_WITHDRAWALS"] = "YES"
        precondition(CreatorWalletWithdrawalBuildGate.mode(info: liveSettings) == .live)
        for (key, value) in [
            ("CFBundleIdentifier", "com.example.invalid"),
            ("COSIGN_BACKEND_ENVIRONMENT", "staging"),
            ("COSIGN_ENABLE_IOS_WORKSPACES", "NO"),
            ("COSIGN_ENABLE_STRIPE_LIVE_CONNECT", "NO"),
            ("COSIGN_SUPABASE_URL", "https://hecmarjdbxnconcipnxp.supabase.co.evil.invalid"),
            ("COSIGN_SUPABASE_URL", "https://hecmarjdbxnconcipnxp.supabase.co/other"),
        ] {
            var invalid = liveSettings
            invalid[key] = value
            precondition(CreatorWalletWithdrawalBuildGate.mode(info: invalid) == nil)
        }
        let operations: [(CreatorWalletWithdrawalOperation, String, String)] = [
            (.quote, "quote_my_creator_wallet_withdrawal", "quote_my_creator_wallet_live_withdrawal"),
            (.request, "request_my_creator_wallet_withdrawal", "request_my_creator_wallet_live_withdrawal"),
            (.receipt, "get_my_creator_wallet_withdrawal_receipt", "get_my_creator_wallet_live_withdrawal_receipt"),
            (.list, "get_my_creator_wallet_withdrawals", "get_my_creator_wallet_live_withdrawals"),
            (.cancel, "cancel_my_creator_wallet_withdrawal", "cancel_my_creator_wallet_live_withdrawal"),
        ]
        for (operation, test, live) in operations {
            precondition(operation.rpcName(for: .test) == test && operation.rpcName(for: .live) == live)
        }
    }

    private static func checkActivity() throws {
        let overview = try JSONDecoder().decode(CreatorWalletOverview.self, from: Data("""
            {"currency_code":"EUR","balance_minor":-20,"reserved_minor":75,"available_minor":0,
             "lifetime_campaign_minor":340,"awaiting_funding_minor":760,"clearing_minor":180}
            """.utf8))
        precondition(overview.isValid)
        precondition(overview.recordedBalance.balance_minor == -20)
        precondition(!CreatorWalletOverview(
            currency_code: "EUR", balance_minor: 20, reserved_minor: 10, available_minor: 21,
            lifetime_campaign_minor: 0, awaiting_funding_minor: 0, clearing_minor: 0
        ).isValid)

        let timestamp = "2026-11-25T17:53:10.123456+00:00"
        let dealID = UUID()
        let transactions = try (0...CreatorWalletActivityPage.size).map { _ in
            try JSONDecoder().decode(CreatorWalletActivity.self, from: Data("""
                {"entry_id":"\(UUID())","occurred_at":"\(timestamp)","currency_code":"EUR",
                 "amount_minor":-40,"entry_type":"creator_payment_reversal","deal_id":"\(dealID)",
                 "campaign_title":"Original brief"}
                """.utf8))
        }
        let first = try CreatorWalletActivityPage(rows: transactions, history: .transactions, before: nil)
        precondition(first.rows.count == 20 && first.rows.first?.deal_id == dealID)
        precondition(first.rows.first?.campaign_title == "Original brief")
        precondition(first.cursor?.occurredAt == timestamp && first.cursor?.entryID == transactions[19].id)
        let second = try CreatorWalletActivityPage(rows: [transactions[20]], history: .transactions, before: first.cursor)
        precondition(second.cursor == nil && second.rows.first?.id == transactions[20].id)
        precondition((try? CreatorWalletActivityPage(rows: [transactions[19]], history: .transactions, before: first.cursor)) == nil)
        precondition((try? CreatorWalletActivityPage(rows: [transactions[0], transactions[0]], history: .transactions, before: nil)) == nil)

        let withdrawalJSON = """
            {"entry_id":"\(UUID())","occurred_at":"\(timestamp)","currency_code":"USD","amount_minor":5000,
             "payout_state":"failed","payout_amount_minor":4760,"cosign_fee_minor":200,"stripe_fee_minor":40,
             "provider_error_code":"provider_unavailable","status_at":"\(timestamp)"}
            """
        let withdrawal = try JSONDecoder().decode(CreatorWalletActivity.self, from: Data(withdrawalJSON.utf8))
        precondition(withdrawal.isValid(for: .withdrawals) && withdrawal.title == "Withdrawal failed")
        precondition(!withdrawal.isValid(for: .transactions))
        let badFee = try JSONDecoder().decode(CreatorWalletActivity.self, from: Data(
            withdrawalJSON.replacingOccurrences(of: "4760", with: "4800").utf8
        ))
        precondition(!badFee.isValid(for: .withdrawals))
    }
}
