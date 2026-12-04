-- FIX-094 (PENDING, NOT APPLIED): completion columns for operation_idempotency, so markIdempotencyComplete has somewhere to write.
-- Before-state saved (live, 2026-12-04): columns id, tenant_id, user_id, operation, idempotency_key, response_hash, created_at, expires_at; unique (tenant_id, operation, idempotency_key); 6 rows.
-- The existing 6 rows get status 'pending' (they never recorded a completion); no row is deleted or changed otherwise.
ALTER TABLE public.operation_idempotency
  ADD COLUMN IF NOT EXISTS status text NOT NULL DEFAULT 'pending',
  ADD COLUMN IF NOT EXISTS response jsonb,
  ADD COLUMN IF NOT EXISTS completed_at timestamptz;
ALTER TABLE public.operation_idempotency
  ADD CONSTRAINT operation_idempotency_status_check CHECK (status IN ('pending','completed'));
-- Rollback: ALTER TABLE ... DROP CONSTRAINT operation_idempotency_status_check, DROP COLUMN status, response, completed_at.
