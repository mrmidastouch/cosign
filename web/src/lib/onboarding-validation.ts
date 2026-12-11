import type {
  BrandDraftFields,
  CreatorDraftFields,
} from "./supabase/onboarding-drafts";

export type ValidationIssue = { field: string; message: string };
export type IdentityInput = { handle: string; displayName: string };

export class OnboardingValidationError extends Error {
  readonly issues: ValidationIssue[];

  constructor(issues: ValidationIssue[]) {
    super("Check the highlighted onboarding fields.");
    this.name = "OnboardingValidationError";
    this.issues = issues;
  }
}

// These checks help forms preserve and explain user input. Database constraints,
// authenticated RPCs, and server-side completion rules remain authoritative.
export function validateIdentity(input: IdentityInput): ValidationIssue[] {
  const issues: ValidationIssue[] = [];
  const handleLength = [...input.handle.trim()].length;
  const nameLength = [...input.displayName.trim()].length;

  if (handleLength < 1 || handleLength > 80) {
    issues.push({ field: "handle", message: "Enter a handle of 1–80 characters." });
  }
  if (nameLength < 1 || nameLength > 120) {
    issues.push({ field: "displayName", message: "Enter a name of 1–120 characters." });
  }
  return issues;
}

function requireText(value: string | null, field: string, label: string): ValidationIssue[] {
  return value?.trim() ? [] : [{ field, message: `Enter ${label}.` }];
}

function validateCampaignTypes(types: string[]): ValidationIssue[] {
  if (types.length === 0) {
    return [{ field: "campaign_types", message: "Choose at least one campaign type." }];
  }
  const allowed = new Set(["tiktok_shop", "ugc", "meta_ads"]);
  return types.every((type) => allowed.has(type)) && new Set(types).size === types.length
    ? []
    : [{ field: "campaign_types", message: "Choose from TikTok Shop, UGC, and Meta Ads." }];
}

function validateCount(
  values: string[],
  field: string,
  label: string,
  minimum: number,
  maximum: number,
): ValidationIssue[] {
  const count = values.filter((value) => value.trim()).length;
  if (count < minimum || count > maximum || values.length > maximum) {
    return [{ field, message: `Choose ${minimum}–${maximum} ${label}.` }];
  }
  return [];
}

function isPlaceholderWorkHost(host: string): boolean {
  const normalized = host.toLowerCase().replace(/\.$/, "");
  return normalized === "example.com" || normalized.endsWith(".example.com");
}

export function isPlaceholderCreatorWorkExampleURL(value: string): boolean {
  try { return isPlaceholderWorkHost(new URL(value).hostname); }
  catch { return false; }
}

function creatorWorkExampleIdentity(value: string): string | null {
  const url = value.trim();
  if (url.length < 10 || url.length > 2048) return null;
  const parts = /^(https?):\/\/([a-z0-9][a-z0-9.-]*)(?::([0-9]{1,5}))?(\/\S*)?$/i.exec(url);
  if (!parts) return null;
  try {
    if (isPlaceholderWorkHost(new URL(url).hostname)) return null;
  } catch {
    return null;
  }
  // Match the database's equivalence rules without rewriting the saved URL.
  const scheme = parts[1].toLowerCase();
  const host = parts[2].toLowerCase().replace(/\.$/, "");
  const port = parts[3];
  const defaultPort = scheme === "https" ? 443 : 80;
  return `${scheme}://${host}${port && Number(port) !== defaultPort ? `:${port}` : ""}${parts[4] ?? "/"}`;
}

export function isUsableCreatorWorkExampleURL(value: string): boolean {
  return creatorWorkExampleIdentity(value) !== null;
}

export function validateCreatorStep(
  fields: CreatorDraftFields,
  screen: CreatorDraftFields["current_screen"],
): ValidationIssue[] {
  switch (screen) {
    case "CON-ONB-001":
      return []; // Identity is validated before the role-specific draft exists.
    case "CON-ONB-002":
      return [
        ...requireText(fields.experience, "experience", "your experience"),
        ...validateCampaignTypes(fields.campaign_types),
      ];
    case "CON-ONB-003":
      return [
        ...validateCount(fields.niches, "niches", "niches", 1, 5),
        ...validateCount(fields.creative_signature, "creative_signature", "Creative Signature traits", 3, 5),
      ];
    case "CON-ONB-004": {
      const populatedCount = fields.work_example_urls.filter((value) => value.trim()).length;
      const identities = fields.work_example_urls.map(creatorWorkExampleIdentity);
      const usableCount = identities.filter(Boolean).length;
      const issues: ValidationIssue[] = [];
      const seen = new Set<string>();
      if (usableCount < 3 || populatedCount > 6 || fields.work_example_urls.length > 6) {
        issues.push({ field: "work_example_urls", message: "Add 3–6 shareable links to published work." });
      }
      for (const [index, value] of fields.work_example_urls.entries()) {
        if (!value.trim()) continue;
        if (isPlaceholderCreatorWorkExampleURL(value)) {
          issues.push({
            field: `work_example_urls.${index}`,
            message: "Use a shareable work link; example.com is a placeholder.",
          });
          continue;
        }
        const identity = identities[index];
        if (!identity) {
          issues.push({ field: `work_example_urls.${index}`, message: "Enter a valid web link starting with http:// or https://." });
        } else if (seen.has(identity)) {
          issues.push({ field: `work_example_urls.${index}`, message: "Use a different work link." });
        } else {
          seen.add(identity);
        }
      }
      return issues;
    }
    case "CON-ONB-005":
      return [
        ...validateCreatorStep(fields, "CON-ONB-002"),
        ...validateCreatorStep(fields, "CON-ONB-003"),
        ...validateCreatorStep(fields, "CON-ONB-004"),
      ];
  }
}

export function validateBrandStep(
  fields: BrandDraftFields,
  screen: BrandDraftFields["current_screen"],
): ValidationIssue[] {
  switch (screen) {
    case "BR-ONB-001": {
      const issues = [
        ...requireText(fields.logo_path, "logo_path", "a brand logo"),
        ...requireText(fields.work_email, "work_email", "a work email"),
        ...requireText(fields.industry, "industry", "an industry or focus"),
      ];
      if (fields.work_email && !/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(fields.work_email.trim())) {
        issues.push({ field: "work_email", message: "Enter a valid work email address." });
      }
      if (fields.years_in_business === null || !Number.isInteger(fields.years_in_business) || fields.years_in_business < 0) {
        issues.push({ field: "years_in_business", message: "Enter years in business as zero or more." });
      }
      if (fields.website?.trim()) {
        try {
          const url = new URL(fields.website);
          if (url.protocol !== "http:" && url.protocol !== "https:") throw new Error("Unsupported scheme");
        } catch {
          issues.push({ field: "website", message: "Enter a valid website starting with http:// or https://." });
        }
      }
      return issues;
    }
    case "BR-ONB-002":
      return [
        ...validateCampaignTypes(fields.campaign_types),
      ];
    case "BR-ONB-003":
      return [
        ...validateBrandStep(fields, "BR-ONB-001"),
        ...validateBrandStep(fields, "BR-ONB-002"),
      ];
  }
}

export function toggleCreativeSignatureTrait(current: string[], trait: string) {
  if (current.includes(trait)) {
    return { values: current.filter((value) => value !== trait), limitReached: false };
  }
  if (current.length >= 5) {
    return { values: current, limitReached: true };
  }
  return { values: [...current, trait], limitReached: false };
}
