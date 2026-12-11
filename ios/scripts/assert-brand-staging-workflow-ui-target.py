#!/usr/bin/env python3
"""Assert the Brand staging route tour is compiled in the UI-test target."""

from pathlib import Path
import re
import sys


PROJECT = Path(__file__).resolve().parents[1] / "Cosign.xcodeproj/project.pbxproj"
SCRIPT = Path(__file__).resolve().parents[1] / "scripts/test-brand-staging-workflow-ui.sh"
REPO_ROOT = Path(__file__).resolve().parents[2]
SOURCE_NAME = "NativeBrandStagingWorkflowUITests.swift"
SOURCE = Path(__file__).resolve().parents[1] / "Cosign/UITests" / SOURCE_NAME
SOURCE_COMMENT = f"{SOURCE_NAME} in Sources"
text = PROJECT.read_text(encoding="utf-8")


def one(pattern: str, description: str) -> re.Match[str]:
    matches = list(re.finditer(pattern, text, re.MULTILINE | re.DOTALL))
    if len(matches) != 1:
        raise SystemExit(f"Expected exactly one {description}; found {len(matches)}.")
    return matches[0]


file_ref = one(
    rf"^\s*([A-F0-9]{{24}}) /\* {re.escape(SOURCE_NAME)} \*/ = "
    r"\{isa = PBXFileReference;[^\n]*\};",
    f"PBXFileReference for {SOURCE_NAME}",
).group(1)

build_file = one(
    rf"^\s*([A-F0-9]{{24}}) /\* {re.escape(SOURCE_COMMENT)} \*/ = "
    rf"\{{isa = PBXBuildFile; fileRef = ([A-F0-9]{{24}}) /\* "
    rf"{re.escape(SOURCE_NAME)} \*/; \}};",
    f"PBXBuildFile for {SOURCE_NAME}",
)
build_file_id, referenced_file_id = build_file.groups()
if referenced_file_id != file_ref:
    raise SystemExit("The Brand UI test build entry points at a different file reference.")

group = one(
    r"^\s*([A-F0-9]{24}) /\* UITests \*/ = \{\n"
    r"(?P<body>.*?)^\s*\};",
    "UITests group",
)
if file_ref not in re.search(r"children = \((.*?)\);", group.group("body"), re.DOTALL).group(1):
    raise SystemExit("The Brand UI test file is missing from the UITests group.")

target = one(
    r"^\s*([A-F0-9]{24}) /\* CosignUITests \*/ = \{\n"
    r"(?P<body>.*?)^\s*\};",
    "CosignUITests native target",
)
if "isa = PBXNativeTarget;" not in target.group("body"):
    raise SystemExit("CosignUITests is not a native target.")
source_phase_ids = re.findall(
    r"([A-F0-9]{24}) /\* Sources \*/",
    re.search(r"buildPhases = \((.*?)\);", target.group("body"), re.DOTALL).group(1),
)
if not source_phase_ids:
    raise SystemExit("CosignUITests has no Sources build phase.")

phase_has_test = False
for phase_id in source_phase_ids:
    phase = one(
        rf"^\s*{phase_id} /\* Sources \*/ = \{{\n(?P<body>.*?)^\s*\}};",
        f"Sources build phase {phase_id}",
    )
    files = re.search(r"files = \((.*?)\);", phase.group("body"), re.DOTALL)
    if files and re.search(
        rf"\b{build_file_id} /\* {re.escape(SOURCE_COMMENT)} \*/",
        files.group(1),
    ):
        phase_has_test = True
        break

if not phase_has_test:
    raise SystemExit(f"{SOURCE_NAME} is not compiled by the CosignUITests target.")

runner = SCRIPT.read_text(encoding="utf-8")
ui_tests = SOURCE.read_text(encoding="utf-8")
route_test = re.search(
    r"func testAuthenticatedBrandRoutesAreReadOnly\(\) throws \{(?P<body>.*?)\n    @MainActor\n    func testCompleteVerifiedBrandSetupOnStaging",
    ui_tests,
    re.DOTALL,
)
if route_test is None:
    raise SystemExit("The read-only Brand route test could not be located.")
route_body = route_test.group("body")
if 'app.staticTexts["Cosign QA Brand"]' not in route_body:
    raise SystemExit("The Brand route tour must identify the authenticated Staging workspace by its real UI title.")
