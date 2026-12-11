import type {
  CampaignDraftExample, CampaignSnapshot, CampaignType, SaveCampaignDraftInput,
} from "./supabase/campaigns";
import type { SocialPlatform } from "./supabase/applications";
import { currencyFractionDigits, minorCurrencyToInput } from "./money-format.mjs";

export type CampaignDraftForm = {
  kind: CampaignType;
  title: string;
  brief: string;
  requirements: string;
  deliverablesSummary: string;
  deliverableItems: { id: string; title: string; instructions: string }[];
  requiredTwoAccountPlatforms: SocialPlatform[];
  rightsSummary: string;
  accountRequirements: string;
  flatPay: string;
  currencyCode: string;
  commissionTerms: string;
  productTerms: string;
  reimbursementTerms: string;
  dueAt: string;
  examples: { url: string; note: string }[];
  productName: string;
  shopProductUrl: string;
  productVideoUrl: string;
  productImagePaths: string[];
  postingModel: string;
  requiredPlatform: string;
  usageTerms: string;
  revisionRounds: string;
  creatorAccountSetup: string;
  followerMinimum: string;
  accountAgeMinimum: string;
  creativeScope: string;
  plannedAdBudget: string;
  adBudgetCurrencyCode: string;
};

function localDateTime(value: string | null): string {
  if (!value) return "";
  const date = new Date(value);
  if (Number.isNaN(date.getTime())) return "";
  return new Date(date.getTime() - date.getTimezoneOffset() * 60_000)
    .toISOString().slice(0, 16);
}

export function formFromSnapshot(snapshot: CampaignSnapshot): CampaignDraftForm {
  const version = snapshot.version;
  const form: CampaignDraftForm = {
    kind: snapshot.kind,
    title: version.title ?? "",
    brief: version.brief ?? "",
    requirements: version.requirements ?? "",
    deliverablesSummary: version.deliverables_summary ?? "",
    deliverableItems: (version.deliverable_items ?? []).map((item) => ({
      id: item.id, title: item.title, instructions: item.instructions ?? "",
    })),
    requiredTwoAccountPlatforms: version.required_two_account_platforms ?? [],
    rightsSummary: version.rights_summary ?? "",
    accountRequirements: version.account_requirements ?? "",
    flatPay: minorCurrencyToInput(version.flat_pay_minor, version.currency_code ?? "USD"),
    currencyCode: version.currency_code ?? "USD",
    commissionTerms: version.commission_terms ?? "",
    productTerms: version.product_terms ?? "",
    reimbursementTerms: version.reimbursement_terms ?? "",
    dueAt: localDateTime(version.due_at),
    examples: Array.from({ length: 3 }, (_, index) => ({
      url: snapshot.examples.find((example) => example.position === index + 1)?.reference_url ?? "",
      note: snapshot.examples.find((example) => example.position === index + 1)?.note ?? "",
    })),
    productName: "", shopProductUrl: "", productVideoUrl: "", productImagePaths: [],
    postingModel: "", requiredPlatform: "", usageTerms: "", revisionRounds: "",
    creatorAccountSetup: "", followerMinimum: "", accountAgeMinimum: "",
    creativeScope: "", plannedAdBudget: "", adBudgetCurrencyCode: "USD",
  };
  switch (snapshot.kind) {
    case "tiktok_shop":
      form.productName = snapshot.details?.product_name ?? "";
      form.shopProductUrl = snapshot.details?.shop_product_url ?? "";
      form.productVideoUrl = snapshot.details?.product_video_url ?? "";
      form.productImagePaths = snapshot.productImages.map((image) => image.storage_path);
      break;
    case "ugc":
      form.postingModel = snapshot.details?.posting_model ?? "";
      form.requiredPlatform = snapshot.details?.required_platform ?? "";
      form.usageTerms = snapshot.details?.usage_terms ?? "";
      form.revisionRounds = snapshot.details?.revision_rounds?.toString() ?? "";
      form.creatorAccountSetup = snapshot.details?.creator_account_setup ?? "";
      form.followerMinimum = snapshot.details?.follower_minimum?.toString() ?? "";
      form.accountAgeMinimum = snapshot.details?.account_age_minimum ?? "";
      break;
    case "meta_ads":
      form.creativeScope = snapshot.details?.creative_scope ?? "";
      form.plannedAdBudget = snapshot.details?.planned_ad_budget_minor === null ||
        snapshot.details?.planned_ad_budget_minor === undefined ? "" :
        minorCurrencyToInput(snapshot.details.planned_ad_budget_minor,
          snapshot.details.ad_budget_currency_code);
      form.adBudgetCurrencyCode = snapshot.details?.ad_budget_currency_code ?? "USD";
      form.usageTerms = snapshot.details?.usage_terms ?? "";
      break;
  }
  return form;
}

