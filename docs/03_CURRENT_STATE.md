# CURRENT_STATE

**Last verified:** 2026-09-25

## Phase

Cosign is a pre-launch product with a shared backend and real-data feature slices. Role-specific Creator and Brand Desk screens now exist on web and iOS, but their preview routes remain closed by default. The broader product, controlled-account acceptance testing, visual parity review, and release setup are not complete.

## Confirmed project direction

- Native iOS plus a shared responsive website; one Supabase project is the source of truth.
- Preserve the approved prototype concept using the screenshot-driven contract in `05_DESIGN_PARITY.md`; do not port the prototype HTML.
- TikTok Shop, UGC, and Meta Ads are the three campaign categories.
- Android and widgets are out of initial scope.
- The payment processor and top-two Creator rank thresholds remain open founder decisions.

## Verified repository and hosted state

- Repository: `https://github.com/mrmidastouch/cosign.git`, branch `codex/foundation`. Latest pushed code checkpoint: `9d4ddae` (private, MFA-gated Creator safety report review queue).
- Supabase MCP currently reaches project `hecmarjdbxnconcipnxp` at `https://hecmarjdbxnconcipnxp.supabase.co`; a read-only check during this work confirmed the hosted migration history ends at migration 41. Migrations 42–43 (Creator friend connections and private friend chat) passed the disposable PostgreSQL test suite, but their hosted apply calls were rejected by automatic approval review because the trusted approval covered migrations 4–12 and required specific approval naming 42–43. Migrations 42–46 remain local only.
- The hosted schema contains 46 Cosign tables across `public` and `cosign_private`; all have RLS enabled. A read-only anonymous API check allowed explicit public profile columns and denied profile `select=*`, audit events, and Brand workspaces. Profile editing migration 44, featured Creator account migration 45, and staff-gated report review migration 46 have not been applied to the hosted database.
- Email confirmation was enabled and Apple/Google Auth providers were disabled at the last dashboard review. No controlled Creator or Brand account has completed Auth, onboarding, Storage, campaign, or deal flows end to end.
- Supabase security advisories include 25 RLS-enabled tables without client policies, used for private request/outbox/audit data. Checked security-definer functions pin `search_path`. Performance advisories report 46 foreign keys without a covering index, 33 currently unused indexes, and two pairs of permissive read policies. No production query history is available to justify index removal or policy consolidation.
- Current web verification: all 155 Node tests pass, `npm run typecheck` passes, and `npm run build` passes. The route output includes gated Community, Creator and Brand profile editors, Creator connected-account settings, private staff report review, friend profile, and private message routes. The latest Community accessibility pass adds arrow/Home/End keyboard navigation to the friend tabs, 44-point controls, and a focused screen-reader announcement for new messages; chat refresh preserves paged older history. A follow-up touch-target pass raises remaining undersized buttons and links to at least 44 CSS pixels across Creator, Brand, campaign, chat, and Desk screens. The private `/auth`, `/onboarding`, `/app`, and staff routes explicitly opt out of search indexing.
- All 46 local migration/test pairs, including friend connections, friend chat, profile editing, featured accounts, and staff-gated report review, plus the application-capacity race pass on a fresh disposable PostgreSQL 17 database. This does not change the hosted migration history.
- Current iOS verification: Xcode compiles the unsigned app for the generic Simulator destination with the new Creator connected-account settings and public featured-account surface. Creator and Brand Desk tabs route through their role navigation stacks and honor each destination's preview flag. Native Creator Community includes exact-handle search, paged request/friend lists, signed profile avatars, friend actions, block/unblock, reports, and private messaging with Keychain-backed retry and foreground refresh. Native Creator and Brand profile editors load and save through owner-scoped RPCs, use retry-safe request IDs and stale revision detection, and use the existing owner-checked media upload flow. Creator profile settings can select only provider-verified accounts for public display; provider connect/reconnect stays disabled until the real authorization setup exists. The Community flag defaults off. No usable Simulator runtime is available here, so interactive UI and VoiceOver checks have not run.
- The founder's replacement design contract matches the supplied `05_DESIGN_PARITY-2.md`. The referenced 71 screenshots and final logo/app-icon pack are absent from the repository and supplied `Downloads/COSIGN` folder, so side-by-side parity cannot be approved.

## Implemented foundation

