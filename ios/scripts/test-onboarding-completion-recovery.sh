#!/bin/sh
set -eu

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
policy="$repo_root/ios/Cosign/Sources/OnboardingCompletionRecoveryPolicy.swift"
test="$repo_root/ios/Cosign/Tests/OnboardingCompletionRecoveryPolicyTests.swift"
draft_service="$repo_root/ios/Cosign/Sources/OnboardingDraftService.swift"
onboarding_start="$repo_root/ios/Cosign/Sources/OnboardingStartView.swift"
temporary_directory=$(mktemp -d)
trap 'rm -rf "$temporary_directory"' EXIT INT TERM

swiftc "$policy" "$test" -o "$temporary_directory/onboarding-completion-recovery-tests"
"$temporary_directory/onboarding-completion-recovery-tests"
python3 - "$draft_service" "$onboarding_start" <<'PY'
from pathlib import Path
import sys

service, start = (Path(path).read_text() for path in sys.argv[1:])
assert "OnboardingCompletionRecoveryPolicy.shouldReloadDraft(" in service, \
    "Brand completion must map recoverable server responses into draft reloads."
assert 'postgresCode: error.code' in service and 'message: error.message' in service, \
    "Use the server's SQLSTATE and exact message when selecting recovery behavior."
assert "catch OnboardingDraftError.changedOrUnavailable" in start and \
       "await resumeBrand(workspaceID: workspaceID)" in start, \
    "Recoverable completion errors must reopen the authoritative Brand setup."
PY
printf '%s\n' "Onboarding completion recovery policy checks passed."
