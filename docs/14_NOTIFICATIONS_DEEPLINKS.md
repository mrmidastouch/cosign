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
- Server-side push and optional-email eligibility use separate role-aware allowlists. A shared category preference does not make a push-only event email-eligible; explicitly in-app-only or unsupported event types stay out of both delivery queues.
- These settings affect optional push only. In-app notifications and unread badges remain available. Security/account communications and email delivery use their separately configured rules.
- iOS APNs registration now stores the token in device-only Keychain and registers it through owner-scoped RPCs only when both the app's push consent and iOS notification access allow it. Auth changes reset per-account token refresh state; token rotation re-registers the same installation, sign-out revokes before dropping the session, and account transfer removes the same installation's previous owner row. Saving a preference still records only the user's choice; it does not claim that a push was sent or delivered.
- Migrations `20261022000400_apns_device_registration.sql`, `20261022000500_support_ticket_notifications.sql`, `20261022000600_apns_device_account_switch.sql`, and `20261023000100_apns_push_delivery_worker.sql` are applied in non-production Staging. Friend-request and Circle-mention migrations `20261029000100` and `20261029000200` are also applied and ledgered. The APNs key and Staging Edge Function are configured; the dedicated APNs flag and trusted scheduler remain off pending controlled two-account and real-device acceptance. Push is independently gated from email, whose worker/master flag and schedule must remain disabled under the owner's standing instruction. No push was sent, so remote delivery is still unaccepted.
- Push payloads use generic event copy and carry only the notification ID, event type, campaign/deal UUIDs, and the exact validated in-app route. They never include message text, notification body content, or campaign/deal titles. The iOS client validates this metadata and resolves the destination through the same authorized in-app route rules.

## Event matrix

| Role | Event | Example intent | Push | In-app | Email | Deep link |
|---|---|---|---|---|---|---|
| Creator | brand_outreach | Brand reached out | Off pending acceptance | Yes | Off pending acceptance | Creator Deals; iOS focuses the exact offer |
| Creator | application_accepted | You were accepted | Yes | Yes | Optional email | Deal/contract or campaign thread |
| Creator | application_passed | Brand passed on the application | Optional, Campaigns category | Yes | No | Exact published campaign brief version |
| Creator | contract_sent | Contract ready to review | Yes | Yes | Optional email | Contract detail |
| Creator | contract_changed | Terms changed; review again | Yes | Yes | Optional email | New contract version |
| Creator | contract_signed | Contract signed | Optional | Yes | No | Deal workspace |
| Brand | creator_contract_signed | Creator signed | No | Yes | No | Exact agreement |
| Creator | campaign_due_soon | Deliverable due soon | Yes | Yes | No | Deliverable/deal |
| Creator | revision_requested | Revision requested | Yes | Yes | Optional email | Deliverable revision |
| Creator | deliverable_approved | Deliverable approved | Optional | Yes | No | Deal workspace |
| Creator / Brand | private_message | The other party sent a deal message | Deals preference | Yes | Optional email | Exact message and full conversation |
| Creator | payment_submitted | Payment submitted | Yes | Yes | Optional email | Wallet transaction |
| Creator | payment_pending | Payment is clearing | Optional | Yes | No | Wallet transaction |
| Creator | payment_available | Funds available | Yes | Yes | Optional email | Wallet |
| Creator | withdrawal_completed | Withdrawal completed | Yes | Yes | Optional email | Withdrawal detail |
| Creator | withdrawal_failed | Withdrawal failed | Yes | Yes | Optional email | Withdrawal retry/help |
| Creator | payment_overdue | Brand payment overdue | Yes | Yes | Optional email | Deal payment section |
| Creator | friend_request | Friend request | Optional, preference-gated Community push | Yes | No | Incoming request in Creator Community |
| Creator | friend_accepted | Friend request accepted | Optional, preference-gated Community push | Yes | No | Friends list in Creator Community |
| Creator | creator_friend_message | Friend sent a private message | Preference-gated; generic push copy is implemented, delivery still needs Staging/device acceptance | Yes | Not configured | Exact friend conversation |
| Creator | circle_invite | Circle invite | Preference-gated; generic push copy is implemented, delivery still needs Staging/device acceptance | Yes | No | Creator Community invitation |
| Creator | circle_mention | Creator mentioned you in a Circle | Optional, preference-gated Community push | Yes | No | Exact Circle channel/message |
| Creator | rank_unlocked | New rank unlocked | Yes | Yes | No | Rank path |
| Creator | quest_completed | Quest complete | Configurable | Yes | No | Quest list |
| Brand | new_application | New applicant | Yes | Yes | Optional email | Exact campaign applicant |
| Brand | creator_reply | Creator replied | Configurable | Yes | No | Exact campaign 1:1 |
| Brand | contract_signed | Creator signed | Yes | Yes | Optional email | Contract/deal |
| Brand | deliverable_submitted | Deliverable submitted | Yes | Yes | Optional email | Deliverable review |
| Brand | creator_marked_complete | Creator marked complete | Yes | Yes | Optional email | Deal completion/dispute |
| Brand | payment_due | Payment due | Yes | Yes | Optional email | Payment obligation |
| Brand | funding_failed | Funding failed | Yes | Yes | Optional email | Funding/payment retry |
| Brand | campaign_deadline | Campaign applications close soon | Off pending acceptance | Yes, materialized on Brand Desk refresh | No | Exact campaign applicant queue |
| Brand | support_reply | Support replied | Optional | Yes | Optional email | Support ticket |
| Shared | security_event | Security/account change | Yes | Yes | Email when appropriate | Security/account settings |
| Shared | support_reply | Support replied | Optional | Yes | Optional email | Support ticket |

