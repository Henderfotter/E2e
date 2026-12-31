CREATE TABLE IF NOT EXISTS devices (
  user_id text PRIMARY KEY,
  registration_id integer NOT NULL CHECK (registration_id BETWEEN 1 AND 16384),
  identity_key text NOT NULL,
  signed_prekey_id integer NOT NULL CHECK (signed_prekey_id > 0),
  signed_prekey_public text NOT NULL,
  signed_prekey_signature text NOT NULL,
  kyber_prekey_id integer NOT NULL CHECK (kyber_prekey_id > 0),
  kyber_prekey_public text NOT NULL,
  kyber_prekey_signature text NOT NULL,
  updated_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS one_time_prekeys (
  user_id text NOT NULL REFERENCES devices(user_id) ON DELETE CASCADE,
  prekey_id integer NOT NULL CHECK (prekey_id > 0),
  public_key text NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (user_id, prekey_id)
);

CREATE INDEX IF NOT EXISTS one_time_prekeys_claim_order
  ON one_time_prekeys (user_id, prekey_id);

-- Retain tombstones so a re-published public manifest cannot resurrect a
-- one-time pre-key that was already claimed by another account.
CREATE TABLE IF NOT EXISTS used_one_time_prekeys (
  user_id text NOT NULL REFERENCES devices(user_id) ON DELETE CASCADE,
  prekey_id integer NOT NULL CHECK (prekey_id > 0),
  used_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (user_id, prekey_id)
);
