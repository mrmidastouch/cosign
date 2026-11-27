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
