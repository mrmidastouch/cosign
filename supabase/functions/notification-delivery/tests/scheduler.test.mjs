import test from "node:test";
import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";

const workflow = await readFile(
  new URL("../../../../.github/workflows/staging-notification-email.yml", import.meta.url),
  "utf8",
);

test("Staging notification email schedule is disabled until explicitly enabled", () => {
  assert.match(workflow, /cron:\s*["']\*\/5 \* \* \* \*["']/);
  assert.match(workflow, /vars\.COSIGN_STAGING_NOTIFICATION_EMAIL_ENABLED\s*==\s*'true'/);
  assert.match(workflow, /secrets\.COSIGN_NOTIFICATION_WORKER_SECRET/);
  assert.match(workflow, /workerSecret\.length < 32/);
});

test("email scheduler invokes only the pinned Staging email endpoint", () => {
  assert.match(
    workflow,
    /https:\/\/uezrfdruqotvwzlzglqi\.supabase\.co\/functions\/v1\/notification-delivery/,
  );
  assert.doesNotMatch(workflow, /hecmarjdbxnconcipnxp|SUPABASE_SERVICE_ROLE_KEY|sb_secret_/);
  assert.match(workflow, /Authorization: `Bearer \$\{workerSecret\}`/);
  assert.match(workflow, /process\.env\.WORKER_SECRET/);
});
