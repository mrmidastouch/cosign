# ONBOARDING_AUTH_ROLES

## Locked role model

Creator signup and Brand signup are separate screens and separate onboarding flows. A shared early role route may send the person to the appropriate flow, but the forms themselves do not become one role-toggle form. Staff is a separately provisioned third account type: Staff accounts can switch between the Creator and Brand sections with the top-right selector. Regular Creator and Brand accounts never see that selector and may not enter the other section. A Staff section switch grants workspace navigation only; sensitive records and actions still require their own server-side capability checks and audit coverage.

## Recommended launch sequence

### Shared first impression
1. Light-first Cosign logo/transition.
2. Two or three concise intro/value slides based on the existing onboarding mood.
3. Welcome/auth entry.
4. Choose Creator signup or Brand signup.
5. Enter role-specific setup using the saved appearance or the device setting; Light, Dark, and Device controls are available later in signed-in Settings only (`APP-052`).
6. Enter the selected role-specific onboarding.
7. Review and finish.
8. Land on the correct Desk.

### Creator route
1. Name and globally unique Cosign handle.
2. Optional profile photo.
3. Connect initial TikTok/Instagram/YouTube/Facebook accounts; allow up to two of each in onboarding and more later.
4. Experience.
5. Campaign types to see: TikTok Shop, UGC, Meta Ads.
6. Optional intro/about.
7. 1–5 niches.
8. 3–5 Creative Signature traits.
9. 3–6 work examples/links.
10. Review.
11. Create profile and open Creator Desk.

### Brand route
1. Brand/company name and globally unique Cosign handle.
2. Brand logo.
3. Work email; verify before consequential actions.
4. Website/phone as appropriate.
5. Years in business.
6. Industry/focus.
7. About description.
8. Campaign types of interest.
9. Partnership/success goal.
10. Verification/setup explanation.
11. Review.
12. Create brand workspace and open Brand Desk.

## Auth providers

Production should support Sign in with Apple, Google, and email once configured. Do not claim any provider is active until the provider is configured end-to-end on iOS, web, Supabase, callback URLs, and production domains.

The web and native clients include Supabase OAuth adapters for Apple and Google. These adapters request sign-in identity only; they do not request Gmail, Google Drive, Apple Mail, or mailbox access. Keep each provider behind its default-off preview flag until the provider credentials, Supabase provider settings, and exact web/native callback URLs are configured and tested with a controlled account.

The private web email preview requires a canonical `COSIGN_SITE_ORIGIN` for signup and recovery callback links. Use an HTTPS origin with no path, query, or credentials; local HTTP is allowed only for development. Register exactly that origin's `/auth/callback` URL, including the `?flow=recovery` variant, in Supabase Auth before enabling the web preview.

Native iOS email signup uses the app's bundle-matched PKCE callback `com.join-cosign.ios://auth/signup-confirmation`; password recovery uses `com.join-cosign.ios://auth/recovery`. Register both exact URLs in Supabase Auth. Preview builds use `COSIGN_ENABLE_EMAIL_SIGNUP_PREVIEW` and `COSIGN_ENABLE_EMAIL_RECOVERY_PREVIEW`; production builds use the separate `COSIGN_ENABLE_EMAIL_SIGNUP` and `COSIGN_ENABLE_EMAIL_RECOVERY` settings, both default-off. A validated production Supabase configuration opens the iOS sign-in entry, while signup and recovery remain unavailable until their settings are deliberately enabled. Do not redirect native requests to the website callback: each PKCE verifier is held by its requesting client, so only that client can exchange its code. Staging QA Preview may enable native signup/recovery for controlled confirmation and reset acceptance once SMTP and the exact callbacks are configured. Keep public web and Release signup/recovery off until those end-to-end checks pass and the Owner gives the release call.

Brand work-email verification uses a separate one-time challenge. iOS requests the native callback `com.join-cosign.ios://auth/brand-work-email-verification#token=…`, validates the bundle scheme, path and token, and consumes the challenge through its configured Edge Function. Web Preview keeps its HTTPS verification page. The token remains in the fragment and is never logged or persisted by iOS. Release requires the validated Production workspace configuration and an explicit `COSIGN_ENABLE_BRAND_WORK_EMAIL_VERIFICATION` opt-in in both the iOS build and Edge Function. Release delivery stays off until acceptance and the release call.

The first confirmation records proof and one audit event. A retry of the same link can recover confirmation within the original 30 minutes while the same owner, unpublished Brand draft, saved address, and proof still match. Issuing a replacement link supersedes the previous link.

## Draft/resume behavior

After authentication, onboarding progress should be server-backed. Closing the app/site and returning should resume the last incomplete step with values preserved. Back returns to the prior step. Network failure preserves input. A role flow cannot accidentally drop into Desk before required setup is complete.

## Validation

- Validate fields inline.
- Never clear previously valid values because another field failed.
- Keep photos/selections while showing errors.
- Do not flash/rebuild the entire screen when an account is added or removed.
- Sixth Creative Signature choice stays unselected and explains the 3–5 limit.
- Optional fields are explicitly optional.
- Username uniqueness is centrally reserved/validated.

## Account lifecycle

Support sign in, verification, recovery, session refresh, sign out, device change, account deletion, data export, and security re-verification for sensitive credential changes. Deep links received while signed out should resume after authentication when safe.

## STOP gates

- Apple provider/capabilities: stop for Razi’s Apple account/configuration.
- Google provider: stop for OAuth client/configuration.
- Supabase auth provider setup/callbacks: stop if project access/MCP is not connected.
- Domain-dependent auth callbacks: stop for DNS/hosting configuration.
