import Foundation

@main
enum AccountLifecycleIdentityTests {
    static func main() throws {
        try verifyDealHoldPages()
        let firstUser = UUID(uuidString: "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa")!
        let secondUser = UUID(uuidString: "bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb")!

        let visibleAppleHelp: [AccountLifecycleDeletionRequestStatus] = [
            .requested, .confirmedPendingReview, .scheduled, .processing, .completed,
        ]
        for status in visibleAppleHelp {
            precondition(AccountLifecycleAppleRevocationHelp.isAvailable(
                requestStatus: status, displayedOwnerID: firstUser, currentOwnerID: firstUser, hasAppleIdentity: true
            ))
            precondition(!AccountLifecycleAppleRevocationHelp.isAvailable(
                requestStatus: status, displayedOwnerID: firstUser, currentOwnerID: secondUser, hasAppleIdentity: true
            ))
            precondition(!AccountLifecycleAppleRevocationHelp.isAvailable(
                requestStatus: status, displayedOwnerID: firstUser, currentOwnerID: firstUser, hasAppleIdentity: false
            ))
        }
        for status in [nil, .cancelled, .unknown("future-status")] as [AccountLifecycleDeletionRequestStatus?] {
            precondition(!AccountLifecycleAppleRevocationHelp.isAvailable(
                requestStatus: status, displayedOwnerID: firstUser, currentOwnerID: firstUser, hasAppleIdentity: true
            ))
        }
        precondition(AccountLifecycleAppleRevocationHelp.url.absoluteString == "https://support.apple.com/102571")

        precondition(AccountLifecycleIdentityPolicy.matches(
            expectedUserID: firstUser,
            expectedEmail: "creator@example.test",
            activeUserID: firstUser,
            activeEmail: "CREATOR@example.test"
        ))
        precondition(!AccountLifecycleIdentityPolicy.matches(
            expectedUserID: firstUser,
            expectedEmail: "creator@example.test",
            activeUserID: secondUser,
            activeEmail: "creator@example.test"
        ))
        precondition(!AccountLifecycleIdentityPolicy.matches(
            expectedUserID: firstUser,
            expectedEmail: "creator@example.test",
            activeUserID: firstUser,
            activeEmail: "brand@example.test"
        ))
        precondition(!AccountLifecycleIdentityPolicy.matches(
            expectedUserID: firstUser,
            expectedEmail: "creator@example.test",
            activeUserID: firstUser,
            activeEmail: nil
        ))
        precondition(AccountLifecycleIdentityPolicy.emailsMatch(nil, nil))
        precondition(!AccountLifecycleIdentityPolicy.emailsMatch(nil, "creator@example.test"))

        precondition(!AccountLifecycleAuthContextPolicy.didChangeIdentity(
            previousUserID: firstUser, previousEmail: "creator@example.test",
            nextUserID: firstUser, nextEmail: "CREATOR@example.test"
        ), "A same-account token refresh must preserve the current data page.")
        precondition(AccountLifecycleAuthContextPolicy.didChangeIdentity(
            previousUserID: firstUser, previousEmail: "creator@example.test",
            nextUserID: secondUser, nextEmail: "brand@example.test"
        ), "Switching accounts must clear the previous account's status and export.")
        precondition(AccountLifecycleAuthContextPolicy.didChangeIdentity(
            previousUserID: firstUser, previousEmail: "creator@example.test",
            nextUserID: nil, nextEmail: nil
        ), "Signing out must clear private account data.")
        precondition(!AccountLifecycleAuthContextPolicy.didChangeIdentity(
            previousUserID: nil, previousEmail: nil,
            nextUserID: nil, nextEmail: nil
        ))
        precondition(AccountLifecycleActionRequestPolicy.accepts(
            requestGeneration: 7,
            currentGeneration: 7,
            expectedUserID: firstUser,
            activeUserID: firstUser
        ), "An action may update the account that initiated it.")
        precondition(!AccountLifecycleActionRequestPolicy.accepts(
            requestGeneration: 6,
            currentGeneration: 7,
            expectedUserID: firstUser,
            activeUserID: firstUser
        ), "An invalidated action must not update lifecycle state.")
        precondition(!AccountLifecycleActionRequestPolicy.accepts(
            requestGeneration: 7,
            currentGeneration: 7,
            expectedUserID: firstUser,
            activeUserID: secondUser
        ), "An action response must not update a different signed-in account.")
        precondition(!AccountLifecycleActionRequestPolicy.accepts(
            requestGeneration: 7,
            currentGeneration: 7,
            expectedUserID: firstUser,
            activeUserID: nil
        ), "An action response must be discarded after sign-out.")
        precondition(AccountLifecycleAuthContextPolicy.mayApplyAccountLookup(
            requestGeneration: 5, currentGeneration: 5,
            expectedUserID: firstUser, resolvedUserID: firstUser
        ))
        precondition(!AccountLifecycleAuthContextPolicy.mayApplyAccountLookup(
            requestGeneration: 4, currentGeneration: 5,
            expectedUserID: firstUser, resolvedUserID: firstUser
        ), "A stale account lookup must not commit after invalidation.")
        precondition(!AccountLifecycleAuthContextPolicy.mayApplyAccountLookup(
            requestGeneration: 5, currentGeneration: 5,
            expectedUserID: firstUser, resolvedUserID: secondUser
        ), "A lookup for the previous account must not commit for the next account.")

        verifyAccountPolicyLinks()
        verifyBackendAllowlist()

        precondition(AccountLifecycleStatusLoadPolicy.mayApply(
            requestGeneration: 4,
            currentGeneration: 4,
            expectedUserID: firstUser,
            expectedEmail: "creator@example.test",
            activeUserID: firstUser,
            activeEmail: "CREATOR@example.test"
        ))
        precondition(!AccountLifecycleStatusLoadPolicy.mayApply(
            requestGeneration: 3,
            currentGeneration: 4,
            expectedUserID: firstUser,
            expectedEmail: "creator@example.test",
            activeUserID: firstUser,
            activeEmail: "creator@example.test"
        ), "An older in-flight response must not overwrite a newer account status request.")
        precondition(!AccountLifecycleStatusLoadPolicy.mayApply(
            requestGeneration: 4,
            currentGeneration: 4,
            expectedUserID: firstUser,
            expectedEmail: "creator@example.test",
            activeUserID: secondUser,
            activeEmail: "brand@example.test"
        ), "A status response from a previous signed-in account must be discarded.")
        precondition(!AccountLifecycleStatusLoadPolicy.mayApply(
            requestGeneration: 4,
            currentGeneration: 4,
            expectedUserID: firstUser,
            expectedEmail: "creator@example.test",
            activeUserID: nil,
            activeEmail: nil
        ))

        precondition(!AccountLifecycleConfirmationPolicy.shouldClear(
            previousRequestID: firstUser,
            nextRequestID: firstUser,
            nextStatus: .requested
        ), "Keep confirmation text while the same request is still awaiting confirmation.")
        precondition(AccountLifecycleConfirmationPolicy.shouldClear(
            previousRequestID: firstUser,
            nextRequestID: secondUser,
            nextStatus: .requested
        ), "A different request must not inherit a previous request's confirmation.")
        precondition(AccountLifecycleConfirmationPolicy.shouldClear(
            previousRequestID: firstUser,
            nextRequestID: firstUser,
            nextStatus: .confirmedPendingReview
        ), "Clear confirmation after a confirmed request appears in refreshed status.")
        precondition(AccountLifecycleConfirmationPolicy.shouldClear(
            previousRequestID: firstUser,
            nextRequestID: nil,
            nextStatus: nil
        ), "Clear confirmation when the refreshed status has no request.")

        for reason: AccountLifecycleServiceError in [.unavailable, .requestUnavailable, .cancellationWindowClosed] {
            precondition(reason.shouldRecheckCancellation,
                         "An ambiguous or superseded cancellation needs a read of the current request.")
        }
        for reason: AccountLifecycleServiceError in [.unavailable, .requestUnavailable, .preflightBlocked] {
            precondition(reason.shouldRecheckConfirmation,
                         "An interrupted confirmation or changed server preflight needs a current request read.")
        }
        for reason: AccountLifecycleServiceError in [.authRequired, .reauthenticationRequired, .invalidRequest] {
            precondition(!reason.shouldRecheckCancellation,
                         "An authentication or validation failure should preserve its specific recovery path.")
            precondition(!reason.shouldRecheckConfirmation)
            precondition(!reason.shouldRecheckRequest)
        }
        precondition(AccountLifecycleServiceError.unavailable.shouldRecheckRequest)
        precondition(AccountLifecycleServiceError.activeRequestExists.shouldRecheckRequest)

        precondition(StaffAccountDeletionReviewError.denied.clearsQueue)
        precondition(StaffAccountDeletionReviewError.ownerChanged.clearsQueue)
        precondition(!StaffAccountDeletionReviewError.requestChanged.clearsQueue)
        precondition(!StaffAccountDeletionReviewError.invalidResult.clearsQueue)
        precondition(!StaffAccountDeletionReviewError.retryable.clearsQueue)

        let policyV1 = AccountLifecycleCancellationPolicy(
            policy_version: "deletion-cancel-v1", cancellation_days: 30
        )
        let policyV2 = AccountLifecycleCancellationPolicy(
            policy_version: "deletion-cancel-v2", cancellation_days: 45
        )
        let oldPreviewStatus = lifecycleStatus(
            requestID: firstUser,
            reviewRequired: true,
            durationGatePending: true,
            preflight: lifecyclePreflight()
        )
        let reviewOnlyMode = AccountLifecycleConfirmationPolicy.authorization(for: oldPreviewStatus)
        precondition(reviewOnlyMode == .reviewOnly,
                     "The old preview response remains a reversible review-only confirmation mode.")
        precondition(!oldPreviewStatus.deletion_execution_enabled,
                     "Review-only confirmation must keep execution disabled.")

        let staleApprovalWithoutPolicy = lifecycleStatus(
            requestID: firstUser,
            reviewRequired: false,
            policyApproved: true,
            preflight: lifecyclePreflight()
        )
        precondition(AccountLifecycleConfirmationPolicy.authorization(for: staleApprovalWithoutPolicy) == nil,
                     "A stale approval bit without an exact policy snapshot cannot authorize confirmation.")

        let approvedStatus = lifecycleStatus(
            requestID: firstUser,
            reviewRequired: false,
            policyApproved: true,
            confirmationPolicy: policyV1,
            preflight: lifecyclePreflight()
        )
        let approvedMode = AccountLifecycleConfirmationPolicy.authorization(for: approvedStatus)
        precondition(approvedMode == .approved(policyV1),
                     "An approved policy authorizes confirmation while deletion execution remains disabled.")
        precondition(approvedMode?.approvedPolicy == policyV1)
        precondition(!approvedStatus.deletion_execution_enabled)
        precondition(reviewOnlyMode != approvedMode,
                     "The review-only and approved consent modes must remain distinguishable.")
        precondition(AccountLifecycleConfirmationPolicy.authorization(for: lifecycleStatus(
            requestID: firstUser,
            reviewRequired: false,
            policyApproved: true,
            confirmationPolicy: policyV2,
            preflight: lifecyclePreflight()
        )) != approvedMode, "A policy version or day-count change must invalidate prior consent.")

        for invalidPolicy in [
            AccountLifecycleCancellationPolicy(policy_version: "", cancellation_days: 30),
            AccountLifecycleCancellationPolicy(policy_version: " deletion-v1", cancellation_days: 30),
            AccountLifecycleCancellationPolicy(policy_version: "deletion-v1 ", cancellation_days: 30),
            AccountLifecycleCancellationPolicy(policy_version: "deletion-v1", cancellation_days: 0),
            AccountLifecycleCancellationPolicy(policy_version: "deletion-v1", cancellation_days: -1),
        ] {
            precondition(AccountLifecycleConfirmationPolicy.authorization(for: lifecycleStatus(
                requestID: firstUser,
                reviewRequired: false,
                policyApproved: true,
                confirmationPolicy: invalidPolicy,
                preflight: lifecyclePreflight()
            )) == nil, "Malformed or non-positive cancellation terms must not authorize confirmation.")
        }

        precondition(AccountLifecycleConfirmationPolicy.authorization(for: lifecycleStatus(
            requestID: firstUser,
            reviewRequired: false,
            policyApproved: true,
            durationGatePending: true,
            confirmationPolicy: policyV1,
            preflight: lifecyclePreflight()
        )) == nil, "A pending duration decision blocks an otherwise approved policy.")
        precondition(AccountLifecycleConfirmationPolicy.authorization(for: lifecycleStatus(
            requestID: firstUser,
            reviewRequired: true,
            policyApproved: true,
            confirmationPolicy: policyV1,
            preflight: lifecyclePreflight()
        )) == nil, "A status still requiring review cannot claim an approved policy.")
        precondition(AccountLifecycleConfirmationPolicy.authorization(for: lifecycleStatus(
            requestID: firstUser,
            reviewRequired: false,
            policyApproved: true,
            confirmationPolicy: policyV1,
            preflight: lifecyclePreflight(activeDeals: 1)
        )) == nil, "A held preflight blocks confirmation even when cancellation terms are approved.")
        let ownershipHold = lifecyclePreflight(ownedWorkspaces: 1)
        precondition(ownershipHold.blockingReasons == ["1 Brand workspace needs an ownership transfer"])
        precondition(lifecyclePreflight(ownedWorkspaces: 2).blockingReasons == ["2 Brand workspaces need ownership transfers"])
        precondition(AccountLifecycleConfirmationPolicy.authorization(for: lifecycleStatus(
            requestID: firstUser,
            reviewRequired: false,
            policyApproved: true,
            confirmationPolicy: policyV1,
            preflight: ownershipHold
        )) == nil, "Brand workspace ownership independently blocks deletion confirmation.")
        precondition(AccountLifecycleConfirmationPolicy.authorization(for: lifecycleStatus(
            requestID: firstUser,
            reviewRequired: false,
            policyApproved: true,
            confirmationPolicy: policyV1,
            preflight: nil
        )) == nil, "Missing preflight must fail closed.")
        precondition(AccountLifecycleConfirmationPolicy.authorization(for: lifecycleStatus(
            requestID: firstUser,
            requestStatus: .confirmedPendingReview,
            reviewRequired: false,
            policyApproved: true,
            confirmationPolicy: policyV1,
            preflight: lifecyclePreflight()
        )) == nil, "Only a still-requested deletion can be confirmed.")
        precondition(AccountLifecycleConfirmationPolicy.authorization(for: lifecycleStatus(
            requestID: firstUser,
            requestDeadline: "2026-12-09T12:00:00Z",
            reviewRequired: false,
            policyApproved: true,
            confirmationPolicy: policyV1,
            preflight: lifecyclePreflight()
        )) == nil, "An existing cancellation deadline means owner confirmation is no longer pending.")
        precondition(AccountLifecycleConfirmationPolicy.authorization(for: lifecycleStatus(
            requestID: firstUser,
            requestPolicyVersion: policyV1.policy_version,
            reviewRequired: false,
            policyApproved: true,
            confirmationPolicy: policyV1,
            preflight: lifecyclePreflight()
        )) == nil, "A request with an already-pinned policy cannot accept a second confirmation.")
        precondition(AccountLifecycleConfirmationPolicy.authorization(for: lifecycleStatus(
            requestID: firstUser,
            requestCancellationDays: policyV1.cancellation_days,
            reviewRequired: false,
            policyApproved: true,
            confirmationPolicy: policyV1,
            preflight: lifecyclePreflight()
        )) == nil, "A request with saved cancellation terms cannot accept another confirmation.")
        precondition(AccountLifecycleConfirmationPolicy.authorization(for: lifecycleStatus(
            requestID: firstUser,
            reviewRequired: true,
            durationGatePending: false,
            preflight: lifecyclePreflight()
        )) == nil, "Review-only confirmation requires the explicit pending duration gate.")

        let requestedReviewReceipt = lifecycleRequest(
            requestID: firstUser, status: .requested
        )
        precondition(AccountLifecycleConfirmationPolicy.Mode.reviewOnly.matchesConsent(on: requestedReviewReceipt),
                     "Legacy review-only receipts must have no policy version, day count, or deadline.")
        let exactApprovedReceipt = lifecycleRequest(
            requestID: firstUser,
            status: .confirmedPendingReview,
            deadline: "2026-12-09T12:00:00Z",
            policyVersion: policyV1.policy_version,
            cancellationDays: policyV1.cancellation_days,
            canCancel: true
        )
        precondition(AccountLifecycleConfirmationPolicy.Mode.approved(policyV1).matchesConsent(on: exactApprovedReceipt),
                     "The approved receipt must match the exact pinned policy and include its deadline.")
        precondition(!AccountLifecycleConfirmationPolicy.Mode.reviewOnly.matchesConsent(on: exactApprovedReceipt),
                     "A legacy review-only confirmation cannot accept a newly pinned policy receipt.")
        precondition(!AccountLifecycleConfirmationPolicy.Mode.approved(policyV1).matchesConsent(on: lifecycleRequest(
            requestID: firstUser,
            status: .confirmedPendingReview,
            deadline: "2026-12-09T12:00:00Z",
            policyVersion: policyV2.policy_version,
            cancellationDays: policyV2.cancellation_days,
            canCancel: true
        )), "A receipt for different cancellation terms cannot acknowledge the approved consent.")
        precondition(!AccountLifecycleConfirmationPolicy.Mode.approved(policyV1).matchesConsent(on: lifecycleRequest(
            requestID: firstUser,
            status: .confirmedPendingReview,
            policyVersion: policyV1.policy_version,
            cancellationDays: policyV1.cancellation_days,
            canCancel: true
        )), "An approved receipt without a deadline is incomplete.")
        precondition(!AccountLifecycleConfirmationPolicy.Mode.reviewOnly.matchesConsent(on: lifecycleRequest(
            requestID: firstUser,
            status: .confirmedPendingReview,
            deadline: "2026-12-09T12:00:00Z"
        )), "A deadline alone is not a valid legacy review-only receipt.")
        precondition(!AccountLifecycleConfirmationPolicy.Mode.reviewOnly.matchesConsent(on: lifecycleRequest(
            requestID: firstUser,
            status: .confirmedPendingReview,
            policyVersion: policyV1.policy_version
        )), "A policy version without the rest of its approved receipt invalidates legacy consent.")
        precondition(!AccountLifecycleConfirmationPolicy.Mode.approved(policyV1).matchesConsent(on: lifecycleRequest(
            requestID: firstUser,
            status: .confirmedPendingReview,
            deadline: "2026-12-09T12:00:00Z",
            policyVersion: policyV1.policy_version,
            cancellationDays: 0,
            canCancel: true
        )), "A malformed approved receipt cannot acknowledge consent.")

        precondition(AccountLifecycleReauthenticationRequestPolicy.matches(
            expectedRequestID: firstUser,
            currentRequestID: firstUser
        ), "Reauthentication may resume only against the request that required it.")
        precondition(!AccountLifecycleReauthenticationRequestPolicy.matches(
            expectedRequestID: firstUser,
            currentRequestID: secondUser
        ), "A replacement request must not inherit a reauthenticated action.")
        precondition(!AccountLifecycleReauthenticationRequestPolicy.matches(
            expectedRequestID: firstUser,
            currentRequestID: nil
        ), "A missing request must not resume an action after reauthentication.")
        precondition(!AccountLifecycleReauthenticationRequestPolicy.matches(
            expectedRequestID: nil,
            currentRequestID: firstUser
        ), "A request without captured identity must not resume after reauthentication.")

        try verifyDeletionStatusDecoding()
        try verifyStaffReviewAcknowledgement()
        try verifyBrandOwnedWorkspaceDecoding(firstID: firstUser, secondID: secondUser)
        try verifyRequestIDRetryLifecycle(firstUser: firstUser, secondUser: secondUser)
        try verifyExportFileLifecycle()

        print("Account lifecycle identity, retry-ID, and export-file checks passed")
    }

