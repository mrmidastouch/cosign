#!/bin/sh
set -eu

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../../.." && pwd)
test_dir=$(mktemp -d "${TMPDIR:-/tmp}/cosign-signed-contract-copy.XXXXXX")
trap 'rm -rf "$test_dir"' EXIT HUP INT TERM

source="$repo_root/ios/Cosign/Sources/SignedDealContractCopyView.swift"
contract_view="$repo_root/ios/Cosign/Sources/DealContractLifecycleView.swift"
contract_service="$repo_root/ios/Cosign/Sources/DealContractLifecycleService.swift"
backend="$repo_root/ios/Cosign/Sources/CosignBackend.swift"
contracts="$repo_root/ios/Cosign/Sources/BrandContractsService.swift"
deliverables="$repo_root/ios/Cosign/Sources/DealDeliverablesService.swift"
extracted="$test_dir/SignedContractCopyPolicy.swift"
swift_compiler=$(xcrun --find swiftc)

"$swift_compiler" -parse "$source" "$contract_view"
{
    printf '%s\n' 'import CryptoKit' 'import Foundation' 'import UniformTypeIdentifiers'
    sed -n '/^struct SignedDealContractRecord: Decodable {/,/^}/p' "$source"
    sed -n '/^struct SignedDealContractCopyPayload: Decodable {/,/^}/p' "$source"
    sed -n '/^enum EmailRecoverySessionPolicy {/,/^}/p' "$backend"
    printf '%s\n' 'enum EmailAuthService {'
    sed -n '/^    static func recoveryIdentity(_ session: Session)/,/^    }/p' "$backend"
    printf '%s\n' '}'
    sed -n '/^struct BrandContractInstallmentTerm: /,/^}/p' "$contracts"
    sed -n '/^struct DealContractDraftTerms: /,/^}/p' \
        "$contract_service"
    sed -n '/^struct DealContractCategoryDetails: /,/^}/p; /^struct DealContractExample: /,/^}/p; /^struct DealContractShopImage: /,/^}/p; /^struct DealContractSelectedAccount: /,/^}/p; /^struct DealContractCommercialTerms: /,/^}/p' \
        "$contract_service"
    sed -n '/^enum DealDeliverableState: /,/^}/p; /^struct DealDeliverableTitle: /,/^}/p; /^enum DealDeliverablesError: /,/^}/p; /^private struct ListDealDeliverablesParameters: /,/^}/p' "$deliverables"
    printf '%s\n' 'enum DealDeliverablesService {'
    sed -n '/^    static func listTitles(/,/^    }/p; /^    private static func execute<Result: /,/^    }/p' "$deliverables"
    printf '%s\n' '}'
    sed -n '/^private struct SignedDealContractRecordParameters: /,/^}/p; /^private struct SignedDealContractCopyParameters: /,/^}/p; /^enum SignedDealContractRecordService {/,/^}/p' "$source"
    sed -n '/^enum DealContractLifecycleState: String, Decodable {/,/^}/p' "$contract_service"
    sed -n '/^struct BrandPreStartWithdrawalState: Decodable, Equatable {/,/^}/p' "$contract_service"
    sed -n '/^struct BrandPreStartWithdrawalAttempt: Codable, Equatable {/,/^}/p' "$contract_service"
    sed -n '/^enum SignedDealContractCopyError: LocalizedError {/,/^}/p' "$source"
    sed -n '/^enum SignedDealContractCurrencyPolicy {/,/^}/p' "$source"
    sed -n '/^enum SignedDealContractPDFFileStore {/,/^}/p' "$source"
    sed -n '/^struct SignedDealContractCopyContext: Equatable {/,/^}/p' "$source"
    sed -n '/^enum DeferredShareItemProvider {/,/^}/p' "$source"
} > "$extracted"

python3 - "$source" "$contract_view" <<'PY'
from pathlib import Path
import sys

source = Path(sys.argv[1]).read_text()
contract_view = Path(sys.argv[2]).read_text()
record_start = source.index('struct SignedDealContractRecord: Decodable {')
record_end = source.index('\n}', record_start)
record = source[record_start:record_end]
for text in (
    'Self.matches(legal_template, hash: legal_template_sha256)',
    'Self.matches(consent_statement, hash: consent_statement_sha256)',
    'Self.matches(commercial_terms_json, hash: terms_sha256)',
    'Self.isTimestamp(brand_signed_at)',
    'Self.isTimestamp(creator_signed_at)',
):
    assert text in record, f'Missing signed-record integrity check: {text}'

store_start = source.index('enum SignedDealContractPDFFileStore {')
store_end = source.index('\n}', store_start)
store = source[store_start:store_end]
for text in (
    '.completeFileProtectionUnlessOpen',
    'candidate.standardizedFileURL != activeFile',
    'candidate.deletingLastPathComponent().standardizedFileURL == directory',
    'candidate.lastPathComponent.hasPrefix(filenamePrefix)',
):
    assert text in store, f'Missing signed-copy file-handling guard: {text}'

