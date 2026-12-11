import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";

const globals = readFileSync(new URL("../src/app/globals.css", import.meta.url), "utf8");
const shell = readFileSync(new URL("../src/components/public-shell.tsx", import.meta.url), "utf8");
const homePage = readFileSync(new URL("../src/app/page.tsx", import.meta.url), "utf8");
const home = readFileSync(new URL("../src/app/home.module.css", import.meta.url), "utf8");
const publicPages = readFileSync(new URL("../src/app/public-pages.module.css", import.meta.url), "utf8");
const workflow = readFileSync(new URL("../src/components/home-workflow-section.module.css", import.meta.url), "utf8");
const previews = readFileSync(new URL("../src/components/public-site-previews.tsx", import.meta.url), "utf8");
const workspacePreview = readFileSync(new URL("../src/components/home-workspace-preview.tsx", import.meta.url), "utf8");
const board = readFileSync(new URL("../src/components/board/creator-board.module.css", import.meta.url), "utf8");

test("marketing pages keep their dark palette and the public directory has its own desktop surface", () => {
  assert.match(globals, /--cosign-public-canvas:\s*#13111a;/);
  assert.match(globals, /body:has\(\.site-header--public\):not\(:has\(\.account-access-shell\)\)\s*\{\s*color-scheme:\s*dark;/);
  assert.match(publicPages, /\.site\s*\{[^}]*background:\s*var\(--cosign-public-background\);[^}]*color-scheme:\s*dark/s);
  assert.match(home, /\.site\s*\{[^}]*background:\s*#13111a;[^}]*color-scheme:\s*dark/s);
  assert.match(publicPages, /\.site\s+:global\(\.page-hero\)\s*\{[^}]*background:\s*transparent/s);
  assert.match(board, /@media \(min-width: 901px\)[\s\S]*?\.board\.publicDirectory:global\(\.role-desk--creator\.role-desk--dark\)\s*\{[^}]*--surface:\s*#f8f6fc/s);
});

test("the shared header uses the optically aligned wordmark as a centered image", () => {
  assert.match(shell, /src="\/cosign-wordmark-aligned\.png"/,
    "the header uses the web wordmark asset whose N mark is optically lowered");
  assert.match(shell, /className="wordmark"/);
  assert.match(globals, /\.wordmark-link\s*\{[^}]*display:\s*inline-flex;[^}]*align-items:\s*center;/,
    "the wordmark stays centered in the shared header row");
  assert.match(globals, /img\[src="\/cosign-wordmark-aligned\.png"\]\s*\{\s*display:\s*block;\s*height:\s*auto;/,
    "the transparent PNG has no inline-image baseline gap");
});

test("public header keeps navigation usable at narrow widths", () => {
  assert.match(globals, /\.site-header--public\s*\{[^}]*grid-template-columns:\s*minmax\(0,\s*max-content\)\s+minmax\(0,\s*1fr\);/s,
    "the desktop header gives the navigation only the space that remains after the wordmark");
  assert.match(globals, /\.site-header--public \.site-nav\s*\{[^}]*width:\s*100%;[^}]*flex-wrap:\s*wrap;/s,
    "the desktop navigation wraps inside its grid track instead of clipping past the viewport");
  assert.match(globals, /@media \(max-width: 900px\)\s*\{\s*body:has\(\.site-header--public\):not\(:has\(\.account-access-shell\)\) \.site-header--public\s*\{[^}]*flex-direction:\s*column;/,
    "the shared public header stacks navigation below the wordmark on mobile");
  assert.match(globals, /@media \(max-width: 480px\)\s*\{[\s\S]*?body:has\(\.site-header\) \.site-header \.site-nav\s*\{[^}]*display:\s*grid;[^}]*grid-template-columns:\s*repeat\(3,\s*max-content\);/,
    "navigation links and account actions have separate rows on small screens");
  assert.match(globals, /\.site-nav a, \.site-footer nav a\s*\{[^}]*min-width:\s*44px;[^}]*min-height:\s*44px;/,
    "public navigation retains 44px interaction targets");
});

test("public footer has its own navigation and avoids duplicating the main destinations", () => {
  const footer = shell.slice(shell.indexOf("export function SiteFooter()"), shell.indexOf("export async function PublicPrimaryAction"));
  assert.match(footer, /<nav aria-label="Footer navigation">/);
  const destinations = [...footer.matchAll(/<Link href="([^"]+)"/g)].map((match) => match[1]);
  assert.deepEqual(destinations, ["/privacy", "/terms", "/community-guidelines", "/support"]);
});

test("public primary actions keep dark readable labels on a pale accent", () => {
  assert.match(globals, /body:has\(\.site-header--public\):not\(:has\(\.account-access-shell\)\) \.primary-link\s*\{[^}]*border-radius:\s*8px;[^}]*background:\s*var\(--cosign-public-accent\);[^}]*color:\s*#13111a;/s);
  assert.match(home, /\.heroActions :global\(\.primary-link\)\s*\{[^}]*border-radius:\s*7px;[^}]*background:\s*#cbb8ff;[^}]*color:\s*#13111a;/s);
  assert.match(publicPages, /\.site :global\(\.hero-actions \.primary-link\)\s*\{[^}]*border-radius:\s*7px;[^}]*background:\s*var\(--cosign-public-accent\);[^}]*color:\s*#13111a;/s);
});