Creator Circle invitation notifications use the exact in-app target
`/app/creator/community?circleInvite={invitation_id}`. The invitation ID matches
the notification source ID. The Creator app opens the Circles section and focuses
that invitation; server authorization hides the alert after it is resolved, the
Circle closes, or either Creator blocks the other. The event has a generic push
payload and uses the Creator Community preference; remote delivery still
depends on the Staging worker, APNs configuration, and real-device acceptance.
If an old target is opened after it becomes unavailable, show a generic
unavailable state instead of silently opening Friends or revealing why the
invitation is no longer readable.

Circle mentions match a published Creator's `@handle` in a newly sent Circle
message. The sender is never notified for their own handle, and recipients must
still be members of that Circle when they open the alert. The in-app alert and
optional Community push contain no message text or Circle name; email is never
queued. The target opens the exact channel and message, and an inaccessible,
removed, or redacted target resolves to a generic unavailable state.

Private deal-message alerts retain the existing role-specific conversation paths.
The iOS app resolves the exact message with `get_my_deal_message_notice` using
the notification and source message IDs, the deal and campaign, and the Brand
workspace when present. The server checks the current recipient and conversation
scope before returning the message and the deal's pinned campaign title, including
for readable archived deals. The notification detail links to the full conversation.
Older deployments without the RPC open the authorized conversation directly.

An `application_passed` notice is created once from the Brand's explicit,
server-recorded decision. It contains no application pitch or decision reason,
does not generate pending-state reminders, and links to the exact published
campaign brief version. A retry of the Brand decision cannot create a duplicate
notice.

`campaign_due_soon` is materialized for an in-progress Creator deal when its
pinned campaign deadline is within the next 24 hours. The Creator Desk invokes
an owner-scoped RPC on refresh; the database inserts at most one reminder per
deal and the standard in-app notification broadcast updates the open bell/feed.
The notice opens that exact deal. It is not generated while the app is closed,
and it queues neither email nor push.

`campaign_deadline` is materialized for an open, published Brand campaign when
its application cutoff is within the next 24 hours. Brand Desk invokes a
workspace-scoped RPC on refresh; only active owners and assigned members with
campaign-view and application-review access receive one notice per campaign.
The notice opens that campaign's applicant queue, including after the cutoff so
the Brand can still review existing applications. Read access remains scoped
to active authorized workspace members. It queues neither email nor push, and
it is not generated while the app is closed.

## Copy rules

Payment: `Awaiting funding`, `Pending`, `Available`, `Withdrawal completed`, and `Failed` must never be collapsed into misleading `Paid` copy. Contract change notifications say terms changed and require review. Deep links open the exact object, not a generic tab when an exact destination exists.

`payment_available` is created only when a cleared, verified campaign payment
is credited to the Creator wallet. The current producer creates the in-app
event only; payment email and push delivery remain unconfigured until provider
and acceptance gates are lifted.

## Scheduling/reminders

Due-date reminders should be useful and capped. Avoid repeated daily spam when nothing changes. Daily feedback prompts to brands are suggestions, not mandatory actions; cap them and suppress once feedback/review activity occurred for the relevant period.
