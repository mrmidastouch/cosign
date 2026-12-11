# Creator progression and verified task contract

## Source of truth

`public.get_my_creator_quests()` returns three task rows for the authenticated, complete Creator. It takes no identity input. Completion counts come only from `cosign_private.creator_verified_progress_events`; the client cannot submit a completion or reward amount.

| `task_key` | Verified event | Repeatable |
| --- | --- | --- |
| `profile_publish` | Creator profile first published | No |
| `campaign_application` | Campaign application submitted | Yes |
| `approved_deliverable` | Deliverable approved by a brand | Yes |

`reward_credits` is the current active server rule amount for one verified event, or zero if that rule is missing or inactive. Previously recorded events are counted but are not automatically back-awarded when a rule is activated; an operator can use the existing bounded reconciliation operation if historical awards are intended.

## Starter server configuration

Migration `20261016000200_creator_progression_quests.sql` activates editable initial rules of 100 Credits for publishing a profile, 10 for a submitted application, and 25 for an approved deliverable. These values are stored in the private award-rule table and are never accepted from a client.

The initial migration activates Starter (0), Rising (250), Trusted (750), Proven (1,500), and Standout (2,500), without private-campaign access. The later source migration `20261030000200_creator_top_rank_thresholds.sql` adds Featured (3,500) and Icon (5,000), both with private invite-only campaign access, following the founder-delegated ladder in [Creator progression direction](13_RANKS_CREDITS_QUESTS_RETENTION.md#current-creator-progression-direction). Migration source alone does not establish deployment to a particular environment.

This is a verified-action progression snapshot, not a rotating daily-quest assignment system. No unverified posting, analytics, training, or messaging task is represented.

## RPC access

The function is `SECURITY DEFINER` with an empty `search_path`. It derives identity from `auth.uid()`, requires a complete Creator account, has public/anon/authenticated execute privileges revoked by default, and grants execute only to `authenticated`.
