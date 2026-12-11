#!/bin/sh
set -eu

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../../.." && pwd)
test_dir=$(mktemp -d "${TMPDIR:-/tmp}/cosign-creator-deal-workspace.XXXXXX")
trap 'rm -rf "$test_dir"' EXIT HUP INT TERM

view_source="$repo_root/ios/Cosign/Sources/CreatorDealWorkspaceView.swift"
service_source="$repo_root/ios/Cosign/Sources/CreatorDealWorkspaceService.swift"
host_policy_source="$repo_root/ios/Cosign/Sources/SupabaseBackendHostPolicy.swift"
policy_source="$test_dir/CreatorDealWorkspaceStatePolicy.swift"
link_policy_source="$test_dir/CreatorDealWorkspaceLinkPolicy.swift"
owner_policy_source="$test_dir/CreatorDealWorkspaceServiceOwnerPolicy.swift"
snapshot_policy_source="$test_dir/CreatorDealWorkspaceExpectedSnapshot.swift"
swift_compiler=$(xcrun --find swiftc)

"$swift_compiler" -parse \
    "$view_source" "$service_source" "$host_policy_source" \
    "$repo_root/ios/Cosign/Sources/DealConversationView.swift" \
    "$repo_root/ios/Cosign/Sources/CampaignRoomView.swift" \
    "$repo_root/ios/Cosign/Sources/BrandPrivateInboxView.swift" \
    "$repo_root/ios/Cosign/Sources/BrandContractsView.swift"

python3 - "$view_source" "$service_source" "$policy_source" "$link_policy_source" "$owner_policy_source" "$snapshot_policy_source" <<'PY'
from pathlib import Path
import sys

view_path, service_path, policy_path, link_policy_path, owner_policy_path, snapshot_policy_path = map(Path, sys.argv[1:])
view = view_path.read_text()
service = service_path.read_text()
marker = "enum CreatorDealWorkspaceStatePolicy {"
start = view.index(marker)
opening = view.index("{", start)
depth = 0
for index in range(opening, len(view)):
    if view[index] == "{":
        depth += 1
    elif view[index] == "}":
        depth -= 1
        if depth == 0:
            policy_path.write_text("import Foundation\n\n" + view[start:index + 1] + "\n")
            break
else:
    raise AssertionError("Unclosed workspace state policy")

link_marker = "    static func safeHTTPSURL(_ value: String?) -> URL? {"
start = service.index(link_marker)
opening = service.index("{", start)
depth = 0
for index in range(opening, len(service)):
    if service[index] == "{":
        depth += 1
    elif service[index] == "}":
        depth -= 1
        if depth == 0:
            method = service[start:index + 1].replace("    static func", "    static func", 1)
            link_policy_path.write_text(
                "import Foundation\n\nenum CreatorDealWorkspaceLinkPolicy {\n"
                + method + "\n}\n"
            )
            break
else:
    raise AssertionError("Unclosed safe HTTPS link policy")

owner_marker = "enum CreatorDealWorkspaceServiceOwnerPolicy {"
start = service.index(owner_marker)
opening = service.index("{", start)
depth = 0
for index in range(opening, len(service)):
    if service[index] == "{":
        depth += 1
    elif service[index] == "}":
        depth -= 1
        if depth == 0:
            owner_policy_path.write_text(
                "import Foundation\n\n" + service[start:index + 1] + "\n"
            )
            break
else:
    raise AssertionError("Unclosed workspace service owner policy")

def extract(source, marker):
    start = source.index(marker)
    opening = source.index("{", start)
    depth = 0
    for index in range(opening, len(source)):
        if source[index] == "{":
            depth += 1
        elif source[index] == "}":
            depth -= 1
            if depth == 0:
                return source[start:index + 1]
    raise AssertionError(f"Unclosed declaration: {marker}")

