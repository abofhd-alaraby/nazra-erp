-- =============================================
-- Triggers that run on the published database and were missing from the repo
--
-- Baseline (2026-12-27): published database 307 triggers, repo built from scratch 309.
--   Missing here: 18 triggers in public. The 11 the diff also shows in storage are the
--   platform's own (Supabase storage), not ours.
--   Present only in the repo: the 29 duplicate trg_set_tenant_id triggers plus
--   on_profile_created_assign_tenant on public.profiles — both handled in the next file.
--
-- Method: pg_get_triggerdef() from the published catalog, verbatim. Each trigger is dropped
--   first so the file is idempotent; a dropped trigger is re-created in the same transaction.
--
-- NOT APPLIED to the published database. It already carries all of them.
-- =============================================

BEGIN;

-- public.activity_logs · activity_logs_no_delete
DROP TRIGGER IF EXISTS activity_logs_no_delete ON public.activity_logs;
CREATE TRIGGER activity_logs_no_delete BEFORE DELETE ON public.activity_logs FOR EACH ROW EXECUTE FUNCTION activity_logs_append_only();

-- public.activity_logs · activity_logs_no_truncate
DROP TRIGGER IF EXISTS activity_logs_no_truncate ON public.activity_logs;
CREATE TRIGGER activity_logs_no_truncate BEFORE TRUNCATE ON public.activity_logs FOR EACH STATEMENT EXECUTE FUNCTION activity_logs_append_only();

-- public.activity_logs · activity_logs_no_update
DROP TRIGGER IF EXISTS activity_logs_no_update ON public.activity_logs;
CREATE TRIGGER activity_logs_no_update BEFORE UPDATE ON public.activity_logs FOR EACH ROW EXECUTE FUNCTION activity_logs_append_only();

-- public.activity_logs · activity_logs_redact
DROP TRIGGER IF EXISTS activity_logs_redact ON public.activity_logs;
CREATE TRIGGER activity_logs_redact BEFORE INSERT ON public.activity_logs FOR EACH ROW EXECUTE FUNCTION activity_logs_redact();

-- public.audit_trail · audit_trail_no_delete
DROP TRIGGER IF EXISTS audit_trail_no_delete ON public.audit_trail;
CREATE TRIGGER audit_trail_no_delete BEFORE DELETE ON public.audit_trail FOR EACH ROW EXECUTE FUNCTION audit_trail_append_only();

-- public.audit_trail · audit_trail_no_truncate
DROP TRIGGER IF EXISTS audit_trail_no_truncate ON public.audit_trail;
CREATE TRIGGER audit_trail_no_truncate BEFORE TRUNCATE ON public.audit_trail FOR EACH STATEMENT EXECUTE FUNCTION audit_trail_append_only();

-- public.audit_trail · audit_trail_no_update
DROP TRIGGER IF EXISTS audit_trail_no_update ON public.audit_trail;
CREATE TRIGGER audit_trail_no_update BEFORE UPDATE ON public.audit_trail FOR EACH ROW EXECUTE FUNCTION audit_trail_append_only();

-- public.audit_trail · audit_trail_redact
DROP TRIGGER IF EXISTS audit_trail_redact ON public.audit_trail;
CREATE TRIGGER audit_trail_redact BEFORE INSERT ON public.audit_trail FOR EACH ROW EXECUTE FUNCTION audit_trail_redact();

-- public.customers · zzz_guard_customer_credit_ceiling
DROP TRIGGER IF EXISTS zzz_guard_customer_credit_ceiling ON public.customers;
CREATE TRIGGER zzz_guard_customer_credit_ceiling BEFORE INSERT OR UPDATE OF credit_limit ON public.customers FOR EACH ROW EXECUTE FUNCTION ulim_guard_customer_credit_ceiling();

-- public.expenses · trg_block_client_expense_status
DROP TRIGGER IF EXISTS trg_block_client_expense_status ON public.expenses;
CREATE TRIGGER trg_block_client_expense_status BEFORE UPDATE ON public.expenses FOR EACH ROW EXECUTE FUNCTION block_client_expense_status_change();

-- public.expenses · trg_force_client_expense_pending
DROP TRIGGER IF EXISTS trg_force_client_expense_pending ON public.expenses;
CREATE TRIGGER trg_force_client_expense_pending BEFORE INSERT ON public.expenses FOR EACH ROW EXECUTE FUNCTION force_client_expense_pending();

-- public.invoices · zzz_guard_invoice_ceiling
DROP TRIGGER IF EXISTS zzz_guard_invoice_ceiling ON public.invoices;
CREATE TRIGGER zzz_guard_invoice_ceiling BEFORE INSERT OR UPDATE OF total_amount ON public.invoices FOR EACH ROW EXECUTE FUNCTION ulim_guard_invoice_ceiling();

-- public.migration_log · migration_log_no_delete
DROP TRIGGER IF EXISTS migration_log_no_delete ON public.migration_log;
CREATE TRIGGER migration_log_no_delete BEFORE DELETE ON public.migration_log FOR EACH ROW EXECUTE FUNCTION migration_log_append_only();

-- public.migration_log · migration_log_no_truncate
DROP TRIGGER IF EXISTS migration_log_no_truncate ON public.migration_log;
CREATE TRIGGER migration_log_no_truncate BEFORE TRUNCATE ON public.migration_log FOR EACH STATEMENT EXECUTE FUNCTION migration_log_append_only();

-- public.migration_log · migration_log_no_update
DROP TRIGGER IF EXISTS migration_log_no_update ON public.migration_log;
CREATE TRIGGER migration_log_no_update BEFORE UPDATE ON public.migration_log FOR EACH ROW EXECUTE FUNCTION migration_log_append_only();

-- public.migration_log · migration_log_stamp
DROP TRIGGER IF EXISTS migration_log_stamp ON public.migration_log;
CREATE TRIGGER migration_log_stamp BEFORE INSERT ON public.migration_log FOR EACH ROW EXECUTE FUNCTION migration_log_stamp();

-- public.payments · trg_guard_payment_customer_matches_invoice
DROP TRIGGER IF EXISTS trg_guard_payment_customer_matches_invoice ON public.payments;
CREATE TRIGGER trg_guard_payment_customer_matches_invoice BEFORE INSERT OR UPDATE ON public.payments FOR EACH ROW EXECUTE FUNCTION guard_payment_customer_matches_invoice();

-- public.payments · trg_sync_payment_cash_movement
DROP TRIGGER IF EXISTS trg_sync_payment_cash_movement ON public.payments;
CREATE TRIGGER trg_sync_payment_cash_movement AFTER INSERT OR DELETE ON public.payments FOR EACH ROW EXECUTE FUNCTION sync_payment_cash_movement();

COMMIT;
