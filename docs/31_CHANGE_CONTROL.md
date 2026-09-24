# CHANGE_CONTROL

## Product change rule

A coding agent may fix bugs, improve performance, accessibility, security, code quality, and native/web ergonomics without founder approval **only when product behavior remains materially the same**.

A founder decision is required to change:
- role-visible features/navigation meaning
- campaign/application visibility rules
- rank/credit economics or unlocks
- payment amounts/fees/schedules/withdrawal rules
- contract/deal semantics
- analytics truth/privacy rules
- public/private data visibility
- Community membership/rank gates
- subscription/pricing model
- supported campaign types
- launch platform scope

## Decision log format

When founder changes behavior, append/update `02_BUILD_DECISIONS.md` with:
- Decision ID
- date
- status
- old behavior
- new behavior
- reason/context
- impacted docs/state machines/migrations/tests

Then update affected topical docs and master bible. Do not leave contradictory docs knowingly.

## Design change rule

Because the native/web rebuild should preserve roughly 99% of the approved concept, visual deviations beyond native accessibility/ergonomics require a short design decision note with screenshot/reference and rationale.
