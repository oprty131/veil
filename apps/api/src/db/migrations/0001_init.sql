-- Veil core schema
create extension if not exists pgcrypto;

create table users (
  id uuid primary key default gen_random_uuid(),
  username text not null,
  handle text not null,
  display_name text not null,
  avatar_url text,
  password_hash text not null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  last_seen_at timestamptz
);
create unique index users_handle_key on users (handle);

create table devices (
  id uuid primary key,
  user_id uuid not null references users(id) on delete cascade,
  name text not null,
  platform text not null default 'unknown' check (platform in ('ios','android','macos','windows','web','unknown')),
  created_at timestamptz not null default now(),
  last_seen_at timestamptz not null default now(),
  revoked_at timestamptz
);
create index devices_user_idx on devices (user_id);

create table sessions (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references users(id) on delete cascade,
  device_id uuid not null references devices(id) on delete cascade,
  refresh_hash text not null unique,
  expires_at timestamptz not null,
  created_at timestamptz not null default now(),
  last_used_at timestamptz not null default now(),
  revoked_at timestamptz,
  ip text,
  user_agent text
);
create index sessions_user_idx on sessions (user_id);
create index sessions_device_idx on sessions (device_id);

create table conversations (
  id uuid primary key default gen_random_uuid(),
  kind text not null check (kind in ('direct','group')),
  title text,
  avatar_url text,
  created_by uuid references users(id) on delete set null,
  direct_key text unique,
  retention_days int check (retention_days is null or retention_days between 1 and 3650),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  last_message_seq bigint,
  last_message_at timestamptz
);
create index conversations_updated_idx on conversations (updated_at desc);

create table conversation_members (
  conversation_id uuid not null references conversations(id) on delete cascade,
  user_id uuid not null references users(id) on delete cascade,
  role text not null default 'member' check (role in ('owner','admin','member')),
  joined_at timestamptz not null default now(),
  last_read_seq bigint not null default 0,
  last_delivered_seq bigint not null default 0,
  muted_until timestamptz,
  primary key (conversation_id, user_id)
);
create index conversation_members_user_idx on conversation_members (user_id);

create table messages (
  seq bigint generated always as identity primary key,
  id uuid not null default gen_random_uuid() unique,
  conversation_id uuid not null references conversations(id) on delete cascade,
  sender_id uuid references users(id) on delete set null,
  client_id text,
  type text not null default 'text' check (type in ('text','image','video','audio','file','system','call')),
  body jsonb not null default '{}'::jsonb,
  reply_to uuid references messages(id) on delete set null,
  created_at timestamptz not null default now(),
  edited_at timestamptz,
  deleted_at timestamptz,
  archived_at timestamptz,
  archive_segment_id uuid,
  meta jsonb not null default '{}'::jsonb
);
create unique index messages_client_idem on messages (conversation_id, sender_id, client_id) where client_id is not null;
create index messages_conversation_seq_idx on messages (conversation_id, seq desc);
create index messages_archivable_idx on messages (conversation_id, seq) where archived_at is null and deleted_at is null;

create table attachments (
  id uuid primary key default gen_random_uuid(),
  message_id uuid references messages(id) on delete cascade,
  uploader_id uuid references users(id) on delete set null,
  kind text not null check (kind in ('image','video','audio','file')),
  filename text not null,
  mime text not null,
  bytes bigint not null,
  width int,
  height int,
  duration_ms int,
  storage text not null default 'local',
  storage_key text not null,
  sha256 text,
  telegram_file_id text,
  archived_at timestamptz,
  created_at timestamptz not null default now()
);
create index attachments_message_idx on attachments (message_id);
create index attachments_uploader_idx on attachments (uploader_id) where message_id is null;

create table reactions (
  message_id uuid not null references messages(id) on delete cascade,
  user_id uuid not null references users(id) on delete cascade,
  emoji text not null,
  created_at timestamptz not null default now(),
  primary key (message_id, user_id, emoji)
);

create table calls (
  id uuid primary key default gen_random_uuid(),
  conversation_id uuid not null references conversations(id) on delete cascade,
  initiator_id uuid references users(id) on delete set null,
  mode text not null check (mode in ('audio','video')),
  provider text not null check (provider in ('livekit','mesh')),
  status text not null default 'ringing' check (status in ('ringing','active','ended','missed','declined')),
  room_name text,
  created_at timestamptz not null default now(),
  started_at timestamptz,
  ended_at timestamptz
);
create index calls_conversation_idx on calls (conversation_id, created_at desc);
create index calls_open_idx on calls (status) where status in ('ringing','active');

create table call_participants (
  call_id uuid not null references calls(id) on delete cascade,
  user_id uuid not null references users(id) on delete cascade,
  state text not null default 'invited' check (state in ('invited','joined','left','declined')),
  joined_at timestamptz,
  left_at timestamptz,
  primary key (call_id, user_id)
);

create table blocks (
  user_id uuid not null references users(id) on delete cascade,
  blocked_id uuid not null references users(id) on delete cascade,
  created_at timestamptz not null default now(),
  primary key (user_id, blocked_id)
);

create table push_tokens (
  token text primary key,
  user_id uuid not null references users(id) on delete cascade,
  device_id uuid references devices(id) on delete cascade,
  platform text not null default 'unknown',
  created_at timestamptz not null default now(),
  last_used_at timestamptz
);
create index push_tokens_user_idx on push_tokens (user_id);

create table archive_segments (
  id uuid primary key default gen_random_uuid(),
  conversation_id uuid not null references conversations(id) on delete cascade,
  from_seq bigint not null,
  to_seq bigint not null,
  message_count int not null,
  bytes bigint not null,
  sha256 text not null,
  telegram_message_id bigint,
  telegram_file_id text,
  telegram_chat_id text,
  created_at timestamptz not null default now(),
  unique (conversation_id, from_seq, to_seq)
);
create index archive_segments_conv_idx on archive_segments (conversation_id, from_seq, to_seq);

alter table messages
  add constraint messages_archive_segment_fk
  foreign key (archive_segment_id) references archive_segments(id) on delete set null;

create table archive_runs (
  id bigint generated always as identity primary key,
  started_at timestamptz not null default now(),
  finished_at timestamptz,
  conversations int not null default 0,
  messages_archived int not null default 0,
  bytes bigint not null default 0,
  error text
);

create or replace function set_updated_at() returns trigger as $$
begin
  new.updated_at = now();
  return new;
end;
$$ language plpgsql;

create trigger users_updated_at before update on users
  for each row execute function set_updated_at();
create trigger conversations_updated_at before update on conversations
  for each row execute function set_updated_at();
