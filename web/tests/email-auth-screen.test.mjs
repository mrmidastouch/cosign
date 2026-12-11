import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";

const screen = readFileSync(
  new URL("../src/components/auth/email-auth-screen.tsx", import.meta.url),
  "utf8",
);
const styles = readFileSync(
  new URL("../src/app/globals.css", import.meta.url),
  "utf8",
);

test("email sign-in opens directly on a focused, concise email form", () => {
  assert.match(screen, /initialMode = "intro"/);
  assert.match(screen, /return initialMode === "signup" \? "signup" : "signin"/);
  assert.match(screen, /tabIndex=\{-1\}>\{mode === "signup" \? "Create account"[\s\S]*?: "Sign in"\}<\/h1>/);
  assert.match(screen, /mode !== "signin" && <p className="email-auth__intro">/);
  assert.doesNotMatch(screen, /Welcome back\. Sign in with your email and password\./);
  assert.doesNotMatch(screen, /\b(?:demo|preview|explore the app)\b/i);
});

test("social options render only for available providers without unavailable-provider copy", () => {
  assert.match(screen, /apple: siteOrigin !== null && socialAuthProviders\.apple/);
  assert.match(screen, /google: siteOrigin !== null && socialAuthProviders\.google/);
  assert.match(screen, /availableSocialProviders\.apple && <button[\s\S]*?Continue with Apple/);
  assert.match(screen, /availableSocialProviders\.google && <button[\s\S]*?Continue with Google/);
  assert.match(screen, /if \(busyRef\.current \|\| !availableSocialProviders\[provider\] \|\| !siteOrigin\) return/);
  assert.match(screen, /const hasSocialProviders = availableSocialProviders\.apple \|\| availableSocialProviders\.google/);
  const providerActions = screen.match(/\{\(hasSocialProviders \|\| providerError\) && <div className="email-auth__social-actions[^\"]*">[\s\S]*?socialProviderButtons\(\)[\s\S]*?\{providerError && <p className="email-auth__error email-auth__provider-error" role="alert">\{providerError\}<\/p>\}[\s\S]*?<\/div>\}/)?.[0];
  assert.ok(providerActions, "provider failures stay inside the provider controls group");
  assert.match(screen, /\{\(mode === "signin" \|\| mode === "signup"\) && <>[\s\S]*?\(hasSocialProviders \|\| providerError\)[\s\S]*?providerError && <p className="email-auth__error email-auth__provider-error" role="alert">\{providerError\}<\/p>/,
    "provider startup and callback errors stay visible beside the provider controls for sign-in and signup");
  assert.match(screen, /hasSocialProviders && <p className="email-auth__divider" aria-hidden="true">\s*\{mode === "signup" \? "or create with" : "or continue with"\}/,
    "the provider divider names the correct action in sign-in and signup modes");
  assert.match(screen, /socialProviderButtons\(\)/,
    "the responsive provider group uses the Google mark");
  assert.ok(screen.indexOf("email-auth__social-actions\">") > screen.indexOf("</form>"),
    "social sign-in follows the email form as a separate alternative at every width");
  assert.match(screen, /function GoogleMark\(\)[\s\S]*?viewBox="0 0 48 48" aria-hidden="true" focusable="false"/);
  assert.match(styles, /\.email-auth__google-mark \{ position: absolute; left: 17px; width: 20px; height: 20px; flex: none; display: block;/,
    "the Google mark stays visible in the responsive provider button");
  assert.match(screen, /setProviderError\(socialSignInFailureMessage\(provider, cause\)\)/);
  assert.match(screen, /function socialSignInFailureMessage\(provider: SocialAuthProvider, cause: unknown\)[\s\S]*?status === 429[\s\S]*?provider_disabled/);
  assert.doesNotMatch(screen, /socialAvailabilityMessage|aren’t available here/);
});

test("field validation stays beside its input and brings that field into view", () => {
  assert.match(screen, /function showFieldError\(field: "email" \| "password" \| "password-confirmation", message: string\)/);
  assert.match(screen, /input\?\.focus\(\);\s*input\?\.scrollIntoView\(\{ block: "nearest" \}\);/);
  assert.match(screen, /showFieldError\("password", "Enter your password\."\)/);
  assert.match(screen, /aria-describedby=\{errorField === "password" \? fieldErrorId : undefined\}[\s\S]*?\{errorField === "password" && error && <p id="email-auth-password-error" className="email-auth__error email-auth__field-error" role="alert">\{error\}<\/p>\}/);
  assert.match(screen, /const formError = error && !errorField \? error : null/);
});

test("email signup requires a matching confirmation before calling Supabase", () => {
  assert.match(screen, /const \[passwordConfirmation, setPasswordConfirmation\] = useState\(""\);/);
  assert.match(screen, /mode === "signup" && password !== passwordConfirmation[\s\S]*?showFieldError\("password-confirmation", "Those passwords don’t match\."\);/);
  assert.match(screen, /<label htmlFor="email-auth-password-confirmation">Confirm password<\/label>/);
  assert.match(screen, /id="email-auth-password-confirmation" type="password"[\s\S]*?autoComplete="new-password" required value=\{passwordConfirmation\}/);
  assert.match(screen, /aria-invalid=\{errorField === "password-confirmation" && error \? true : undefined\}/);
  assert.match(screen, /password !== passwordConfirmation[\s\S]*?return;[\s\S]*?const outcome = await services\.signUp/);
});

test("auth mutations reserve a synchronous lock before calling the provider", () => {
  assert.match(screen, /const busyRef = useRef\(false\);/);
  assert.match(screen, /async function submit\(event: FormEvent<HTMLFormElement>\) \{\s*event\.preventDefault\(\);\s*if \(busyRef\.current\) return;/);
  assert.match(screen, /busyRef\.current = true;\s*setBusy\(true\);[\s\S]*?await services\.(?:recover|signUp|signIn)\([\s\S]*?finally \{\s*busyRef\.current = false;\s*setBusy\(false\);/);
  assert.match(screen, /async function resendConfirmationEmail\(\) \{\s*if \(busyRef\.current\) return;[\s\S]*?busyRef\.current = true;\s*setBusy\(true\);[\s\S]*?await services\.resendSignupConfirmation[\s\S]*?finally \{\s*busyRef\.current = false;/);
  assert.match(screen, /async function startProviderSignIn\(provider: SocialAuthProvider\) \{\s*if \(busyRef\.current \|\|[\s\S]*?busyRef\.current = true;\s*setBusy\(true\);/);
  assert.match(screen, /function switchMode\(next: Mode\) \{\s*if \(busyRef\.current\) return;/);
});

test("email auth keeps recovery, signup, focus, and legal paths available behind their gates", () => {
  assert.match(screen, /passwordRecoveryAvailable = recoveryReady && siteOrigin !== null/);
  assert.match(screen, /mode === "signin" && passwordRecoveryAvailable &&[\s\S]*?Forgot password\?/);
  assert.match(screen, /mode === "signin" && signupReady &&[\s\S]*?Create an account/);
  assert.match(screen, /await services\.signIn\(address, password\);[\s\S]*?onAuthenticated\("signin"\)/);
  assert.match(screen, /autoComplete="email"/);
  assert.match(screen, /autoComplete=\{mode === "signup" \? "new-password" : "current-password"\}/);
  assert.match(screen, /heading\?\.focus\(\{ preventScroll: true \}\)/);
  for (const href of ["/terms", "/privacy", "/community-guidelines"]) {
    assert.ok(screen.includes(`href="${href}"`), `legal link ${href} remains available`);
  }
  assert.doesNotMatch(screen, /href="\/account-deletion"/, "account deletion is managed from authenticated settings");
});
