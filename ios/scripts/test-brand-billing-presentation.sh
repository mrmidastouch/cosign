#!/bin/sh
set -eu

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
source="$repo_root/ios/Cosign/Sources/BrandBillingView.swift"
profile="$repo_root/ios/Cosign/Sources/ProfileEditorView.swift"
contracts="$repo_root/ios/Cosign/Sources/BrandContractsView.swift"
host_policy="$repo_root/ios/Cosign/Sources/SupabaseBackendHostPolicy.swift"
migration="$repo_root/supabase/migrations/20261017000400_deal_payment_obligations.sql"
swift_compiler=$(xcrun --find swiftc)
test_dir=$(mktemp -d "${TMPDIR:-/tmp}/cosign-brand-billing.XXXXXX")
trap 'rm -rf "$test_dir"' EXIT HUP INT TERM
"$swift_compiler" -parse "$source" "$profile" "$contracts"

python3 - "$source" "$migration" "$test_dir/BillingPolicy.swift" "$profile" "$contracts" <<'PY'
from pathlib import Path
import sys

source = Path(sys.argv[1]).read_text()
migration = Path(sys.argv[2]).read_text()
profile = Path(sys.argv[4]).read_text()
contracts = Path(sys.argv[5]).read_text()

def block(marker: str, text: str = source) -> str:
    start = text.index(marker)
    opening = text.index("{", start)
    depth = 0
    for index in range(opening, len(text)):
        if text[index] == "{":
            depth += 1
        elif text[index] == "}":
            depth -= 1
            if depth == 0:
                return text[start:index + 1]
    raise AssertionError(f"Unclosed Swift block: {marker}")

entry = block("var body: some View")
body = block("private var billingContent")
overview = block("private var billingOverview")
support = block("@ViewBuilder private var contactSupportAction")
row = block("private func billingRecordRow(")
verification = block("private var businessVerificationSection")
verification_button = block("private var shouldOfferBusinessVerification")
verification_start = block("private func startBusinessVerification(requestID:")
status_heading = block("private func billingStatusHeading(")
status_capsule = block("private func statusCapsule(")
service = Path(sys.argv[1]).with_name("DealPaymentsService.swift").read_text()

assert 'case .billingPreview where BrandBillingAvailability.previewReady,' in entry
assert '.paymentRecords where CosignBackend.brandBillingRecordsEnabled,' in entry
assert '.verificationStatus where BrandBillingAvailability.verificationStatusReady:' in entry
assert '.verificationPreview where BrandBillingAvailability.previewReady,' in entry
assert 'billingContent' in entry and 'ContentUnavailableView(' in entry
assert '.task' not in entry
preview_content, records_and_status = block('switch surface {', body).split('case .paymentRecords:', 1)
records_content, status_content = records_and_status.split('case .verificationStatus, .verificationPreview:', 1)
assert 'billingOverview' in preview_content
assert [line.strip() for line in records_content.splitlines() if line.strip()] == [
    'businessVerificationSection', 'obligationSummarySection.padding(.top, 16)',
]
assert 'businessVerificationSection' in status_content
assert 'billingOverview' not in status_content and 'loadObligationSummary' not in status_content
assert 'CosignBackend.deskEnabled(previewFlag: "COSIGN_ENABLE_BRAND_DESK_PREVIEW")' in block('static var verificationStatusReady:')
scope = block('private var billingScope:')
assert 'guard isVisible, let expectedOwnerID, expectedOwnerID == observedOwnerID' in scope
assert 'CosignBackend.client.auth.currentSession?.user.id) == expectedOwnerID' in scope
assert 'BrandBillingScope(workspaceID: workspaceID, ownerID: expectedOwnerID)' in scope
assert 'scenePhase == .active ? billingScope : nil' in block('private var foregroundScope:')
assert 'guard let scope = billingScope' in block('private func visibleState(')
assert 'loadedScope == scope' in block('private func visibleState(')
owner_watch = block('private func watchBillingOwner()')
assert 'guard session?.user.id != observedOwnerID else { continue }' in owner_watch
assert owner_watch.index('resetBillingStatus()') < owner_watch.index('observedOwnerID = session?.user.id')
reset = block('private func resetBillingStatus()')
for value in ('loadedScope', 'obligationSummary', 'businessVerification', 'summaryReadID', 'verificationReadID', 'verificationStartID'):
    assert f'{value} = nil' in reset

brand_profile = block('struct BrandProfileEditorView: View {', profile)
profile_link = block('if BrandBillingAvailability.verificationStatusReady, let actorUserID {', brand_profile)
assert 'let surface = BrandBillingAvailability.billingSurface ?? .verificationStatus' in profile_link
assert profile_link.index('guard profileEditorActiveOwnerID() == actorUserID') < profile_link.index('billingScope = BrandBillingScope(')
assert 'billingScope = BrandBillingScope(workspaceID: workspaceID, ownerID: actorUserID)' in profile_link
profile_sheet = block('.sheet(item: $billingScope)', profile_link)
assert 'if scope.workspaceID == workspaceID, scope.ownerID == actorUserID' in profile_sheet
assert 'workspaceID: scope.workspaceID, expectedOwnerID: scope.ownerID' in profile_sheet
assert 'surface: surface' in profile_sheet
assert 'billingScope = nil' in block('.onChange(of: workspaceID)', brand_profile)
assert 'billingScope = nil' in block('private func discardStaleProfileContext(', brand_profile)
assert 'discardStaleProfileContext(' in block('private func watchAuthChanges()', brand_profile)

