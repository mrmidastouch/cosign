#!/bin/sh
set -eu

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../../.." && pwd)
test_dir=$(mktemp -d "${TMPDIR:-/tmp}/cosign-profile-media-context.XXXXXX")
trap 'rm -rf "$test_dir"' EXIT HUP INT TERM

profile_editor="$repo_root/ios/Cosign/Sources/ProfileEditorView.swift"
role_desk="$repo_root/ios/Cosign/Sources/RoleDeskViews.swift"
media_service="$repo_root/ios/Cosign/Sources/ProfileMediaService.swift"
creator_onboarding="$repo_root/ios/Cosign/Sources/CreatorAccountsStepView.swift"
brand_onboarding="$repo_root/ios/Cosign/Sources/BrandBusinessStepView.swift"
policy_source="$test_dir/ProfileMediaRequestPolicy.swift"
editor_policy_source="$test_dir/ProfileEditorRequestPolicy.swift"
image_policy_source="$test_dir/ProfileEditorImageInputPolicy.swift"
swift_compiler=$(xcrun --find swiftc)

"$swift_compiler" -parse "$profile_editor" "$role_desk" "$media_service" "$creator_onboarding" "$brand_onboarding"

python3 - "$profile_editor" "$role_desk" "$media_service" "$creator_onboarding" "$brand_onboarding" "$policy_source" "$editor_policy_source" "$image_policy_source" <<'PY'
from pathlib import Path
import sys

editor_path, role_desk_path, service_path, creator_onboarding_path, brand_onboarding_path, policy_path, editor_policy_path, image_policy_path = map(Path, sys.argv[1:])
editor = editor_path.read_text()
role_desk = role_desk_path.read_text()
service = service_path.read_text()
creator_onboarding = creator_onboarding_path.read_text()
brand_onboarding = brand_onboarding_path.read_text()
creator_editor = editor[:editor.index("struct BrandProfileEditorView")]
creator_settings_disclosure = creator_editor[
    creator_editor.index('Text("Account and app")'):
    creator_editor.index("private var accountAndAppSummary")
]
assert '.frame(minHeight: 44, alignment: .leading)' in creator_settings_disclosure, \
    "Creator profile settings disclosure should retain a 44-point touch target."
assert "allowedContentTypes: [.jpeg, .png, .webP, .heic, .heif]" in creator_editor, \
    "Creator photo picker must expose HEIC/HEIF files to the conversion path."
assert 'Text("JPEG, PNG, WebP, HEIC or HEIF · under 5 MB · optional")' in creator_editor, \
    "Creator photo guidance must match the formats the picker accepts and converts."

creator_choice_grid_start = creator_editor.index("private func choiceGrid(")
creator_choice_grid_end = creator_editor.index("private func binding<", creator_choice_grid_start)
creator_choice_grid = creator_editor[creator_choice_grid_start:creator_choice_grid_end]
assert "Array(repeating: GridItem(.flexible(), spacing: 8), count: 2)" in creator_choice_grid, \
    "Creator profile chips must keep predictable two-column widths on phone screens."
assert ".lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)" in creator_choice_grid
assert ".minimumScaleFactor(0.82)" in creator_choice_grid
assert ".allowsTightening(!dynamicTypeSize.isAccessibilitySize)" in creator_choice_grid
assert ".fixedSize(horizontal: false, vertical: dynamicTypeSize.isAccessibilitySize)" in creator_choice_grid, \
    "Creator signature chips should stay compact at normal sizes and wrap cleanly for accessibility text."

creator_desk_start = role_desk.index("struct CreatorDeskView")
creator_destination_switch = role_desk.index(
    ".navigationDestination(for: Destination.self)", creator_desk_start
)
profile_route_start = role_desk.index("case .profile:", creator_destination_switch)
profile_route_end = role_desk.index("case .notifications", profile_route_start)
assert "coversTopScrollContent: true" in role_desk[profile_route_start:profile_route_end], \
    "Only the Creator Profile editor should request pinned-header content clearance."
route_wrapper_start = role_desk.index("private func screenWithNavigationDock<")
route_wrapper_end = role_desk.index("private var header:", route_wrapper_start)
route_wrapper = role_desk[route_wrapper_start:route_wrapper_end]
assert ".overlay(alignment: .top)" in route_wrapper and "coversTopScrollContent" in route_wrapper, \
    "The Profile route must clear scrolled content underneath its floating header."
assert route_wrapper.index(".overlay(alignment: .top)") < route_wrapper.index(".safeAreaInset(edge: .top"), \
    "Mask the scrolled content before compositing the translucent header."
assert "headerHeight + 36" in route_wrapper and ".offset(y: -headerHeight)" in route_wrapper, \
    "The Profile-only clearance mask must cover the pinned header and fade into the page below."