    private static func verifyDealHoldPages() throws {
        let time = "2026-11-28T10:30:00.000Z"
        let newer = AccountDeletionDealHold(deal_id: UUID(uuidString: "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa")!,
            workspace_id: nil, campaign_title: "  Pinned Creator brief  ", accepted_at: time,
            active_deal: true, unresolved_payment: false)
        let older = AccountDeletionDealHold(deal_id: UUID(uuidString: "11111111-1111-4111-8111-111111111111")!,
            workspace_id: UUID(), campaign_title: nil, accepted_at: time,
            active_deal: false, unresolved_payment: true)
        let missing = AccountDeletionDealHold(deal_id: UUID(), workspace_id: nil, campaign_title: nil,
            accepted_at: time, active_deal: false, unresolved_payment: false)
        precondition(newer.title == "Pinned Creator brief" && newer.reason == "Active deal")
        precondition(older.title == "Accepted deal" && older.reason == "Unresolved payment")
        let cursor = CreatorDealCursor(acceptedAt: time, dealID: newer.id)
        try AccountDeletionDealHold.validatePage([newer, older], before: nil)
        try AccountDeletionDealHold.validatePage([older], before: cursor)
        for (rows, before) in [([newer], cursor), ([older, newer], nil), ([older, older], nil), ([missing], nil)] {
            do {
                try AccountDeletionDealHold.validatePage(rows, before: before)
                preconditionFailure("An invalid or stale deal hold reached the account page")
            } catch CreatorDealsError.mismatchedResult { }
        }
    }

