# Cosign design system — implementation baseline

**Date:** 2026-10-16  
**Scope:** Web and native iOS visual foundation for the redesign.  
**Reference:** `COSIGN_REWORK_ANALYSIS_V2.md`, the generated mockups in this folder, and the existing Cosign palette and product contracts.

## Shared visual tokens

| Token | Light | Dark | Use |
|---|---|---|---|
| Canvas | `#F7F6FB` | `#0E0D12` | Main page background |
| Surface | `#FFFFFF` | `#24212C` | Cards, sheets, fields |
| Soft surface | `#F0EFF6` | `#201D27` | Quiet grouping and input backgrounds |
| Lavender wash | `#EAE5F8` | `#342A4B` | Selected states and restrained background glow |
| Purple | `#725DDF` | `#C8B9FF` | Primary action and active navigation |
| Deep purple | `#5E49C2` | `#D2C5FF` | Text/icon accents and pressed states |
| Primary text | `#17151C` | `#F4F0FA` | Headings and key values |
| Secondary text | `#676370` | `#C0BACA` | Supporting copy and metadata |
| Border | `#E8E5EE` | `#45404F` | Card, field, and divider edges |

Use the system UI font stack so iOS and macOS feel native and the web remains broadly available. Use a compact hierarchy: metadata 12–13px, body 14–16px, card headings 16–20px, page headings 28–40px. Let the viewport and Dynamic Type scale the display range instead of clipping or forcing short lines.

## Layout and shape

- Spacing scale: `4, 8, 12, 16, 24, 32, 40, 48` points/pixels. Use 16–20 for mobile content insets, 14–18 for card padding, and 24–32 between major sections.
- Radius scale: 12 for fields and compact controls, 16 for information cards, 22–28 for featured cards and sheets, and fully rounded for pills and primary CTAs.
- Use a subtle border before a shadow. Reserve stronger glow and depth for the hero, primary next step, floating mobile navigation, and active selections.
- Keep content in normal document/scroll flow. Floating controls must respect device/browser safe areas and leave enough scroll clearance beneath them.

## Material and card rules

- Light pages use a pale lavender-white canvas. Dark mode uses deep neutral charcoal with lavender accents.
- Glass is a selective treatment for navigation, toolbars, role selection, and featured surfaces. Pair blur with an opaque fallback fill, a visible edge, and text contrast that does not depend on the pixels behind it.
- Keep ordinary informational cards quieter and flatter. Do not make every card translucent or elevated.
- Present the next useful action first, then the related status, then supporting detail. Preserve the complete information and workflow, even when the desktop composition becomes denser.

## Controls and status

- Primary CTA: solid Cosign purple with white text in light mode and a high-contrast lavender treatment in dark mode. Secondary CTA: surface fill with a clear border. Tertiary actions are links.
- Inputs are light/dark surface fields with a 12px radius, visible labels, clear focus ring, and at least a 44px target height. Keep labels outside the field when space allows.
- Chips and badges use short, readable labels. TikTok Shop, UGC, and Meta Ads keep distinct accent cues in addition to text; never use color as the only distinction.
- Empty, loading, error, locked, and unavailable states explain what is happening and offer retry/help only when that action exists. Never substitute sample data or claim an unconfigured integration is live.

## Navigation

- Creator always exposes Desk, Board, Community, Deals, Training, and Office directly.
- Brand always exposes Desk, Campaigns, Creators, Contracts, and Inbox directly.
- Mobile uses a compact glass bottom bar with icons and text labels, safe-area spacing, and a distinct selected surface. Desktop uses a refined vertical rail with the same destinations and ordering.
- Disabled or gated destinations remain visible only where current product requirements call for them; labels explain their state without implying a working route.

## Accessibility and motion

- Keep keyboard focus visible, color contrast legible, VoiceOver labels meaningful, and interactive targets at least 44px/points where the platform supports it.
- Support Dynamic Type, text zoom, narrow widths, long names, and multiline labels. Avoid fixed-height text cards and ellipsis for key status or action labels.
- Use short transitions for selection, sheets, and navigation. Honor `prefers-reduced-motion` and iOS Reduce Motion.

## Implementation mapping

- Web base variables live in `web/src/app/globals.css`; role-desk values and their dark/system overrides are scoped to `.role-desk`.
- Native colors and reusable appearance primitives live in `ios/Cosign/Sources/CosignTheme.swift`.
- This document is the shared vocabulary. Platform components may adapt sizes and navigation mechanics while keeping the same color, status, and hierarchy rules.
