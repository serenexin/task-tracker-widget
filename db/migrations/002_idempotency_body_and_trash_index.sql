-- Idempotency: a reused key with a different body is refused, not silently replayed.
alter table idempotency_keys add column if not exists body_hash text;
-- Trash purge scans only trashed rows.
create index if not exists tasks_deleted_idx on tasks (deleted_at) where deleted_at is not null;