if ('-cosign.disableProductAnalyticsForUITests' not in route_body
        or 'COSIGN_STAGING_QA_CONTENT_SIZE' not in route_body
        or '-cosign.accessibilitySizeForUITests' not in route_body):
    raise SystemExit("The Brand visual route must disable analytics and expose its opt-in accessibility-size launch argument.")
campaign_visual_test = re.search(
    r"func testBrandCampaignCardsAreReadOnly\(\) throws \{(?P<body>.*?)\n    @MainActor\n    private func attachScreenshot",
    ui_tests,
    re.DOTALL,
)
if campaign_visual_test is None:
    raise SystemExit("The focused read-only Brand campaign visual test could not be located.")
campaign_visual_body = campaign_visual_test.group("body")
for fragment, description in {
    '"-cosign.disableProductAnalyticsForUITests"': "analytics suppression on the campaign visual route",
    '"COSIGN_STAGING_QA_CONTENT_SIZE"] == "accessibility"': "the opt-in accessibility-size launch flag",
    'campaignsDestination.tap()': "the read-only Campaigns destination",
    'dismissSystemSavePasswordPromptIfPresent(in: app, waitForAppearance: 15)': "the delayed non-saving password-sheet dismissal before navigating",
    'brandDestinationGroups.count,\n                1': "the single embedded Brand dock assertion at accessibility size",
    'applicationsAction.isHittable': "reachability of the read-only campaign applications action without tapping it",
    'actionFitsCampaignViewport()': "full-frame visibility of the applications action inside its scroll viewport",
    'XCTAssertLessThanOrEqual(\n                    applicationsAction.frame.maxY,\n                    rootDock.frame.minY': "the campaign application action staying above the only workspace dock",
    'targetLabel.localizedCaseInsensitiveContains("View applications for")': "the exact applications-action label rather than a different card control",
    '"Brand campaigns - target applications action visible"': "a capture of the exact campaign applications action above the workspace dock",
    '"Brand campaigns tab transition 50ms"': "the first timed frame after the Desk-to-Campaigns tab switch",
    '"Brand campaigns tab transition 200ms"': "the middle timed frame after the Desk-to-Campaigns tab switch",
    '"Brand campaigns tab transition 500ms"': "the settled timed frame after the Desk-to-Campaigns tab switch",
    'XCTAssertEqual(createMenu.label, "New campaign")': "the non-tapped, accessible New campaign menu label",
    'createMenu.frame.height,\n            90': "the accessibility-size create control growing for its intact two-line title",
    'app.buttons.matching(': "read-only filter-control presence validation",
    'campaignList.swipeUp()': "layout capture after scrolling campaign cards",
    '"Brand campaigns - read-only initial cards"': "the initial campaign-list screenshot",
}.items():
    if fragment not in campaign_visual_body:
        raise SystemExit(f"The focused Brand visual route is missing {description}.")
password_dismissal = re.search(
    r"^func dismissSystemSavePasswordPromptIfPresent\(.*?^\}",
    ui_tests,
    re.DOTALL | re.MULTILINE,
)
if password_dismissal is None or any(
    fragment not in password_dismissal.group(0)
    for fragment in (
        '["Not Now", "Never for This App", "Never"]',
        'CGVector(dx: 0.32, dy: 0.63)',
        'springboard.buttons[$0]',
    )
):
    raise SystemExit("The Brand visual route must dismiss only the non-saving system password controls.")
campaign_source = (REPO_ROOT / "ios/Cosign/Sources/BrandCampaignsView.swift").read_text(encoding="utf-8")
if not re.search(
    r"\.safeAreaInset\(edge: \.bottom, spacing: 0\)\s*\{\s*"
    r"if !workspaceHeaderIsPresented\s*\{\s*navigationBar\s*\}\s*\}",
    campaign_source,
):
    raise SystemExit("Embedded Brand campaigns must leave bottom-dock rendering to the workspace host.")
brand_inbox_source = (REPO_ROOT / "ios/Cosign/Sources/BrandPrivateInboxView.swift").read_text(encoding="utf-8")
if not re.search(
    r"\.safeAreaInset\(edge: \.bottom, spacing: 0\)\s*\{\s*"
    r"if !workspaceHeaderIsPresented\s*\{\s*navigationBar\s*\}\s*\}",
    brand_inbox_source,
):
    raise SystemExit("Embedded Brand Inbox must leave bottom-dock rendering to the workspace host.")
