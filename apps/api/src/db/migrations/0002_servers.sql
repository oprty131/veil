-- Veil servers and channels: a default community every account can use.
create table if not exists servers (
  id uuid primary key default gen_random_uuid(),
  name text not null,
  slug text not null unique,
  icon_url text,
  is_default boolean not null default false,
  created_at timestamptz not null default now()
);

create table if not exists server_members (
  server_id uuid not null references servers(id) on delete cascade,
  user_id uuid not null references users(id) on delete cascade,
  role text not null default 'member' check (role in ('owner','admin','member')),
  joined_at timestamptz not null default now(),
  primary key (server_id, user_id)
);
create index if not exists server_members_user_idx on server_members (user_id);

create table if not exists channels (
  id uuid primary key default gen_random_uuid(),
  server_id uuid not null references servers(id) on delete cascade,
  name text not null,
  topic text,
  position int not null default 0,
  conversation_id uuid not null unique references conversations(id) on delete cascade,
  created_at timestamptz not null default now(),
  unique (server_id, name)
);
create index if not exists channels_server_idx on channels (server_id, position);

insert into servers (id, name, slug, is_default)
values ('11111111-1111-4111-8111-111111111111', 'Veil', 'veil', true)
on conflict (id) do nothing;

insert into conversations (id, kind, title, created_by, retention_days)
values
  ('22222222-2222-4222-8222-222222222201', 'group', 'general', null, null),
  ('22222222-2222-4222-8222-222222222202', 'group', 'random', null, null),
  ('22222222-2222-4222-8222-222222222203', 'group', 'media', null, null)
on conflict (id) do nothing;

insert into channels (id, server_id, name, topic, position, conversation_id)
values
  ('33333333-3333-4333-8333-333333333301', '11111111-1111-4111-8111-111111111111', 'general', 'Introductions, ideas, and everything Veil.', 1, '22222222-2222-4222-8222-222222222201'),
  ('33333333-3333-4333-8333-333333333302', '11111111-1111-4111-8111-111111111111', 'random', 'Off-topic, links, and late-night thoughts.', 2, '22222222-2222-4222-8222-222222222202'),
  ('33333333-3333-4333-8333-333333333303', '11111111-1111-4111-8111-111111111111', 'media', 'Images, clips, and things worth sharing.', 3, '22222222-2222-4222-8222-222222222203')
on conflict (id) do nothing;