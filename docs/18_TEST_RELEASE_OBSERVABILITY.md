# TEST_RELEASE_OBSERVABILITY

## Testing layers
- Unit tests for validation, state reducers, money/rank calculations, formatting, and permission helpers.
- Database/RLS tests for every private table/bucket policy.
- Integration tests for auth, campaign/application, contract, messaging, analytics adapters, payment adapter, notifications.
- UI tests for critical creator and brand journeys.
- Concurrency/idempotency tests for application, accept/outreach, contract signing, payment submission, quest credit, messages/webhooks.
- Accessibility checks: Dynamic Type, VoiceOver, Reduce Motion, contrast, keyboard.
- Web responsive/cross-browser checks.

## Launch-critical end-to-end journeys
1. Creator signup → profile → Board → Apply.
2. Brand signup → campaign → applicant/outreach → contract.
3. Creator signs → campaign starts → deliverables → feedback/revision → creator marks complete → brand approval/dispute.
4. Payment due → awaiting funding → pending → available → withdrawal test flow once processor selected.
5. Messaging/notifications deep-link across devices.
6. Account disconnect/reconnect and truthful metric state.
7. Friend/circle permissions.
8. Support/report submission to operator queue.

## Observability
Track failures for auth, uploads/media links, database mutations, realtime/message delivery, push/email, provider sync, contract generation/signing, payment states, withdrawals, support ticket delivery, background jobs. Use privacy-safe structured logging and correlation IDs. Never log secrets, raw bank/tax identifiers, private message bodies unless explicitly necessary and protected.

## Release environments
Use separate development/staging/production environment configuration. Do not point local/debug builds at production by accident. Migrations are reviewed/applied deliberately. Seed/demo fixtures remain outside production user data.

## App Store/web release gate
No live claim for a feature until the real service, failure path, privacy disclosure, and support/operational ownership exist.
