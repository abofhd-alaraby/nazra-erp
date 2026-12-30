# جدول الكائنات — فرع أ مقابل كتالوج الشغّالة

**وقت القياس:** 2026-12-30 11:43:06 (EET) · **الأساس:** `3b774bd` · **الرأس المقيس:** `57955ef` · **بناء `nazra_a`: 336 ميجريشن · 336 نجح · صفر فشل**

**اتجاه المقارنة:** الكتالوج يُقرأ من الطرفين بنفس استعلام SQL، مرة على الشغّالة ومرة على بناء فرع أ، والناتجين يتقارنان كنص. **مفيش تعريف مكتوب باليد في الجدول**، ومفيش بصمة جوّه ملف مستخدمة كدليل.

| # | النوع | الكائن | تعريفه على الشغّالة | تعريفه في البناء من الميجريشن | مطابق؟ |
|---|---|---|---|---|---|
| 2 | index | `public.invoices · idx_invoices_warehouse` | `CREATE INDEX idx_invoices_warehouse ON public.invoices USING btree (warehouse_id)` | `CREATE INDEX idx_invoices_warehouse ON public.invoices USING btree (warehouse_id)` | أيوه |
| 3 | column | `private.truncate_revoke_before · nspname` | `text not null=NO` | `text not null=NO` | أيوه |
| 4 | column | `private.truncate_revoke_before · relkind` | `"char" udt=char not null=NO` | `"char" udt=char not null=NO` | أيوه |
| 5 | column | `private.truncate_revoke_before · obj_oid` | `oid udt=oid not null=NO` | `oid udt=oid not null=NO` | أيوه |
| 6 | column | `private.truncate_revoke_before · acl_before` | `text not null=YES` | `text not null=YES` | أيوه |
| 7 | constraint | `private.truncate_revoke_before · truncate_revoke_before_pkey` | `PRIMARY KEY (obj_oid, role_name)` | `PRIMARY KEY (obj_oid, role_name)` | أيوه |
| 8 | rls | `public.money_gate_baseline · row level security` | `rls=true` | `rls=true` | أيوه |
| 9 | policy | `public.money_gate_baseline · money_gate_baseline_read` | `SELECT to authenticated using true` | `SELECT to authenticated using true` | أيوه |
| 10 | view option | `public.v_invoice_totals_exceptions · security_invoker` | `security_invoker=true` | `security_invoker=true` | أيوه |
| 11 | constraint | `public.backup_runs · backup_runs_status_chk` | `CHECK ((status = ANY (ARRAY['running'::text, 'ok'::text, 'failed'::text, 'abandoned'::text])))` | `CHECK ((status = ANY (ARRAY['running'::text, 'ok'::text, 'failed'::text, 'abandoned'::text])))` | أيوه |
| 12 | policy | `public.tenants · Admins can create tenants` | `INSERT to authenticated using - check has_role(auth.uid(), 'admin'::app_role)` | `INSERT to authenticated using - check has_role(auth.uid(), 'admin'::app_role)` | أيوه |
| 13 | policy | `public.tenants · Platform admins can insert tenants` | `INSERT to authenticated using - check is_platform_admin(auth.uid())` | `INSERT to authenticated using - check is_platform_admin(auth.uid())` | أيوه |
| 14 | policy | `public.tenants · Platform admins can update tenants` | `UPDATE to authenticated using is_platform_admin(auth.uid()) check is_platform_admin(auth.uid())` | `UPDATE to authenticated using is_platform_admin(auth.uid()) check is_platform_admin(auth.uid())` | أيوه |
| 15 | policy | `public.tenants · Tenant admins can update their tenant` | `UPDATE to authenticated using ((id = get_current_tenant()) AND has_role(auth.uid(), 'admin'::app_role)) check -` | `UPDATE to authenticated using ((id = get_current_tenant()) AND has_role(auth.uid(), 'admin'::app_role)) check -` | أيوه |
| 16 | policy | `public.user_tenants · Admins can manage tenant memberships` | `ALL to authenticated using ((tenant_id = get_current_tenant()) AND has_role(auth.uid(), 'admin'::app_role)) check -` | `ALL to authenticated using ((tenant_id = get_current_tenant()) AND has_role(auth.uid(), 'admin'::app_role)) check -` | أيوه |

## مصدر كل صف

