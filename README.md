# Gost E2E

This repository is the starting point for rebuilding the Gost chat application as a new Flutter project.

## Current status

- The repository currently contains the `libsignal_dart` package archive and a GitHub Actions workflow for building its example APK.
- The example APK is **not** the Gost application.
- The original Gost Flutter source code has not been recovered. The existing APK can be used as a visual and behavioral reference, but it cannot reliably recreate the original source project.
- The next development step is to create a new Flutter app and integrate the Signal Protocol through `libsignal_dart`.

## Security status

End-to-end encryption must not be described as production-ready until identity and prekey management, session establishment, secure local key storage, encrypted message transport, and interoperability tests have been implemented and reviewed.

## Android build

The current GitHub Actions workflow builds the `libsignal_dart` example app. It does not yet build a Gost replacement app.