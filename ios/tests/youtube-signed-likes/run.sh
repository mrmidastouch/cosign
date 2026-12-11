#!/bin/sh
set -eu
repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../../.." && pwd)
test_dir=$(mktemp -d "${TMPDIR:-/tmp}/cosign-youtube-signed.XXXXXX")
trap 'rm -rf "$test_dir"' EXIT HUP INT TERM
python3 - "$repo_root/ios/Cosign/Sources/CreatorPerformanceService.swift" "$test_dir/Parser.swift" <<'PY'
from pathlib import Path
import sys
source = Path(sys.argv[1]).read_text()
def section(start, end):
    return source[source.index(start):source.index(end, source.index(start))]
row = section('private struct CreatorYouTubePerformanceRow:', 'private struct CreatorYouTubePerformanceRefreshParameters:').replace('private struct CreatorYouTubePerformanceRow:', 'struct CreatorYouTubePerformanceRow:')
models = section('struct CreatorYouTubePerformanceVideo:', 'enum CreatorYouTubeConnectionStatusPolicy {')
error = section('enum CreatorYouTubePerformanceServiceError:', 'enum CreatorYouTubePerformanceRefreshPolicy {')
service = section('enum CreatorYouTubePerformanceService {', 'private struct CreatorInstagramPerformanceRow:')
parser = service[service.index('    private static func parse('):]
parser = parser.replace('    private static func parse(', '    static func parse(', 1)
Path(sys.argv[2]).write_text('import Foundation\n' + row + models + error + 'enum CreatorYouTubePerformanceParserFixture {\n' + parser)
PY
swiftc "$test_dir/Parser.swift" "$repo_root/ios/tests/youtube-signed-likes/main.swift" -o "$test_dir/test"
"$test_dir/test"