| # | الملف | السطر في الميجريشن | الاستعلام |
|---|---|---|---|
| 2 | `20261230101000_repo_missing_constraints_indexes.sql` | `create index if not exists idx_invoices_warehouse on public.invoices using btree (warehouse_id);` | `select indexdef from pg_indexes where schemaname='public' and indexname='idx_invoices_warehouse'` |
| 3 | `20261230102000_truncate_revoke_before_columns.sql` | `add column if not exists nspname    text, add column if not exists relkind    "char", add column if not exists obj_oid    oid, add column if not exists acl_before text;` | `select data_type\|\|' not null='\|\|is_nullable from information_schema.columns where table_schema='private' and table_name='truncate_revoke_before' and column_name='nspname'` |
| 4 | `20261230102000_truncate_revoke_before_columns.sql` | `add column if not exists relkind    "char", add column if not exists obj_oid    oid, add column if not exists acl_before text;` | `select data_type\|\|' udt='\|\|udt_name\|\|' not null='\|\|is_nullable from information_schema.columns where table_schema='private' and table_name='truncate_revoke_before' and column_name='relkind'` |
| 5 | `20261230102000_truncate_revoke_before_columns.sql` | `add column if not exists obj_oid    oid, add column if not exists acl_before text;` | `select data_type\|\|' udt='\|\|udt_name\|\|' not null='\|\|is_nullable from information_schema.columns where table_schema='private' and table_name='truncate_revoke_before' and column_name='obj_oid'` |
| 6 | `20261230102000_truncate_revoke_before_columns.sql` | `add column if not exists acl_before text;` | `select data_type\|\|' not null='\|\|is_nullable from information_schema.columns where table_schema='private' and table_name='truncate_revoke_before' and column_name='acl_before'` |
| 7 | `20261230104000_shape_parity_pkey_and_status_chk.sql` | `and conname = 'truncate_revoke_before_pkey' and pg_get_constraintdef(oid) <> 'PRIMARY KEY (obj_oid, role_name)' ) then execute 'alter table private.truncate_revoke_before drop constraint truncate_revoke_before_pkey';` | `select pg_get_constraintdef(oid) from pg_constraint where conrelid='private.truncate_revoke_before'::regclass and conname='truncate_revoke_before_pkey'` |
| 8 | `20261230103000_security_parity_rls_and_invoker.sql` | `execute 'alter table public.money_gate_baseline enable row level security';` | `select 'rls='\|\|relrowsecurity from pg_class where oid='public.money_gate_baseline'::regclass` |
| 9 | `20261230103000_security_parity_rls_and_invoker.sql` | `and policyname = 'money_gate_baseline_read' ) then execute 'create policy money_gate_baseline_read on public.money_gate_baseline for select to authenticated using (true)';` | `select cmd\|\|' to '\|\|array_to_string(roles,',')\|\|' using '\|\|coalesce(qual,'-') from pg_policies where schemaname='public' and tablename='money_gate_baseline' and policyname='money_gate_baseline_read'` |
| 10 | `20261230103000_security_parity_rls_and_invoker.sql` | `execute 'alter view public.v_invoice_totals_exceptions set (security_invoker = true)';` | `select coalesce(array_to_string(reloptions,','),'(none)') from pg_class where oid='public.v_invoice_totals_exceptions'::regclass` |
| 11 | `20261230104000_shape_parity_pkey_and_status_chk.sql` | `execute 'alter table public.backup_runs drop constraint if exists backup_runs_status_chk';` | `select pg_get_constraintdef(oid) from pg_constraint where conrelid='public.backup_runs'::regclass and conname='backup_runs_status_chk'` |
| 12 | `20261230105000_revert_h01a_tenant_policies.sql` | `drop policy if exists "Admins can create tenants" on public.tenants;` | `select cmd\|\|' to '\|\|array_to_string(roles,',')\|\|' using '\|\|coalesce(qual,'-')\|\|' check '\|\|coalesce(with_check,'-') from pg_policies where schemaname='public' and tablename='tenants' and policyname='Admins can create tenants'` |
| 13 | `20261230105000_revert_h01a_tenant_policies.sql` | `drop policy if exists "Platform admins can insert tenants" on public.tenants;` | `select cmd\|\|' to '\|\|array_to_string(roles,',')\|\|' using '\|\|coalesce(qual,'-')\|\|' check '\|\|coalesce(with_check,'-') from pg_policies where schemaname='public' and tablename='tenants' and policyname='Platform admins can insert tenants'` |
| 14 | `20261230105000_revert_h01a_tenant_policies.sql` | `drop policy if exists "Platform admins can update tenants" on public.tenants;` | `select cmd\|\|' to '\|\|array_to_string(roles,',')\|\|' using '\|\|coalesce(qual,'-')\|\|' check '\|\|coalesce(with_check,'-') from pg_policies where schemaname='public' and tablename='tenants' and policyname='Platform admins can update tenants'` |
| 15 | `20261230105000_revert_h01a_tenant_policies.sql` | `drop policy if exists "Tenant admins can update their tenant" on public.tenants;` | `select cmd\|\|' to '\|\|array_to_string(roles,',')\|\|' using '\|\|coalesce(qual,'-')\|\|' check '\|\|coalesce(with_check,'-') from pg_policies where schemaname='public' and tablename='tenants' and policyname='Tenant admins can update their tenant'` |
| 16 | `20261230105000_revert_h01a_tenant_policies.sql` | `drop policy if exists "Admins can manage tenant memberships" on public.user_tenants;` | `select cmd\|\|' to '\|\|array_to_string(roles,',')\|\|' using '\|\|coalesce(qual,'-')\|\|' check '\|\|coalesce(with_check,'-') from pg_policies where schemaname='public' and tablename='user_tenants' and policyname='Admins can manage tenant memberships'` |

## كائن اتشال من فرع أ بعد القياس

**`chart_of_accounts_code_key`** كان في الميجريشن `20261230101000` جاي من كتالوج الشغّالة المأخوذ قبل ٠٠:٠٧Z. القياس وقت إعداد الجدول (استعلام `pg_constraint` على `public.chart_of_accounts`) طلع إنه **مش موجود على الشغّالة**؛ اللي موجود عليها فهرس فريد دالّي `ux_chart_of_accounts_tenant_code = UNIQUE (COALESCE(tenant_id,'0000…'::uuid), code)`، وهو موجود في الريبو أصلاً. اتشال في الكوميت `57955ef`، والبناء بعده: `chart_of_accounts_code_key` = 0 · `ux_chart_of_accounts_tenant_code` = 1.

## فروق مش مطابقة

مفيش صف غير مطابق في الـ16.