function moneyMinor(value: string, label: string, currency: string): number | null {
  const trimmed = value.trim();
  if (!trimmed) return null;
  const digits = currencyFractionDigits(currency, "en");
  const valid = digits === 0 ? /^\d+$/ : new RegExp(`^\\d+(?:\\.\\d{1,${digits}})?$`);
  if (!valid.test(trimmed)) {
    throw new Error(`${label} must be a nonnegative amount with at most ${digits} decimal places.`);
  }
  const [whole, fraction = ""] = trimmed.split(".");
  const minor = Number(whole) * 10 ** digits + Number(fraction.padEnd(digits, "0") || "0");
  if (!Number.isSafeInteger(minor)) throw new Error(`${label} is too large.`);
  return minor;
}

export function metaAdsBudgetCurrencyIssue(currencyCode: string): string | null {
  const currency = currencyCode.trim().toUpperCase();
  if (!/^[A-Z]{3}$/.test(currency) || typeof Intl.supportedValuesOf !== "function" ||
      !Intl.supportedValuesOf("currency").includes(currency)) {
    return "Enter a supported ISO ad budget currency, such as USD.";
  }
  return null;
}

export function metaAdsBudgetAmountIssue(amount: string, currencyCode: string): string | null {
  if (metaAdsBudgetCurrencyIssue(currencyCode)) return null;
  try {
    moneyMinor(amount, "Planned ad budget", currencyCode.trim().toUpperCase());
    return null;
  } catch (cause) {
    return cause instanceof Error ? cause.message : "Check the planned Meta ad budget.";
  }
}

const ugcAccountSetups = new Set(["new_account", "existing_account"]);
const ugcAccountAges = new Set(["none", "3_months", "6_months", "1_year"]);

export function ugcCreatorRequirementIssue(
  form: Pick<CampaignDraftForm, "creatorAccountSetup" | "followerMinimum" | "accountAgeMinimum">,
  requireComplete = false,
): string | null {
  const setup = form.creatorAccountSetup.trim();
  const age = form.accountAgeMinimum.trim();
  const followers = form.followerMinimum.trim();
  if (setup && !ugcAccountSetups.has(setup)) return "Choose a valid Creator account type.";
  if (requireComplete && !setup) return "Choose whether the Creator should use a new or existing account.";
  if (setup === "new_account" && age) {
    return "Account age requirements only apply to existing accounts.";
  }
  if (setup === "existing_account" && age && !ugcAccountAges.has(age)) {
    return "Choose a valid minimum age for the existing account.";
  }
  if (requireComplete && setup === "existing_account" && !ugcAccountAges.has(age)) {
    return "Choose an account age requirement, or select no minimum.";
  }
  if (followers && (!/^\d+$/.test(followers) || Number(followers) > 100_000_000)) {
    return "Follower minimum must be a whole number from 0 to 100,000,000.";
  }
  return null;
}

function optionalHttp(value: string, label: string): void {
  if (!value.trim()) return;
  try {
    const url = new URL(value);
    if (url.protocol === "http:" || url.protocol === "https:") return;
  } catch { /* handled below */ }
  throw new Error(`${label} must be an HTTP or HTTPS link.`);
}

