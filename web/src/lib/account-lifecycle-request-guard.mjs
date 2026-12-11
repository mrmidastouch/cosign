export function createAccountLifecycleRequestGuard() {
  let identityGeneration = 0;
  let statusRequestGeneration = 0;

  return {
    captureIdentity() {
      return identityGeneration;
    },
    isCurrentIdentity(generation) {
      return generation === identityGeneration;
    },
    invalidateIdentity() {
      identityGeneration += 1;
      statusRequestGeneration += 1;
    },
    beginStatusRequest() {
      statusRequestGeneration += 1;
      return statusRequestGeneration;
    },
    isLatestStatusRequest(generation) {
      return generation === statusRequestGeneration;
    },
    invalidateStatusRequests() {
      statusRequestGeneration += 1;
    },
  };
}
