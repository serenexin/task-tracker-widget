-- Idempotency records are now written in the same transaction as the change, so a record
-- always has its response. claim_id (003) is no longer used.
alter table idempotency_keys drop column if exists claim_id;