    private static func verifyAccountPolicyLinks() {
        let origin = "https://cosign.example.test"
        let links = AccountPolicyLink.links(siteOrigin: origin)
        precondition(links.map(\.id) == AccountPolicyLink.Page.allCases)
        precondition(links.map(\.url.absoluteString) == [
            "https://cosign.example.test/privacy",
            "https://cosign.example.test/terms",
            "https://cosign.example.test/community-guidelines",
            "https://cosign.example.test/account-deletion",
        ], "Each shared policy URL must use its exact route on the configured HTTPS origin.")

        let rootOriginLinks = AccountPolicyLink.links(siteOrigin: " https://cosign.example.test/ ")
        precondition(rootOriginLinks.map(\.url.path) == links.map(\.url.path),
                     "A root slash and surrounding whitespace must preserve the same site routes.")
        let alternatePort = AccountPolicyLink.links(siteOrigin: "https://legal.example.test:8443")
        precondition(alternatePort.first(where: { $0.id == .privacy })?.url.absoluteString
                     == "https://legal.example.test:8443/privacy")

        for invalidOrigin in [
            nil,
            "",
            "   ",
            "http://cosign.example.test",
            "https://user@cosign.example.test",
            "https://user:password@cosign.example.test",
            "https://cosign.example.test/other-path",
            "https://cosign.example.test?campaign=1",
            "https://cosign.example.test#privacy",
            "not a URL",
        ] as [String?] {
            precondition(AccountPolicyLink.links(siteOrigin: invalidOrigin).isEmpty,
                         "Missing or invalid site origins must hide every policy link.")
        }
    }

