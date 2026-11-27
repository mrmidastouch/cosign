import assert from "node:assert/strict";
import test from "node:test";
import {
  backFromOnboardingCheck, retryOnboardingCheck,
} from "../src/lib/onboarding-check-navigation.ts";

const workspaces = [
  { workspaceId: "brand-a", profileId: "profile-a", brandName: "North Studio", handle: "north_studio" },
  { workspaceId: "brand-b", profileId: "profile-b", brandName: "Lumen Skin", handle: "lumen_skin" },
];

test("Brand workspace retry preserves the exact selected workspace after a load error", () => {
  const target = { kind: "workspace", workspaceId: "brand-b", workspaces };
  const calls = [];
  retryOnboardingCheck(target,
    (role) => calls.push({ role }),
    (workspaceId, choices) => calls.push({ workspaceId, choices }),
    (draft) => calls.push({ draft }),
  );
  assert.deepEqual(calls, [{ workspaceId: "brand-b", choices: workspaces }]);
  assert.deepEqual(backFromOnboardingCheck(target), { kind: "choose_workspace", workspaces });
});

test("new Brand identity retry reloads its own workspace", () => {
  const target = { kind: "workspace", workspaceId: "new-brand" };
  const calls = [];
  retryOnboardingCheck(target,
    (role) => calls.push({ role }),
    (workspaceId) => calls.push({ workspaceId }),
    (draft) => calls.push({ draft }),
  );
  assert.deepEqual(calls, [{ workspaceId: "new-brand" }]);
  assert.deepEqual(backFromOnboardingCheck(target), { kind: "role" });
});

test("role checks retry the original role", () => {
  const calls = [];
  retryOnboardingCheck({ kind: "role", role: "creator" },
    (role) => calls.push({ role }),
    (workspaceId) => calls.push({ workspaceId }),
    (draft) => calls.push({ draft }),
  );
  assert.deepEqual(calls, [{ role: "creator" }]);
});

test("Brand review read failure retries the saved review instead of restarting role choice", () => {
  const draft = { profile_id: "profile-b", revision: 4, current_screen: "BR-ONB-003" };
  const target = { kind: "brand_review", draft, brandName: "Lumen Skin", workspaceId: "brand-b" };
  const calls = [];
  retryOnboardingCheck(target,
    (role) => calls.push({ role }),
    (workspaceId) => calls.push({ workspaceId }),
    (savedDraft, brandName, workspaceId) => calls.push({ savedDraft, brandName, workspaceId }),
  );
  assert.deepEqual(calls, [{ savedDraft: draft, brandName: "Lumen Skin", workspaceId: "brand-b" }]);
  assert.deepEqual(backFromOnboardingCheck(target), {
    kind: "brand_intent", draft, brandName: "Lumen Skin", workspaceId: "brand-b",
  });
});
