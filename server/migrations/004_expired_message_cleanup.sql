-- Phase 3: physically remove expired ciphertext envelopes even when inboxes
-- are inactive. The relay already sets expires_at to 30 days after acceptance.
CREATE INDEX IF NOT EXISTS messages_expires_at
  ON public.messages (expires_at);

CREATE EXTENSION IF NOT EXISTS pg_cron WITH SCHEMA pg_catalog;

GRANT USAGE ON SCHEMA cron TO postgres;
GRANT ALL PRIVILEGES ON ALL TABLES IN SCHEMA cron TO postgres;

DO $$
DECLARE
  existing_job_id bigint;
BEGIN
  SELECT jobid INTO existing_job_id
  FROM cron.job
  WHERE jobname = 'gost-expired-message-cleanup'
  LIMIT 1;

  IF existing_job_id IS NOT NULL THEN
    PERFORM cron.unschedule(existing_job_id);
  END IF;
END;
$$;

SELECT cron.schedule(
  'gost-expired-message-cleanup',
  '*/15 * * * *',
  'DELETE FROM public.messages WHERE expires_at <= now();'
);
