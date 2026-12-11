#!/bin/sh
set -eu

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
source="$repo_root/ios/Cosign/Sources/CreatorRankPathView.swift"
test_dir=$(mktemp -d "${TMPDIR:-/tmp}/cosign-rank-path-presentation.XXXXXX")
trap 'rm -rf "$test_dir"' EXIT HUP INT TERM

swift_compiler=$(xcrun --find swiftc)
macos_sdk=$(xcrun --sdk macosx --show-sdk-path)
macos_version=$(xcrun --sdk macosx --show-sdk-version)
host_arch=$(uname -m)
"$swift_compiler" -parse "$source"

{
  printf '%s\n' 'import Foundation'
  sed -n '/^enum CreatorRankProgressPresentation {/,/^}/p' "$source"
} > "$test_dir/CreatorRankProgressPresentation.swift"

"$swift_compiler" \
  -sdk "$macos_sdk" \
  -target "$host_arch-apple-macosx$macos_version" \
  -module-cache-path "$test_dir/module-cache" \
  "$test_dir/CreatorRankProgressPresentation.swift" \
  "$repo_root/ios/Cosign/Tests/CreatorRankProgressPresentationTests.swift" \
  -o "$test_dir/creator-rank-path-presentation-tests"
"$test_dir/creator-rank-path-presentation-tests"

python3 - "$source" <<'PY'
from pathlib import Path
import sys

source = Path(sys.argv[1]).read_text()

assert 'CreatorRankProgressPresentation.fraction(' in source
assert 'CreatorRankProgressPresentation.targetThreshold(' in source
assert 'CreatorRankProgressPresentation.remainingCredits(' in source
assert 'milestones: path' in source
assert 'creditsBalance: balance' in source
assert 'ForEach(targetMilestones)' not in source
assert 'milestone list below labels every rank' in source
assert 'Circle()\n                    .trim(from: 0, to: CGFloat(fraction))' in source
assert 'CosignMarkArtwork(size: 17)' in source
assert '.accessibilityLabel(targetRank.map { "Cosign Credits progress to \\($0.display_name)" }' in source
assert '.accessibilityValue(progressValue)' in source
assert 'creator.rank-path.chart' in source
assert 'Text("\\(creditsBalance.formatted()) / \\(targetThreshold.formatted())")' in source
assert 'Text(nextRank == nil ? "Highest configured rank" : "Credits to next rank")' in source
assert 'Text(targetRank?.display_name ?? "Rank path")' in source
assert 'Text("\\(remaining.formatted()) Credits left")' in source
assert 'Text("Requires \\(rank.credits_required.formatted()) Credits")' in source
assert 'Unlocks private campaigns' in source
assert 'Text("Rank milestones")' in source
assert 'No rank milestones are configured.' in source
assert 'Progress to the next configured rank. Rank details follow.' in source
assert 'Current rank · \\($0.display_name)' not in source
assert 'TOP RANK REACHED' not in source
assert 'Loading ranks…' in source
assert 'Loading rank path' in source
assert 'Rank progress couldn’t load.' in source
assert 'detail: loadedOwnerID == nil' in source
assert '"Sign in to view rank progress."' in source
assert '"Check your connection."' in source
assert 'creator.rank-path.retry' in source
assert 'try await CreatorRankPathService.load(accessToken: session.accessToken)' in source
assert 'milestone list below labels every rank' in source
print("Creator rank chart, accessibility, and truthful state checks passed.")
PY
