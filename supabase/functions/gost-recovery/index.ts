import { createClient } from "npm:@supabase/supabase-js@2.121.0";

const url = Deno.env.get("SUPABASE_URL")!;
const service = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;
const anon = Deno.env.get("SUPABASE_ANON_KEY")!;
const admin = createClient(url, service, { auth: { persistSession: false, autoRefreshToken: false } });
const authClient = createClient(url, anon, { auth: { persistSession: false, autoRefreshToken: false } });
const headers = {
  "content-type": "application/json",
  "cache-control": "no-store",
  "access-control-allow-origin": "*",
  "access-control-allow-headers": "authorization, apikey, content-type, x-client-info",
  "access-control-allow-methods": "POST, OPTIONS",
};
const reply = (status: number, body: unknown) =>
  new Response(JSON.stringify(body), { status, headers });

const encoder = new TextEncoder();
const hex = (bytes: Uint8Array) =>
  Array.from(bytes, (byte) => byte.toString(16).padStart(2, "0")).join("");

function canonical(value: unknown): string {
  if (Array.isArray(value)) return "[" + value.map(canonical).join(",") + "]";
  if (value && typeof value === "object") {
    const object = value as Record<string, unknown>;
    return "{" + Object.keys(object).sort().map((key) =>
      JSON.stringify(key) + ":" + canonical(object[key])
    ).join(",") + "}";
  }
  return JSON.stringify(value) ?? 'null';
}

async function authenticate(req: Request) {
  const authorization = req.headers.get("authorization") ?? "";
  if (!authorization.startsWith("Bearer ")) return null;
  const { data, error } = await authClient.auth.getUser(authorization.slice(7));
  if (error || !data.user) return null;
  return data.user;
}

function decodeBase64(value: unknown): Uint8Array | null {
  if (typeof value !== "string" || value.length === 0 || value.length > 2_800_000) return null;
  try {
    const binary = atob(value);
    if (btoa(binary).replace(/=+$/, "") !== value.replace(/=+$/, "")) return null;
    return Uint8Array.from(binary, (char) => char.charCodeAt(0));
  } catch {
    return null;
  }
}

function validEnvelope(value: unknown, accountId: string, generation: number): value is Record<string, unknown> {
  if (!value || typeof value !== "object" || Array.isArray(value)) return false;
  const envelope = value as Record<string, unknown>;
  const keys = Object.keys(envelope).sort().join(",");
  if (keys !== "account_id,ciphertext,generation,nonce,salt,tag,version" ||
      envelope.version !== 1 ||
      envelope.account_id !== accountId ||
      envelope.generation !== generation) return false;
  const salt = decodeBase64(envelope.salt);
  const nonce = decodeBase64(envelope.nonce);
  const ciphertext = decodeBase64(envelope.ciphertext);
  const tag = decodeBase64(envelope.tag);
  return salt?.length === 16 &&
    nonce?.length === 12 &&
    ciphertext !== null && ciphertext.length > 0 && ciphertext.length <= 2 * 1024 * 1024 &&
    tag?.length === 16;
}

function envelopeCanonical(envelope: Record<string, unknown>): string {
  return canonical({
    version: envelope.version,
    account_id: envelope.account_id,
    generation: envelope.generation,
    salt: envelope.salt,
    nonce: envelope.nonce,
    ciphertext: envelope.ciphertext,
    tag: envelope.tag,
  });
}

Deno.serve(async (req: Request) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers });
  if (req.method !== "POST") return reply(405, { error: "Method not allowed." });

  try {
    const user = await authenticate(req);
    if (!user) return reply(401, { error: "Authentication required." });

    const body = await req.json();
    const action = typeof body?.action === "string" ? body.action : "";

    if (action === "upload") {
      const generation = body?.generation;
      const envelope = body?.envelope;
      if (!Number.isSafeInteger(generation) || generation < 1 ||
          !validEnvelope(envelope, user.id, generation)) {
        return reply(400, { error: "Invalid recovery envelope." });
      }
      const serialized = envelopeCanonical(envelope);
      if (encoder.encode(serialized).length > 4 * 1024 * 1024) {
        return reply(413, { error: "Recovery envelope is too large." });
      }
      const digest = hex(new Uint8Array(await crypto.subtle.digest("SHA-256", encoder.encode(serialized))));
      const { data, error } = await admin.rpc("gost_store_recovery_backup", {
        p_account_id: user.id,
        p_generation: generation,
        p_envelope: envelope,
        p_envelope_sha256: digest,
      });
      if (error) throw new Error("Could not store recovery envelope.");
      if (data !== true) return reply(409, { error: "A newer recovery backup already exists." });
      return reply(200, { stored: true, generation, digest });
    }

    if (action === "fetch") {
      const { data, error } = await admin.from("gost_recovery_backups")
        .select("generation,envelope,envelope_sha256,updated_at")
        .eq("account_id", user.id)
        .maybeSingle();
      if (error) throw new Error("Could not read recovery envelope.");
      if (!data) return reply(200, { exists: false });
      const generation = Number(data.generation);
      if (!Number.isSafeInteger(generation) ||
          !validEnvelope(data.envelope, user.id, generation)) {
        return reply(500, { error: "Recovery envelope metadata is invalid." });
      }
      const serialized = envelopeCanonical(data.envelope);
      const digest = hex(new Uint8Array(await crypto.subtle.digest("SHA-256", encoder.encode(serialized))));
      if (digest !== data.envelope_sha256) {
        return reply(500, { error: "Recovery envelope integrity check failed." });
      }
      return reply(200, {
        exists: true,
        generation,
        envelope: data.envelope,
        updated_at: data.updated_at,
      });
    }

    return reply(400, { error: "Unknown action." });
  } catch (error) {
    console.error("gost-recovery failure", error);
    return reply(500, { error: "Recovery backup operation failed." });
  }
});