    private static func verifyBackendAllowlist() {
        let staging = AccountLifecycleBackendPolicy.stagingURL
        let production = "https://\(SupabaseBackendHostPolicy.productionProjectHost)"
        let productionCustom = "https://\(SupabaseBackendHostPolicy.productionCustomHost)"
        let stagingCustom = "https://\(SupabaseBackendHostPolicy.stagingCustomHost)"

        precondition(AccountLifecycleBackendPolicy.access(
            previewEnabled: "YES", releaseEnabled: "NO",
            environment: "staging", supabaseURL: staging
        ) == .preview)
        precondition(AccountLifecycleBackendPolicy.access(
            previewEnabled: "YES", releaseEnabled: "YES",
            environment: "staging", supabaseURL: stagingCustom
        ) == .preview, "The release opt-in cannot change Staging access into Release access.")
        precondition(AccountLifecycleBackendPolicy.access(
            previewEnabled: "YES", releaseEnabled: "YES",
            environment: "production", supabaseURL: production
        ) == .release)
        precondition(AccountLifecycleBackendPolicy.access(
            previewEnabled: "NO", releaseEnabled: "YES",
            environment: "production", supabaseURL: productionCustom
        ) == .release, "Production uses its separate release opt-in, independent of Preview.")

        for url in [staging, stagingCustom] {
            precondition(AccountLifecycleBackendPolicy.access(
                previewEnabled: "YES", releaseEnabled: "NO",
                environment: "staging", supabaseURL: url
            ) == .preview)
        }
        for url in [production, productionCustom] {
            precondition(AccountLifecycleBackendPolicy.access(
                previewEnabled: "NO", releaseEnabled: "YES",
                environment: "production", supabaseURL: url
            ) == .release)
        }

        precondition(AccountLifecycleBackendPolicy.access(
            previewEnabled: "YES", releaseEnabled: nil,
            environment: "development", supabaseURL: "http://127.0.0.1:54321"
        ) == .preview)
        precondition(AccountLifecycleBackendPolicy.access(
            previewEnabled: "YES", releaseEnabled: "NO",
            environment: "development", supabaseURL: "http://localhost:54321/"
        ) == .preview)
        precondition(AccountLifecycleBackendPolicy.access(
            previewEnabled: "YES", releaseEnabled: "NO",
            environment: "development", supabaseURL: "https://localhost:54321"
        ) == .preview)

        let deniedBackends: [(String?, String?, String?, String?)] = [
            ("NO", "NO", "staging", staging),
            (nil, nil, "staging", staging),
            (nil, "YES", "staging", staging),
            ("NO", "NO", "production", production),
            (nil, "NO", "production", production),
            ("NO", nil, "production", production),
            ("YES", nil, "production", production),
            ("YES", "NO", "production", production),
            (nil, "YES", "staging", staging),
            ("NO", "YES", "staging", staging),
            ("YES", "YES", "staging", production),
            ("YES", "YES", "production", staging),
            ("YES", "YES", "development", production),
            ("YES", "YES", "development", staging),
            ("YES", "YES", "staging", "https://other-project.supabase.co"),
            ("YES", "NO", "staging", "http://uezrfdruqotvwzlzglqi.supabase.co"),
            ("YES", "NO", "staging", "https://uezrfdruqotvwzlzglqi.supabase.co:443"),
            ("YES", "NO", "staging", "https://uezrfdruqotvwzlzglqi.supabase.co/path"),
            ("YES", "NO", "staging", "https://user@uezrfdruqotvwzlzglqi.supabase.co"),
            ("YES", "NO", "staging", "https://user:pass@uezrfdruqotvwzlzglqi.supabase.co"),
            ("YES", "NO", "staging", "https://uezrfdruqotvwzlzglqi.supabase.co?override=1"),
            ("YES", "NO", "staging", "https://uezrfdruqotvwzlzglqi.supabase.co#fragment"),
            ("NO", "YES", "production", "https://hecmarjdbxnconcipnxp.supabase.co:443"),
            ("NO", "YES", "production", "http://hecmarjdbxnconcipnxp.supabase.co"),
            ("NO", "YES", "production", "https://hecmarjdbxnconcipnxp.supabase.co/path"),
            ("NO", "YES", "production", "https://user@hecmarjdbxnconcipnxp.supabase.co"),
            ("NO", "YES", "production", "https://hecmarjdbxnconcipnxp.supabase.co?override=1"),
            ("NO", "YES", "production", "https://hecmarjdbxnconcipnxp.supabase.co#fragment"),
            ("YES", "NO", "staging", nil),
            ("YES", "NO", nil, staging),
            ("YES", "NO", "development", "http://127.0.0.1:54322"),
            ("YES", "NO", "development", "http://192.168.1.5:54321"),
            ("YES", "NO", "unknown", "http://127.0.0.1:54321")
        ]
        for (previewFlag, releaseFlag, environment, url) in deniedBackends {
            precondition(AccountLifecycleBackendPolicy.access(
                previewEnabled: previewFlag,
                releaseEnabled: releaseFlag,
                environment: environment,
                supabaseURL: url
            ) == nil, "Account lifecycle must reject unapproved opt-in and URL combinations.")
        }

        for kind in [AccountLifecycleRequestKind.deletion, .export, .deletionCancellation] {
            let legacyPreviewService = AccountLifecycleRequestAttemptStore.service(kind, access: .preview)
            let releaseService = AccountLifecycleRequestAttemptStore.service(kind, access: .release)
            precondition(legacyPreviewService == "com.cosign.account-lifecycle.\(kind.rawValue)",
                         "Preview must preserve the established Keychain service namespace.")
            precondition(releaseService == "com.cosign.account-lifecycle.production.\(kind.rawValue)",
                         "Production attempts must use their separate Keychain service namespace.")
            precondition(legacyPreviewService != releaseService,
                         "Preview and Release attempts must never share a saved request ID.")
        }
    }

