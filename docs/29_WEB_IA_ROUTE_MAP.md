# WEB_IA_ROUTE_MAP

Suggested route map. Exact framework/router implementation may vary; authorization semantics may not.

| Route | Access | Purpose |
|---|---|---|
| `/` | public | Marketing home |
| `/creators` | public | Creator marketing |
| `/brands` | public | Brand marketing |
| `/how-it-works` | public | How it works |
| `/support` | public | Support/help |
| `/contact` | public | Contact |
| `/privacy` | public | Pre-launch status; final Privacy Policy not published |
| `/terms` | public | Pre-launch status; final Terms not published |
| `/community-guidelines` | public | Pre-launch status; final safety policy not published |
| `/account-deletion` | public | Pre-launch deletion status; not a deletion workflow or final retention policy |
| `/app` | authenticated | Workspace router |
| `/app/creator/desk` | creator | Creator Desk |
| `/app/creator/board` | creator | Board |
| `/app/creator/community` | creator | Community |
| `/app/creator/deals` | creator | Deals |
| `/app/creator/training` | creator | Training |
| `/app/creator/office` | creator | Office |
| `/app/creator/office/rank-path` | creator, gated | Configured verified rank path |
| `/app/creator/office/wallet` | creator, gated | Wallet availability and payout status |
| `/app/creator/office/quests` | creator, gated | Daily quest availability; assignments remain offline |
| `/app/brand/desk` | brand | Brand Desk |
| `/app/brand/billing` | authenticated Brand owner, gated | Billing & plan; funding remains unavailable until a processor is selected |
| `/brand/campaigns` | brand | Campaigns |
| `/brand/creators` | brand | Creators/Applicants |
| `/brand/contracts` | brand | Contracts |
| `/brand/inbox` | brand | Inbox |
| `/staff` | staff | Operator console |
| `/staff/reports` | staff with report-review capability | Review private Creator safety reports |

## Route security

Public routes contain only intended public data. Authenticated routes enforce server-side session and workspace authorization. Staff route requires staff capability, not a hidden pathname. Private campaign/deal/message URLs never become public just because the ID is known.

## App links

Use Associated Domains/universal links when configured. A public campaign/profile link may open iOS if installed. A private link authenticates then checks access before revealing content.
