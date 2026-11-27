import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";

const deals = readFileSync(new URL("../src/components/deals/creator-deals.tsx", import.meta.url), "utf8");

test("a saved Brand offer opens its owner-checked, version-pinned published brief", () => {
  assert.match(deals, /getCreatorDealWorkspace\(client, deal\.deal_id\)/);
  assert.match(deals, /workspace\.deal_id\.toLowerCase\(\) === deal\.deal_id\.toLowerCase\(\)/);
  assert.match(deals, /workspace\.campaign_id\.toLowerCase\(\) === deal\.campaign_id\.toLowerCase\(\)/);
  assert.match(deals, /workspace\.campaign_version === deal\.campaign_version/);
  assert.match(deals, /workspace\.deal_origin === "brand_outreach"/);
  assert.match(deals, /workspace\.brand_profile_id\.toLowerCase\(\) === deal\.brand_profile_id\.toLowerCase\(\)/);
  assert.match(deals, /getCreatorDealWorkspaceMedia\(client, workspace\)/);
  assert.match(deals, /<summary>\{response === "pending" \? "Review campaign brief" : "View campaign brief"\}<\/summary>/);
  for (const field of ["brief", "deliverables_summary", "deliverable_items", "requirements",
    "rights_summary", "account_requirements", "required_two_account_platforms", "due_at", "examples"]) {
    assert.match(deals, new RegExp(`workspace\\.${field}`));
  }
});

test("offer responses use the existing server RPC and confirmed acceptance opens the deal workspace", () => {
  assert.match(deals, /respondToCreatorOutreachOffer\(ownerClient, attempt\)/);
  assert.match(deals, /if \(result\.creatorResponse === "accepted" && workspaceReady\) \{\s*router\.push\(`\/deals\/\$\{dealId\}`\);\s*\}/);
  assert.match(deals, /result\.creatorResponse === "declined" \|\| result\.creatorResponse === "expired"/);
  assert.match(deals, /aria-busy=\{responseBusyFor === deal\.deal_id\.toLowerCase\(\)\}/);
});
