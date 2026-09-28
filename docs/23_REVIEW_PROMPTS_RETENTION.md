# REVIEW_PROMPTS_RETENTION

## App Store review prompt principles

Ask for an App Store review only after genuine positive product value. Never gate support, manipulate sentiment, or repeatedly interrupt the user.

### Recommended creator trigger
Consider the system review request after one of these, with cooldown/eligibility checks:
- first successfully completed withdrawal, or
- first successfully completed paid campaign after payment becomes available/withdrawn, or
- later meaningful success milestone after several completed deals if the first moment was suppressed.

The native app implements the later Creator fallback after three server-confirmed completed deals. It waits for all deal pages to load, suppresses the request while any deal remains active, and stores a one-year cooldown per signed-in account on that device. Payment-backed first-success triggers remain unavailable until payments are implemented.

### Recommended brand trigger
Consider the review request after:
- first successfully completed creator campaign with contract, deliverables, and payment completed without active dispute, or
- later successful campaign milestone if the system prompt was previously unavailable/suppressed.

### Never prompt
- first launch/onboarding
- immediately after signup
- after rejection/pass/non-selection
- after a dispute
- after payment/funding/withdrawal failure
- while a critical task is due
- repeatedly on every success

Use the platform review API and respect that the OS decides whether the prompt appears. Do not create a pre-prompt that asks if the user loves Cosign and routes unhappy people away from public reviews.

## Retention

Retention surfaces useful unfinished work: next campaign action, brand message, contract, due deliverable, payment availability, relevant opportunity, rank/quest progress, circle/friend activity. Do not manufacture urgency or fake streak loss.
