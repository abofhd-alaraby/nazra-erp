-- ===================================================================================
-- HISTORICAL RECORD ONLY — DO NOT RUN.  |  سجل تاريخي فقط — لا يُشغَّل.
--
-- Frozen 2026-12-26. This is the second migration path in the repository (drizzle-kit,
-- 22 files, last touched 2026-11-29). It was applied by hand to the published database
-- (see docs/governance/) but it is NOT part of a clean build: supabase/migrations is the
-- only source of schema from now on.
--
-- Measured 2026-12-26 on a clean build of the 280 supabase migrations:
--   * guard_period_reopening, guard_journal_dimension_tenant, prevent_tenant_reassignment,
--     guard_employee_self_salary, guard_customer_credit_limit, restore_reference_contract,
--     restore_table_contract  — not created by any migration (repo-side gap)
--   * atomic_customer_balance_update / atomic_supplier_balance_update — deliberately dropped
--     by 20261205190000 / 20261205200000, so their absence is correct
--
-- Nothing here is converted into a migration yet: the published database has to be read first
-- so that each object is classified as either a template gap or a new decision.
-- See docs/governance/DRIZZLE_FROZEN.md.
-- ===================================================================================
-- OPA-STORAGE-001: restrict restore-snapshots and logos to admin management.
-- Authorized by the user on 2026-11-13 as an explicit Smart Freeze exception for storage policies.

-- restore-snapshots: client writes and deletes were already impossible. The two
-- "no direct write/delete" rules were PERMISSIVE with a constant-false clause, so
-- they granted nothing; RLS default-deny is the real guard. Dropping them keeps the
-- exact same posture and removes the misleading rules.
DROP POLICY IF EXISTS "Snapshot files no direct write" ON storage.objects;
DROP POLICY IF EXISTS "Snapshot files no direct delete" ON storage.objects;

-- Read path: was admin OR tenant owner. The restore flow downloads through the
-- service role inside the edge functions, so no client read is required.
DROP POLICY IF EXISTS "Snapshot files readable by admin or tenant owner" ON storage.objects;
CREATE POLICY "Snapshot files readable by admin only"
ON storage.objects
FOR SELECT
TO authenticated
USING (
  bucket_id = 'restore-snapshots'
  AND public.has_role(auth.uid(), 'admin')
);

-- logos: upload/replace/delete stay admin-only (existing policies untouched).
-- Read: close the cross-tenant hole that let any signed-in user read root-level
-- objects; bind those to their uploader, keep tenant-foldered logos readable by
-- tenant members, and let admins always read.
DROP POLICY IF EXISTS "Tenant users can view their logos" ON storage.objects;
CREATE POLICY "Tenant users can view their logos"
ON storage.objects
FOR SELECT
TO authenticated
USING (
  bucket_id = 'logos'
  AND (
    public.has_role(auth.uid(), 'admin')
    OR public.storage_tenant_from_path(name) = public.get_current_tenant()
    OR owner = auth.uid()
  )
);