with policy_path.open("a") as policy:
    lifecycle_view = view_path.with_name("DealContractLifecycleView.swift").read_text()
    lifecycle_service = view_path.with_name("DealContractLifecycleService.swift").read_text()
    deals_service = view_path.with_name("CreatorDealsService.swift").read_text()
    policy.write("\n\n".join([
        extract(deals_service, "enum CosignDealStage:"),
        extract(lifecycle_service, "enum DealContractLifecycleState:"),
        extract(lifecycle_service, "enum DealContractLifecycleAction:"),
        extract(lifecycle_view, "enum CreatorDealAgreementStep:"),
    ]) + "\n")

with owner_policy_path.open("a") as source:
    public_cards = service_path.with_name("PublicCampaignCardsService.swift").read_text()
    source.write("\n\n".join([
        extract(service, "struct CreatorDealWorkspaceImage:"),
        "enum PublicCampaignCardsService {\n" + extract(public_cards, "    static func safeName(") + "\n}",
        "enum CreatorDealWorkspaceService {\n" + extract(service, "    static func signShopImages(") + "\n}",
    ]))

snapshot_marker = "struct CreatorDealWorkspaceExpectedSnapshot {"
start = service.index(snapshot_marker)
opening = service.index("{", start)
depth = 0
for index in range(opening, len(service)):
    if service[index] == "{":
        depth += 1
    elif service[index] == "}":
        depth -= 1
        if depth == 0:
            snapshot_policy_path.write_text(
                "import Foundation\n\n"
                + "enum CosignCampaignType { case ugc; var rawValue: String { \"ugc\" } }\n"
                + "enum CosignDealOrigin { case campaignApplication; var rawValue: String { \"campaign_application\" } }\n"
                + "struct CreatorDealWorkspace {\n"
                + "    let campaign_id: UUID\n    let campaign_version: Int\n"
                + "    let campaign_type: CosignCampaignType\n    let title: String?\n"
                + "    let deal_origin: CosignDealOrigin\n    let accepted_at: String\n"
                + "    let brand_profile_id: UUID\n    let brand_handle: String\n"
                + "    let brand_display_name: String\n}\n\n"
                + service[start:index + 1]
                + "\n"
            )
            break
else:
    raise AssertionError("Unclosed expected deal workspace snapshot")

for text in (
    "CreatorDealWorkspaceStatePolicy.usesDeliverablesSection(\n            isEnabled: deliverablesReady,",
    "@Environment(\\.scenePhase) private var scenePhase",
    "CreatorDealWorkspaceStatePolicy.shouldRefreshOnForeground(",
    "Task { await load(for: dealID) }",
    "loadedUserID == actorID",
    "currentActorID?.uuidString ?? \"signed-out\"",
    "applyStageChange(updatedStage, for: workspace.deal_id, ownerID: actorID)",
    "requestedUserID: actorID",
    "activeUserID: currentActorID",
):
    assert text in view, f"Missing workspace stale-context protection: {text}"

progress_header_start = view.index("struct DealWorkflowProgressView: View {")
progress_header_end = view.index("    private var accessibilitySummary:", progress_header_start)
progress_header = view[progress_header_start:progress_header_end]
assert "if dynamicTypeSize.isAccessibilitySize {" in progress_header and \
       "VStack(alignment: .leading, spacing: 4)" in progress_header and \
       "currentStageLabel" in progress_header and "Step \\(currentIndex + 1) of \\(milestones.count)" in progress_header, \
       "Deal progress status and step count must stack at accessibility sizes."
assert "HStack(alignment: .firstTextBaseline, spacing: 10)" in progress_header and \
       "Spacer(minLength: 8)" in progress_header, \
       "Deal progress must preserve its compact standard-size status row."

assert "let visibleExamples = workspace.examples.filter" in view and \
       "nonempty(example.note) != nil" in view and \
       "CreatorDealWorkspaceService.safeHTTPSURL(example.reference_url) != nil" in view and \
       "if !visibleExamples.isEmpty" in view and \
       "ForEach(visibleExamples)" in view, \
       "Brand references must disappear when every example lacks a safe URL and usable note."

