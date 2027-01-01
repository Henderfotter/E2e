# Gost

Gost is a privacy-focused chat app being rebuilt with Flutter and Supabase.

## Current development status

- Dark Gost interface with a chat list and conversation screen.
- Supabase-backed account registration and PIN login through the `gost-accounts` Edge Function.
- A recovery key is displayed during registration before the app establishes the signed-in session.
- Sign-out and an authentication gate are implemented.
- GitHub Actions runs Flutter analysis, widget tests, generates Android project scaffolding, and builds Android debug/release APKs.
- A typed, authenticated Flutter transport client models the relay's public Signal bundle, encrypted message envelope, inbox, and acknowledgement endpoints. Outbound messages require a typed libsignal ciphertext object and use a versioned wire frame; libsignal's explicit plaintext-content message type is rejected. This is a guard against accidental raw-string sends, not proof that arbitrary caller-supplied bytes were cryptographically produced.
- The Flutter transport calls authenticated `gost-relay` subroutes directly over HTTPS using the current Supabase session. It supports public Signal bundle publication/retrieval, ciphertext inbox/send, and acknowledgement. This is transport only; it is not wired into the screens or a Signal implementation.
- The repository's `libsignal-github-apk-build.zip` contains the Dart/Rust bridge source matching upstream `libsignal` 9.1.1. The app declares that package and initializes its native library at startup. The package is AGPL-3.0; distribution and third-party notice obligations need review before release.
- A per-device operation-lock utility and unit tests exist, but no chat/session service invokes it yet.

## Not implemented yet

- The chat list and conversation screen still use local demo data.
- The Flutter app does not yet generate and persist Signal identity/prekeys, establish Signal sessions, or encrypt/decrypt messages.
- The six durable Signal stores, encrypted transactional storage, platform key protection, rollback detection, safety-number flow, and identity-change handling are not implemented.
- Production end-to-end encryption, multi-device recovery, interoperability testing, and independent security review remain outstanding.

## Signal storage implementation gate

The verified libsignal 9.1.1 APIs, deployed relay contract, ratchet durability/serialization rules, Kyber replay handling, and required test gates are documented in [docs/SIGNAL_STORAGE_REQUIREMENTS.md](docs/SIGNAL_STORAGE_REQUIREMENTS.md).

A proposed Android/iOS storage stack and its validation gates are recorded in [docs/SIGNAL_STORAGE_ARCHITECTURE.md](docs/SIGNAL_STORAGE_ARCHITECTURE.md). It is an architecture candidate only; dependencies have not yet been added and no storage implementation is claimed.

## Security status

Do not use Gost for sensitive communication yet. The current UI and account flow are development foundations, not a production-secure messenger. End-to-end encryption must not be described as active until Signal session management, local key protection, encrypted transport, and interoperability tests have been implemented and reviewed.

## Development

Run locally with:

```sh
flutter pub get
flutter analyze
flutter test
```

The CI workflows generate Android platform files before building APKs because this repository currently tracks the Flutter application source without checked-in platform scaffolding. Both Android build workflows set the minimum SDK to 24 for libsignal.
