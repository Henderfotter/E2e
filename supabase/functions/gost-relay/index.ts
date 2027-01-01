import { createClient } from "npm:@supabase/supabase-js@2.121.0";

const supabaseUrl = Deno.env.get("SUPABASE_URL");
const serviceRoleKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
if (!supabaseUrl || !serviceRoleKey) throw new Error("Missing Supabase server environment.");
const admin = createClient(supabaseUrl, serviceRoleKey, {
  auth: { persistSession: false, autoRefreshToken: false },
});

const cors = {
  "access-control-allow-origin": "*",
  "access-control-allow-headers": "authorization, apikey, content-type, x-client-info",
  "access-control-allow-methods": "GET, POST, PUT, DELETE, OPTIONS",
  "content-type": "application/json",
  "cache-control": "no-store",
};

function reply(status: number, body: unknown) {
  return new Response(JSON.stringify(body), { status, headers: cors });
}
function positiveId(value: unknown): value is number {
  return Number.isInteger(value) && (value as number) > 0 && (value as number) <= 0x7fffffff;
}
function validBase64(value: unknown, maxBytes = 8192): value is string {
  if (typeof value !== "string" || value.length === 0 || value.length > Math.ceil(maxBytes * 4 / 3) + 8) return false;
  try {
    const decoded = atob(value);
    return decoded.length > 0 && decoded.length <= maxBytes &&
      btoa(decoded).replace(/=+$/, "") === value.replace(/=+$/, "");
  } catch { return false; }
}
function parseSigned(value: unknown) {
  if (!value || typeof value !== "object" || Array.isArray(value)) throw new Error("Invalid signed pre-key.");
  const item = value as Record<string, unknown>;
  // timestamp is metadata only; older persisted manifests encoded it as a
  // JSON number while newer clients encode it as a decimal string. Accept
  // both (and tolerate its absence) because the directory never stores it.
  if (!positiveId(item.id) ||
      (item.timestamp !== undefined &&
       typeof item.timestamp !== "string" &&
       (typeof item.timestamp !== "number" || !Number.isFinite(item.timestamp))) ||
      !validBase64(item.publicKey) || !validBase64(item.signature, 2048)) {
    throw new Error("Invalid signed pre-key data.");
  }
  return { id: item.id, publicKey: item.publicKey, signature: item.signature };
}
function validateBundle(value: unknown) {
  if (!value || typeof value !== "object" || Array.isArray(value)) throw new Error("Bundle is required.");
  const item = value as Record<string, unknown>;
  if (!positiveId(item.registrationId) || item.registrationId > 16384 ||
      !validBase64(item.identityKey)) throw new Error("Invalid identity bundle.");
  const signedPreKey = parseSigned(item.signedPreKey);
  const kyberPreKey = parseSigned(item.kyberPreKey);
  if (!Array.isArray(item.oneTimePreKeys) || item.oneTimePreKeys.length > 100) {
    throw new Error("Invalid one-time pre-key list.");
  }
  const ids = new Set<number>();
  const oneTimePreKeys = item.oneTimePreKeys.map((entry) => {
    if (!entry || typeof entry !== "object" || Array.isArray(entry)) throw new Error("Invalid one-time pre-key.");
    const key = entry as Record<string, unknown>;
    if (!positiveId(key.id) || ids.has(key.id) || !validBase64(key.publicKey)) {
      throw new Error("Invalid or duplicate one-time pre-key.");
    }
    ids.add(key.id);
    return { id: key.id, publicKey: key.publicKey };
  });
  return { registrationId: item.registrationId, identityKey: item.identityKey, signedPreKey, kyberPreKey, oneTimePreKeys };
}
function validUuid(value: unknown): value is string {
  return typeof value === "string" && /^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i.test(value);
}