contracts_library = block('private var contractLibrary: some View', contracts)
assert 'let billingSurface = BrandBillingAvailability.billingSurface' in contracts_library
contracts_billing = block('if let billingSurface, let contractAuthOwnerID {', contracts_library)
assert contracts_billing.index('guard brandContractsActiveOwnerID() == contractAuthOwnerID') < contracts_billing.index('billingScope = BrandBillingScope(')
assert 'billingScope = BrandBillingScope(workspaceID: workspaceID, ownerID: contractAuthOwnerID)' in contracts_billing
contracts_sheet = block('.sheet(item: $billingScope)', contracts_billing)
assert 'if scope.workspaceID == workspaceID, scope.ownerID == contractAuthOwnerID' in contracts_sheet
assert 'workspaceID: scope.workspaceID, expectedOwnerID: scope.ownerID, surface: billingSurface' in contracts_sheet
assert 'billingScope = nil' in block('private func clearPrivateContracts()', contracts)

assert 'businessVerificationSection' in overview
assert 'title: "Live payments"' in overview
assert 'status: "Off"' in overview
assert 'Live card charges, transfers, and payouts remain disabled until acceptance and the Owner’s release call.' in overview
assert 'title: "Staging test checkout"' in overview
assert 'status: stagingTestCheckoutEnabled ? "Available in Staging" : "Off for this build"' in overview
assert 'Stripe Test checkout is available only from an eligible signed deal after required verification.' in source
assert 'Live payments remain off.' in source
assert 'title: "Deal records"' in overview
assert 'status: "Per deal"' in overview
assert 'title: "Plans"' in overview
assert 'status: "Not offered"' in overview
assert 'Cosign does not offer subscription plans.' in overview
assert 'title: "Payment records"' in overview or 'Text("Payment records")' in overview
assert 'Text("Workspace obligations")' in source
assert 'This overview is read-only. Live payment collection and payouts remain off.' in source
assert 'status: "Checking"' in verification
assert 'status: "Unavailable"' in verification
assert 'The verification status couldn’t be confirmed. Brand payments remain unavailable.' in verification
assert verification.count('The verification status couldn’t be confirmed. Brand payments remain unavailable.') == 1
assert 'Button("Retry status check")' in verification
assert '.frame(minHeight: 44, alignment: .leading)' in verification
assert '.accessibilityIdentifier("billing.business-verification.retry")' in verification
assert 'if usesAccessibilityLayout' in status_heading and \
       'VStack(alignment: .leading, spacing: 7)' in status_heading and \
       'HStack(spacing: 10)' in status_heading, \
       "Stack status headings only at accessibility sizes and retain the compact standard row."
assert '.fixedSize(horizontal: !dynamicTypeSize.isAccessibilitySize, vertical: true)' in status_capsule, \
       "Allow long status badges to wrap at accessibility sizes while preserving standard-size intrinsic width."
obligation_retry = block("private var obligationRetryButton")
assert 'Button("Retry")' in obligation_retry and \
       'minWidth: 44' in obligation_retry and 'minHeight: 44' in obligation_retry and \
       'dynamicTypeSize.isAccessibilitySize ? .infinity : nil' in obligation_retry and \
       '.contentShape(Rectangle())' in obligation_retry, \
       "Workspace-obligation Retry must have a tappable 44pt target in both compact and accessibility layouts."
for status in ["verified", "pending", "action_required", "under_review", "rejected"]:
    assert f'case "{status}":' in verification
assert 'if shouldOfferBusinessVerification {' in verification
assert 'billing.business-verification.start' in verification
assert 'startingBusinessVerification' in verification
assert 'surface.supportsSandboxIntake' in verification_button
assert 'surface.supportsLiveIntake' in verification_button
assert 'DealPaymentsService.brandBusinessVerificationPreviewEnabled' in verification_button
assert 'DealPaymentsService.brandBusinessVerificationLiveEnabled' in verification_button
assert 'scope.sessionID == nil ? sandboxAvailable : liveAvailable' in verification_button
assert 'let scope = foregroundScope, loadedScope == scope' in verification_button
assert 'businessVerification?.can_start == true' in verification_button
assert 'DealPaymentsService.startBrandBusinessVerification(' in verification_start
assert verification_start.index('shouldOfferBusinessVerification') < verification_start.index('DealPaymentsService.startBrandBusinessVerification(')
assert verification_start.index('BrandBusinessVerificationAttemptStore.loadOrCreate(for: scope)') < \
       verification_start.index('DealPaymentsService.startBrandBusinessVerification(')
assert verification_start.index('guard acceptsVerificationStart(requestID, scope: scope), foregroundScope == scope') < \
       verification_start.index('BrandBusinessVerificationAttemptStore.complete(providerRequestID, for: scope)') < \
       verification_start.index('openURL(hostedURL)')
