import type { CampaignDraftForm } from "./campaign-draft-form";
import type { CampaignSaveAttempt } from "./campaign-draft-save";
import type { CampaignType, SaveCampaignDraftInput } from "./supabase/campaigns";

export type BrandCampaignEditorDraftScope = {
  userId: string;
  workspaceId: string;
  campaignId: string;
  mode?: "owner" | "assigned";
};

export type BrandCampaignEditorDraft = {
  version: number;
  form: CampaignDraftForm;
  base: CampaignDraftForm | null;
};

export type BrandCampaignSave = {
  form: CampaignDraftForm;
  payload: SaveCampaignDraftInput;
};

type StorageLike = Pick<Storage, "getItem" | "setItem" | "removeItem">;

const uuid = /^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i;
const maxSerializedLength = 2_000_000;
const campaignKinds = new Set<CampaignType>(["tiktok_shop", "ugc", "meta_ads"]);
const socialPlatforms = new Set(["tiktok", "tiktok_shop", "instagram", "facebook", "youtube"]);
const creatorFields = ["creatorAccountSetup", "followerMinimum", "accountAgeMinimum"] as const;
const textFields = [
  "title", "brief", "requirements", "deliverablesSummary", "rightsSummary",
  "accountRequirements", "flatPay", "currencyCode", "commissionTerms", "productTerms",
  "reimbursementTerms", "dueAt", "productName", "shopProductUrl", "productVideoUrl",
  "postingModel", "requiredPlatform", "usageTerms", "revisionRounds", "creativeScope",
  "plannedAdBudget", "adBudgetCurrencyCode", ...creatorFields,
] as const;
type DraftField = Exclude<keyof CampaignDraftForm, "kind">;
const fieldLabels = {
  title: "Campaign name", brief: "Campaign brief", requirements: "Requirements",
  deliverablesSummary: "Deliverables summary", deliverableItems: "Deliverable checklist",
  requiredTwoAccountPlatforms: "Two-account platforms", rightsSummary: "Rights",
  accountRequirements: "Account requirements", flatPay: "Flat payout", currencyCode: "Payout currency",
  commissionTerms: "Commission terms", productTerms: "Product terms",
  reimbursementTerms: "Reimbursement terms", dueAt: "Due date", examples: "Examples",
  productName: "Product name", shopProductUrl: "Shop product URL",
  productVideoUrl: "Product video URL", productImagePaths: "Product photos",
  postingModel: "Posting model", requiredPlatform: "Required platform", usageTerms: "Usage terms",
  revisionRounds: "Revision rounds", creatorAccountSetup: "Account type",
  followerMinimum: "Minimum followers", accountAgeMinimum: "Minimum account age",
  creativeScope: "Creative scope", plannedAdBudget: "Ad budget", adBudgetCurrencyCode: "Ad budget currency",
} satisfies Record<DraftField, string>;
const draftFields = Object.keys(fieldLabels) as DraftField[];
const relatedFields: { label: string; fields: DraftField[] }[] = [
  { label: "Flat payout", fields: ["flatPay", "currencyCode"] },
  { label: "Ad budget", fields: ["plannedAdBudget", "adBudgetCurrencyCode"] },
  { label: "Creator eligibility", fields: ["requiredPlatform", "requiredTwoAccountPlatforms", ...creatorFields] },
  { label: "Deliverables", fields: ["deliverablesSummary", "deliverableItems"] },
];
const fieldGroups = [
  ...draftFields.filter((field) => !relatedFields.some(({ fields }) => fields.includes(field)))
    .map((field) => ({ label: fieldLabels[field], fields: [field] })),
  ...relatedFields,
];

function validScope(scope: BrandCampaignEditorDraftScope): boolean {
  return uuid.test(scope.userId) && uuid.test(scope.workspaceId) && uuid.test(scope.campaignId);
}

export function brandCampaignEditorDraftKey(scope: BrandCampaignEditorDraftScope): string {
  if (!validScope(scope)) throw new Error("Invalid campaign draft recovery scope.");
  const base = `cosign:brand-campaign-draft:v1:${scope.userId.toLowerCase()}:${scope.workspaceId.toLowerCase()}:${scope.campaignId.toLowerCase()}`;
  return scope.mode === "assigned" ? `${base}:assigned` : base;
}