link_offsets = [
    index for index in range(len(view))
    if view.startswith("Link(", index) and
       (index == 0 or not view[index - 1].isalnum())
]
assert link_offsets, "The deal workspace should expose safe external product/reference links."
for link_start in link_offsets:
    label_end = view.find(".accessibilityLabel(", link_start)
    assert label_end >= 0, "Each external link must keep an explicit VoiceOver label."
    link = view[link_start:label_end]
    assert ".frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)" in link and \
           ".contentShape(Rectangle())" in link, \
           "Product and Brand-reference links must expose full-width 44pt targets."

connection_link = view[view.index("private func connectionLink("):]
connection_link = connection_link[:connection_link.index("private func nextStep(")]
assert ".frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)" in connection_link and \
       ".contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))" in connection_link, \
       "Message and Campaign room rows must retain a 44pt rounded hit area."

print("Creator deal workspace view checks passed.")
PY

macos_sdk=$(xcrun --sdk macosx --show-sdk-path)
macos_version=$(xcrun --sdk macosx --show-sdk-version)
host_arch=$(uname -m)
"$swift_compiler" \
    -sdk "$macos_sdk" \
    -target "$host_arch-apple-macosx$macos_version" \
    -module-cache-path "$test_dir/module-cache" \
    "$policy_source" \
    "$repo_root/ios/tests/creator-deal-workspace/CreatorDealWorkspaceStatePolicyTests.swift" \
    -o "$test_dir/creator-deal-workspace-policy-tests"
"$test_dir/creator-deal-workspace-policy-tests"

"$swift_compiler" \
    -sdk "$macos_sdk" \
    -target "$host_arch-apple-macosx$macos_version" \
    -module-cache-path "$test_dir/module-cache" \
    "$host_policy_source" \
    "$repo_root/ios/tests/creator-deal-workspace/NativeDealCommunicationPolicyTests.swift" \
    -o "$test_dir/native-deal-communication-policy-tests"
"$test_dir/native-deal-communication-policy-tests"

"$swift_compiler" \
    -sdk "$macos_sdk" \
    -target "$host_arch-apple-macosx$macos_version" \
    -module-cache-path "$test_dir/module-cache" \
    "$link_policy_source" \
    "$repo_root/ios/tests/creator-deal-workspace/CreatorDealWorkspaceLinkPolicyTests.swift" \
    -o "$test_dir/creator-deal-workspace-link-policy-tests"
"$test_dir/creator-deal-workspace-link-policy-tests"

"$swift_compiler" \
    -sdk "$macos_sdk" \
    -target "$host_arch-apple-macosx$macos_version" \
    -module-cache-path "$test_dir/module-cache" \
    "$owner_policy_source" \
    "$repo_root/ios/tests/creator-deal-workspace/CreatorDealWorkspaceOwnerPolicyTests.swift" \
    -o "$test_dir/creator-deal-workspace-owner-policy-tests"
"$test_dir/creator-deal-workspace-owner-policy-tests"

"$swift_compiler" \
    -sdk "$macos_sdk" \
    -target "$host_arch-apple-macosx$macos_version" \
    -module-cache-path "$test_dir/module-cache" \
    "$snapshot_policy_source" \
    "$repo_root/ios/tests/creator-deal-workspace/CreatorDealWorkspaceExpectedSnapshotTests.swift" \
    -o "$test_dir/creator-deal-workspace-snapshot-tests"
"$test_dir/creator-deal-workspace-snapshot-tests"

python3 - "$service_source" "$view_source" <<'PY'
from pathlib import Path
import sys