assert verification_start.count('DealPaymentsService.startBrandBusinessVerification(') == 1
assert 'workspaceID: scope.workspaceID,\n                expectedOwnerID: scope.ownerID,\n                requestID: providerRequestID' in verification_start
terminal_retry = verification_start[verification_start.index('case .businessVerificationRejected, .businessVerificationAttemptSuperseded,'):]
assert '.businessVerificationRestartRequired:' in terminal_retry
assert terminal_retry.index('BrandBusinessVerificationAttemptStore.complete(providerRequestID, for: scope)') < \
       terminal_retry.index('await loadBusinessVerificationStatus(scope: scope)')
assert 'BrandBusinessVerificationAttemptStore.complete(' not in terminal_retry[terminal_retry.index('default:'):]
start_rpc = block('static func startBrandBusinessVerification(', service)
assert start_rpc.index('ownerRequestContext(expectedOwnerID: expectedOwnerID)') < \
       start_rpc.index('try Task.checkCancellation()') < start_rpc.index('workspace_id: workspaceID,\n                        request_id: requestID')
assert start_rpc.index('try await verifyOwner(context, expectedOwnerID: expectedOwnerID)') < \
       start_rpc.index('guard receipt.isValid')
for code in ['verification_attempt_rejected', 'verification_attempt_superseded', 'verification_attempt_restart_required']:
    assert f'case "{code}" where status == 409:' in start_rpc
assert 'continuation.resume(returning: accepted)' in verification_start
assert 'businessVerification = ' not in verification_start, "The handoff itself cannot establish provider status."
assert 'businessVerificationNotConfigured' in verification_start
assert 'businessVerificationUnavailable' in verification_start
assert '.task(id: foregroundScope)' in body and '.task(id: pendingReviewScope)' in body
assert '.task(id: verificationStartID)' in body and '.onDisappear {' in body
verification_read = block('private func loadBusinessVerificationStatus(scope:')
assert '!Task.isCancelled, foregroundScope == scope, loadedScope == scope' in verification_read
assert verification_read.count('activeRequestID: verificationReadID') == 2
assert verification_read.index('activeRequestID: verificationReadID') < verification_read.index('businessVerification = status')
assert 'workspaceID: scope.workspaceID,\n                expectedOwnerID: scope.ownerID' in verification_read
status_dispatch = block('if surface.verificationOnly', block('private func reloadBillingStatus(scope:'))
assert 'await loadBusinessVerificationStatus(scope: scope)' in status_dispatch and 'return' in status_dispatch
for mutation in ('loadObligationSummary(', 'startBusinessVerification(', 'prepareStripeTestPaymentIntent(', 'collectStripeTestPayment('):
    assert mutation not in status_dispatch, f'The verification-only surface cannot dispatch {mutation}'
status_rpc = block('static func brandBusinessVerificationStatus(', service)
assert 'ownerRequestContext(expectedOwnerID: expectedOwnerID)' in status_rpc
assert '.rpc(mode.statusRPC' in status_rpc and 'p_workspace_id: workspaceID' in status_rpc
assert 'mode.acceptsProvider(result.provider_code)' in status_rpc
assert status_rpc.count('requireLiveVerificationSession(verificationSession') == 3
assert 'verifyOwner(context, expectedOwnerID: expectedOwnerID)' in status_rpc
summary_read = block('private func loadObligationSummary(scope:')
assert 'DealPaymentsService.brandPaymentObligationSummary(' in summary_read
assert 'workspaceID: scope.workspaceID,\n                expectedOwnerID: scope.ownerID' in summary_read
assert summary_read.index('activeRequestID: summaryReadID') < summary_read.index('obligationSummary = rows')
poll = block('private func watchPendingReview(scope:')
assert 'guard pendingReviewScope == scope' in poll and 'verificationReadID == nil, verificationStartID == nil' in poll
assert 'await loadBusinessVerificationStatus(scope: scope)' in poll
assert 'billing.business-verification.check-status' in verification and 'Check status' in verification
assert 'COSIGN_ENABLE_BRAND_BUSINESS_VERIFICATION_PREVIEW' in service
assert 'mode == .live ? brandBusinessVerificationLiveEnabled : brandBusinessVerificationPreviewEnabled' in start_rpc
assert 'mode.startFunction' in start_rpc
assert start_rpc.count('requireLiveVerificationSession(verificationSession') == 4
assert 'active.sessionID == sessionID' in block('private static func requireLiveVerificationSession(', service)
assert 'throw DealPaymentsServiceError.businessVerificationUnavailable' in service
assert 'title: "Plans"' in overview
assert 'status: "Not offered"' in overview
assert 'Cosign does not offer subscription plans.' in overview
assert 'Text("Payment options")' in overview
assert 'Open a deal’s Payment section to review its signed obligation and payment history. Older transfer reports remain unverified.' in overview
assert 'Text("Payment records")' in overview
for title, identifier, phrase in [
    ("Signed obligation", "billing.payment.obligation", "Each signed contract sets a supported flat fee or installment schedule."),
    ("Historical transfer reports", "billing.payment.brand-report", "Older reports are kept for the deal record. They don’t confirm receipt and can’t be newly submitted."),
    ("Payment history", "billing.payment.history", "Creator and Brand workspace owner can view event labels and timestamps"),
    ("Provider-confirmed receipt", "billing.payment.verified-receipt", "payment provider must confirm that the Creator received the funds"),
]:
    assert f'title: "{title}"' in overview
    assert f'identifier: "{identifier}"' in overview
    assert phrase in overview
