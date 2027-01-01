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
4. **Serialize the complete protocol operation.** Hold one shared operation lock around the entire `SessionBuilder`, `SessionCipher.encrypt`, and `SessionCipher.decrypt` call. The current SQLCipher implementation uses one connection-scoped transaction flag because Rust FFI callbacks do not preserve Dart Zones. Consequently all protocol operations sharing that connection are globally serialized (including different remote addresses). `SignalStorageRuntime` shares one `SignalOperationLocks` instance among its `SignalProtocolService` instances. Multiple independently opened runtimes on the same database are unsupported.
5. **Atomicity.** Prefer one database transaction around each complete protocol operation so session, identity, and prekey updates commit together. The transaction context must be shared by all six store callbacks.
6. **Rollback detection.** Android stores a marker in `noBackupFilesDir`; iOS stores a non-synchronizable Keychain item with `ThisDeviceOnly` accessibility. Startup fails closed if the database exists without a marker, the marker is malformed, or the marker exists while the database is missing. This does not detect same-device snapshots that restore both database and marker; a monotonic marker protocol is still required.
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

## Remaining implementation and test gates

- Wire `SignalProtocolService` into actual chat conversations; the app now opens and validates `SignalStorageRuntime` after authentication and blocks the chat surface if secure storage fails, but conversations do not yet invoke the protocol service.
- Implement local prekey generation/rotation, signed-prekey and Kyber publication, and authenticated relay bundle lifecycle.
- Add identity-change/safety-number UX. `isTrustedIdentity` must never silently replace an existing identity.
- Add failure-injection proving no ciphertext/plaintext is released when a durable commit fails.
- Add restart/reopen tests for all six stores (current tests cover file-backed DB metadata/record persistence, individual store semantics, and two-client setup; broader restart coverage is still needed).
- Add independent-client interoperability for replies, out-of-order delivery, duplicate delivery, and restart between operations.
- Add a monotonic rollback marker protocol to detect same-device snapshots that restore both database and marker.
- Verify Android/iOS native builds and on-device persistence, Keychain/Keystore behaviour, backup/restore handling, and crash recovery.
- Review SQLCipher/OpenSSL and libsignal AGPL-3.0 distribution obligations before release.
- Verify outgoing relay request bodies contain only the versioned Signal ciphertext frame; never send plaintext.

## Current status

Implemented on `feature/new-gost-interface`:
- SQLCipher 4 with fail-closed `PRAGMA cipher_version` verification, wrong-key rejection, WAL/FULL synchronous mode, and authenticated per-record AES-256-GCM-SIV sealing with slot-bound associated data.
- Independent database and record-sealing keys in platform secure storage. Partial key provisioning fails closed.
- All six libsignal stores backed by encrypted SQLCipher records, including durable EC one-time prekey removal, Kyber replay tuple tracking, one-time/last-resort Kyber distinction, and sender-key storage.
- `SignalProtocolService` wraps session establishment, encryption, and decryption in a shared transaction and global operation lock. The transaction bridge uses a connection-scoped active flag rather than relying on Dart Zones across Rust FFI callbacks.
- Host tests cover store semantics, SQLCipher wrong-key rejection, plaintext fixture absence, rollback, file-backed reopen persistence, and a two-client session establishment/encrypt/decrypt round trip through Rust callbacks.
- Device-local install marker implemented for Android and iOS with provisioning/active states, fail-closed missing/malformed marker checks, and safe recovery from interrupted first-install provisioning. Startup also refuses missing databases with an active marker, missing keys for an existing database, or missing DB+marker while platform keys remain.

Not yet complete or production-approved:
- The app opens `SignalStorageRuntime` after authentication and blocks chats if secure storage cannot open. Conversation screens still do not call `SignalProtocolService`; E2E is not active in conversations.
- Same-device snapshots restoring both DB and marker are not detected.
- Android/iOS workflow builds and on-device validation are pending; JVM target mismatch in the Android marker plugin has been corrected and is being rechecked.
- The full session lifecycle, key publication/rotation, identity-change verification UI, failure-before-release guarantees, multi-scenario interop tests, and legal review remain outstanding.

**Do not use Gost for sensitive communication yet. No production E2E claim is made.**

## References

- [libsignal 9.1.1 package documentation](https://pub.dev/packages/libsignal)
- [SessionCipher API and durability/serialization contract](https://pub.dev/documentation/libsignal/latest/libsignal/SessionCipher-class.html)
- [SessionBuilder API](https://pub.dev/documentation/libsignal/latest/libsignal/SessionBuilder-class.html)
- [SessionStore durability and rollback contract](https://pub.dev/documentation/libsignal/latest/libsignal/SessionStore-class.html)
- [Upstream durable store reference implementation](https://github.com/djx-y-z/libsignal_dart/blob/v9.1.1/example_cli/lib/stores/durable_file_stores.dart) (reference only; its journal is not encrypted and is not production-ready)
