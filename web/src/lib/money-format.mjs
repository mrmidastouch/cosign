const currencyCodePattern = /^[A-Z]{3}$/;

export function currencyFractionDigits(currencyCode, locale) {
  const currency = currencyCode.trim().toUpperCase();
  if (!currencyCodePattern.test(currency)) {
    throw new Error("Currency needs a valid three-letter code.");
  }
  try {
    return new Intl.NumberFormat(locale, { style: "currency", currency })
      .resolvedOptions().maximumFractionDigits ?? 2;
  } catch {
    throw new Error("Currency needs a valid three-letter code.");
  }
}

export function formatMinorCurrency(minor, currencyCode, locale) {
  if (minor === null || minor === undefined || !currencyCode
      || !Number.isSafeInteger(minor) || minor < 0) return null;
  try {
    const currency = currencyCode.trim().toUpperCase();
    const digits = currencyFractionDigits(currency, locale);
    return new Intl.NumberFormat(locale, { style: "currency", currency })
      .format(minor / (10 ** digits));
  } catch {
    return null;
  }
}

export function minorCurrencyToInput(minor, currencyCode) {
  if (minor === null || minor === undefined) return "";
  if (!Number.isSafeInteger(minor) || minor < 0) {
    throw new Error("Amount must be a nonnegative safe integer in minor units.");
  }
  if (!currencyCode) throw new Error("Currency needs a valid three-letter code.");
  const digits = currencyFractionDigits(currencyCode, "en");
  return (minor / (10 ** digits)).toFixed(digits);
}
