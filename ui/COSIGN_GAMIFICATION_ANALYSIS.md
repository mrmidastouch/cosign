# Creator gamification and circular progress

**Date:** 2026-10-16  
**Source:** Founder direction in chat: add a creator login streak with login rewards, XP/tasks/ranks, and use a circle graph where it fits.

## What the current product supports

- The existing progression currency is **Cosign Credits**. The server derives balances from an immutable, verified activity ledger. Current award events include profile completion, campaign applications, and approved deliverables.
- Rank milestones and award rules are read from server configuration. That configuration is intentionally empty in the current state. The final names and thresholds for the top ranks remain open in `docs/02_BUILD_DECISIONS.md` (`OPEN-004`).
- Daily quests are not live. There are no quest assignment tables or quest RPCs in the current migrations. Both clients truthfully show that quest assignments and awards are unavailable.
- There is no login event, daily deduplication, or streak state in the backend. A client-only streak would be forgeable and could not safely award Credits.
- Shared analytics currently stores friend-sharing consent, but not provider metrics. No analytics donut chart or verified “best fit” score exists. Do not chart consent or invented values as performance data.

## Visual treatment implemented

- **Creator Office → rank progress** now uses a circular indicator when the server returns a next configured milestone. The ring shows verified Credits earned within the current rank interval toward that threshold. The current milestone threshold is the interval start; if the creator has not reached the first rank, the interval starts at zero. The server balance and configured thresholds are its only inputs.
- Keep the ring absent when there is no configured rank path or next threshold. Retain the existing clear “not configured” state.
- Keep daily quest cards in Creator Office and the dedicated quest page, with the existing “not live” state until assignments and rewards are server-backed.
- For analytics, keep the circle chart reserved for a specific verified provider metric and period once a source exists. No production segments or “best fit” score can be populated from current data.

## Decisions and backend work before login rewards go live

1. Confirm whether login awards use **Cosign Credits** (recommended for one progression currency) or a separate XP balance.
2. Set the award amount and define a qualifying login, the day boundary/time zone, repeat-login deduplication, missed-day reset/grace behavior, and whether the streak adds a bonus.
3. Add an authenticated, server-owned and idempotent login-day/streak event path. Only the server may issue the ledger award; clients should read the resulting streak and balance.
4. Before turning quests live, define each quest’s verifiable completion event and award. Provider-dependent targets wait for provider data.
5. Define the analytics metric, source, and period meant by “best fit” before adding a chart to analytics.

## Implementation boundary

Visual improvements may use existing configured rank data now. New login awards, live quest behavior, and analytics scoring require the decisions and backend contracts above. This note does not change a founder decision or enable a feature gate.
