# SUPPORT_MODERATION_ADMIN

## Support
Contact Support and Report a Bug must produce real tickets/messages when support infrastructure is connected. Bug report captures description, expected behavior, optional screenshot/context with consent, app/web version, and a reference ID.

### Launch operations decision (Owner, 2026-11-07)
- The Owner and Codex monitor support during launch; support is in-app first. App-generated email and push delivery remain off until consent, provider setup, and controlled acceptance are complete. This does not turn on outbound delivery or change the public Discord destination.
- Native support entry points stay inside Cosign when the private-ticket flag is off. The unavailable state says email/push are off and that no message was sent; the app does not launch a mail composer as a fallback.
- The private ticket feature remains gated in Preview until the in-app requester and staff queue routes pass controlled acceptance and the Owner's verified AAL2 account is provisioned with the required capability. No staff identity or capability is implicitly granted by this operations decision.
- Native Release uses `COSIGN_ENABLE_SUPPORT_TICKETS=YES` with validated Production account entry. The setting defaults to `NO`. Creators and Brands can reach their own private cases from their workspace or onboarding. An operator build also requires the existing `COSIGN_ENABLE_STAFF_WORKSPACE_SWITCH=YES` setting. Staff can verify an enrolled authenticator in the app after first-factor sign-in. The server checks AAL2 and assignment or management access for each private operation. Hosted acceptance requires a controlled operator with a verified authenticator and an assigned synthetic case.

### Public support destination (founder-selected)
- The public help destination is the Discord invite `https://discord.gg/GXcPAjk84h`, linked from Creator and Brand settings and `/support`.
- Tell users Discord is public; never ask them to post passwords, payment data, or private account/campaign details. The invite does not imply a staffed response channel or an SLA.
- This entry is separate from the private support-ticket workflow below, which remains gated until the support operator and readiness checks pass.

### Private ticket workflow (migration 47, applied to hosted Supabase 2026-09-29)
- The web preview adds Contact support and Report a bug links in Creator/Brand profile settings and Desks, `/app/support` and its single-textarea `?mode=bug` form, public `/support` and `/contact` entry points, and private `/staff/support`. The public entry says support is unavailable when the preview is closed; it never suggests an unstaffed email address or response-time promise.
- Authenticated requesters can create, list, and reply only to their own tickets. Source categories are account, technical, campaign, deal/payment, moderation appeal, and other. Migration `20261107000100_support_moderation_appeal_category.sql` adds the appeal category but is not yet deployed. Moderation appeals use the same private ticket workflow; users are prompted to include the action and case reference when available. This does not decide or automatically reverse a moderation action. A ticket records the client version and has a short case reference derived from the server ticket ID.
- Bug reports use one text field for what happened, the expected result, and the steps to reproduce. Cosign derives the technical category and a short subject from the private report. On the website, the saved report and its exact case link offer one optional screenshot with explicit sharing consent. The browser strips source metadata, limits the JPEG to 2 MB, and preserves the same attachment request across retries. The requester and authorized AAL2 Staff open it through authenticated private Storage. The iOS viewer uses short-lived signed URLs. Staging has the private bucket, policy, and cleanup schema from `20261113001400` and `20261113001500`. A read-only check on November 25 returned screenshot availability as false. The exact-retry correction `20261125001900` passed locally and awaits authorized Staging rollout. Uploads require an approved retention policy, a ready cleanup worker, and controlled Storage acceptance.
- Messages are visible only through audited owner/staff RPCs. The tables have RLS enabled and no direct client grants. Server writes validate fields, use actor-scoped idempotency keys and a ticket version, and write content-free audit events.
- Native Staff can view a shared screenshot from an authorized case when the attachment policy is enabled. iOS fetches it through authenticated private Storage, checks the case and session, and clears the image when the app leaves the foreground or case access is lost.
- Staff reads, replies, and status changes require the private `support_tickets:review` capability and Auth assurance `aal2`. Capability grants are not seeded. Verify the operator and provision the capability through trusted administration only after the Staff account is verified.
- Requester replies set `awaiting_support`; staff replies set `awaiting_user`; a requester reply reopens a resolved case. Staff may mark a case waiting for the requester or resolved. Email/push, automatic assignments, escalation, SLA commitments, and an external support system are not connected.
- Keep the preview closed until the verified operator is provisioned, the in-app requester/staff queue routes pass controlled acceptance, and privacy/retention language is approved. No Staff account or support capability is provisioned. Auth-user deletion cascades ticket history; do not advertise an account-deletion policy until its retention behavior is reviewed.

## Reporting surfaces
Support reporting for campaigns, users, messages, circle content, fraud/suspicious offers, and payment/contract issues. Preserve reporter privacy as appropriate and route to an operator queue.

## Moderation
Detect/handle misleading product descriptions, stolen/inappropriate media, suspicious offers, spam, abusive messages, impersonation, and disallowed claims. Enforcement policy/appeal standards require explicit published rules before automated account/campaign removal is treated as final.

### Creator report queue (local implementation)
- The private web route `/staff/reports` lists Creator safety reports and records a staff audit event for the queue read and each report shown.
- The only available actions are `open → reviewing`, `open → resolved`, and `reviewing → resolved`. They record a versioned, idempotent status change and audit event; they do not suspend accounts or remove content.
- Server RPCs require the `creator_safety_reports:review` capability in the private `cosign_private.staff_capabilities` table and a Supabase Auth session at MFA assurance level `aal2`. The table has no client grants, and the user interface or route itself cannot grant staff access.
- The capability is intentionally not provisioned by a migration. A project owner must first verify the intended Staff Auth user, enable MFA for that operator, and provision the capability through trusted database administration. Capability grants, updates, and revocations create audit events.
- Migrations 42–46 are applied to hosted Supabase, but report detail reads and triage remain gated from real staff accounts until an MFA-enabled operator is verified and provisioned and the published enforcement and appeal policy is ready. This queue does not provide replies, outbound notifications, or enforcement. The private Support source accepts a moderation appeal when its existing feature gate is enabled; that gate remains closed, so appeal intake and staffed review are not currently available. Opening it requires an accountable operator and approved public policy.
- Keep it closed from real staff users until the published enforcement and appeal policy and an accountable review owner are in place.

## Staff/operator
Expected private capabilities:
- search accounts/workspaces
- inspect campaign/deal state through the default-off exact-ID read-only investigation route (`campaign_deals:investigate`)
- inspect payment status without raw bank credentials
- inspect integration/job failures
- support replies
- review reports/moderation queue
- suspend/restore according to policy
- view audit trail
- manage feature/config flags as authorized

Every staff-sensitive read/write is permissioned and audited. Staff preview switch is not a security boundary; server authorization is.
Campaign/deal investigation audits every found and not-found lookup and returns workflow states and aggregate counts only. It excludes applicant pitches, private messages, contract terms, payment amounts/provider identifiers, and account contact data.
Integration/job health is a separate default-off `integration_health:read` capability. It reports bounded OAuth and sync-state counts, maps unexpected provider error strings to an `unknown` count, and never returns account identity, OAuth state, tokens, or raw provider responses. It cannot reconnect accounts or retry jobs.
