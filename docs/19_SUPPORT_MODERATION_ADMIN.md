# SUPPORT_MODERATION_ADMIN

## Support
Contact Support and Report a Bug must produce real tickets/messages when support infrastructure is connected. Bug report captures description, expected behavior, optional screenshot/context with consent, app/web version, and a reference ID.

### Public support destination (founder-selected)
- The public help destination is the Discord invite `https://discord.gg/GXcPAjk84h`, linked from Creator and Brand settings and `/support`.
- Tell users Discord is public; never ask them to post passwords, payment data, or private account/campaign details. The invite does not imply a staffed response channel or an SLA.
- This entry is separate from the private support-ticket workflow below, which remains gated until the support operator and readiness checks pass.

### Private ticket workflow (migration 47, applied to hosted Supabase 2026-09-29)
- The web preview adds Contact support and Report a bug links in Creator/Brand profile settings and Desks, `/app/support` and its single-textarea `?mode=bug` form, public `/support` and `/contact` entry points, and private `/staff/support`. The public entry says support is unavailable when the preview is closed; it never suggests an unstaffed email address or response-time promise.
- Authenticated requesters can create, list, and reply only to their own tickets. Categories are account, technical, campaign, deal/payment, and other. A ticket records the client version and has a short case reference derived from the server ticket ID.
- Bug details preserve the reference form's one-textarea simplicity; helper text prompts what happened, expected behavior, and the steps that led to it. The technical category and short subject are generated from the private body. Screenshot attachment is not implemented; the UI does not request or upload one. Do not claim screenshot/context attachment support until an explicit consent and private-storage flow exists.
- Messages are visible only through audited owner/staff RPCs. The tables have RLS enabled and no direct client grants. Server writes validate fields, use actor-scoped idempotency keys and a ticket version, and write content-free audit events.
- Staff reads, replies, and status changes require the private `support_tickets:review` capability and Auth assurance `aal2`. Capability grants are not seeded. Verify the operator and provision the capability through trusted administration only after the Staff account is verified.
- Requester replies set `awaiting_support`; staff replies set `awaiting_user`; a requester reply reopens a resolved case. Staff may mark a case waiting for the requester or resolved. Email/push, automatic assignments, escalation, SLA commitments, and an external support system are not connected.
- Keep the preview closed until a verified support operator and response process exist, and privacy/retention language is approved. No Staff account or support capability is provisioned. Auth-user deletion cascades ticket history; do not advertise an account-deletion policy until its retention behavior is reviewed.

## Reporting surfaces
Support reporting for campaigns, users, messages, circle content, fraud/suspicious offers, and payment/contract issues. Preserve reporter privacy as appropriate and route to an operator queue.

## Moderation
Detect/handle misleading product descriptions, stolen/inappropriate media, suspicious offers, spam, abusive messages, impersonation, and disallowed claims. Enforcement policy/appeal standards require explicit published rules before automated account/campaign removal is treated as final.

### Creator report queue (local implementation)
- The private web route `/staff/reports` lists Creator safety reports and records a staff audit event for the queue read and each report shown.
- The only available actions are `open → reviewing`, `open → resolved`, and `reviewing → resolved`. They record a versioned, idempotent status change and audit event; they do not suspend accounts or remove content.
- Server RPCs require the `creator_safety_reports:review` capability in the private `cosign_private.staff_capabilities` table and a Supabase Auth session at MFA assurance level `aal2`. The table has no client grants, and the user interface or route itself cannot grant staff access.
- The capability is intentionally not provisioned by a migration. A project owner must first verify the intended Staff Auth user, enable MFA for that operator, and provision the capability through trusted database administration. Capability grants, updates, and revocations create audit events.
- Migrations 42–46 are applied to hosted Supabase, but report detail reads and triage remain gated from real staff accounts until an MFA-enabled operator is verified and provisioned and the published enforcement and appeal policy is ready. This queue does not provide replies, outbound notifications, enforcement, or an appeals process.
- Keep it closed from real staff users until the published enforcement and appeal policy and an accountable review owner are in place.

## Staff/operator
Expected private capabilities:
- search accounts/workspaces
- inspect campaign/deal state
- inspect payment status without raw bank credentials
- inspect integration/job failures
- support replies
- review reports/moderation queue
- suspend/restore according to policy
- view audit trail
- manage feature/config flags as authorized

Every staff-sensitive read/write is permissioned and audited. Staff preview switch is not a security boundary; server authorization is.
