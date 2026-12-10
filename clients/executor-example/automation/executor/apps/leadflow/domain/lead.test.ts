// `domain/` imports nothing from `apps`, so it runs under plain `node --test`:
// no engine, no container, no credentials. That is the property the gate
// enforces, and this file is what it buys.
import { test } from "node:test";
import assert from "node:assert/strict";
import { classify, looksLikeEmail, needsApproval, toLead } from "./lead.ts";

test("classify routes by amount, matching the dagnats reference recipe", () => {
  const base = { providerId: "1", email: "a@b.test" };
  assert.equal(classify({ ...base, amountCents: 60_000 }), "vip");
  assert.equal(classify({ ...base, amountCents: 500_00 }), "vip");
  assert.equal(classify({ ...base, amountCents: 499_99 }), "standard");
  assert.equal(classify({ ...base, amountCents: null }), "standard");
});

test("classify refuses to route a malformed address", () => {
  assert.equal(classify({ providerId: "1", email: "nope", amountCents: 1 }), "unroutable");
});

test("the approval threshold is exclusive, so the boundary is not ambiguous", () => {
  assert.equal(needsApproval(10_000), false);
  assert.equal(needsApproval(10_001), true);
});

test("toLead rejects what it cannot route instead of inventing defaults", () => {
  assert.equal(toLead(null), null);
  assert.equal(toLead({}), null);
  assert.equal(toLead({ id: "" , email: "a@b.test" }), null);
  assert.equal(toLead({ id: "x", email: 42 }), null);
  assert.deepEqual(toLead({ id: "x", email: "a@b.test", amount_cents: 5 }), {
    providerId: "x",
    email: "a@b.test",
    amountCents: 5,
  });
  // A non-numeric amount is "unknown", not zero — zero would be a real price.
  assert.deepEqual(toLead({ id: "x", email: "a@b.test", amount_cents: "5" }), {
    providerId: "x",
    email: "a@b.test",
    amountCents: null,
  });
});

test("looksLikeEmail is deliberately shallow", () => {
  assert.equal(looksLikeEmail("a@b.co"), true);
  assert.equal(looksLikeEmail("a@b"), false);
  assert.equal(looksLikeEmail("a b@c.co"), false);
});
