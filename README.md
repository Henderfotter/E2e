# Gost

Gost is a privacy-focused chat app being rebuilt with Flutter and Supabase.

## Current development status

- Dark Gost interface with a chat list and conversation screen.
- Supabase-backed account registration and PIN login through the `gost-accounts` Edge Function.
- A recovery key is displayed during registration before the app establishes the signed-in session.
- Sign-out and an authentication gate are implemented.
- GitHub Actions runs Flutter analysis, widget tests, generates Android project scaffolding, and builds Android APKs.
- On commit `ba9c73acebfde1d3728c094255248682f2b66477`, Flutter analysis, widget tests, Android debug APK build, and Android release APK build all passed. The release workflow uploaded its APK artifact.

## Not implemented yet

- The chat list and conversation screen still use local demo data.
- A typed, authenticated Flutter transport client now models the relay's public Signal bundle, encrypted message envelope, inbox, and acknowledgement endpoints. Outbound messages require a typed libsignal ciphertext object and use a versioned wire frame; libsignal's explicit plaintext-content message type is rejected. Contract tests cover framing and rejection. This is a guard against accidental raw-string sends, not proof that arbitrary caller-supplied bytes were cryptographically produced.
- The transport client is not yet wired into the screens or a Signal implementation. The Flutter app does not yet generate/persist Signal identity and prekeys, establish Signal sessions, or encrypt/decrypt messages.
- The Flutter transport now calls the authenticated `gost-relay` subroutes directly over HTTPS using the current Supabase session. It supports public Signal bundle publication/retrieval, ciphertext inbox/send, and acknowledgement. This is transport only; it is not wired into the screens or a Signal implementation.
- The repository's `libsignal-github-apk-build.zip` contains the Dart/Rust bridge source matching upstream `libsignal` 9.1.1. The app now declares that package and initializes its native library at startup. The package is AGPL-3.0; distribution and third-party notice obligations need review before release.
- Production end-to-end encryption, durable encrypted stores for all six Signal store interfaces, serialized ratchet transactions, identity verification, multi-device recovery, and interoperability/security testing remain outstanding. The typed relay wrapper does not activate encryption or prove ciphertext provenance.

## Signal storage implementation gate

The verified libsignal 9.1.1 API, deployed relay contract, ratchet durability/serialization rules, rollback handling, and required test gates are documented in [docs/SIGNAL_STORAGE_REQUIREMENTS.md](docs/SIGNAL_STORAGE_REQUIREMENTS.md). This is an implementation specification, not an E2E feature claim.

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
