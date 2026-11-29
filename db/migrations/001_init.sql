-- Task Widget schema v1. Same file runs locally and on Supabase.
-- Row level security is ON with no policies: anon / authenticated roles see nothing.
-- The API connects as the database owner (service role) server side only.

create table if not exists projects (
  id          bigint generated always as identity primary key,
  parent_id   bigint references projects(id),
  name        text not null check (length(name) between 1 and 200),
  color       text,
  icon        text,
  sort        integer not null default 0,
  archived_at timestamptz,
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now()
);

create table if not exists tasks (
  id           bigint generated always as identity primary key,
  title        text not null check (length(title) between 1 and 500),
  notes        text,
  project_id   bigint references projects(id),
  urgent       boolean not null default false,
  important    boolean not null default false,
  due_date     date,
  due_time     time,
  today_date   date,
  today_sort   integer,
  status       text not null default 'open' check (status in ('open', 'done')),
  completed_at timestamptz,
  question     text,
  answer       text,
  created_by   text not null check (created_by in ('owner', 'agent')),
  updated_by   text not null check (updated_by in ('owner', 'agent')),
  deleted_at   timestamptz,
  created_at   timestamptz not null default now(),
  updated_at   timestamptz not null default now()
);
create index if not exists tasks_today_idx on tasks (today_date) where deleted_at is null;
create index if not exists tasks_status_idx on tasks (status) where deleted_at is null;
create index if not exists tasks_project_idx on tasks (project_id);

create table if not exists focus_sessions (
  id         bigint generated always as identity primary key,
  task_id    bigint not null references tasks(id) on delete cascade,
  started_at timestamptz not null default now(),
  ended_at   timestamptz,
  seconds    integer
);
create index if not exists focus_task_idx on focus_sessions (task_id);
create unique index if not exists focus_one_running on focus_sessions ((true)) where ended_at is null;

create table if not exists activity_log (
  id         bigint generated always as identity primary key,
  at         timestamptz not null default now(),
  actor      text not null check (actor in ('owner', 'agent')),
  action     text not null,
  task_id    bigint references tasks(id) on delete set null,
  project_id bigint references projects(id) on delete set null,
  before     jsonb,
  after      jsonb,
  undone_at  timestamptz
);
create index if not exists activity_task_idx on activity_log (task_id);

create table if not exists api_keys (
  id           bigint generated always as identity primary key,
  name         text not null,
  actor        text not null check (actor in ('owner', 'agent')),
  key_hash     text not null unique,
  created_at   timestamptz not null default now(),
  revoked_at   timestamptz,
  last_used_at timestamptz
);

create table if not exists rate_counters (
  key_id       bigint not null references api_keys(id) on delete cascade,
  window_start timestamptz not null,
  count        integer not null default 0,
  primary key (key_id, window_start)
);

create table if not exists idempotency_keys (
  key_id     bigint not null references api_keys(id) on delete cascade,
  idem_key   text not null,
  method     text not null,
  path       text not null,
  status     integer,
  body       jsonb,
  created_at timestamptz not null default now(),
  primary key (key_id, idem_key)
);

alter table projects         enable row level security;
alter table tasks            enable row level security;
alter table focus_sessions   enable row level security;
alter table activity_log     enable row level security;
alter table api_keys         enable row level security;
alter table rate_counters    enable row level security;
alter table idempotency_keys enable row level security;
