-- Client-side encrypted Safety Recovery envelopes. The server stores only ciphertext.
create table if not exists public.gost_recovery_backups (
  account_id uuid primary key references public.gost_accounts(id) on delete cascade,
  generation bigint not null check (generation > 0),
  envelope jsonb not null,
  envelope_sha256 text not null check (length(envelope_sha256) = 64),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

alter table public.gost_recovery_backups enable row level security;
revoke all on table public.gost_recovery_backups from public, anon, authenticated;
grant select, insert, update, delete on table public.gost_recovery_backups to service_role;

-- A backup generation can only move forward. A stale device cannot overwrite a
-- newer recovery envelope after a restore or a concurrent upload.
create or replace function public.gost_store_recovery_backup(
  p_account_id uuid,
  p_generation bigint,
  p_envelope jsonb,
  p_envelope_sha256 text
)
returns boolean
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_stored boolean := false;
begin
  if p_generation < 1 or length(p_envelope_sha256) <> 64 then
    raise exception 'Invalid recovery backup metadata';
  end if;

  insert into public.gost_recovery_backups (
    account_id, generation, envelope, envelope_sha256, created_at, updated_at
  ) values (
    p_account_id, p_generation, p_envelope, p_envelope_sha256, now(), now()
  )
  on conflict (account_id) do update
    set generation = excluded.generation,
        envelope = excluded.envelope,
        envelope_sha256 = excluded.envelope_sha256,
        updated_at = now()
    where public.gost_recovery_backups.generation < excluded.generation
  returning true into v_stored;

  return coalesce(v_stored, false);
end;
$$;

revoke all on function public.gost_store_recovery_backup(uuid, bigint, jsonb, text)
  from public, anon, authenticated;
grant execute on function public.gost_store_recovery_backup(uuid, bigint, jsonb, text)
  to service_role;
