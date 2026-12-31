# Gost – Flutter chat and encrypted relay

This repository contains the rebuilt Gost Flutter client and its authenticated relay. The supplied compiled APK is not original source code.

## Mobile client

- Flutter 3.38+ / Dart 3.10+
- libsignal for PQXDH and Double Ratchet sessions
- Supabase Auth email/password accounts
- Authenticated Signal public pre-key directory and ciphertext mailbox
- Platform secure storage for identity, pre-keys, ratchet state and local chat history
- Safety-number prompt before first contact is trusted

## Supabase setup

The client uses a Supabase publishable key only. It is intentionally public and is not a service-role secret.

The app configuration is in lib/app_config.dart:
- supabaseUrl
- supabasePublishableKey
- relayUrl

Set relayUrl to the Edge Function URL, including its trailing slash:
https://<project-ref>.supabase.co/functions/v1/gost-relay/

## Database migrations

Apply in this order to the Supabase project:
1. server/migrations/001_messages.sql
2. server/migrations/002_signal_device_directory.sql
3. supabase/migrations/20261231000100_relay_rpc.sql

The migrations enable RLS and revoke direct anon/authenticated access to relay tables. The relay function uses the server-only service role key, which must never be embedded in the APK. A Supabase Cron job removes expired ciphertext envelopes daily (migration 20261231023959).

## Deploy the relay Edge Function

The function source is supabase/functions/gost-relay/index.ts. Deploy it with JWT verification enabled:

```bash
supabase functions deploy gost-relay --project-ref <project-ref>
```

Supabase injects SUPABASE_URL and SUPABASE_SERVICE_ROLE_KEY into the Edge Function environment. The function verifies the caller's access token and derives the sender ID from that verified user.

Health check:
https://<project-ref>.supabase.co/functions/v1/gost-relay/health

## Build APK

The public client configuration is read from lib/app_config.dart. Then:

```bash
flutter pub get
flutter analyze
flutter test
flutter build apk --release
```

GitHub Actions builds the APK on pushes to integration-signal-relay and uploads the release artifact. No VPS, Node server, or always-on worker is required; the active relay is a Supabase Edge Function backed by Postgres.

## Optional standalone Node relay

A standalone Node.js relay is also retained in server/. It requires Node.js 20+, PostgreSQL 14+, DATABASE_URL, SUPABASE_JWT_ISSUER and SUPABASE_JWKS_URL. See server/README.md. Use either the Supabase Edge Function or the standalone relay; do not expose database credentials to the app.

## Important limits

This is an integration/dev build, not a production security certification. The current app supports one device per account (device ID 1). The platform secure-storage adapter is not yet a transactional, rollback-protected ratchet database. Push notifications, group chats, multi-device support, key rotation/replenishment, abuse controls, server monitoring/backups, and independent security review remain. Test on two real devices before using sensitive conversations.
