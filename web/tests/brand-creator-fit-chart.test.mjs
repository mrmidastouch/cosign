import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";
import ts from "typescript";

const component = readFileSync(new URL(
  "../src/components/brand/brand-creator-discovery.tsx", import.meta.url,
), "utf8");
const styles = readFileSync(new URL(
  "../src/components/brand/brand-creator-discovery.module.css", import.meta.url,
), "utf8");

function loadFitModel() {
  const sourceFile = ts.createSourceFile(
    "brand-creator-discovery.tsx", component, ts.ScriptTarget.Latest, true, ts.ScriptKind.TSX,
  );
  const names = new Set([
    "experienceStopWords", "normalizedWords", "uniqueValues", "calculateCreatorFit",
    "hasFitTextCriteria", "fitAccessibleLabel",
  ]);
  const statements = sourceFile.statements.filter((statement) => {
    if (ts.isFunctionDeclaration(statement)) return names.has(statement.name?.text);
    if (!ts.isVariableStatement(statement)) return false;
    return statement.declarationList.declarations.some((declaration) =>
      ts.isIdentifier(declaration.name) && names.has(declaration.name.text));
  });
  const selected = statements.map((statement) => statement.getText(sourceFile)).join("\n");
  const javascript = ts.transpileModule(
    `${selected}\nmodule.exports = { calculateCreatorFit, hasFitTextCriteria, fitAccessibleLabel };`,
    { compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2022 } },
  ).outputText;
  const result = { exports: {} };
  new Function("module", "exports", javascript)(result, result.exports);
  return result.exports;
}

const fit = loadFitModel();

function campaign({ kind = "ugc", ...version } = {}) {
  return {
    campaign: { kind },
    version: {
      title: "",
      brief: "",
      requirements: "",
      deliverables_summary: "",
      account_requirements: "",
      ...version,
    },
  };
}

function creator(overrides = {}) {
  return {
    creator_campaign_types: [],
    creator_niches: [],
    creator_experience: "",
    ...overrides,
  };
}

test("fit points use the existing weighted profile and published-brief fields", () => {
  const score = fit.calculateCreatorFit(campaign({
    title: "Beauty & Home launch",
    brief: "Looking for beauty and home creators with skincare tutorials",
  }), creator({
    creator_campaign_types: ["ugc"],
    creator_niches: ["Beauty", "Home", "Wellness"],
    creator_experience: "I create skincare tutorials and wellness reviews for brands",
  }));

  assert.equal(score.campaignTypeMatches, true);
  assert.equal(score.nichePoints, 23);
  assert.equal(score.experiencePoints, 5);
  assert.equal(score.total, 78);
  const label = fit.fitAccessibleLabel(score, fit.hasFitTextCriteria(campaign({
    brief: "Looking for beauty and home creators with skincare tutorials",
  })));
  assert.match(label, /Estimated Creator fit from saved profile fields and the published campaign:/);
  assert.match(label, /78 of 100 points/);
  assert.match(label, /profile-to-campaign estimate, not a verified performance measure/);
  assert.match(label, /2 of 3 saved niches/);
  assert.match(label, /2 of 6 experience terms/);
  assert.doesNotMatch(fit.fitAccessibleLabel(score), /percent|%/i);
});

test("missing profile inputs make the estimate unavailable instead of showing a false zero", () => {
  const missingProfile = fit.calculateCreatorFit(campaign({
    brief: "Seeking beauty creators",
  }), creator());

  assert.equal(missingProfile.total, null);
  assert.deepEqual(missingProfile.missingInputs, [
    "Creator campaign formats", "Creator niches", "matchable Creator experience",
  ]);
  const label = fit.fitAccessibleLabel(missingProfile);
  assert.match(label, /Fit estimate unavailable/);
  assert.match(label, /Creator campaign formats, Creator niches, matchable Creator experience/);
  assert.match(label, /no campaign formats saved, 0 of 50 points/);
  assert.match(label, /no saved niches, 0 of 35 points/);
  assert.match(label, /no experience saved, 0 of 15 points/);

  const missingBrief = fit.calculateCreatorFit(campaign({
    title: "Beauty campaign",
  }), creator({
    creator_campaign_types: ["ugc"],
    creator_niches: ["Beauty"],
    creator_experience: "Beauty creator with product reviews",
  }));
  assert.equal(missingBrief.total, null);
  assert.deepEqual(missingBrief.missingInputs, ["published brief criteria"]);
  assert.equal(fit.hasFitTextCriteria(campaign({ title: "Beauty brief" })), false);
  assert.equal(fit.hasFitTextCriteria(campaign({ brief: "A real brief" })), true);
});

