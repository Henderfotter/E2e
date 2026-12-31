# Gost relay server (Part 5)

This service stores and forwards **opaque ciphertext only**. It does not create Signal sessions, encrypt messages, or prove that a payload was encrypted. The mobile client must encrypt locally with a verified Signal session before calling this API.

## Requirements

- Node.js 20+
- PostgreSQL 14+
- Supabase Auth project (JWT verification through its JWKS endpoint)

## Configure

Set these environment variables in the deployment platform:

- `DATABASE_URL`: PostgreSQL connection string.
- `SUPABASE_JWT_ISSUER`: exact JWT issuer, usually `https://<project-ref>.supabase.co/auth/v1`.
- `SUPABASE_JWKS_URL`: `https://<project-ref>.supabase.co/auth/v1/.well-known/jwks.json`.
- `PORT`: optional, defaults to 8080.
- `PGSSLMODE=disable`: local development only; production uses TLS verification.

Apply `migrations/001_messages.sql` before starting. Then run `npm ci`, `npm test`, `npm start`.

## API

All endpoints except `GET /health` require a Supabase access token.

- `POST /v1/messages`: body `{id, recipient_id, ciphertext, created_at}`. The server derives `sender_id` from the verified JWT subject; it ignores any client-supplied sender.
- `GET /v1/messages/inbox?recipient_id=<your-auth-user-id>&limit=50`: only the authenticated user's inbox is accessible. Limit is 1–100.

Messages expire after 30 days. Inbox reads are non-destructive in this iteration; an authenticated acknowledgement/deletion endpoint and delivery cursor are future work.

## Security boundaries

- TLS is required in production; deploy behind a trusted HTTPS endpoint.
- Never send plaintext, private keys, session records, access tokens in logs, or Signal prekey private material to this service.
- JWT verification uses the project's published JWKS and validates the configured issuer.
- Database access is through this service only; do not expose database credentials to the app.
- This is a minimal relay, not a production-hardened service: add rate limiting, abuse controls, monitoring, backups, key-directory/prekey publication, idempotent retries, and independent security review before real-world use.
