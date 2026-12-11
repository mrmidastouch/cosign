# ANALYTICS_SOCIAL_INTEGRATIONS

## Truth hierarchy

1. Provider/platform source is authoritative when available.
2. Cosign-derived metrics must identify source/period/attribution.
3. Manual self-reported performance metrics are not allowed.
4. Demo fixtures are never production evidence.

If Cosign numbers disagree with the provider, treat the provider as correct, investigate, and correct Cosign’s ingestion/attribution.

## Brand campaign activity report

The website report shows current application and deliverable states across all brief versions of the selected campaign. It identifies Cosign campaign records as its source and gives the snapshot time. For eligible UGC work it counts stored provider-verified post links per deal and compares publication dates with each pinned brief's own deadline. Links remain historical evidence after a connection is disconnected. Provider engagement, Shop commerce, and Meta attribution metrics are unavailable until their authorized sources and attribution windows are verified.

Campaign assignments and the existing application or delivery review grants control the sections. [Campaign report API contract](27_API_CONTRACTS.md#campaignsgetbrandcampaignactivityreport)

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

## First-party product analytics

Product analytics are separate from provider performance metrics and stay
off until the signed-in account opts in. Events are allowlisted and aggregate:
they record role, route, event type, and rotating request/session identifiers,
not campaign IDs, message IDs, message bodies, Creator identities, or payment
values. Deal-private messages, campaign-room messages, and Creator Circle
messages use separate event names so activity in one conversation type is not
misreported as another. The campaign-room event is implemented locally; its
forward migration must be applied before it can be recorded in Staging.

Creator Office destinations use separate route categories for referrals,
calendar, wallet, performance, rank path, quests, Daily Featured, public
profiles, profile settings, and usage analytics. These categories never include
profile handles, campaign identifiers, or provider account identifiers.
Creator social-account settings and Brand billing/settings/referrals/public
profiles also emit their own bounded categories instead of being counted as
Desk visits.

## Automatic post tracking/content calendar

The iOS Creator Office has a deadline calendar and a manual-to-provider match flow for eligible UGC deals on TikTok, Instagram, and YouTube. Each feed is limited to the exact account selected on the accepted application and provider-verified posts. YouTube reads the selected channel's uploads playlist using the existing `youtube.readonly` grant, then keeps only public videos; it never accepts a pasted URL or client-supplied publish date. The Creator chooses the match; Cosign stores the verified provider URL and publish timestamp, derives whether it was late from the pinned due date, and leaves delivery approval to the Brand. Authorized Brand reviewers can see matched posts in deal review and receive an in-app-only alert for a new match. The alert has no email or push delivery category. YouTube post sync has a separate default-off gate; its migration and Edge Function remain local. Five Edge Function tests and the full ordered migration chain plus rollback-only post-tracking regression pass on disposable PostgreSQL 17; Staging deployment and controlled acceptance remain open.

This is not automatic ingestion or a claim that a post is missing. TikTok returns up to 100 recent public videos; Instagram and YouTube currently scan up to 200 recent provider feed entries. Absence from a snapshot is not proof that no post exists. Scheduled provider polling, automatic calendar/status updates, and campaign post performance metrics remain future implementation work pending provider feasibility, cost, scopes, and coverage guarantees. Never fabricate a match or metric.