if not all(fragment in campaign_source for fragment in (
    'if dynamicTypeSize.isAccessibilitySize {',
    'Text(creating ? "Creating" : "New")',
    'Text(creating ? "draft…" : "campaign")',
    '.fixedSize(horizontal: true, vertical: false)',
    '.padding(.vertical, dynamicTypeSize.isAccessibilitySize ? 12 : 0)',
)):
    raise SystemExit("The accessibility-size create label must use intact text lines and a taller, full-width control.")
for forbidden in (
    'app.buttons["New campaign"].tap()',
    'filterControl.tap()',
    'app.buttons["Edit brief"].tap()',
    'app.buttons["Review applications"].tap()',
):
    if forbidden in campaign_visual_body:
        raise SystemExit("The focused Brand campaign visual route must not open editors, menus, or application actions.")
setup_test = re.search(
    r"func testCompleteVerifiedBrandSetupOnStaging\(\) throws \{(?P<body>.*?)\n    @MainActor\n    private func ",
    ui_tests,
    re.DOTALL,
)
if setup_test is None:
    raise SystemExit("The Staging-only verified Brand setup completion test could not be located.")
setup_body = setup_test.group("body")

required_runner_fragments = {
    'BRAND_SCHEME_NAME="Cosign Brand Staging Readonly"': "a distinct per-user Brand scheme",
    '"$REPO_ROOT/ios/Cosign.xcodeproj/xcuserdata/$(id -un).xcuserdatad/xcschemes"': "a temporary user-scheme directory",
    '    -scheme "$BRAND_SCHEME_NAME"': "the isolated Brand scheme selection",
    'test_action.set("shouldUseLaunchSchemeArgsEnv", "NO")': "use of the temporary Test action’s own environment",
    '("COSIGN_QA_EMAIL", credentials["email"])': "the isolated QA email environment injection",
    '("COSIGN_QA_PASSWORD", credentials["password"])': "the isolated QA password environment injection",
    '("TEST_RUNNER_COSIGN_QA_EMAIL", credentials["email"])': "the Xcode test-runner QA email alias",
    '("TEST_RUNNER_COSIGN_QA_PASSWORD", credentials["password"])': "the Xcode test-runner QA password alias",
    '"COSIGN_STAGING_QA_BRAND_WORK_EMAIL", credentials.get("brandWorkEmail") or ""': "the owner-controlled Brand work email injection",
    '"COSIGN_STAGING_QA_REQUEST_WORK_EMAIL_VERIFICATION"': "the explicit one-shot verification flag",
    '"COSIGN_STAGING_QA_BRAND_ACCEPT_APPLICATION"': "the explicit one-shot application acceptance flag",
    '"COSIGN_STAGING_QA_BRAND_SEND_DEAL_MESSAGE"': "the explicit one-shot accepted-deal message flag",
    '"COSIGN_STAGING_QA_BRAND_REVIEW_CONTRACT_DRAFT"': "the one-shot read-only contract-draft route flag",
    '"COSIGN_STAGING_QA_CONTENT_SIZE", credentials.get("contentSize") or "standard"': "the explicit standard or accessibility typography setting",
    'if content_size not in {"standard", "accessibility"}': "validation of the content-size selector",
    '"acceptPublicUGCApplication": accept_application == "YES"': "the private acceptance opt-in payload",
    '"sendAcceptedPublicUGCDealMessage": send_deal_message == "YES"': "the isolated deal-message opt-in payload",
    '"reviewAcceptedContractDraft": review_contract_draft == "YES"': "the isolated read-only contract-draft opt-in payload",
    r'@join-cosign\.com': "the owner-controlled mailbox domain restriction",
    'if [ "$REQUEST_WORK_EMAIL_VERIFICATION" = "YES" ]; then': "the explicit preparation-test selection",
    'UI_TEST="testPrepareBrandWorkEmailVerificationOnStaging"': "the one-shot preparation test",
    'COMPLETE_BRAND_SETUP="${COSIGN_STAGING_QA_COMPLETE_BRAND_SETUP:-NO}"': "the explicit Staging setup completion opt-in",
    'UI_TEST="testCompleteVerifiedBrandSetupOnStaging"': "the verified Brand setup completion test selection",
    'if [ "$COMPLETE_BRAND_SETUP" = "YES" ] && [ "$REQUEST_WORK_EMAIL_VERIFICATION" = "YES" ]; then': "separation of setup completion from email sending",
    'if [ "$COMPLETE_BRAND_SETUP" = "YES" ] && [ "$BRAND_PROFILE_SAVE_RESTORE" = "YES" ]; then': "separation of setup completion from profile save acceptance",
    'UI_TEST="testBrandProfileSaveAndRestoreIsReversible"': "the one-shot reversible profile-save test selection",
    'UI_TEST="testBrandAcceptsExistingPublicUGCApplicationOnStaging"': "the one-shot synthetic application decision selection",
    'UI_TEST="testBrandCanSendAcceptedPublicUGCDealMessageOnStaging"': "the one-shot accepted-deal message selection",
    'UI_TEST="testBrandCanReviewAcceptedContractDraftOnStaging"': "the one-shot read-only contract-draft route selection",
    'UI_TEST="testBrandCreatorDiscoveryRanksPublishedBriefOnStaging"': "the isolated ranked Creator Discovery selection",
    'UI_TEST="testBrandProfileShowsBusinessVerificationStatusOnStaging"': "the isolated Brand verification status selection",
    'Creator Discovery ranking and verification status each require a standalone read-only Staging run.': "the isolation guard for focused read-only selections",
    'set -- COSIGN_ENABLE_BRAND_BILLING_PREVIEW=NO': "the status-only selector’s Billing override",
    'UI_TEST="testBrandOpensExistingMessageNoticeOnStaging"': "the isolated message notice route selection",
    'parsed_notice = uuid.UUID(notice_id)': "validation of the exact synthetic message notice ID",
    'xcrun simctl list runtimes --json': "iPhone runtime selection without a saved simulator",
    'elif [ "$PUBLIC_UGC_CAMPAIGN_PUBLISH" = "YES" ]; then\n    UI_TEST="testBrandPublicUGCWorkflowCampaignOnStaging"\n    WORK_EMAIL_VERIFICATION_PREVIEW_BUILD_SETTING=NO\n    BRAND_CAMPAIGNS_PREVIEW_BUILD_SETTING=YES': "the Staging-only Brand campaign route gate for synthetic publication",
    'elif [ "$BRAND_ACCEPT_APPLICATION" = "YES" ]; then\n    UI_TEST="testBrandAcceptsExistingPublicUGCApplicationOnStaging"\n    WORK_EMAIL_VERIFICATION_PREVIEW_BUILD_SETTING=NO\n    BRAND_CAMPAIGNS_PREVIEW_BUILD_SETTING=YES': "the Staging-only Brand campaign route gate for synthetic applicant review",
    'elif [ "$BRAND_SEND_DEAL_MESSAGE" = "YES" ]; then\n    UI_TEST="testBrandCanSendAcceptedPublicUGCDealMessageOnStaging"\n    WORK_EMAIL_VERIFICATION_PREVIEW_BUILD_SETTING=NO\n    BRAND_CAMPAIGNS_PREVIEW_BUILD_SETTING=YES\n    BRAND_INBOX_PREVIEW_BUILD_SETTING=YES': "the Staging-only Brand campaign and inbox route gates for messaging",
    'if [ "$BRAND_ACCEPT_APPLICATION" = "YES" ] && {': "the isolation of application acceptance from other Staging mutations",
    '"COSIGN_ENABLE_BRAND_WORK_EMAIL_VERIFICATION_PREVIEW=$WORK_EMAIL_VERIFICATION_PREVIEW_BUILD_SETTING"': "the temporary opt-in Preview build flag",
    '"COSIGN_ENABLE_ACCOUNT_LIFECYCLE_PREVIEW = YES\\n"': "the exact-Staging Account & data feature flag",
    'COSIGN_ENABLE_ACCOUNT_LIFECYCLE_PREVIEW=YES': "the target-level Staging build override for Account & data",
    'COSIGN_ENABLE_BRAND_CONTRACTS_PREVIEW=$BRAND_CONTRACTS_PREVIEW_BUILD_SETTING': "the Staging-only contract feature gate override",
    'COSIGN_ENABLE_BRAND_CAMPAIGNS_PREVIEW=$BRAND_CAMPAIGNS_PREVIEW_BUILD_SETTING': "the dependent Staging campaign route gate override",
    'COSIGN_ENABLE_BRAND_CREATOR_BRIEF_RANKING_PREVIEW=$BRAND_CREATOR_BRIEF_RANKING_PREVIEW_BUILD_SETTING': "the Staging-only ranking gate override",
    'COSIGN_ENABLE_BRAND_INBOX_PREVIEW=$BRAND_INBOX_PREVIEW_BUILD_SETTING': "the dependent Staging inbox route gate override",
    '"get", "test-results", "activities"': "exact prerequisite activity extraction",
    '("Brand route prerequisite: ", "Brand setup prerequisite: ")': "safe prerequisite output filtering",
}
for fragment, description in required_runner_fragments.items():
    if fragment not in runner:
        raise SystemExit(f"The Brand runner is missing {description}.")
