create extension if not exists pg_cron with schema pg_catalog;
grant usage on schema cron to postgres;
grant all privileges on all tables in schema cron to postgres;
select cron.schedule(
  'gost-expired-message-cleanup',
  '15 3 * * *',
  $$delete from public.messages where expires_at <= now();$$
);
