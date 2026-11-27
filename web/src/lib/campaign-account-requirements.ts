import type { CampaignDraftForm } from "./campaign-draft-form";
import type { SocialPlatform } from "./supabase/applications";

const allPlatforms: SocialPlatform[] = [
  "tiktok", "tiktok_shop", "instagram", "facebook", "youtube",
];

function normalizedRequiredPlatform(value: string): string {
  return value.trim().toLowerCase().replace(/^tiktok shop$/, "tiktok_shop");
}

export function multiAccountPlatformOptions(
  form: Pick<CampaignDraftForm, "kind" | "requiredPlatform" | "requiredTwoAccountPlatforms">,
): SocialPlatform[] {
  let allowed: SocialPlatform[];
  switch (form.kind) {
    case "tiktok_shop":
      allowed = ["tiktok_shop"];
      break;
    case "meta_ads":
      allowed = ["instagram", "facebook"];
      break;
    case "ugc": {
      const required = normalizedRequiredPlatform(form.requiredPlatform);
      allowed = allPlatforms.includes(required as SocialPlatform)
        ? [required as SocialPlatform]
        : allPlatforms;
      break;
    }
  }

  // Keep an old selection visible after the campaign platform changes so it
  // can be cleared. Hiding it leaves the form impossible to correct.
  return [...new Set([...allowed, ...form.requiredTwoAccountPlatforms])];
}

export function invalidMultiAccountPlatforms(
  form: Pick<CampaignDraftForm, "kind" | "requiredPlatform" | "requiredTwoAccountPlatforms">,
): SocialPlatform[] {
  switch (form.kind) {
    case "tiktok_shop":
      return form.requiredTwoAccountPlatforms.filter((platform) => platform !== "tiktok_shop");
    case "meta_ads":
      return form.requiredTwoAccountPlatforms.filter((platform) =>
        platform !== "instagram" && platform !== "facebook");
    case "ugc": {
      const required = normalizedRequiredPlatform(form.requiredPlatform);
      if (!required) return [];
      if (!allPlatforms.includes(required as SocialPlatform)) {
        return [...form.requiredTwoAccountPlatforms];
      }
      return form.requiredTwoAccountPlatforms.filter((platform) => platform !== required);
    }
  }
}
