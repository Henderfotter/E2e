# Gost + Signal SPQR integration (three steps)

Status: Step 1 prototype scaffold is being validated. SPQR is NOT active in the
production Flutter message path.

## Step 1 — Isolated Rust prototype

- Pin Signal's upstream SPQR crate to commit
  9b848ebbdc8d27571859806d2d55a56206d95dd3 (SPQR 1.7.1).
- Compile the upstream crate through a small adapter.
- Expose initialize/send/receive/version operations over opaque serialized
  state; add initial validation tests.
- Keep this separate from current libsignal Double Ratchet messages.

Acceptance: Rust CI passes, upstream license and API reviewed, and a two-party
protocol test can exchange SPQR control messages without losing state.

## Step 2 — Native bridge and durable state

- Integrate the adapter into the existing Flutter/Rust bridge rather than
  implementing cryptographic primitives in Dart.
- Derive a dedicated 32-byte SPQR authenticator key from the authenticated
  Signal session secret with a documented, domain-separated KDF.
- Persist SPQR state transactionally with message/session state. Prevent state
  rollback, duplicate processing, and reuse of a consumed state.
- Add a versioned ciphertext envelope that can carry SPQR control chunks and
  ordinary encrypted payloads. Relay remains ciphertext-only.

Acceptance: Android integration tests cover reordering, duplicates, dropped
chunks, offline peers, process death, restore, and downgrade attempts.

## Step 3 — Triple Ratchet integration and staged rollout

- Mix SPQR message keys into the existing Double Ratchet message-key schedule
  exactly according to Signal's published Triple Ratchet specification; do
  not invent a parallel KDF or substitute SPQR keys directly as message keys.
- Negotiate protocol support and fail closed against downgrade where policy
  requires it. Preserve interoperability only through an explicit versioned
  mode.
- Add protocol-state migration, safety-number continuity checks, telemetry that
  contains no secrets, independent review, and two-device release tests.

Acceptance: verified interoperability tests, persistence/rollback tests,
security review, and an audited release process.

## Security and licensing gates

SPQR emits key material; it is not a complete messaging protocol and does not
replace authentication, Double Ratchet, or durable state handling. Its upstream
README describes its own FS/PCS model and formal verification. The current
adapter is experimental and must not be used to claim Gost has Triple Ratchet
or post-quantum PCS.

Upstream SPQR is AGPL-3.0-only. Linking it into a distributed Gost build can
trigger source-disclosure and other AGPL obligations. Resolve the project's
licensing strategy before shipping an APK containing this dependency.

Upstream references:
- https://github.com/signalapp/SparsePostQuantumRatchet
- https://signal.org/docs/specifications/doubleratchet/
- https://signal.org/docs/specifications/mlkembraid/