copy_view = source[source.index("struct SignedDealContractCopyView: View"):source.index("enum DeferredShareItemProvider {")]
current_session = copy_view[copy_view.index('private var currentCopySession:'):copy_view.index('private var context:')]
assert 'observedSession.sessionID != nil' in current_session and 'observedSession.ownerID == expectedOwnerID' in current_session
assert 'observedSession == EmailAuthService.activeRecoveryIdentity' in current_session
prepare = copy_view[copy_view.index('private func prepareCopy('):copy_view.index('private func verifyAndOpenShare(')]
assert prepare.index('let session = currentCopySession') < prepare.index('SignedDealContractRecordService.load(')
assert 'expectedSession: session' in prepare
assert prepare.index('guard context.accepts(') < prepare.index('SignedDealContractPDFRenderer.write(') < \
       prepare.index('guard isVisible, preparationID == request, currentCopySession == session') < prepare.index('preparedCopy = .init(')
assert ".onChange(of: context) { _, _ in resetCopy() }" in copy_view
assert '.task { await watchCopySession() }' in copy_view
watch = copy_view[copy_view.index('private func watchCopySession('):copy_view.index('private func cancelPreparation(')]
assert 'client.auth.authStateChanges' in watch and 'EmailAuthService.activeRecoveryIdentity' in watch
assert watch.index('guard active != observedSession else { continue }') < watch.index('resetCopy()')
assert all(step in watch for step in ('cancelPreparation()', 'sharedCopy = nil', 'removeTemporaryCopy()'))
assert 'if let copy = verifiedCopy {' in copy_view and 'verifyAndOpenShare(copy)' in copy_view
verified = copy_view[copy_view.index('private var verifiedCopy:'):copy_view.index('var body: some View')]
assert 'session: copy.session, activeSession: currentCopySession' in verified
assert 'evidence: record.sharingEvidence' in copy_view
assert 'DealDeliverablesService.listTitles(' not in copy_view
service = source[source.index('enum SignedDealContractRecordService {'):source.index('enum SignedDealContractCopyError:')]
assert '"get_signed_deal_contract_copy"' in service and 'p_contract_version: expectedVersion' in service
assert 'guard (error as? PostgrestError)?.code == "PGRST202" else { throw error }' in service
assert 'record.contract_version == expectedVersion' in service
open_share = copy_view[copy_view.index('private func verifyAndOpenShare('):copy_view.index('private func confirmShareAccess(')]
assert open_share.index('verifiedCopy == copy') < open_share.index('try await confirmShareAccess(copy)') < \
       open_share.rindex('verifiedCopy == copy') < open_share.index('sharedCopy = copy')
confirm_share = copy_view[copy_view.index('private func confirmShareAccess('):copy_view.index('private func loadShareData(')]
assert confirm_share.index('guard verifiedCopy == copy') < confirm_share.index('SignedDealContractRecordService.load(')
assert confirm_share.index('dealID: copy.dealID, expectedVersion: copy.version, expectedSession: copy.session') < confirm_share.index('context.acceptsForSharing(')
assert 'deliverableTitles == copy.deliverableTitles' in confirm_share
assert 'record, evidence: copy.evidence, session: copy.session, activeSession: currentCopySession' in confirm_share
deferred_share = copy_view[copy_view.index('private func loadShareData('):copy_view.index('private func verifyShareState(')]
assert deferred_share.index('try verifyShareState(for: copy)') < deferred_share.index('try await confirmShareAccess(copy)') < \
       deferred_share.rindex('try verifyShareState(for: copy)') < deferred_share.index('Data(contentsOf: copy.url)')
delivery_gate = copy_view[copy_view.index('private func verifyShareState('):copy_view.index('private func watchCopySession(')]
assert 'try Task.checkCancellation()' in delivery_gate and 'guard sharedCopy == copy, verifiedCopy == copy' in delivery_gate
assert 'loadPDF: { try await loadShareData(for: copy) }' in copy_view
assert 'authorizeDelivery: { try verifyShareState(for: copy) }' in copy_view
provider = source[source.index('enum DeferredShareItemProvider {'):source.index('private struct SignedDealContractActivitySheet:')]
assert provider.index('let data = try await loadData()') < provider.index('try authorizeDelivery()') < provider.index('complete(data, nil)')
activity_sheet = source[source.index('private struct SignedDealContractActivitySheet:'):source.index('private enum SignedDealContractPDFRenderer')]
assert 'DeferredShareItemProvider.make(' in activity_sheet and 'filename: filename, contentType: .pdf, authorizeDelivery: authorizeDelivery, loadData: loadPDF' in activity_sheet
assert 'UIActivityItemsConfiguration(itemProviders: [provider])' in activity_sheet and 'fileURL' not in activity_sheet