for text in (
    "loadGeneration += 1",
    "mediaGeneration += 1",
    "guard profileLoadResponseIsCurrent(request, actorID: ownerID) else { return }",
    "ProfileEditorRequestPolicy.actorMatches(",
    "ProfileEditorRequestPolicy.saveMatchesCurrentContext(",
    'discardStaleProfileContext("Your sign-in changed. Reload this profile to continue.")',
    'discardStaleProfileContext("Your sign-in or profile changed. Reload before continuing.")',
    "guard mediaResponseIsCurrent(",
    "authenticatedActorID: authenticatedActorID",
    "fields.avatarPath == path else { return }",
    "guard !mediaUploading",
    "mediaUploading = true",
    'Text("Uploading photo…")',
    'Text("Uploading logo…")',
    '"A previous photo upload couldn’t be checked. Retry before editing."',
    '"A previous logo upload couldn’t be checked. Retry before editing."',
):
    assert text in editor, f"Missing profile editor async/media contract: {text}"

assert editor.count("private func load(preservingDraft:") == 2
assert editor.count("private func retryImageUpload() async {") == 2
assert editor.count("profileLoadResponseIsCurrent(request, actorID: ownerID)") == 4
assert editor.count("ProfileEditorProfileRevisionPolicy.isUsable(rows[0].profile_revision)") == 2, \
    "Creator and Brand profile reads must reject invalid revisions before enabling edits."
creator_dock_fade_start = creator_editor.index('.overlay(alignment: .bottom) {')
creator_dock_inset_start = creator_editor.index(
    '.safeAreaInset(edge: .bottom, spacing: 0)', creator_dock_fade_start
)
creator_dock_fade = creator_editor[creator_dock_fade_start:creator_dock_inset_start]
assert 'if workspaceHeaderIsPresented, navigationDock != nil' in creator_dock_fade, \
    "Apply the profile-only scroll fade when the floating workspace dock is present."
assert 'CosignWorkspaceDockContentFade(' in creator_dock_fade, \
    "Fade Creator profile form content beneath the floating dock without restyling the dock."
assert ".task { await watchAuthChanges() }" in creator_editor, \
    "The Creator profile editor must react to owner changes while it remains open."
watcher_start = creator_editor.index("@MainActor private func watchAuthChanges() async {")
watcher_end = creator_editor.index(
    "@MainActor private func profileSaveResponseIsCurrent(", watcher_start
)
watcher = creator_editor[watcher_start:watcher_end]
assert "client.auth.authStateChanges" in watcher
assert watcher.index("discardStaleProfileContext(") < watcher.index("if nextActorID != nil { await load() }"), \
    "Clear the previous Creator profile before loading a different signed-in owner."
assert editor.count("brandWorkspaceLoadResponseIsCurrent(") == 9, \
    "Every Brand load response, including media preview and errors, must check its workspace."
assert "workspaceID == activeWorkspaceID && profileID == brandProfileID" in editor, \
    "Brand saves must wait until the profile belonging to the active workspace has loaded."
brand_editor = editor.split("struct BrandProfileEditorView: View", 1)[1]
for text in (
    "let brandProfileID: UUID",
    "profileID: brandProfileID, expectedOwnerID: ownerID",
    "profileID: brandProfileID, actorID: ownerID, kind: .brand",
    "requestProfileID == profileID",
):
    assert text in brand_editor, f"Brand profile operations must use the profile ID, not the workspace ID: {text}"
assert ".onChange(of: workspaceID)" in editor, \
    "Switching Brand workspaces must invalidate pending requests and uploads."
assert "activeWorkspaceID: activeWorkspaceID" in editor, \
    "Brand load and save responses must be checked against the active workspace."
assert editor.count("guard mediaResponseIsCurrent(") >= 8
assert editor.count("guard profileSaveResponseIsCurrent(profileID: profileID, actorID: actorUserID) else { return }") == 8

for identifier in (
    'creator-profile.keyboard-done',
    'brand-profile.keyboard-done',
    'creator-profile.save',
    'brand-profile.save',
    'creator-profile.load-retry',
    'brand-profile.load-retry',
    'creator-profile.photo-status',
    'creator-profile.photo-retry',
    'brand-profile.logo-status',
    'brand-profile.logo-retry',
):
    assert f'accessibilityIdentifier("{identifier}")' in editor, \
        f"Missing profile editor control identifier: {identifier}"

assert editor.count("private var canSubmitProfile: Bool {") == 2, \
    "Both role editors must gate saves while profile media is uploading."
assert editor.count(".disabled(!canSubmitProfile)") == 2, \
    "The visible Save controls must match the submit policy."
assert editor.count("guard canSubmitProfile else { return }") == 2, \
    "Creator and Brand submit handlers must recheck the save gate."