service = Path(sys.argv[1]).read_text()
view = Path(sys.argv[2]).read_text()
start = service.index("static func load(\n        dealID: UUID,\n        expectedOwnerID: UUID")
end = service.index("    static func media(", start)
load = service[start:end]
assert "expectedOwnerID: UUID" in load
assert "authClient.auth.session" in load
assert "CreatorDealWorkspaceServiceOwnerPolicy.mayDispatch(" in load
assert "CosignBackend.client(accessToken: session.accessToken)" in load
assert "CreatorDealWorkspaceServiceOwnerPolicy.mayApply(" in load
assert "let rows: [CreatorDealWorkspace] = try await CosignBackend.client" not in load
assert "return try await load(dealID: dealID, expectedOwnerID: session.user.id)" in service
assert "expectedOwnerID: actorID" in view
media = service[service.index("static func media("):service.index("static func signShopImages(")]
assert "publicClient.storage.from(\"brand-public-media\")" in media
assert "requestClient.storage.from(\"campaign-shop-media\")" in media
assert "CosignBackend.client(accessToken: session.accessToken)" in media
assert "activeOwnerID: authClient.auth.currentSession?.user.id" in media
assert 'for: workspace.campaign_type == .tiktokShop ? workspace.shop_images : []' in media
assert 'return await signShopImages(photos, campaignID: campaignID' in media
assert "media(for: result, expectedOwnerID: actorID)" in view
assert 'ForEach(workspace.shop_images.sorted { $0.position < $1.position })' in view
assert 'media.shopImageURLs?[position]' in view
assert 'shopPhotoFailure(position: position)' in view and 'retryShopPhoto(position: position)' in view
assert 'for: [photo], campaignID: workspace.campaign_id, expectedOwnerID: ownerID' in view
assert 'shopPhotoRetries[position]?.id == retryID' in view
assert 'media.shopImageURLs?[position] = urls[position]' in view
print("Creator deal workspace and product photo token-pinning checks passed.")
PY

python3 - "$repo_root/ios/Cosign/Sources/CreatorDealWorkspaceView.swift" \
    "$repo_root/ios/Cosign/Sources/CreatorDealWorkspaceService.swift" \
    "$repo_root/ios/Cosign/Sources/CreatorDealsView.swift" \
    "$repo_root/ios/Cosign/Sources/BrandApplicantsView.swift" \
    "$repo_root/ios/Cosign/Sources/BrandContractsView.swift" \
    "$repo_root/ios/Cosign/Sources/BrandApplicantsService.swift" \
    "$repo_root/ios/Cosign/Sources/BrandContractsService.swift" \
    "$repo_root/ios/Cosign/Sources/PublicCampaignDetailView.swift" \
    "$repo_root/ios/Cosign/Sources/CosignBackend.swift" <<'PY'
from pathlib import Path
import sys

(workspace_path, workspace_service_path, deals_path, applicants_path,
 brand_contracts_path, applicant_service_path, contracts_service_path,
 public_detail_path, backend_path) = map(Path, sys.argv[1:])
workspace = workspace_path.read_text()
workspace_service = workspace_service_path.read_text()
deals = deals_path.read_text()
applicants = applicants_path.read_text()
brand_contracts = brand_contracts_path.read_text()
applicant_service = applicant_service_path.read_text()
contracts_service = contracts_service_path.read_text()
public_detail = public_detail_path.read_text()
backend = backend_path.read_text()

