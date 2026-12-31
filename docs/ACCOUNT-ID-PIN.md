# Gost identity and recovery model

This feature replaces user-facing email/phone registration with Gost-issued credentials. Supabase Auth remains the internal session issuer in this implementation.

## Identity rules
- Internal account UUID: permanent, private database identity (the Supabase Auth user UUID). It owns friendships, messages, devices and key-directory records.
- Public Gost ID: random, searchable contact handle. It is intended to be rotatable; it is not the database primary key. Public-ID rotation is not implemented end-to-end yet.
- Login PIN: user-chosen numeric secret, verified server-side with PBKDF2-HMAC-SHA-256, a unique random per-account salt and 310,000 iterations. Never store the PIN itself.
- Recovery key: 256-bit random secret shown at registration and stored server-side only as a SHA-256 hash. The current recovery flow can authenticate and reset the PIN in branch source, but it does not restore Signal private identity keys on a new device.
- Session: Supabase Auth JWT issued through a one-time magic-link token flow. The relay continues to validate the Supabase JWT. There is no custom opaque bearer-session implementation in this branch.

## Friend preservation
Friend edges reference internal account UUIDs, never public IDs. A future public-ID rotation can therefore preserve friends by resolving the new public handle to the same stable UUID. Contact lookup, friend creation and ID rotation are not yet implemented end-to-end.

## Login throttling
- The account throttle key is a SHA-256 digest of the normalized public Gost ID. It is not derived from client-provided `X-Forwarded-For` or other forwarding headers, so changing those headers cannot bypass the account lockout.
- PIN login and recovery share the same per-account throttle bucket.
- A non-mutating check occurs before credential verification. Only invalid credentials increment the counter; a valid fifth attempt is not rejected merely because it is the fifth request.
- Five failed attempts within the 15-minute window trigger a 15-minute lockout. A successful authentication clears the counter.
- The atomic Postgres RPC is executable only by `service_role`. This is account-level protection, not a complete global/IP abuse-prevention system; add gateway/WAF limits and monitoring before public launch.

## Security requirements before enabling this in the app
1. Deploy the matching `gost-accounts` Edge Function source only after its CI checks and integration tests pass. The deployed function currently may lag behind this branch.
2. Keep collision-safe public-ID allocation with bounded retry on unique-constraint conflicts (implemented in branch source); add a dedicated integration test for forced collisions.
3. Implement public-ID rotation, contact lookup, friend creation and friend retention end-to-end.
4. Add abuse protection beyond per-account lockout, including source/network controls at a trusted gateway layer, monitoring and alerting. Do not trust client-supplied forwarding headers as a source of identity.
5. Design an authenticated, end-to-end encrypted Signal identity backup/transfer. A PIN reset or successful Supabase login alone does not recover Signal private keys.
6. Migrate existing accounts and their Signal device/message references transactionally before removing the old Supabase Auth flow. Do not silently create a new identity for existing users.
7. Test registration, login, recovery, two-device key transfer and public-ID rotation on physical devices, proving existing friend edges and Signal sessions still point to the same internal account UUID.

This remains a draft foundation, not a production-ready identity system.