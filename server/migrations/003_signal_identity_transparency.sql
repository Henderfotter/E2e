-- Phase 4: append-only Signal identity history.
-- The relay publishes a hash-chained event whenever an account's identity key changes.
-- Clients pin the latest verified checkpoint inside their encrypted profile storage.
CREATE TABLE IF NOT EXISTS public.signal_identity_history (
  user_id text NOT NULL,
  sequence bigint NOT NULL CHECK (sequence > 0),
  identity_key text NOT NULL,
  previous_hash text NOT NULL,
  entry_hash text NOT NULL CHECK (entry_hash ~ '^[0-9a-f]{64}$'),
  created_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (user_id, sequence),
  UNIQUE (user_id, entry_hash)
);

CREATE INDEX IF NOT EXISTS signal_identity_history_latest
  ON public.signal_identity_history (user_id, sequence DESC);

ALTER TABLE public.signal_identity_history ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE public.signal_identity_history FROM anon, authenticated;\nGRANT SELECT ON TABLE public.signal_identity_history TO service_role;

-- Seed a verifiable first checkpoint for devices that were already published
-- before this migration. This preserves the existing identity as history entry 1.
INSERT INTO public.signal_identity_history(
  user_id, sequence, identity_key, previous_hash, entry_hash
)
SELECT
  d.user_id,
  1,
  d.identity_key,
  '',
  pg_catalog.encode(
    extensions.digest(
      pg_catalog.convert_to(
        'gost-signal-identity-v1' || E'\n' ||
        d.user_id || E'\n' ||
        '1' || E'\n' ||
        d.identity_key || E'\n',
        'UTF8'
      ),
      'sha256'
    ),
    'hex'
  )
FROM public.devices d
ON CONFLICT (user_id, sequence) DO NOTHING;

CREATE OR REPLACE FUNCTION public.reject_signal_identity_history_mutation()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = ''
AS $$
BEGIN
  RAISE EXCEPTION 'Signal identity history is append-only.';
END;
$$;

REVOKE ALL ON FUNCTION public.reject_signal_identity_history_mutation() FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS signal_identity_history_no_update_delete
  ON public.signal_identity_history;
CREATE TRIGGER signal_identity_history_no_update_delete
  BEFORE UPDATE OR DELETE ON public.signal_identity_history
  FOR EACH ROW EXECUTE FUNCTION public.reject_signal_identity_history_mutation();

DROP TRIGGER IF EXISTS signal_identity_history_no_truncate
  ON public.signal_identity_history;
CREATE TRIGGER signal_identity_history_no_truncate
  BEFORE TRUNCATE ON public.signal_identity_history
  FOR EACH STATEMENT EXECUTE FUNCTION public.reject_signal_identity_history_mutation();

-- Replace the publisher with the same validated write path plus an identity
-- history append. A transaction-scoped advisory lock serializes publications
-- for one account so sequence numbers and previous hashes cannot fork.
CREATE OR REPLACE FUNCTION public.publish_signal_bundle(p_user_id text, p_bundle jsonb)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $function$
DECLARE
  item jsonb;
  v_identity text;
  v_previous_identity text;
  v_previous_hash text;
  v_sequence bigint;
  v_entry_hash text;
BEGIN
  v_identity := p_bundle->>'identityKey';
  IF v_identity IS NULL OR v_identity = '' THEN
    RAISE EXCEPTION 'Invalid identity key.';
  END IF;

  PERFORM pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(p_user_id, 0));

  INSERT INTO public.devices(user_id,registration_id,identity_key,signed_prekey_id,signed_prekey_public,signed_prekey_signature,kyber_prekey_id,kyber_prekey_public,kyber_prekey_signature,updated_at)
  VALUES(p_user_id,(p_bundle->>'registrationId')::integer,v_identity,(p_bundle->'signedPreKey'->>'id')::integer,p_bundle->'signedPreKey'->>'publicKey',p_bundle->'signedPreKey'->>'signature',(p_bundle->'kyberPreKey'->>'id')::integer,p_bundle->'kyberPreKey'->>'publicKey',p_bundle->'kyberPreKey'->>'signature',now())
  ON CONFLICT(user_id) DO UPDATE SET registration_id=EXCLUDED.registration_id,identity_key=EXCLUDED.identity_key,signed_prekey_id=EXCLUDED.signed_prekey_id,signed_prekey_public=EXCLUDED.signed_prekey_public,signed_prekey_signature=EXCLUDED.signed_prekey_signature,kyber_prekey_id=EXCLUDED.kyber_prekey_id,kyber_prekey_public=EXCLUDED.kyber_prekey_public,kyber_prekey_signature=EXCLUDED.kyber_prekey_signature,updated_at=now();

  SELECT h.identity_key INTO v_previous_identity
  FROM public.signal_identity_history h
  WHERE h.user_id = p_user_id
  ORDER BY h.sequence DESC
  LIMIT 1;

  IF v_previous_identity IS DISTINCT FROM v_identity THEN
    SELECT h.sequence, h.entry_hash
      INTO v_sequence, v_previous_hash
    FROM public.signal_identity_history h
    WHERE h.user_id = p_user_id
    ORDER BY h.sequence DESC
    LIMIT 1;

    v_sequence := COALESCE(v_sequence, 0) + 1;
    v_previous_hash := COALESCE(v_previous_hash, '');
    v_entry_hash := pg_catalog.encode(
      extensions.digest(
        pg_catalog.convert_to(
          'gost-signal-identity-v1' || E'\n' ||
          p_user_id || E'\n' ||
          v_sequence::text || E'\n' ||
          v_identity || E'\n' ||
          v_previous_hash,
          'UTF8'
        ),
        'sha256'
      ),
      'hex'
    );

    INSERT INTO public.signal_identity_history(
      user_id, sequence, identity_key, previous_hash, entry_hash
    ) VALUES (
      p_user_id, v_sequence, v_identity, v_previous_hash, v_entry_hash
    );
  END IF;

  DELETE FROM public.one_time_prekeys WHERE user_id=p_user_id;
  FOR item IN SELECT value FROM pg_catalog.jsonb_array_elements(p_bundle->'oneTimePreKeys') LOOP
    INSERT INTO public.one_time_prekeys(user_id,prekey_id,public_key)
    SELECT p_user_id,(item->>'id')::integer,item->>'publicKey'
    WHERE NOT EXISTS(SELECT 1 FROM public.used_one_time_prekeys WHERE user_id=p_user_id AND prekey_id=(item->>'id')::integer)
    ON CONFLICT(user_id,prekey_id) DO NOTHING;
  END LOOP;
END;
$function$;
