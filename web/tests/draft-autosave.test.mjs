import assert from "node:assert/strict";
import test from "node:test";
import { DraftAutosave } from "../src/lib/draft-autosave.ts";

test("rapid edits save the latest values once with the current revision", async () => {
  const calls = [];
  const statuses = [];
  const saver = new DraftAutosave(
    { revision: 1, value: "initial" }, { value: "initial" },
    async (draft, fields) => {
      calls.push({ revision: draft.revision, fields });
      return { revision: draft.revision + 1, value: fields.value };
    },
    (status) => statuses.push(status),
  );
  saver.update({ value: "first" }, 100_000);
  saver.update({ value: "latest" }, 100_000);
  assert.deepEqual(await saver.flush(), { revision: 2, value: "latest" });
  assert.deepEqual(calls, [{ revision: 1, fields: { value: "latest" } }]);
  assert.equal(statuses.at(-1), "saved");
  saver.dispose();
});

test("an edit during a save uses the confirmed next revision", async () => {
  let release;
  const firstSaved = new Promise((resolve) => { release = resolve; });
  const calls = [];
  const saver = new DraftAutosave(
    { revision: 1, value: "initial" }, { value: "initial" },
    async (draft, fields) => {
      calls.push({ revision: draft.revision, value: fields.value });
      if (calls.length === 1) return firstSaved;
      return { revision: draft.revision + 1, value: fields.value };
    },
    () => {},
  );
  saver.update({ value: "first" }, 100_000);
  const saving = saver.flush();
  assert.deepEqual(calls, [{ revision: 1, value: "first" }]);
  saver.update({ value: "second" }, 100_000);
  release({ revision: 2, value: "first" });
  assert.deepEqual(await saving, { revision: 3, value: "second" });
  assert.deepEqual(calls, [
    { revision: 1, value: "first" },
    { revision: 2, value: "second" },
  ]);
  saver.dispose();
});

test("a failed save retains unsaved input for an exact retry", async () => {
  let attempts = 0;
  const statuses = [];
  const saver = new DraftAutosave(
    { revision: 1, value: "initial" }, { value: "initial" },
    async (draft, fields) => {
      attempts += 1;
      if (attempts === 1) throw new Error("network unavailable");
      return { revision: draft.revision + 1, value: fields.value };
    },
    (status) => statuses.push(status),
  );
  saver.update({ value: "kept" }, 100_000);
  await assert.rejects(saver.flush(), /network unavailable/);
  assert.equal(statuses.at(-1), "error");
  assert.deepEqual(await saver.flush(), { revision: 2, value: "kept" });
  assert.equal(attempts, 2);
  saver.dispose();
});

test("a stale revision rebases untouched onboarding fields and offers an explicit apply", async () => {
  const statuses = [];
  const calls = [];
  const original = {
    profile_id: "creator-1",
    revision: 2,
    current_screen: "CON-ONB-002",
    experience: "Just starting",
    campaign_types: ["ugc"],
    bio: "Original bio",
  };
  const initialFields = {
    current_screen: "CON-ONB-002",
    experience: original.experience,
    campaign_types: original.campaign_types,
    bio: original.bio,
  };
  const latest = {
    ...original,
    revision: 3,
    campaign_types: ["ugc", "meta_ads"],
    bio: "Updated on another device",
  };
  const saver = new DraftAutosave(
    original,
    initialFields,
    async (draft, fields) => {
      calls.push({ revision: draft.revision, fields });
      if (calls.length === 1) throw new Error("revision conflict");
      return { ...draft, ...fields, revision: draft.revision + 1 };
    },
    (status) => statuses.push(status),
    async () => latest,
  );

  saver.update({
    ...initialFields,
    current_screen: "CON-ONB-003",
    experience: "3–5 years",
  }, 100_000);
  await assert.rejects(saver.flush(), /changed elsewhere/);
  assert.equal(statuses.at(-1), "conflict");
  await assert.rejects(saver.flush(), /apply your changes/i);

  const saved = await saver.applyChangesToLatestDraft();
  assert.equal(calls[0].revision, 2);
  assert.equal(calls[1].revision, 3);
  assert.deepEqual(calls[1].fields, {
    current_screen: "CON-ONB-003",
    experience: "3–5 years",
    campaign_types: ["ugc", "meta_ads"],
    bio: "Updated on another device",
  });
  assert.equal(saved.revision, 4);
  assert.equal(statuses.at(-1), "saved");
  saver.dispose();
});

test("an unknown save result is accepted when reload confirms the exact submitted fields", async () => {
  const statuses = [];
  let attempts = 0;
  const original = { profile_id: "brand-1", revision: 1, current_screen: "BR-ONB-001", about: "Original" };
  const submitted = { current_screen: "BR-ONB-002", about: "Updated" };
  const savedOnServer = { ...original, ...submitted, revision: 2 };
  const saver = new DraftAutosave(
    original,
    { current_screen: original.current_screen, about: original.about },
    async () => {
      attempts += 1;
      throw new Error("connection closed after commit");
    },
    (status) => statuses.push(status),
    async () => savedOnServer,
  );

  saver.update(submitted, 100_000);
  assert.deepEqual(await saver.flush(), savedOnServer);
  assert.equal(attempts, 1);
  assert.equal(statuses.at(-1), "saved");
  saver.dispose();
});
