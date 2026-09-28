import assert from "node:assert/strict";
import { readFileSync, readdirSync } from "node:fs";
import path from "node:path";
import test from "node:test";
import { fileURLToPath } from "node:url";

const repoRoot = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "../..");
const previewFlagPattern = /\bCOSIGN_ENABLE_[A-Z0-9_]+_PREVIEW\b/g;

function filesUnder(directory, extensions) {
  return readdirSync(directory, { withFileTypes: true }).flatMap((entry) => {
    const filePath = path.join(directory, entry.name);
    if (entry.isDirectory()) return filesUnder(filePath, extensions);
    return extensions.has(path.extname(entry.name)) ? [filePath] : [];
  });
}

function previewFlagsInFiles(filePaths) {
  return new Set(filePaths.flatMap((filePath) =>
    readFileSync(filePath, "utf8").match(previewFlagPattern) ?? []));
}

test("web preview flags are documented as default-off environment settings", () => {
  const sourceFiles = filesUnder(path.join(repoRoot, "web/src"), new Set([".js", ".jsx", ".ts", ".tsx"]));
  const sourceFlags = previewFlagsInFiles(sourceFiles);
  const envValues = new Map(readFileSync(path.join(repoRoot, "web/.env.example"), "utf8")
    .split(/\r?\n/)
    .filter((line) => line && !line.trimStart().startsWith("#"))
    .map((line) => {
      const separator = line.indexOf("=");
      return [line.slice(0, separator), line.slice(separator + 1)];
    }));

  for (const flag of sourceFlags) {
    assert.equal(envValues.get(flag), "false", `${flag} must be present and default to false in web/.env.example`);
  }
});

test("iOS preview flags are plumbed through Info.plist and XcodeGen with default-off values", () => {
  const sourceFiles = filesUnder(path.join(repoRoot, "ios/Cosign/Sources"), new Set([".swift"]));
  const sourceFlags = previewFlagsInFiles(sourceFiles);
  const infoPlist = readFileSync(path.join(repoRoot, "ios/Cosign/Info.plist"), "utf8");
  const projectYml = readFileSync(path.join(repoRoot, "ios/project.yml"), "utf8");
  const generatedProject = readFileSync(path.join(repoRoot, "ios/Cosign.xcodeproj/project.pbxproj"), "utf8");

  for (const flag of sourceFlags) {
    assert.match(infoPlist, new RegExp(`<key>${flag}</key>\\s*<string>\\$\\(${flag}\\)</string>`),
      `${flag} must be passed through Info.plist`);
    assert.match(projectYml, new RegExp(`^\\s{8}${flag}: "\\$\\(${flag}\\)"$`, "m"),
      `${flag} must be declared as an XcodeGen Info.plist property`);
    assert.match(projectYml, new RegExp(`^\\s{8}${flag}: NO$`, "m"),
      `${flag} must default to off in XcodeGen build settings`);
    assert.match(generatedProject, new RegExp(`^\\s*${flag} = NO;$`, "m"),
      `${flag} must default to off in the checked-in Xcode project used by CI`);
  }
});

test("iOS Release uses production backend validation while Debug and Preview stay development", () => {
  const projectYml = readFileSync(path.join(repoRoot, "ios/project.yml"), "utf8");
  const generatedProject = readFileSync(path.join(repoRoot, "ios/Cosign.xcodeproj/project.pbxproj"), "utf8");
  assert.match(projectYml, /^        Release:\n          COSIGN_BACKEND_ENVIRONMENT: production$/m,
    "XcodeGen must set the app Release backend environment to production");
  assert.match(projectYml, /^        COSIGN_BACKEND_ENVIRONMENT: development$/m,
    "Debug and QA Preview must retain the development backend environment");

  const releaseBlocks = [...generatedProject.matchAll(
    /\/\* Release \*\/ = \{\s*isa = XCBuildConfiguration;\s*buildSettings = \{([\s\S]*?)\n\s*\};\s*name = Release;\s*\};/g,
  )];
  const appRelease = releaseBlocks.find((match) =>
    /PRODUCT_BUNDLE_IDENTIFIER = com\.example\.cosign;/.test(match[1]));
  assert.ok(appRelease, "the generated Xcode project must contain the app Release configuration");
  assert.match(appRelease[1], /COSIGN_BACKEND_ENVIRONMENT = production;/,
    "the checked-in Xcode project used by CI must validate Release against production");
});