renderer = source[source.index('private enum SignedDealContractPDFRenderer {'):]
currency_policy = source[source.index('enum SignedDealContractCurrencyPolicy {'):]
fields_start = renderer.index('    private static func commercialTermsFields(')
fields_end = renderer.index('    private static func formattedMinorAmount(', fields_start)
fields = renderer[fields_start:fields_end]
for text in (
    'add("Campaign ID", campaignID.uuidString.lowercased())',
    'if let amount = terms.flat_pay_minor {',
    'SignedDealContractCurrencyPolicy.requireCode(terms.currency_code)',
    'add("Campaign currency", try SignedDealContractCurrencyPolicy.requireCode(currency))',
    'add("Selected Creator accounts", accounts.joined(separator: "\\n"))',
    'account.platform', 'account.display_handle',
    'installment.due_on', 'installment.deliverable_ids',
    'deliverableTitles[$0]', 'Assigned work:',
):
    assert text in fields, f'Missing legally material agreement field: {text}'

installment_start = fields.index('if let installments = draftTerms.payment_installments')
installment_end = fields.index('add("Additional terms", draftTerms.additional_terms)', installment_start)
installment_fields = fields[installment_start:installment_end]
assert 'SignedDealContractCurrencyPolicy.requireCode(terms.currency_code)' in installment_fields, \
    'Signed installment amounts must fail closed if the signed currency is missing or malformed'
assert 'currencyCode: currency' in installment_fields and \
       'minor units (\\(currency))' in installment_fields, \
    'A minor-unit fallback must retain the signed currency code'

ad_budget_start = fields.index('if let budget = details.planned_ad_budget_minor')
ad_budget_end = fields.index('add("Creator account setup", details.creator_account_setup)', ad_budget_start)
ad_budget_fields = fields[ad_budget_start:ad_budget_end]
assert 'guard budget >= 0' in ad_budget_fields and \
       'SignedDealContractCurrencyPolicy.requireCode(' in ad_budget_fields and \
       'throw SignedDealContractCopyError.invalidRecord' in ad_budget_fields, \
    'A signed planned ad budget must fail closed without a valid currency code'
assert 'minor units (\\(currency))' in ad_budget_fields, \
    'A planned ad budget fallback must retain its currency code'

assert 'value.range(of: #"^[A-Z]{3}$"#, options: .regularExpression)' in currency_policy and \
       'throw SignedDealContractCopyError.invalidRecord' in currency_policy, \
    'Currency policy must accept only uppercase three-letter ISO-style codes'

pagination = renderer[:fields_start]
assert 'location += visible.length' in pagination and \
       'if visible.length == 0 { break }' in pagination and \
       'guard location == text.length' in pagination, \
    'PDF pagination must fail closed unless CoreText consumes the full agreement.'

header_start = contract_view.index('private var panelHeader: some View {')
header_end = contract_view.index('private var agreementHeading: some View {', header_start)
header = contract_view[header_start:header_end]
assert '@Environment(\\.dynamicTypeSize) private var dynamicTypeSize' in contract_view and \
       'if dynamicTypeSize.isAccessibilitySize {\n            VStack(alignment: .leading, spacing: 8)' in header and \
       'else {\n            HStack(alignment: .center, spacing: 10)' in header and \
       'agreementHeading' in header and 'contractStatusPill(status)' in header, \
    'Contract title/version/status/refresh must stack at accessibility text sizes'

payment_start = contract_view.index('@ViewBuilder private func installmentPaymentRow(')
payment_end = contract_view.index('private func installmentDueDate(', payment_start)
payment_row = contract_view[payment_start:payment_end]
assert 'if dynamicTypeSize.isAccessibilitySize' in payment_row and \
       'VStack(alignment: .leading, spacing: 3)' in payment_row and \
       'HStack(alignment: .firstTextBaseline, spacing: 12)' in payment_row, \
    'Installment payment date/amount must stack accessibly while retaining the standard row'
PY

macos_sdk=$(xcrun --sdk macosx --show-sdk-path)
macos_version=$(xcrun --sdk macosx --show-sdk-version)
host_arch=$(uname -m)
"$swift_compiler" \
    -sdk "$macos_sdk" \
    -target "$host_arch-apple-macosx$macos_version" \
    -module-cache-path "$test_dir/module-cache" \
    "$extracted" \
    "$repo_root/ios/tests/signed-contract-copy/SignedContractCopyTests.swift" \
    "$repo_root/ios/tests/signed-contract-copy/SignedContractCopySessionTests.swift" \
    -o "$test_dir/signed-contract-copy-tests"
"$test_dir/signed-contract-copy-tests" "$test_dir"
