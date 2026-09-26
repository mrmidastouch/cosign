export function currencyFractionDigits(currencyCode: string, locale?: string): number;
export function formatMinorCurrency(
  minor: number | null | undefined,
  currencyCode: string | null | undefined,
  locale?: string,
): string | null;
export function minorCurrencyToInput(
  minor: number | null | undefined,
  currencyCode: string | null | undefined,
): string;
