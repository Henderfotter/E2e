# Gost – Flutter chat and encrypted relay

This repository contains the rebuilt Gost Flutter client and a minimal Node.js relay. The supplied compiled APK is not original source code.

## Mobile client
- Flutter 3.38+ / Dart 3.10+
- libsignal for PQXDH and Double Ratchet sessions
- Supabase Auth email/password accounts
- Authenticated Signal public pre-key directory and ciphertext mailbox
- Platform secure storage for identity, pre-keys, ratchet state and local chat history
- Safety-number prompt before first contact is trusted

## Required deployment configuration
The APK reads these build-time values:
- SUPABASE_URL
- SUPABASE_PUBLISHABLE_KEY (publishable/anon client key only; never service_role)
- GOST_RELAY_URL (HTTPS origin of the relay API)

For GitHub Actions, add the three values under Settings → Secrets and variables → Actions with exactly those names. Without them the APK displays the setup screen and cannot sign in or send messages.

Local build:

```bash
flutter pub get
flutter test
flutter analyze
flutter build apk --release --dart-define=SUPABASE_URL=https://YOUR_PROJECT.supabase.co --dart-define=SUPABASE_PUBLISHABLE_KEY=YOUR_PUBLISHABLE_KEY --dart-define=GOST_RELAY_URL=https://YOUR_RELAY_HOST
```

## Relay deployment
Requirements: Node.js 20+, PostgreSQL 14+, and Supabase Auth.

Set DATABASE_URL, SUPABASE_JWT_ISSUER=https://<project-ref>.supabase.co/auth/v1, SUPABASE_JWKS_URL=https://<project-ref>.supabase.co/auth/v1/.well-known/jwks.json, and PORT=8080.

Run SQL migrations in order:
1. server/migrations/001_messages.sql
2. server/migrations/002_signal_device_directory.sql

Then:
```bash
cd server
npm install
npm test
npm start
```

API endpoints:
- PUT /v1/devices/me/bundle publishes the authenticated user's public Signal keys.
- GET /v1/devices/:userId/bundle fetches public keys and atomically claims one one-time pre-key.
- Add ?claim_prekey=false for identity-verification lookup only.
- POST /v1/messages stores ciphertext only.
- GET /v1/messages/inbox?recipient_id=<your-user-id> returns ciphertext addressed to the signed-in user.
- DELETE /v1/messages/:id acknowledges a message for its recipient.
- GET /health is a basic health check.

## Important limits
This is an integration/dev build, not a production security certification. The current app supports one device per account (device ID 1). The platform secure-storage adapter is not yet a transactional, rollback-protected ratchet database. Push notifications, group chats, multi-device support, key rotation/replenishment, abuse controls, server monitoring/backups, and independent security review remain. Test on two real devices before using sensitive conversations.