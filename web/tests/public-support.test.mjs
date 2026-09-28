import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";

const support = readFileSync(new URL("../src/app/support/page.tsx", import.meta.url), "utf8");
const contact = readFileSync(new URL("../src/app/contact/page.tsx", import.meta.url), "utf8");

test("public support opens the founder-selected Discord with clear privacy boundaries", () => {
  assert.match(support, /href="https:\/\/discord\.gg\/GXcPAjk84h"/);
  assert.match(support, /target="_blank"\s+rel="noopener noreferrer"/);
  assert.match(support, /public community space, not a private account-support inbox/i);
  assert.match(support, /Don’t post passwords, payment details, private messages, or confidential campaign information/i);
  assert.doesNotMatch(support, /staffed support|response time/i);
  assert.match(contact, /redirect\("\/support"\)/);
});