test("marketing previews describe imagery and label the illustrative workflow", () => {
  for (const [asset, description] of [
    ["creator-ugc-hero.webp", /creator filming/],
    ["brand-campaign-shoot-hero.webp", /campaign set/],
  ]) {
    const image = [...previews.matchAll(/src="([^"]+)"\s+alt="([^"]+)"/g)]
      .find((match) => match[1].endsWith(`/${asset}`));
    assert.ok(image, `missing preview asset ${asset}`);
    assert.match(image[2], description);
  }
  assert.match(homePage, /<HomeWorkspacePreview \/>/);
  assert.match(workspacePreview, /alt="An angled presentation of a Cosign skincare campaign workspace/);
  assert.match(workspacePreview, /campaign-workspace-presentation-v3\.png/);
  assert.doesNotMatch(previews + workspacePreview, /home-campaign-workspace-angled\.webp/);
});

test("Creator and Brand content bands use a shared light surface and one-column phone layout", () => {
  assert.match(publicPages, /\.contentBand\s*\{[^}]*background:\s*#f8f6fc;[^}]*color:\s*#171422/s);
  assert.match(publicPages, /@media \(max-width: 900px\)[\s\S]*?\.brandPage \.contentRail\s*\{[^}]*grid-template-columns:\s*minmax\(0, 1fr\)/s);
  assert.match(publicPages, /\.contentRail\s*\{[^}]*width:\s*min\(var\(--cosign-public-rail-width\),/s);
});

test("desktop published campaign cards keep their details and action on one surface", () => {
  assert.match(board,
    /@media \(min-width: 901px\)[\s\S]*?\.publicDirectory :global\(\.creator-board__card\)\.campaign\s*\{[^}]*background:\s*#ffffff/s,
    "the published brief card has one light surface");
  assert.match(board,
    /@media \(min-width: 901px\)[\s\S]*?\.publicDirectory \.campaignDetails\s*\{[^}]*background:\s*transparent;[^}]*color:\s*#171422;[^}]*border-left:\s*1px solid #e6e0f2/s,
    "the compensation and action rail shares the card surface and uses a quiet divider");
  assert.match(board,
    /\.publicDirectory \.termsList li strong\s*\{[^}]*color:\s*#4f3cc9;[^}]*font-size:\s*22px/,
    "compensation remains prominent with the workspace accent");
  assert.match(board,
    /@media \(max-width: 560px\)[\s\S]*?\.campaignDetails \{ grid-template-columns: minmax\(0, 1fr\); align-items: start;/,
    "the current mobile card structure remains unchanged");
});

test("marketing hero titles, preview rails, and workflow steps fit narrower screens", () => {
  assert.match(homePage, /<h1 className=\{styles\.heroTitle\}/);
  assert.match(home, /\.heroInner\s*\{[^}]*width:\s*min\(var\(--cosign-public-rail-width\),/s);
  assert.match(home, /@media \(max-width: 720px\)[\s\S]*?\.heroInner,\s*\.howSite \.heroInner\s*\{\s*min-height:\s*0;/s);
  assert.match(home, /\.heroTitle\s*\{[^}]*font-size:\s*clamp\(46px, 4\.3vw, 62px\)/s);
  assert.match(home, /\.heroTitle\s*\{[^}]*font-size:\s*clamp\(39px, 10vw, 50px\)/s);
  assert.match(publicPages, /\.intro\s*\{[^}]*grid-template-columns:\s*repeat\(12, minmax\(0, 1fr\)\);/s);
  assert.match(publicPages, /@media \(max-width: 900px\)[\s\S]*?\.intro\s*\{[^}]*grid-template-columns:\s*minmax\(0, 1fr\)/s);
  assert.match(publicPages, /\.site :global\(\.page-hero h1\)\s*\{[^}]*overflow-wrap:\s*anywhere;/s);
  assert.match(workflow, /\.step\s*\{[^}]*min-width:\s*0;/s);
});
