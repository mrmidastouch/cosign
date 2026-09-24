# ANALYTICS_SOCIAL_INTEGRATIONS

## Truth hierarchy

1. Provider/platform source is authoritative when available.
2. Cosign-derived metrics must identify source/period/attribution.
3. Manual self-reported performance metrics are not allowed.
4. Demo fixtures are never production evidence.

If Cosign numbers disagree with the provider, treat the provider as correct, investigate, and correct Cosign’s ingestion/attribution.

## Account concepts

- Connected account: creator authorized/verified ownership when provider permits.
- Featured account: creator intentionally exposes it on profile.
- Deal-tracking account: attached to a specific application/deal for scoped tracking.

These are not interchangeable. Deal accounts never become featured automatically.

## TikTok Shop

Expected private deal analysis may include linked Shop identity, product/videos, GMV, orders/items, commission, views/conversion where provider access allows. At launch commission entry may remain brand-entered. Partner/API access is an open dependency.

## UGC

The brief defines whether the creator posts to an existing account, a deal-specific/dedicated account, a brand-authorized account, or merely delivers content. Track only actual/required accounts and posts. If content is not public, do not manufacture public view metrics.

## Meta Ads

Track approved creative/version, permission/authorization where applicable, ad/creative IDs, spend/impressions/clicks/purchases/return and attribution window only when the authorized Meta data supports it. Meta deals do not use TikTok accounts unless a separate explicit campaign requirement exists outside the Meta ad workflow.

## Multi-account deal behavior

Multiple accounts of the same platform may be attached only when the deal/brief requires them; it is not the default. Account selection must be explicit and scoped.

## Disconnect behavior

Keep previously synced values with `Disconnected` label and last-sync timestamp. Prompt reconnect. Fall back to submitted content link for whatever can still be verified. Do not continue presenting stale values as live.

## Data states

- connected / healthy
- sync pending
- sync delayed
- disconnected
- permission revoked
- provider unavailable
- metric unavailable
- historical snapshot
- discrepancy under reconciliation

## Automatic post tracking/content calendar

Planned future direction. Data models and adapter boundaries should support it, but do not build a costly or fake tracker before provider feasibility and cost are known.
