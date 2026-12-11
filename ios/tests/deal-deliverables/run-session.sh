#!/bin/sh
set -eu

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../../.." && pwd)
sources="$repo_root/ios/Cosign/Sources"
fixture="$repo_root/ios/tests/deal-deliverables/DealDeliverablesSessionTests.swift"
test_dir=$(mktemp -d "${TMPDIR:-/tmp}/cosign-deal-deliverables-session.XXXXXX")
trap 'rm -rf "$test_dir"' EXIT HUP INT TERM

python3 - "$sources" "$fixture" "$test_dir/CompiledTests.swift" <<'PY'
from pathlib import Path
import re
import sys

sources, fixture, output = map(Path, sys.argv[1:])
backend = (sources / "CosignBackend.swift").read_text()
store = (sources / "DealDeliverableAttemptStore.swift").read_text()
notices = (sources / "InAppNotificationsService.swift").read_text()
service = (sources / "DealDeliverablesService.swift").read_text()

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

# Change the transport import only. Request setup, decoding and error handling
# all come from the actual production service.
assert service.count("import Supabase\n") == 1
compiled = fixture.read_text().replace("// Insert production declarations.", "\n\n".join((
    declaration(backend, "enum EmailRecoverySessionPolicy "),
    declaration(store, "enum DealDeliverableReviewAction:"),
    declaration(store, "struct DealDeliverableReviewAttempt:"),
    declaration(notices, "enum CosignNotificationEvent:"),
    declaration(notices, "struct CreatorDeliverableNoticeTarget:"),
    service.replace("import Supabase\n", "", 1),
)))
output.write_text(compiled.replace(
    "// Insert production recoveryIdentity.",
    declaration(backend, "static func recoveryIdentity(").strip(),
))
PY

xcrun swiftc -swift-version 6 -parse-as-library -module-cache-path "$test_dir/module-cache" \
    "$test_dir/CompiledTests.swift" -o "$test_dir/deal-deliverables-session-tests"
"$test_dir/deal-deliverables-session-tests"
