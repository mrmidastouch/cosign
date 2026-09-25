import assert from "node:assert/strict";
import test from "node:test";
import {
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
    "https://example.com/one",
    "https://example.com/two",
    "https://example.com/three",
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
    ["campaign_types", "niches", "creative_signature", "work_example_urls", "work_example_urls.0"],
  );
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
