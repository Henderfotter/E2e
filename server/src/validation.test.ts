import test from "node:test";
import assert from "node:assert/strict";
import { parseLimit, parseMessage } from "./validation.js";

const valid = {
  id: "123e4567-e89b-42d3-a456-426614174000",
  recipient_id: "user-2",
  ciphertext: "AQIDBA==",
  created_at: "2026-01-01T00:00:00.000Z",
};

test("accepts a structurally valid opaque envelope", () => {
  assert.equal(parseMessage(valid).recipient_id, "user-2");
});

test("rejects malformed ids and oversized ciphertext", () => {
  assert.throws(() => parseMessage({ ...valid, id: "not-a-uuid" }));
  assert.throws(() => parseMessage({ ...valid, ciphertext: "x".repeat(70_000) }));
});

test("limits inbox page size", () => {
  assert.equal(parseLimit(null), 50);
  assert.equal(parseLimit("100"), 100);
  assert.throws(() => parseLimit("101"));
});
