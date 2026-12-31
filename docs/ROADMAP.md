# Gost rebuild roadmap
Four staged deliverables.

## Part 1 — Foundation
- Flutter app structure and dark theme.
- Chat list and conversation UI.
- In-memory demo messages only.

## Part 2 — Local app features
- Persistent local data and settings.
- Contact and conversation management.
- Input validation and tests.

## Part 3 — Signal Protocol
- Integrate supplied libsignal_dart bindings.
- Identity keys, signed prekeys, one-time prekeys and sessions.
- Secure local key storage and protocol lifecycle tests.
- No production-ready E2EE claim until reviewed and tested.

## Part 4 — Messaging backend and release
- Authenticated relay storing/forwarding ciphertext only.
- Delivery state, attachments and push-notification design.
- Interoperability tests, Android release build and security review.

**Security note:** Part 1 is a UI prototype. It does not send network messages or provide end-to-end encryption.
