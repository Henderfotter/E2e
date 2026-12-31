# Gost Duress implementation — three delivery parts

All three implementation parts are built before one consolidated validation pass. No destructive operation is enabled until the local vault, recovery path, and server-side behavior have independent validation.

## Product decision

- Primary PIN opens the real Gost profile.
- Duress PIN opens a separate local decoy profile. It must not activate the real Supabase account, Signal identity, relay polling, or real chat database.
- Panic action/PIN shields the UI and starts a separately confirmed emergency-wipe workflow. It is not a one-tap irreversible account deletion.
- A separate 256-bit Safety Recovery Key unlocks a client-side encrypted recovery package. It is not the login PIN or Signal identity key and is never stored by the server in plaintext. Until that package exists and passes restore validation, panic wipe remains disabled.

## Upstream vault dependency

The implementation is pinned to dsidxavekko/duress-vault release v0.1.0-alpha.11 (MIT OR Apache-2.0). Its published README labels the specification as draft and states that no independent professional security audit has been completed. The build helper downloads the Dart package, checks the release SHA256SUMS file, and verifies GitHub build provenance for the pinned tag/workflow. This is a prototype integration, not a security certification.

The upstream vault supports one primary profile, decoys and panic PINs in a fixed-size encrypted file. Its panic behavior destroys the real profile locally; it does not implement Gost's separate Safety Recovery Key or restore of Signal identity. Those are separate Gost features and must be designed around a transactional Signal snapshot. The upstream library's own panic feature must remain unreachable until Gost's recovery layer is complete.

## Part 1 — Local duress foundation

- Pin and fetch the upstream Dart/Rust package with checksum and provenance verification.
- Use Android Keystore HMAC key material as the device-bound root secret; use noBackupFilesDir for the neutral vault file.
- Fail closed if the vault exists but its device key is missing. Never silently generate a replacement key.
- Build an opaque vault/session adapter; application code must not ask the vault whether a session is primary or decoy.
- Enforce one session lifecycle: unlock, use, wipe/dispose on lock, background, timeout, and navigation away.
- Define strict profile isolation: decoy data is local-only and cannot initialize the real Supabase/Signal runtime.
- Keep primary-account credentials and all profile-dependent data inside the correct encrypted profile; no profile flags in preferences, logs, filenames, or analytics.
- Defer the consolidated test suite until Parts 1–3 are implemented.

Exit gate: full build and review complete; later consolidated validation proves decoy unlock does not initialize Supabase/Signal or start relay polling; Android device lifecycle validation passes.

## Part 2 — Panic + Safety Recovery

- Add a separately generated 256-bit Safety Recovery Key and a versioned client-side encrypted recovery envelope (AEAD, account-bound AAD, monotonic generation).
- Snapshot all Signal identity, signed/Kyber/one-time prekeys, sessions, remote identities, sender keys and required replay markers from a transactionally consistent store.
- Add server endpoints that store ciphertext only; never let a panic call delete a server account automatically.
- Add recovery workflow that decrypts locally, validates account binding and generation, restores into a temporary store, and verifies Signal identity before activating the real profile.
- Only after recovery is fully implemented may a panic PIN be configured. Keep it disabled until second-device restore and interruption recovery are validated.

Exit gate: wrong recovery key, tampered backup, stale generation, interrupted wipe/restore, and wrong-account scenarios fail closed; restore succeeds on a second physical device.

## Part 3 — Product integration and hardening

- Settings/setup UX, decoy profile creation, panic confirmation, and recovery-key backup verification.
- Lock-screen/quick panic entry, app-switcher privacy, screenshot/clipboard/keyboard controls where supported.
- Timing and behavior parity across real/decoy/wrong/panic unlocks; no profile-specific logs, analytics, push, or network traffic.
- Account revocation and mailbox handling designed separately from local wipe; retain friend edges and public Gost ID semantics where intended.
- Android + iOS builds, accessibility review, abuse controls, documentation, independent security review and release checklist.

Exit gate: full device matrix and external security review. Do not market the feature as forensic erasure or guaranteed plausible deniability.

## Non-negotiable safety rules

1. A one-tap panic button must first shield/lock; destructive wipe is a separate action with explicit setup and recovery checks.
2. Never claim a local wipe deletes copies, screenshots, recipient devices, server logs, OS backups, or previously exported data.
3. Do not delete the Supabase Auth user as part of local panic. Remote account deletion is a separate authenticated operation and can destroy friend/account continuity.
4. The Safety Recovery Key must not be recoverable from the PIN. The server stores only authenticated ciphertext.
5. If device-bound vault material is missing or hardware storage errors, fail closed without generating a replacement key over an existing vault.
6. No destructive feature is enabled by documentation or UI alone; the implementation and consolidated validation gates must pass first.
