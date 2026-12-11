import assert from "node:assert/strict";
import test from "node:test";
import { readFileSync } from "node:fs";

const read = (path) => readFileSync(new URL(path, import.meta.url), "utf8");
const config = read("../../supabase/config.toml");

const templates = [
  {
    name: "confirmation",
    subject: "Confirm your Cosign email",
    contentPath: "./supabase/templates/confirmation.html",
    file: "../../supabase/templates/confirmation.html",
    action: "Confirm email",
    purpose: /Confirm your email/,
  },
  {
    name: "recovery",
    subject: "Reset your Cosign password",
    contentPath: "./supabase/templates/recovery.html",
    file: "../../supabase/templates/recovery.html",
    action: "Reset password",
    purpose: /Reset your password/,
  },
];

test("local Supabase Auth uses the branded confirmation and recovery templates", () => {
  for (const template of templates) {
    const section = `[auth.email.template.${template.name}]`;
    const sectionStart = config.indexOf(section);
    assert.notEqual(sectionStart, -1, `${section} is configured`);
    const nextSection = config.indexOf("\n[", sectionStart + section.length);
    const block = config.slice(sectionStart, nextSection === -1 ? undefined : nextSection);
    assert.match(block, new RegExp(`subject = "${template.subject}"`));
    assert.match(block, new RegExp(`content_path = "${template.contentPath.replaceAll(".", "\\.")}"`));

    const html = read(template.file);
    assert.match(html, /<!doctype html>/i);
    assert.match(html, /<html lang="en">/);
    assert.match(html, /<meta name="viewport"/);
    assert.match(html, template.purpose);
    assert.match(html.replace(/<[^>]*>/g, " "), new RegExp(template.action));
    assert.match(html, /href="\{\{ \.ConfirmationURL \}\}"/);
    assert.match(html, /cosign/);
    assert.match(html, /class="email-shell"/);
    assert.match(html, /width:100%;max-width:520px/);
    assert.match(html, /@media only screen and \(max-width: 600px\)/);
    assert.match(html, /<body[^>]+background:#f7f5fb/);
    assert.match(html, /bgcolor="#7651f5"[^>]+background:#7651f5/);
    assert.match(html, /role="presentation"/);
    assert.match(html, /display:none;max-height:0/);
    assert.doesNotMatch(html, /Welcome to Cosign|A fresh start|One quick step|Brand workspace/);
    assert.doesNotMatch(html, /(?:localhost|127\.0\.0\.1|https?:\/\/[^\s"']*supabase\.co)/i);
  }
});