    private static func verifyDeletionStatusDecoding() throws {
        let decoder = JSONDecoder()
        let requestID = UUID(uuidString: "cccccccc-cccc-4ccc-8ccc-cccccccccccc")!
        let replacementID = UUID(uuidString: "dddddddd-dddd-4ddd-8ddd-dddddddddddd")!

        let requested = try decoder.decode(
            AccountLifecycleDeletionRequest.self,
            from: Data("{\"request_id\":\"\(requestID)\",\"status\":\"requested\"}".utf8)
        )
        precondition(requested.matches(requestID: requestID, status: .requested))
        precondition(requested.cancellation_deadline_at == nil)
        precondition(requested.cancellation_policy_version == nil)
        precondition(requested.cancellation_days == nil)
        precondition(requested.can_cancel == nil)
        precondition(requested.cancellationPolicy == nil,
                     "An older request receipt must decode with the added cancellation fields absent.")
        precondition(!requested.matches(requestID: requestID, status: .cancelled),
                     "A prior cancellation must not be reported over a different current status.")
        precondition(!requested.matches(requestID: replacementID, status: .requested),
                     "A replacement request must not reuse an earlier acknowledgment.")

        let confirmed = try decoder.decode(
            AccountLifecycleDeletionRequest.self,
            from: Data("{\"request_id\":\"\(requestID)\",\"status\":\"confirmed_pending_review\"}".utf8)
        )
        precondition(confirmed.matches(requestID: requestID, status: .confirmedPendingReview))
        precondition(!confirmed.matches(requestID: requestID, status: .requested),
                     "A request that progressed in another session must show the current status.")

        let cancelled = try decoder.decode(
            AccountLifecycleDeletionRequest.self,
            from: Data("{\"request_id\":\"\(requestID)\",\"status\":\"cancelled\"}".utf8)
        )
        precondition(cancelled.matches(requestID: requestID, status: .cancelled))
        precondition(!cancelled.matches(requestID: replacementID, status: .cancelled),
                     "A cancellation banner must describe the current request.")

        let unknown = try decoder.decode(
            AccountLifecycleDeletionRequest.self,
            from: Data("{\"request_id\":\"\(requestID)\",\"status\":\"future_status\"}".utf8)
        )
        precondition(unknown.status == .unknown("future_status"),
                     "A future backend state must decode safely without pretending deletion is in review.")

        let approvedPolicy = AccountLifecycleCancellationPolicy(
            policy_version: "deletion-cancel-v1", cancellation_days: 30
        )
        let oldStatus = try decoder.decode(
            AccountLifecycleStatus.self,
            from: Data("""
            {
              "request": {"request_id":"\(requestID)","status":"requested"},
              "deletion_execution_enabled": false,
              "review_required": true,
              "policy_approved": false,
              "outstanding_checks": [{"gate":"deletion_cancellation_duration","label":"Duration pending"}],
              "preflight": {
                "workspace_ownership_transfer_count":0,"active_deal_count":0,
                "unresolved_payment_count":0,"open_safety_case_count":0,
                "connected_social_account_count":0,"unresolved_support_ticket_count":0,
                "open_wallet_withdrawal_count":0,"eligible":true
              }
            }
            """.utf8)
        )
        precondition(oldStatus.confirmation_policy == nil)
        precondition(AccountLifecycleConfirmationPolicy.authorization(for: oldStatus) == .reviewOnly,
                     "A legacy status payload must retain the reversible review-only mode.")

        let newStatus = try decoder.decode(
            AccountLifecycleStatus.self,
            from: Data("""
            {
              "request": {"request_id":"\(requestID)","status":"requested"},
              "deletion_execution_enabled": false,
              "review_required": false,
              "policy_approved": true,
              "outstanding_checks": [],
              "preflight": {
                "workspace_ownership_transfer_count":0,"active_deal_count":0,
                "unresolved_payment_count":0,"open_safety_case_count":0,
                "connected_social_account_count":0,"unresolved_support_ticket_count":0,
                "open_wallet_withdrawal_count":0,"eligible":true
              },
              "confirmation_policy": {"policy_version":"deletion-cancel-v1","cancellation_days":30}
            }
            """.utf8)
        )
        precondition(newStatus.confirmation_policy == approvedPolicy)
        precondition(AccountLifecycleConfirmationPolicy.authorization(for: newStatus) == .approved(approvedPolicy),
                     "The new status payload must decode its exact approved cancellation terms.")

        let newReceipt = try decoder.decode(
            AccountLifecycleDeletionRequest.self,
            from: Data("""
            {
              "request_id":"\(requestID)","status":"confirmed_pending_review",
              "cancellation_deadline_at":"2026-12-09T12:00:00Z",
              "cancellation_policy_version":"deletion-cancel-v1",
              "cancellation_days":30,"can_cancel":true
            }
            """.utf8)
        )
        precondition(newReceipt.cancellationPolicy == approvedPolicy)
        precondition(newReceipt.can_cancel == true)
        precondition(AccountLifecycleConfirmationPolicy.Mode.approved(approvedPolicy).matchesConsent(on: newReceipt),
                     "The new request receipt must preserve the approved version, duration, and deadline.")

        try verifyVersionedConfirmationEncoding(requestID: requestID, policy: approvedPolicy)
    }

