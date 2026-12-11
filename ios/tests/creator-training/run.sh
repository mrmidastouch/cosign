#!/bin/sh
set -eu

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../../.." && pwd)
view_source="$repo_root/ios/Cosign/Sources/CreatorTrainingView.swift"
nav_source="$repo_root/ios/Cosign/Sources/RoleDeskViews.swift"
community_source="$repo_root/ios/Cosign/Sources/CreatorCommunityView.swift"
deals_source="$repo_root/ios/Cosign/Sources/CreatorDealsView.swift"
ui_test_source="$repo_root/ios/Cosign/UITests/NativeOnboardingFlowUITests.swift"
swift_compiler=$(xcrun --find swiftc)

"$swift_compiler" -parse "$view_source" "$nav_source" "$community_source" "$deals_source" "$ui_test_source"

python3 - "$view_source" "$nav_source" "$community_source" "$deals_source" "$ui_test_source" <<'PY'
from pathlib import Path
import sys

view, nav, community, deals, ui_test = (Path(path).read_text() for path in sys.argv[1:])

for required in (
    'CosignWorkspacePageHeading(title: "Training", detail: nil, isDark: dark)',
    'static let title = "Training is locked."',
    'static let detail = "The Creator video curriculum is still being created. Lessons and quizzes will open when it’s ready."',
    'static let unavailableReason = "Training will unlock when the Creator video curriculum is ready."',
    'static let navigationHint = "The Creator video curriculum is still being created. Lessons and quizzes remain locked."',
    'Image(systemName: "lock.fill")',
    '.accessibilityLabel(CreatorTrainingAvailabilityCopy.accessibilityLabel)',
    '.accessibilityIdentifier("creator-training-availability")',
):
    assert required in view, f"Missing locked Training screen behavior: {required}"

body = view.split("var body: some View", 1)[1].split("private var pageTitle", 1)[0]
assert "if !workspaceHeaderIsPresented {\n                        pageTitle\n                    }" in body, \
    "The Training title should remain in standalone mode and disappear under the shared workspace header."
assert body.count("pageTitle") == 1, "Training should not repeat the title in its shared-header route."

for required in (
    'struct CreatorTrainingLockedNavigationItem: View',
    'Button(action: onSelect)',
    '.accessibilityIdentifier("creator-destination-training")',
    '.accessibilityValue(selected ? "Selected, locked" : "Locked")',
    '.accessibilityHint(CreatorTrainingAvailabilityCopy.navigationHint)',
    'unavailableReason: CreatorTrainingAvailabilityCopy.unavailableReason',
    'if lockedTraining {',
    'Image(systemName: "lock.fill")',
    'case .training:',
    'CreatorTrainingView()',
    'unavailableActionRow(',
    'detail: CreatorTrainingAvailabilityCopy.unavailableReason',
    '.accessibilityIdentifier("creator-training-locked-office")',
):
    assert required in nav, f"Missing locked Training navigation behavior: {required}"

assert 'path = [.training]' in nav, "The locked information screen remains reachable from Training navigation."
destination_routes = nav.split('.navigationDestination(for: Destination.self)', 1)[1]
training_route = destination_routes.split('case .training:', 1)[1].split('case .office:', 1)[0]
assert training_route.count('CreatorTrainingView()') == 1, \
    "Every Creator Training route must land on the one locked status screen."
assert 'CreatorTrainingService' not in training_route
tab = nav.split('struct CosignWorkspaceNavigationTab:', 1)[1].split(
    '/// A locked destination that opens its status page', 1
)[0]
lock_badge = tab.split('if lockedTraining {', 1)[1].split('.accessibilityHidden(true)', 1)[0]
assert '.foregroundStyle(isDark ? CosignTheme.darkInk : CosignTheme.ink)' in lock_badge, \
    "The selected Training icon must keep a visible lock glyph against its light badge."
assert '.background(isDark ? CosignTheme.darkSurface : .white, in: Circle())' in lock_badge, \
    "Keep the approved lock badge surface while correcting its glyph contrast."
assert '.foregroundStyle(tabForeground)' not in lock_badge, \
    "The selected tab's white glyph color must not disappear against the white lock badge."
assert 'Read the campaign guide from review through delivery.' not in nav

for source_name, source in (("Community", community), ("Deals", deals)):
    assert source.count('CreatorTrainingLockedNavigationItem(') == 2, \
        f"Both {source_name} navigation layouts must use the locked Training destination."
    assert 'onOpenTraining ?? {}' in source, \
        f"{source_name} should open only the locked Training information page."

assert nav.count('CreatorTrainingLockedNavigationItem(') >= 6, \
    "Desk, Office, and Wallet navigation layouts must all use the locked Training destination."

for required in (
    'app.buttons["creator-destination-training"]',
    'XCTAssertTrue(trainingDestination.isEnabled',
    '"Locked"',
    'trainingDestination.tap()',
    'app.descendants(matching: .any)["creator-training-availability"]',
    '"Training is locked. The Creator video curriculum is still being created. Lessons and quizzes will open when it’s ready."',
    'Staging Creator Training Locked',
):
    assert required in ui_test, f"Missing focused Training lock UI assertion: {required}"

for invented_content in (
    '"Sample lesson"', '"Demo lesson"', '"Lesson 1"', '"XP"',
    '"streak"', '"progress"', '"Creator campaign guide"', '"CAMPAIGN WORKFLOW"',
):
    assert invented_content.lower() not in view.lower(), \
        f"Training must not invent lessons or present the old campaign guide: {invented_content}"

assert "CreatorTrainingService" not in view
for action in ('Button(', 'Link(', 'NavigationLink(', '.onTapGesture', '.sheet(', '.fullScreenCover('):
    assert action not in view, \
        f"The locked Training screen must not expose lesson or navigation actions: {action}"
print("Creator Training lock, status navigation, and truthful availability checks passed.")
PY
