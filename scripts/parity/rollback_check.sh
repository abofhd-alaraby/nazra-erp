#!/usr/bin/env bash
# فحص ملفات الرجوع الثمانية مقابل ميجريشناتها — على بناء معزول.
# الاستخدام: rollback_check.sh "<dsn>"
# الترتيب: عكسي بالتاريخ (الأحدث الأول)، وكل ملف بيوقف لو الميجريشن مش مطبّق.
set -u
DSN=${1:?usage: rollback_check.sh "<dsn>"}
PSQL=$(command -v psql)
cd "$(dirname "$0")/../.." || exit 1

FILES=(
  20261230107000_grants_tenants_write_authenticated_rollback
  20261230106000_grants_match_live_residual_rollback
  20261230105000_revert_h01a_tenant_policies_rollback
  20261230104000_shape_parity_pkey_and_status_chk_rollback
  20261230103000_security_parity_rls_and_invoker_rollback
  20261230102000_truncate_revoke_before_columns_rollback
  20261230101000_repo_missing_constraints_indexes_rollback
  20261230095000_grants_match_live_rollback
)

echo "## قاعدة القياس: $DSN"
echo "## الرأس: $(git rev-parse HEAD)"
echo "## شجرة الميجريشنات (subtree ‏supabase/migrations): $(git rev-parse HEAD:supabase/migrations)"
echo "## عدد ملفات الميجريشن: $(git ls-tree -r --name-only HEAD:supabase/migrations | grep -c '\.sql$')"
echo "## ترتيب الرجوع: عكسي بالتاريخ (الأحدث الأول)"
echo "## كل ملف بيتنفذ بـ--single-transaction (نفس ضمان run_package.sh) — فشل في النص بيرجّع الملف كله"
echo
for f in "${FILES[@]}"; do
  echo "### $f"
  out=$("$PSQL" -X -q --single-transaction -v ON_ERROR_STOP=1 -d "$DSN" -f "supabase/rollbacks/$f.sql" 2>&1)
  rc=$?
  if [ $rc -eq 0 ]; then
    echo "    الناتج: تم بدون خطأ (exit 0)"
  else
    echo "    الناتج: فشل (exit $rc)"
    printf '%s\n' "$out" | grep -E '^(ERROR|psql:.*ERROR)' | head -3 | sed 's/^/    /'
  fi
  [ -n "$out" ] && printf '%s\n' "$out" | grep -v -E '^(ERROR|psql:)' | head -5 | sed 's/^/    /'
  echo
done

echo "## حالة الكتالوج بعد الرجوع"
"$PSQL" -X -q -A -t -d "$DSN" -c "
select 'أعمدة private.truncate_revoke_before = ' || string_agg(column_name, ',' order by ordinal_position)
  from information_schema.columns where table_schema='private' and table_name='truncate_revoke_before'
union all select 'فهرس idx_invoices_warehouse = ' || count(*)::text from pg_indexes where indexname='idx_invoices_warehouse'
union all select 'سياسات tenants/user_tenants = ' || count(*)::text from pg_policies where schemaname='public' and tablename in ('tenants','user_tenants')
union all select 'منح الجداول (public/private) = ' || count(*)::text from information_schema.role_table_grants where table_schema in ('public','private')
union all select 'منح الدوال (public/private) = ' || count(*)::text from information_schema.routine_privileges where routine_schema in ('public','private')
union all select 'RLS على money_gate_baseline = ' || relrowsecurity::text from pg_class where oid='public.money_gate_baseline'::regclass
union all select 'security_invoker = ' || coalesce((select option_value::text from pg_options_to_table((select reloptions from pg_class where relname='money_gate_baseline_view')) where option_name='security_invoker'),'لا يوجد')
" 2>&1 | sed 's/^/    /'
