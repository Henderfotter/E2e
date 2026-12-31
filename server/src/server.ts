import { createServer } from "node:http";
import { Pool } from "pg";
import { authenticate } from "./auth.js";
import { parseLimit, parseMessage } from "./validation.js";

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