assert "Commission terms may be recorded in the agreement, but Cosign doesn’t calculate or pay commissions." in overview
resolver_start = migration.index("create function cosign_private.resolve_supported_deal_payment_terms")
resolver_end = migration.index("\n$$;", resolver_start) + len("\n$$;")
resolver = migration[resolver_start:resolver_end]
assert "payment_schedule" in resolver and "on_completion" in resolver
assert "commission_terms" in resolver and "flat_pay_minor" in resolver
assert "unsupported_contract_payment_terms" in migration
assert 'accessibilityElement(children: .combine)' in row
assert '.accessibilityIdentifier(identifier)' in row
assert 'sectionDivider' in overview
assert '.accessibilityLabel(surface.verificationOnly ? "Close business verification" : "Close billing")' in source
assert 'billingGlassCard' not in source, "Billing status should not be enclosed in another dashboard card"
assert 'SupportTicketsView(appearance: .system)' in body
assert 'Button { supportPresented = true }' in support
assert 'SupportTicketsView(appearance: .system)' in source
assert 'SupportTicketsAvailability.supportEmailURL' not in support
assert 'mailto:' not in support
assert 'Connect payment' not in source
assert 'Add payment method' not in source
assert 'Set up payment provider' not in source
assert 'It can’t charge a live card or move live funds.' in source
assert 'NumberFormatter' not in overview, "Billing options must not imply account-specific balances"
minor_formatter = block("private func formatMinorAmount")
assert 'NumberFormatter' in minor_formatter
assert 'formatter.currencyCode = currencyCode' in minor_formatter
assert 'row.awaiting_receipt_amount_minor,\n                    currencyCode: row.currency_code' in source
obligation_row = block("private func obligationSummaryRow(")
amount_line = block("private func obligationAmountLine(")
assert 'obligationAmountLine(\n                "Awaiting receipt"' in obligation_row
assert 'if row.returned_count > 0' in obligation_row and \
       '"Returned to Brand · \\(row.returned_count)"' in obligation_row
assert 'if dynamicTypeSize.isAccessibilitySize' in amount_line and \
       'VStack(alignment: .leading, spacing: 3)' in amount_line and \
       'HStack(alignment: .firstTextBaseline, spacing: 12)' in amount_line
assert amount_line.count('.fixedSize(horizontal: false, vertical: true)') == 2
assert 'Spacer(minLength: 8)' in amount_line
print("Brand Billing provider-neutral status and accessibility checks passed.")

Path(sys.argv[3]).write_text("import Foundation\n\n" + "\n\n".join([
    block("enum BrandBillingAvailability"),
    block("enum BrandBillingSurface"),
    block("struct BrandBillingScope"),
    block("enum BrandBusinessVerificationRefreshPolicy"),
    "@MainActor private " + block("enum BrandBusinessVerificationAttemptStore"),
    block("struct BrandBusinessVerificationStartReceipt", service),
    "enum DealPaymentsService {\n"
    + block('static var brandBusinessVerificationPreviewEnabled:', service) + "\n"
    + block('static var brandBusinessVerificationLiveEnabled:', service) + "\n}",
    "@MainActor private final class BillingReloadHarness {\n"
    + block('private func reloadBillingStatus(scope:').replace('private func ', 'func ', 1) + "\n"
    + block('private var shouldOfferBusinessVerification:').replace('private var ', 'var ', 1) + "\n",
]) + "\n")
PY

cat >> "$test_dir/BillingPolicy.swift" <<'SWIFT'

    enum LoadState: Equatable { case loading, ready }
    var surface: BrandBillingSurface
    var loadedScope: BrandBillingScope?
    var foregroundScope: BrandBillingScope?
    var businessVerificationState = LoadState.ready
    var businessVerification: (status: String, can_start: Bool)? = ("pending", true)
    var summaryReads: [BrandBillingScope] = []
    var statusReads: [BrandBillingScope] = []
    var resets = 0

    init(surface: BrandBillingSurface, foregroundScope: BrandBillingScope, loadedScope: BrandBillingScope) {
        self.surface = surface
        self.foregroundScope = foregroundScope
        self.loadedScope = loadedScope
    }

    private func resetBillingStatus() { resets += 1 }
    private func loadObligationSummary(scope: BrandBillingScope) async { summaryReads.append(scope) }
    private func loadBusinessVerificationStatus(scope: BrandBillingScope) async { statusReads.append(scope) }
}

private struct Bundle {
    static let main = Bundle()
    static var info: [String: Any] = [:]
    var infoDictionary: [String: Any]? { Self.info }
    func object(forInfoDictionaryKey key: String) -> Any? { Self.info[key] }
}

private enum CosignBackend {
    static var backendConfigured = true
    static var isProduction: Bool { Bundle.info["COSIGN_BACKEND_ENVIRONMENT"] as? String == "production" }
    static var brandBillingRecordsEnabled: Bool {
        NativeBrandBillingRecords.isEnabled(info: Bundle.info, backendConfigured: backendConfigured)
    }
    static func deskEnabled(previewFlag: String) -> Bool {
        NativeWorkspaceAvailability.deskEnabled(
            previewFlag: previewFlag, info: Bundle.info, backendConfigured: backendConfigured
        )
    }
}

