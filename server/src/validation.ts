export const MAX_CIPHERTEXT_BYTES = 64 * 1024;
export const MAX_PREKEYS_PER_DEVICE = 100;

export type MessageInput = {
  id: string;
  recipient_id: string;
  ciphertext: string;
  created_at: string;
};

export type PublicDeviceBundle = {
  registrationId: number;
  identityKey: string;
  signedPreKey: { id: number; publicKey: string; signature: string; timestamp: string };
  kyberPreKey: { id: number; publicKey: string; signature: string; timestamp: string };
  oneTimePreKeys: Array<{ id: number; publicKey: string }>;
};

const uuid = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;
function positiveId(value: unknown): value is number {
  return Number.isInteger(value) && (value as number) > 0 && (value as number) <= 0x7fffffff;
}
function base64Field(value: unknown, name: string, maxBytes = 8192): string {
  if (typeof value !== "string" || value.length === 0 || value.length > Math.ceil(maxBytes * 4 / 3) + 8) {
    throw new Error(`${name} is invalid.`);
  }
  const bytes = Buffer.from(value, "base64");
  if (bytes.length === 0 || bytes.length > maxBytes || bytes.toString("base64").replace(/=+$/, "") !== value.replace(/=+$/, "")) {
    throw new Error(`${name} is invalid base64.`);
  }
  return value;
}
function parseSigned(value: unknown, name: string) {
  if (!value || typeof value !== "object" || Array.isArray(value)) throw new Error(`${name} is required.`);
  const item = value as Record<string, unknown>;
  if (!positiveId(item.id) || typeof item.timestamp !== "string") {
    throw new Error(`${name} metadata is invalid.`);
  }
  // libsignal timestamps are serialized as epoch milliseconds by the mobile
  // client; ISO strings are accepted too for external directory clients.
  const parsedTimestamp = /^\\d+$/.test(item.timestamp)
    ? Number(item.timestamp)
    : Date.parse(item.timestamp);
  if (!Number.isFinite(parsedTimestamp)) throw new Error(`${name} timestamp is invalid.`);
  return {
    id: item.id,
    publicKey: base64Field(item.publicKey, `${name}.publicKey`),
    signature: base64Field(item.signature, `${name}.signature`, 2048),
    timestamp: new Date(parsedTimestamp).toISOString(),
  };
}

export function parsePublicDeviceBundle(value: unknown): PublicDeviceBundle {
  if (!value || typeof value !== "object" || Array.isArray(value)) throw new Error("bundle must be an object.");
  const item = value as Record<string, unknown>;
  if (!positiveId(item.registrationId) || item.registrationId > 16384) throw new Error("registrationId is invalid.");
  const signedPreKey = parseSigned(item.signedPreKey, "signedPreKey");
  const kyberPreKey = parseSigned(item.kyberPreKey, "kyberPreKey");
  if (!Array.isArray(item.oneTimePreKeys) || item.oneTimePreKeys.length > MAX_PREKEYS_PER_DEVICE) {
    throw new Error("oneTimePreKeys must contain at most 100 entries.");
  }
  const seen = new Set<number>();
  const oneTimePreKeys = item.oneTimePreKeys.map((entry) => {
    if (!entry || typeof entry !== "object" || Array.isArray(entry)) throw new Error("one-time pre-key is invalid.");
    const key = entry as Record<string, unknown>;
    if (!positiveId(key.id) || seen.has(key.id)) throw new Error("one-time pre-key ID is invalid or duplicated.");
    seen.add(key.id);
    return { id: key.id, publicKey: base64Field(key.publicKey, "oneTimePreKey.publicKey") };
  });
  return {
    registrationId: item.registrationId,
    identityKey: base64Field(item.identityKey, "identityKey"),
    signedPreKey,
    kyberPreKey,
    oneTimePreKeys,
  };
}

export function parseMessage(value: unknown): MessageInput {
  if (!value || typeof value !== "object" || Array.isArray(value)) throw new Error("Body must be a JSON object.");
  const body = value as Record<string, unknown>;
  if (typeof body.id !== "string" || !uuid.test(body.id)) throw new Error("id must be a UUID.");
  if (typeof body.recipient_id !== "string" || body.recipient_id.length < 1 || body.recipient_id.length > 128) {
    throw new Error("recipient_id is invalid.");
  }
  if (typeof body.ciphertext !== "string" || body.ciphertext.length === 0) throw new Error("ciphertext is required.");
  const bytes = Buffer.byteLength(body.ciphertext, "utf8");
  if (bytes > MAX_CIPHERTEXT_BYTES) throw new Error("ciphertext exceeds 64 KiB.");
  if (typeof body.created_at !== "string" || !Number.isFinite(Date.parse(body.created_at))) {
    throw new Error("created_at must be an ISO date.");
  }
  return { id: body.id, recipient_id: body.recipient_id, ciphertext: body.ciphertext, created_at: new Date(body.created_at).toISOString() };
}

export function parseLimit(value: string | null): number {
  if (value === null) return 50;
  const parsed = Number(value);
  if (!Number.isInteger(parsed) || parsed < 1 || parsed > 100) throw new Error("limit must be 1..100.");
  return parsed;
}