Deno.serve(async (req: Request) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  const url = new URL(req.url);
  // Supabase may expose the function subpath either with the full gateway
  // prefix or with the function slug only. Normalize both forms before routing.
  const functionMarker = "/gost-relay";
  const markerIndex = url.pathname.indexOf(functionMarker);
  const path = markerIndex >= 0
    ? url.pathname.slice(markerIndex + functionMarker.length) || "/"
    : url.pathname;

  try {
    if (req.method === "GET" && path === "/health") {
      const { error } = await admin.from("devices").select("user_id").limit(1);
      return error ? reply(503, { ok: false }) : reply(200, { ok: true });
    }

    const auth = req.headers.get("authorization") ?? "";
    if (!auth.startsWith("Bearer ")) return reply(401, { error: "Missing bearer token." });
    const { data: userData, error: authError } = await admin.auth.getUser(auth.slice(7));
    if (authError || !userData.user) return reply(401, { error: "Invalid or expired token." });
    const userId = userData.user.id;

    if (req.method === "PUT" && path === "/v1/devices/me/bundle") {
      const body = await req.json();
      const bundle = validateBundle(body?.bundle);
      const { error } = await admin.rpc("publish_signal_bundle", {
        p_user_id: userId,
        p_bundle: bundle,
      });
      if (error) throw new Error("Could not publish Signal keys.");
      return reply(200, { published: true, one_time_prekeys: bundle.oneTimePreKeys.length });
    }

    const historyMatch = path.match(/^\\/v1\\/devices\\/([^/]+)\\/identity-history$/);
    if (req.method === "GET" && historyMatch) {
      const targetUserId = decodeURIComponent(historyMatch[1]);
      if (!validUuid(targetUserId)) return reply(400, { error: "Invalid target user." });
      const { data: history, error } = await admin.from("signal_identity_history")
        .select("sequence, identity_key, previous_hash, entry_hash, created_at")
        .eq("user_id", targetUserId)
        .order("sequence", { ascending: true })
        .limit(1000);
      if (error) throw new Error("Identity history lookup failed.");
      return reply(200, {
        entries: (history ?? []).map((entry) => ({
          sequence: String(entry.sequence),
          identityKey: entry.identity_key,
          previousHash: entry.previous_hash,
          entryHash: entry.entry_hash,
          createdAt: entry.created_at,
        })),
      });
    }

    const bundleMatch = path.match(/^\/v1\/devices\/([^/]+)\/bundle$/);
    if (req.method === "GET" && bundleMatch) {
      const targetUserId = decodeURIComponent(bundleMatch[1]);
      if (!validUuid(targetUserId) || targetUserId === userId) return reply(400, { error: "Invalid target user." });
      const { data: device, error } = await admin.from("devices")
        .select("registration_id, identity_key, signed_prekey_id, signed_prekey_public, signed_prekey_signature, kyber_prekey_id, kyber_prekey_public, kyber_prekey_signature")
        .eq("user_id", targetUserId).maybeSingle();
      if (error) throw new Error("Directory lookup failed.");
      if (!device) return reply(404, { error: "Device bundle not found." });

      let oneTimePreKey: { id: number; publicKey: string } | null = null;
      if (url.searchParams.get("claim_prekey") !== "false") {
        const { data, error: claimError } = await admin.rpc("claim_signal_prekey", { p_user_id: targetUserId });
        if (claimError) throw new Error("Could not claim one-time pre-key.");
        if (Array.isArray(data) && data.length > 0) {
          oneTimePreKey = { id: data[0].prekey_id, publicKey: data[0].public_key };
        }
      }
      return reply(200, {
        registrationId: device.registration_id,
        identityKey: device.identity_key,
        signedPreKey: { id: device.signed_prekey_id, publicKey: device.signed_prekey_public, signature: device.signed_prekey_signature },
        kyberPreKey: { id: device.kyber_prekey_id, publicKey: device.kyber_prekey_public, signature: device.kyber_prekey_signature },
        oneTimePreKey,
      });
    }

    if (req.method === "POST" && path === "/v1/messages") {
      const body = await req.json();
      if (!validUuid(body?.id) || !validUuid(body?.recipient_id) ||
          typeof body?.ciphertext !== "string" || body.ciphertext.length === 0 ||
          new TextEncoder().encode(body.ciphertext).length > 65536 ||
          typeof body?.created_at !== "string" || !Number.isFinite(Date.parse(body.created_at))) {
        return reply(400, { error: "Invalid ciphertext envelope." });
      }
      if (body.recipient_id === userId) return reply(400, { error: "Cannot send a message to yourself." });
      // Opportunistic retention cleanup complements the scheduled database job.
      await admin.from("messages").delete().lte("expires_at", new Date().toISOString());
      const { error } = await admin.from("messages").insert({
        id: body.id,
        sender_id: userId,
        recipient_id: body.recipient_id,
        ciphertext: body.ciphertext,
        created_at: new Date(body.created_at).toISOString(),
        expires_at: new Date(Date.now() + 30 * 24 * 60 * 60 * 1000).toISOString(),
      });
      if (error) {
        // A sender may retry after a timeout even though the first insert
        // succeeded. Treat the same authenticated envelope as accepted.
        if (error.code !== "23505") throw new Error("Relay rejected the message.");
        const { data: existing, error: lookupError } = await admin.from("messages")
          .select("sender_id, recipient_id, ciphertext")
          .eq("id", body.id)
          .maybeSingle();
        if (lookupError || !existing ||
            existing.sender_id !== userId ||
            existing.recipient_id !== body.recipient_id ||
            existing.ciphertext !== body.ciphertext) {
          throw new Error("Relay rejected the message.");
        }
      }
      return reply(202, { accepted: true, id: body.id });
    }

    const ackMatch = path.match(/^\/v1\/messages\/([0-9a-f-]{36})$/i);
    if (req.method === "DELETE" && ackMatch) {
      const { data, error } = await admin.from("messages").delete()
        .eq("id", ackMatch[1]).eq("recipient_id", userId).select("id");
      if (error) throw new Error("Could not acknowledge message.");
      return data?.length ? reply(200, { acknowledged: true }) : reply(404, { acknowledged: false });
    }

    if (req.method === "GET" && path === "/v1/messages/inbox") {
      if (url.searchParams.get("recipient_id") !== userId) return reply(403, { error: "Inbox access denied." });
      const limit = Number(url.searchParams.get("limit") ?? 50);
      if (!Number.isInteger(limit) || limit < 1 || limit > 100) return reply(400, { error: "Invalid limit." });
      await admin.from("messages").delete().lte("expires_at", new Date().toISOString());
      const { data, error } = await admin.from("messages").select("id, sender_id, recipient_id, ciphertext, created_at")
        .eq("recipient_id", userId).order("created_at", { ascending: true }).limit(limit);
      if (error) throw new Error("Inbox lookup failed.");
      return reply(200, { messages: data ?? [] });
    }

    return reply(404, { error: "Not found." });
  } catch (error) {
    const message = error instanceof Error ? error.message : "Request failed.";
    const status = message.toLowerCase().includes("invalid") || message.toLowerCase().includes("required") ? 400 : 500;
    // Validation errors are fixed server-side constants; logging the category
    // helps diagnose rejected public bundles without ever logging key bytes.
    if (status === 400) console.warn("gost-relay validation rejected request:", message);
    else console.error("gost-relay request failed:", message);
    return reply(status, { error: status === 500 ? "Internal server error." : message });
  }
});
