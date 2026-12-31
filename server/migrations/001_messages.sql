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
  ON messages (recipient_id, created_at)
  WHERE expires_at > now();

-- Run periodic cleanup (for example via pg_cron) to physically remove expired envelopes.
-- DELETE FROM messages WHERE expires_at <= now();
