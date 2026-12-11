#!/bin/sh
set -eu

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
source="$repo_root/ios/Cosign/Sources/CreatorQuestListView.swift"
rank_source="$repo_root/ios/Cosign/Sources/CreatorRankPathView.swift"
test_dir=$(mktemp -d "${TMPDIR:-/tmp}/cosign-creator-progress.XXXXXX")
trap 'rm -rf "$test_dir"' EXIT HUP INT TERM

swift_compiler=$(xcrun --find swiftc)
macos_sdk=$(xcrun --sdk macosx --show-sdk-path)
macos_version=$(xcrun --sdk macosx --show-sdk-version)
host_arch=$(uname -m)
"$swift_compiler" -parse "$source" "$rank_source"

{
  printf '%s\n' 'import Foundation'
  sed -n '/^enum CreatorProgressDisplay {/,/^}/p' "$source"
} > "$test_dir/CreatorProgressDisplay.swift"

"$swift_compiler" \
  -sdk "$macos_sdk" \
  -target "$host_arch-apple-macosx$macos_version" \
  -module-cache-path "$test_dir/module-cache" \
  "$test_dir/CreatorProgressDisplay.swift" \
  "$repo_root/ios/Cosign/Tests/CreatorProgressDisplayTests.swift" \
  -o "$test_dir/creator-progress-display-tests"
"$test_dir/creator-progress-display-tests"

python3 - "$source" "$rank_source" <<'PY'
from pathlib import Path
import sys

quest_source = Path(sys.argv[1]).read_text()
rank_source = Path(sys.argv[2]).read_text()

assert 'Credits come from daily check-ins and verified tasks.' not in quest_source
assert 'Text("Awarded today")' in quest_source
assert 'Text("Total today")' not in quest_source
assert 'Text("No tasks available")' in quest_source
assert 'CreatorProgressionService.checkIn(' in quest_source
assert 'CreatorQuestService.load(expectedOwnerID: ownerID)' in quest_source
status_row = quest_source.split('private func activityStatus(_ quest: CreatorQuest) -> some View {', 1)[1].split('private func activityStatusLabel', 1)[0]
award_row = quest_source.split('private func currentAward(for quest: CreatorQuest) -> some View {', 1)[1].split('private var questLoadingCard', 1)[0]
action_row = quest_source.split('private func actionButton(_ nextStep:', 1)[1].split('private func currentAward', 1)[0]
assert '.background(' not in status_row and 'Capsule' not in status_row
assert '.background(' not in award_row and 'Capsule' not in award_row
assert '.background(' not in action_row and 'Capsule' not in action_row
assert '.frame(minHeight: 44)' in action_row
assert 'Text(targetRank?.display_name ?? "Rank path")' in rank_source
assert 'Text("\\(creditsBalance.formatted()) / \\(targetThreshold.formatted())")' in rank_source
assert 'Text("\\(remaining.formatted()) Credits left")' in rank_source
assert '.accessibilityLabel("Next rank, \\(target.display_name).' in rank_source
print("Creator progress and rank presentation checks passed.")
PY
