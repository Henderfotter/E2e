-- Atomic failed-login throttling for Gost ID + PIN authentication.
-- Only the service-role Edge Function may execute this RPC.
create or replace function public.gost_check_login_attempt(
  p_attempt_key text,
  p_succeeded boolean default false
)
returns boolean
language plpgsql
set search_path = ''
as $$
declare
  v_locked_until timestamptz;
begin
  if p_succeeded then
    delete from public.gost_login_attempts
    where attempt_key = p_attempt_key;
    return true;
  end if;

  insert into public.gost_login_attempts (
    attempt_key, failed_count, window_started_at, locked_until
  )
  values (p_attempt_key, 1, now(), null)
  on conflict (attempt_key) do update
  set
    failed_count = case
      when public.gost_login_attempts.locked_until > now()
        then public.gost_login_attempts.failed_count
      when public.gost_login_attempts.window_started_at <= now() - interval '15 minutes'
        then 1
      else public.gost_login_attempts.failed_count + 1
    end,
    window_started_at = case
      when public.gost_login_attempts.locked_until > now()
        then public.gost_login_attempts.window_started_at
      when public.gost_login_attempts.window_started_at <= now() - interval '15 minutes'
        then now()
      else public.gost_login_attempts.window_started_at
    end,
    locked_until = case
      when public.gost_login_attempts.locked_until > now()
        then public.gost_login_attempts.locked_until
      when public.gost_login_attempts.window_started_at <= now() - interval '15 minutes'
        then null
      when public.gost_login_attempts.failed_count + 1 >= 5
        then now() + interval '15 minutes'
      else null
    end
  returning locked_until into v_locked_until;

  return v_locked_until is null or v_locked_until <= now();
end;
$$;

revoke all on function public.gost_check_login_attempt(text, boolean) from public, anon, authenticated;
grant execute on function public.gost_check_login_attempt(text, boolean) to service_role;
