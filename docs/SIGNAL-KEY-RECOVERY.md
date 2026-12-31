# Gost Signal identity backup and recovery

## Goal

A new phone must be able to resume the same Gost account and Signal cryptographic identity without asking the server to decrypt or generate private Signal material. A PIN reset or successful Supabase login alone is not Signal recovery.

## Current implementation boundary

The current client stores the Signal identity key pair, registration ID, pre-key records, sessions, remote identities, sender-key records, and local encrypted conversation history in platform secure storage. These stores are not yet transactional. The app does not currently have an export/import or cloud-backup flow for this material.

The account recovery endpoint currently authenticates with the recovery key over TLS. Therefore, do not claim that the server never receives the recovery key. The backup encryption key can be derived locally and must never be uploaded, but recovery authentication itself needs a separately reviewed protocol (prefer a standardized PAKE such as OPAQUE) before claiming resistance to a compromised application server.

## Proposed backup envelope (version 1)

- Generate a fresh 16-byte random salt and 12-byte AES-GCM nonce for each backup.
- Derive a 256-bit encryption key on-device from the user's 256-bit recovery key using HKDF-SHA-256, with a fixed versioned context string and the random salt.
- Encrypt the complete, consistent snapshot with AES-256-GCM. Bind the format version, stable internal account UUID, and backup generation number as authenticated additional data (AAD).
- Store only the envelope (format version, salt, nonce, ciphertext, authentication tag, generation, and creation time) on the server. Never upload the recovery key, derived encryption key, plaintext snapshot, or unencrypted private key material.
- Reject an envelope if the account UUID, format version, generation, authentication tag, or required key records do not validate.

## Snapshot contents

The snapshot must include all state needed to resume the same cryptographic identity:
- Signal identity key pair and registration ID.
- Current signed pre-key and Kyber pre-key records, including IDs and timestamps.
- Remaining one-time pre-key private records and a consistent public pre-key manifest.
- All active Double Ratchet session records.
- Trusted remote identity records and sender-key records.
- Replay/consumption markers required by the libsignal store.
- Local encrypted conversation history, if the product promises history restoration.

The snapshot must be created while all cryptographic operations are quiesced and the stores are transactionally consistent. Do not copy a live collection of individual secure-storage keys while send/receive or pre-key consumption is running. The current storage adapters do not yet provide this guarantee; implementing a transactional durable store is a prerequisite.

## Server-side anti-rollback and concurrency

- Store one current encrypted backup per stable internal account UUID, not per public Gost ID.
- Increment a monotonic generation with a database transaction / compare-and-swap. Never accept a client-selected lower or reused generation.
- Publish a new envelope atomically only after client-side encryption completes and server-side validation of metadata succeeds.
- Restore only the latest generation. Do not permit a client to overwrite a newer backup with an older snapshot.
- Track restore/claim events and rate-limit them. A backup restore must not silently create a new Signal identity.
- Public Gost ID rotation must not change the backup owner or friend edges.

## New-phone restore sequence

1. Authenticate/recover the stable account using a reviewed recovery-authentication protocol.
2. Fetch the latest encrypted envelope for that internal account UUID.
3. Derive the decryption key locally from the recovery key; decrypt and authenticate AES-GCM before parsing any snapshot data.
4. Validate account binding, format version, generation, required records, and consistency constraints.
5. Restore into an isolated temporary store. Verify every record can be deserialized before atomically activating it.
6. Only then activate the existing Signal identity and publish fresh public pre-keys according to the pre-key lifecycle rules.
7. Keep the old device/session state untouched until restore succeeds. Never silently regenerate an identity when a restore fails.

## Required tests before implementation is enabled

- Wrong recovery key and modified ciphertext fail authentication without changing local state.
- A backup for a different internal account UUID cannot be restored.
- Concurrent backup uploads cannot roll the generation backward.
- Interrupted export/import leaves the previous usable state intact.
- A restored device can decrypt a message sent before backup and exchange new messages with an existing contact.
- Restoring a backup does not cause a duplicate one-time pre-key to be accepted or a consumed key to be reused.
- The friend list and safety-number identity remain stable after public Gost ID rotation.
- Device-loss and recovery scenarios are tested on two physical Android devices.

## Explicit non-goals

- The server must not hold plaintext Signal private keys.
- The PIN is not an encryption key and must not be used directly to encrypt backups.
- A recovery key reset is not proof that Signal sessions have been restored.
- Do not market cloud backup as end-to-end secure until the client encryption, anti-rollback, transactional snapshot, and independent security review are complete.

## Implementation order

1. Replace key-value Signal stores with a transactional encrypted database and serialize cipher operations per account/address.
2. Add a backup snapshot interface over that transactional store.
3. Implement and test the versioned AES-GCM/HKDF envelope locally, without server integration.
4. Add authenticated encrypted-backup storage with monotonic generations and anti-rollback checks.
5. Review recovery authentication separately (standardized PAKE preferred).
6. Complete physical two-device restore/interoperability tests and an independent security review.
