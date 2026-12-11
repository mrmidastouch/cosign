#!/bin/sh
set -eu

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
PROJECT="$ROOT/ios/Cosign.xcodeproj"
ARCHIVE_SCRIPT="$ROOT/ios/scripts/archive-testflight-local.sh"

require_setting() {
  settings=$1
  expected=$2
  if ! printf '%s\n' "$settings" | rg -F -q "$expected"; then
    printf 'Missing expected Xcode setting: %s\n' "$expected" >&2
    exit 1
  fi
}

for target in Cosign CosignWidgetExtension; do
  settings=$(xcodebuild \
    -project "$PROJECT" \
    -target "$target" \
    -configuration Release \
    -sdk iphoneos \
    -showBuildSettings)
  require_setting "$settings" 'CODE_SIGNING_ALLOWED = YES'
  require_setting "$settings" 'CODE_SIGN_STYLE = Automatic'
  require_setting "$settings" 'CODE_SIGN_IDENTITY = Apple Development'
  require_setting "$settings" 'DEVELOPMENT_TEAM = DFJXDBVT57'
  if [ "$target" = Cosign ]; then
    require_setting "$settings" 'PRODUCT_BUNDLE_IDENTIFIER = com.join-cosign.ios'
  else
    require_setting "$settings" 'PRODUCT_BUNDLE_IDENTIFIER = com.join-cosign.ios.widget'
  fi
done

python3 - "$ARCHIVE_SCRIPT" <<'PY'
import json
import os
from pathlib import Path
import plistlib
import subprocess
import sys
import tempfile

source = Path(sys.argv[1]).read_text()
assert "-configuration Release" in source and "-allowProvisioningUpdates" in source
assert "<key>destination</key>\n\t<string>export</string>" in source, \
    "TestFlight preparation must export the IPA locally, not upload it."
assert "<key>method</key>\n\t<string>app-store-connect</string>" in source
assert "-exportArchive" in source and "-exportPath" in source
assert "-upload" not in source and "<string>upload</string>" not in source

xcodebuild_stub = '''#!/usr/bin/env python3
import json
import os
from pathlib import Path
import plistlib
import sys
from zipfile import ZipFile

args = sys.argv[1:]
with Path(os.environ["COSIGN_ARCHIVE_FIXTURE_LOG"]).open("a") as log:
    log.write(json.dumps(args) + "\\n")
fixture = json.loads(os.environ["COSIGN_ARCHIVE_FIXTURE_PLISTS"])
app = "Cosign.app/Info.plist"
widget = "Cosign.app/PlugIns/CosignWidgetExtension.appex/Info.plist"

if args[-1] == "archive":
    applications = Path(args[args.index("-archivePath") + 1]) / "Products/Applications"
    for relative, data in zip((app, widget), fixture["archive"]):
        path = applications / relative
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_bytes(plistlib.dumps(data))
elif args[0] == "-exportArchive":
    export = Path(args[args.index("-exportPath") + 1])
    with ZipFile(export / "Cosign.ipa", "w") as package:
        for relative, data in zip((app, widget), fixture["ipa"]):
            package.writestr(f"Payload/{relative}", plistlib.dumps(data))
else:
    sys.exit("Unexpected local archive command")
'''

build_number = "42.7.3"
icon = "Release-Icon_2"


def bundle_plists(*, build=build_number, app_overrides=None, widget_overrides=None):
    version = {"CFBundleShortVersionString": "1.0", "CFBundleVersion": build}
    return [
        {**version, "CFBundleIdentifier": "com.join-cosign.ios", "CFBundleIconName": icon,
         **(app_overrides or {})},
        {**version, "CFBundleIdentifier": "com.join-cosign.ios.widget", **(widget_overrides or {})},
    ]