private typealias CFDictionary = [String: Any]
private typealias CFTypeRef = Any
private let kSecClass = "class"
private let kSecClassGenericPassword = "generic-password"
private let kSecAttrService = "service"
private let kSecAttrAccount = "account"
private let kSecValueData = "payload"
private let kSecAttrAccessible = "accessible"
private let kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly = "device-only"
private let kSecReturnData = "return-data"
private let kSecMatchLimit = "limit"
private let kSecMatchLimitOne = 1
private let errSecSuccess = 0
private let errSecItemNotFound = -25300
private let errSecDuplicateItem = -25299

@MainActor private enum VerificationKeychainFixture {
    static var items: [String: Data] = [:]
    static var unavailable = false

    static func key(_ query: CFDictionary) -> String {
        (query[kSecAttrService] as! String) + ":" + (query[kSecAttrAccount] as! String)
    }
}

@MainActor private func SecItemAdd(_ item: CFDictionary, _ result: CFTypeRef?) -> Int {
    guard !VerificationKeychainFixture.unavailable else { return -1 }
    let key = VerificationKeychainFixture.key(item)
    guard VerificationKeychainFixture.items[key] == nil else { return errSecDuplicateItem }
    precondition(item[kSecAttrAccessible] as? String == kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly)
    VerificationKeychainFixture.items[key] = item[kSecValueData] as? Data
    return errSecSuccess
}

@MainActor private func SecItemCopyMatching(_ query: CFDictionary, _ result: inout CFTypeRef?) -> Int {
    guard !VerificationKeychainFixture.unavailable else { return -1 }
    result = VerificationKeychainFixture.items[VerificationKeychainFixture.key(query)]
    return result == nil ? errSecItemNotFound : errSecSuccess
}

@MainActor private func SecItemDelete(_ query: CFDictionary) -> Int {
    VerificationKeychainFixture.items.removeValue(forKey: VerificationKeychainFixture.key(query)) == nil
        ? errSecItemNotFound : errSecSuccess
}

@main
enum BillingVerificationChecks {
    @MainActor static func main() async throws {
        let owner = UUID()
        let scope = BrandBillingScope(workspaceID: UUID(), ownerID: owner)
        let oldRead = UUID()
        let currentRead = UUID()
        func accepts(_ read: UUID, in active: BrandBillingScope?, cancelled: Bool = false) -> Bool {
            scope.accepts(requestID: read, activeRequestID: currentRead, activeScope: active, isCancelled: cancelled)
        }
        precondition(accepts(currentRead, in: scope))
        precondition(!accepts(oldRead, in: scope), "A late Pending response cannot replace a newer status.")
        precondition(!accepts(currentRead, in: nil), "A dismissed Billing sheet must ignore an incoming link.")
        precondition(!accepts(currentRead, in: BrandBillingScope(workspaceID: UUID(), ownerID: owner)))
        precondition(!accepts(currentRead, in: BrandBillingScope(workspaceID: scope.workspaceID, ownerID: UUID())))
        precondition(!accepts(currentRead, in: scope, cancelled: true))

        for status in ["not_started", "pending", "action_required", "under_review", "verified", "rejected", "unknown"] {
            let shouldPoll = status == "pending" || status == "under_review"
            let canResume = ["not_started", "pending", "action_required", "rejected"].contains(status)
            precondition(BrandBusinessVerificationRefreshPolicy.shouldPoll(status: status) == shouldPoll)
            precondition(BrandBusinessVerificationRefreshPolicy.canResume(status: status, serverAllowsStart: true) == canResume)
            precondition(!BrandBusinessVerificationRefreshPolicy.canResume(status: status, serverAllowsStart: false))
        }
        print("Brand Billing verification scope and review policy checks passed.")
        try verificationAttempts(scope: scope)
        verificationLinks()
        paymentRecordsAvailability()
        await billingModes(scope: scope)
    }

