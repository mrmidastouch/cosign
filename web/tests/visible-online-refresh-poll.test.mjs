import assert from "node:assert/strict";
import test from "node:test";
import { startVisibleOnlineRefreshPoll } from "../src/lib/visible-online-refresh-poll.ts";

test("visible online refresh uses a 15-second fallback and stops while hidden or offline", () => {
  const original = new Map(["document", "navigator", "window"].map((key) => [
    key, Object.getOwnPropertyDescriptor(globalThis, key),
  ]));
  const documentListeners = new Map();
  const windowListeners = new Map();
  const intervals = new Map();
  const delays = [];
  const cleared = [];
  let nextInterval = 1;
  let refreshes = 0;
  const document = {
    visibilityState: "visible",
    addEventListener: (name, callback) => documentListeners.set(name, callback),
    removeEventListener: (name) => documentListeners.delete(name),
  };
  const navigator = { onLine: true };
  const window = {
    addEventListener: (name, callback) => windowListeners.set(name, callback),
    removeEventListener: (name) => windowListeners.delete(name),
    setInterval: (callback, delay) => {
      const id = nextInterval++;
      intervals.set(id, callback);
      delays.push(delay);
      return id;
    },
    clearInterval: (id) => {
      intervals.delete(id);
      cleared.push(id);
    },
  };
  for (const [key, value] of [["document", document], ["navigator", navigator], ["window", window]]) {
    Object.defineProperty(globalThis, key, { configurable: true, value, writable: true });
  }
  try {
    const stop = startVisibleOnlineRefreshPoll(() => { refreshes += 1; });
    assert.deepEqual(delays, [15_000]);
    intervals.get(1)();
    assert.equal(refreshes, 1);

    document.visibilityState = "hidden";
    documentListeners.get("visibilitychange")();
    assert.deepEqual(cleared, [1]);
    windowListeners.get("online")();
    assert.equal(delays.length, 1, "an online event must not restart polling while hidden");

    document.visibilityState = "visible";
    documentListeners.get("visibilitychange")();
    assert.deepEqual(delays, [15_000, 15_000]);
    navigator.onLine = false;
    windowListeners.get("offline")();
    assert.deepEqual(cleared, [1, 2]);
    stop();
    assert.equal(documentListeners.size, 0);
    assert.equal(windowListeners.size, 0);
  } finally {
    for (const [key, descriptor] of original) {
      if (descriptor) Object.defineProperty(globalThis, key, descriptor);
      else delete globalThis[key];
    }
  }
});
