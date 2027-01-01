# Signal storage and protocol integration requirements

This document records the verified integration contract for `libsignal 9.1.1`. It is an implementation gate, not a claim that Gost currently provides end-to-end encryption.

The proposed native encrypted-storage stack and its remaining platform gates are described in [SIGNAL_STORAGE_ARCHITECTURE.md](SIGNAL_STORAGE_ARCHITECTURE.md). That architecture is a candidate only; it has not yet been implemented or validated on-device.

## Verified library flow

- Initialize `LibSignal.init()` once before using the library.
- Establish an outbound session with `SessionBuilder.processPreKeyBundle(remoteAddress, preKeyBundle)`.
- Use `SessionCipher.encrypt(remoteAddress, plaintextBytes)` and `SessionCipher.decrypt(remoteAddress, ciphertextMessage)`.
- A session is scoped to a `ProtocolAddress` (remote account name plus device ID).
- The six persistence interfaces are `SessionStore`, `IdentityKeyStore`, `PreKeyStore`, `SignedPreKeyStore`, `KyberPreKeyStore`, and `SenderKeyStore`.

## Non-negotiable storage invariants

1. **No in-memory stores for real conversations.** They lose the ratchet on process restart.
2. **Encrypt at rest.** Persist serialized Signal records only inside authenticated encrypted storage. Keep database and record-sealing keys in platform secure storage; do not put private keys or database keys in preferences or ordinary files.
3. **Durable-before-release.** A session update and all associated identity/prekey mutations must be durable before ciphertext is sent, and before decrypted plaintext is displayed or acknowledged. A successful Future from a store callback must mean the write is durable.
4. **Serialize the complete protocol operation per remote address.** Hold one shared per-address lock around the entire `SessionBuilder`, `SessionCipher.encrypt`, and `SessionCipher.decrypt` call. A lock inside an individual store callback is insufficient. A reusable `SignalOperationLocks` helper now exists in `lib/features/chat/data/signal_operation_locks.dart`; its unit tests cover same-device ordering, independent-device concurrency, and collision-safe keys. It is not yet wired into a session service, so this invariant is not yet enforced by the app.
5. **Atomicity.** Prefer one database transaction around each complete protocol operation so session, identity, and prekey updates commit together. The transaction context must be shared by all six store callbacks.
6. **Rollback detection.** At-rest encryption does not prevent backup/snapshot rollback. Bind the encrypted store to a marker in non-backed-up platform storage; if the marker is missing or mismatched, do not resume old ratchets. Require fresh sessions.
7. **Prekey consumption is durable.** One-time EC prekeys and one-time Kyber prekeys must not become available again after successful use. Distinguish Kyber one-time keys from last-resort keys, and persist replay-detection state for last-resort agreements. In v9.1.1, the Kyber store must durably track `(kyberPreKeyId, signedPreKeyId, baseKey)` and answer `false` for an already-seen agreement; do not throw from that callback.
8. **Identity changes are user-mediated.** A presented identity mismatch must be surfaced as a safety-number change. Never silently replace a previously trusted identity. Do not rely on `isTrustedIdentity` alone: the v9.1.1 ciphers enforce the stored-key comparison through `getIdentity`.
9. **Respect libsignal write ordering.** In libsignal 9.1.1, identity persistence precedes session persistence on pre-key session establishment and Whisper-message decryption. Keep that order when implementing custom orchestration, and still use an atomic transaction where possible; correct callback ordering alone does not make multiple store writes atomic.
10. **Store callbacks must not throw across the Rust bridge.** Validate and handle storage errors at a boundary that cannot corrupt protocol state; do not allow unhandled storage exceptions to cross the Rust bridge.
11. **Sender keys are secrets.** Serialized sender-key records are ratchet state and receive the same encryption, durability, and transaction guarantees as direct-message sessions.

## Relay contract verified from the deployed `gost-relay`

- Authenticated `PUT /v1/devices/me/bundle` publishes public identity/prekey material. Bundle key bytes are base64 strings; the server validates positive IDs, signed prekey signatures, and a maximum of 100 one-time prekeys.
- Authenticated `GET /v1/devices/{userId}/bundle` returns the public bundle and may atomically claim one one-time prekey. Use `claim_prekey=false` only when intentionally fetching without consuming one.
- Authenticated `POST /v1/messages` stores the supplied ciphertext string as an opaque envelope, up to 65,536 UTF-8 bytes. The relay does not validate Signal ciphertext provenance or parse its message type.
- Inbox retrieval is scoped to the authenticated recipient; acknowledgement deletes only a message belonging to that recipient.
- The deployed function also exposes `GET /v1/devices/{userId}/identity-history`; this endpoint is not yet integrated in the Flutter client.
- Never send plaintext to the relay. The typed Dart ciphertext wrapper is only an accidental-misuse guard; it cannot prove that a caller-created object contains genuine Signal output.

## Required implementation and test gates

- Implement all six stores on authenticated encrypted, transactional, durable storage, with platform-wrapped keys and a non-backed-up rollback marker.
- Add restart/reopen tests for identity, sessions, all prekey stores, and sender keys.
- Add failure-injection tests proving no ciphertext/plaintext is released when a durable commit fails.
- Add concurrency tests proving same-address encrypt/decrypt/session establishment is serialized and different addresses can proceed independently.
- Add one-time prekey and Kyber replay/consumption tests.
- Add identity-change/safety-number tests, plus two independent client interoperability tests covering first message, reply, out-of-order delivery, duplicate delivery, and restart between operations.
- Wire the chat UI so plaintext exists only on-device and only after successful authenticated decryption.
- Verify that relay requests contain only the versioned Signal ciphertext frame; add a test that inspects outgoing request bodies for absence of the input plaintext.

## Current status

Gost currently initializes libsignal, has a ciphertext-only relay transport, and includes a tested but not-yet-wired per-device operation-lock utility. It does not yet implement the stores, session lifecycle, encryption/decryption, or UI integration above. End-to-end encryption is **not active**. Do not use Gost for sensitive communication until all gates pass and the implementation receives security review.

## References

- [libsignal 9.1.1 package documentation](https://pub.dev/packages/libsignal)
- [SessionCipher API and durability/serialization contract](https://pub.dev/documentation/libsignal/latest/libsignal/SessionCipher-class.html)
- [SessionBuilder API](https://pub.dev/documentation/libsignal/latest/libsignal/SessionBuilder-class.html)
- [SessionStore durability and rollback contract](https://pub.dev/documentation/libsignal/latest/libsignal/SessionStore-class.html)
- [Upstream durable store reference implementation](https://github.com/djx-y-z/libsignal_dart/blob/v9.1.1/example_cli/lib/stores/durable_file_stores.dart) (reference only; its journal is not encrypted and is not production-ready)
