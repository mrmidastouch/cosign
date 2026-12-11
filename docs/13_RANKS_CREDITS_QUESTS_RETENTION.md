# RANKS_CREDITS_QUESTS_RETENTION

## Current creator progression direction

The founder delegated final Creator rank thresholds to implementation. The top Creator target is 5,000 Cosign Credits, earned through the server-verified progression ledger. Both top ranks unlock private invite-only campaign access; ranks do not use follower counts, views, paid placement, or private performance data.

Final ladder: Starter 0 → Rising 250 → Trusted 750 → Proven 1,500 → Standout 2,500 → Featured 3,500 → Icon 5,000. Featured and Icon unlock private invite-only campaign access. Migration `20261030000200_creator_top_rank_thresholds.sql` seeds those final server-side milestones.

## Daily quests

Creator receives 3–4 quests/day. Two or three can come from a recurring pool; one rotating side quest changes the mix. Awards are small and paid once for the assigned target, not per unlimited repetition.

Reference quest directions:
- Check real metrics once/day: small configurable reward.
- Apply to two good-fit open campaigns: small reward, one award after target.
- Post today: one or two verified public posts; +5 total for the assigned target, no extra for more.
- Reply to two different active brands: distinct conversations required.
- Training quest: do not assign until Training actually launches.

## Credits ledger

Server-controlled immutable ledger with source event IDs, account role, amount, reason, date, pending/void/reversal entries, and deterministic balance derivation. Never trust client button taps as proof.

## Brand progression

Creator rules do not automatically apply to brands. Brand credits/rank rules remain open. If introduced, they should reward quality behavior such as complete briefs, timely feedback/payment, and reliable campaign operations rather than creator tasks.

## Retention principles

Retention should come from useful work state: next campaign action, message, contract, due item, payment availability, rank/quest progress, relevant opportunity. Avoid fake streak pressure or meaningless badges.
