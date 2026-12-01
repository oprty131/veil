-- Sideload-friendly iOS whole-screen sharing.
--
-- The Broadcast Upload Extension cannot use App Groups (free Apple IDs do
-- not allow them), so it talks to the API directly with a short-lived token.
-- The API stores the token plus the SFU signals produced for the extension.
create table if not exists screen_sessions (
  token text primary key,
  call_id uuid not null references calls(id) on delete cascade,
  user_id uuid not null references users(id) on delete cascade,
  peer_id text not null,
  room_name text,
  status text not null default 'pending' check (status in ('pending','streaming','ended')),
  created_at timestamptz not null default now(),
  last_seen_at timestamptz not null default now(),
  expires_at timestamptz not null
);
create index if not exists screen_sessions_call_idx on screen_sessions (call_id, peer_id);
create index if not exists screen_sessions_expiry_idx on screen_sessions (expires_at);

create table if not exists screen_session_events (
  id bigserial primary key,
  token text not null references screen_sessions(token) on delete cascade,
  data jsonb not null,
  created_at timestamptz not null default now()
);
create index if not exists screen_session_events_token_idx on screen_session_events (token, id);
