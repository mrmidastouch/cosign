#!/bin/sh
set -eu

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
contracts="$repo_root/ios/Cosign/Sources/BrandContractsView.swift"
payments="$repo_root/ios/Cosign/Sources/DealPaymentsService.swift"

xcrun swiftc -frontend -parse "$contracts" "$payments"
python3 - "$contracts" "$payments" <<'PY'
from pathlib import Path
import sys

contracts_path, payments_path = map(Path, sys.argv[1:])
contracts = contracts_path.read_text()
payments = payments_path.read_text()

def block(source: str, marker: str) -> str:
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
    raise AssertionError(f"Unclosed Swift block: {marker}")

for method in (
    "private func formatMoney(_ minor: Int64, currency: String?) -> String",
    "private func amount(_ minor: Int64, currency: String?) -> String",
):
    assert "DealPaymentCurrencyPresentation.amount(minor, currencyCode: currency)" in block(contracts, method), \
        f"{method} must format the signed amount with an explicit currency code."

assert 'formatter.numberStyle = .currencyISOCode' in block(payments, "enum DealPaymentCurrencyPresentation {"), \
    "Brand contract rows and editor terms must use currency-code formatting."
for accessibility in (
    'Campaign compensation. \\(compensation(contract)). Cosign does not process campaign payments yet.',
    'termRow("Campaign fee", value: card.flat_pay_minor.map {',
    'amount($0, currency: card.currency_code)',
):
    assert accessibility in contracts, f"Missing signed-term amount presentation: {accessibility}"

print("Brand contract list and editor amounts include explicit currency codes.")
PY