# Production mounts the agreement lifecycle only behind its dedicated opt-in.
# Payment and review controls stay in the separate Preview workflow.
workspace_case_start = workspace.index("} else if let workspace = currentWorkspace {")
workspace_case_end = workspace.index("\n                        } else if failed {\n                            stateActions", workspace_case_start)
workspace_case = workspace[workspace_case_start:workspace_case_end]
production_branch_start = workspace_case.index("if CosignBackend.isProduction {")
production_branch_end = workspace_case.index(
    "} else {\n                                dealWorkflow", production_branch_start
)
production_branch = workspace_case[production_branch_start:production_branch_end]
assert "if CosignBackend.dealAgreementsEnabled {" in production_branch
assert "agreementSection(workspace, proxy: proxy, actorID: actorID)" in production_branch
assert "dealHeader(workspace, proxy: proxy, agreementStep: nil)" in production_branch
assert "dealWorkflow(" not in production_branch
assert "DealContractLifecycleView" not in workspace_case
assert "DealPaymentStatusView" not in workspace_case
assert "DealDeliverablesView" not in workspace_case
assert "if CosignBackend.isProduction && deliverablesReady {" in workspace_case
assert "briefSection(workspace)" in workspace_case
assert "if chatReady || roomReady" in workspace_case
header_start = workspace.index("private func dealHeader(")
header_end = workspace.index("private func identity(", header_start)
header = workspace[header_start:header_end]
assert "if !CosignBackend.isProduction || agreementStep != nil {\n                    nextStepNotice" in header, \
    "Show the next-step agreement CTA in Production only when the gated lifecycle provides a valid step."

# Creator deal rows open the exact pinned deal and assert its accepted snapshot;
# workroom labels account for each independently enabled Release surface.
deal_action_start = deals.index("private func dealActionLabel(for card:")
deal_action_end = deals.index("private func dealActionAccessibilityLabel", deal_action_start)
deal_action = deals[deal_action_start:deal_action_end]
deal_action_compact = " ".join(deal_action.split())
assert 'if CosignBackend.isProduction { return CosignBackend.creatorWorkroomEnabled ? "Open workroom" : "View deal brief" }' in deal_action_compact
workroom_policy = backend[backend.index("static var creatorWorkroomEnabled: Bool"):]
for capability in (
    "dealAgreementsEnabled", "dealDeliverablesEnabled(.creator)",
    "dealCommunicationEnabled(.creatorConversation)", "dealCommunicationEnabled(.creatorRoom)",
):
    assert capability in workroom_policy, f"Creator workroom visibility is missing {capability}."
deal_row_start = deals.index("private func dealRow(_ item: DealItem)")
deal_row_end = deals.index("private func ", deal_row_start + 20)
deal_row = deals[deal_row_start:deal_row_end]
assert "CreatorDealWorkspaceView(\n                        dealID: card.deal_id," in deal_row
assert "expectedSnapshot: CreatorDealWorkspaceExpectedSnapshot(" in deal_row
for field in (
    "campaignID: card.campaign_id", "campaignVersion: card.campaign_version",
    "campaignType: card.campaign_type.rawValue", "dealOrigin: card.deal_origin.rawValue",
    "acceptedAt: card.accepted_at", "brandProfileID: card.brand_profile_id",
):
    assert field in deal_row, f"Creator deal handoff omitted pinned identity {field}."

# Brand acceptance opens the exact returned deal under the current workspace.
# The exact handoff preserves the Preview editor and gates Release editing and signed-copy tools.
assert "case acceptedDeal(dealID: UUID, workspaceID: UUID)" in applicants
assert "BrandAcceptedContractHandoffView(dealID: dealID, workspaceID: workspaceID)" in applicants
saved_deal_start = applicants.index("@MainActor private func openSavedDeal(")
saved_deal_end = applicants.index("@MainActor private func confirmAcceptance", saved_deal_start)
saved_deal = applicants[saved_deal_start:saved_deal_end]
assert "BrandApplicantsService.acceptanceReceipt(for: savedAttempt)" in saved_deal
assert "BrandApplicantsService.savedDealID(\n                    for: applicant, workspaceID: requestWorkspaceID, expectedOwnerID: actorID" in saved_deal
assert "sheetRoute = .acceptedDeal(dealID: dealID, workspaceID: requestWorkspaceID)" in saved_deal
accept_start = applicants.index("@MainActor private func sendAccept(")
accept_end = applicants.index("@MainActor private func ", accept_start + 40)
accept = applicants[accept_start:accept_end]
assert "BrandApplicantsService.accept(attempt)" in accept
assert "sheetRoute = .acceptedDeal(dealID: dealID, workspaceID: requestWorkspaceID)" in accept