if "tree.write(destination_path" not in runner or "destination_path =" in runner:
    raise SystemExit("The generated XCTest scheme must be written only to its temporary per-user path.")
if "--cosign-qa-credentials-file=" in runner:
    raise SystemExit("The Brand runner must not place credential values or paths in test command-line arguments.")
if "-scheme 'Cosign QA'" in runner or "cp \"$BRAND_SCHEME_FILE\"" in runner:
    raise SystemExit("The Brand runner must not use or overwrite the shared QA scheme.")
if 'UI_TEST="testAuthenticatedBrandRoutesAreReadOnly"' not in runner:
    raise SystemExit("The Brand runner must retain the default read-only route tour.")

notice_test = re.search(
    r"func testBrandOpensExistingMessageNoticeOnStaging\(\) throws \{"
    r"(?P<body>.*?)\n    @MainActor\n    func testBrandDeskInboxDockRoundTripAtAccessibilitySize",
    ui_tests,
    re.DOTALL,
)
if notice_test is None:
    raise SystemExit("The synthetic Brand message-notice test could not be located.")
notice_body = notice_test.group("body")
for fragment in (
    '"COSIGN_STAGING_QA_BRAND_MESSAGE_NOTICE_ID"',
    'notification-feed.open.private_message.\\(noticeID.lowercased())',
    '"-cosign.disableProductAnalyticsForUITests"',
    '"-cosign.disableBrandReminderMaterializationForUITests"',
    'SHA256.hash(data: Data(exactMessage.label.utf8))',
    'XCTAssertEqual(displayedHash, expectedBodyHash)',
    'initialUnread - (alreadyRead ? 0 : 1)',
):
    if fragment not in notice_body:
        raise SystemExit(f"The Brand message-notice test is missing {fragment}.")
