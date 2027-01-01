# Signal storage architecture decision record

**Status:** six encrypted stores and a host-tested Signal protocol service are implemented; not security-approved and not production-ready.  
**Scope:** Android and iOS first. Other Flutter targets need a separate threat model.

## Implemented foundation (not a completed store)

The branch now pins `sqlite3` 3.9.5 and `flutter_secure_storage` 11.2.0 in `pubspec.yaml` and enables the sqlite3 SQLCipher 4 native-asset hook. CI was moved from Flutter 3.38.4 to Flutter 3.50.4 after the former toolchain's pinned `meta` version made sqlite3 3.9.5 (which requires `hooks` 2.2 / `record_use` 1.x) impossible to resolve. It also contains `SignalStorageKeyProvider`, which provisions independent 32-byte database and record-sealing keys through `flutter_secure_storage`. Android uses Keystore-backed RSA-OAEP key wrapping with AES-GCM data encryption (compatible with the app's API 24 floor); iOS uses a non-synchronizable `first_unlock_this_device` Keychain item.

The branch also contains `SignalRollbackGuard` and a small native plugin: Android stores the marker under `Context.noBackupFilesDir` with a synced temporary write and atomic rename; iOS stores it as a non-synchronizable Keychain item with `AfterFirstUnlockThisDeviceOnly`. The marker has explicit provisioning (`P:`) and active (`A:`) states so a crash during first-install setup can resume safely before the runtime is exposed. Startup refuses if an active marker exists but the database has disappeared, if the database exists without a marker, if the marker is malformed, if an existing database has lost its platform keys, or if both database and marker are absent while platform key material remains. This catches restores that omit platform-excluded marker storage and unexpected database loss; it does not detect arbitrary same-device snapshots that restore the database while retaining the marker. Detecting those requires a monotonic marker update protocol tied to every committed ratchet operation.

The branch also contains `SignalEncryptedDatabase`: it applies the SQLCipher key before schema access, checks `PRAGMA cipher_version`, authenticates the key by reading the schema, sets WAL plus `synchronous=FULL`, and encrypts every record and metadata value with libsignal AES-256-GCM-SIV. Record AAD binds the ciphertext to its store and exact key. It has a connection-scoped active-transaction runner (not Dart Zone propagation) and a durable Kyber replay-tuple table. The six adapter classes are now present in `sqlcipher_signal_stores.dart`, including one-time versus last-resort Kyber handling.

The key provider deliberately fails closed if either key is missing or malformed, rather than silently generating replacement keys. Unit tests cover provisioning, repeat reads, partial provisioning, and malformed values. The database and six adapters are implemented and host tests cover store semantics, rollback, wrong keys, plaintext fixture absence, file-backed reopen, and a two-client libsignal round trip. Android/iOS build and device validation are still pending. The connection-scoped callback transaction bridge has passed the host native two-client test but still needs Android/iOS device validation, and same-device snapshot rollback detection still needs a monotonic marker protocol. Do not use this as production Signal storage until those gates pass.

## Why the upstream example is not production storage

The checked-in `libsignal-github-apk-build.zip` contains the exact libsignal Dart/Rust source, all six store interfaces, protocol tests, and `example_cli/lib/stores/durable_file_stores.dart`.

That example is useful for understanding the callback contract and restart behaviour, but its own header explicitly says it is not production-ready: the journal is plaintext, has no per-frame checksum/compaction, and does not provide platform-grade power-loss guarantees on Apple systems. It must not be copied as Gost's storage implementation.

## Implemented storage stack and remaining gates

The following stack is now present in the branch; the platform build and security gates below remain mandatory:

