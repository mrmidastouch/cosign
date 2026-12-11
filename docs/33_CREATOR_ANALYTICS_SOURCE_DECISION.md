# Creator analytics source decision

## Decision

Keep the Brand discovery circle labeled **Brief fit**. It is a deterministic,
explainable comparison between one published campaign version and the Creator's
saved profile fields. It is not an audience-performance metric or a prediction
of campaign results, and it must not reorder discovery results.

Use the same inputs and weights on web and iOS:

- Campaign type match: up to 50 points, from the campaign's required type and
  the Creator's saved campaign formats.
- Niche overlap: up to 35 points, matching the Creator's saved niches against
  the published brief, requirements, deliverables, and account requirements.
- Relevant experience: up to 15 points, matching terms from the Creator's
  saved experience against those same published text fields.

The campaign title is not a fit criterion. Do not show an aggregate number until
all four inputs are available: a saved Creator format, written campaign
criteria, at least one Creator niche, and matchable Creator experience. The
breakdown may show available matches, but missing fields must say that the
estimate is unavailable instead of turning missing data into a score of zero.
When the estimate is available, show its inputs and weights and state that it
does not measure performance. This makes the current web behavior match iOS.

## Performance metrics

Do not populate the performance dashboard from the fit score, public profile
fields, scraped pages, local fixtures, or inferred values. A metric is eligible
only after the account owner authorizes a supported provider connection and the
provider returns that metric under the granted scopes.

Initial provider candidates:

- **TikTok:** the Video Query API documents per-video `view_count`,
  `like_count`, `comment_count`, and `share_count`. Account statistics require
  the relevant user-stat scope. App review and the exact production access
  level still need to be confirmed. See [Video Query](https://developers.tiktok.com/docs/en/tiktok-api-v2-video-query)
  and [TikTok scopes](https://developers.tiktok.com/docs/en/tiktok-api-scopes).
- **YouTube:** the YouTube Analytics API can return date-ranged channel or video
  reports with metrics such as views, likes, comments, shares, and watch time
  under `yt-analytics.readonly`. OAuth client setup, consent, quota, and report
  semantics must be configured before showing results. See the [Analytics API](https://developers.google.com/youtube/analytics/reference/)
  and [metric definitions](https://developers.google.com/youtube/analytics/metrics).
- **Instagram / Meta:** keep unavailable until the exact supported API,
  account type, scopes, review requirements, and field semantics are verified
  against the current Meta documentation and app configuration. Do not imply
  that an Instagram handle is connected or verified.

## Storage and display contract

Persist provider data server-side only after explicit account-owner consent.
Each observation needs provider, provider account and content IDs, metric name
and provider definition, raw value and unit, reporting period, provider-returned
time where available, retrieval time, granted scope/connection reference, and
verification status. Keep raw provider values; compute aggregates from those
observations with a documented period and formula. Never merge different
providers' definitions under one unlabeled total.

The UI must identify the platform, metric, date range, and last refresh. It must
show an unavailable or stale state if consent, scope, content mapping, or a
fresh observation is missing. Do not use sample values in production. Token
material stays server-side, is redacted from logs, and is removed when the
Creator disconnects, subject to the retention schedule.

## Not part of the first analytics release

Do not claim verified sales, GMV, conversion, ROI, audience demographics,
fraud detection, or predicted performance. Those require separately approved
provider access, attribution rules, sufficient campaign-linked observations,
and in some cases the deferred payment provider. Stripe being deferred does not
block implementing the source-aware model or the honest fit estimate.

## Current implementation state

- The fit estimate is local derived presentation data; no analytics provider is
  connected to it.
- Web and iOS now share the same fields, weights, title exclusion, and
  missing-input rule.
- TikTok Creator performance now has an owner-consented source path in web and
  iOS: OAuth requests `video.list` only from the explicit performance action,
  server-side collection refreshes up to the latest 100 public videos,
  snapshots are owner-fenced, and disconnect purges those snapshots. The
  screens report lifetime counts and label their coverage honestly.
- This is implemented in source, not launch-ready: TikTok must approve and
  enable the requested scope for this app; the migration
  `20261028000300_creator_performance_analytics.sql` is applied to Staging, but
  the Edge Function must still be deployed and the round trip must pass against
  a controlled Staging Creator account. The migration and
  owner/scope/snapshot/disconnect regression passed on a disposable local
  PostgreSQL database. Until the remaining provider gates pass, the feature
  remains unavailable.
- YouTube now has a native, owner-consented source path in source. It requests
  `youtube.readonly` and `yt-analytics.readonly` through a separate OAuth client,
  stores tokens encrypted on the server, refreshes a 28-day Analytics API
  report, and saves up to 200 per-video observations. The app shows the period
  and source and does not present the capped list as a channel total. The source
  remains disabled until a dedicated Google OAuth client, YouTube APIs, consent
  configuration, Edge Function deployment, and controlled Staging acceptance
  are complete. Its `20261028000600` migration is applied to Staging. It does
  not change Cosign Google sign-in scopes.
- Instagram performance remains unavailable until its exact API, account type,
  scope, review, and metric semantics are approved and configured.