assert editor.count("@State private var saveInFlightRequestID: UUID?") == 2, \
    "Creator and Brand editors need independent in-flight request reservations."
assert editor.count("hasInFlightRequest: saveInFlightRequestID != nil") == 2, \
    "Both visible save controls must close while their own request is active."
assert editor.count("ProfileEditorSavePolicy.reserveRequestID(") == 4, \
    "Fresh saves and uncertain-result retries must reserve before their first await."
assert editor.count("saveInFlightRequestID = reservedRequestID") == 4
assert editor.count("guard ProfileEditorSavePolicy.ownsRequest(") == 2, \
    "Only the active attempt may run or release its reservation."
assert 'Wait for the profile photo upload to finish before saving.' in editor
assert 'Wait for the logo upload to finish before saving.' in editor

assert editor.count("ToolbarItemGroup(placement: .keyboard)") == 2
assert editor.count('Button("Done") { focusedField = nil }') == 2
assert editor.count("@FocusState private var focusedField:") == 2
assert editor.count('.focused($focusedField, equals: .displayName)') == 2
assert editor.count("ProgressView().tint(.white).accessibilityHidden(true)") == 2
assert editor.count('accessibilityLabel(phase == .saving ? "Saving profile"') == 2
assert editor.count('Image(systemName: "checkmark").font(.caption.bold())') == 2
assert 'Image(systemName: active ? "checkmark" : "plus")' not in editor
assert 'Image(systemName: "minus.circle")' not in editor
assert 'Text("Remove")' in editor
work_example_rows_start = creator_editor.index("@ViewBuilder private func workExampleRow(")
work_example_rows_end = creator_editor.index("private func workExampleField(", work_example_rows_start)
work_example_rows = creator_editor[work_example_rows_start:work_example_rows_end]
assert "let canRemoveExample = !locked && fields.workExampleURLs.count > 3" in work_example_rows, \
    "The minimum three work examples must not leave a dead Remove button on every row."
assert work_example_rows.count("if canRemoveExample") == 2, \
    "Only removable work examples should show a Remove action in either text-size layout."
remove_button_start = creator_editor.index("private func workExampleRemoveButton(")
remove_button_end = creator_editor.index("private var accountsSection", remove_button_start)
remove_button = creator_editor[remove_button_start:remove_button_end]
assert "isDisabled" not in remove_button and "CosignTheme.softSurface" not in remove_button, \
    "The Remove action must not render a gray disabled plate at the minimum count."
assert ".buttonStyle(.plain)" in remove_button and "strokeBorder(accent.opacity(0.46)" in remove_button, \
    "Available Remove controls need the authored accent surface and outline."
assert editor.count('.overlay(alignment: .top) { formDivider }') == 2

creator_import_start = editor.index("private func importImage(")
creator_import_end = editor.index("private func retryImageUpload() async {", creator_import_start)
creator_import = editor[creator_import_start:creator_import_end]
for text in (
    "ProfileEditorImageInputPolicy.encoding(for: sourceData)",
    "case .convertToJPEG:",
    "guard UIImage(data: sourceData) != nil else {",
    "UIImage(data: sourceData)",
    "image.jpegData(compressionQuality: 0.85)",
    'contentType = "image/jpeg"',
    "ProfileMediaService.makePlan(",
):
    assert text in creator_import, f"Creator photo import is missing image conversion behavior: {text}"

brand_editor_start = editor.index("struct BrandProfileEditorView")
brand_editor = editor[brand_editor_start:]
brand_import_start = brand_editor.index("private func importImage(")
brand_import_end = brand_editor.index("private func retryImageUpload() async {", brand_import_start)
brand_import = brand_editor[brand_import_start:brand_import_end]
for text in (
    "ProfileEditorImageInputPolicy.encoding(for: sourceData)",
    "case .preserve(let imageContentType):",
    "guard UIImage(data: sourceData) != nil else {",
    "case .convertToJPEG:",
    "image.jpegData(compressionQuality: 0.85)",
    'contentType = "image/jpeg"',
    "ProfileMediaService.makePlan(",
):
    assert text in brand_import, f"Brand logo import is missing validated byte-based handling: {text}"
assert "UTType(filenameExtension: url.pathExtension)?.preferredMIMEType" not in brand_import, \
    "Brand logo content type must be derived from image bytes rather than the file name."

for text in (
    'case .creator: "public-profile-media"',
    'case .brand: "brand-public-media"',
    '.upload(plan.objectName, data: data',
    'upsert: false',
    '.rpc("register_profile_media"',
):
    assert text in service, f"Profile media server/storage contract changed: {text}"

assert "mock" not in editor.lower() and "demo" not in editor.lower()

