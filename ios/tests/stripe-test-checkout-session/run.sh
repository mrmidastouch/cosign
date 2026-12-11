#!/bin/sh
set -eu

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../../.." && pwd)
test_dir=$(mktemp -d "${TMPDIR:-/tmp}/cosign-stripe-test-checkout-session.XXXXXX")
trap 'rm -rf "$test_dir"' EXIT HUP INT TERM
source_dir="$repo_root/ios/Cosign/Sources"

python3 - "$source_dir" "$test_dir" <<'PY'
import plistlib
import sys
from pathlib import Path

source_dir, test_dir = map(Path, sys.argv[1:])
payments = (source_dir / "DealPaymentsService.swift").read_text()
backend = (source_dir / "CosignBackend.swift").read_text()


def declaration(source, marker):
    start = source.index(marker)
    opening = source.index("{", start)
    depth = 0
    for index in range(opening, len(source)):
        if source[index] == "{":
            depth += 1
        elif source[index] == "}":
            depth -= 1
            if depth == 0:
                return source[start:index + 1]
    raise AssertionError(f"Unclosed declaration: {marker}")


models = [declaration(payments, marker) for marker in (
    "func isValidBrandPaymentQuote(",
    "struct StripeTestPaymentIntentReceipt:",
    "struct StripeTestCheckoutAttempt:",
    "enum StripeTestCheckoutStatus:",
    "struct StripeTestPaymentCollectionSession:",
    "enum DealPaymentsServiceError:",
    "private struct StripeCheckoutStatusParameters:",
    "private struct StripeTestPaymentIntentParameters:",
    "private struct StripeTestPaymentCollectionParameters:",
    "private struct StripeTestPaymentIntentErrorResponse:",
)]
auth_identity = declaration(backend, "enum EmailRecoverySessionPolicy {")
recovery_identity = declaration(backend, "static func recoveryIdentity(_ session: Session)")
service = [declaration(payments, marker) for marker in (
    "private struct OwnerRequestContext {",
    "static var stripeTestPaymentIntentPreviewEnabled: Bool",
    "static var stripeTestPaymentCollectionPreviewEnabled: Bool",
    "static func stripeTestCheckoutStatus(",
    "static func prepareStripeTestPaymentIntent(",
    "static func collectStripeTestPayment(",
    "private static func ownerRequestContext(",
    "private static func verifySession(",
    "private static func verifyOwner(",
)]
(test_dir / "Checkout.swift").write_text(
    "import Foundation\n\n" + "\n\n".join(models + [auth_identity])
    + "\n\nenum EmailAuthService {\n" + recovery_identity + "\n}\n"
    + "\nenum DealPaymentsService {\n" + "\n\n".join(service) + "\n}\n"
)
# This metadata exercises the production feature-gate code. The executable
# links only in-memory clients and opens no connections to the named host.
metadata = {
    "COSIGN_ENABLE_STRIPE_TEST_PAYMENT_INTENT_PREVIEW": "YES",
    "COSIGN_BACKEND_ENVIRONMENT": "staging",
    "COSIGN_SUPABASE_URL": "https://auth-staging.join-cosign.com",
}
(test_dir / "PrepareOnly.plist").write_bytes(plistlib.dumps(metadata))
metadata["COSIGN_ENABLE_STRIPE_TEST_PAYMENT_COLLECTION_PREVIEW"] = "YES"
(test_dir / "Info.plist").write_bytes(plistlib.dumps(metadata))
PY

compile_fixture() {
    xcrun swiftc -swift-version 6 -o "$2" \
        -Xlinker -sectcreate -Xlinker __TEXT -Xlinker __info_plist -Xlinker "$1" \
        "$source_dir/SupabaseBackendHostPolicy.swift" "$test_dir/Checkout.swift" \
        "$repo_root/ios/tests/stripe-test-checkout-session/StripeTestCheckoutSessionTests.swift"
}

compile_fixture "$test_dir/Info.plist" "$test_dir/check"
"$test_dir/check"
compile_fixture "$test_dir/PrepareOnly.plist" "$test_dir/check-prepare-only"
"$test_dir/check-prepare-only" --prepare-only
