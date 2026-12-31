# Gost security and transport roadmap

## Part 3 — cryptographic identity
Use the upstream Signal `libsignal` implementation, not a home-grown cipher. Keep identity private material in platform secure storage. Next required work: durable transactional implementations of all Signal stores, signed and one-time prekey rotation, PQXDH session establishment, Double Ratchet send/receive, identity-change handling, safety-number/QR verification, and two-device interoperability tests.

## Part 4 — ciphertext transport
The relay must be an untrusted mailbox: it may route and temporarily retain ciphertext, but must never receive plaintext or private keys. Authenticate devices, enforce message-size and rate limits, use TLS, expire queued envelopes, and avoid logging message bodies or key material. Push notifications must contain no plaintext.

A transport adapter alone is not a deployed service. A real relay needs a configured backend, database schema, authentication, deployment secrets and integration tests. This repository does not yet contain a configured production backend.


## Account recovery

The proposed end-to-end Signal identity backup and recovery design is documented in [SIGNAL-KEY-RECOVERY.md](SIGNAL-KEY-RECOVERY.md). Implementation is intentionally blocked until the Signal stores are transactional and a consistent snapshot can be taken. A PIN reset must never be represented as restoration of Signal identity or sessions.


## Transactional Signal storage

The storage-layer requirements and migration gate are specified in [TRANSACTIONAL-SIGNAL-STORAGE.md](TRANSACTIONAL-SIGNAL-STORAGE.md). The current secure-storage adapters remain non-transactional; no database migration or cloud backup is enabled until the required atomicity and recovery tests pass.
