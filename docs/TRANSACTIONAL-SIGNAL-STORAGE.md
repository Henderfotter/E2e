# Transactional Signal storage

## Status

The profile-scoped vault currently stores one AES-256-GCM authenticated envelope per profile, inside the Android vault file protected by the hardware-backed Android Keystore device secret. `ProfileScopedSecureStorage` now supports an account-wide transaction callback: Signal store callbacks stage changes in memory and persist one complete authenticated envelope at commit. Exceptions discard staged changes. `SignalMessagingService` requires this transactional interface and fails closed if a non-transactional store is supplied. Local identity creation, pre-key pool creation and post-restore pre-key rotation also run through the transaction coordinator. A previously saved remote identity key cannot be silently replaced; a changed key requires an explicit verification/recovery path.

This is an interim atomicity improvement, **not SQLCipher** and not a completed database migration. It still rewrites the profile envelope for each committed Signal operation and does not provide database-level query isolation. The SQLCipher migration below remains a separate production hardening item. Do not claim cloud backup or rollback protection is complete.

## Requirements

1. A successful libsignal operation commits all of its local state changes together, or commits none of them.
2. Concurrent operations for the same local Signal account are serialized. This includes session establishment, encryption, decryption, pre-key consumption, identity changes, and sender-key distribution.
3. The application never exposes a partially migrated or partially restored store.
4. Database contents are encrypted at rest using a vetted SQLCipher-backed SQLite implementation. The random database key is generated on-device and stored in Android Keystore-backed secure storage; it is never derived from the login PIN.
5. The encrypted database is excluded from Android cloud/device backup unless the separately designed end-to-end backup process is explicitly used.
6. Existing key/value records are not deleted until migration is verified and the new database has been opened and validated on a subsequent launch.

## Storage model

Use one encrypted SQLite database per stable internal Gost account UUID. Preserve the existing hardware-backed vault key and AES-GCM profile protection during migration; never replace the vault key or regenerate a Signal identity when the database key is unavailable. Store serialized libsignal records as opaque byte arrays; do not reinterpret or transform cryptographic record formats.

Suggested tables:

### `store_records`

- `kind TEXT NOT NULL`: one of `identity_local`, `registration_id`, `session`, `remote_identity`, `prekey`, `signed_prekey`, `kyber_prekey`, `kyber_replay_marker`, `sender_key`.
- `record_key TEXT NOT NULL`: canonical address/key ID/distribution ID, encoded unambiguously.
- `record_value BLOB NOT NULL`: serialized record or fixed-width scalar representation.
- `updated_at INTEGER NOT NULL`.
- Primary key: (`kind`, `record_key`).

### `store_metadata`

- `key TEXT PRIMARY KEY`.
- `value BLOB NOT NULL`.

Contains schema version, stable account UUID, store generation, migration state, and integrity metadata. Never put the PIN or recovery key here.

### `backup_state`

- `singleton INTEGER PRIMARY KEY CHECK(singleton = 1)`.
- `generation INTEGER NOT NULL`.
- `last_successful_backup_at INTEGER`.
- `snapshot_digest BLOB`.

This table is local coordination metadata only; the server must separately enforce monotonic backup generations.

## Transaction boundary

Every top-level libsignal state transition runs through one serialized transaction coordinator:

- Acquire the account-wide async mutex.
- Begin a SQL transaction.
- Make the transaction-scoped database executor available to every store callback invoked by libsignal.
- Run exactly one top-level libsignal operation (for example process PreKeyBundle, encrypt, decrypt, or process incoming pre-key message).
- Commit only after the operation and all awaited store callbacks succeed.
- On any exception, roll back and rethrow.
- Release the mutex in a finally block.

Store callbacks must never open nested transactions or fall back to a second database connection while an operation is active. The coordinator must reject re-entrant top-level operations rather than deadlock. Tests must prove that a decrypt which consumes a one-time pre-key and advances a ratchet either persists both changes or neither.

A single global queue per account is the safest first implementation. Per-contact queues can be considered only after proving that operations touching shared identity/pre-key state cannot race.

## Migration from secure key/value storage

1. Stop starting network polling and disable send/receive while migration runs.
2. Generate a fresh random SQLCipher database key; save it in platform secure storage.
3. Create the encrypted database and schema in a temporary location.
4. Read and copy all known Signal keys and values, preserving exact serialized bytes and canonical key mapping.
5. Validate every copied record by deserializing it with the matching libsignal record type. Validate identity pair, registration ID, signed pre-key, Kyber pre-key, one-time pre-key IDs, sessions, remote identities, replay markers, and sender keys.
6. Write a migration-complete marker and account UUID inside the same database transaction.
7. Close and reopen the database using the Keystore-held key; repeat validation.
8. Only after a later successful launch may legacy keys be retired. Until then, preserve a rollback copy and never generate a replacement identity because migration failed.

The migration must be idempotent and recover safely from process death at every step. A half-written database is quarantined; it must not be activated.

## Snapshot contract for future backup

Expose a single `createConsistentSnapshot()` operation from the store layer. It must acquire the same account-wide mutex, open a read-consistent transaction, serialize the complete required record set plus schema/account/generation metadata, and return a self-contained byte snapshot. The caller must not enumerate database files or individual secure-storage keys directly.

Restore must import into a newly created isolated encrypted database, validate all records, and atomically switch the active database pointer only after validation succeeds. Never merge a restored ratchet state into a live database.

## Required tests

- A forced exception after each individual store write causes a full rollback.
- Two concurrent encrypt/decrypt/session operations cannot interleave their writes.
- A one-time pre-key cannot be consumed twice after restart.
- A process termination during migration leaves the old store usable and does not create a new identity.
- Reopening the encrypted database preserves identity, sessions, pre-keys, trust records, replay markers, and sender keys.
- Wrong database key fails closed without overwriting or regenerating Signal identity.
- Snapshot creation blocks state mutation and returns a consistent set.
- Restore failure leaves the previously active database unchanged.
- Database files and key material are excluded from platform backup unless encrypted backup is intentionally enabled.

## Implementation gate

Do not implement cloud backup until this store layer, migration tests, and two-device Signal interoperability tests pass. Do not deploy a database or backup schema as a substitute for the client-side transaction guarantees.
