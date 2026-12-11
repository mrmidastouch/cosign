# Domain and account setup for launch

This is the founder-facing checklist for getting real Cosign accounts ready. Local iOS and website demos do not need a purchased domain or a real user account.

## Current domain and hosting status

`join-cosign.com` is registered at Namecheap. The `support@join-cosign.com` mailbox is active and forwards to the owner's Gmail. Brevo's `mail.join-cosign.com` sending domain and `notifications@mail.join-cosign.com` sender are authenticated. Netlify is the selected hosting provider. Production hosting, DNS, production-origin Auth and controlled production login remain unverified; confirm the commercial plan and usage limits before production deployment. Signup and recovery remain gated until the production origin and email callbacks are tested.

The private GitHub repository `mrmidastouch/cosign` is linked to the separate private Netlify project `cosign-staging-private`. Its private branch preview is `https://codex-staging-preview-current--cosign-staging-private.netlify.app`, built from `codex/staging-preview-current` with the root `netlify.toml` and Next.js runtime. `LouaeIsmail` has the Owner-approved repository write access needed for this team's private branch builds. Project and preview visibility and deploy logs were verified private; the team's pre-existing public defaults were restored. Netlify reports production deploys paused because the team has only operational credits remaining. No production DNS or billing change was made.

The preview connects to Staging `uezrfdruqotvwzlzglqi` and enables the onboarding, Creator Desk, Community, Brand Desk and Brand Campaigns previews. A synthetic Creator completed setup after the Owner-approved Google account connected `@prodbyrazi`. Paired Staging Friend checks covered requests, bidirectional messages, exact notification opening, receipt recovery and blocking, as detailed in `web/QA_CHECKLIST.md`. The YouTube scope mismatch found during acceptance was corrected in the Staging function and website. After those tests, the Staging YouTube switch returned to `false`, its temporary web-origin secret was removed, and the branch's temporary YouTube, deal-chat and Creator-room test settings were removed or disabled. The notification feed is consequently unavailable until its required preview gates are deliberately enabled again. The private branch's Brand preview switches were enabled for the controlled read-only campaign and applicant refresh checks.

The preview branch contains the website snapshot, not the untracked shared YouTube function source. The function fix is in the local worktree and was applied directly to the Staging Edge Function; include it in the eventual reviewed source change. The local checkout contains substantial additional uncommitted work. The redesigned website and generated campaign visual are on the private branch preview; broad provider acceptance and production release remain open.

Do not enter web-host DNS records until a hosting provider has been selected and supplies its exact records. Do not point production email callbacks at localhost.

### Staging website preview preparation

- Deploy a reviewed snapshot of the current `web/` tree and root `netlify.toml`; the remote branch alone does not include the current uncommitted changes. Exclude `.env*`, credentials, local QA files, and generated dependencies from the source upload. Do not publish it to the production site or change production DNS.
- In the preview environment set `NEXT_PUBLIC_COSIGN_BACKEND_ENV=staging`, `NEXT_PUBLIC_SUPABASE_URL` to the exact Staging project, and `NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY` to its publishable key. Set `COSIGN_SITE_ORIGIN` to the preview's exact HTTPS origin. Public client values are compiled into the browser bundle, so rebuild after changing them. Never put a service-role key or provider secret in the web build.
- For the authorized Friend test, set `COSIGN_ENABLE_ONBOARDING_PREVIEW`, `COSIGN_ENABLE_CREATOR_DESK_PREVIEW`, `COSIGN_ENABLE_CREATOR_COMMUNITY_PREVIEW`, and `COSIGN_ENABLE_NOTIFICATIONS_PREVIEW` to `true` in that preview only. The two Friend receipt/notice migrations are already installed in Staging. Keep signup, recovery, email/push delivery, payments, withdrawals, and rewards closed under their existing gates.
- Actual YouTube connection requires a controlled Creator channel, an exact HTTPS origin in the web and Staging Edge allowlists, and the Staging-only YouTube provider gate. Configure and enable those only for the controlled acceptance window; return them to their prior off state afterward. A build with these settings alone does not prove OAuth, Creator completion, or Friend delivery.
- Verify the preview origin and backend target before signing in, then test the two authorized Creator accounts, the accepted friendship, send/retry, exact in-app notice, and blocking. Record build and fixture evidence in the website QA checklist; do not substitute a typed handle for provider verification.

## What Razi needs to provide

When ready, send or select:

1. The preferred public address, such as the root domain or `www` version. We will choose one canonical address and redirect the other.
2. Confirm the Netlify commercial plan and spend limits before production deployment.
3. Confirm the production Netlify project and exact DNS records before changing Namecheap. The existing `cosign-staging-private` project is for Staging preview; it does not establish production hosting or DNS.

Do not send passwords, API keys, or recovery codes in chat. Connect the relevant account through its approved integration or enter credentials directly in the provider dashboard.

## Setup after the domain and host are chosen

1. Deploy the website and verify its canonical address serves over HTTPS.
2. Set the production `COSIGN_SITE_ORIGIN` to that origin only, for example `https://www.example.com` (no path or query string).
3. In Supabase Auth, set the Site URL to the canonical address and allow the exact callback URLs used by the clients:
   - Web email confirmation: `https://<canonical-host>/auth/callback`
   - Web password recovery: `https://<canonical-host>/auth/callback?flow=recovery`. A reset that starts on a protected page can include an encoded `next` path on this callback. Verify that return during the hosted recovery round-trip.
   - iOS confirmation and recovery: the final bundle-identifier callbacks documented in [Onboarding and auth roles](08_ONBOARDING_AUTH_ROLES.md).
