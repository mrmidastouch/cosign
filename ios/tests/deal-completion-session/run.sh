#!/bin/sh
set -eu

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../../.." && pwd)
sources="$repo_root/ios/Cosign/Sources"
fixture="$repo_root/ios/tests/deal-completion-session/DealCompletionSessionTests.swift"
test_dir=$(mktemp -d "${TMPDIR:-/tmp}/cosign-deal-completion-session.XXXXXX")
trap 'rm -rf "$test_dir"' EXIT HUP INT TERM

python3 - "$sources" "$fixture" "$test_dir/CompiledTests.swift" <<'PY'
from pathlib import Path
import re
import sys

sources, fixture, output = map(Path, sys.argv[1:])
backend = (sources / "CosignBackend.swift").read_text()
payments = (sources / "DealPaymentsService.swift").read_text()
deals = (sources / "CreatorDealsService.swift").read_text()

def declaration(source, marker):
    match = re.search(r"^[ \t]*" + re.escape(marker), source, re.MULTILINE)
    assert match, f"Missing production declaration: {marker}"
    depth = 0
    for index in range(source.index("{", match.start()), len(source)):
        if source[index] == "{":
            depth += 1
        elif source[index] == "}":
            depth -= 1
            if depth == 0:
                return source[match.start():index + 1]
    raise AssertionError(f"Unclosed production declaration: {marker}")

types = [
    declaration(backend, "enum EmailRecoverySessionPolicy "),
    declaration(deals, "enum CosignDealStage:"),
    *(declaration(payments, marker) for marker in (
        "enum DealCompletionOperation:",
        "struct DealCompletionStatus:",
        "struct DealCompletionResult:",
        "private struct DealCompletionStatusParameters:",
        "private struct DealCompletionRequestParameters:",
        "enum DealPaymentsServiceError:",
    )),
]
# Compile the real completion RPCs and session checks while leaving unrelated
# checkout and provider APIs out of this in-memory transport test.
methods = "\n\n".join(declaration(payments, marker) for marker in (
    "private struct OwnerRequestContext ",
    "static func completionStatus(",
    "static func completionReceipt(",
    "static func submitCompletion(",
    "private static func completionResult(",
    "private static func ownerRequestContext(",
    "private static func verifySession(",
    "private static func verifyOwner(",
))
compiled = fixture.read_text().replace(
    "// Insert production declarations.",
    "\n\n".join(types) + "\n\nenum DealPaymentsService {\n" + methods + "\n}",
)
output.write_text(compiled.replace(
    "// Insert production recoveryIdentity.",
    declaration(backend, "static func recoveryIdentity(").strip(),
))
PY

xcrun swiftc -swift-version 6 -parse-as-library -module-cache-path "$test_dir/module-cache" \
    "$test_dir/CompiledTests.swift" -o "$test_dir/deal-completion-session-tests"
"$test_dir/deal-completion-session-tests"
