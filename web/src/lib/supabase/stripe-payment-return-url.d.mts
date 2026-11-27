export function stripStripePaymentReturnParameters(value: string): {
  hadStripeReturn: boolean;
  returnedObligationID?: string;
  cleanURL: string;
};
