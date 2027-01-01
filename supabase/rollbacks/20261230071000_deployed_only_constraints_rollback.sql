-- 20261230071000_deployed_only_constraints_rollback.sql
-- ============================================================================
-- تراجع عن 20261230071000_deployed_only_constraints.sql.
--
-- بيشيل الـ11 قيد اللي الملف بيضيفهم. مفيش صف بيتلمس، ومفيش جدول بيتلمس.
--
-- **على المنشورة ده مش تراجع بريء:** القيود دي موجودة هناك من قبل الملف،
-- والتراجع عليها بيشيل حماية حقيقية — `payments_amount_positive` و
-- `payments_status_check` و`dpl_status_allowed` وغيرهم.
-- **متشغّلوش على المنشورة.**
--
-- لا begin ولا commit: الرانر بيملك المعاملة.
-- ============================================================================

alter table if exists public.payments drop constraint if exists payments_amount_positive;
alter table if exists public.payments drop constraint if exists payments_status_check;
alter table if exists public.document_posting_log drop constraint if exists dpl_status_allowed;
alter table if exists public.invoices drop constraint if exists invoices_approval_source_check;
alter table if exists public.posting_account_map drop constraint if exists posting_account_map_key_chk;
alter table if exists public.invoices drop constraint if exists invoices_warehouse_id_fkey;
alter table if exists public.money_gate_baseline drop constraint if exists money_gate_baseline_single_row;
alter table if exists public.money_gate_baseline drop constraint if exists money_gate_baseline_pkey;
alter table if exists private.migration_log drop constraint if exists migration_log_phase_check;
alter table if exists private.migration_log drop constraint if exists migration_log_pkey;
alter table if exists public._backfill_20261205_sales_role drop constraint if exists _backfill_20261205_sales_role_pkey;