with tempfile.TemporaryDirectory(prefix="cosign-release-archive-fixture-") as temp:
    root = Path(temp) / "Fixture Project"
    script = root / "ios/scripts/archive-testflight-local.sh"
    script.parent.mkdir(parents=True)
    script.write_text(source)
    project = root / "ios/Cosign.xcodeproj"
    project.mkdir()
    assets = root / "ios/Cosign/Assets.xcassets"
    icon_contents = assets / f"{icon}.appiconset/Contents.json"
    icon_contents.parent.mkdir(parents=True)
    icon_contents.write_text('{"info":{"version":1,"author":"xcode"},"images":[]}')
    (assets / "IconWithoutContents.appiconset").mkdir()
    stub = root / "bin/xcodebuild"
    stub.parent.mkdir()
    stub.write_text(xcodebuild_stub)
    stub.chmod(0o755)
    environment = {name: value for name, value in os.environ.items() if not name.startswith("COSIGN_IOS_")}
    environment["PATH"] = f"{stub.parent}{os.pathsep}{os.environ['PATH']}"

    def run(name, *, build=build_number, app_icon=icon, archive=None, ipa=None, code=0, diagnostic=""):
        output = root / f"Output {name}"
        log = root / f"{name}.jsonl"
        env = {
            **environment,
            "COSIGN_IOS_OUTPUT_DIR": str(output),
            "COSIGN_ARCHIVE_FIXTURE_LOG": str(log),
            "COSIGN_ARCHIVE_FIXTURE_PLISTS": json.dumps({
                "archive": bundle_plists() if archive is None else archive,
                "ipa": bundle_plists() if ipa is None else ipa,
            }),
        }
        if build is not None:
            env["COSIGN_IOS_BUILD_NUMBER"] = build
        if app_icon is not None:
            env["COSIGN_IOS_RELEASE_APP_ICON"] = app_icon
        result = subprocess.run(
            ["sh", str(script)], cwd=root, env=env, capture_output=True, text=True, timeout=20,
        )
        assert result.returncode == code, f"{name}: expected {code}, got {result.returncode}: {result.stderr}"
        assert diagnostic in result.stderr, f"{name}: {result.stderr}"
        if code == 2:
            assert not log.exists(), f"{name}: invalid input reached Xcode"
            assert not output.exists(), f"{name}: invalid input created output"
            return

        archive_path = output / "Cosign.xcarchive"
        export_options = output / "ExportOptions.plist"
        settings = []
        if build is not None:
            settings.append(f"CURRENT_PROJECT_VERSION={build}")
        if app_icon is not None:
            settings.append(f"ASSETCATALOG_COMPILER_APPICON_NAME={app_icon}")
        assert [json.loads(line) for line in log.read_text().splitlines()] == [
            ["-project", str(project), "-scheme", "Cosign", "-configuration", "Release",
             "-destination", "generic/platform=iOS", "-archivePath", str(archive_path),
             "-derivedDataPath", str(output / "DerivedData"), "-allowProvisioningUpdates", *settings, "archive"],
            ["-exportArchive", "-archivePath", str(archive_path), "-exportPath", str(output / "Export"),
             "-exportOptionsPlist", str(export_options), "-allowProvisioningUpdates"],
        ], name
        options = plistlib.loads(export_options.read_bytes())
        assert options["destination"] == "export" and options["method"] == "app-store-connect", name
        assert options["manageAppVersionAndBuildNumber"] is False and options["teamID"] == "DFJXDBVT57", name
        assert (output / "Export/Cosign.ipa").is_file(), name
        if code == 0:
            assert f"Local archive: {archive_path}" in result.stdout, name
            assert f"Local IPA export: {output / 'Export/Cosign.ipa'}" in result.stdout, name
        else:
            assert "Release package verification failed:" in result.stderr, name
            assert "Local archive:" not in result.stdout and "Local IPA export:" not in result.stdout, name

    run("combined overrides")
    run("build only", app_icon=None, archive=bundle_plists(app_overrides={"CFBundleIconName": ""}),
        ipa=bundle_plists(app_overrides={"CFBundleIconName": ""}))
    run("icon only", build=None, archive=bundle_plists(build="1"), ipa=bundle_plists(build="1"))
    run("legacy no overrides", build=None, app_icon=None,
        archive=bundle_plists(build="1", app_overrides={"CFBundleIconName": ""}),
        ipa=bundle_plists(build="2", app_overrides={"CFBundleIconName": ""}))
    for label, package in (("Archive", "archive"), ("Exported IPA", "ipa")):
        for issue, plists, diagnostic in (
            ("wrong icon", bundle_plists(app_overrides={"CFBundleIconName": "AppIcon"}),
             "did not use the requested app icon"),
            ("wrong build", bundle_plists(build="7"), "did not use the requested build number"),
            ("widget build mismatch", bundle_plists(widget_overrides={"CFBundleVersion": "7"}),
             "has different app and widget CFBundleVersion values"),
            ("widget marketing version mismatch", bundle_plists(widget_overrides={"CFBundleShortVersionString": "2.0"}),
             "has different app and widget CFBundleShortVersionString values"),
            ("widget identifier mismatch", bundle_plists(widget_overrides={"CFBundleIdentifier": "com.example.widget"}),
             "has unexpected app or widget identifiers"),
            ("app identifier mismatch", bundle_plists(app_overrides={"CFBundleIdentifier": "com.example.app"}),
             "has unexpected app or widget identifiers"),
        ):
            run(f"{package} {issue}", **{package: plists}, code=1, diagnostic=f"{label} {diagnostic}")
    run("archive versus export build", build=None, ipa=bundle_plists(build="7"), code=1,
        diagnostic="The archive and IPA versions differ")

    for index, invalid in enumerate(("", "1..2", ".1", "1.", "1.2.3.4", "1A", "-1", "1 2")):
        run(f"invalid build {index}", build=invalid, code=2, diagnostic="COSIGN_IOS_BUILD_NUMBER")
    for index, invalid in enumerate(("", f"../{icon}", f"{icon}.appiconset", "Release Icon", "AppIcon=other")):
        run(f"unsafe icon {index}", app_icon=invalid, code=2, diagnostic="COSIGN_IOS_RELEASE_APP_ICON")
    for missing in ("MissingIcon", "IconWithoutContents"):
        run(missing, app_icon=missing, code=2, diagnostic=f"Release app icon asset is missing: {missing}")

print("Local Release archive override, package metadata, input validation, and legacy behavior checks passed.")
PY

printf 'Release signing is enabled for the app and widget under team DFJXDBVT57.\n'
