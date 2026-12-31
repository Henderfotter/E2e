-- Gost passwordless-contact identity model (PIN + recovery key).
-- All tables are accessed only by the gost-relay Edge Function using service_role.
create table if not exists public.gost_accounts (
  id uuid primary key, -- Supabase Auth user UUID; private and stable
  public_id text not null unique,
  pin_salt text not null,
  pin_hash text not null,
  recovery_key_hash text not null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  public_id_changed_at timestamptz
);

create table if not exists public.gost_sessions (
  token_hash text primary key,
  account_id uuid not null references public.gost_accounts(id) on delete cascade,
  created_at timestamptz not null default now(),
  expires_at timestamptz not null,
  revoked_at timestamptz
);
create index if not exists gost_sessions_account_idx on public.gost_sessions(account_id);
create index if not exists gost_sessions_expiry_idx on public.gost_sessions(expires_at);

create table if not exists public.gost_login_attempts (
  attempt_key text primary key,
  failed_count integer not null default 0,
  window_started_at timestamptz not null default now(),
  locked_until timestamptz
);

create table if not exists public.gost_friends (
  account_id uuid not null references public.gost_accounts(id) on delete cascade,
  friend_account_id uuid not null references public.gost_accounts(id) on delete cascade,
  created_at timestamptz not null default now(),
  primary key (account_id, friend_account_id),
  constraint gost_friends_no_self check (account_id <> friend_account_id)
);
create index if not exists gost_friends_friend_idx on public.gost_friends(friend_account_id);

alter table public.gost_accounts enable row level security;
alter table public.gost_sessions enable row level security;
alter table public.gost_login_attempts enable row level security;
alter table public.gost_friends enable row level security;

revoke all on public.gost_accounts from anon, authenticated;
revoke all on public.gost_sessions from anon, authenticated;
revoke all on public.gost_login_attempts from anon, authenticated;
revoke all on public.gost_friends from anon, authenticated;
grant all on public.gost_accounts to service_role;
grant all on public.gost_sessions to service_role;
grant all on public.gost_login_attempts to service_role;
grant all on public.gost_friends to service_role;

-- Internal account UUIDs, not public IDs, are the durable identity key.
-- Public IDs can be rotated without changing friendships or message ownership.
