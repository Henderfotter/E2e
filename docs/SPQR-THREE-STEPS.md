# Gost + Signal SPQR integration (three steps)

## Key finding: SPQR is already inside libsignal 9.1.1

Gost pins `libsignal: ^9.1.1`. The 9.1.1 package changelog records
libsignal v0.110.0 and SPQR v1.7.1. The package's documented
`SessionCipher.encrypt/decrypt` API runs the Double Ratchet with SPQR
internally. The app must therefore use the supported SessionCipher API and
persist its SessionRecord correctly; it must not bolt on a second independent
SPQR crate or invent a parallel KDF.

## Step 1 — Prove the existing integrated path

- Keep the existing PQXDH setup and SessionCipher path.
- Extend the two-party round-trip test to inspect ordinary Signal messages'
  SPQR ratchet header and verify decryption in both directions.
- Keep the relay envelope opaque: it transports serialized ciphertext only.

Acceptance: Flutter test passes with two independent Signal clients, and both
directions carry SPQR data after session establishment.

## Step 2 — Durable SPQR session state (implementation started)

- SPQR state is part of libsignal's serialized SessionRecord. Store the entire
  record without splitting or rewriting its cryptographic fields.
- Implemented: serialized SessionRecord values (including SPQR state) are
  stored in a SQLCipher database. Each storeSession call uses a SQLite
  transaction, synchronous=FULL, and commits before returning.
- Implemented: the database password is generated randomly and stored in
  platform secure storage. If the database exists but the password is missing,
  startup fails closed rather than replacing the key.
- Remaining: identity/pre-key records still use separate secure-storage
  callbacks; cross-store atomicity and rollback detection are not complete.
- Add backup/restore rollback detection, per-address operation serialization,
  crash/restart tests, and tests for corrupted/out-of-range SPQR state.
- Preserve the current serverless Supabase relay; it sees only ciphertext.

Acceptance still pending: verify process-death/restart on Android, detect
restored/rolled-back backups, test invalid stored state, and make the full
identity/pre-key/session transition crash-safe.

## Step 3 — Release hardening

- Test real Android devices in both directions, including delayed, duplicated,
  reordered and missing messages.
- Verify downgrade rejection and PQ ratchet progression through supported
  libsignal APIs; do not parse unauthenticated headers as proof of identity.
- Complete independent security review, licensing review, recovery policy,
  and a reproducible signed APK release.

Acceptance: two-device, persistence, rollback and security tests pass before
production release.

## Licensing and security

The Dart `libsignal` package is distributed under its own declared terms and
bundles upstream Signal code and dependencies. Its changelog identifies SPQR
1.7.1 as AGPL-3.0-only. Review the package's complete license and third-party
notices for the actual distributed artifact before shipping; do not add a
second direct SPQR dependency without a clear reason.

SPQR is part of the cryptographic protocol, not a feature implemented by
Supabase. Supabase remains a ciphertext mailbox only.