    @MainActor private static func verificationAttempts(scope: BrandBillingScope) throws {
        let otherOwner = BrandBillingScope(workspaceID: scope.workspaceID, ownerID: UUID())
        let otherWorkspace = BrandBillingScope(workspaceID: UUID(), ownerID: scope.ownerID)
        let pending = try BrandBusinessVerificationAttemptStore.loadOrCreate(for: scope)
        let visibleAgain = try BrandBusinessVerificationAttemptStore.loadOrCreate(for: scope)
        let ownerRequest = try BrandBusinessVerificationAttemptStore.loadOrCreate(for: otherOwner)
        let workspaceRequest = try BrandBusinessVerificationAttemptStore.loadOrCreate(for: otherWorkspace)
        let liveScope = BrandBillingScope(workspaceID: scope.workspaceID, ownerID: scope.ownerID, sessionID: UUID())
        let replacementScope = BrandBillingScope(workspaceID: scope.workspaceID, ownerID: scope.ownerID, sessionID: UUID())
        let liveRequest = try BrandBusinessVerificationAttemptStore.loadOrCreate(for: liveScope)
        let recoveredLiveRequest = try BrandBusinessVerificationAttemptStore.loadOrCreate(for: replacementScope)
        precondition(liveRequest != pending && recoveredLiveRequest == liveRequest)
        precondition(!liveScope.accepts(requestID: liveRequest, activeRequestID: liveRequest,
                                        activeScope: replacementScope, isCancelled: false))
        precondition(pending == visibleAgain)
        precondition(Set([pending, ownerRequest, workspaceRequest]).count == 3)
        let acceptedWithWrongID = try BrandBusinessVerificationAttemptStore.complete(ownerRequest, for: scope)
        let accepted = try BrandBusinessVerificationAttemptStore.complete(pending, for: scope)
        let restart = try BrandBusinessVerificationAttemptStore.loadOrCreate(for: scope)
        let latePreviousReceipt = try BrandBusinessVerificationAttemptStore.complete(pending, for: scope)
        let otherOwnerRetained = try BrandBusinessVerificationAttemptStore.loadOrCreate(for: otherOwner)
        let otherWorkspaceRetained = try BrandBusinessVerificationAttemptStore.loadOrCreate(for: otherWorkspace)
        precondition(!acceptedWithWrongID && accepted && !latePreviousReceipt)
        precondition(restart != pending && otherOwnerRetained == ownerRequest && otherWorkspaceRetained == workspaceRequest)
        VerificationKeychainFixture.unavailable = true
        do {
            _ = try BrandBusinessVerificationAttemptStore.loadOrCreate(for: scope)
            preconditionFailure("An unavailable store must never mint a replacement request ID")
        } catch BrandBusinessVerificationAttemptStore.StorageError.unavailable {}
        VerificationKeychainFixture.unavailable = false
        let retained = try BrandBusinessVerificationAttemptStore.loadOrCreate(for: scope)
        precondition(retained == restart)
        print("Brand verification retries preserve the exact owner/workspace request ID until completion.")
    }

    private static func verificationLinks() {
        for host in ["withpersona.com", "inquiry.withpersona.com"] {
            let link = "https://\(host)/verify?code=synthetic"
            let pending = BrandBusinessVerificationStartReceipt(ok: true, status: "pending", hosted_url: link)
            let resumed = BrandBusinessVerificationStartReceipt(ok: true, status: "resumed", hosted_url: link)
            precondition(pending.isValid && resumed.isValid && pending.hostedURL?.host == host)
        }
        for link in [
            "http://withpersona.com/verify?code=x", "https://withpersona.com.evil.test/verify?code=x",
            "https://test.withpersona.com/verify?code=x", "https://withpersona.com:443/verify?code=x",
            "https://inquiry.withpersona.com:/verify?code=x", "https://user@withpersona.com/verify?code=x",
            "https://withpersona.com/verify?code=x#", "https://inquiry.withpersona.com/%76erify?code=x",
            "https://inquiry.withpersona.com/verify", "https://inquiry.withpersona.com/other?code=x"
        ] {
            let receipt = BrandBusinessVerificationStartReceipt(ok: true, status: "resumed", hosted_url: link)
            precondition(!receipt.isValid && receipt.hostedURL == nil)
        }
        precondition(BrandBusinessVerificationStartReceipt(ok: true, status: "verified", hosted_url: nil).isValid)
        precondition(!BrandBusinessVerificationStartReceipt(ok: true, status: "pending", hosted_url: nil).isValid)
        print("Brand verification accepts both exact Persona hosts and rejects invalid handoff URLs.")
    }

