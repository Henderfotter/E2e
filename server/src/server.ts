import { createServer } from "node:http";
import { Pool } from "pg";
import { authenticate } from "./auth.js";
import { parseLimit, parseMessage, parsePublicDeviceBundle } from "./validation.js";

const port = Number(process.env.PORT ?? 8080);
const databaseUrl = process.env.DATABASE_URL;
if (!databaseUrl) throw new Error("Set DATABASE_URL.");
const pool = new Pool({
  connectionString: databaseUrl,
  ssl: process.env.PGSSLMODE === "disable" ? false : { rejectUnauthorized: true },
  max: 10,
});

function send(res: import("node:http").ServerResponse, status: number, body: unknown) {
  res.writeHead(status, { "content-type": "application/json", "cache-control": "no-store" });
  res.end(JSON.stringify(body));
}

async function readJson(req: import("node:http").IncomingMessage): Promise<unknown> {
  const chunks: Buffer[] = [];
  let size = 0;
  for await (const chunk of req) {
    const data = Buffer.isBuffer(chunk) ? chunk : Buffer.from(chunk);
    size += data.length;
    if (size > 96 * 1024) throw new Error("Request body too large.");
    chunks.push(data);
  }
  return JSON.parse(Buffer.concat(chunks).toString("utf8"));
}

