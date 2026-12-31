-- Recovery can rotate the entire published pre-key pool. Replace all
-- currently-unclaimed keys for this device before inserting the new manifest.
-- Consumed IDs remain in used_one_time_prekeys and can never be reissued.
CREATE OR REPLACE FUNCTION public.publish_signal_bundle(
  p_user_id text,
  p_bundle jsonb
) RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  item jsonb;
BEGIN
  INSERT INTO public.devices (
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
    pg_catalog.now()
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
    updated_at = pg_catalog.now();

  -- The current manifest is authoritative. Never leave server-side one-time
  -- keys whose private counterparts were removed during restore/rotation.
  DELETE FROM public.one_time_prekeys
  WHERE user_id = p_user_id;

  FOR item IN
    SELECT value FROM pg_catalog.jsonb_array_elements(p_bundle->'oneTimePreKeys')
  LOOP
    INSERT INTO public.one_time_prekeys (user_id, prekey_id, public_key)
    SELECT
      p_user_id,
      (item->>'id')::integer,
      item->>'publicKey'
    WHERE NOT EXISTS (
      SELECT 1
      FROM public.used_one_time_prekeys
      WHERE user_id = p_user_id
        AND prekey_id = (item->>'id')::integer
    )
    ON CONFLICT (user_id, prekey_id) DO NOTHING;
  END LOOP;
END;
$$;

REVOKE ALL ON FUNCTION public.publish_signal_bundle(text, jsonb)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.publish_signal_bundle(text, jsonb)
  TO service_role;
