import assert from "node:assert/strict";
import { readFileSync, readdirSync } from "node:fs";
import path from "node:path";
import test from "node:test";
import { fileURLToPath } from "node:url";

const repoRoot = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "../..");
const previewFlagPattern = /\bCOSIGN_ENABLE_[A-Z0-9_]+_PREVIEW\b/g;
const iosFlagPattern = /\bCOSIGN_ENABLE_[A-Z0-9_]+\b/g;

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

test("Staff section access is a documented default-off flag", () => {
  const environment = readFileSync(path.join(repoRoot, "web/.env.example"), "utf8");
  const sourceFiles = filesUnder(path.join(repoRoot, "web/src"), new Set([".js", ".jsx", ".ts", ".tsx"]));
  assert.ok(sourceFiles.some((filePath) =>
    readFileSync(filePath, "utf8").includes("NEXT_PUBLIC_COSIGN_ENABLE_STAFF_WORKSPACE_SWITCH")));
  assert.match(environment, /^NEXT_PUBLIC_COSIGN_ENABLE_STAFF_WORKSPACE_SWITCH=false$/m);
});

test("iOS feature flags are plumbed through Info.plist and use their intended base values", () => {
  const sourceFiles = filesUnder(path.join(repoRoot, "ios/Cosign/Sources"), new Set([".swift"]));
  const sourceFlags = new Set(sourceFiles.flatMap((filePath) =>
    readFileSync(filePath, "utf8").match(iosFlagPattern) ?? []));
  const infoPlist = readFileSync(path.join(repoRoot, "ios/Cosign/Info.plist"), "utf8");
  const projectYml = readFileSync(path.join(repoRoot, "ios/project.yml"), "utf8");
  const generatedProject = readFileSync(path.join(repoRoot, "ios/Cosign.xcodeproj/project.pbxproj"), "utf8");
  const previewConfig = readFileSync(path.join(repoRoot, "ios/Cosign/Config/Preview.xcconfig"), "utf8");
  const releaseConfig = readFileSync(path.join(repoRoot, "ios/Cosign/Config/Release.xcconfig"), "utf8");

  for (const flag of sourceFlags) {
    assert.match(infoPlist, new RegExp(`<key>${flag}</key>\\s*<string>\\$\\(${flag}\\)</string>`),
      `${flag} must be passed through Info.plist`);
    assert.match(projectYml, new RegExp(`^\\s{8}${flag}: "\\$\\(${flag}\\)"$`, "m"),
      `${flag} must be declared as an XcodeGen Info.plist property`);
    // Check-in is an ordinary app feature; the Staging QA archive separately
    // forces it off to prevent test-account awards.
    const defaultValue = flag === "COSIGN_ENABLE_CREATOR_LOGIN_CHECK_IN" ? "YES" : "NO";
    assert.match(projectYml, new RegExp(`^[ \\t]+${flag}: \"?${defaultValue}\"?$`, "m"),
      `${flag} must use its intended XcodeGen base value`);
    const generatedAssignment = new RegExp(`^\\s*${flag} = (YES|NO);$`, "m");
    if (generatedAssignment.test(generatedProject)) {
      assert.match(generatedProject, new RegExp(`^\\s*${flag} = ${defaultValue};$`, "m"),
        `${flag} must use its intended value in the checked-in Xcode project used by CI`);
    } else {
      assert.match(generatedProject, /baseConfigurationReference = [^;]*\/\* Preview\.xcconfig \*\//);
      assert.match(generatedProject, /baseConfigurationReference = [^;]*\/\* Release\.xcconfig \*\//);
      for (const [name, config] of [["Preview", previewConfig], ["Release", releaseConfig]]) {
        assert.match(config, new RegExp(`^${flag} = ${defaultValue}$`, "m"),
          `${flag} must use its intended value in ${name}.xcconfig`);
      }
    }
  }
});

test("Staging QA archives explicitly disable Creator login check-in", () => {
  const archive = readFileSync(path.join(repoRoot, "ios/scripts/archive-staging-testflight-local.sh"), "utf8");
  assert.match(archive, /COSIGN_ENABLE_CREATOR_LOGIN_CHECK_IN=NO/);
  assert.match(archive, /if info\.get\("COSIGN_ENABLE_CREATOR_LOGIN_CHECK_IN"\) != "NO"/);
});

test("iOS Staff section access is plumbed through Info.plist and defaults off", () => {
  const infoPlist = readFileSync(path.join(repoRoot, "ios/Cosign/Info.plist"), "utf8");
  const projectYml = readFileSync(path.join(repoRoot, "ios/project.yml"), "utf8");
  const generatedProject = readFileSync(path.join(repoRoot, "ios/Cosign.xcodeproj/project.pbxproj"), "utf8");
  assert.match(infoPlist, /<key>COSIGN_ENABLE_STAFF_WORKSPACE_SWITCH<\/key>\s*<string>\$\(COSIGN_ENABLE_STAFF_WORKSPACE_SWITCH\)<\/string>/);
  assert.match(projectYml, /^\s{8}COSIGN_ENABLE_STAFF_WORKSPACE_SWITCH: "\$\(COSIGN_ENABLE_STAFF_WORKSPACE_SWITCH\)"$/m);
  assert.match(projectYml, /^\s{8}COSIGN_ENABLE_STAFF_WORKSPACE_SWITCH: NO$/m);
  assert.match(generatedProject, /^\s*COSIGN_ENABLE_STAFF_WORKSPACE_SWITCH = NO;$/m);
});

test("iOS defaults are fail-closed and the approved QA project uses production validation", () => {
  const projectYml = readFileSync(path.join(repoRoot, "ios/project.yml"), "utf8");
  const generatedProject = readFileSync(path.join(repoRoot, "ios/Cosign.xcodeproj/project.pbxproj"), "utf8");
  const releaseConfig = readFileSync(path.join(repoRoot, "ios/Cosign/Config/Release.xcconfig"), "utf8");
  const previewConfig = readFileSync(path.join(repoRoot, "ios/Cosign/Config/Preview.xcconfig"), "utf8");
  const localBackendGenerator = readFileSync(path.join(repoRoot, "ios/scripts/configure-local-backend.py"), "utf8");
  assert.match(projectYml, /^      Release: Cosign\/Config\/Release\.xcconfig$/m,
    "XcodeGen must attach the production xcconfig to the app Release configuration");
  assert.match(projectYml, /^      Preview: Cosign\/Config\/Preview\.xcconfig$/m,
    "XcodeGen must attach the QA fallback xcconfig to Preview");
  assert.match(releaseConfig, /^COSIGN_BACKEND_ENVIRONMENT = production$/m,
    "the app Release xcconfig must validate against production");
  assert.match(previewConfig, /^COSIGN_BACKEND_ENVIRONMENT = development$/m,
    "Preview must fail closed to development when no local backend is configured");
  assert.match(localBackendGenerator, /APPROVED_HOST = "hecmarjdbxnconcipnxp\.supabase\.co"/,
    "the local QA backend must be restricted to the approved Cosign project");
  assert.match(localBackendGenerator, /APPROVED_CUSTOM_HOST = "auth\.join-cosign\.com"/,
    "the local QA backend may use only the branded Production hostname for that same project");
  assert.match(localBackendGenerator, /url not in APPROVED_URLS/,
    "the local QA backend must reject any Supabase host outside the exact project endpoint allowlist");
  assert.match(localBackendGenerator, /"COSIGN_BACKEND_ENVIRONMENT = production\\n"/,
    "the local QA build must use production validation when it includes the approved production host");
  assert.match(localBackendGenerator, /sb_publishable_\[A-Za-z0-9_\-\]\+/,
    "the local QA backend must reject Supabase secret keys");

  assert.match(generatedProject, /baseConfigurationReference = [A-F0-9]+ \/\* Release\.xcconfig \*\//,
    "the checked-in Xcode app Release configuration must consume the production xcconfig");
});
