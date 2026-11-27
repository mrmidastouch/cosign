const STRIPE_RETURN_PARAMETERS = [
  "payment_intent",
  "payment_intent_client_secret",
  "redirect_status",
];
const PAYMENT_OBLIGATION_PARAMETER = "cosign_test_obligation";
const UUID = /^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i;

/** Removes Stripe's redirect result from the URL without returning its secret. */
export function stripStripePaymentReturnParameters(value) {
  const url = new URL(value);
  const hadStripeReturn = STRIPE_RETURN_PARAMETERS.some((name) => url.searchParams.has(name));
  for (const name of STRIPE_RETURN_PARAMETERS) url.searchParams.delete(name);
  const candidateObligationID = url.searchParams.get(PAYMENT_OBLIGATION_PARAMETER);
  const returnedObligationID = candidateObligationID && UUID.test(candidateObligationID)
    ? candidateObligationID.toLowerCase() : null;
  url.searchParams.delete(PAYMENT_OBLIGATION_PARAMETER);
  const result = { hadStripeReturn, cleanURL: url.toString() };
  if (returnedObligationID) result.returnedObligationID = returnedObligationID;
  return result;
}
