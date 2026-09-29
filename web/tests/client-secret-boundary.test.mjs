import assert from "node:assert/strict";
import { readdir, readFile } from "node:fs/promises";
import path from "node:path";
import test from "node:test";
import { fileURLToPath } from "node:url";

const repositoryRoot = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "../..");
const clientRoots = ["web/src", "ios/Cosign"];
const sourceExtensions = new Set([".cjs", ".css", ".html", ".js", ".json", ".mjs", ".plist", ".swift", ".ts", ".tsx", ".xcconfig"]);

async function sourceFiles(directory) {
  const entries = await readdir(directory, { withFileTypes: true });
  const nested = await Promise.all(entries.map(async (entry) => {
    const absolutePath = path.join(directory, entry.name);
    if (entry.isDirectory()) return sourceFiles(absolutePath);
    return sourceExtensions.has(path.extname(entry.name)) ? [absolutePath] : [];
  }));
  return nested.flat();
}

test("web and iOS client source cannot reference Supabase service-role credentials", async () => {
  const groups = await Promise.all(clientRoots.map(async (root) => ({
    root,
    files: await sourceFiles(path.join(repositoryRoot, root)),
  })));
  for (const group of groups) assert.ok(group.files.length > 0, `expected to inspect ${group.root}`);

  const files = groups.flatMap((group) => group.files)
    .concat(path.join(repositoryRoot, "web/next.config.ts"))
    .sort();

  const forbiddenPatterns = [
    /\b(?:NEXT_PUBLIC_)?SUPABASE_SERVICE_ROLE_KEY\b/,
    /\bsb_secret_[A-Za-z0-9_-]+\b/i,
  ];
  for (const file of files) {
    const source = await readFile(file, "utf8");
    for (const pattern of forbiddenPatterns) {
      assert.doesNotMatch(source, pattern, `${path.relative(repositoryRoot, file)} must not contain service-role credentials`);
    }
  }
});
