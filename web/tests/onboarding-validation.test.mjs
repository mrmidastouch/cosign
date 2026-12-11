import assert from "node:assert/strict";
import test from "node:test";
import {
  isPlaceholderCreatorWorkExampleURL,
  isUsableCreatorWorkExampleURL,
  toggleCreativeSignatureTrait,
  validateBrandStep,
  validateCreatorStep,
  validateIdentity,
} from "../src/lib/onboarding-validation.ts";

const creator = {
  current_screen: "CON-ONB-005",
  avatar_path: null,
  experience: "Two years of product videos",
  campaign_types: ["ugc"],
  bio: null,
  niches: ["Beauty"],
  creative_signature: ["Warm", "Clear", "Playful"],
  work_example_urls: [
    "https://www.tiktok.com/@creator/video/one",
    "https://www.instagram.com/reel/two",
    "https://www.youtube.com/watch?v=three",
  ],
};

const brand = {
  current_screen: "BR-ONB-003",
  logo_path: "brand-public-media/profile-id/logo.png",
  work_email: "partnerships@example.com",
  website: "https://example.com",
  phone: null,
  years_in_business: 0,
  industry: "Beauty",
  about: "We make skin care products.",
  campaign_types: ["tiktok_shop"],
  partnership_goal: "Find creators for product launches.",
};

test("identity checks match the stored name and handle lengths", () => {
  assert.deepEqual(validateIdentity({ handle: "  creator  ", displayName: "  Creator Name  " }), []);
  assert.deepEqual(
    validateIdentity({ handle: " ", displayName: "x".repeat(121) }).map((issue) => issue.field),
    ["handle", "displayName"],
  );
});

test("creator review requires documented ranges and safe work links", () => {
  assert.deepEqual(validateCreatorStep(creator, "CON-ONB-005"), []);
  const invalid = {
    ...creator,
    campaign_types: ["ugc", "other"],
    niches: [],
    creative_signature: [...creator.creative_signature, "Bold", "Precise", "Extra"],
    work_example_urls: ["javascript:alert(1)", "https://example.com/two"],
  };
  assert.deepEqual(
    validateCreatorStep(invalid, "CON-ONB-005").map((issue) => issue.field),
    ["campaign_types", "niches", "creative_signature", "work_example_urls", "work_example_urls.0", "work_example_urls.1"],
  );
});

test("saved example.com draft links stay unchanged but cannot satisfy required examples", () => {
  const savedPlaceholderLinks = [
    "https://example.com/creator-qa/work-1",
    "https://example.com/creator-qa/work-2",
    "https://example.com/creator-qa/work-3",
  ];
  const savedFields = { ...creator, work_example_urls: savedPlaceholderLinks };
  const issues = validateCreatorStep(savedFields, "CON-ONB-004");
  assert.deepEqual(savedFields.work_example_urls, savedPlaceholderLinks);
  assert.deepEqual(issues.map((issue) => issue.field), [
    "work_example_urls",
    "work_example_urls.0",
    "work_example_urls.1",
    "work_example_urls.2",
  ]);
  assert.match(issues[0].message, /shareable links/);
  assert.match(issues[1].message, /example\.com is a placeholder/);
  assert.equal(isUsableCreatorWorkExampleURL(savedPlaceholderLinks[0]), false);
  assert.equal(isUsableCreatorWorkExampleURL("https://www.tiktok.com/@creator/video/one"), true);
  assert.equal(isPlaceholderCreatorWorkExampleURL("https://sub.example.com/work"), true);
  assert.equal(isPlaceholderCreatorWorkExampleURL("https://example.com.evil.test/work"), false);
  assert.equal(isPlaceholderCreatorWorkExampleURL("https://example.com./work"), true);
});

test("Creator onboarding and profile review flag equivalent work links before submission", () => {
  const work_example_urls = [
    "https://portfolio.example/work",
    "HTTPS://PORTFOLIO.EXAMPLE.:443/work",
    "https://portfolio.example/other-work",
  ];
  for (const screen of ["CON-ONB-004", "CON-ONB-005"]) {
    assert.deepEqual(validateCreatorStep({ ...creator, work_example_urls }, screen), [
      { field: "work_example_urls.1", message: "Use a different work link." },
    ]);
  }
  const distinct = [work_example_urls[0], work_example_urls[2], "https://portfolio.example:8443/work"];
  assert.deepEqual(validateCreatorStep({ ...creator, work_example_urls: distinct }, "CON-ONB-005"), []);
  assert.equal(isUsableCreatorWorkExampleURL("https://user@portfolio.example/work"), false);
});

test("a sixth Creative Signature choice stays unselected", () => {
  const five = ["Warm", "Clear", "Playful", "Bold", "Precise"];
  assert.deepEqual(toggleCreativeSignatureTrait(five, "Calm"), { values: five, limitReached: true });
  assert.deepEqual(toggleCreativeSignatureTrait(five, "Bold"), {
    values: ["Warm", "Clear", "Playful", "Precise"],
    limitReached: false,
  });
  assert.deepEqual(
    validateCreatorStep({ ...creator, creative_signature: [...five, " "] }, "CON-ONB-003")
      .map((issue) => issue.field),
    ["creative_signature"],
  );
});

test("brand review keeps required company context and permits a new business", () => {
  assert.deepEqual(validateBrandStep(brand, "BR-ONB-003"), []);
  assert.deepEqual(validateBrandStep({ ...brand, about: null }, "BR-ONB-003"), []);
  assert.deepEqual(validateBrandStep({ ...brand, about: "  " }, "BR-ONB-003"), []);
  assert.deepEqual(validateBrandStep({ ...brand, partnership_goal: null }, "BR-ONB-003"), []);
  assert.deepEqual(validateBrandStep({ ...brand, partnership_goal: "  " }, "BR-ONB-003"), []);
  const invalid = {
    ...brand,
    logo_path: null,
    work_email: "invalid",
    website: "javascript:alert(1)",
    years_in_business: -1,
    campaign_types: [],
  };
  assert.deepEqual(
    validateBrandStep(invalid, "BR-ONB-003").map((issue) => issue.field),
    ["logo_path", "work_email", "years_in_business", "website", "campaign_types"],
  );
});
