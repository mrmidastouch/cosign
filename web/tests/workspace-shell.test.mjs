import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";

const header = readFileSync(new URL("../src/components/desks/role-workspace-header.tsx", import.meta.url), "utf8");
const views = readFileSync(new URL("../src/components/desks/desk-views.tsx", import.meta.url), "utf8");
const navigation = readFileSync(new URL("../src/components/desks/desk-navigation.tsx", import.meta.url), "utf8");
const styles = readFileSync(new URL("../src/app/globals.css", import.meta.url), "utf8");
const creatorDeskStyles = readFileSync(new URL("../src/components/desks/creator-desk-home.module.css", import.meta.url), "utf8");
const creatorDeskTitle = readFileSync(new URL("../src/components/desks/creator-desk-title.tsx", import.meta.url), "utf8");
const brandDeskStyles = readFileSync(new URL("../src/components/desks/brand-desk.module.css", import.meta.url), "utf8");

test("Creator and Brand desks share one aligned profile and notification header", () => {
  assert.match(views, /<RoleWorkspaceHeader role="creator"[\s\S]*?notifications=\{ready\.notifications \?/);
  assert.match(views, /<RoleWorkspaceHeader role="brand"[\s\S]*?notifications=\{ready\.notifications \?/);
  assert.match(header, /<div className="role-desk__header-actions">[\s\S]*?role-desk__profile-action[\s\S]*?notifications\.href/);
  assert.match(header, /notifications\.loadFailed[\s\S]*?Notifications unavailable/);
  assert.match(styles, /\.role-desk__header--workspace\s*\{[^}]*display:\s*grid;[^}]*grid-template-columns:\s*max-content minmax\(0, 1fr\) auto/s);
  assert.match(styles, /\.role-desk__header-actions\s*\{[^}]*align-items:\s*center;[^}]*justify-content:\s*flex-end;[^}]*gap:\s*8px/s);
  assert.match(header, /aria-label=\{profileLabel\}/);
  assert.match(styles, /@media \(max-width: 360px\)[\s\S]*?role-desk__header--workspace \.role-desk__profile-action:not\(\.role-desk__profile-action--text\)\s*\{[^}]*min-width:\s*44px/);
  assert.match(styles, /\.role-desk__profile-action, \.profile-editor__back\s*\{[^}]*min-height:\s*44px/);
});

test("Creator and Brand desks keep a top-level title at their dashboard scale", () => {
  assert.match(views, /creatorDeskStyles\.welcome\} role-desk__page-heading/);
  assert.match(views, /<CreatorDeskTitle\/>\s*\{profileLoadFailed &&/);
  assert.match(creatorDeskTitle, /<h1>Desk<\/h1>/);
  assert.match(views, /<div className=\{brandDeskStyles\.intro\}>\s*<div>\s*<h1>\{brandName\}<\/h1>/);
  assert.match(creatorDeskStyles, /\.welcome\s*\{[^}]*--workspace-page-title-size:\s*clamp\(30px, 3\.2vw, 36px\)/s);
  assert.match(creatorDeskStyles, /:global\(\.role-desk__page-heading\) :global\(h1\)\s*\{[^}]*font-size:\s*var\(--workspace-page-title-size\)/s);
  assert.match(brandDeskStyles, /\.intro h1\s*\{[^}]*font-size:\s*clamp\(32px, 4vw, 44px\)/s);
});

test("workspace navigation exposes the current page and eases selection changes", () => {
  assert.match(navigation, /aria-current=\{isCurrent \? "page" : undefined\}/);
  assert.match(styles, /\.role-desk--creator \.desk-nav__item,\s*\.role-desk--brand \.desk-nav__item\s*\{[^}]*transition:[^;]*box-shadow 170ms ease/s);
  assert.match(styles, /@media \(prefers-reduced-motion: reduce\)\s*\{[\s\S]*?\.role-desk--creator \*,\s*\.role-desk--brand \* \{[^}]*transition-duration:\s*\.01ms/s);
});
