-- An "undo" row remembers which change it cancelled, so undoing an older change can tell a
-- later change that still stands from one that was already cancelled.
alter table activity_log add column if not exists undoes_id bigint;
