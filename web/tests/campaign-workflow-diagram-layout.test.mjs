import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import { test } from "node:test";

const read = (path) => readFile(new URL(path, import.meta.url), "utf8");
const [diagram, css, home, how, creators, brands, homeWorkflow] = await Promise.all([
  read("../src/components/campaign-workflow-diagram.tsx"),
  read("../src/components/campaign-workflow-diagram.module.css"),
  read("../src/app/page.tsx"),
  read("../src/app/how-it-works/page.tsx"),
  read("../src/app/creators/page.tsx"),
  read("../src/app/brands/page.tsx"),
  read("../src/components/home-workflow-section.tsx"),
]);

test("workflow content uses aligned, semantic numbered stages and clear branch labels", () => {
  assert.match(diagram, /<ol className=\{styles\.stageList\} aria-label="Campaign stages">/);
  assert.match(diagram, /<li className=\{styles\.stage\} key=\{stage\.title\}>/);
  assert.match(diagram, /className=\{styles\.stageIndex\}/);
  assert.match(diagram, /className=\{styles\.stageTitle\}/);
  assert.match(diagram, /className=\{styles\.stageDescription\}/);
  assert.match(diagram, /className=\{styles\.routeBranches\} aria-label="Selection routes"/);
  for (const title of ["Review the campaign", "Choose a route", "Apply to the campaign", "Confirm the terms", "Submit your work", "Set the campaign scope", "Review the work"]) {
    assert.ok(diagram.includes(title), `missing stage title: ${title}`);
  }
  for (const branch of ["Creator applies", "Brand invites", "Review applications", "Invite a Creator"]) {
    assert.ok(diagram.includes(branch), `missing route: ${branch}`);
  }
  assert.doesNotMatch(diagram, /next\/image|<picture|desktopImage|mobileImage|<svg/);
});

test("workflow stages use a restrained editorial list with shared number and title alignment", () => {
  assert.match(css, /\.stageList\s*\{[^}]*border-top:\s*1px solid var\(--workflow-line\)/s);
  assert.match(css, /\.stage\s*\{[^}]*grid-template-columns:\s*32px minmax\(0, 1fr\)/s);
  assert.match(css, /\.stageIndex\s*\{[^}]*grid-column:\s*1;[^}]*grid-row:\s*1 \/ span 3/s);
  assert.match(css, /\.stageTitle\s*\{[^}]*grid-column:\s*2;[^}]*grid-row:\s*1/s);
  assert.match(css, /\.stageDescription\s*\{[^}]*grid-column:\s*2;[^}]*grid-row:\s*2/s);
  assert.doesNotMatch(css, /\.stageIndex\s*\{[^}]*border-radius:\s*50%/s);
  assert.doesNotMatch(css, /\.stageList::before/);
});

test("public campaign steps and example terms remain available as semantic text", () => {
  assert.match(home, /<HomeWorkflowSection \/>/);
  assert.match(homeWorkflow, /<ol className=\{styles\.steps\}>[\s\S]*?<h3>\{step\.title\}<\/h3>/);
  assert.match(homeWorkflow, /aria-hidden="true">\s*<Image src=\{step\.icon\} alt=""/);
  assert.match(how, /<ol className=\{styles\.stageList\}>[\s\S]*?aria-hidden="true">\{stage\.number\}[\s\S]*?<h3>\{stage\.title\}<\/h3>/);
  assert.match(brands, /<ol className=\{styles\.roleSteps\}>[\s\S]*?<h3>\{step\.title\}<\/h3>/);
  assert.match(creators, /<dl[^>]+>\s*<div><dt>Deliverables<\/dt><dd>[^<]+<\/dd><\/div>\s*<div><dt>Compensation<\/dt><dd>[^<]+<\/dd>/);
});