handoff_start = brand_contracts.index("struct BrandAcceptedContractHandoffView: View {")
handoff_end = brand_contracts.index("struct BrandSavedSendReceipt", handoff_start)
handoff = brand_contracts[handoff_start:handoff_end]
assert "if let card = currentCard, card.isEditableDraft, agreementToolsReady" in handoff
assert "private var agreementToolsReady: Bool" in handoff
assert "!CosignBackend.isProduction || CosignBackend.dealAgreementsEnabled" in handoff
assert "BrandContractDraftEditor(" in handoff
assert "BrandContractsService.get(\n                workspaceID: requestedWorkspaceID,\n                dealID: requestedDealID,\n                expectedActorID: ownerID" in handoff
assert 'CosignBackend.isProduction\n                                 ? "This deal is saved with the accepted application."' in handoff
assert 'CosignBackend.isProduction || currentCard?.isEditableDraft == false\n                             ? "Deal status" : "Draft terms"' in handoff
status_start = handoff.index("private var statusView: some View {")
status_end = handoff.index("@MainActor private func refresh()", status_start)
status_view = handoff[status_start:status_end]
assert "BrandContractDraftEditor" not in status_view
assert "BrandSavedSendReceipt" in status_view and "if agreementToolsReady" in status_view
assert "activeHandoffOwnerID == actorID" in status_view
assert "if card.hasSignedCopy" in status_view
assert "SignedDealContractCopyView(\n                                        dealID: card.deal_id, expectedVersion: card.contract_version,\n                                        expectedOwnerID: actorID" in status_view

# Existing public-link rollout and account-owner gates remain in front of
# native public detail and private application actions.
assert "if CosignBackend.marketplaceEnabled(.publicCampaignLink)" in public_detail
assert "guard let currentCreatorID, publicLinkAccess == .creator, loadedCreatorID == currentCreatorID else { return false }" in public_detail
assert "(try? CosignBackend.client.auth.currentSession?.user.id) == currentCreatorID" in public_detail
assert "expectedCreatorID: creatorID" in public_detail
load_start = workspace_service.index("    static func load(\n        dealID: UUID,\n        expectedOwnerID: UUID")
load_end = workspace_service.index("    static func media(", load_start)
load = workspace_service[load_start:load_end]
assert "CreatorDealWorkspaceServiceOwnerPolicy.mayDispatch(" in load
assert 'rpc("get_creator_deal_workspace"' in load
assert "CreatorDealWorkspaceServiceOwnerPolicy.mayApply(" in load
assert "expectedSnapshot.map({ $0.matches(workspace) }) ?? true" in load
assert "p_deal_id: dealID" in load
assert "static func savedDealID(\n        for applicant: BrandApplicantRow, workspaceID: UUID, expectedOwnerID: UUID" in applicant_service
assert '.eq("brand_workspace_id", value: workspaceID.uuidString)' in applicant_service
assert "verifyOwner(\n            expectedActorID: expectedOwnerID" in applicant_service
assert "BrandContractCardLookupRules.accepts(\n            requestedDealID: dealID" in contracts_service
assert "p_workspace_id: workspaceID,\n                p_deal_id: dealID" in contracts_service

print("Creator marketplace read-only handoff checks passed.")
PY

python3 - "$repo_root/ios/Cosign/Sources/CreatorDealWorkspaceView.swift" \
    "$repo_root/ios/Cosign/Sources/CreatorDealsView.swift" \
    "$repo_root/ios/Cosign/Sources/BrandPrivateInboxView.swift" \
    "$repo_root/ios/Cosign/Sources/DealConversationView.swift" \
    "$repo_root/ios/Cosign/Sources/CampaignRoomView.swift" \
    "$repo_root/ios/Cosign/Sources/BrandContractsView.swift" <<'PY'
