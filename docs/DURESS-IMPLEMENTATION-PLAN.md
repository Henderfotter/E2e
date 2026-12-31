# Gost Duress implementation — three delivery parts

This plan is deliberately staged. No destructive operation is enabled until the local vault, recovery path, and server-side behavior have independent tests.

## Product decision

Gost will have three distinct credentials and actions:

- **Primary PIN:** opens the real Gost profile.
- **Duress PIN:** opens a fully separate local decoy profile. It must not activate the real Supabase account, Signal identity, relay polling, or real chat database.
- **Panic action/PIN:** immediately shields the UI and starts the separately confirmed emergency-wipe workflow. It must not be a one-tap irreversible account deletion.

A separate **Safety Recovery Key** is the only way to recover after a completed panic wipe. It is not the normal login PIN, not the Signal identity key, and never stored by the server in plaintext. It must unlock a client-side encrypted recovery package. Until that package exists and has passed restore tests, panic wipe remains disabled.

The reference project `dsidxavekko/duress-vault` is Apache-2.0 OR MIT and explicitly warns that its 0.1 specification is draft and not externally audited. Its Rust vault is designed for wallet profiles, not networked chat accounts. We will reuse its design/API only after building and reviewing the native artifacts; we will not copy its demo or claim its security properties automatically transfer to Gost.

## Part 1 — Local duress foundation (current work)

**Goal:** safe, testable application boundary before any destructive action.

- Define an opaque vault/session interface. Application code must not ask the vault whether a session is primary or decoy.
- Enforce one session lifecycle: unlock, use, close/wipe in `finally`; lock on background, timeout, and navigation away.
- Define strict profile isolation: decoy data is local-only and cannot initialize the real Supabase/Signal runtime.
- Add unit tests for session disposal on success/error/cancellation, wrong PIN behavior, and decoy isolation.
- Add CI checks for Dart analysis and tests.
- No panic wipe, remote account deletion, or backup restore in this part.

**Exit gate:** CI green; tests prove no real network/runtime bootstrap occurs for the decoy path; Android emulator lifecycle test passes.

## Part 2 — Panic + Safety Recovery

- Integrate the reviewed native duress-vault Rust core and platform-bound device secret (Android Keystore first; iOS Secure Enclave/Keychain path separately).
- Add panic PIN/action that opens the decoy and wipes only the local real-profile vault atomically.
- Add a separately generated 256-bit Safety Recovery Key and a versioned client-side encrypted recovery envelope (AEAD, account-bound AAD, monotonic generation).
- Add server endpoints that store ciphertext only; never let a panic call delete a server account automatically.
- Add recovery workflow that restores and verifies Signal identity before activating the real profile.
- Panic wipe stays disabled until two-device restore tests and failure-injection tests pass.

**Exit gate:** wrong recovery key, tampered backup, stale generation, interrupted wipe/restore, and wrong-account tests all fail closed; restore succeeds on a second physical device.

## Part 3 — Product integration and hardening

- Settings/setup UX, decoy profile creation, panic confirmation, recovery-key backup check.
- Lock-screen/quick panic entry, app-switcher privacy, screenshot/clipboard/keyboard controls where supported.
- Timing and behavior checks across real/decoy/wrong/panic unlocks; no profile-specific logs, analytics, push, or network traffic.
- Account revocation and mailbox handling designed separately from local wipe; retain friend edges and public Gost ID semantics where intended.
- Android + iOS builds, accessibility review, abuse controls, documentation, independent security review and release checklist.

**Exit gate:** full device matrix and external security review. Do not market the feature as forensic erasure or guaranteed plausible deniability.

## Non-negotiable safety rules

1. A one-tap panic button must first shield/lock; destructive wipe is a separate action with explicit setup and recovery checks.
2. Never claim a local wipe deletes copies, screenshots, recipient devices, server logs, OS backups, or previously exported data.
3. Do not delete the Supabase Auth user as part of local panic. Remote account deletion is a separate, authenticated, recoverable operation and can destroy friend/account continuity.
4. The Safety Recovery Key must not be recoverable from the PIN. The server stores only authenticated ciphertext.
5. If device-bound vault material is missing or hardware storage errors, fail closed without generating a replacement key over an existing vault.
6. No destructive feature is enabled by documentation or UI alone; the implementation and test gates must pass first.
