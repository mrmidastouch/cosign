#!/bin/sh
set -eu

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../../.." && pwd)
view="$repo_root/ios/Cosign/Sources/StaffSupportAssuranceView.swift"
session_policy="$repo_root/ios/Cosign/Sources/StaffSensitiveSession.swift"
fixture="$repo_root/ios/tests/staff-support-authenticator/StaffSupportVerificationFixture.swift"
test_dir=$(mktemp -d "${TMPDIR:-/tmp}/cosign-staff-support-authenticator.XXXXXX")
trap 'rm -rf "$test_dir"' EXIT HUP INT TERM

swift_compiler=$(xcrun --find swiftc)
macos_sdk=$(xcrun --sdk macosx --show-sdk-path)
macos_version=$(xcrun --sdk macosx --show-sdk-version)
host_arch=$(uname -m)

"$swift_compiler" -frontend -parse "$view" "$session_policy"

python3 - "$view" "$session_policy" "$fixture" "$test_dir/extracted.swift" <<'PY'
from pathlib import Path
import sys

view_path, session_path, fixture_path, output_path = map(Path, sys.argv[1:])
view = view_path.read_text()
session = session_path.read_text()
fixture = fixture_path.read_text()

def declaration(source: str, marker: str) -> str:
    start = source.index(marker)
    opening = source.index('{', start)
    depth = 0
    for end in range(opening, len(source)):
        if source[end] == '{': depth += 1
        elif source[end] == '}':
            depth -= 1
            if depth == 0: return source[start:end + 1]
    raise AssertionError(f'Unclosed declaration: {marker}')

policy = declaration(view, 'enum StaffSupportVerificationPolicy {')
error = declaration(view, 'private enum StaffSupportVerificationError: Error {')
service = declaration(view, 'private enum StaffSupportVerificationService {')
snapshot = declaration(session, 'struct StaffSensitiveSessionSnapshot: Equatable {')
fixture = fixture.replace('<EXTRACTED_STAFF_POLICY>', policy)
fixture = fixture.replace('<EXTRACTED_STAFF_ERROR>', error)
fixture = fixture.replace('<EXTRACTED_STAFF_SERVICE>', service)
output_path.write_text('import Foundation\n\n' + snapshot + '\n\n' + fixture)

# Keep the UI boundary under test without pulling SwiftUI into this executable:
# All Staff destinations require the existing saved and verified session.
form = view[view.index('struct StaffSupportAssuranceView: View'):]
verified = declaration(form, 'if case .verified(let identity) = sessionState {')
destinations = declaration(verified, 'switch destination {')
assert 'var destination: Destination = .support' in form
assert 'StaffReleaseCaseworkView(appearance: appearance)' in destinations
assert 'StaffSupportQueueView(appearance: appearance)' in destinations
assert 'StaffDealCompletionDisputesView(appearance: appearance)' in destinations
assert '.id(identity)' in verified
for destination in ('StaffReleaseCaseworkView(', 'StaffSupportQueueView(', 'StaffDealCompletionDisputesView('):
    assert form.count(destination) == verified.count(destination) == 1
assert 'else if StaffSupportVerificationPolicy.isElevated(session) { next = .verified(identity) }' in form
assert 'StaffSupportVerificationPolicy.isValidCode(code)' in form
assert 'verifiedTOTP(for: pinned.user).contains(where: { $0.id == factorID })' in view
assert 'URLSessionConfiguration.ephemeral' in view
assert 'CosignBackend.ephemeralAuthClient(session: requests)' in view
assert 'configuration.timeoutIntervalForRequest = 10' in view
assert 'configuration.timeoutIntervalForResource = 10' in view
PY

"$swift_compiler" \
  -parse-as-library \
  -sdk "$macos_sdk" \
  -target "$host_arch-apple-macosx$macos_version" \
  -module-cache-path "$test_dir/module-cache" \
  "$test_dir/extracted.swift" \
  -o "$test_dir/staff-support-authenticator-tests"
"$test_dir/staff-support-authenticator-tests" "$view"