function validForm(value: unknown, expectedKind: CampaignType): value is CampaignDraftForm {
  if (value === null || typeof value !== "object" || Array.isArray(value)) return false;
  const form = value as Partial<CampaignDraftForm>;
  if (form.kind !== expectedKind || !campaignKinds.has(form.kind)) return false;
  if (!textFields.every((key) => typeof form[key] === "string" && form[key]!.length <= 20_000)) {
    return false;
  }
  if (!Array.isArray(form.deliverableItems) || form.deliverableItems.length > 50
      || !form.deliverableItems.every((item) => item !== null && typeof item === "object"
        && uuid.test(item.id) && typeof item.title === "string" && item.title.length <= 120
        && typeof item.instructions === "string" && item.instructions.length <= 2_000)) {
    return false;
  }
  if (new Set(form.deliverableItems.map((item) => item.id.toLowerCase())).size
      !== form.deliverableItems.length) return false;
  if (!Array.isArray(form.requiredTwoAccountPlatforms)
      || form.requiredTwoAccountPlatforms.length > 5
      || !form.requiredTwoAccountPlatforms.every((platform) => socialPlatforms.has(platform))
      || new Set(form.requiredTwoAccountPlatforms).size !== form.requiredTwoAccountPlatforms.length) {
    return false;
  }
  if (!Array.isArray(form.examples) || form.examples.length !== 3
      || !form.examples.every((example) => example !== null && typeof example === "object"
        && typeof example.url === "string" && example.url.length <= 4_000
        && typeof example.note === "string" && example.note.length <= 4_000)) return false;
  if (!Array.isArray(form.productImagePaths) || form.productImagePaths.length > 10
      || !form.productImagePaths.every((path) => typeof path === "string" && path.length > 0
        && path.length <= 1_024)) return false;
  return new Set(form.productImagePaths).size === form.productImagePaths.length;
}

function readStoredForm(value: unknown, latest: CampaignDraftForm): CampaignDraftForm | null {
  if (!value || typeof value !== "object" || Array.isArray(value)) return null;
  // Earlier tab drafts predate these fields. Default omitted values to the
  // server form so an older draft cannot accidentally clear eligibility.
  const form = {
    creatorAccountSetup: latest.creatorAccountSetup,
    followerMinimum: latest.followerMinimum,
    accountAgeMinimum: latest.accountAgeMinimum,
    ...value,
  };
  return validForm(form, latest.kind) ? form : null;
}

export function parseBrandCampaignEditorDraft(
  raw: string | null, latest: CampaignDraftForm,
): BrandCampaignEditorDraft | null {
  if (!raw || raw.length > maxSerializedLength) return null;
  try {
    const value: unknown = JSON.parse(raw);
    if (value === null || typeof value !== "object" || Array.isArray(value)) return null;
    const { version, form: storedForm, base: storedBase } = value as Partial<BrandCampaignEditorDraft>;
    const form = readStoredForm(storedForm, latest);
    if (typeof version !== "number" || !Number.isSafeInteger(version) || version < 1 || !form) return null;
    return { version, form, base: readStoredForm(storedBase, latest) };
  } catch {
    return null;
  }
}

export function saveBrandCampaignEditorDraft(
  storage: StorageLike, scope: BrandCampaignEditorDraftScope,
  version: number, form: CampaignDraftForm, base: CampaignDraftForm,
): void {
  if (!Number.isSafeInteger(version) || version < 1 || !campaignKinds.has(form.kind)
      || !validForm(form, form.kind) || !validForm(base, form.kind)) {
    throw new Error("Invalid campaign draft recovery data.");
  }
  const serialized = JSON.stringify({ version, form, base });
  if (serialized.length > maxSerializedLength) {
    throw new Error("Campaign draft recovery data is too large.");
  }
  storage.setItem(brandCampaignEditorDraftKey(scope), serialized);
}

export function clearBrandCampaignEditorDraft(
  storage: StorageLike, scope: BrandCampaignEditorDraftScope,
): void {
  storage.removeItem(brandCampaignEditorDraftKey(scope));
}

export function loadBrandCampaignEditorDraft(
  storage: StorageLike, scope: BrandCampaignEditorDraftScope,
  latest: CampaignDraftForm,
): BrandCampaignEditorDraft | null {
  const key = brandCampaignEditorDraftKey(scope);
  const raw = storage.getItem(key);
  const draft = parseBrandCampaignEditorDraft(raw, latest);
  if (!draft && raw !== null) storage.removeItem(key);
  return draft;
}

function pendingSaveKey(scope: BrandCampaignEditorDraftScope): string {
  return `${brandCampaignEditorDraftKey(scope)}:pending-save`;
}

function validSaveAttempt(
  value: unknown, scope: BrandCampaignEditorDraftScope, kind: CampaignType,
): value is CampaignSaveAttempt<BrandCampaignSave> {
  if (!value || typeof value !== "object") return false;
  const { expectedVersion, requestId, input } = value as Partial<CampaignSaveAttempt<BrandCampaignSave>>;
  const payload = input?.payload;
  return typeof expectedVersion === "number" && Number.isSafeInteger(expectedVersion) &&
    expectedVersion > 0 && typeof requestId === "string" && uuid.test(requestId)
    && validForm(input?.form, kind) && payload?.kind === kind
    && payload.campaignId === scope.campaignId && payload.requestId === requestId
    && payload.expectedVersion === expectedVersion && !!payload.content
    && Array.isArray(payload.content.examples);
}

