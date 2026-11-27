# YouTube performance refresh

This function reads YouTube Analytics reports for the authenticated Creator's
own channel. It stores up to 200 video rows for a fixed rolling 28-day window
ending three UTC days before refresh, leaving a processing buffer. Metrics are
provider-reported `views`, `likes`, `comments`, `shares`, and
`estimatedMinutesWatched`; the app labels them by platform and period and does
not turn this capped video list into a channel total.

The function has no client-write path. It fetches owner-bound encrypted tokens
through service-role RPCs, refreshes access tokens server-side, and persists
snapshots only after validating the YouTube Analytics API response. Disconnect
removes the token and all stored rows. Keep the function unavailable until the
separate YouTube OAuth credentials, exact scopes, migration, API enablement,
consent configuration, and controlled Staging acceptance are complete.

`COSIGN_DAILY_QUEST_METRIC_EVIDENCE_ENABLED` defaults off. When explicitly
configured after the matching migration, a successful manual refresh atomically
stores non-awarding evidence only if at least one validated video metric row was
returned. This does not prove that the Creator viewed the report, assign a task,
or award Credits; the daily-task policy, other providers, recovery, and Staging
acceptance remain separate.
