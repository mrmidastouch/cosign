#!/bin/sh
set -eu

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
source="$repo_root/ios/Cosign/Sources/BrandCreatorDiscoveryView.swift"
chart=$(awk '
    /^private struct CosignCreatorFitChart: View/ { inside = 1 }
    inside { print }
    inside && /^}$/ { exit }
' "$source")

require_chart_text() {
    if ! printf '%s\n' "$chart" | grep -Fq "$1"; then
        printf 'Missing fit-chart contract: %s\n' "$1" >&2
        exit 1
    fi
}

# This display is a 100-point estimate, not a percentage. Keep the circular
# segments tied to the 50/35/15 inputs, with dashed tracks for missing inputs.
require_chart_text '(0.50, 50, campaignTypePoints'
require_chart_text '(0.35, 35, nichePoints'
require_chart_text '(0.15, 15, experiencePoints'
require_chart_text 'let gap: CGFloat = 0.09'
require_chart_text 'let segmentSweep = fullSweep * source.weight'
require_chart_text 'startAngle: cursor + gap / 2'
require_chart_text 'sweepAngle: max(0, segmentSweep - gap)'
require_chart_text 'progress: completion'
require_chart_text 'segment.startAngle + segment.sweepAngle'
require_chart_text 'clockwise: true'
require_chart_text 'segment.available'
require_chart_text 'Canvas { context, canvasSize in'
require_chart_text 'dash: segment.available ? [] :'
require_chart_text 'segment.sweepAngle * segment.progress'
require_chart_text 'lineCap: .butt'
butt_caps=$(printf '%s\n' "$chart" | grep -F -c 'lineCap: .butt' || true)
if [ "$butt_caps" -ne 2 ]; then
    printf '%s\n' 'Fit chart track and earned arcs must both end at their weighted sector boundaries.' >&2
    exit 1
fi
require_chart_text 'context.fill(marker, with: .color(segment.color))'
require_chart_text 'guard segment.available, segment.progress > 0 else { continue }'
require_chart_text 'Circle().strokeBorder('
require_chart_text 'total == nil ? "N/A" : "/100"'
require_chart_text 'max(8, size * 0.11)'
require_chart_text 'if size >= 72'
require_chart_text 'for tick in 0..<10'
require_chart_text 'let major = tick == 0 || tick == 5'

if printf '%s\n' "$chart" | grep -Fq 'Circle().trim'; then
    printf '%s\n' 'Fit chart should retain segmented Canvas arcs, not a generic progress ring.' >&2
    exit 1
fi
if printf '%s\n' "$chart" | grep -Fq 'axisAngle'; then
    printf '%s\n' 'Fit chart should use a circular score visualization.' >&2
    exit 1
fi

grep -Fq 'Estimated profile-to-brief fit: \($0) of 100 points.' "$source"
grep -Fq '.accessibilityLabel(score.accessibleBreakdown)' "$source"
grep -Fq 'Verified performance is not included.' "$source"
grep -Fq 'This estimate compares saved Creator profile details with the published brief. It does not include verified performance.' "$source"
grep -Fq 'detail.score.total == nil ? "Fit unavailable" : "Brief fit"' "$source"
grep -Fq 'var total: Int? {' "$source"
grep -Fq 'guard missingInputs.isEmpty else { return nil }' "$source"
grep -Fq 'These categories remain unavailable and are not scored as zero.' "$source"
grep -Fq 'niche fit is unavailable because no niches are saved' "$source"
grep -Fq 'experience fit is unavailable because no matchable experience terms are saved' "$source"

printf '%s\n' 'Brand Creator fit chart contracts passed.'
