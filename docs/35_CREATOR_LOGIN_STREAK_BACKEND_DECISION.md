# Creator login streak backend contract

## Product contract

- A streak day is the first authenticated app check-in for a Creator-local calendar date. This is not an auth-provider sign-in event; an existing signed-in session may check in once on a later local day.
- Each check-in stores an immutable local date and IANA time-zone snapshot. Changing the Creator's time zone affects future check-ins and never rewrites existing rows.
- A streak continues only when the new local date is exactly one day after the latest recorded local date. A missed date or a backwards/forwards zone change that breaks this sequence starts a streak at one. DST is handled by the IANA zone's local calendar date.
- The server posts a daily Credits award and an extra bonus at each seventh consecutive day when the corresponding server-side award rule is active. No award values are accepted from a client.
- Starter configuration is 5 Credits per daily check-in (`daily_login_streak`) and 25 Credits at a seven-day milestone (`weekly_streak_bonus`). Both amounts live in server-side rules and can be changed or deactivated without a client release.

## Client RPC

Call `public.check_in_creator_streak(p_time_zone text)` once when the authenticated app opens for the day. The client supplies its current IANA time-zone identifier (for example, `America/New_York`); the server validates it and derives identity, timestamp, local date, streak count, and configured award amounts.

The RPC returns one row:

| Column | Type | Meaning |
| --- | --- | --- |
| `local_date` | `date` | Local date recorded for this check-in |
| `time_zone` | `text` | Zone snapshot on the returned check-in; a retry for an existing local date returns that row's original snapshot |
| `streak_days` | `integer` | Consecutive streak length recorded for this date |
| `longest_streak_days` | `integer` | Longest streak known when this date was recorded |
| `checkins_this_week` | `integer` | Recorded check-ins in this Monday–Sunday local calendar week, from 0 through 7 |
| `daily_credits_awarded` | `integer` | Posted daily Credits for this check-in, or zero when inactive/unavailable |
| `weekly_bonus_credits_awarded` | `integer` | Posted seven-day bonus for this check-in, or zero when inactive/not a milestone |

Successful invocation means today's check-in exists. Repeating it on the same `(creator_user_id, local_date)` returns the stored streak state and cannot create a second check-in or ledger award. The database serializes check-ins per Creator and enforces the unique day key. Only a complete Creator account may use the RPC.

## Implementation

`supabase/migrations/20261016000100_creator_login_streaks.sql` adds immutable private check-in history, ledger source types, award helper, and the initial authenticated RPC. It is applied in Staging. Follow-up migration `20261017000300_creator_timezone_preference.sql` adds the server-owned IANA time-zone preference and current check-in RPC; Staging migration history includes that follow-up. The starter rules are active in Staging; operators can edit or deactivate the amounts in the private award-rule table. Production remains untouched.
