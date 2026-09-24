# SUPPORT_MODERATION_ADMIN

## Support
Contact Support and Report a Bug must produce real tickets/messages when support infrastructure is connected. Bug report captures description, expected behavior, optional screenshot/context with consent, app/web version, and a reference ID.

## Reporting surfaces
Support reporting for campaigns, users, messages, circle content, fraud/suspicious offers, and payment/contract issues. Preserve reporter privacy as appropriate and route to an operator queue.

## Moderation
Detect/handle misleading product descriptions, stolen/inappropriate media, suspicious offers, spam, abusive messages, impersonation, and disallowed claims. Enforcement policy/appeal standards require explicit published rules before automated account/campaign removal is treated as final.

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
