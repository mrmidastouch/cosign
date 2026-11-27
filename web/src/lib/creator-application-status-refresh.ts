import type { ApplicationState, CreatorApplicationStatus } from "./supabase/applications";

const automaticRefreshStates = new Set<ApplicationState>(["submitted", "under_review"]);

export function shouldRefreshCreatorApplicationStatus(state: ApplicationState | null): boolean {
  return state === null || automaticRefreshStates.has(state);
}

export function canRefreshCreatorApplicationStatusNow(input: {
  ownerSessionValid: boolean;
  visible: boolean;
  hasReceipt: boolean;
  state: ApplicationState | null;
  applying: boolean;
  withdrawing: boolean;
  confirmingWithdrawal: boolean;
  statusReadInFlight: boolean;
}): boolean {
  return input.ownerSessionValid && input.visible && input.hasReceipt
    && shouldRefreshCreatorApplicationStatus(input.state)
    && !input.applying && !input.withdrawing && !input.confirmingWithdrawal
    && !input.statusReadInFlight;
}

/** Apply a status read only when it still belongs to the visible receipt. */
export function matchingCreatorApplicationState(
  receiptId: string,
  status: CreatorApplicationStatus | null,
  currentState: ApplicationState | null = null,
): ApplicationState | null {
  if (!status || status.application_id.toLowerCase() !== receiptId.toLowerCase()) return null;
  if (currentState === "accepted" || currentState === "passed"
      || currentState === "withdrawn_by_creator" || currentState === "campaign_closed") {
    return currentState;
  }
  if (currentState === "under_review" && status.application_state === "submitted") {
    return currentState;
  }
  return status.application_state;
}
