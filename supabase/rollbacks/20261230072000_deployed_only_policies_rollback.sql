-- 20261230072000_deployed_only_policies_rollback.sql
-- ============================================================================
-- تراجع عن 20261230072000_deployed_only_policies.sql.
--
-- بيشيل الخمسة عشر سياسة اللي الملف بينشئهم — وبس. مفيش أي مساس بصف ولا
-- بصلاحية، ومفيش أي جدول بيتلمس.
--
-- **على المنشورة ده مش تراجع بريء:** السياسات دي موجودة هناك من قبل الملف،
-- فالملف عليها no-op، والتراجع عليها هو اللي بيشيل حماية حقيقية — منع
-- الكتابة المباشرة على payments وcash_transactions.
-- **متشغّلوش على المنشورة.** الغرض منه البناء من الصفر والنسخ.
--
-- لا begin ولا commit: الرانر بيملك المعاملة.
-- ============================================================================

drop policy if exists activity_logs_tenant_restrict_delete on public.activity_logs;
drop policy if exists activity_logs_tenant_restrict_update on public.activity_logs;
drop policy if exists zzz_no_direct_cash_tx_insert on public.cash_transactions;
drop policy if exists custom_roles_select_own_or_admin on public.custom_roles;
drop policy if exists dpl_select_accounting on public.document_posting_log;
drop policy if exists expense_categories_select_perm on public.expense_categories;
drop policy if exists money_gate_baseline_read on public.money_gate_baseline;
drop policy if exists zzz_no_direct_payment_insert on public.payments;
drop policy if exists product_categories_select_perm on public.product_categories;
drop policy if exists quotes_select_perm on public.quotes;
drop policy if exists rfp_select_own_or_admin on public.role_field_permissions;
drop policy if exists rsp_select_own_or_admin on public.role_section_permissions;
drop policy if exists ulo_select_self_or_admin on public.user_limit_overrides;
drop policy if exists ulo_write_admin on public.user_limit_overrides;
drop policy if exists warehouses_select_perm on public.warehouses;
