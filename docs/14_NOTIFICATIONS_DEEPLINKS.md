# NOTIFICATIONS_DEEPLINKS

## Rules

- Creator and Brand event feeds are role-specific; do not mirror a generic feed.
- Every notification stores recipient, event type, object/campaign context, unread/read state, created time, delivery outcomes, and deep link.
- Push copy must match actual payment/contract/application state.
- Creator receives no ongoing pending/pass application notification under current founder direction.
- Badge counts must reconcile across devices.
- Global push toggle plus category preferences; legally/security-important communication may still use appropriate email.
- Deduplicate repeated webhook/retry events.
- Quiet hours should suppress non-urgent push when product supports them, while in-app events still exist.

## Delivery preferences

- Preferences are owner-scoped and separate for Creator and Brand feeds.
- The global push setting defaults off; category preferences default on and take effect only after the user enables push.
- Creator categories are Campaigns, Deals, Payments, Community, Progression, and Support. Brand categories are Campaigns, Deals, Payments, and Support. Event producers map to these categories by the event matrix above.
- These settings affect optional push only. In-app notifications and unread badges remain available. Security/account communications and email delivery use their separately configured rules.
- Push transport and device registration are not configured yet. Saving a preference records the user's choice; it does not claim that a push was sent or delivered.

## Event matrix

| Role | Event | Example intent | Push | In-app | Email | Deep link |
|---|---|---|---|---|---|---|
| Creator | brand_outreach | Brand reached out | Yes | Yes | Optional email | Campaign-scoped private thread/offer |
| Creator | application_accepted | You were accepted | Yes | Yes | Optional email | Deal/contract or campaign thread |
| Creator | contract_sent | Contract ready to review | Yes | Yes | Optional email | Contract detail |
| Creator | contract_changed | Terms changed; review again | Yes | Yes | Optional email | New contract version |
| Creator | contract_signed | Contract signed | Optional | Yes | No | Deal workspace |
| Creator | campaign_due_soon | Deliverable due soon | Yes | Yes | No | Deliverable/deal |
| Creator | revision_requested | Revision requested | Yes | Yes | Optional email | Deliverable revision |
| Creator | deliverable_approved | Deliverable approved | Optional | Yes | No | Deal workspace |
| Creator | payment_submitted | Payment submitted | Yes | Yes | Optional email | Wallet transaction |
| Creator | payment_pending | Payment is clearing | Optional | Yes | No | Wallet transaction |
| Creator | payment_available | Funds available | Yes | Yes | Optional email | Wallet |
| Creator | withdrawal_completed | Withdrawal completed | Yes | Yes | Optional email | Withdrawal detail |
| Creator | withdrawal_failed | Withdrawal failed | Yes | Yes | Optional email | Withdrawal retry/help |
| Creator | payment_overdue | Brand payment overdue | Yes | Yes | Optional email | Deal payment section |
| Creator | friend_request | Friend request | Optional | Yes | No | Request |
| Creator | friend_accepted | Friend request accepted | Optional | Yes | No | Friend profile/chat |
| Creator | creator_friend_message | Friend sent a private message | Not configured | Yes | Not configured | Exact friend conversation |
| Creator | circle_invite | Circle invite | Optional | Yes | No | Creator Community invitation |
| Creator | circle_mention | Circle mention/reply | Configurable | Yes | No | Exact message |
| Creator | rank_unlocked | New rank unlocked | Yes | Yes | No | Rank path |
| Creator | quest_completed | Quest complete | Configurable | Yes | No | Quest list |
| Brand | new_application | New applicant | Yes | Yes | Optional email | Exact campaign applicant |
| Brand | creator_reply | Creator replied | Configurable | Yes | No | Exact campaign 1:1 |
| Brand | contract_signed | Creator signed | Yes | Yes | Optional email | Contract/deal |
| Brand | deliverable_submitted | Deliverable submitted | Yes | Yes | Optional email | Deliverable review |
| Brand | creator_marked_complete | Creator marked complete | Yes | Yes | Optional email | Deal completion/dispute |
| Brand | payment_due | Payment due | Yes | Yes | Optional email | Payment obligation |
| Brand | funding_failed | Funding failed | Yes | Yes | Optional email | Funding/payment retry |
| Brand | campaign_deadline | Campaign deadline approaching | Configurable | Yes | No | Campaign |
| Brand | support_reply | Support replied | Optional | Yes | Optional email | Support ticket |
| Shared | security_event | Security/account change | Yes | Yes | Email when appropriate | Security/account settings |
| Shared | support_reply | Support replied | Optional | Yes | Optional email | Support ticket |

Creator Circle invitation notifications use the exact in-app target
`/app/creator/community?circleInvite={invitation_id}`. The invitation ID matches
the notification source ID. The Creator app opens the Circles section and focuses
that invitation; server authorization hides the alert after it is resolved, the
Circle closes, or either Creator blocks the other. Push delivery remains
unconfigured. If an old target is opened after it becomes unavailable, show a
generic unavailable state instead of silently opening Friends or revealing why
the invitation is no longer readable.

## Copy rules

Payment: `Awaiting funding`, `Pending`, `Available`, `Withdrawal completed`, and `Failed` must never be collapsed into misleading `Paid` copy. Contract change notifications say terms changed and require review. Deep links open the exact object, not a generic tab when an exact destination exists.

## Scheduling/reminders

Due-date reminders should be useful and capped. Avoid repeated daily spam when nothing changes. Daily feedback prompts to brands are suggestions, not mandatory actions; cap them and suppress once feedback/review activity occurred for the relevant period.
