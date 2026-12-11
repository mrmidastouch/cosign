#!/bin/sh
set -eu

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
build_id=${COSIGN_IOS_BUILD_ID:-$(date -u +%Y%m%dT%H%M%SZ)}
build_number=${COSIGN_IOS_BUILD_NUMBER-}
app_icon=${COSIGN_IOS_RELEASE_APP_ICON-}
case "$build_id" in
  ""|*[!A-Za-z0-9._-]*)
    printf 'COSIGN_IOS_BUILD_ID must contain only letters, numbers, dot, underscore, or hyphen.\n' >&2
    exit 2
    ;;
esac
if [ "${COSIGN_IOS_BUILD_NUMBER+x}" = x ]; then
  case "$build_number" in
    ""|*[!0-9.]*|.*|*.|*..*|*.*.*.*)
      printf '%s\n' 'COSIGN_IOS_BUILD_NUMBER must be one to three dot-separated integers.' >&2
      exit 2
      ;;
  esac
fi
if [ "${COSIGN_IOS_RELEASE_APP_ICON+x}" = x ]; then
  case "$app_icon" in
    ""|*[!A-Za-z0-9_-]*)
      printf '%s\n' 'COSIGN_IOS_RELEASE_APP_ICON must be an AppIcon asset name.' >&2
      exit 2
      ;;
  esac
  if [ ! -f "$repo_root/ios/Cosign/Assets.xcassets/$app_icon.appiconset/Contents.json" ]; then
    printf 'Release app icon asset is missing: %s\n' "$app_icon" >&2
    exit 2
  fi
fi

set --
if [ -n "$build_number" ]; then
  set -- "$@" "CURRENT_PROJECT_VERSION=$build_number"
fi
if [ -n "$app_icon" ]; then
  set -- "$@" "ASSETCATALOG_COMPILER_APPICON_NAME=$app_icon"
fi

output_dir=${COSIGN_IOS_OUTPUT_DIR:-"$repo_root/.build/ios-testflight/$build_id"}
if [ -e "$output_dir" ]; then
  printf 'Refusing to overwrite existing build output: %s\n' "$output_dir" >&2
  exit 2
fi
mkdir -p "$output_dir/Export"

archive_path="$output_dir/Cosign.xcarchive"
export_options="$output_dir/ExportOptions.plist"
cat > "$export_options" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>destination</key>
	<string>export</string>
	<key>manageAppVersionAndBuildNumber</key>
	<false/>
	<key>method</key>
	<string>app-store-connect</string>
	<key>signingStyle</key>
	<string>automatic</string>
	<key>teamID</key>
	<string>DFJXDBVT57</string>
</dict>
</plist>
PLIST

xcodebuild \
  -project "$repo_root/ios/Cosign.xcodeproj" \
  -scheme Cosign \
  -configuration Release \
  -destination 'generic/platform=iOS' \
  -archivePath "$archive_path" \
  -derivedDataPath "$output_dir/DerivedData" \
  -allowProvisioningUpdates \
  "$@" \
  archive

xcodebuild \
  -exportArchive \
  -archivePath "$archive_path" \
  -exportPath "$output_dir/Export" \
  -exportOptionsPlist "$export_options" \
  -allowProvisioningUpdates

if [ -n "$build_number$app_icon" ]; then
  python3 - "$archive_path" "$output_dir/Export/Cosign.ipa" "$build_number" "$app_icon" <<'PY'
import plistlib
from pathlib import Path
import sys
from zipfile import BadZipFile, ZipFile

archive, ipa, build_number, app_icon = sys.argv[1:]
app_path = "Cosign.app"
widget_path = f"{app_path}/PlugIns/CosignWidgetExtension.appex"


def verify_plists(label, app, widget):
    if (not isinstance(app, dict) or not isinstance(widget, dict)
            or app.get("CFBundleIdentifier") != "com.join-cosign.ios"
            or widget.get("CFBundleIdentifier") != "com.join-cosign.ios.widget"):
        raise ValueError(f"{label} has unexpected app or widget identifiers.")
    for key in ("CFBundleShortVersionString", "CFBundleVersion"):
        if not app.get(key) or app[key] != widget.get(key):
            raise ValueError(f"{label} has different app and widget {key} values.")
    if build_number and app["CFBundleVersion"] != build_number:
        raise ValueError(f"{label} did not use the requested build number.")
    if app_icon and app.get("CFBundleIconName") != app_icon:
        raise ValueError(f"{label} did not use the requested app icon.")
    return app["CFBundleShortVersionString"], app["CFBundleVersion"]


try:
    applications = Path(archive) / "Products/Applications"
    archive_version = verify_plists("Archive", *(
        plistlib.loads((applications / path / "Info.plist").read_bytes())
        for path in (app_path, widget_path)
    ))
    with ZipFile(ipa) as package:
        ipa_version = verify_plists("Exported IPA", *(
            plistlib.loads(package.read(f"Payload/{path}/Info.plist"))
            for path in (app_path, widget_path)
        ))
    if archive_version != ipa_version:
        raise ValueError("The archive and IPA versions differ.")
except (BadZipFile, OSError, KeyError, ValueError) as error:
    print(f"Release package verification failed: {error}", file=sys.stderr)
    sys.exit(1)
PY
fi

printf 'Local archive: %s\n' "$archive_path"
printf 'Local IPA export: %s\n' "$output_dir/Export/Cosign.ipa"
