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
7. Dart VM strings and garbage-collected copies cannot be reliably zeroized. The implementation wipes mutable byte buffers on a best-effort basis; it does not claim forensic erasure.

## Current implementation status

The current branch now has the first Android implementation path:

- App startup runs the local vault gate before initializing Supabase.
- The vault contains a primary account profile and a separate decoy profile.
- The primary PIN is verified against the Gost account only after the primary vault profile has opened.
- The decoy profile renders a local-only workspace; it does not initialize Supabase, Signal, relay polling, push or analytics.
- Vault creation is staged to a temporary file and published by rename after both profiles are written.
- The Android device secret is derived from an HMAC key in Android Keystore. StrongBox is preferred; a hardware-backed TEE is accepted. Software-only Keystore is rejected.
- The vault is stored in Android no-backup storage. Android app previews are protected with FLAG_SECURE.
- The app locks when hidden and drops the in-memory Signal identity on lock.

Not yet complete or verified:

- The upstream Dart package is alpha and not audited; the package fetch/build path still needs a successful APK build.
- The account Edge Function's new authenticated me action is in source but has not been deployed.
- The decoy screen is a minimal local workspace, not yet a full feature-matched chat UI.
- iOS has no device-secret implementation and is not supported by this duress integration yet.
- Safety Recovery Key generation, client-side AEAD envelope code, manual backup UI, and ciphertext-only Edge Function/migration source have been added. They are not deployed or end-to-end verified yet.
- A first-run restore-or-start-fresh screen now exists. Restore validates the account-bound envelope and Signal identity/pre-key manifest, then rotates signed, Kyber and one-time pre-key IDs before relay activation. A new SQL migration makes bundle publication replace stale unclaimed server pre-keys while retaining the consumed-ID ledger. This code has not been physically verified on a second device.
- Panic PIN and destructive wipe remain disabled.
- Legacy global secure-storage and SharedPreferences values from earlier app versions have not yet been migrated or removed; the new runtime no longer reads them.
- No tests have been run since the user requested one consolidated final test pass. CI APK builds and static type checks are separate from that final test pass.
- No tests have been run since the user requested one consolidated final test pass. CI APK builds are separate from that final test pass.

## Part 2 implementation progress

- Signal identity, pre-keys, sessions, remote identities, sender keys, conversations, contacts and settings now use one opaque profile-scoped AES-GCM storage envelope. The decoy has its own local chat list, contacts, conversations and settings and never initializes Supabase or Signal. The encryption key and opaque namespace come from the unlocked vault slot. The primary slot's blob key is destroyed by the upstream panic wipe, so its remaining ciphertext cannot be decrypted through the app.
- A separate 256-bit Safety Recovery Key generator and account-bound HKDF-SHA-256 + AES-256-GCM envelope are implemented. The account ID and monotonically increasing backup generation are authenticated as AAD.
- A settings screen can generate a key, require the user to confirm it, and upload an encrypted snapshot. The key is not saved by Gost.
- New-device onboarding offers restore using the separate Safety Recovery Key or an explicit start-fresh path. The restored profile is validated and its pre-keys are rotated before network activation.
- A neutral “Radera lokala Gost-profiler” action is present in both real and decoy workspaces. It asks for the open profile's PIN and checks the opaque profile blob name. If another slot opens (including a panic PIN opening the decoy), the app clears in-memory material and returns to the local gate without explaining which slot opened. A confirmed reset deletes the vault first, then the single encrypted profile container and legacy local preferences. It does not delete the Supabase account or remote mailbox.
- Source for a ciphertext-only recovery endpoint and monotonic-generation SQL migration is present. Neither has been deployed to the live Supabase project.

The backup/restore path is implemented in the branch but not yet a production-ready recovery workflow. The recovery SQL migration and Edge Function, the updated accounts Edge Function, and the pre-key replacement migration must be deployed together after the consolidated tests. Restoring Signal state safely also requires validating the identity, rotating server-published one-time/signed/Kyber pre-keys without reusing consumed IDs, and restoring on a second physical device. Until those steps are implemented and verified, the panic slot is not configured and no wipe control is available.
