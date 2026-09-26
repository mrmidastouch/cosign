/**
 * @param {string | undefined} billingFlag
 * @param {boolean} brandDeskReady
 */
export function brandBillingPreviewAllowed(billingFlag, brandDeskReady) {
  return billingFlag === "true" && brandDeskReady;
}
