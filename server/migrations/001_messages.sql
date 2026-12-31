CREATE TABLE IF NOT EXISTS messages (
  id uuid PRIMARY KEY,
  sender_id text NOT NULL,
  recipient_id text NOT NULL,
  ciphertext text NOT NULL,
  created_at timestamptz NOT NULL,
  expires_at timestamptz NOT NULL,
  CHECK (sender_id <> recipient_id),
  CHECK (octet_length(ciphertext) <= 65536)
);

CREATE INDEX IF NOT EXISTS messages_inbox_order
  ON messages (recipient_id, created_at);

-- Run periodic cleanup (for example via pg_cron) to physically remove expired envelopes.
-- DELETE FROM messages WHERE expires_at <= now();

-- All application traffic must go through the authenticated relay service.
ALTER TABLE messages ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE messages FROM anon, authenticated;
