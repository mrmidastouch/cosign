import assert from "node:assert/strict";
import test from "node:test";
import { roleNavigationDestinations } from "../src/lib/role-navigation.ts";

test("role navigation follows the approved Creator and Brand destination order", () => {
  assert.deepEqual(roleNavigationDestinations.creator,
    ["Desk", "Board", "Community", "Deals", "Training", "Office"]);
  assert.deepEqual(roleNavigationDestinations.brand,
    ["Desk", "Campaigns", "Creators", "Contracts", "Inbox"]);
});