if notice_body.count("selectedNotice.tap()") != 1 or 'buttons["Send message"]' in notice_body:
    raise SystemExit("The Brand message-notice test must only open its exact alert once.")
application_acceptance_test = re.search(
    r"func testBrandAcceptsExistingPublicUGCApplicationOnStaging\(\) throws \{(?P<body>.*?)\n    @MainActor\n    private func chooseCampaignEditorSection",
    ui_tests,
    re.DOTALL,
)
if application_acceptance_test is None:
    raise SystemExit("The one-shot Staging Brand application acceptance test could not be located.")
contract_draft_test = re.search(
    r"func testBrandCanReviewAcceptedContractDraftOnStaging\(\) throws \{(?P<body>.*?)\n    @MainActor\n    func testBrandAcceptsExistingPublicUGCApplicationOnStaging",
    ui_tests,
    re.DOTALL,
)
if contract_draft_test is None:
    raise SystemExit("The read-only accepted-contract draft route test could not be located.")
for fragment, description in {
    '"Accepted campaign terms"': "the accepted campaign scope readback",
    '"You can edit the payment schedule, its installments, and additional notes."': "the available draft inputs",
    '"brand.contract.send-availability"': "the send-readiness status explanation",
    '"brand.contract.review-draft.cbf1952b-bb8a-4612-be76-3491d365fad4"': "the exact synthetic deal row",
    'XCTAssertEqual(amountValue, Decimal(string: "62.50"))': "the exact saved installment amounts",
    'XCTAssertEqual(workMenu.value as? String, work)': "the accessible deliverable assignments",
    'availabilityLabel.contains("payment plan")': "the payment-plan blocker/title consistency check",
    'XCTAssertTrue(availabilityLabel.contains("counsel must approve")': "the required legal-gate explanation",
    'XCTAssertFalse(app.buttons["Sign and send to Creator"].isEnabled': "the disabled signing action",
}.items():
    if fragment not in contract_draft_test.group("body"):
        raise SystemExit(f"The contract-draft route test is missing {description}.")
brand_message_test = re.search(
    r"func testBrandCanSendAcceptedPublicUGCDealMessageOnStaging\(\) throws \{(?P<body>.*?)\n    @MainActor\n    func testBrandAcceptsExistingPublicUGCApplicationOnStaging",
    ui_tests,
    re.DOTALL,
)
if brand_message_test is None:
    raise SystemExit("The one-shot Staging Brand accepted-deal message test could not be located.")
