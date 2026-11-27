import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";
import { verifyAccountLifecycleOwner } from "../src/lib/supabase/account-lifecycle.ts";
import { OwnerSessionMismatchError } from "../src/lib/supabase/owner-access.ts";

const source = readFileSync(fileURLToPath(new URL(
  "../src/components/settings/account-data-controls.tsx", import.meta.url,
)), "utf8");

test("a prepared export has no download URL until its owner verifies on Save", () => {
  const prepare = source.match(/async function exportData\(\) \{([\s\S]*?)\n  \}/)?.[1] ?? "";
  const save = source.match(/async function savePreparedExport\(\) \{([\s\S]*?)\n  \}/)?.[1] ?? "";
  assert.match(prepare, /account\.id\.toLowerCase\(\) !== expectedUserId\.toLowerCase\(\)/);
  assert.match(prepare, /setPreparedExport\(\{ blob, name: fileName\(\) \}\)/);
  assert.doesNotMatch(prepare, /createObjectURL|\.click\(/);
  assert.match(save, /await verifyAccountLifecycleOwner\(client, expectedUserId\);\s*if \(!lifecycleGuard\.isCurrentIdentity\(generation\)\) return;\s*const url = URL\.createObjectURL\(preparedExport\.blob\)/);
  assert.match(save, /link\.download = preparedExport\.name;[\s\S]*?link\.click\(\)/);
  assert.match(source, /className=\{styles\.exportDownload\} type="button"[\s\S]*?savePreparedExport\(\)[\s\S]*?Save data export/);
  assert.match(source, /Your data export is ready\. Save it to this device\./);
});

test("account export object URL is revoked on replacement, account change, and unmount", () => {
  assert.match(source, /for \(const url of exportUrls\.current\) URL\.revokeObjectURL\(url\)/);
  assert.match(source, /clearExportDownload\(\);[\s\S]*clearAccountLifecycleRequestIds/);
  assert.match(source, /useEffect\(\(\) => revokeExportUrls, \[revokeExportUrls\]\)/);
  assert.match(source, /link\.remove\(\);[\s\S]*?exportUrls\.current\.delete\(url\)\) URL\.revokeObjectURL\(url\)/);
});

test("export verification compares the current credential even after an old Auth response", async () => {
  const owner = "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa";
  const other = "bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb";
  const session = (userId) => ({
    auth: {
      getUser: async () => ({ data: { user: { id: owner } }, error: null }),
      getSession: async () => ({ data: { session: { user: { id: userId }, access_token: "test" } }, error: null }),
    },
  });
  assert.equal(await verifyAccountLifecycleOwner(session(owner), owner), "test");
  await assert.rejects(verifyAccountLifecycleOwner(session(other), owner), OwnerSessionMismatchError);
  await assert.rejects(verifyAccountLifecycleOwner({
    auth: { getUser: async () => ({ data: { user: null }, error: { status: 503 } }) },
  }, owner), /couldn’t verify your sign-in/);
});