    private static func verifyStaffReviewAcknowledgement() throws {
        let requestID = UUID(uuidString: "eeeeeeee-eeee-4eee-8eee-eeeeeeeeeeee")!
        let confirmedAt = "2026-12-11T14:30:00Z"
        let acknowledgedAt = "2026-12-11T15:05:00.123Z"
        let pending: [String: Any] = [
            "request_id": requestID.uuidString,
            "status": "confirmed_pending_review",
            "confirmed_at": confirmedAt,
            "can_cancel": true,
        ]
        func decode(_ request: [String: Any]) throws -> AccountLifecycleDeletionRequest {
            try JSONDecoder().decode(
                AccountLifecycleDeletionRequest.self,
                from: JSONSerialization.data(withJSONObject: request)
            )
        }
        func withAck(_ fields: [String: Any] = [:]) -> [String: Any] {
            var request = pending
            request["staff_review_acknowledged_at"] = acknowledgedAt
            return request.merging(fields) { _, replacement in replacement }
        }

        let oldRequest = try decode(pending)
        precondition(oldRequest.staff_review_acknowledged_at == nil
                     && oldRequest.staffReviewAcknowledgement(parsedBy: parseLifecycleDate) == nil,
                     "An older backend response without the optional field must remain usable.")
        let explicitNull = try decode(withAck(["staff_review_acknowledged_at": NSNull()]))
        precondition(explicitNull.staffReviewAcknowledgement(parsedBy: parseLifecycleDate) == nil,
                     "An explicit null means staff has not acknowledged the request.")

        let statusPayload: [String: Any] = [
            "request": withAck(),
            "deletion_execution_enabled": false,
            "review_required": true,
            "policy_approved": false,
            "outstanding_checks": [["gate": "deletion_cancellation_duration", "label": "Duration pending"]],
        ]
        let acknowledgedStatus = try JSONDecoder().decode(
            AccountLifecycleStatus.self, from: JSONSerialization.data(withJSONObject: statusPayload)
        )
        guard let acknowledgedRequest = acknowledgedStatus.request,
              let expectedAcknowledgement = parseLifecycleDate(acknowledgedAt),
              let expectedConfirmation = parseLifecycleDate(confirmedAt) else {
            preconditionFailure("Staff acknowledgement fixture is invalid.")
        }
        precondition(acknowledgedRequest.id == requestID
                     && acknowledgedRequest.staffReviewAcknowledgement(parsedBy: parseLifecycleDate) == expectedAcknowledgement,
                     "Use the acknowledgement timestamp of the current confirmed deletion request.")
        precondition(acknowledgedRequest.can_cancel == true && acknowledgedRequest.cancellation_deadline_at == nil
                     && acknowledgedRequest.scheduled_at == nil && acknowledgedRequest.deletion_started_at == nil,
                     "Reading the request does not set a deadline or schedule, and the request stays cancellable.")
        precondition(acknowledgedStatus.review_required && acknowledgedStatus.durationDecisionPending
                     && !acknowledgedStatus.deletion_execution_enabled && !acknowledgedStatus.policy_approved,
                     "Acknowledging receipt does not clear the deletion policy or execution gates.")
        precondition(AccountLifecycleConfirmationPolicy.authorization(for: acknowledgedStatus) == nil,
                     "An already confirmed request cannot be confirmed a second time.")

        let simultaneous = try decode(withAck(["staff_review_acknowledged_at": confirmedAt]))
        precondition(simultaneous.staffReviewAcknowledgement(parsedBy: parseLifecycleDate) == expectedConfirmation,
                     "An acknowledgement can share the confirmation timestamp.")

        for fields in [
            ["confirmed_at": "invalid-confirmation"],
            ["staff_review_acknowledged_at": "invalid-acknowledgement"],
            ["staff_review_acknowledged_at": "2026-12-11T14:29:59Z"],
            ["cancellation_deadline_at": "2027-01-11T14:30:00Z"],
            ["cancellation_deadline_at": "invalid-deadline"],
            ["status": "requested"],
            ["status": "scheduled"],
            ["status": "processing"],
            ["status": "completed"],
            ["status": "cancelled"],
            ["status": "future_status"],
        ] {
            let request = try decode(withAck(fields))
            precondition(request.staffReviewAcknowledgement(parsedBy: parseLifecycleDate) == nil,
                         "Out-of-order, malformed, or inapplicable acknowledgement must stay hidden: \(fields)")
        }
        var missingConfirmation = withAck()
        missingConfirmation.removeValue(forKey: "confirmed_at")
        let unconfirmed = try decode(missingConfirmation)
        precondition(unconfirmed.staffReviewAcknowledgement(parsedBy: parseLifecycleDate) == nil)
    }

    private static func lifecyclePreflight(
        ownedWorkspaces: Int = 0,
        activeDeals: Int = 0,
        eligible: Bool = true
    ) -> AccountLifecyclePreflight {
        AccountLifecyclePreflight(
            workspace_ownership_transfer_count: ownedWorkspaces,
            active_deal_count: activeDeals,
            unresolved_payment_count: 0,
            open_safety_case_count: 0,
            connected_social_account_count: 0,
            unresolved_support_ticket_count: 0,
            open_wallet_withdrawal_count: 0,
            eligible: eligible
        )
    }

