#!/usr/bin/env bash
# W2 · اختبار دخان للـ١٤ دالة اللي الحزمة سحبت تنفيذها من authenticated
# على بناء نضيف: كل دالة لازم تكون (أ) مرفوضة للمستخدم و(ب) شغالة للخدمة.
set -uo pipefail
DB="${DB:-postgres://postgres@/nazra?host=/tmp/pg/lab}"
NAMES=(assign_new_user_role ensure_credit_note_posting_accounts purge_old_activity_logs
       purge_orphan_activity_logs recompute_register_balance state_log_write log_slow_query
       nz_stock_adjust platform_grant_admin platform_revoke_admin platform_set_subscription
       save_user_limits save_user_permission_changes create_invite)
printf '%-40s %-12s %-12s %s\n' "الدالة" "للمستخدم" "للخدمة" "في المستودع"
for n in "${NAMES[@]}"; do
  read -r exists auth svc <<<"$(psql "$DB" -X -tA -F' ' -c "
    select count(*) > 0,
           coalesce(bool_or(has_function_privilege('authenticated', p.oid, 'EXECUTE')), false),
           coalesce(bool_or(has_function_privilege('service_role', p.oid, 'EXECUTE')), false)
    from pg_proc p join pg_namespace ns on ns.oid = p.pronamespace
    where ns.nspname = 'public' and p.proname = '$n'")"
  if [ "$exists" != "t" ]; then printf '%-40s %-12s %-12s %s\n' "$n" "-" "-" "غايبة"; continue; fi
  a=$([ "$auth" = "t" ] && echo "مفتوحة ✗" || echo "مسحوبة ✓")
  s=$([ "$svc" = "t" ] && echo "شغالة ✓" || echo "مقفولة ✗")
  printf '%-40s %-12s %-12s %s\n' "$n" "$a" "$s" "موجودة"
done