from pathlib import Path
import sys

workspace_path, creator_deals_path, brand_inbox_path, conversation_path, room_path, brand_contracts_path = map(Path, sys.argv[1:])
workspace = workspace_path.read_text()
creator_deals = creator_deals_path.read_text()
brand_inbox = brand_inbox_path.read_text()
conversation = conversation_path.read_text()
room = room_path.read_text()
brand_contracts = brand_contracts_path.read_text()

def declaration(source, marker):
    start = source.index(marker)
    opening = source.index("{", start)
    depth = 0
    for index in range(opening, len(source)):
        if source[index] == "{":
            depth += 1
        elif source[index] == "}":
            depth -= 1
            if depth == 0:
                return source[start:index + 1]
    raise AssertionError(f"Unclosed declaration: {marker}")

workspace_body = declaration(workspace, "var body: some View")
assert "if CosignBackend.isProduction {" in workspace_body
production_start = workspace_body.index("if CosignBackend.isProduction {")
production_end = workspace_body.index("} else {\n                                dealWorkflow", production_start)
production_branch = workspace_body[production_start:production_end]
assert "if CosignBackend.dealAgreementsEnabled {" in production_branch
assert "agreementSection(workspace, proxy: proxy, actorID: actorID)" in production_branch
assert "dealHeader(workspace, proxy: proxy, agreementStep: nil)" in production_branch
assert "dealWorkflow(" not in production_branch
assert "DealContractLifecycleView" not in production_branch
assert "DealPaymentStatusView" not in production_branch
assert "if DealCompletionDisputeAvailability.participantReady, let actorID," in workspace_body
assert "DealCompletionWorkspaceView.isRelevant(workspace.deal_stage)" in workspace_body
assert "dealID: workspace.deal_id, workspaceID: nil, expectedOwnerID: actorID" in workspace_body
assert '.id("completion-review")' in workspace_body
assert "DealPaymentStatusView" not in workspace_body
preview_workflow = declaration(workspace, "@ViewBuilder private func dealWorkflow(")
assert "DealPaymentStatusView(" in preview_workflow
assert "showsCompletionActions: !DealCompletionDisputeAvailability.participantReady" in preview_workflow
assert "completionPanelEnabled: DealCompletionDisputeAvailability.participantReady" in workspace
assert "if chatReady || roomReady {" in workspace_body
assert "CosignBackend.dealCommunicationEnabled(.creatorConversation)" in workspace
assert "CosignBackend.dealCommunicationEnabled(.creatorRoom)" in workspace
connection_links = declaration(workspace, "@ViewBuilder private func connectionLinks(")
assert "if chatReady {" in connection_links and "if roomReady {" in connection_links
assert "deliverablesRole: .creator" in connection_links
assert "workspaceID: nil, dealID: workspace.deal_id" in connection_links

# Creator deal rows expose only the conversation and room actions enabled for
# that role, with routes bound to the accepted deal and campaign.
creator_deal_links = declaration(creator_deals, "@ViewBuilder private func directActions(for card: CreatorDealCard)")
assert "if chatReady || roomReady {" in creator_deal_links
assert "if roomReady { campaignRoomLink(for: card) }" in creator_deal_links
assert "CosignBackend.dealCommunicationEnabled(.creatorConversation)" in creator_deals
assert "CosignBackend.dealCommunicationEnabled(.creatorRoom)" in creator_deals

# A disabled Release conversation does not instantiate its task tree. Brand
# threads also require the exact saved workspace for the routed deal.
conversation_gate = declaration(conversation, "private var releaseConversationReady:")
conversation_body = declaration(conversation, "var body: some View")
assert "case .creator: CosignBackend.dealCommunicationEnabled(.creatorConversation)" in conversation_gate
assert "case .brand: CosignBackend.dealCommunicationEnabled(.brandInbox) && contractWorkspaceID != nil" in conversation_gate
assert "case nil: false" in conversation_gate
assert conversation_body.index("if CosignBackend.isProduction && !releaseConversationReady") < \
       conversation_body.index("conversationContent")
