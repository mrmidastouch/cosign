#!/bin/sh
set -eu

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../../.." && pwd)
python3 - "$repo_root" <<'PY'
from pathlib import Path
import subprocess
import sys
import tempfile

repo = Path(sys.argv[1])
source = (repo / "ios/Cosign/Sources/OnboardingStartView.swift").read_text()
tests = (repo / "ios/tests/onboarding-progress-copy/OnboardingProgressCopyTests.swift").read_text()
marker = "enum OnboardingProgressCopy {"
start = source.index(marker)
opening = source.index("{", start)
depth = 0
for end in range(opening, len(source)):
    if source[end] == "{":
        depth += 1
    elif source[end] == "}":
        depth -= 1
        if depth == 0:
            helper = source[start:end + 1]
            break
else:
    raise AssertionError("Unclosed OnboardingProgressCopy declaration")

with tempfile.TemporaryDirectory(prefix="cosign-onboarding-progress-copy-") as directory:
    temp = Path(directory)
    helper_path = temp / "OnboardingProgressCopy.swift"
    test_path = temp / "OnboardingProgressCopyTests.swift"
    binary_path = temp / "onboarding-progress-copy-tests"
    helper_path.write_text("import Foundation\n\n" + helper + "\n")
    test_path.write_text(tests)
    subprocess.run(
        ["xcrun", "swiftc", str(helper_path), str(test_path), "-o", str(binary_path)],
        check=True,
    )
    subprocess.run([str(binary_path)], check=True)
PY
