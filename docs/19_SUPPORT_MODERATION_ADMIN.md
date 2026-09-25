# SUPPORT_MODERATION_ADMIN

## Support
Contact Support and Report a Bug must produce real tickets/messages when support infrastructure is connected. Bug report captures description, expected behavior, optional screenshot/context with consent, app/web version, and a reference ID.

## Reporting surfaces
Support reporting for campaigns, users, messages, circle content, fraud/suspicious offers, and payment/contract issues. Preserve reporter privacy as appropriate and route to an operator queue.

## Moderation
Detect/handle misleading product descriptions, stolen/inappropriate media, suspicious offers, spam, abusive messages, impersonation, and disallowed claims. Enforcement policy/appeal standards require explicit published rules before automated account/campaign removal is treated as final.

### Creator report queue (local implementation)
- The private web route `/staff/reports` lists Creator safety reports and records a staff audit event for the queue read and each report shown.
- The only available actions are `open → reviewing`, `open → resolved`, and `reviewing → resolved`. They record a versioned, idempotent status change and audit event; they do not suspend accounts or remove content.
- Server RPCs require the `creator_safety_reports:review` capability in the private `cosign_private.staff_capabilities` table and a Supabase Auth session at MFA assurance level `aal2`. The table has no client grants, and the user interface or route itself cannot grant staff access.
- The capability is intentionally not provisioned by a migration. A project owner must first verify the intended staff Auth user, enable MFA for that operator, and provision the capability through trusted database administration after the review migration is applied. Capability grants, updates, and revocations create audit events.
- Report detail reads and triage are local-only until migrations 42–46 are approved and applied. This queue does not provide replies, outbound notifications, enforcement, or an appeals process.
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