- Shared identity/profile schema, role-specific signup RPCs, revisioned onboarding drafts, completion RPCs, profile media registration, RLS, audit, and typed web/iOS service code.
- Versioned Shop, UGC, and Meta Ads campaign drafts, publication and intake controls, Creator applications, Brand review/accept/pass operations, Creator deals, private deal messages, campaign rooms, and in-app notifications.
- Brand Creator discovery/outreach, deal-origin labels, a Creator deal workspace, versioned deliverable checklists, link submissions, per-item reviews, audit records, and role-scoped in-app notifications.
- Web route code for Auth, onboarding, Creator Board, Brand campaign management, applicant review, Creator deals/workspace/messages/rooms, Brand inbox/rooms, notifications, Creator and Brand profile editing, public profiles, and appearance settings. Authenticated feature routes remain individually gated until the matching account path is verified.
- New Creator and Brand Desk views on web and iOS. The web uses authenticated server reads and role-owned onboarding state; iOS uses the existing authenticated services and workspace membership checks. Both show real campaign/deal state, honest empty/error states, and mark payments and verified analytics unavailable. The Desk gates default off. Completed web onboarding no longer links to a Desk route while its gate is closed.
- Web bottom navigation now links the Desk, Board, Deals, Campaigns, Creator discovery, and Brand Inbox screens to their matching role routes. Brand workspace context stays in the link, and closed feature gates render disabled destinations.
- Native Desk, Board, Deals, Campaigns, Creator discovery, and Inbox destinations now return through their role navigation stacks. Routes remain controlled by the matching preview flags; unfinished destinations appear disabled.
- The gated web and native Creator Community include exact-handle search, server-backed incoming/sent/friend lists, versioned accept/decline/cancel/remove, private friend profiles, block/unblock, private report submission, and persistent private one-to-one friend messages with history, retry, in-app alerts, and server-enforced relationship/block checks. Migrations 42–43 add the matching local schema and safety records. The Community feature flag defaults off, and no Community schema has been applied to Supabase.
- Creator and Brand profile editing now has owner-only read/update RPCs, field validation, stale-edit protection, idempotent saves, and content-free audit records in local migration 44. The web and native editors use the shared contract, role-specific fields, safe profile media uploads, and a read-only Brand work email. Migration 44 has not been applied to Supabase, and preview flags remain off.
- Creator featured social accounts now have an owner-only settings read, versioned and idempotent selection save, audit events, and a public read limited to handles the Creator explicitly selected while provider ownership proof remains active. Web and iOS show the settings and public profile section. Provider connect/reconnect/remove is unavailable until provider authorization is configured. Migration 45 and its contract test are local only; the web, native build, and disposable database suite pass.
- A private web Creator report queue now uses the server-only `creator_safety_reports:review` capability plus MFA (`aal2`), a capped stable read, per-page/per-report audit events, and versioned exact-retry triage actions. It can move reports from open to reviewing/resolved or from reviewing to resolved; it cannot suspend accounts or remove content. Staff capability grants and revocations are audited. No staff capability is provisioned, and migrations 42–46 are local only. Enable access only after the migration approval, MFA for a verified operator, capability provisioning, and a published enforcement/appeal policy.
- Existing native feature views/services cover onboarding, campaign/deal/chat/notification slices. The app's public root remains the pre-launch placeholder unless the onboarding preview is explicitly enabled; the Desk entry is behind the same private preview workflow.

## Product work still missing

- Controlled Creator and Brand end-to-end acceptance on web and iOS: signup, email confirmation, saved onboarding, media, completed Desk, campaigns, applications, deals, and authorization failures. Desk and dependent feature gates remain off until those checks pass.
- Community follow-through: obtain explicit production approval for migrations 42–46, apply them to the confirmed project, and verify with controlled Creator accounts. Native and web friend messaging and a local audited staff report-review queue are implemented; consented analytics/sharing controls and Circles remain. The report queue requires migration 46, an MFA-enabled verified operator with `aal2`, a provisioned staff capability, and a published enforcement/appeals policy. Friend notifications currently appear in-app; push/email delivery is not connected.
- Contracts: approved legal templates, send/sign flow, signature evidence, and post-sign transitions required by outreach and deals.
- Wallet, payment obligations, immutable payment ledger, withdrawal, disputes, and overdue handling. Payment behavior is specified, but production money movement waits for the processor and legal/operational model.
- Provider-backed social linking, analytics provenance, post tracking/content calendar, and verified metrics.
- Brand work-email challenge delivery/callback and an actual verification round trip. The database proof gate exists, but no sender/verification service is deployed.
- Profile editor and featured-account acceptance against the hosted migrations and controlled Creator and Brand accounts; keep both unavailable on production until migrations 44–45 are reviewed/applied and owner, retry, stale-edit, media, and provider-status scenarios pass there.
- Push/email notification delivery, support/contact and account-deletion routes, staff support replies and enforcement/appeals tools, and remaining web/iOS product screens.
- Training remains intentionally locked until real training content exists.
- Screen-by-screen design parity review against the missing screenshot set and final logo/app-icon assets.

## Human and launch gates

1. Configure the production HTTPS origin, Supabase redirect allowlist, and confirmation/recovery email templates; then test signup, confirmation, resume, sign-out, recovery, and role completion with controlled Creator and Brand accounts. Only enable the relevant Desk and feature previews after these checks.
2. Supply approved provider access and credentials for social connections and any Apple/Google sign-in that will ship. TikTok Shop partner/API access remains open.
3. Choose a payment processor and obtain founder/counsel approval for contract, Terms, Privacy, tax, refunds, disputes, and support language. Publish legal pages only after this review.
4. Provide the missing screenshot set and final logo/app-icon assets for screen-by-screen parity review.
5. Configure the production domain/host and DNS. Use the founder's Apple Developer account for bundle registration, signing, APNs, TestFlight, and App Store Connect.
6. Exercise authenticated Storage, campaign, applicant, deal, and notification paths with controlled accounts; review live query logs before final performance tuning.
7. For the confirmed Cosign project, explicitly approve and apply migrations 42–46, then verify schema and migration history. The live Supabase MCP connection is currently working; a read-only check confirmed migrations 1–41 are hosted. The first apply attempt for migrations 42–43 was rejected by automatic approval review because the earlier approval named migrations 4–12 instead. Keep Community, profile editing, featured-account, and report-review access disabled until hosted checks pass; enable MFA and provision a verified staff user only after migration 46 is installed.

## Safe next implementation steps

- Continue routing existing server-backed web and native screens through role-specific navigation while keeping each feature behind its own verified preview gate.
- Implement product areas that do not need provider or legal approval from their founder specifications, with server-enforced authorization and audit behavior.
- Keep release gates closed until the matching email, provider, account, visual, or legal checks pass. Never substitute seeded production activity or fake integration success.