    private static func verifyBrandOwnedWorkspaceDecoding(firstID: UUID, secondID: UUID) throws {
        let response = Data("""
        [
            {"id":"\(firstID)","profile":{"display_name":"  QA Brand  "},"owner":[{"user_id":"\(secondID)"}]},
            {"id":"\(secondID)","profile":null,"owner":[{"user_id":"\(secondID)"}]}
        ]
        """.utf8)
        let workspaces = try JSONDecoder().decode([BrandOwnedWorkspace].self, from: response)
        precondition(workspaces.map(\.id) == [firstID, secondID])
        precondition(workspaces.map(\.displayName) == ["QA Brand", "Brand workspace \(secondID.uuidString.prefix(8))"])
    }

    private static func lifecycleRequest(
        requestID: UUID,
        status: AccountLifecycleDeletionRequestStatus,
        deadline: String? = nil,
        policyVersion: String? = nil,
        cancellationDays: Int? = nil,
        canCancel: Bool? = nil
    ) -> AccountLifecycleDeletionRequest {
        AccountLifecycleDeletionRequest(
            request_id: requestID,
            status: status,
            requested_at: nil,
            confirmed_at: nil,
            staff_review_acknowledged_at: nil,
            scheduled_at: nil,
            cancellation_deadline_at: deadline,
            cancellation_policy_version: policyVersion,
            cancellation_days: cancellationDays,
            can_cancel: canCancel,
            deletion_started_at: nil,
            completed_at: nil,
            cancelled_at: nil
        )
    }

    private static func lifecycleStatus(
        requestID: UUID,
        requestStatus: AccountLifecycleDeletionRequestStatus = .requested,
        requestDeadline: String? = nil,
        requestPolicyVersion: String? = nil,
        requestCancellationDays: Int? = nil,
        executionEnabled: Bool = false,
        reviewRequired: Bool = false,
        policyApproved: Bool = false,
        durationGatePending: Bool = false,
        confirmationPolicy: AccountLifecycleCancellationPolicy? = nil,
        preflight: AccountLifecyclePreflight? = nil
    ) -> AccountLifecycleStatus {
        AccountLifecycleStatus(
            request: lifecycleRequest(
                requestID: requestID,
                status: requestStatus,
                deadline: requestDeadline,
                policyVersion: requestPolicyVersion,
                cancellationDays: requestCancellationDays
            ),
            deletion_execution_enabled: executionEnabled,
            review_required: reviewRequired,
            policy_approved: policyApproved,
            outstanding_checks: durationGatePending
                ? [AccountLifecyclePolicyCheck(gate: "deletion_cancellation_duration", label: "Duration pending")]
                : [],
            preflight: preflight,
            confirmation_policy: confirmationPolicy
        )
    }

    private static func verifyVersionedConfirmationEncoding(requestID: UUID, policy: AccountLifecycleCancellationPolicy) throws {
        let params = AccountLifecyclePolicyConfirmationParameters(
            p_request_id: requestID,
            p_confirmation: "DELETE MY COSIGN ACCOUNT",
            p_expected_policy_version: policy.policy_version,
            p_expected_cancellation_days: policy.cancellation_days
        )
        let data = try JSONEncoder().encode(params)
        let object = try JSONSerialization.jsonObject(with: data) as! [String: Any]
        precondition(Set(object.keys) == Set([
            "p_request_id", "p_confirmation", "p_expected_policy_version", "p_expected_cancellation_days"
        ]))
        precondition(UUID(uuidString: object["p_request_id"] as! String) == requestID)
        precondition(object["p_confirmation"] as? String == "DELETE MY COSIGN ACCOUNT")
        precondition(object["p_expected_policy_version"] as? String == policy.policy_version)
        precondition(object["p_expected_cancellation_days"] as? Int == policy.cancellation_days)
    }

    private static func verifyRequestIDRetryLifecycle(firstUser: UUID, secondUser: UUID) throws {
        let deletionID = try AccountLifecycleRequestAttemptStore.loadOrCreate(
            ownerID: firstUser, kind: .deletion
        )
        var attemptIDs: [(UUID, AccountLifecycleRequestKind, UUID)] = [
            (firstUser, .deletion, deletionID)
        ]
        defer {
            for (ownerID, kind, requestID) in attemptIDs {
                _ = try? AccountLifecycleRequestAttemptStore.clear(
                    ownerID: ownerID, kind: kind, ifMatching: requestID
                )
            }
        }

        let retriedDeletionID = try AccountLifecycleRequestAttemptStore.loadOrCreate(
            ownerID: firstUser, kind: .deletion
        )
        precondition(retriedDeletionID == deletionID,
                     "An ambiguous deletion retry must reuse its original request ID.")

        let exportID = try AccountLifecycleRequestAttemptStore.loadOrCreate(
            ownerID: firstUser, kind: .export
        )
        attemptIDs.append((firstUser, .export, exportID))
        precondition(exportID != deletionID,
                     "Export and deletion operations must not share request IDs.")
        let otherOwnerID = try AccountLifecycleRequestAttemptStore.loadOrCreate(
            ownerID: secondUser, kind: .deletion
        )
        attemptIDs.append((secondUser, .deletion, otherOwnerID))
        precondition(otherOwnerID != deletionID,
                     "Pending request IDs must be scoped to the signed-in owner.")

        let staleClear = try AccountLifecycleRequestAttemptStore.clear(
            ownerID: firstUser, kind: .deletion, ifMatching: UUID()
        )
        precondition(!staleClear, "A stale completion must not clear a newer pending attempt.")
        let pendingDeletionID = try AccountLifecycleRequestAttemptStore.loadOrCreate(
            ownerID: firstUser, kind: .deletion
        )
        precondition(pendingDeletionID == deletionID)

        let cleared = try AccountLifecycleRequestAttemptStore.clear(
            ownerID: firstUser, kind: .deletion, ifMatching: deletionID
        )
        precondition(cleared)
        let nextDeletionID = try AccountLifecycleRequestAttemptStore.loadOrCreate(
            ownerID: firstUser, kind: .deletion
        )
        attemptIDs.append((firstUser, .deletion, nextDeletionID))
        precondition(nextDeletionID != deletionID,
                     "A confirmed attempt should be replaced before a later request.")

        try AccountLifecycleRequestAttemptStore.saveCancellation(ownerID: firstUser, requestID: deletionID)
        attemptIDs.append((firstUser, .deletionCancellation, deletionID))
        let savedCancellation = try AccountLifecycleRequestAttemptStore.load(
            ownerID: firstUser, kind: .deletionCancellation
        )
        precondition(savedCancellation == deletionID)
        let otherOwnerCancellation = try AccountLifecycleRequestAttemptStore.load(
            ownerID: secondUser, kind: .deletionCancellation
        )
        precondition(otherOwnerCancellation == nil)
        try AccountLifecycleRequestAttemptStore.saveCancellation(ownerID: firstUser, requestID: nextDeletionID)
        attemptIDs.append((firstUser, .deletionCancellation, nextDeletionID))
        let clearedNewCancellation = try AccountLifecycleRequestAttemptStore.clear(
            ownerID: firstUser, kind: .deletionCancellation, ifMatching: deletionID
        )
        precondition(!clearedNewCancellation)
        let newCancellation = try AccountLifecycleRequestAttemptStore.load(
            ownerID: firstUser, kind: .deletionCancellation
        )
        precondition(newCancellation == nextDeletionID)
    }

