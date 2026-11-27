import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";

const feedCss = readFileSync(new URL("../src/components/notification-feed.module.css", import.meta.url), "utf8");
const feedSource = readFileSync(new URL("../src/components/notification-feed.tsx", import.meta.url), "utf8");
const mobileRules = feedCss.match(/@media \(max-width:\s*560px\)\s*\{([\s\S]*?)\n\}/)?.[1] ?? "";

test("mobile notification heading and feed share the workspace content rail", () => {
  assert.match(feedSource, /<header className="notification-feed__header">\s*\{usesWorkspaceShell \? <div className="notification-feed__header-inner">/);
  assert.match(mobileRules, /\.theme:global\(\.notification-feed--workspace\) :global\(\.notification-feed__header-inner\)\s*\{[^}]*padding:\s*23px 18px 16px;/s);
  assert.match(mobileRules, /\.theme:global\(\.notification-feed--workspace\) :global\(\.notification-feed__main\)\s*\{[^}]*padding:\s*0 18px 82px;/s);
  assert.match(feedCss,
    /\.theme :global\(\.notification-feed__header-inner\)\s*\{[^}]*grid-template-columns:\s*minmax\(0, 1fr\) 44px;[^}]*width:\s*min\(100%, 940px\);[^}]*padding:\s*14px clamp\(18px, 4vw, 36px\);/s);
  assert.match(feedCss,
    /\.theme :global\(\.notification-feed__header-inner > a:first-child\)\s*\{[^}]*grid-column:\s*2;/s);
  assert.match(feedCss,
    /\.theme :global\(\.notification-feed__header-inner > \[data-workspace-page-heading\]\)\s*\{[^}]*grid-column:\s*1;[^}]*width:\s*100%;/s);
  assert.match(mobileRules,
    /\.theme :global\(\.notification-feed__main\)\s*\{[^}]*padding:\s*20px 18px 82px;/s);
});

test("read and unread notifications share one card surface with wrapping copy", () => {
  assert.match(feedCss, /\.theme :global\(\.notification-feed__item\)\s*\{[^}]*grid-template-columns:\s*minmax\(0, 1fr\) auto;[^}]*background:\s*var\(--feed-surface\)/s);
  assert.match(feedCss, /\.theme :global\(\.notification-feed__item\.has-unread\)\s*\{[^}]*background:\s*color-mix\(/s);
  assert.match(feedCss, /\.theme :global\(\.notification-feed__row\)\s*\{[^}]*border:\s*0;[^}]*background:\s*transparent/s);
  assert.match(feedCss, /\.theme :global\(\.notification-feed__body\)\s*\{[^}]*overflow-wrap:\s*anywhere/s);
  assert.match(feedSource, /<span className="notification-feed__body">[\s\S]*?<time dateTime=\{row\.created_at\}>[\s\S]*?<\/time>\s*<\/span>/);
  assert.match(mobileRules, /\.theme :global\(\.notification-feed__item\)\s*\{[^}]*grid-template-columns:\s*minmax\(0, 1fr\);/s);
});
