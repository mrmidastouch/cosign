export type EmailAuthMode = "intro" | "welcome" | "signup" | "signin" | "recovery";
export type EmailAuthFocusTarget = EmailAuthMode | "status";

export function resolveEmailAuthFocusTarget(input: {
  mode: EmailAuthMode;
  confirmation: boolean;
  recoveryRequested: boolean;
  requested: EmailAuthFocusTarget | null;
}): EmailAuthFocusTarget {
  return input.requested
    ?? (input.confirmation || input.recoveryRequested ? "status" : input.mode);
}
