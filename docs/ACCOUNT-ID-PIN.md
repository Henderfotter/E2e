# Gost identity and recovery model

This feature replaces email/phone registration with Gost-issued credentials.

## Identity rules
- Internal account UUID: permanent, private database identity. It owns friendships, messages, devices and key-directory records.
- Public Gost ID: random, searchable contact handle. It can be rotated after recovery; it is not the database primary key.
- Login PIN: user-chosen numeric secret, verified server-side with a per-account salt and a deliberately expensive password KDF. PIN-only login must be rate-limited and lockout-protected.
- Recovery key: high-entropy random secret shown once at registration. It is required to recover an account on a new device or rotate the public ID. The internal UUID is never accepted as proof of identity.
- Session: opaque random bearer token; only its hash is stored server-side. Sessions expire and can be revoked.

## Friend preservation
Friend edges reference internal account UUIDs, never public IDs. A public-ID rotation therefore does not alter friends, chat history, Signal device identity or message ownership. The contact lookup endpoint resolves a public ID to the stable internal UUID before the friend edge is created.

## Security requirements before enabling this in the app
1. Implement registration, login, recovery, public-ID rotation and session revocation in the Edge Function.
2. Use PBKDF2-HMAC-SHA-256 (or Argon2id if available in the deployed runtime) with a unique random salt and a calibrated work factor; never store the PIN itself.
3. Enforce server-side per-account and per-source rate limits. Return generic login errors to prevent account enumeration.
4. Disable Supabase gateway JWT verification only when the function has its own complete opaque-session authentication on every protected route. Public registration/login/recovery routes must have strict input validation and rate limits.
5. Update Flutter to store the opaque session token in platform secure storage, remove email/password UI, and route all relay/directory/friend requests through that token.
6. Migrate existing accounts and their Signal device/message references transactionally before removing the old Supabase Auth flow. Do not silently create a new identity for existing users.
7. Test on two physical devices, including public-ID rotation and recovery, proving existing friend edges and Signal sessions still point to the same internal account UUID.

This migration is only the private data model foundation. It does not yet switch the running app or production Edge Function to PIN accounts. Do not deploy it to production until the matching authenticated Edge Function and client are ready.
