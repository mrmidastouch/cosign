#!/bin/sh
set -eu

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../../.." && pwd)
test_dir=$(mktemp -d "${TMPDIR:-/tmp}/cosign-creator-work-examples.XXXXXX")
trap 'rm -rf "$test_dir"' EXIT HUP INT TERM

validation="$repo_root/ios/Cosign/Sources/OnboardingValidation.swift"
view="$repo_root/ios/Cosign/Sources/CreatorWorkStepView.swift"
swift_compiler=$(xcrun --find swiftc)
"$swift_compiler" -frontend -parse "$validation" "$view"

grep -Fq 'OnboardingValidation.shareableDistinctWorkExampleCount(workURLs)' "$view"
grep -Fq '.disabled(busy || !canContinue)' "$view"
grep -Fq '.accessibilityHint(canContinue' "$view"
grep -Fq 'Add 3 different valid public links to continue.' "$view"
grep -Fq '\(populatedWorkLinkCount) shareable work links added.' "$view"
grep -Fq '                        "Work link",' "$view"
grep -Fq 'prompt: Text("Work link").foregroundStyle(muted)' "$view"
grep -Fq 'axis: dynamicTypeSize.isAccessibilitySize ? .vertical : .horizontal' "$view"
grep -Fq '.lineLimit(dynamicTypeSize.isAccessibilitySize ? 2...6 : 1...1)' "$view"
grep -Fq '.fixedSize(horizontal: false, vertical: dynamicTypeSize.isAccessibilitySize)' "$view"
grep -Fq 'HStack(alignment: dynamicTypeSize.isAccessibilitySize ? .top : .center, spacing: 12)' "$view"
grep -Fq '.accessibilityLabel("Work link \(index + 1), \(index < 3 ? "required" : "optional")")' "$view"
grep -Fq '.frame(minWidth: dynamicTypeSize.isAccessibilitySize ? 44 : 28, alignment: .leading)' "$view"
grep -Fq '18 + (dynamicTypeSize.isAccessibilitySize ? 44 : 28) + 12' "$view"
grep -Fq '.padding(.leading, workFieldContentLeadingInset)' "$view"
grep -Fq 'issue("work_example_urls.\(index)", leadingInset: workFieldContentLeadingInset)' "$view"

python3 - "$view" <<'PY'
from pathlib import Path
import sys

source = Path(sys.argv[1]).read_text()
start = source.index("private var continueDock")
end = source.index("@ViewBuilder private var saveStatusRow", start)
button = source[start:end]
assert "CosignTheme.primaryActionForeground(isEnabled: true, isDark: dark)" in button, \
    "A valid three-link set must retain the white-on-purple primary action style."
assert "dark ? CosignTheme.darkMuted : CosignTheme.muted" in button, \
    "The disabled Continue label must use muted text rather than the active primary foreground."
assert "dark ? CosignTheme.darkSurface : CosignTheme.softSurface" in button, \
    "The disabled Continue button must use a neutral surface rather than a purple wash."
assert "dark ? CosignTheme.darkSoftBorder : CosignTheme.softBorder" in button, \
    "The disabled Continue button must use a neutral border."
assert ".disabled(busy || !canContinue)" in button
print("Creator work-sample Continue enabled/disabled styling checks passed.")
PY

macos_sdk=$(xcrun --sdk macosx --show-sdk-path)
macos_version=$(xcrun --sdk macosx --show-sdk-version)
host_arch=$(uname -m)
"$swift_compiler" \
    -sdk "$macos_sdk" \
    -target "$host_arch-apple-macosx$macos_version" \
    -module-cache-path "$test_dir/module-cache" \
    "$validation" \
    "$repo_root/ios/tests/creator-work-examples/CreatorWorkExampleValidationTests.swift" \
    -o "$test_dir/creator-work-example-tests"
"$test_dir/creator-work-example-tests"