export function loadPendingBrandCampaignSave(
  storage: StorageLike, scope: BrandCampaignEditorDraftScope, kind: CampaignType,
): CampaignSaveAttempt<BrandCampaignSave> | null {
  const key = pendingSaveKey(scope);
  const raw = storage.getItem(key);
  if (!raw) return null;
  if (raw.length <= maxSerializedLength) {
    try {
      const attempt: unknown = JSON.parse(raw);
      // Use the prepared payload, including the original UTC deadline.
      if (validSaveAttempt(attempt, scope, kind)) return attempt;
    } catch {
      // Remove malformed recovery data below.
    }
  }
  storage.removeItem(key);
  return null;
}

export function storePendingBrandCampaignSave(
  storage: StorageLike, scope: BrandCampaignEditorDraftScope,
  attempt: CampaignSaveAttempt<BrandCampaignSave>, pending: boolean,
): void {
  const key = pendingSaveKey(scope);
  const kind = attempt.input.form.kind;
  if (!pending) {
    if (loadPendingBrandCampaignSave(storage, scope, kind)?.requestId === attempt.requestId) {
      storage.removeItem(key);
    }
    return;
  }
  const serialized = JSON.stringify(attempt);
  if (!validSaveAttempt(attempt, scope, kind) || serialized.length > maxSerializedLength) {
    throw new Error("Invalid campaign save recovery data.");
  }
  storage.setItem(key, serialized);
}

function sameField(left: CampaignDraftForm[DraftField], right: CampaignDraftForm[DraftField]): boolean {
  return left === right || JSON.stringify(left) === JSON.stringify(right);
}

export function sameCampaignDraftForm(left: CampaignDraftForm, right: CampaignDraftForm): boolean {
  return left.kind === right.kind && draftFields.every((field) => sameField(left[field], right[field]));
}

export function applyLaterCampaignDraftEdits(
  local: CampaignDraftForm, submitted: CampaignDraftForm, saved: CampaignDraftForm,
): CampaignDraftForm {
  const laterEdits = draftFields.filter((field) => !sameField(local[field], submitted[field]));
  return { ...saved, ...Object.fromEntries(laterEdits.map((field) => [field, local[field]])) };
}

const choiceLabels: Partial<Record<DraftField, Record<string, string>>> = {
  creatorAccountSetup: { new_account: "New Creator account", existing_account: "Existing Creator account" },
  accountAgeMinimum: {
    none: "No minimum", "3_months": "At least 3 months",
    "6_months": "At least 6 months", "1_year": "At least 1 year",
  },
};

function fieldValue(field: DraftField, value: CampaignDraftForm[DraftField]): string {
  if (typeof value === "string") {
    const labels = choiceLabels[field];
    return labels && Object.hasOwn(labels, value) ? labels[value] : value || "Empty";
  }
  return value.map((item) => {
    if (typeof item === "string") return item;
    if ("title" in item) return [item.title, item.instructions].filter(Boolean).join(" · ");
    return [item.url, item.note].filter(Boolean).join(" · ");
  }).filter(Boolean).join("\n") || "Empty";
}

export function rebaseBrandCampaignEditorDraft(
  draft: BrandCampaignEditorDraft, latest: CampaignDraftForm,
  choices: Record<string, "mine" | "saved"> = {},
) {
  const form = { ...latest };
  const conflicts = [];
  const automaticEdits = [];
  const { base, form: local } = draft;
  for (const { label, fields } of fieldGroups) {
    const changed = fields.filter((field) => !sameField(local[field], latest[field]));
    if (!changed.length || (base && fields.every((field) => sameField(local[field], base[field])))) continue;
    const keepLocal = base && fields.every((field) => sameField(latest[field], base[field]));
    if (keepLocal) {
      automaticEdits.push({ label, fields: changed.map((field) => ({
        label: fieldLabels[field], mine: fieldValue(field, local[field]), saved: fieldValue(field, latest[field]),
      })) });
    }
    if (!keepLocal) {
      conflicts.push({ label, fields: changed.map((field) => ({
        label: fieldLabels[field], mine: fieldValue(field, local[field]), saved: fieldValue(field, latest[field]),
      })) });
    }
    if (keepLocal || choices[label] === "mine") {
      Object.assign(form, Object.fromEntries(fields.map((field) => [field, local[field]])));
    }
  }
  return { form, conflicts, automaticEdits };
}
