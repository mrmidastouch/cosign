# WEB_IA_ROUTE_MAP

Website route map. The [acceptance checklist](../web/QA_CHECKLIST.md#web-route-reconciliation) records which workflows were exercised and which preview, provider, and release gates are still open.

| Route | Access | Purpose |
|---|---|---|
| `/` | public | Marketing home |
| `/creators` | public | Creator marketing |
| `/brands` | public | Brand marketing |
| `/how-it-works` | public | How it works |
| `/campaigns` | public | Published campaign directory |
| `/campaigns/[id]` | public | Published campaign brief |
| `/profiles/[handle]` | public | Published Creator profile |
| `/support` | public | Support/help |
| `/contact` | public | Contact |
| `/privacy` | public | Pre-launch status; final Privacy Policy not published |
| `/terms` | public | Pre-launch status; final Terms not published |
| `/community-guidelines` | public | Pre-launch status; final safety policy not published |
| `/account-deletion` | public | Pre-launch deletion status; not a deletion workflow or final retention policy |
| `/app` | authenticated | Workspace router |
| `/app/creator/desk` | creator | Creator Desk |
| `/board`, `/board/campaigns/[id]` | creator, gated | Board and exact version of the brief or application |
| `/app/creator/community` | creator | Community |
| `/deals`, `/deals/[id]` | creator who owns the deal | Deals and the pinned deal workspace |
| `/deals/[id]/messages`, `/deals/[id]/room` | authorized Creator, gated | Private deal messages and campaign room |
| `/notifications` | creator, gated | Role-scoped feed and exact notification links |
| `/app/creator/training` | creator | Training |
| `/app/creator/office` | creator | Office |
| `/app/creator/office/rank-path` | creator, gated | Configured verified rank path |
| `/app/creator/office/wallet` | creator, gated | Wallet availability and payout status |
| `/app/creator/office/quests` | creator, gated | Daily quest availability; assignments remain offline |
| `/app/creator/office/referrals` | creator | Referral code, attributed accounts, reward history, and gated claims |
| `/app/brand/desk` | brand | Brand Desk |
| `/app/brand/referrals` | brand | Referral code, attributed accounts, reward history, and gated claims |
| `/app/brand/billing` | authenticated Brand owner, gated | Billing & plan; funding remains unavailable until a processor is selected |
| `/app/partner` | provisioned Partner, default-off preview | Read assigned Brand and campaign summaries |
| `/brand/campaigns` | brand | Campaigns |
| `/brand/campaigns/[id]`, `/brand/campaigns/[id]/edit` | Brand owner or authorized teammate, gated | Campaign overview and editor |
| `/brand/campaigns/[id]/report` | Brand owner or teammate with exact campaign viewing access, default-off preview | Current campaign activity across brief versions, with separate grants for application and delivery totals |
| `/brand/campaigns/[id]/applicants`, `/brand/campaigns/[id]/applicants/[applicationId]` | Brand owner or reviewer assigned to the campaign, gated | Queue and exact application with pinned brief |
| `/brand/creators` | brand, gated | Creator discovery |
| `/brand/contracts` | brand | Contracts |
| `/brand/inbox` | brand | Inbox |
| `/brand/inbox/[id]`, `/brand/inbox/room/[id]` | authorized Brand member, gated | Private deal conversation and campaign room |
| `/brand/notifications` | brand, gated | Brand workspace entry to the role-scoped notification feed |
| `/agreements/[dealId]/[version]` | authorized deal party | Exact signed agreement version |
| `/settings/account`, `/settings/appearance`, `/settings/notifications` | authenticated, with applicable role and preview checks | Account export and review-only requests, appearance, and notification preferences |
| `/app/support` | authenticated requester | Private support cases and exact case links |
| `/staff` | staff | Operator console |
| `/staff/analytics` | staff | Staff analytics |
| `/staff/reports` | staff with report-review capability | Review private Creator safety reports |
| `/staff/deal-disputes` | active Staff with `staff_access:manage` and AAL2 | Review private completion disputes and record decisions |
| `/staff/support` | staff with support-review capability | Review support cases |
| `/staff/audit` | staff with audit_trail:read capability and AAL2 | Read operational event summaries without private details |
| `/staff/access` | staff with staff_access:manage capability and AAL2 | Manage existing confirmed Staff identities and permission-scoped roles |
| `/staff/partners` | Staff with `staff_access:manage` and AAL2, default-off preview | Grant or revoke Partner access and manage Brand assignments |
| `/staff/referrals` | staff with referral_program:review capability and AAL2; route flag off by default | Configure referral launch timing and refund/dispute hold; audited, versioned, and disable-only after first activation |

## Route security

Public routes contain only intended public data. Authenticated routes enforce server-side session and workspace authorization. Staff route requires staff capability, not a hidden pathname. Private campaign/deal/message URLs never become public just because the ID is known.

## App links

Use Associated Domains/universal links when configured. A public campaign/profile link may open iOS if installed. A private link authenticates then checks access before revealing content.

Website sign-in retains the private path and query. Known workspace sections, including Brand Deliverables and Creator Agreement, also survive the sign-in handoff. The destination still verifies the signed-in role and record access. [Sign-in return evidence](../web/QA_CHECKLIST.md#sign-in-return-to-private-sections)
