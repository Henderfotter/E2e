import test from "node:test";
import assert from "node:assert/strict";
import { parseLimit, parseMessage, parsePublicDeviceBundle } from "./validation.js";

const valid = {
  id: "123e4567-e89b-42d3-a456-426614174000",
  recipient_id: "user-2",
  ciphertext: "AQIDBA==",
  created_at: "2026-01-01T00:00:00.000Z",
};
const bundle = {
  registrationId: 123,
  identityKey: "AQID",
  signedPreKey: { id: 1, publicKey: "AQID", signature: "AQID", timestamp: "2026-01-01T00:00:00.000Z" },
  kyberPreKey: { id: 1, publicKey: "AQID", signature: "AQID", timestamp: "2026-01-01T00:00:00.000Z" },
  oneTimePreKeys: [{ id: 1, publicKey: "AQID" }, { id: 2, publicKey: "BAUG" }],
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

test("accepts public Signal bundle and one-time pre-keys", () => {
  assert.equal(parsePublicDeviceBundle(bundle).oneTimePreKeys.length, 2);
});

test("rejects duplicate or excessive one-time pre-keys", () => {
  assert.throws(() => parsePublicDeviceBundle({ ...bundle, oneTimePreKeys: [{id:1,publicKey:"AQID"},{id:1,publicKey:"BAUG"}] }));
  assert.throws(() => parsePublicDeviceBundle({ ...bundle, oneTimePreKeys: Array.from({length:101},(_,id)=>({id:id+1,publicKey:"AQID"})) }));
});
