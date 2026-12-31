-- تراجع W2-01: إرجاع التنفيذ للمستخدم على نفس الدوال
do $$
declare
  _targets text[] := array['assign_new_user_role','ensure_credit_note_posting_accounts',
    'purge_old_activity_logs','purge_orphan_activity_logs','recompute_register_balance',
    'state_log_write','log_slow_query','nz_stock_adjust','platform_grant_admin',
    'platform_revoke_admin','platform_set_subscription','save_user_limits',
    'save_user_permission_changes','create_invite'];
  r record;
begin
  for r in select p.oid::regprocedure as sig from pg_proc p join pg_namespace n on n.oid = p.pronamespace
           where n.nspname = 'public' and p.proname = any(_targets)
  loop
    execute format('grant execute on function %s to authenticated', r.sig);
  end loop;
end $$;

-- ملاحظة: التراجع بيرجّع كل حاجة ما عدا منح service_role اللي الحزمة ضافته (بيفضل، ومش ضار).
