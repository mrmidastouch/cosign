# ACCESSIBILITY_IOS_QUALITY

## Native quality bar

Cosign should feel native rather than like HTML wrapped in a phone frame. Preserve design identity while using SwiftUI-safe areas, keyboard avoidance, platform navigation/sheets where appropriate, haptics selectively, and smooth short transitions.

## Required checks
- Minimum comfortable touch targets; use 44×44 pt as baseline for interactive hit area.
- Dynamic Type support without clipped bottom tabs or overlapping labels.
- VoiceOver labels/hints for icon-only controls, rank art, avatars, campaign type badges, status indicators, and charts.
- Do not communicate success/error/campaign type using color alone.
- Reduce Motion support for entrance/transitions/reward effects.
- Adequate contrast in light and dark modes.
- Keyboard never covers required input/CTA; forms preserve scroll position.
- Large-content/small-device testing at common iPhone widths.
- No fixed HTML-like heights that collapse chat bubbles/text.
- Every sheet/modal has an obvious close/back path and interactive dismissal policy appropriate to unsaved work.
- Safe-area aware stable header and bottom bar; scrolling cards never bleed under them in an unreadable way.

## iOS-only initial mobile scope
Do not create Android abstractions/UI solely for hypothetical parity. Shared domain/backend contracts should remain platform-neutral where reasonable, but the mobile UI implementation is iOS-first.
