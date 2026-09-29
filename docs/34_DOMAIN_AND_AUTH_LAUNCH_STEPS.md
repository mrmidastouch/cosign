# Domain and account setup for launch

This is the founder-facing checklist for getting real Cosign accounts ready. Local iOS and website demos do not need a purchased domain or a real user account.

## When to buy the domain

Choose and buy the domain before enabling new-account signup and password recovery, and before the public beta. It is not needed to keep building or to view the local demos. Those flows stay gated until the production website has a stable HTTPS address and the matching Supabase email links are tested. The existing-member sign-in screen is available on the website, but a controlled-account end-to-end login has not been verified.

The current local website is configured to reach the production Supabase project, but its signup preview flag and `COSIGN_SITE_ORIGIN` are unset. Signup correctly remains closed: loopback callbacks are allowed only with a development backend, not the production project. Do not open the local signup gate or point production email callbacks at localhost.

Buy it in an account you control. The hosting provider is still undecided, so do not enter DNS records until a host has been chosen and gives us its exact records. We can use the selected domain to finish canonical website links and email callbacks once hosting is selected.

## What Razi needs to provide

When ready, send or select:

1. The exact domain you registered.
2. The preferred public address, such as the root domain or `www` version. We will choose one canonical address and redirect the other.
3. The hosting provider for the Next.js website.
4. Access to the registrar and hosting settings, or the host's exact DNS records so you can enter them.
5. The sender name and address for confirmation and recovery email. The delivery provider and domain authentication still need to be configured.

Do not send passwords, API keys, or recovery codes in chat. Connect the relevant account through its approved integration or enter credentials directly in the provider dashboard.

## Setup after the domain and host are chosen

1. Deploy the website and verify its canonical address serves over HTTPS.
2. Set the production `COSIGN_SITE_ORIGIN` to that origin only, for example `https://www.example.com` (no path or query string).
3. In Supabase Auth, set the Site URL to the canonical address and allow the exact callback URLs used by the clients:
   - Web email confirmation: `https://<canonical-host>/auth/callback`
   - Web password recovery: `https://<canonical-host>/auth/callback?flow=recovery`
   - iOS confirmation and recovery: the final bundle-identifier callbacks documented in [Onboarding and auth roles](08_ONBOARDING_AUTH_ROLES.md).
4. Configure confirmation and recovery email templates and the production email sender.
5. Test with controlled Creator and Brand accounts: signup, email confirmation, sign-in on web and iOS, password recovery, sign-out, and role isolation. Keep public signup disabled until these checks pass.

Supabase's [redirect URL guide](https://supabase.com/docs/guides/auth/redirect-urls) explains the Site URL and callback allowlist. Its [email template guide](https://supabase.com/docs/guides/auth/auth-email-templates) documents the confirmation and recovery template variables.

The repository now includes branded local confirmation and password-recovery templates in `supabase/templates/`, referenced by the local `supabase/config.toml`. These prepare local Auth testing only; they have not been applied to hosted Auth. Before configuring hosted templates, check the project's plan and SMTP setup: Supabase's [email-template policy update](https://supabase.com/changelog/46599-changes-to-email-template-customisation-on-free-tier) says new Free-tier projects using Supabase's default SMTP cannot customize Auth templates. An eligible plan or a custom SMTP provider may be needed.

## Still needed for release

- A final iOS bundle identifier and Apple Developer account setup for signed device builds and TestFlight.
- Apple and Google OAuth credentials if those sign-in buttons are to be enabled.
- A chosen production email delivery configuration.

The current Xcode and website demos use clearly labeled sample data. They do not create accounts or send email. Do not enable production signup by changing a preview flag alone.
