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

export function isUnsentProfileConflict(phase, currentRevision, expectedRevision) {
  return phase !== "uncertain" && currentRevision > expectedRevision;
}

// A request may never settle (for example, after a connection drops). Keep the
// exact attempt available for retry; a timed-out write may still have committed.
export async function withProfileSaveTimeout(promise, timeoutMs = 15000) {
  let timer;
  try {
    return await Promise.race([
      promise,
      new Promise((_, reject) => { timer = setTimeout(() => reject(new Error("profile_save_timeout")), timeoutMs); }),
    ]);
  } finally {
    clearTimeout(timer);
  }
}
