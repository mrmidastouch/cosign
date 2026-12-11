# TikTok Creator performance sync

`POST {"action":"refresh","connection_id":"..."}` is the authenticated
Creator refresh path. The Edge Function reads the selected Creator's encrypted
TikTok credential server-side, refreshes it when needed, pages the authorized
`video.list` feed up to 100 videos, and stores only validated provider values.
Both manual refresh and the scheduled worker require the separate
`COSIGN_TIKTOK_VIDEO_LIST_ENABLED=true` gate; a basic-profile-only connection
cannot reach TikTok's video endpoint.

`POST {"action":"refresh_campaign_posts","connection_id":"...","deal_id":"..."}`
uses the same feed. Migration `20261204000400` gives both app routes and the
scheduled worker one active refresh lease per connection. The writer rechecks
the current grant and, for campaign refreshes, the deal's pinned selection.
Confirmed loss of video access clears the feed snapshots and preserves saved
campaign links. Temporary provider errors preserve the last verified feed.

The same function accepts a separate Staging scheduler action:

```json
{"action":"scheduled_refresh"}
```

That action accepts no browser `Origin`, requires its dedicated worker secret,
and is pinned to the exact Staging project. It claims at most one due connection
under a short database lease, calls the same refresh implementation as the
Creator action, and returns only an aggregate processed count. It does not send
email, push, or other notifications. Successful provider reads are due again
after six hours; failed attempts back off through the existing sync state and
lease. Credentials and metrics never appear in scheduler responses or logs.

## Staging-only scheduler configuration

Keep the worker and GitHub workflow disabled until provider setup and controlled
Creator acceptance are complete. Required Edge Function configuration:

- `COSIGN_BACKEND_ENV=staging`
- `COSIGN_TIKTOK_ENABLED=true`
- `COSIGN_TIKTOK_SCHEDULED_SYNC_ENABLED=true`
- `COSIGN_TIKTOK_SCHEDULED_SYNC_SECRET`: dedicated random secret with at least
  32 characters
- Existing TikTok Login Kit client credentials, encrypted-token key, and
  Supabase Staging service configuration
- GitHub Actions variable
  `COSIGN_STAGING_TIKTOK_PERFORMANCE_SYNC_ENABLED=true`
- GitHub Actions secret `COSIGN_TIKTOK_SCHEDULED_SYNC_SECRET`, matching the
  Edge Function secret

The workflow calls only
`https://uezrfdruqotvwzlzglqi.supabase.co/functions/v1/creator-performance`.
It has no Supabase service key. The worker verifies both the custom secret and
the Staging environment/project pin before calling the service-only claim RPC.
Apply migration `20261204000400` before deploying the updated
`creator-performance` function to Staging. Verify manual and campaign refreshes
on the approved read-only account before enabling the scheduled worker.

Run the mocked provider regression with:

```sh
node --test supabase/functions/creator-performance/tests/creator-performance.test.mjs
```

`COSIGN_DAILY_QUEST_METRIC_EVIDENCE_ENABLED` defaults off. After its matching
migration, only an authenticated manual performance refresh uses the atomic
non-awarding evidence writer. Scheduled refreshes and deal-specific campaign
post refreshes continue using the ordinary snapshot writer. A nonempty verified
video report is required; a refresh does not prove the report was viewed.