    private static func verifyExportFileLifecycle() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("cosign-account-export-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let requestID = UUID(uuidString: "cccccccc-cccc-4ccc-8ccc-cccccccccccc")!
        let content = Data("{\"account\":{\"id\":\"owner\"}}".utf8)
        let file = try AccountDataExportFileStore.write(
            content,
            fileID: requestID,
            temporaryDirectory: directory
        )
        precondition(file.lastPathComponent == "Cosign account data-\(requestID.uuidString.lowercased()).json")
        let writtenContent = try Data(contentsOf: file)
        precondition(writtenContent == content)

        let formerOwner = UUID()
        let replacementOwner = UUID()
        let formerCredential = Data([1])
        let replacementCredential = Data([2])
        let former = AccountDataPreparedExport(fileURL: file, ownerID: formerOwner, email: "brand@example.test")
        let formerShare = AccountDataExportShare(
            id: UUID(), export: former, generation: 4, verifiedCredential: formerCredential
        )
        let laterFile = try AccountDataExportFileStore.write(content, fileID: UUID(), temporaryDirectory: directory)
        let later = AccountDataPreparedExport(fileURL: laterFile, ownerID: replacementOwner, email: "creator@example.test")
        let laterShare = AccountDataExportShare(
            id: UUID(), export: later, generation: 6, verifiedCredential: replacementCredential
        )
        precondition(formerShare.mayProvideFile(current: formerShare, generation: 4,
            activeOwnerID: formerOwner, activeEmail: " BRAND@example.test ", credential: formerCredential))
        precondition(!formerShare.mayProvideFile(current: formerShare, generation: 4,
            activeOwnerID: replacementOwner, activeEmail: "creator@example.test", credential: replacementCredential),
            "A session replacement before the auth observer runs must prevent UIKit from receiving the file.")
        precondition(!formerShare.mayProvideFile(current: formerShare, generation: 4,
            activeOwnerID: formerOwner, activeEmail: "brand@example.test", credential: replacementCredential),
            "A delayed verification belongs to the original credential even when the owner ID is unchanged.")
        precondition(!formerShare.mayProvideFile(current: formerShare, generation: 4,
            activeOwnerID: nil, activeEmail: nil, credential: nil))
        precondition(!formerShare.mayProvideFile(current: formerShare, generation: 4,
            activeOwnerID: formerOwner, activeEmail: "changed@example.test", credential: formerCredential))
        precondition(formerShare.mayFinish(prepared: former, current: nil, generation: 4),
            "A swipe dismissal may clear the current file after SwiftUI clears its presentation binding.")
        precondition(!formerShare.mayFinish(prepared: former, current: nil, generation: 5),
            "An old dismissal cannot remove a file reserved by a new verification attempt.")
        precondition(!formerShare.mayFinish(prepared: later, current: laterShare, generation: 6),
            "A delayed completion cannot clear another account’s export.")
        precondition(AccountDataExportFileStore.remove(file, temporaryDirectory: directory))
        precondition(!FileManager.default.fileExists(atPath: file.path))
        precondition(FileManager.default.fileExists(atPath: laterFile.path),
            "The exact old presentation can clean up its own temporary file independently of the new one.")
        precondition(AccountDataExportFileStore.remove(laterFile, temporaryDirectory: directory))
        precondition(!AccountDataExportFileStore.remove(nil, temporaryDirectory: directory))

        let unrelated = directory.appendingPathComponent("unrelated.json")
        try Data("keep".utf8).write(to: unrelated)
        precondition(!AccountDataExportFileStore.remove(unrelated, temporaryDirectory: directory))
        precondition(FileManager.default.fileExists(atPath: unrelated.path))

        let outside = directory.deletingLastPathComponent()
            .appendingPathComponent("Cosign account data-\(UUID().uuidString).json")
        try Data("keep".utf8).write(to: outside)
        defer { try? FileManager.default.removeItem(at: outside) }
        precondition(!AccountDataExportFileStore.remove(outside, temporaryDirectory: directory))
        precondition(FileManager.default.fileExists(atPath: outside.path))

        let stale = try AccountDataExportFileStore.write(
            content,
            fileID: UUID(uuidString: "dddddddd-dddd-4ddd-8ddd-dddddddddddd")!,
            temporaryDirectory: directory
        )
        try FileManager.default.setAttributes(
            [.modificationDate: Date(timeIntervalSince1970: 1)],
            ofItemAtPath: stale.path
        )
        let active = try AccountDataExportFileStore.write(
            content,
            fileID: UUID(uuidString: "eeeeeeee-eeee-4eee-8eee-eeeeeeeeeeee")!,
            temporaryDirectory: directory
        )
        try FileManager.default.setAttributes(
            [.modificationDate: Date(timeIntervalSince1970: 1)],
            ofItemAtPath: active.path
        )
        let recent = try AccountDataExportFileStore.write(
            content,
            fileID: UUID(uuidString: "ffffffff-ffff-4fff-8fff-ffffffffffff")!,
            temporaryDirectory: directory
        )
        let malformed = directory.appendingPathComponent("cosign-account-export-not-a-uuid.json")
        try Data("keep".utf8).write(to: malformed)
        let matchingDirectory = directory.appendingPathComponent(
            "cosign-account-export-11111111-1111-4111-8111-111111111111.json",
            isDirectory: true
        )
        try FileManager.default.createDirectory(at: matchingDirectory, withIntermediateDirectories: false)

        let removedCount = AccountDataExportFileStore.removeExpiredExports(
            olderThan: Date(timeIntervalSince1970: 100),
            keeping: active,
            temporaryDirectory: directory
        )
        precondition(removedCount == 1, "The sweep should remove only stale, managed export files.")
        precondition(!FileManager.default.fileExists(atPath: stale.path))
        precondition(FileManager.default.fileExists(atPath: active.path), "The current share file must be preserved.")
        precondition(FileManager.default.fileExists(atPath: recent.path), "Recent exports must remain available.")
        precondition(FileManager.default.fileExists(atPath: malformed.path), "Malformed app-prefixed files are not owned exports.")
        precondition(FileManager.default.fileExists(atPath: matchingDirectory.path), "Directories are not export files.")
        precondition(!AccountDataExportFileStore.remove(malformed, temporaryDirectory: directory))
    }
}
