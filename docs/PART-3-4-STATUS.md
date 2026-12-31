# Parts 3–4 status

| Area | Implemented | Still required |
|---|---|---|
| Signal identity | libsignal dependency; identity generation and reload via secure storage | Durable transactional session/prekey/identity-trust stores |
| Signal sessions | Not connected to chat UI | PQXDH setup, Double Ratchet encrypt/decrypt, safety-number verification and two-device tests |
| Transport | Ciphertext envelope and authenticated HTTPS client | Deployed relay backend, database, auth/token issuer, inbox delivery, expiry/rate limits |
| App integration | App initializes local Signal identity | Send/receive pipeline, push, offline retry and end-to-end integration tests |

The app is not yet a complete end-to-end encrypted messenger. No production APK or protocol interoperability is claimed until CI builds and tests pass.