4. Configure hosted Supabase Auth SMTP and confirmation/recovery templates using the authenticated Brevo sender, then verify signup and password-recovery round-trips with a controlled QA inbox. For Brevo use `smtp-relay.brevo.com`, port `587`, the account's SMTP login and an SMTP key (not an API key), and `notifications@mail.join-cosign.com` as the sender. Keep the SMTP key only in Supabase Auth configuration / the owner's password manager.
5. Test with controlled Creator and Brand accounts: signup, email confirmation, sign-in on web and iOS, password recovery, sign-out, and role isolation. Keep public signup disabled until these checks pass.

Supabase's [redirect URL guide](https://supabase.com/docs/guides/auth/redirect-urls) explains the Site URL and callback allowlist. Its [email template guide](https://supabase.com/docs/guides/auth/auth-email-templates) documents the confirmation and recovery template variables.

The repository now includes branded local confirmation and password-recovery templates in `supabase/templates/`, referenced by the local `supabase/config.toml`. These prepare local Auth testing only; they have not been applied to hosted Auth. Before configuring hosted templates, check the project's plan and SMTP setup: Supabase's [email-template policy update](https://supabase.com/changelog/46599-changes-to-email-template-customisation-on-free-tier) says new Free-tier projects using Supabase's default SMTP cannot customize Auth templates. An eligible plan or a custom SMTP provider may be needed.

Current hosted state, checked 2026-11-09: Supabase Staging Auth has custom SMTP enabled with Brevo (`smtp-relay.brevo.com:587`) and sender `notifications@mail.join-cosign.com` / `Cosign`. One Staging Auth confirmation message was received in the authorized owner inbox from that sender. This verifies delivery only; the confirmation link/callback and password-recovery round-trip are still unaccepted. Production Auth SMTP remains unconfigured and unverified. Do not copy or log the stored SMTP credential. The web signup/recovery gates require `COSIGN_AUTH_EMAIL_DELIVERY_VERIFIED=true` in addition to their existing flow flags and callback checks; set it only after the confirmation and recovery round-trips pass in that environment. Local development continues to use its local email test flow.

### Branded Supabase Auth hostname

The Staging Google handoff currently exposes the project’s `*.supabase.co` hostname. A Supabase Custom Domain can brand that OAuth handoff with an Owner-controlled subdomain such as `auth-staging.join-cosign.com`; this is a paid add-on on a paid Supabase plan, billed by the hour and outside the Spend Cap. Each project accepts one custom hostname, and Staging and Production need different subdomains. Before choosing it, confirm the current add-on price and plan in Supabase Billing.

For each environment, prepare the project by adding a CNAME from its chosen subdomain to that project’s `*.supabase.co` hostname, register the custom hostname with Supabase, add Supabase’s `_acme-challenge` TXT record, and wait for verification and TLS issuance. Before activation, add the new `https://<auth-host>/auth/v1/callback` URL to every enabled OAuth provider configuration (Google, Meta, and Apple as applicable) and validate Staging sign-in and native callbacks. Supabase Auth advertises the custom hostname once activated; Supabase’s CLI reference warns that third-party provider sign-in stops working on the default project hostname after activation, so provider callback updates must come first. Keep current client endpoints and the Staging `*.supabase.co` host until the new Staging hostname and every OAuth callback have passed acceptance. No domain, DNS, billing, OAuth-provider, or hosted Supabase setting was changed for this checklist update.

Reference: Supabase [Custom Domains](https://supabase.com/docs/guides/platform/custom-domains), [Custom Domain usage](https://supabase.com/docs/guides/platform/manage-your-usage/custom-domains), and [CLI domain activation](https://supabase.com/docs/reference/cli/supabase-config).

## Still needed for release

- The iOS associated-domain endpoint is not yet live: on 2026-12-04, `https://join-cosign.com/.well-known/apple-app-site-association` and Apple's association cache both returned HTTP 404. The private Netlify branch preview deployed successfully on 2026-12-02 and, after Netlify authentication, served JSON with app ID `DFJXDBVT57.com.join-cosign.ios`, matching `applinks:join-cosign.com` in the iOS entitlement. An unauthenticated recheck on December 3 reached Netlify team protection, so that private preview cannot satisfy Apple's public fetch for the canonical domain. Before Universal Link acceptance, deploy the approved website to the canonical host and verify that exact HTTPS endpoint returns the expected JSON without redirects, then verify Apple's cache and the signed app on a device. No production deployment or DNS change was made by this check.
- On December 11, a fresh direct public readback of the canonical association URL still returned HTTP 404 with `text/html; charset=utf-8` and no redirect. The current source includes `/auth/tiktok/callback` and the matching app identifier. The public-host rollout and subsequent Apple cache and device checks remain open.
- The optimized private-preview build also served the association route locally with HTTP 200, `application/json`, no redirect, and the matching app ID and profile, campaign and Support paths. A focused route regression was added to the private preview branch. This is not proof of public hosting or Apple cache acceptance.
- Production hosting, canonical HTTPS origin, and exact DNS/callback configuration.
- A final iOS bundle identifier and Apple Developer signing/capability setup for signed device builds and TestFlight.
- Complete Apple sign-in setup and publish/verify the Google OAuth consent screen before enabling production provider buttons.
- Production Supabase Auth SMTP/templates and confirmed signup/password-recovery round-trips; complete the Staging confirmation callback and password-recovery acceptance. Brevo sender authentication is already complete, and Staging SMTP delivery is verified as of 2026-11-09.

The current Xcode and website demos use clearly labeled sample data. They do not create accounts or send email. Do not enable production signup by changing a preview flag alone.