assert "ContentUnavailableView(\"Conversation unavailable\"" in conversation_body
assert ".task(id: realtimeTaskKey)" in conversation and ".task { await watchAuthChanges() }" in conversation
assert "if !CosignBackend.isProduction, let stage" in conversation and "DealPaymentStatusView(" in conversation
assert "DealContractLifecycleView(" not in conversation
assert "if !CosignBackend.isProduction" in conversation and "DealDeliverablesView(" in conversation

# Brand and Creator rooms have separate flags and fail closed before room
# loading/realtime tasks. The Brand inbox omits rooms when its room flag is off.
room_gate = declaration(room, "private var releaseRoomReady:")
room_body = declaration(room, "var body: some View")
assert "if workspaceID != nil { return CosignBackend.dealCommunicationEnabled(.brandRoom) }" in room_gate
assert "return dealID != nil && CosignBackend.dealCommunicationEnabled(.creatorRoom)" in room_gate
assert room_body.index("if CosignBackend.isProduction && !releaseRoomReady") < room_body.index("roomContent")
assert "ContentUnavailableView(\"Campaign room unavailable\"" in room_body
assert ".task(id: realtimeTaskKey)" in room and ".task { await watchAuthChanges() }" in room
brand_room_ready = declaration(brand_inbox, "private var roomReady:")
visible_rooms = declaration(brand_inbox, "private var visibleRooms:")
assert "CosignBackend.dealCommunicationEnabled(.brandRoom)" in brand_room_ready
assert "guard roomReady else { return [] }" in visible_rooms
assert "if roomReady {" in brand_inbox and "CampaignRoomView(" in brand_inbox
brand_inbox_body = declaration(brand_inbox, "var body: some View")
assert brand_inbox_body.index(
    "if CosignBackend.isProduction && !CosignBackend.dealCommunicationEnabled(.brandInbox)"
) < brand_inbox_body.index("inboxContent")
assert ".task(id: workspaceID) { await refresh() }" in brand_inbox

# The accepted Brand handoff's Message creator CTA is gated independently from
# its contract status/draft screen and carries the authorized workspace ID.
handoff_start = brand_contracts.index("struct BrandAcceptedContractHandoffView: View")
handoff_end = brand_contracts.index("struct BrandSavedSendReceipt", handoff_start)
handoff = brand_contracts[handoff_start:handoff_end]
status = declaration(handoff, "private var statusView: some View")
assert "if CosignBackend.dealCommunicationEnabled(.brandInbox)" in status
assert "contractWorkspaceID: workspaceID" in status
assert "deliverablesRole: .brand" in status
assert "(try? CosignBackend.client.auth.currentSession?.user.id) == actorID" in status
assert "if let card = currentCard, card.isEditableDraft, agreementToolsReady" in handoff
assert "BrandContractDraftEditor(" not in status
assert "if DealCompletionDisputeAvailability.participantReady," in status
completion_mount = status[status.index("if DealCompletionDisputeAvailability.participantReady,"):]
assert "let actorID = contractAuthOwnerID, activeHandoffOwnerID == actorID" in completion_mount
assert completion_mount.count("DealCompletionWorkspaceView(") == 1
assert "stage.map(DealCompletionWorkspaceView.isRelevant) ?? true" in completion_mount
assert "dealID: dealID, workspaceID: workspaceID, expectedOwnerID: actorID" in completion_mount
assert status.index('accessibilityIdentifier("brand.accepted-handoff.retry")') < status.index(completion_mount)
assert "DealPaymentStatusView(" not in status

print("Creator/Brand communication and completion routes keep task trees scoped and Preview payment UI isolated.")
PY
