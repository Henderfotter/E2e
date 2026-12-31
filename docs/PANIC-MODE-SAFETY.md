# Panic Mode safety gate

## Current implementation state

Panic Mode is intentionally unavailable. The app must not register or accept a panic PIN and must not expose a destructive one-tap wipe until recovery has been proven.

## Required invariants

1. The ordinary primary PIN opens the real profile.
2. The decoy PIN opens only the separate local decoy profile. It must not initialize Supabase, Signal, relay, push, analytics, or account-backed services.
3. Emergency shielding must clear visible account UI and return to the local gate before any later destructive workflow is considered.
4. Any future emergency wipe must require a distinct, explicit confirmation step. It must never be conflated with ordinary local reset or decoy unlock.
5. The Safety Recovery Key is independent from the account login PIN and Signal identity private key. Gost must never persist the clear recovery key.
6. Recovery must be restored on a second physical device and verified with failure-injection before enabling Panic Mode.
7. Local wipe must not be described as deleting the remote Supabase account, messages at recipients, screenshots, OS backups, or server logs. Remote account deletion remains separate.

## Enablement gate

Panic Mode remains disabled until all of these are true:

- Recovery SQL migration and Edge Function are deployed and verified.
- An encrypted backup has been uploaded and downloaded/decrypted successfully.
- A second physical device restores the backup successfully.
- Signal identity and session data are validated, and fresh signed/Kyber/one-time prekeys are rotated before relay activation.
- Failure-injection covers interrupted backup, download, restore, prekey rotation, local reset, and rollback.
- The consolidated Flutter, SQL, Edge Function, Android release-build, and device verification suite passes.

## Current UI

The Panic Mode settings item opens a status screen listing the gate. There is no panic PIN setup, no destructive panic action, and no path that can bypass the enablement gate. This is deliberate, not a claim that panic wipe is operational.
