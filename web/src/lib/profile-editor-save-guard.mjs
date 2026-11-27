export function createProfileEditorSaveGuard() {
  let generation = 0;

  return {
    capture() {
      return generation;
    },
    isCurrent(requestGeneration) {
      return requestGeneration === generation;
    },
    invalidate() {
      generation += 1;
    },
  };
}

// A failed network check does not prove that the signed-in owner changed.
export function isRetryableOwnerCheckError(error) {
  return !!error && (error.name === "AuthRetryableFetchError"
    || (typeof error.status === "number" && error.status >= 500));
}
