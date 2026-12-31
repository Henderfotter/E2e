# Gost relay Edge Function

Deploy this function with JWT verification enabled. It uses the project service-role key only inside the Edge Function runtime and never returns it to clients.

The client base URL must end in /functions/v1/gost-relay/. Routes are:
- GET /health
- PUT /v1/devices/me/bundle
- GET /v1/devices/:userId/bundle (claims one one-time pre-key)
- GET /v1/devices/:userId/bundle?claim_prekey=false (non-consuming identity lookup)
- POST /v1/messages
- GET /v1/messages/inbox?recipient_id=<auth-user-id>&limit=50
- DELETE /v1/messages/:id

Apply server migrations 001 and 002, then the RPC migration under supabase/migrations before deploying. RLS is enabled and direct anon/authenticated table access is revoked. The function authenticates the JWT with Supabase Auth and uses the verified auth user ID for sender and recipient access checks.
