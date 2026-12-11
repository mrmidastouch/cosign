#!/bin/sh
set -eu

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../../.." && pwd)
test_dir=$(mktemp -d "${TMPDIR:-/tmp}/cosign-stripe-live-sheet.XXXXXX")
trap 'rmdir "$test_dir" 2>/dev/null || find "$test_dir" -depth -delete' EXIT HUP INT TERM
adapter="$repo_root/ios/Cosign/Sources/StripeTestPaymentSheetAdapter.swift"
models="$repo_root/ios/Cosign/Sources/StripeLiveCheckout.swift"
payments="$repo_root/ios/Cosign/Sources/DealPaymentsService.swift"
native_callback="$repo_root/ios/Cosign/Sources/NativeAuthCallbackURL.swift"
app="$repo_root/ios/Cosign/Sources/CosignApp.swift"
payment_view="$repo_root/ios/Cosign/Sources/DealPaymentStatusView.swift"

xcrun swiftc -frontend -parse "$adapter"
python3 - "$adapter" "$models" "$payments" "$native_callback" "$app" "$payment_view" "$test_dir/Policies.swift" <<'PY'
from pathlib import Path
import sys

adapter, models, payments, native_callback, app, payment_view = [Path(path).read_text() for path in sys.argv[1:7]]

def declaration(source, marker):
    start = source.index(marker)
    opening = source.index("{", start)
    depth = 0
    for i in range(opening, len(source)):
        if source[i] == "{":
            depth += 1
        elif source[i] == "}":
            depth -= 1
            if depth == 0:
                return source[start:i + 1]
    raise AssertionError(f"Unclosed declaration: {marker}")

test_adapter = declaration(adapter, "struct StripeTestPaymentSheetAdapter: View")
live_adapter = declaration(adapter, "struct StripeLivePaymentSheetAdapter: View")
return_dispatch = declaration(adapter, "enum StripePaymentSheetReturn {")
store = declaration(adapter, "enum StripeLiveCheckoutAttemptStore {")
assert "STPAPIClient.shared.publishableKey" not in adapter
assert "configuration.apiClient = STPAPIClient(publishableKey: session.publishable_key)" in test_adapter
assert 'session.mode == "test"' in test_adapter and '"^pk_test_[A-Za-z0-9]+$"' in test_adapter
assert "StripePaymentSheetReturn.callbackURL(for: .stagingTest)" in test_adapter
assert "configuration.returnURL = returnURL.absoluteString" in test_adapter
assert "configuration.allowsDelayedPaymentMethods = false" in test_adapter
presentation_change = declaration(test_adapter, ".onChange(of: isPresented, initial: true)")
assert "prepareSheet()" in declaration(presentation_change, "if requested {")
assert "preparedSheet = nil" in declaration(presentation_change, "else {")
mount_task = declaration(test_adapter, ".task(id: preparedSheet.id)")
assert mount_task.index("await Task.yield()") < mount_task.index("self.preparedSheet?.id == preparedSheet.id")
assert "guard !Task.isCancelled, isPresented," in mount_task
assert "sdkSheetPresented = true" in mount_task
assert "preparedSheet?.id == presentationID, isPresented" in test_adapter
assert "StripeLiveCheckoutAvailability.isEnabled" in live_adapter and "let session, session.isValid" in live_adapter
assert "StripePaymentSheetReturn.callbackURL(for: .live)" in live_adapter
assert "configuration.apiClient = STPAPIClient(publishableKey: publishableKey)" in live_adapter
assert "configuration.returnURL = returnURL.absoluteString" in live_adapter
assert "configuration.link.display = .never" in live_adapter
assert "configuration.allowsDelayedPaymentMethods = false" in live_adapter
assert "self.preparedSheet?.id == preparedSheet.id" in live_adapter
assert "preparedSheet?.id == presentationID, isPresented" in live_adapter
assert "StripeLiveCheckoutAvailability.isEnabled" in return_dispatch
assert "DealPaymentsService.stripeTestPaymentCollectionPreviewEnabled" in return_dispatch
assert "StripePaymentSheetReturnRoute.matches(url, expected: callbackURL)" in return_dispatch
assert "return StripeAPI.handleURLCallback(with: url)" in return_dispatch
assert declaration(app, ".onOpenURL { url in").splitlines()[1].strip() == \
    "if StripePaymentSheetReturn.handle(url) { return }"
