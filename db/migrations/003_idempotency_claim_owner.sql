-- Each claim carries an owner token. Only the request holding the current token may store
-- the response or release the claim, so a request whose claim was taken over cannot touch it.
alter table idempotency_keys add column if not exists claim_id uuid;
