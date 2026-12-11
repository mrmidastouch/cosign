#!/bin/sh
set -eu

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
source="$repo_root/ios/Cosign/Sources/CreatorDailyFeaturedPreferenceView.swift"
test_dir=$(mktemp -d "${TMPDIR:-/tmp}/cosign-daily-featured.XXXXXX")
trap 'rm -rf "$test_dir"' EXIT HUP INT TERM

swift_compiler=$(xcrun --find swiftc)
macos_sdk=$(xcrun --sdk macosx --show-sdk-path)
macos_version=$(xcrun --sdk macosx --show-sdk-version)
host_arch=$(uname -m)
"$swift_compiler" -parse "$source"

{
  printf '%s\n' 'import Foundation'
  sed -n '/^enum CreatorDailyFeaturedDay {/,/^}/p' "$source"
  sed -n '/^struct CreatorDailyFeaturedProfile:/,/^enum CreatorDailyFeaturedPreferenceError:/p' "$source" | sed '$d'
} > "$test_dir/CreatorDailyFeaturedProfile.swift"

"$swift_compiler" \
  -sdk "$macos_sdk" \
  -target "$host_arch-apple-macosx$macos_version" \
  -module-cache-path "$test_dir/module-cache" \
  "$test_dir/CreatorDailyFeaturedProfile.swift" \
  "$repo_root/ios/Cosign/Tests/CreatorDailyFeaturedProfileTests.swift" \
  -o "$test_dir/daily-featured-profile-tests"
"$test_dir/daily-featured-profile-tests"

python3 - "$source" <<'PY'
from pathlib import Path
import re
import sys

source = Path(sys.argv[1]).read_text()
service = source.split("enum CreatorDailyFeaturedPreferenceService {", 1)[1].split(
    "struct CreatorDailyFeaturedPreferenceView: View {", 1
)[0]
cards = source.split("private func featuredProfileLink(", 1)[1].split(
    "private var rotationDetails", 1
)[0]
rotation = source.split("@MainActor private func refreshForDailyRotation()", 1)[1].split(
    "@MainActor private func watchAuthChanges()", 1
)[0]

assert '.rpc("list_daily_featured_creators")' in service
assert 'session.user.id == expectedOwnerID' in service
assert service.count('CosignBackend.client(accessToken: session.accessToken)') == 1, \
    'All Daily Featured RPCs must share a client pinned to the captured session token.'
assert service.count('context.requestClient') == 3, \
    'Preference, profile-list, and opt-in RPCs must use the pinned request client.'
assert service.count('try await verifyOwner(context, expectedOwnerID: expectedOwnerID)') == 3, \
    'Each Daily Featured response must be rejected if the active owner changes.'
assert 'context.authClient.auth.user().id' in service
assert 'let requestClient = try CosignBackend.client(accessToken: session.accessToken)' in service
assert 'profiles.count <= 3' in service
assert 'profiles.allSatisfy(\\.isValid)' in service
assert 'Set(profiles.map(\\.handle)).count == profiles.count' in service
assert '.rpc("set_my_daily_featured_preference"' in service
assert 'Button { onOpenProfile(profile.handle) } label:' in cards, \
    'Featured Creator cards must route the selected handle through the owning workspace navigation callback.'
assert 'Opens this Creator’s published profile' in cards
assert 'featuredProfilesSection' in source
assert 'Text("Loading featured profiles…")' in source
assert 'No Creator profiles are available for today’s feature yet.' in source
assert 'Today’s featured profiles couldn’t load.' in source
assert 'creator-daily-featured-profiles-retry' in source
assert 'creator-daily-featured-opt-in' in source
assert 'creator-daily-featured-retry' in source
assert 'ForEach(featuredProfiles)' in source
day_change_refresh = re.compile(
    r"if ownerID != nil,\s*featuredUTCDay != CreatorDailyFeaturedDay\.key\(for: Date\(\)\)"
    r"\s*\{\s*await load\(\)"
)
assert 'while scenePhase == .active, !Task.isCancelled' in rotation
assert len(day_change_refresh.findall(rotation)) == 2, \
    'The active page must reload when the UTC day changes, both before and after sleeping to the next boundary.'
assert 'CreatorDailyFeaturedDay.nextBoundary(after: Date())' in rotation
assert 'Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))' in rotation
assert 'guard scenePhase == .active, !Task.isCancelled else { return }' in rotation
assert 'featuredUTCDay = requestedUTCDay' in source
assert '.task(id: scenePhase == .active) { await refreshForDailyRotation() }' in source
assert 'followers' not in cards.lower() and 'views' not in cards.lower()
assert 'sample' not in cards.lower() and 'placeholder' not in cards.lower()
print("Daily featured Creator browse, pinned owner requests, navigation, and state checks passed.")
PY
