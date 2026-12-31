# Part 3 — Signal identity foundation

This branch adds the upstream `libsignal` Dart bindings and a first secure identity vault.

## Included
- `libsignal: ^9.1.1` — Signal's native libsignal implementation through Dart bindings.
- `flutter_secure_storage` for the local identity key pair and registration ID.
- Identity creation on first launch, and reload on later launches.
- Explicit failure if the saved identity is damaged. The app does not silently rotate identity keys.

## Not yet production-ready
This is **not yet a complete Signal conversation implementation**. Session, identity-trust, signed-prekey, one-time-prekey and Kyber-prekey stores must all be durably persisted with atomic ordering before any real session can be used. The library's in-memory stores are not safe for real conversations because a restart can roll the Double Ratchet backwards. No key directory, authenticated prekey upload, safety-number verification UI, or encrypted chat UI is connected yet.

Do not put private keys, session records or plaintext messages in SharedPreferences. Do not send real messages until the durable stores and peer-to-peer interoperability tests are complete.
