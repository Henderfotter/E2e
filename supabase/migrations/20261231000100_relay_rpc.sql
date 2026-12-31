CREATE OR REPLACE FUNCTION public.publish_signal_bundle(
  p_user_id text,
  p_bundle jsonb
) RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  item jsonb;
BEGIN
  INSERT INTO devices (
    user_id, registration_id, identity_key,
    signed_prekey_id, signed_prekey_public, signed_prekey_signature,
    kyber_prekey_id, kyber_prekey_public, kyber_prekey_signature, updated_at
  ) VALUES (
    p_user_id,
    (p_bundle->>'registrationId')::integer,
    p_bundle->>'identityKey',
    (p_bundle->'signedPreKey'->>'id')::integer,
    p_bundle->'signedPreKey'->>'publicKey',
    p_bundle->'signedPreKey'->>'signature',
    (p_bundle->'kyberPreKey'->>'id')::integer,
    p_bundle->'kyberPreKey'->>'publicKey',
    p_bundle->'kyberPreKey'->>'signature',
    now()
  )
  ON CONFLICT (user_id) DO UPDATE SET
    registration_id = EXCLUDED.registration_id,
    identity_key = EXCLUDED.identity_key,
    signed_prekey_id = EXCLUDED.signed_prekey_id,
    signed_prekey_public = EXCLUDED.signed_prekey_public,
    signed_prekey_signature = EXCLUDED.signed_prekey_signature,
    kyber_prekey_id = EXCLUDED.kyber_prekey_id,
    kyber_prekey_public = EXCLUDED.kyber_prekey_public,
    kyber_prekey_signature = EXCLUDED.kyber_prekey_signature,
    updated_at = now();

  FOR item IN SELECT value FROM jsonb_array_elements(p_bundle->'oneTimePreKeys')
  LOOP
    INSERT INTO one_time_prekeys (user_id, prekey_id, public_key)
    SELECT p_user_id, (item->>'id')::integer, item->>'publicKey'
    WHERE NOT EXISTS (
      SELECT 1 FROM used_one_time_prekeys
      WHERE user_id = p_user_id AND prekey_id = (item->>'id')::integer
    )
    ON CONFLICT (user_id, prekey_id) DO NOTHING;
  END LOOP;
END;
$$;

CREATE OR REPLACE FUNCTION public.claim_signal_prekey(
  p_user_id text
) RETURNS TABLE(prekey_id integer, public_key text)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_id integer;
  v_public_key text;
BEGIN
  SELECT one_time_prekeys.prekey_id, one_time_prekeys.public_key
    INTO v_id, v_public_key
  FROM one_time_prekeys
  WHERE user_id = p_user_id
  ORDER BY one_time_prekeys.prekey_id
  LIMIT 1
  FOR UPDATE SKIP LOCKED;

  IF v_id IS NULL THEN
    RETURN;
  END IF;

  DELETE FROM one_time_prekeys
  WHERE user_id = p_user_id AND one_time_prekeys.prekey_id = v_id;

  INSERT INTO used_one_time_prekeys (user_id, prekey_id)
  VALUES (p_user_id, v_id)
  ON CONFLICT DO NOTHING;

  RETURN QUERY SELECT v_id, v_public_key;
END;
$$;

REVOKE ALL ON FUNCTION public.publish_signal_bundle(text, jsonb) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.claim_signal_prekey(text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.publish_signal_bundle(text, jsonb) TO service_role;
GRANT EXECUTE ON FUNCTION public.claim_signal_prekey(text) TO service_role;