- **Database and transactions:** direct `sqlite3` FFI connection using the package's native-asset build hook. The current implementation owns the SQLCipher connection and schema directly; it does not use Drift.
- **Database encryption:** `sqlite3` 3.x with its SQLCipher 4 build hook:
  
  ```yaml
  hooks:
    user_defines:
      sqlite3:
        source: sqlcipher4
  ```

  Do not add `sqlcipher_flutter_libs`: its 0.7.0+eol release is a no-op for sqlite3 3.x. The old plugin is not the SQLCipher integration path for this stack.

  **Fail-closed runtime verification is mandatory.** The sqlite3 hook documentation warns that native-asset loading can silently fall back to the system SQLite. On every database open, verify that `PRAGMA cipher_version` returns a non-empty SQLCipher version before accessing any application table. If it is absent, fail startup and do not create or open a plaintext database. Add a native integration test on both Android and iOS that checks this pragma, verifies a wrong key fails to open the database, and confirms the encrypted file does not expose a known plaintext fixture. A successful build or a successful `PRAGMA key` statement alone is not proof that SQLCipher is active.

  **Licensing is also a release gate.** The sqlite3 hook docs note that SQLCipher has separate licensing terms and may link OpenSSL (including Android for SQLCipher 4). Review the exact bundled SQLCipher edition, OpenSSL obligations, and redistribution terms before shipping; do not assume the sqlite3 package's license covers the SQLCipher binary.
- **Platform key wrapping:** `flutter_secure_storage` for two independently generated 32-byte secrets (database key and record-sealing key). On Android, the implementation uses the default KeyStore-backed RSA-OAEP key wrapping with AES-GCM data encryption, preserving compatibility with the app's Android API 24 floor. On iOS, use a Keychain accessibility class with the `ThisDeviceOnly` property (the package exposes `KeychainAccessibility.first_unlock_this_device`). Do not use the plugin's web implementation as a native-equivalent security boundary.
- **Record sealing:** use libsignal's public `Aes256GcmSiv` primitive to seal every serialized Signal record before inserting it into the database. Use a fresh 12-byte nonce per write, a format-version prefix, and associated data reconstructed from the database slot (record kind plus exact key/id). Never derive AAD from untrusted fields inside the encrypted blob. SQLCipher protects the database file; record sealing provides authenticated slot binding as described by upstream libsignal.
- **Transactions:** each full libsignal operation must run against one transaction context shared by all six store adapters. The transaction must commit durably before `SessionCipher.encrypt` returns a ciphertext to the send layer or before decrypted plaintext is displayed/acknowledged. Dart Zones do not reliably cross libsignal's Rust-to-Dart FFI callback boundary. The database therefore exposes the active connection transaction to store callbacks through a connection-scoped active-transaction flag. `SignalProtocolService` is the supported entry point: it serializes the complete establish/encrypt/decrypt operation through one shared global operation lock and wraps it in one database transaction. The two-client native round-trip test has passed in host CI, including session establishment, pre-key message encryption, decryption, and durable one-time pre-key/Kyber consumption. Android/iOS device validation is still required. This design assumes exactly one `SignalStorageRuntime`/SQLCipher connection is active for the app; multiple independently opened runtimes against the same database are unsupported.
- **SQLite durability:** explicitly set and test a durable journal/synchronous configuration appropriate to the supported platform. A successful store Future must not resolve before the enclosing durable commit completes.

The package metadata reviewed lists sqlite3 3.9.5 and flutter_secure_storage 11.2.0. Flutter 3.38.4 could not resolve sqlite3 3.9.5 because its pinned `meta` conflicted with the native hooks dependency; CI was upgraded to Flutter 3.50.4 and the new dependency resolution/build is under validation.

The branch uses a small first-party native marker plugin: Android writes under `Context.noBackupFilesDir` with file and directory fsync plus atomic rename; iOS uses a non-synchronizable Keychain item with `AfterFirstUnlockThisDeviceOnly`. Startup fails closed if marker/database presence is inconsistent. Same-device snapshots restoring both DB and marker still require a monotonic marker protocol.

## Required rollback marker

Encrypted storage does not detect a restored backup or snapshot. The database must be bound to a device-local marker that is not restored with the database:

- Android: marker in the app's `no_backup` directory, separate from the encrypted database.
- iOS: marker in a Keychain item whose accessibility is `ThisDeviceOnly`.