export function saveInputFromForm(
  campaignId: string, expectedVersion: number, requestId: string, form: CampaignDraftForm,
): SaveCampaignDraftInput {
  if (form.requiredTwoAccountPlatforms.length > 5 ||
      new Set(form.requiredTwoAccountPlatforms).size !== form.requiredTwoAccountPlatforms.length) {
    throw new Error("Choose each platform requiring two accounts once.");
  }
  const examples: CampaignDraftExample[] = form.examples.map((example) => ({
    url: example.url.trim(), note: example.note.trim(),
  }));
  if (examples.length !== 3) throw new Error("Three video example fields are required.");
  examples.forEach((example, index) => optionalHttp(example.url, `Video example ${index + 1}`));
  const currency = form.currencyCode.trim().toUpperCase();
  if (!/^[A-Z]{3}$/.test(currency)) throw new Error("Payout currency needs a three-letter code.");
  const dueAt = form.dueAt ? new Date(form.dueAt) : null;
  if (dueAt && Number.isNaN(dueAt.getTime())) throw new Error("Campaign due date is invalid.");
  if (form.deliverableItems.length > 50) {
    throw new Error("A campaign can have up to 50 checklist items.");
  }
  const itemIds = new Set<string>();
  const deliverableItems = form.deliverableItems.map((item, index) => {
    if (!/^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i.test(item.id)) {
      throw new Error(`Deliverable ${index + 1} has an invalid identifier.`);
    }
    if (itemIds.has(item.id.toLowerCase())) {
      throw new Error("Checklist item identifiers must be unique.");
    }
    itemIds.add(item.id.toLowerCase());
    const title = item.title.trim();
    const instructions = item.instructions.trim();
    if (title.length < 1 || title.length > 120) {
      throw new Error(`Deliverable ${index + 1} needs a title of 1–120 characters.`);
    }
    if (instructions.length > 2000) {
      throw new Error(`Deliverable ${index + 1} instructions must be 2,000 characters or fewer.`);
    }
    return { id: item.id, title, instructions: instructions || null };
  });
  const base = {
    campaignId, expectedVersion, requestId,
    content: {
      title: form.title, brief: form.brief, requirements: form.requirements,
      deliverablesSummary: form.deliverablesSummary, rightsSummary: form.rightsSummary,
      accountRequirements: form.accountRequirements,
      flatPayMinor: moneyMinor(form.flatPay, "Flat payout", currency),
      currencyCode: currency,
      commissionTerms: form.commissionTerms, productTerms: form.productTerms,
      reimbursementTerms: form.reimbursementTerms,
      dueAt: dueAt?.toISOString() ?? null, examples, deliverableItems,
      requiredTwoAccountPlatforms: [...form.requiredTwoAccountPlatforms],
    },
  };
  switch (form.kind) {
    case "tiktok_shop":
      if (form.requiredTwoAccountPlatforms.some((platform) => platform !== "tiktok_shop")) {
        throw new Error("TikTok Shop briefs can require two TikTok Shop accounts only.");
      }
      optionalHttp(form.shopProductUrl, "Shop product URL");
      optionalHttp(form.productVideoUrl, "Product video URL");
      return { ...base, kind: form.kind, productName: form.productName,
        shopProductUrl: form.shopProductUrl, productVideoUrl: form.productVideoUrl,
        productImagePaths: [...form.productImagePaths] };
    case "ugc": {
      const requirementIssue = ugcCreatorRequirementIssue(form);
      if (requirementIssue) throw new Error(requirementIssue);
      const knownPlatforms: SocialPlatform[] = ["tiktok", "tiktok_shop", "instagram", "facebook", "youtube"];
      const required = form.requiredPlatform.trim().toLowerCase()
        .replace(/^tiktok shop$/, "tiktok_shop");
      if (form.requiredTwoAccountPlatforms.some((platform) =>
        !knownPlatforms.includes(platform) || (required && required !== platform))) {
        throw new Error("The two-account requirement must match the UGC required platform.");
      }
      const revisionRounds = form.revisionRounds.trim();
      if (revisionRounds && !/^\d+$/.test(revisionRounds)) {
        throw new Error("Revision rounds must be a whole number.");
      }
      return { ...base, kind: form.kind, postingModel: form.postingModel,
        requiredPlatform: form.requiredPlatform, usageTerms: form.usageTerms,
        revisionRounds: revisionRounds ? Number(revisionRounds) : null,
        creatorAccountSetup: form.creatorAccountSetup.trim() || null,
        followerMinimum: form.followerMinimum.trim() ? Number(form.followerMinimum.trim()) : null,
        accountAgeMinimum: form.creatorAccountSetup.trim() === "existing_account"
          ? form.accountAgeMinimum.trim() || null : null };
    }
    case "meta_ads": {
      if (form.requiredTwoAccountPlatforms.some((platform) =>
        platform !== "instagram" && platform !== "facebook")) {
        throw new Error("Meta Ads briefs can require two Instagram or Facebook accounts.");
      }
      const adCurrency = form.adBudgetCurrencyCode.trim().toUpperCase();
      const currencyIssue = metaAdsBudgetCurrencyIssue(adCurrency);
      if (currencyIssue) throw new Error(currencyIssue);
      const amountIssue = metaAdsBudgetAmountIssue(form.plannedAdBudget, adCurrency);
      if (amountIssue) throw new Error(amountIssue);
      return { ...base, kind: form.kind, creativeScope: form.creativeScope,
        plannedAdBudgetMinor: moneyMinor(form.plannedAdBudget, "Planned ad budget", adCurrency),
        adBudgetCurrencyCode: adCurrency, usageTerms: form.usageTerms };
    }
  }
}
