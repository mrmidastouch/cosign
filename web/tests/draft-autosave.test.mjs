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
