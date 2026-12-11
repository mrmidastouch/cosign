import test from "node:test";
import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";

const workflow = await readFile(
  new URL("../../../../.github/workflows/staging-push-delivery.yml", import.meta.url),
  "utf8",
);

test("scheduled push delivery is disabled until Staging is explicitly enabled", () => {
  assert.match(workflow, /cron:\s*["']\*\/5 \* \* \* \*["']/);
  assert.match(workflow, /vars\.COSIGN_STAGING_PUSH_DELIVERY_ENABLED\s*==\s*'true'/);
  assert.match(workflow, /secrets\.COSIGN_NOTIFICATION_WORKER_SECRET/);
  assert.match(workflow, /workerSecret\.length < 32/);
});

test("scheduler only calls the pinned Staging push endpoint", () => {
  assert.match(
    workflow,
    /https:\/\/uezrfdruqotvwzlzglqi\.supabase\.co\/functions\/v1\/push-delivery/,
  );
  assert.doesNotMatch(workflow, /hecmarjdbxnconcipnxp|SUPABASE_SERVICE_ROLE_KEY|sb_secret_/);
  assert.match(workflow, /Authorization: `Bearer \$\{workerSecret\}`/);
  assert.match(workflow, /process\.env\.WORKER_SECRET/);
});
