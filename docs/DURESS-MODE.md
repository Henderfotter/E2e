# Gost Duress Mode — design and implementation plan

Status: design only; no destructive behaviour is enabled.

## Reference implementation review

The project [dsidxavekko/duress-vault](https://github.com/dsidxavekko/duress-vault) is an Apache-2.0 / MIT Rust core with Dart, Kotlin and Swift bindings. It provides real, decoy and panic PIN slots, fixed-size encrypted storage, a device-bound secret, constant-work slot checks, timing padding and atomic file replacement.

Its own README and specification explicitly say v0.1 is a draft and has not been externally audited. Gost must not treat it as production-audited cryptography or copy the reference code into the app without a separate code, dependency, platform and threat-model review. Its model is wallet-profile storage; it is not an account-deletion protocol or a Signal backup system.

## Product recommendation

Implement three distinct actions, not one ambiguous "burn everything" button:

1. **Quick panic (local, immediate):** lock the app, clear sensitive UI state and in-memory key material, stop inbox polling, hide notifications/previews, and show a neutral decoy/locked surface. This must work offline. It does not claim that remote data has been deleted.
2. **Panic PIN (local vault transition):** a separately configured PIN opens a decoy profile and cryptographically erases the real local profile/keys in the same atomic storage operation. The UI/API must not expose whether real or decoy was opened. If storage cannot complete the atomic write, fail closed: do not show either profile and report a generic error.
3. **Account destruction (remote, separately confirmed):** revoke server sessions and delete account-linked relay mailboxes, friend edges, public ID and account records according to a documented deletion policy. This is not the panic PIN path; it requires network availability and an explicit confirmation. It is irreversible unless an independently held recovery package exists.

Do not silently conflate local panic with server-side deletion. A phone may be offline, the request may not reach Supabase, and a remote server cannot erase ciphertext already delivered to other devices or screenshots/backups.

## Safety Private Key and recovery

A private key cannot recover data that has genuinely been destroyed. Therefore "burn everything" and "recover everything later" are mutually exclusive unless a separate encrypted recovery copy exists.

Recommended model:
- Generate a high-entropy Safety Recovery Key locally (prefer a 256-bit random secret or an asymmetric key pair).
- Encrypt a versioned recovery capsule on-device with an AEAD scheme. Bind account UUID, format version and generation to associated data.
- Upload only opaque ciphertext. The server must never receive the recovery private key or plaintext Signal keys.
- Keep the private recovery key outside the phone being protected (paper/offline password manager/hardware-backed external storage); never store it beside the ciphertext or in the same app sandbox.
- Panic mode destroys the active local copy and revokes sessions. Recovery is possible only if the user retained the private key and the encrypted capsule still exists.
- If the user selects **permanent account destruction**, delete the capsule too. After that, recovery is impossible by design.
- A recoverable panic must be described honestly as "access revoked and local keys erased; encrypted recovery capsule retained", not "all data burned".

For Signal, recovery must restore the exact identity and compatible session/pre-key state. Reinitializing Signal with a new identity is not a recovery and can break existing conversations. Do not implement Signal key restore until the transactional store and backup format are complete and tested.

## PIN and profile rules

- Real, decoy and panic PINs must be distinct, high entropy, rate-limited and checked through one uniform code path.
- Never store a boolean such as `isDuress`, a decoy filename, a preference flag or an analytics event that reveals the selected profile.
- Decoy profile must have plausible content and normal settings; all settings screens must behave consistently.
- Do not use shared_preferences for vault metadata, PIN verifiers or profile-selection state.
- Use hardware-backed device secret where supported; warn clearly on devices where the security guarantee is weaker.
- Exclude vault files and device-bound key material from Android Auto Backup / iOS backup. Recovery capsules are separate and intentionally managed.
- Wipe mutable secret buffers best-effort; Dart strings and garbage-collected copies cannot be reliably zeroized.
- No telemetry, crash reporting, clipboard, notification preview or logs may reveal PIN type, panic activation or profile contents.
- Keep unlock timing and error behaviour uniform. Do not claim perfect plausible deniability: rooted devices, OS compromise, forensic access, backups and app-binary inspection remain out of scope.

## UI behaviour

- Add a discreet panic affordance in the locked screen/settings, plus an optional hardware/button gesture only after usability testing.
- Quick panic should be one fast action; no confirmation dialog that delays an immediate safety response.
- Configure panic PIN and decoy only in a dedicated security setup flow, with explicit education and a verified recovery capsule.
- Keep account destruction behind a separate, deliberate flow with a clear warning and a final confirmation.
- Do not send a remote deletion request from a duress PIN: network activity can expose the event, and it may fail or be delayed. Remote revocation is a separate user action or a later authenticated operation.
- On app resume, re-lock and clear sensitive surfaces according to a short configurable timeout. Android recent-apps snapshots and notification previews must be protected.

## Proposed architecture for Gost

- `DuressVault`: isolated storage boundary for real/decoy profiles and panic transition. No UI or network code inside.
- `DeviceSecretProvider`: Android Keystore (StrongBox/TEE fallback) and iOS Secure Enclave/Keychain implementation; stable key lifecycle and fail-closed handling.
- `DuressUnlockResult`: opaque session only; no public profile-kind property.
- `PanicCoordinator`: synchronous local UI lock, polling shutdown, in-memory session disposal and vault operation.
- `RecoveryCapsuleService`: client-side encryption/decryption; server stores ciphertext only.
- `AccountDestructionService`: separately authenticated remote revocation/deletion endpoint with idempotent audit-safe semantics. Never log the trigger reason or PIN.

## Rollout gates (all required before enabling)

1. Review the reference library's exact release, license, dependency tree, build reproducibility and platform support. Obtain independent cryptographic/security review; current upstream says unaudited.
2. Finish encrypted transactional Signal storage and migration tests.
3. Decide precisely which local data is in the real profile: Signal identity, sessions, prekeys, local chat DB, cached media, attachments, logs and notification data.
4. Implement vault storage with atomic writes, crash/power-loss tests, uniform PIN paths, concurrency tests and timing tests on low-end Android devices.
5. Implement Android/iOS device secret and backup-exclusion tests.
6. Implement and test decoy settings and all UI routes; run app-level static and device integration checks.
7. Test panic offline, low-storage, process-kill, OS backup/restore, rooted/emulator and multi-device edge cases.
8. Implement account deletion and recovery capsule as separate, independently reviewed features.
9. Keep feature behind a build-time disabled flag until physical-device tests and independent review pass.

## Current implementation status

No Duress Vault dependency has been added. No panic PIN, decoy profile, remote account deletion, recovery capsule or destructive action is active. This document is the approved design baseline for implementation work; do not describe the feature as implemented until the rollout gates pass.
