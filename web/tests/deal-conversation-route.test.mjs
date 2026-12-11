import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { test } from "node:test";

const read = (path) => readFileSync(new URL(path, import.meta.url), "utf8");
const messagesPage = read("../src/app/deals/[id]/messages/page.tsx");
const roomPage = read("../src/app/deals/[id]/room/page.tsx");
const creatorConversation = read("../src/components/deals/deal-conversation.tsx");
const brandConversation = read("../src/app/brand/inbox/[id]/page.tsx");
const workspaceCss = read("../src/components/deals/creator-deal-workspace.module.css");

test("private deal conversation identifies the Brand and campaign", () => {
  assert.match(messagesPage, /getCreatorDealWorkspace\(client, id\.toLowerCase\(\)\)/);
  assert.match(messagesPage, /heading=\{workspace\.brand_display_name\}/);
  assert.match(messagesPage, /subheading=\{workspace\.title \|\| "Private to this deal"\}/);
  assert.match(messagesPage, /if \(!workspace\) notFound\(\)/);
});

test("conversation views remount when navigation changes the deal", () => {
  assert.match(messagesPage, /<DealConversation key=\{`\$\{data\.user\.id\.toLowerCase\(\)\}:\$\{id\.toLowerCase\(\)\}`\}/);
  assert.match(brandConversation, /<DealConversation key=\{`\$\{data\.user\.id\.toLowerCase\(\)\}:\$\{selected\.id\.toLowerCase\(\)\}:\$\{id\.toLowerCase\(\)\}`\}/);
  assert.match(roomPage, /<CampaignRoomView key=\{`\$\{data\.user\.id\.toLowerCase\(\)\}:\$\{id\.toLowerCase\(\)\}`\}/);
});

test("Creator and Brand conversations provide a route to the current agreement", () => {
  assert.match(creatorConversation, /className="deal-chat__agreement" href=\{agreementHref\}/);
  assert.match(messagesPage, /const agreementHref = `\/deals\/\$\{id\.toLowerCase\(\)\}#deal-agreement`;/);
  assert.match(messagesPage, /<Link className=\{styles\.agreementLink\} href=\{agreementHref\}>/);
  assert.match(brandConversation, /agreementHref=\{`\/brand\/contracts\?workspace=/);
  assert.match(brandConversation, /&deal=\$\{encodeURIComponent\(id\.toLowerCase\(\)\)\}/);
});

test("mobile workspace keeps the brief before its workflow panels", () => {
  assert.match(workspaceCss, /@media \(max-width: 900px\) \{\s*\.workspaceGrid\s*\{[\s\S]*?grid-template-areas: "brief" "rail"/);
});
