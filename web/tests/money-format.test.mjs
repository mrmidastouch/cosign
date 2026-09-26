import assert from "node:assert/strict";
import test from "node:test";
import {
  currencyFractionDigits, formatMinorCurrency, minorCurrencyToInput,
} from "../src/lib/money-format.mjs";

test("minor-unit currency formatting handles zero-, two-, and three-decimal currencies", () => {
  assert.equal(formatMinorCurrency(12550, "USD", "en-US"), "$125.50");
  assert.equal(formatMinorCurrency(1200, "JPY", "en-US"), "¥1,200");
  assert.equal(formatMinorCurrency(12550, "KWD", "en-US"), "KWD 12.550");
  assert.equal(currencyFractionDigits("JPY", "en-US"), 0);
  assert.equal(currencyFractionDigits("USD", "en-US"), 2);
  assert.equal(currencyFractionDigits("KWD", "en-US"), 3);
});

test("currency formatter rejects missing, negative, unsafe, and malformed amounts", () => {
  assert.equal(formatMinorCurrency(null, "USD", "en-US"), null);
  assert.equal(formatMinorCurrency(1.2, "USD", "en-US"), null);
  assert.equal(formatMinorCurrency(-1, "USD", "en-US"), null);
  assert.equal(formatMinorCurrency(Number.MAX_SAFE_INTEGER + 1, "USD", "en-US"), null);
  assert.equal(formatMinorCurrency(500, "usd", "en-US"), "$5.00");
  assert.equal(formatMinorCurrency(500, "US", "en-US"), null);
  assert.equal(formatMinorCurrency(500, "ZZZ", "en-US"), "ZZZ 5.00");
});

test("campaign form values preserve exact currency precision", () => {
  assert.equal(minorCurrencyToInput(12550, "USD"), "125.50");
  assert.equal(minorCurrencyToInput(1200, "JPY"), "1200");
  assert.equal(minorCurrencyToInput(12550, "KWD"), "12.550");
  assert.equal(minorCurrencyToInput(null, "USD"), "");
  assert.throws(() => minorCurrencyToInput(-1, "USD"), /nonnegative safe integer/);
  assert.throws(() => minorCurrencyToInput(100, "US"), /three-letter code/);
});