assert "stripeTestVerificationContext = context" in declaration(payment_view, "private func finishStripeTestPaymentSheet(")
assert "await refresh()" in declaration(payment_view, "private func waitForStripeTestPaymentVerification(")
assert "SecItemUpdate" not in store
assert "kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly" in store
assert "kSecAttrSynchronizable as String: false" in store

def test_source_with_unrelated_methods_removed():
    checkout_attempt = declaration(models, "struct StripeLiveCheckoutAttempt: Codable")
    payment_quote = declaration(models, "struct StripeLivePaymentQuote: Codable")
    checkout_attempt = checkout_attempt.replace(
        declaration(checkout_attempt, "func matches(_ target: StripeLiveCheckoutTarget"), ""
    )
    payment_quote = payment_quote.replace(
        declaration(payment_quote, "func matches(_ target: StripeLiveCheckoutTarget"), ""
    )
    # Run the production Test SDK configuration and completion methods using a
    # mock SDK. SwiftUI's request and mounting paths are checked above.
    test_presentation = """@MainActor
final class TestPaymentSheetPresentation {
    let session: StripeTestPaymentCollectionSession?
    var isPresented = true
    var sdkSheetPresented = false
    var preparedSheet: PreparedSheet?
    var outcomes: [PaymentCollectionSheetOutcome] = []

    init(session: StripeTestPaymentCollectionSession?) { self.session = session }

    func onCompletion(_ outcome: PaymentCollectionSheetOutcome) { outcomes.append(outcome) }
""" + "\n".join(
        declaration(test_adapter, marker).removeprefix("private ") for marker in (
            "private struct PreparedSheet {", "private func prepareSheet()", "private func finish("
        )
    ) + "\n}"
    return [
        declaration(adapter, "enum PaymentCollectionSheetOutcome {"),
        declaration(adapter, "enum StripePaymentSheetReturnRoute {"),
        return_dispatch,
        "enum DealPaymentsService {\n"
        + declaration(payments, "static var stripeTestPaymentCollectionPreviewEnabled:") + "\n}",
        declaration(adapter, "enum StripeLiveCheckoutAttemptStoreError: Error"),
        "@MainActor\n" + store,
        declaration(models, "enum StripeLiveCheckoutAvailability {"),
        declaration(models, "struct StripeLivePaymentCollectionSession: Decodable"),
        declaration(payments, "struct StripeTestPaymentIntentReceipt: Decodable"),
        declaration(payments, "struct StripeTestPaymentCollectionSession: Decodable"),
        test_presentation,
        checkout_attempt, payment_quote,
        declaration(payments, "func isValidBrandPaymentQuote("),
        "enum NativeAuthCallbackURL {\n"
        + declaration(native_callback, "static func schemeIsRegistered(")
        + "\n}",
    ]

Path(sys.argv[7]).write_text("import Foundation\n\n" + "\n\n".join(test_source_with_unrelated_methods_removed()))
PY

swift_target="$(uname -m)-apple-macosx26.0"
xcrun swiftc -target "$swift_target" \
    "$repo_root/ios/Cosign/Sources/PaymentLifecycle.swift" \
    "$repo_root/ios/Cosign/Sources/SupabaseBackendHostPolicy.swift" \
    "$test_dir/Policies.swift" \
    "$repo_root/ios/tests/stripe-live-payment-sheet/StripeLivePaymentSheetTests.swift" \
    -o "$test_dir/stripe-live-payment-sheet-tests"
"$test_dir/stripe-live-payment-sheet-tests"
