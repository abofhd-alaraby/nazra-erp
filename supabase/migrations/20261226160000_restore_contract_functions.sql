-- 20261226160000_restore_contract_functions.sql
--
-- The restore path calls two database functions that no migration in this repository creates.
--
-- supabase/functions/restore-backup/index.ts calls:
--   rpc('restore_table_contract', { _tables })   and   rpc('restore_reference_contract', { _tables })
-- and the code right after the call is:
--   if (columnsErr || referencesErr) throw new Error("Restore contract unavailable");
-- so an RPC error stops the restore at this call site. The order of writes after this point is not
-- established by this excerpt alone.
--
-- The definitions are copied as-is from
-- drizzle/migrations/0012_secure_supplier_payments_and_restore_authority.sql (2026-11-29, now frozen).
-- That is the only definition in the repository. No comparison with the published database is part of
-- this review, and this migration makes no claim about what the published database contains.
-- Privileges are copied with them: no PUBLIC/anon/authenticated execute, service_role only.
--
-- Behaviour of the two functions as copied, measured on a clean build 2026-12-26:
--   * restore_table_contract carries a static list of 38 table names. A table outside that list returns
--     zero columns, silently - no error. Measured: restore_table_contract(['credit_note_items']) = 0 rows.
--   * restore_reference_contract does NOT apply that list. It returns single-column foreign keys for any
--     public table passed to it. Measured: restore_reference_contract(['credit_note_items']) = 4 rows,
--     while the same table returns 0 columns from restore_table_contract.
--   * restore_reference_contract filters on cardinality(conkey) = 1, so a composite foreign key is never
--     reported. The build has 0 composite foreign keys in public today (200 single-column ones), so the
--     filter excludes nothing at the moment - a limit to be aware of if a composite key is ever added.
--
-- Version stamp: 20261226160000. Chosen after checking every remote branch. 20261226120000 is already
-- used by supabase/verifications/20261226120000_DEPLOY_ORDER.md on fix/db-posted-functions-v8, and the
-- highest stamp in supabase/migrations across all branches is 20261226140000. 20261226160000 is unused
-- on every branch and leaves no ordering gap.
--
-- Measured on a clean build 2026-12-26: with this file the build is 281/281, and both functions exist
-- and return rows.

BEGIN;

CREATE OR REPLACE FUNCTION public.restore_table_contract(_tables text[])
RETURNS TABLE(table_name text, column_name text, data_type text, is_required boolean)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT c.relname::text, a.attname::text, format_type(a.atttypid, a.atttypmod)::text,
         (a.attnotnull AND NOT a.atthasdef)
  FROM pg_attribute a
  JOIN pg_class c ON c.oid = a.attrelid
  JOIN pg_namespace n ON n.oid = c.relnamespace
  WHERE n.nspname = 'public'
    AND c.relname = ANY(_tables)
    AND c.relname = ANY(ARRAY['customers','customer_addresses','customer_categories','customer_notes','customer_communications','customer_reminders','suppliers','supplier_notes','products','product_categories','product_variants','product_stock','warehouses','quotations','quotation_items','sales_orders','sales_order_items','invoices','invoice_items','payments','purchase_orders','purchase_order_items','supplier_payments','stock_movements','expenses','expense_categories','tasks','employees','bank_accounts','cash_registers','custom_roles','role_section_permissions','role_limits','user_tenants','company_settings','approval_chains','fiscal_periods','chart_of_accounts'])
    AND a.attnum > 0 AND NOT a.attisdropped AND a.attgenerated = '' AND a.attidentity = ''
    AND a.attname NOT IN ('tenant_id','created_at','updated_at')
  ORDER BY c.relname, a.attnum
$$;
REVOKE ALL ON FUNCTION public.restore_table_contract(text[]) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.restore_table_contract(text[]) TO service_role;

CREATE OR REPLACE FUNCTION public.restore_reference_contract(_tables text[])
RETURNS TABLE(table_name text, column_name text, target_table text, target_column text, target_has_tenant boolean)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT src.relname::text, sa.attname::text, tgt.relname::text, ta.attname::text,
         EXISTS (SELECT 1 FROM pg_attribute tt WHERE tt.attrelid = tgt.oid AND tt.attname = 'tenant_id' AND NOT tt.attisdropped)
  FROM pg_constraint con
  JOIN pg_class src ON src.oid = con.conrelid
  JOIN pg_namespace sn ON sn.oid = src.relnamespace
  JOIN pg_class tgt ON tgt.oid = con.confrelid
  JOIN pg_namespace tn ON tn.oid = tgt.relnamespace
  JOIN pg_attribute sa ON sa.attrelid = src.oid AND sa.attnum = con.conkey[1]
  JOIN pg_attribute ta ON ta.attrelid = tgt.oid AND ta.attnum = con.confkey[1]
  WHERE con.contype = 'f' AND cardinality(con.conkey) = 1
    AND sn.nspname = 'public' AND tn.nspname = 'public'
    AND src.relname = ANY(_tables)
    AND sa.attname <> 'tenant_id'
$$;
REVOKE ALL ON FUNCTION public.restore_reference_contract(text[]) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.restore_reference_contract(text[]) TO service_role;

COMMIT;