test("unavailable fit scores do not turn absent inputs into chart totals", () => {
  const score = fit.calculateCreatorFit(campaign({ title: "Beauty brief" }), creator());

  assert.equal(score.total, null);
  assert.equal(score.campaignTypeAvailable, false);
  assert.equal(score.experienceAvailable, false);
  const label = fit.fitAccessibleLabel(score, fit.hasFitTextCriteria(campaign({ title: "Beauty brief" })));
  assert.match(label, /campaign has no text criteria/);
});

test("fit chart is identified as an estimate from saved fields, never verified performance", () => {
  assert.match(component, /aria-haspopup="dialog"/);
  assert.match(component, /id="brand-creator-fit-method">\s*The estimate compares saved profile details with the published brief/);
  assert.match(component, /The total is unavailable if required details are missing\. This estimate does not measure performance/);
  assert.match(component, /Estimated profile-to-campaign fit/);
  assert.match(component, /Fit estimate unavailable\. Missing/);
  assert.match(component, /Campaign type contributes up to 50 points, niche overlap 35, and relevant experience 15/);
  assert.match(component, /No campaign formats saved on profile/);
  assert.match(component, /No niches saved on profile/);
  assert.match(component, /No experience saved on profile/);
  assert.match(component, /Saved experience has no searchable terms/);
  assert.match(component, /maximum of 50 points|maximum of 50/);
  assert.doesNotMatch(component, /four or more letters|reach or engagement data/i);
  assert.doesNotMatch(fit.fitAccessibleLabel(fit.calculateCreatorFit(campaign(), creator())), /\bpercent\b|%/i);
});

test("the fit visualization maps weighted dimensions onto an accessible CSS circle", () => {
  const chart = component.slice(component.indexOf("function CreatorFitChart"), component.indexOf("const categories"));
  assert.match(chart, /weight: 50/);
  assert.match(chart, /weight: 35/);
  assert.match(chart, /weight: 15/);
  assert.match(chart, /segment\.points \* 3\.6/);
  assert.match(chart, /conic-gradient\(from -90deg/);
  assert.match(chart, /style=\{\{ background: ringBackground \}\}/);
  assert.match(chart, /color: "var\(--creator-fit-type\)"/);
  assert.match(chart, /color: "var\(--creator-fit-niche\)"/);
  assert.match(chart, /color: "var\(--creator-fit-experience\)"/);
  assert.doesNotMatch(chart, /<svg/);
  assert.match(chart, /role=\{decorative \? undefined : "img"\}/);
  assert.match(chart, /aria-label=\{decorative \? undefined : label\}/);
  assert.match(chart, /aria-hidden=\{decorative \|\| undefined\}/);
  assert.match(chart, /<ol className="brand-creators__fit-evidence" aria-label="Creator fit score breakdown">/);
  assert.match(styles, /--creator-fit-track:/);
  assert.match(styles, /brand-creators__fit-ring-center/);
  assert.match(styles, /brand-creators__fit-large\) \{[\s\S]*?grid-template-columns: 132px minmax\(0, 1fr\)/);
  assert.match(styles, /@media \(max-width: 560px\)[\s\S]*?brand-creators__fit-large\) \{ grid-template-columns: 104px minmax\(0, 1fr\)/);
  assert.match(styles, /@media \(max-width: 560px\)[\s\S]*?fit-large \.brand-creators__fit-ring\) \{ width: 104px; \}/);
  assert.match(styles, /@media \(max-width: 380px\)[\s\S]*?brand-creators__fit-dialog-heading\) \{ align-items: flex-start; flex-direction: column; \}/);
  assert.match(styles, /@media \(max-width: 380px\)[\s\S]*?brand-creators__fit-large \.brand-creators__fit-ring\) \{ width: 92px; \}/);
});