    @MainActor private static func billingModes(scope: BrandBillingScope) async {
        let otherScope = BrandBillingScope(workspaceID: UUID(), ownerID: scope.ownerID)
        let differentActor = BrandBillingScope(workspaceID: scope.workspaceID, ownerID: UUID())
        let environment = "COSIGN_BACKEND_ENVIRONMENT"
        let url = "COSIGN_SUPABASE_URL"
        let workspaces = NativeWorkspaceAvailability.releaseFlag
        let brandDesk = "COSIGN_ENABLE_BRAND_DESK_PREVIEW"
        let billing = "COSIGN_ENABLE_BRAND_BILLING_PREVIEW"
        let start = "COSIGN_ENABLE_BRAND_BUSINESS_VERIFICATION_PREVIEW"
        let liveStart = "COSIGN_ENABLE_BRAND_BUSINESS_VERIFICATION_LIVE"
        Bundle.info = [
            environment: "production", url: "https://\(SupabaseBackendHostPolicy.productionProjectHost)",
            workspaces: "YES", brandDesk: "YES", billing: "YES", start: "YES"
        ]
        precondition(BrandBillingAvailability.verificationStatusReady)
        precondition(!BrandBillingAvailability.previewReady && !DealPaymentsService.brandBusinessVerificationPreviewEnabled)
        let releaseVerification = BillingReloadHarness(surface: .verificationPreview, foregroundScope: scope, loadedScope: scope)
        precondition(!releaseVerification.shouldOfferBusinessVerification)
        let liveScope = BrandBillingScope(workspaceID: scope.workspaceID, ownerID: scope.ownerID, sessionID: UUID())
        let liveVerification = BillingReloadHarness(surface: .verificationStatus, foregroundScope: liveScope, loadedScope: liveScope)
        let liveBilling = BillingReloadHarness(surface: .paymentRecords, foregroundScope: liveScope, loadedScope: liveScope)
        precondition(!DealPaymentsService.brandBusinessVerificationLiveEnabled && !liveVerification.shouldOfferBusinessVerification)
        Bundle.info[liveStart] = "YES"
        precondition(liveVerification.shouldOfferBusinessVerification && liveBilling.shouldOfferBusinessVerification)
        precondition(!releaseVerification.shouldOfferBusinessVerification)
        liveVerification.businessVerification = ("pending", false)
        precondition(!liveVerification.shouldOfferBusinessVerification)
        liveVerification.businessVerification = ("verified", true)
        precondition(!liveVerification.shouldOfferBusinessVerification)
        liveVerification.businessVerification = ("pending", true)
        precondition(BrandBusinessVerificationMode.workspaceMode(info: Bundle.info) == .live)
        precondition(BrandBusinessVerificationMode.live.statusRPC == "get_my_brand_business_verification_live_status")
        precondition(BrandBusinessVerificationMode.live.startFunction == "brand-business-verification-live")
        precondition(!BrandBusinessVerificationMode.live.acceptsProvider("persona"))
        precondition(!BrandBusinessVerificationMode.sandbox.acceptsProvider("persona_production"))
        precondition(BrandBusinessVerificationMode.live.acceptsProvider("persona_production"))
        Bundle.info[url] = "https://\(SupabaseBackendHostPolicy.productionCustomHost)"
        precondition(liveVerification.shouldOfferBusinessVerification)
        Bundle.info[url] = "https://\(SupabaseBackendHostPolicy.productionProjectHost).example.test"
        precondition(!liveVerification.shouldOfferBusinessVerification)
        Bundle.info[url] = "https://\(SupabaseBackendHostPolicy.productionProjectHost)"
        precondition(BrandBillingAvailability.billingSurface == nil)
        Bundle.info[NativeBrandBillingRecords.flag] = "YES"
        precondition(BrandBillingAvailability.billingSurface == .paymentRecords)
        Bundle.info[NativeBrandBillingRecords.flag] = "NO"
        Bundle.info[workspaces] = "NO"
        precondition(!BrandBillingAvailability.verificationStatusReady)
        Bundle.info[workspaces] = "YES"
        Bundle.info[url] = "https://\(SupabaseBackendHostPolicy.stagingProjectHost)"
        precondition(!BrandBillingAvailability.verificationStatusReady)
        precondition(BrandBusinessVerificationMode.workspaceMode(info: Bundle.info) == nil)
        precondition(!DealPaymentsService.brandBusinessVerificationLiveEnabled && !liveVerification.shouldOfferBusinessVerification)
        Bundle.info[url] = "https://\(SupabaseBackendHostPolicy.productionProjectHost)"
        CosignBackend.backendConfigured = false
        precondition(!BrandBillingAvailability.verificationStatusReady)

        Bundle.info[environment] = "staging"
        CosignBackend.backendConfigured = true
        precondition(!DealPaymentsService.brandBusinessVerificationPreviewEnabled)
        precondition(!DealPaymentsService.brandBusinessVerificationLiveEnabled)
        Bundle.info[url] = "https://\(SupabaseBackendHostPolicy.stagingProjectHost)"
        precondition(BrandBillingAvailability.previewReady && DealPaymentsService.brandBusinessVerificationPreviewEnabled)
        let statusOnly = BillingReloadHarness(surface: .verificationStatus, foregroundScope: scope, loadedScope: otherScope)
        await statusOnly.reloadBillingStatus(scope: scope)
        precondition(statusOnly.loadedScope == scope && statusOnly.resets == 1)
        precondition(statusOnly.statusReads == [scope] && statusOnly.summaryReads.isEmpty)
        precondition(!statusOnly.shouldOfferBusinessVerification)
        for staleScope in [otherScope, differentActor] {
            await statusOnly.reloadBillingStatus(scope: staleScope)
        }
        precondition(statusOnly.statusReads == [scope] && statusOnly.summaryReads.isEmpty)

        let checkoutVerification = BillingReloadHarness(surface: .verificationPreview, foregroundScope: scope, loadedScope: otherScope)
        await checkoutVerification.reloadBillingStatus(scope: scope)
        precondition(checkoutVerification.loadedScope == scope && checkoutVerification.resets == 1)
        precondition(checkoutVerification.statusReads == [scope] && checkoutVerification.summaryReads.isEmpty)
        precondition(checkoutVerification.shouldOfferBusinessVerification)
        for staleScope in [otherScope, differentActor] {
            await checkoutVerification.reloadBillingStatus(scope: staleScope)
        }
        precondition(checkoutVerification.statusReads == [scope] && checkoutVerification.summaryReads.isEmpty)
        checkoutVerification.businessVerification = ("pending", false)
        precondition(!checkoutVerification.shouldOfferBusinessVerification, "A Brand member cannot start an owner's verification")
        checkoutVerification.businessVerification = ("verified", true)
        precondition(!checkoutVerification.shouldOfferBusinessVerification, "Server-verified businesses do not start another inquiry")
        checkoutVerification.businessVerification = ("pending", true)

        let preview = BillingReloadHarness(surface: .billingPreview, foregroundScope: scope, loadedScope: scope)
        await preview.reloadBillingStatus(scope: scope)
        precondition(preview.statusReads == [scope] && preview.summaryReads == [scope] && preview.resets == 0)
        precondition(preview.shouldOfferBusinessVerification)
        precondition(BrandBillingAvailability.billingSurface == .billingPreview)
        Bundle.info[NativeBrandBillingRecords.flag] = "YES"
        precondition(BrandBillingAvailability.billingSurface == .paymentRecords)
        let records = BillingReloadHarness(surface: .paymentRecords, foregroundScope: scope, loadedScope: otherScope)
        await records.reloadBillingStatus(scope: scope)
        precondition(records.loadedScope == scope && records.resets == 1)
        precondition(records.statusReads == [scope] && records.summaryReads == [scope])
        precondition(!records.shouldOfferBusinessVerification, "Payment records cannot offer provider intake even on Staging")
        for staleScope in [otherScope, differentActor] {
            await records.reloadBillingStatus(scope: staleScope)
        }
        precondition(records.statusReads == [scope] && records.summaryReads == [scope])
        Bundle.info[start] = "NO"
        precondition(BrandBillingAvailability.previewReady && !preview.shouldOfferBusinessVerification
                     && !checkoutVerification.shouldOfferBusinessVerification)
        Bundle.info[billing] = "NO"
        precondition(!BrandBillingAvailability.previewReady && BrandBillingAvailability.verificationStatusReady)
        precondition(BrandBillingAvailability.billingSurface == .paymentRecords)
        Bundle.info[brandDesk] = "NO"
        precondition(BrandBillingAvailability.billingSurface == nil && !BrandBillingAvailability.verificationStatusReady)
        print("Business verification, payment records, and Staging Billing dispatch and provider-action gates passed.")
    }

