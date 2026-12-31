# Gost relay server

The relay is an untrusted mailbox and public Signal pre-key directory. It stores opaque ciphertext and public pre-key material only. It never receives plaintext or private/session keys.

## Requirements

- Node.js 20+
- PostgreSQL 14+
- Supabase Auth project (JWT verification through its JWKS endpoint)

## Environment

- DATABASE_URL: PostgreSQL connection string.
- SUPABASE_JWT_ISSUER: exact issuer, normally https://<project-ref>.supabase.co/auth/v1.
- SUPABASE_JWKS_URL: https://<project-ref>.supabase.co/auth/v1/.well-known/jwks.json.
- PORT: optional, defaults to 8080.
- PGSSLMODE=disable: local development only; production requires verified TLS.

## Database setup

Apply both migrations in order:

1. migrations/001_messages.sql
2. migrations/002_signal_device_directory.sql

Then run npm install, npm test and npm start.

## API

All endpoints except GET /health require a valid Supabase access token.

- PUT /v1/devices/me/bundle: publish the authenticated user's public identity, signed pre-key, Kyber pre-key and one-time public pre-keys.
- GET /v1/devices/:userId/bundle: fetch another user's public bundle and atomically claim one unused one-time pre-key.
- GET /v1/devices/:userId/bundle?claim_prekey=false: fetch identity/pre-key data without consuming a one-time pre-key, used for safety-number verification.
- POST /v1/messages: enqueue opaque ciphertext. Sender identity is taken from the verified JWT, never from the request body.
- GET /v1/messages/inbox?recipient_id=<your-auth-user-id>&limit=50: fetch the authenticated user's inbox.
- DELETE /v1/messages/:id: acknowledge and remove a delivered message, only if the caller is its recipient.
- GET /health: database health check.

Messages expire after 30 days. Inbox fetch is non-destructive; clients acknowledge only after successful decryption and secure local persistence.

## Security boundaries

- Use HTTPS in production.
- Never send plaintext, private keys, session records, access tokens in logs, or Signal pre-key private material to this service.
- JWT verification uses Supabase's published JWKS and validates the configured issuer.
- Database access is through this service only; do not expose database credentials to the app.
- Current client protocol supports one device per account (device ID 1); multi-device fanout is not implemented.
- This is not a production-hardened service. Add rate limiting, abuse controls, monitoring, backups, key rotation/replenishment, and independent security review before real-world use.