for fragment, description in {
    'ProcessInfo.processInfo.environment["COSIGN_STAGING_QA_BRAND_SEND_DEAL_MESSAGE"] == "YES"': "the explicit one-shot message environment gate",
    'credentials.sendAcceptedPublicUGCDealMessage == true': "the explicit message opt-in check",
    'campaignTitle = "QA: Public UGC Application Workflow 2026-11-13"': "the exact synthetic campaign scope",
    'creatorDisplayName = "Cosign QA Creator"': "the exact synthetic Creator scope",
    'qaMessageBody = "Cosign Staging QA: Brand-to-Creator deep-link recheck 2026-11-18"': "the unique deep-link recheck message body",
    'app.descendants(matching: .any).matching(': "an element-type-independent Inbox row lookup",
    'app.buttons["Send message"]': "the explicit send action",
    'app.staticTexts[qaMessageBody].waitForExistence(timeout: 20)': "the persisted message readback",
}.items():
    if fragment not in brand_message_test.group("body"):
        raise SystemExit(f"The accepted-deal message test is missing {description}.")
for fragment, description in {
    'credentials.acceptPublicUGCApplication == true': "the explicit one-shot opt-in check",
    'campaignTitle = "QA: Public UGC Application Workflow 2026-11-13"': "the exact synthetic campaign fixture",
    'creatorHandle = "@cosign-qa-creator-20261020"': "the exact synthetic Creator identity check",
    'app.otherElements["Status: Published"]': "the published campaign prerequisite",
    'Creates a deal with draft terms. No contract is sent.': "the visible no-contract-sent disclosure before confirmation",
    'app.buttons["Confirm accepting this application"]': "the explicit final decision action",
    'app.staticTexts["Draft terms"]': "the persisted unsigned draft terms handoff",
    'Public UGC QA application already accepted in Staging': "a duplicate-safe prior-acceptance readback",
}.items():
    if fragment not in application_acceptance_test.group("body"):
        raise SystemExit(f"The application acceptance test is missing {description}.")
applicant_visual_test = re.search(
    r"func testBrandAcceptedApplicantProfileIsReadOnlyAtAccessibilitySize\(\) throws \{"
    r"(?P<body>.*?)\n    @MainActor\n    private func attachScreenshot",
    ui_tests,
    re.DOTALL,
)
if applicant_visual_test is None:
    raise SystemExit("The read-only accepted-applicant accessibility capture could not be located.")
applicant_visual_body = applicant_visual_test.group("body")
for fragment, description in {
    'COSIGN_STAGING_QA_CONTENT_SIZE"] == "accessibility"': "the accessibility-size-only route guard",
    'credentials.email.lowercased().hasSuffix("@example.test")': "the synthetic QA credential guard",
    'credentials.acceptPublicUGCApplication != true': "the accept-write opt-out guard",
    'credentials.sendAcceptedPublicUGCDealMessage != true': "the message-write opt-out guard",
    'applicantState.localizedCaseInsensitiveContains("Accepted")': "the already-accepted application state check",
    'throw XCTSkip("The exact synthetic Creator is not already Accepted': "a safe skip before opening a non-accepted application",
    'applicantsScrollView.swipeUp()': "a deliberate list scroll before opening an offscreen accepted row",
    'guard acceptedApplicant.isHittable else': "confirmation that the target row is reachable after scrolling",
    'acceptedApplicant.tap()': "opening only the existing accepted application",
    'app.buttons["Pass"].exists': "the absence of pass actions in the accepted profile",
    'app.buttons["Accept"].exists': "the absence of accept actions in the accepted profile",
    'Brand accepted applicant profile - accessibility top': "the profile header screenshot",
    'app.staticTexts["UGC"].exists': "verification of the actual accepted campaign kind before reading UGC terms",
    'brand.applicant.pinned-ugc-requirements': "the pinned UGC section identifier",
    'creatorAccountRequirement.waitForExistence(timeout: 20)': "wait for the owner-scoped pinned account-terms read",
    'requirementText.contains("New Creator account")': "the populated New Creator account term",
    '"Minimum followers"': "the conditional follower-minimum field check",
    '"Minimum account age"': "the conditional account-age field check",
    '"Required account pairs"': "the conditional account-pairs field check",
    'Brand accepted UGC applicant - pinned account requirements': "the screenshot after the pinned terms have loaded",
}.items():
    if fragment not in applicant_visual_body:
        raise SystemExit(f"The applicant visual route is missing {description}.")
