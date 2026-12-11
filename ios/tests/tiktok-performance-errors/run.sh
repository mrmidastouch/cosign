#!/bin/sh
set -eu

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../../.." && pwd)
service_source="$repo_root/ios/Cosign/Sources/CreatorPerformanceService.swift"
performance_view="$repo_root/ios/Cosign/Sources/CreatorPerformanceView.swift"
calendar_view="$repo_root/ios/Cosign/Sources/CreatorCampaignCalendarView.swift"
swift_compiler=$(xcrun --find swiftc)
macos_sdk=$(xcrun --sdk macosx --show-sdk-path)
macos_version=$(xcrun --sdk macosx --show-sdk-version)
host_arch=$(uname -m)
test_dir=$(mktemp -d "${TMPDIR:-/tmp}/cosign-tiktok-performance-errors.XXXXXX")
trap 'rm -rf "$test_dir"' EXIT HUP INT TERM

"$swift_compiler" -parse "$service_source" "$performance_view" "$calendar_view"

python3 - "$service_source" "$performance_view" "$calendar_view" \
    "$repo_root/ios/tests/tiktok-performance-errors/CreatorPerformanceRefreshFailurePolicyTests.swift" \
    "$test_dir/extracted.swift" <<'PY'
from pathlib import Path
import sys

service_path, performance_path, calendar_path, test_path, output_path = map(Path, sys.argv[1:])
service = service_path.read_text()
performance = performance_path.read_text()
calendar = calendar_path.read_text()

def declaration(source, start):
    first = source.index(start)
    open_brace = source.index('{', first)
    depth = 0
    for index in range(open_brace, len(source)):
        if source[index] == '{':
            depth += 1
        elif source[index] == '}':
            depth -= 1
            if depth == 0:
                return source[first:index + 1]
    raise AssertionError(f'Unclosed declaration: {start}')

account_header = declaration(performance, 'private struct CreatorPerformanceAccountHeader<')
metric_columns = declaration(performance, 'private func creatorPerformanceMetricColumns(')
assert 'if isAccessibilitySize {' in account_header and \
       'VStack(alignment: .leading, spacing: 8)' in account_header and \
       'action.frame(maxWidth: .infinity, minHeight: 44)' in account_header and \
       'HStack(alignment: .top, spacing: compactSpacing)' in account_header, \
    'Performance account identity and refresh controls must stack at accessibility sizes while preserving the compact row.'
assert 'let count = isAccessibilitySize ? 1 : 2' in metric_columns and \
       'Array(repeating: GridItem(.flexible()), count: count)' in metric_columns, \
    'Performance metrics must use a full-width column at accessibility sizes and retain two columns otherwise.'
assert performance.count('CreatorPerformanceAccountHeader(\n') == 3 and \
       performance.count('.lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)') == 2 and \
       performance.count('creatorPerformanceMetricColumns(\n                    isAccessibilitySize: dynamicTypeSize.isAccessibilitySize') == 2, \
    'TikTok, YouTube, and Instagram account cards must use the responsive header and metric-value layouts.'

policy = '\n\n'.join((
    declaration(service, 'struct CreatorPerformanceSnapshotPayload: Equatable {'),
    declaration(service, 'enum CreatorPerformanceRefreshContext: Equatable {'),
    declaration(service, 'enum CreatorPerformanceServiceError: Error, Equatable {'),
    declaration(service, 'enum CreatorPerformanceRefreshFailurePolicy {'),
))
output_path.write_text('import Foundation\n\n' + policy + '\n\n' + test_path.read_text())

assert 'catch let FunctionsError.httpError(_, data)' in service
assert 'CreatorPerformanceRefreshFailurePolicy.serviceError(for: failure?.error ?? "")' in service
parse_section = service.split('private static func parse(', 1)[1].split('private static func parseDate(', 1)[0]
assert 'if row.snapshotPayload.isEmpty {' in parse_section
assert parse_section.index('if row.snapshotPayload.isEmpty {') < parse_section.index('guard row.has_video_list_scope,')
assert 'serviceError.recoveryMessage(context: .performance)' in performance
assert 'performanceError.recoveryMessage(context: .campaignPosts)' in calendar
assert 'campaignDealID: dealID' in calendar
assert 'action = campaignDealID == nil ? "refresh" : "refresh_campaign_posts"' in service
assert 'receipt.deal_id == campaignDealID && receipt.connection_id == connectionID' in service
assert 'case "campaign_post_tracking_unavailable": .campaignSelectionUnavailable' in service
calendar_refresh = declaration(calendar, '@MainActor private func refresh(_ connectionID: UUID')
assert '!accessDenied else { return }' in calendar_refresh
assert 'performanceError.recoveryMessage(context: .campaignPosts)' in calendar_refresh
assert 'platform == "tiktok", performanceError?.confirmsAuthorizationLoss == true' in calendar_refresh
assert calendar_refresh.index('rows.removeAll { $0.connection_id == connectionID && !$0.isLinked && $0.hasPost }') \
       < calendar_refresh.rindex('await reload()')
performance_failure = declaration(performance, 'private func handleRefreshFailure(')
assert 'if serviceError.confirmsAuthorizationLoss' in performance_failure
assert performance_failure.index('accounts.removeAll { $0.id == connectionID }') \
       < performance_failure.index('await reload(expectedOwnerID: identity.ownerID)') \
       < performance_failure.index('guard operationID == requestID, ownerID == identity.ownerID')
assert performance.count('await handleRefreshFailure(') == 2
assert 'Text(NativeYouTubeConnectionService.isPerformanceConfigured' in performance
assert 'Reports refresh when you open this page if they’re more than six hours old.' in performance
assert 'Existing reports remain visible, but refresh is off in this build.' in performance
for platform in ("tiktok", "youtube"):
    identifier = f'creator-performance-expand-{platform}-'
    position = performance.index(f'.accessibilityIdentifier("{identifier}')
    button = performance[performance.rfind('Button {', 0, position):position]
    assert '.frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)' in button and \
        '.contentShape(Rectangle())' in button, \
        f"{platform} Show all/fewer videos control must retain a full-width 44pt hit target."
PY

"$swift_compiler" \
    -parse-as-library \
    -sdk "$macos_sdk" \
    -target "$host_arch-apple-macosx$macos_version" \
    -module-cache-path "$test_dir/module-cache" \
    "$test_dir/extracted.swift" \
    -o "$test_dir/tiktok-performance-error-policy-tests"
"$test_dir/tiktok-performance-error-policy-tests"