If the marker is missing, mismatched, or cannot be read, the client must not resume the old ratchet state. It must fail closed and establish fresh sessions after an explicit recovery/reset flow. The native plugin is implemented, but its Android/iOS builds and on-device backup/restore behaviour still need verification.

## Signal-specific data and behaviour

All six v9.1.1 stores are required:

1. `SessionStore`: serialized Double Ratchet records. Every update and delete must be durable.
2. `IdentityKeyStore`: local identity key pair, registration ID, and remote identities. Persist the remote identity before session state can be acted upon; a missing identity write silently reopens trust-on-first-use.
3. `PreKeyStore`: persist one-time prekeys and durably consume them on use.
4. `SignedPreKeyStore`: retain old signed prekeys for a documented decryption grace period; deletion is durable.
5. `KyberPreKeyStore`: remember whether a key is one-time or last-resort. One-time keys must stop being served after use. Persist the full replay-detection tuple `(kyberPreKeyId, signedPreKeyId, baseKey)` for last-resort agreements; return `false` for an already-seen agreement rather than throwing across the Rust callback boundary.
6. `SenderKeyStore`: serialized group sender-key records are secret ratchet state and receive the same encryption, durability, and transaction guarantees.

The complete `SessionBuilder` / `SessionCipher` operation must be serialized. Current shared SQLite connection transactions require a global lock across remote addresses; store-level locks are insufficient. Identity mismatch handling must branch on `LibSignalErrorCode.untrustedIdentity`, preserve the old trusted key, and require explicit user verification before changing it.

## Remaining validation gates before production use

- [x] Resolve sqlite3 3.9.x/SQLCipher hook and flutter_secure_storage versions with Flutter 3.50.4; CI dependency resolution and host tests pass.
- [ ] Prove SQLCipher is the library actually loaded on Android and iOS; assert that a wrong key cannot open the database.
- [ ] Prove encrypted database and sealed record blobs contain no plaintext serialized Signal material.
- [ ] Prove the platform key is not stored in ordinary preferences/files and cannot be restored onto a different device.
- [ ] Add a monotonic non-backed-up marker update protocol to detect same-device database snapshots, and validate backup/restore behaviour on Android and iOS.
- [ ] Extend failure-injection to prove no ciphertext/plaintext is released when a durable commit fails; the host two-client test currently verifies the Rust callback transaction path.
- [ ] Demonstrate restart/reopen and ratchet continuation for every store.
- [ ] Test one-time EC and Kyber consumption, last-resort Kyber replay rejection, identity-change rejection, and concurrent same-address operations.
- [ ] Verify Android and iOS native builds and on-device storage, Keychain/Keystore, backup/restore, and crash recovery. Android JVM target mismatch was corrected and is being rechecked; iOS workflow is queued.

`SignalStorageRuntime` is now opened after authentication and the chat surface is blocked if SQLCipher/platform key/rollback validation fails. `SignalProtocolService` still is not wired into conversation message flow or relay lifecycle. Until the remaining gates pass, no production E2E claim is made.

## Sources reviewed

- Upstream libsignal 9.1.1 source in the repository archive, including `lib/src/stores/*`, `lib/src/protocol/session_builder.dart`, `lib/src/protocol/session_cipher.dart`, `example_cli/lib/stores/durable_file_stores.dart`, and `SECURITY.md`.
- [libsignal 9.1.1 package source](https://github.com/djx-y-z/libsignal_dart/tree/v9.1.1)
- [Drift supported platforms](https://drift.simonbinder.eu/platforms/)
- [sqlite3 v3 upgrade and SQLCipher hook configuration](https://github.com/simolus3/sqlite3.dart/blob/main/UPGRADING_TO_V3.md)
- [sqlite3 3.9.5 package metadata](https://pub.dev/packages/sqlite3/versions/3.9.5)
- [flutter_secure_storage 11.2.0 documentation](https://pub.dev/packages/flutter_secure_storage)