if applicant_visual_body.index('applicantState.localizedCaseInsensitiveContains("Accepted")') > applicant_visual_body.index('acceptedApplicant.tap()'):
    raise SystemExit("The applicant visual route must verify Accepted state before opening the row.")
if applicant_visual_body.index('applicantsScrollView.swipeUp()') > applicant_visual_body.index('acceptedApplicant.tap()'):
    raise SystemExit("The applicant visual route must scroll to the Accepted row before opening it.")
if re.search(r'app\.buttons\[(?:"Pass"|"Accept"|"Mark application under review")\]\.tap\(\)', applicant_visual_body):
    raise SystemExit("The applicant visual route must never tap application decision actions.")
applicant_source = (REPO_ROOT / "ios/Cosign/Sources/BrandApplicantsView.swift").read_text(encoding="utf-8")
for fragment, description in {
    'if campaignKind == .ugc': "showing pinned terms only for UGC campaigns",
    '.accessibilityIdentifier("brand.applicant.pinned-ugc-requirements")': "the pinned UGC section identifier",
    'detailLine("Creator account", setup)': "the optional creator-account term label",
    'detailLine("Minimum followers", minimum.formatted())': "the optional follower minimum label",
    'detailLine("Minimum account age", age)': "the optional account age label",
    'detailLine("Required account pairs", "Two verified accounts each on \\(platforms).")': "the optional required-account-pairs label",
}.items():
    if fragment not in applicant_source:
        raise SystemExit(f"The accepted applicant source is missing {description}.")
inbox_visual_test = re.search(
    r"func testBrandDeskInboxDockRoundTripAtAccessibilitySize\(\) throws \{"
    r"(?P<body>.*?)\n    @MainActor\n    private func attachScreenshot",
    ui_tests,
    re.DOTALL,
)
if inbox_visual_test is None:
    raise SystemExit("The read-only Brand Desk/Inbox tab round-trip route could not be located.")
inbox_visual_body = inbox_visual_test.group("body")
for fragment, description in {
    'COSIGN_STAGING_QA_CONTENT_SIZE"] == "accessibility"': "the accessibility-size-only Inbox route guard",
    'credentials.email.lowercased().hasSuffix("@example.test")': "the synthetic QA credential guard",
    'credentials.sendAcceptedPublicUGCDealMessage != true': "the message-send opt-out guard",
    'NSPredicate(format: "label == %@", "Brand destinations")': "a unique host-owned workspace dock query",
    'XCTAssertTrue(app.buttons["Desk"].isSelected': "the Desk root selected state before switching tabs",
    'waitUntil(timeout: 10) { inboxDestination.isSelected }': "the Inbox tab selection after switching from Desk",
    'waitUntil(timeout: 10) { deskDestination.isSelected }': "the Desk tab selection after returning from Inbox",
    'XCTAssertFalse(inboxDestination.isSelected,': "the Inbox tab deselection after returning to Desk",
    'XCTAssertEqual(\n            brandDockGroups.count,\n            1': "exactly one Brand dock on the Inbox landing",
    'Brand Inbox after Desk-to-Inbox tab switch - single dock': "the retained Inbox screenshot after switching from Desk",
    'Brand Desk after Inbox-to-Desk tab switch - single dock': "the retained Desk screenshot after returning from Inbox",
    'Brand Inbox after round trip - single dock': "the retained Inbox screenshot after the round trip",
}.items():
    if fragment not in inbox_visual_body:
        raise SystemExit(f"The Brand Inbox visual route is missing {description}.")
if not (
    inbox_visual_body.index('Brand Desk before Inbox dock transition')
    < inbox_visual_body.index('Brand Inbox after Desk-to-Inbox tab switch - single dock')
    < inbox_visual_body.index('Brand Desk after Inbox-to-Desk tab switch - single dock')
    < inbox_visual_body.index('Brand Inbox after round trip - single dock')
):
    raise SystemExit("The Inbox tab round trip must be asserted and captured in order.")
for forbidden in (
    'app.buttons["Send message"].tap()',
    'app.buttons["Confirm accept"].tap()',
    'app.buttons["Mark application under review"].tap()',
):
    if forbidden in inbox_visual_body:
        raise SystemExit("The Brand Inbox visual route must not edit messages or change application state.")
