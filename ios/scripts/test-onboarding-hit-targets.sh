#!/bin/sh
set -eu

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
source_dir="$repo_root/ios/Cosign/Sources"
python3 - "$source_dir" <<'PY'
from pathlib import Path
import sys

root = Path(sys.argv[1])
files = {
    name: (root / name).read_text()
    for name in (
        "BrandBusinessStepView.swift",
        "BrandIntentStepView.swift",
        "BrandReviewStepView.swift",
        "CreatorAccountsStepView.swift",
        "CreatorExperienceStepView.swift",
        "CreatorNichesStepView.swift",
        "CreatorWorkStepView.swift",
        "PublishedProfileView.swift",
    )
}

def require_target(file_name, anchor, count=1):
    source = files[file_name]
    offsets = []
    start = 0
    while (index := source.find(anchor, start)) >= 0:
        offsets.append(index)
        start = index + len(anchor)
    assert len(offsets) >= count, f"{file_name}: expected {count} occurrence(s) of {anchor!r}"
    for index in offsets[:count]:
        snippet = source[index:index + 900]
        assert ".frame(minHeight: 44)" in snippet or ".frame(maxWidth: .infinity, minHeight: 44" in snippet, \
            f"{file_name}: {anchor!r} needs a 44 pt tap target"

for file_name, anchor, count in (
    ("BrandBusinessStepView.swift", 'Button("Retry logo upload")', 1),
    ("BrandBusinessStepView.swift", 'Button("Retry logo confirmation")', 1),
    ("BrandBusinessStepView.swift", 'Button("Retry logo check")', 1),
    ("BrandBusinessStepView.swift", 'Button(autosave.status == .conflict ? "Apply my changes" : "Retry draft save")', 1),
    ("BrandIntentStepView.swift", 'Button(autosave.status == .conflict ? "Apply my changes" : "Retry draft save")', 1),
    ("BrandReviewStepView.swift", 'Button(action: action) {\n            Label("Edit", systemImage: "pencil")', 1),
    ("CreatorAccountsStepView.swift", 'Button("Retry photo upload")', 1),
    ("CreatorAccountsStepView.swift", 'Button(autosave.status == .conflict ? "Apply my changes" : "Retry save")', 2),
    ("CreatorExperienceStepView.swift", 'Button(autosave.status == .conflict ? "Apply my changes" : "Retry save")', 2),
    ("CreatorNichesStepView.swift", 'Button(autosave.status == .conflict ? "Apply my changes" : "Retry save")', 2),
    ("CreatorWorkStepView.swift", 'Button(autosave.status == .conflict ? "Apply my changes" : "Retry save")', 2),
    ("PublishedProfileView.swift", 'Button("Retry") {', 2),
):
    require_target(file_name, anchor, count)

assert '.frame(maxWidth: .infinity, minHeight: 44)' in files["CreatorAccountsStepView.swift"], \
    "Creator account refresh must remain easy to tap."
assert '.frame(maxWidth: .infinity, minHeight: 44)' in files["CreatorNichesStepView.swift"], \
    "Creator niche choices must meet the minimum touch height."
business = files["BrandBusinessStepView.swift"]
picker = business.split("private var logoPickerButton: some View {", 1)[1].split("private var brandIdentityRow", 1)[0]
assert '.frame(minHeight: 44)' in picker, "Brand logo picker must meet the minimum touch height."

print("Onboarding and public-profile action targets meet the 44 pt minimum.")
PY

swiftc -frontend -parse \
    "$source_dir/BrandBusinessStepView.swift" \
    "$source_dir/BrandIntentStepView.swift" \
    "$source_dir/BrandReviewStepView.swift" \
    "$source_dir/CreatorAccountsStepView.swift" \
    "$source_dir/CreatorExperienceStepView.swift" \
    "$source_dir/CreatorNichesStepView.swift" \
    "$source_dir/CreatorWorkStepView.swift" \
    "$source_dir/PublishedProfileView.swift"
