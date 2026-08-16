-- Reasoning Hub — Supabase (Postgres) schema
-- Run this once in Supabase → SQL Editor → New Query → Run.

create table if not exists users (
  id            bigint generated always as identity primary key,
  email         text not null unique,
  password_hash text not null,
  name          text,
  phone         text,
  instagram_url text,
  tiktok_url    text,
  role          text not null default 'user' check (role in ('user', 'admin')),
  suspended     boolean not null default false,   -- admin can pause an account without deleting it
  max_files     integer not null default 10,      -- admin-adjustable cap on this user's saved documents
  created_at    timestamptz not null default now()
);

-- Safe to re-run against a database that predates these columns:
alter table users add column if not exists max_files integer not null default 10;
alter table users add column if not exists phone text;
alter table users add column if not exists instagram_url text;
alter table users add column if not exists tiktok_url text;

create table if not exists kv (
  scope_user_id bigint not null,   -- 0 = shared/global scope, otherwise a users.id
  app           text not null,     -- 'matrix' | 'reasoning' | 'prep30' | ...
  key           text not null,
  value         text not null,
  updated_at    timestamptz not null default now(),
  primary key (scope_user_id, app, key)
);

create index if not exists idx_kv_app_key on kv (app, key);

-- Files are now stored in Supabase Storage (a bucket called "documents"),
-- not on local disk — local disk doesn't persist on Netlify. This table
-- just tracks metadata; storage_path points at the actual file in the bucket.
create table if not exists files (
  id            bigint generated always as identity primary key,
  owner_id      bigint not null references users(id) on delete cascade,
  original_name text not null,
  title         text,        -- optional display title; falls back to original_name if blank
  description   text,        -- optional description shown on Public Files
  storage_path  text not null unique,   -- path inside the "documents" bucket
  mime_type     text not null,
  size_bytes    bigint not null,
  is_public     boolean not null default false,
  access_mode   text not null default 'open' check (access_mode in ('open', 'restricted')),
  created_at    timestamptz not null default now()
);

alter table files add column if not exists title text;
alter table files add column if not exists description text;
alter table files add column if not exists access_mode text not null default 'open';
alter table files drop constraint if exists files_access_mode_check;
alter table files add constraint files_access_mode_check check (access_mode in ('open', 'restricted'));

create index if not exists idx_files_owner on files (owner_id);
create index if not exists idx_files_public on files (is_public);

-- "Protected" public files (is_public = true, access_mode = 'restricted') stay
-- listed on Public Files but can't be opened until the owner approves a
-- request. One row per (file, requester) — re-requesting after a denial just
-- flips the same row back to pending (see db.js requestFileAccess).
create table if not exists file_access_requests (
  id            bigint generated always as identity primary key,
  file_id       bigint not null references files(id) on delete cascade,
  requester_id  bigint not null references users(id) on delete cascade,
  status        text not null default 'pending' check (status in ('pending', 'approved', 'denied')),
  created_at    timestamptz not null default now(),
  decided_at    timestamptz,
  unique (file_id, requester_id)
);

create index if not exists idx_far_file on file_access_requests (file_id);
create index if not exists idx_far_requester on file_access_requests (requester_id);

-- Admin-to-user messages, shown as a popup toast the next time that user
-- loads any page. read_at is set once the user dismisses it.
create table if not exists messages (
  id            bigint generated always as identity primary key,
  recipient_id  bigint not null references users(id) on delete cascade,
  sender_id     bigint references users(id) on delete set null,
  body          text not null,
  created_at    timestamptz not null default now(),
  read_at       timestamptz
);

create index if not exists idx_messages_recipient_unread on messages (recipient_id) where read_at is null;

-- Backend uses the SERVICE ROLE key, which bypasses RLS entirely — this is
-- a safety net against the anon/public key ever touching these tables.
alter table users enable row level security;
alter table kv enable row level security;
alter table files enable row level security;
alter table messages enable row level security;
alter table file_access_requests enable row level security;