profile_save_test = re.search(
    r"func testBrandProfileSaveAndRestoreIsReversible\(\) throws \{(?P<body>.*?)\n    @MainActor\n    func testPrepareBrandWorkEmailVerificationOnStaging",
    ui_tests,
    re.DOTALL,
)
if profile_save_test is None:
    raise SystemExit("The reversible Brand profile-save acceptance test could not be located.")
for fragment, description in {
    'COSIGN_STAGING_QA_BRAND_PROFILE_SAVE_RESTORE"] == "YES"': "the explicit one-shot Staging opt-in",
    'expectedWebsite = "https://cosign.example.test"': "the synthetic QA fixture value",
    'originalWebsite == expectedWebsite || originalWebsite == temporaryWebsite': "the synthetic QA fixture guard before writing",
    'temporaryWebsite = "https://cosign-save-check.example.test"': "the temporary non-production value",
    'waitForBrandProfileSave(in: app, timeout: 40)': "confirmed profile-save completion",
    'original Staging fixture value was restored': "the original fixture readback after restoration",
}.items():
    if fragment not in profile_save_test.group("body"):
        raise SystemExit(f"The reversible profile-save test is missing {description}.")
profile_editor_source = Path(__file__).resolve().parents[1].joinpath(
    "Cosign/Sources/ProfileEditorView.swift"
).read_text(encoding="utf-8")
if 'accessibilityIdentifier("brand-profile.website-clear")' not in profile_editor_source:
    raise SystemExit("The reversible Brand website field must expose its optional-field clear action to UI automation.")
if 'NSPredicate(format: "label ==[c] %@", workEmail)' not in ui_tests:
    raise SystemExit("The one-shot Brand setup test must require an exact saved work email before sending.")
if 'app.buttons["brand-business-work-email-clear"]' not in ui_tests:
    raise SystemExit("The Brand work-email reset must use the field's accessible clear control.")
if 'brand-business-work-email-clear' not in Path(__file__).resolve().parents[1].joinpath(
    "Cosign/Sources/BrandBusinessStepView.swift"
).read_text(encoding="utf-8"):
    raise SystemExit("The Brand work-email field must provide its accessible clear control.")
if 'value == "name@company.com"' not in ui_tests:
    raise SystemExit("The Brand work-email reset must recognize the empty TextField prompt reported by XCTest.")
for fragment, description in {
    'workEmail.lowercased().hasSuffix("@join-cosign.com")': "the owner-controlled work-email domain guard",
    'NSPredicate(format: "label ==[c] %@", "Verified")': "the verified-work-email precondition",
    'app.buttons["Finish setup"]': "the explicit Brand setup completion action",
    'app.staticTexts["Desk"].exists && app.staticTexts["Cosign QA Brand"].exists': "the resulting authenticated workspace readback",
}.items():
    if fragment not in setup_body:
        raise SystemExit(f"The Staging setup test is missing {description}.")
if 'WORK_EMAIL_VERIFICATION_PREVIEW_BUILD_SETTING=YES' not in runner:
    raise SystemExit("The setup completion run must compile the Staging Preview verification gate on.")
if ('allowed = {".png", ".jpg", ".jpeg"}' not in runner
        or 'retained_names.add(name)' not in runner
        or 'manifest_path.write_text(json.dumps(manifest' not in runner):
    raise SystemExit("The Brand route evidence export must retain screenshots and prune repetitive XCTest text snapshots.")

paired_skips = re.findall(r"recordBrandRoutePrerequisite\(reason\)\s*throw XCTSkip\(reason\)", route_body)
if route_body.count("throw XCTSkip(") != len(paired_skips):
    raise SystemExit("Every skipped Brand route prerequisite must be recorded as a safe XCTest activity.")
if 'XCTContext.runActivity(named: "Brand route prerequisite: \\(reason)")' not in ui_tests:
    raise SystemExit("The Brand route test must preserve prerequisite reasons in XCTest activity output.")
if ('environment["COSIGN_QA_EMAIL"]' not in ui_tests
        or 'environment["COSIGN_QA_PASSWORD"]' not in ui_tests
        or 'environment["TEST_RUNNER_COSIGN_QA_EMAIL"]' not in ui_tests
        or 'environment["TEST_RUNNER_COSIGN_QA_PASSWORD"]' not in ui_tests):
    raise SystemExit("The Brand UI test must read Staging QA credentials directly from its isolated scheme environment.")

print(f"PASS: {SOURCE_NAME} target registration, isolated Staging credentials, and read-only/one-shot acceptance safety.")
