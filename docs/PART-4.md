# Part 4 — ciphertext transport adapter

This branch adds a transport boundary for opaque encrypted envelopes.

## Included
- A typed envelope that serializes ciphertext as Base64.
- An HTTPS-only HTTP relay client (localhost is allowed for development).
- Authenticated POST to /v1/messages and GET from /v1/messages/inbox.
- Strict JSON shape validation and errors for non-success responses.

## Backend contract
- POST /v1/messages: authenticated JSON body with id, sender_id, recipient_id, ciphertext, created_at.
- GET /v1/messages/inbox?recipient_id=<device-id>: authenticated JSON array of those envelopes.

## Important limitation
No relay server, database, account system, token issuer, push service or deployment is configured in this repository. This client is an integration boundary, not a live messaging service. It must only receive bytes produced by the Signal session cipher after durable Signal stores and session setup are completed. Do not send plaintext to this API.
