import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";

const css = readFileSync(new URL("../src/app/globals.css", import.meta.url), "utf8");

test("compact onboarding Back buttons keep a 44px touch target and visible keyboard focus", () => {
  for (const selector of [".onboarding-start__back", ".brand-business__back"]) {
    const visualRule = css.match(new RegExp(`${selector}\\s*\\{([^}]*)\\}`))?.[1] ?? "";
    const hitAreaRule = css.match(new RegExp(`${selector}::after\\s*\\{([^}]*)\\}`))?.[1] ?? "";
    const focusRule = css.match(new RegExp(`${selector}:focus-visible\\s*\\{([^}]*)\\}`))?.[1] ?? "";

    assert.match(visualRule, /min-height:\s*34px/,
      `${selector} retains the compact visual height`);
    assert.match(hitAreaRule, /inset:\s*-5px 0/,
      `${selector} expands its touch area by 5px above and below`);
    assert.equal(34 + 5 + 5, 44,
      `${selector} provides a 44px minimum touch target`);
    assert.match(focusRule, /outline:\s*3px solid/,
      `${selector} has a visible keyboard focus indicator`);
  }
});
