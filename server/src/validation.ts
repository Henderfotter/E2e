export const MAX_CIPHERTEXT_BYTES = 64 * 1024;

export type MessageInput = {
  id: string;
  recipient_id: string;
  ciphertext: string;
  created_at: string;
};

const uuid = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;

export function parseMessage(value: unknown): MessageInput {
  if (!value || typeof value !== "object" || Array.isArray(value)) {
    throw new Error("Body must be a JSON object.");
  }
  const body = value as Record<string, unknown>;
  if (typeof body.id !== "string" || !uuid.test(body.id)) throw new Error("id must be a UUID.");
  if (typeof body.recipient_id !== "string" || body.recipient_id.length < 1 || body.recipient_id.length > 128) {
    throw new Error("recipient_id is invalid.");
  }
  if (typeof body.ciphertext !== "string" || body.ciphertext.length === 0) {
    throw new Error("ciphertext is required.");
  }
  const bytes = Buffer.byteLength(body.ciphertext, "utf8");
  if (bytes > MAX_CIPHERTEXT_BYTES) throw new Error("ciphertext exceeds 64 KiB.");
  if (typeof body.created_at !== "string" || !Number.isFinite(Date.parse(body.created_at))) {
    throw new Error("created_at must be an ISO date.");
  }
  return {
    id: body.id,
    recipient_id: body.recipient_id,
    ciphertext: body.ciphertext,
    created_at: new Date(body.created_at).toISOString(),
  };
}

export function parseLimit(value: string | null): number {
  if (value === null) return 50;
  const parsed = Number(value);
  if (!Number.isInteger(parsed) || parsed < 1 || parsed > 100) throw new Error("limit must be 1..100.");
  return parsed;
}
