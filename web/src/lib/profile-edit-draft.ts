// Unsubmitted profile edits are scoped to the signed-in owner, role and profile.
// A pending save has its own receipt and always takes precedence over this draft.
export function profileDraftKey(saveKey: string): string {
  return saveKey.replace("cosign:profile-save:v1:", "cosign:profile-edit-draft:v1:");
}

type Draft<T> = { revision: number; fields: T };

function sameShape(value: unknown, baseline: unknown): boolean {
  if (baseline === null) return value === null || typeof value === "string";
  if (Array.isArray(baseline)) return Array.isArray(value) && value.length <= 50
    && value.every((item) => typeof item === "string");
  if (typeof baseline !== "object") return typeof value === typeof baseline;
  if (!value || typeof value !== "object" || Array.isArray(value)) return false;
  const source = baseline as Record<string, unknown>;
  const candidate = value as Record<string, unknown>;
  const keys = Object.keys(source);
  return Object.keys(candidate).length === keys.length
    && keys.every((key) => Object.hasOwn(candidate, key) && sameShape(candidate[key], source[key]));
}

export function readProfileDraft<T extends { profile_id: string }>(
  storage: Storage, key: string, baseline: T,
): Draft<T> | null {
  try {
    const raw = storage.getItem(key);
    if (!raw || raw.length > 100_000) return null;
    const value: unknown = JSON.parse(raw);
    if (!value || typeof value !== "object" || Array.isArray(value)) return null;
    const draft = value as Record<string, unknown>;
    if (draft.scope !== key || !Number.isSafeInteger(draft.revision) || (draft.revision as number) < 1
        || !sameShape(draft.fields, baseline)) return null;
    const fields = draft.fields as T;
    if (fields.profile_id !== baseline.profile_id) return null;
    return { revision: draft.revision as number, fields };
  } catch { return null; }
}

export function writeProfileDraft<T>(storage: Storage, key: string, revision: number, fields: T): void {
  try { storage.setItem(key, JSON.stringify({ scope: key, revision, fields })); } catch { /* Keep editing in memory. */ }
}

export function clearProfileDraft(storage: Storage, key: string): void {
  try { storage.removeItem(key); } catch { /* Storage may be unavailable. */ }
}

export function profileDraftDifferences<T extends object>(current: T, draft: T, role: "creator" | "brand"): Array<keyof T & string> {
  return (Object.keys(draft) as Array<keyof T & string>).filter((key) => key !== "profile_id"
    && !(role === "brand" && key === "bio") && JSON.stringify(draft[key]) !== JSON.stringify(current[key]));
}

export function applyProfileDraftChoices<T extends object>(current: T, draft: T,
  keys: Array<keyof T & string>, choices: Record<string, "current" | "draft">): T {
  if (keys.some((key) => choices[key] !== "current" && choices[key] !== "draft")) {
    throw new Error("Choose a value for each difference.");
  }
  const next = { ...current };
  for (const key of keys) if (choices[key] === "draft") next[key] = draft[key];
  return next;
}