    @MainActor private static func paymentRecordsAvailability() {
        let flag = NativeBrandBillingRecords.flag
        let workspace = NativeWorkspaceAvailability.releaseFlag
        let environment = "COSIGN_BACKEND_ENVIRONMENT"
        let endpoint = "COSIGN_SUPABASE_URL"
        let brandDesk = "COSIGN_ENABLE_BRAND_DESK_PREVIEW"
        let billing = "COSIGN_ENABLE_BRAND_BILLING_PREVIEW"
        precondition(flag == "COSIGN_ENABLE_IOS_BRAND_BILLING_RECORDS")
        var info: [String: Any] = [
            environment: "production", workspace: "YES", brandDesk: "YES", billing: "YES",
            endpoint: "https://\(SupabaseBackendHostPolicy.productionProjectHost)"
        ]
        func enabled(_ configured: Bool = true) -> Bool {
            NativeBrandBillingRecords.isEnabled(info: info, backendConfigured: configured)
        }
        precondition(!enabled(), "Preview flags cannot bypass the default-off Production opt-in")
        for off: Any in ["", "NO", "yes", true] {
            info[flag] = off
            precondition(!enabled())
        }
        info[flag] = "YES"
        for host in [SupabaseBackendHostPolicy.productionProjectHost, SupabaseBackendHostPolicy.productionCustomHost] {
            info[endpoint] = "https://\(host)"
            precondition(enabled() && !enabled(false))
        }
        info[workspace] = "NO"
        precondition(!enabled(), "Brand Desk Preview cannot replace the validated Production workspace gate")
        info[workspace] = "YES"
        info[endpoint] = "https://\(SupabaseBackendHostPolicy.stagingProjectHost)"
        precondition(!enabled())
        info[endpoint] = "https://\(SupabaseBackendHostPolicy.productionCustomHost)/billing"
        precondition(!enabled())

        info[environment] = "staging"
        info[workspace] = "NO"
        for host in [SupabaseBackendHostPolicy.stagingProjectHost, SupabaseBackendHostPolicy.stagingCustomHost] {
            info[endpoint] = "https://\(host)"
            info[brandDesk] = "NO"
            precondition(!enabled())
            info[brandDesk] = "YES"
            precondition(enabled() && !enabled(false))
        }
        let staging = SupabaseBackendHostPolicy.stagingCustomHost
        for malformed in [
            "not a URL", "http://\(staging)", "https://\(staging).invalid", "https://user@\(staging)",
            "https://\(staging):443", "https://\(staging)/billing", "https://\(staging)?x=1", "https://\(staging)#billing",
            "https://\(SupabaseBackendHostPolicy.productionProjectHost)"
        ] {
            info[endpoint] = malformed
            precondition(!enabled(), "A malformed or unapproved Staging URL must not enable billing records")
        }
        info[endpoint] = "https://\(staging)"
        for unknown in ["development", "preview", "unknown"] {
            info[environment] = unknown
            precondition(!enabled())
        }
        info.removeValue(forKey: environment)
        precondition(!enabled())
        print("Brand Billing Records opt-in requires a validated Production workspace or an approved Staging Brand Desk.")
    }
}
SWIFT

"$swift_compiler" -parse-as-library \
  -sdk "$(xcrun --sdk macosx --show-sdk-path)" \
  -target "$(uname -m)-apple-macosx$(xcrun --sdk macosx --show-sdk-version)" \
  -module-cache-path "$test_dir/module-cache" \
  "$host_policy" "$test_dir/BillingPolicy.swift" -o "$test_dir/billing-policy"
"$test_dir/billing-policy"