for role, source in (("Creator", creator_onboarding), ("Brand", brand_onboarding)):
    for text in (
        "@State private var mediaGeneration = 0",
        "@State private var activeMediaProfileID: UUID?",
        "@State private var activeMediaOwnerID: UUID?",
        "ProfileMediaRequestPolicy.responseBelongsToCurrentContext(",
        "private var mediaContextKey: String",
        ".task(id: mediaContextKey)",
        "activeMediaProfileID != draft.profile_id || activeMediaOwnerID != draft.owner_user_id",
        "mediaBusyGeneration == generation",
        "private func resetMediaContext()",
    ):
        assert text in source, f"{role} onboarding media needs owner/profile request fencing: {text}"
    assert source.count("guard mediaResponseIsCurrent(") >= 3, \
        f"{role} upload, retry, and recovery responses must be fenced before applying state."
    assert "mediaGeneration += 1" in source[source.index("private func resetMediaContext()"):], \
        f"{role} onboarding profile changes must invalidate earlier media requests."

start = service.index("enum ProfileMediaRequestPolicy {")
opening = service.index("{", start)
depth = 0
for index in range(opening, len(service)):
    if service[index] == "{":
        depth += 1
    elif service[index] == "}":
        depth -= 1
        if depth == 0:
            policy_path.write_text("import Foundation\n\n" + service[start:index + 1] + "\n")
            break
else:
    raise AssertionError("Unclosed ProfileMediaRequestPolicy declaration")

start = editor.index("enum ProfileEditorRequestPolicy {")
opening = editor.index("{", start)
depth = 0
for index in range(opening, len(editor)):
    if editor[index] == "{":
        depth += 1
    elif editor[index] == "}":
        depth -= 1
        if depth == 0:
            editor_policy_path.write_text("import Foundation\n\n" + editor[start:index + 1] + "\n")
            break
else:
    raise AssertionError("Unclosed ProfileEditorRequestPolicy declaration")

start = editor.index("enum ProfileEditorSavePolicy {")
opening = editor.index("{", start)
depth = 0
for index in range(opening, len(editor)):
    if editor[index] == "{":
        depth += 1
    elif editor[index] == "}":
        depth -= 1
        if depth == 0:
            with editor_policy_path.open("a") as policy_file:
                policy_file.write("\n" + editor[start:index + 1] + "\n")
            break
else:
    raise AssertionError("Unclosed ProfileEditorSavePolicy declaration")

start = editor.index("enum ProfileEditorProfileRevisionPolicy {")
opening = editor.index("{", start)
depth = 0
for index in range(opening, len(editor)):
    if editor[index] == "{":
        depth += 1
    elif editor[index] == "}":
        depth -= 1
        if depth == 0:
            with editor_policy_path.open("a") as policy_file:
                policy_file.write("\n" + editor[start:index + 1] + "\n")
            break
else:
    raise AssertionError("Unclosed ProfileEditorProfileRevisionPolicy declaration")

start = editor.index("enum ProfileEditorImageInputPolicy {")
opening = editor.index("{", start)
depth = 0
for index in range(opening, len(editor)):
    if editor[index] == "{":
        depth += 1
    elif editor[index] == "}":
        depth -= 1
        if depth == 0:
            image_policy_path.write_text(
                "import Foundation\n\n" + editor[start:index + 1] + "\n"
            )
            break
else:
    raise AssertionError("Unclosed ProfileEditorImageInputPolicy declaration")

print("Profile editor async and storage-contract checks passed.")
PY

macos_sdk=$(xcrun --sdk macosx --show-sdk-path)
macos_version=$(xcrun --sdk macosx --show-sdk-version)
host_arch=$(uname -m)
"$swift_compiler" \
    -sdk "$macos_sdk" \
    -target "$host_arch-apple-macosx$macos_version" \
    -module-cache-path "$test_dir/module-cache" \
    "$policy_source" \
    "$repo_root/ios/tests/profile-media-context/ProfileMediaRequestPolicyTests.swift" \
    -o "$test_dir/profile-media-request-policy-tests"
"$test_dir/profile-media-request-policy-tests"

"$swift_compiler" \
    -sdk "$macos_sdk" \
    -target "$host_arch-apple-macosx$macos_version" \
    -module-cache-path "$test_dir/module-cache" \
    "$editor_policy_source" \
    "$repo_root/ios/tests/profile-media-context/ProfileEditorRequestPolicyTests.swift" \
    -o "$test_dir/profile-editor-request-policy-tests"
"$test_dir/profile-editor-request-policy-tests"

"$swift_compiler" \
    -sdk "$macos_sdk" \
    -target "$host_arch-apple-macosx$macos_version" \
    -module-cache-path "$test_dir/module-cache" \
    "$image_policy_source" \
    "$repo_root/ios/tests/profile-media-context/ProfileEditorImageInputPolicyTests.swift" \
    -o "$test_dir/profile-editor-image-input-policy-tests"
"$test_dir/profile-editor-image-input-policy-tests"
