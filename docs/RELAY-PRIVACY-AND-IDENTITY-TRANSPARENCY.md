# Gost relay privacy and Signal identity history

## Relay metadata retention

Ciphertext remains end-to-end encrypted. The relay still needs the authenticated sender ID, recipient ID, message ID and creation time to route and deduplicate envelopes; those fields are metadata and are not hidden by this change.

Messages expire 30 days after acceptance. Migration `004_expired_message_cleanup.sql` installs a database cleanup job that physically deletes expired rows every 15 minutes. The relay also performs opportunistic cleanup during send and inbox requests. This avoids depending on a recipient opening the app before expired rows are removed.

The relay does not log request bodies, ciphertext, access tokens or public/private key bytes. Its current wildcard CORS header is not an authorization control; every non-health route still requires a valid Supabase access token.

This is metadata minimization and retention hardening, not Sealed Sender. The relay can still associate a sender with a recipient at request time. Hiding sender identity from the relay would require a separate anonymous delivery-capability design and is not claimed here.

## Signal identity history

Migration `003_signal_identity_transparency.sql` creates a server-side append-only identity history. Existing published device identities are seeded as the first entry. Each subsequent identity-key change appends a SHA-256 hash-chain entry under a per-account transaction lock. UPDATE, DELETE and TRUNCATE are blocked by database triggers.

The relay exposes the history through the authenticated endpoint:

`GET /v1/devices/{userId}/identity-history`

The client verifies the entire chain and pins the latest sequence/hash inside the active profile's SQLCipher store before it accepts a peer bundle. It rechecks the history before and after claiming a one-time pre-key. Missing, malformed, forked, truncated or changed history fails closed.

### Security limits

This is a first transparency checkpoint, not a fully trustless global key-transparency system:

- A first-time client cannot detect a consistently rewritten history presented before its first checkpoint.
- A malicious database administrator can bypass ordinary SQL triggers; the hash chain is not independently signed by an external witness.
- Local checkpoints are protected by the profile's SQLCipher database, but a full device backup rollback can roll the checkpoint back too.
- There is no cross-device gossip, signed Merkle root, independent monitor or public consistency proof yet.
- A changed peer identity remains blocked by the existing identity pin; the history does not silently approve key rotation.

A stronger Phase 4 needs independently witnessed signed checkpoints and a recovery flow that lets users compare a key change through a trusted channel.