const server = createServer(async (req, res) => {
  try {
    const url = new URL(req.url ?? "/", "http://localhost");
    if (req.method === "GET" && url.pathname === "/health") {
      await pool.query("SELECT 1");
      return send(res, 200, { ok: true });
    }

    const userId = await authenticate(req.headers.authorization);

    if (req.method === "PUT" && url.pathname === "/v1/devices/me/bundle") {
      const body = await readJson(req) as Record<string, unknown>;
      const bundle = parsePublicDeviceBundle(body?.bundle);
      const client = await pool.connect();
      try {
        await client.query("BEGIN");
        await client.query(
          `INSERT INTO devices
           (user_id, registration_id, identity_key, signed_prekey_id, signed_prekey_public,
            signed_prekey_signature, kyber_prekey_id, kyber_prekey_public, kyber_prekey_signature, updated_at)
           VALUES ($1,$2,$3,$4,$5,$6,$7,$8,$9,now())
           ON CONFLICT (user_id) DO UPDATE SET
            registration_id=EXCLUDED.registration_id, identity_key=EXCLUDED.identity_key,
            signed_prekey_id=EXCLUDED.signed_prekey_id, signed_prekey_public=EXCLUDED.signed_prekey_public,
            signed_prekey_signature=EXCLUDED.signed_prekey_signature,
            kyber_prekey_id=EXCLUDED.kyber_prekey_id, kyber_prekey_public=EXCLUDED.kyber_prekey_public,
            kyber_prekey_signature=EXCLUDED.kyber_prekey_signature, updated_at=now()`,
          [userId, bundle.registrationId, bundle.identityKey, bundle.signedPreKey.id,
           bundle.signedPreKey.publicKey, bundle.signedPreKey.signature, bundle.kyberPreKey.id,
           bundle.kyberPreKey.publicKey, bundle.kyberPreKey.signature],
        );
        for (const key of bundle.oneTimePreKeys) {
          await client.query(
            `INSERT INTO one_time_prekeys (user_id, prekey_id, public_key)
             SELECT $1,$2,$3
             WHERE NOT EXISTS (
               SELECT 1 FROM used_one_time_prekeys WHERE user_id = $1 AND prekey_id = $2
             )
             ON CONFLICT (user_id, prekey_id) DO NOTHING`,
            [userId, key.id, key.publicKey],
          );
        }
        await client.query("COMMIT");
      } catch (error) {
        await client.query("ROLLBACK");
        throw error;
      } finally {
        client.release();
      }
      return send(res, 200, { published: true, one_time_prekeys: bundle.oneTimePreKeys.length });
    }

    const bundleMatch = req.method === "GET" && url.pathname.match(/^\/v1\/devices\/([^/]+)\/bundle$/);
    if (bundleMatch) {
      const targetUserId = decodeURIComponent(bundleMatch[1]);
      if (targetUserId.length < 1 || targetUserId.length > 128) return send(res, 400, { error: "Invalid user ID." });
      if (targetUserId === userId) return send(res, 400, { error: "Cannot fetch your own bundle." });
      const client = await pool.connect();
      try {
        await client.query("BEGIN");
        const device = await client.query(
          `SELECT registration_id, identity_key, signed_prekey_id, signed_prekey_public,
                  signed_prekey_signature, kyber_prekey_id, kyber_prekey_public, kyber_prekey_signature
           FROM devices WHERE user_id = $1`,
          [targetUserId],
        );
        if (device.rowCount !== 1) {
          await client.query("ROLLBACK");
          return send(res, 404, { error: "Device bundle not found." });
        }
        const claimed = url.searchParams.get("claim_prekey") === "false"
          ? { rowCount: 0, rows: [] as Array<{prekey_id: number; public_key: string}> }
          : await client.query(
            `DELETE FROM one_time_prekeys WHERE (user_id, prekey_id) IN
               (SELECT user_id, prekey_id FROM one_time_prekeys WHERE user_id = $1
                ORDER BY prekey_id LIMIT 1 FOR UPDATE SKIP LOCKED)
             RETURNING prekey_id, public_key`,
            [targetUserId],
          );
        if (claimed.rowCount === 1) {
          await client.query(
            `INSERT INTO used_one_time_prekeys (user_id, prekey_id)
             VALUES ($1, $2) ON CONFLICT DO NOTHING`,
            [targetUserId, claimed.rows[0].prekey_id],
          );
        }
        await client.query("COMMIT");
        const row = device.rows[0];
        return send(res, 200, {
          registrationId: row.registration_id,
          identityKey: row.identity_key,
          signedPreKey: { id: row.signed_prekey_id, publicKey: row.signed_prekey_public, signature: row.signed_prekey_signature },
          kyberPreKey: { id: row.kyber_prekey_id, publicKey: row.kyber_prekey_public, signature: row.kyber_prekey_signature },
          oneTimePreKey: claimed.rowCount ? { id: claimed.rows[0].prekey_id, publicKey: claimed.rows[0].public_key } : null,
        });
      } catch (error) {
        await client.query("ROLLBACK");
        throw error;
      } finally {
        client.release();
      }
    }

    if (req.method === "POST" && url.pathname === "/v1/messages") {
      const message = parseMessage(await readJson(req));
      if (message.recipient_id === userId) return send(res, 400, { error: "Cannot send a message to yourself." });
      await pool.query(
        `INSERT INTO messages (id, sender_id, recipient_id, ciphertext, created_at, expires_at)
         VALUES ($1, $2, $3, $4, $5, now() + interval '30 days')`,
        [message.id, userId, message.recipient_id, message.ciphertext, message.created_at],
      );
      return send(res, 202, { accepted: true, id: message.id });
    }

    const acknowledgeMatch = req.method === "DELETE" && url.pathname.match(/^\\/v1\\/messages\\/([0-9a-f-]{36})$/i);
    if (acknowledgeMatch) {
      const result = await pool.query(
        "DELETE FROM messages WHERE id = $1 AND recipient_id = $2 RETURNING id",
        [acknowledgeMatch[1], userId],
      );
      return send(res, result.rowCount === 1 ? 200 : 404, { acknowledged: result.rowCount === 1 });
    }

    if (req.method === "GET" && url.pathname === "/v1/messages/inbox") {
      const recipient = url.searchParams.get("recipient_id");
      if (recipient !== userId) return send(res, 403, { error: "Inbox access denied." });
      const limit = parseLimit(url.searchParams.get("limit"));
      const result = await pool.query(
        `SELECT id, sender_id, recipient_id, ciphertext, created_at
         FROM messages WHERE recipient_id = $1 AND expires_at > now()
         ORDER BY created_at ASC LIMIT $2`,
        [userId, limit],
      );
      return send(res, 200, { messages: result.rows });
    }

    return send(res, 404, { error: "Not found." });
  } catch (error) {
    const message = error instanceof Error ? error.message : "Request failed.";
    const status = message.includes("token") || message.includes("Bearer") ? 401
      : message.includes("invalid") || message.includes("required") || message.includes("64 KiB") || message.includes("JSON") ? 400
      : 500;
    if (status === 500) console.error("Relay request failed:", message);
    return send(res, status, { error: status === 500 ? "Internal server error." : message });
  }
});

server.listen(port, "0.0.0.0", () => {
  console.log(`Gost ciphertext relay listening on :${port}`);
});

process.on("SIGTERM", async () => {
  server.close();
  await pool.end();
});
