const previewEnvironments = new Set(["development", "staging"]);

export function isAuthPreviewEnvironment(environment) {
  return previewEnvironments.has(environment);
}

export function authEmailDeliveryReady(environment, verified = false) {
  if (environment === "development") return true;
  return (environment === "staging" || environment === "production") && verified === true;
}

export function authFlowAvailable(environment, {
  previewEnabled = false,
  productionEnabled = false,
  callbackConfigurationReady = false,
} = {}) {
  if (!callbackConfigurationReady) return false;
  if (environment === "production") return productionEnabled;
  return isAuthPreviewEnvironment(environment) && previewEnabled;
}

export function emailSignupAvailableFromAuthSettings(launchReady, settings) {
  return launchReady
    && settings?.disable_signup === false
    && settings?.external?.email === true;
}

export function resolvePublicPrimaryAction(signupAvailable, signInAvailable, fallbackHref, fallbackLabel, signupRole, authenticated = false) {
  if (authenticated) return { href: "/app", label: "Open workspace" };
  const href = signupAvailable
    ? "/auth?mode=signup"
    : signInAvailable ? "/auth?mode=signin" : fallbackHref;
  return {
    href: signupAvailable && signupRole ? `${href}&role=${signupRole}` : href,
    label: signupAvailable ? "Create account" : signInAvailable ? "Sign in" : fallbackLabel,
  };
}

