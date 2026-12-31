-- ============================================================================
-- W2-01 · الموجة ٢ — سحب التنفيذ من دوال SECURITY DEFINER بتكتب ومالهاش مستدعي
-- ----------------------------------------------------------------------------
-- البند: ١٠٨ دالة definer متاحة للمستخدم، ٢٥ منهم بيكتبوا (قياس ٢٩ ديسمبر).
-- المبدأ: كل دالة definer بتكتب: إما فحص صلاحية جوّاها، أو مفيش grant تنفيذ
--         للمستخدم. الحزمة دي بتنفّذ الشق التاني للأربعتاشر دالة اللي مفيش
--         أي مسار في التطبيق (src/ أو edge functions) بيناديها.
--         الدوال دي بتفضل شغالة للمشغّلات والدوال التانية (المالك = postgres)
--         ولسه متاحة لـ service_role عشان وظايف الحافة ما تتكسرش.
-- تحكم موجب: كل دالة في قائمة الـ"مستدعاة من العميل" بتفضل متاحة (بند P1 في سكربت القياس).
-- تراجع: supabase/rollbacks/20261231010000_w2_revoke_unreferenced_definer_writers_rollback.sql
-- ============================================================================
do $$
declare
  _targets text[] := array[
    'assign_new_user_role',            -- بتسند أدمن في أي شركة بلا فحص مستدعي (SEC-01 / P0)
    'ensure_credit_note_posting_accounts',
    'purge_old_activity_logs',
    'purge_orphan_activity_logs',
    'recompute_register_balance',
    'state_log_write',                 -- كاتب سجل الحالة (AUD-8-303)
    'log_slow_query',
    'nz_stock_adjust',
    'platform_grant_admin',
    'platform_revoke_admin',
    'platform_set_subscription',
    'save_user_limits',                -- بلا أي فحص هوية أو صلاحية
    'save_user_permission_changes',    -- بلا أي فحص هوية أو صلاحية
    'create_invite'
  ];
  r record;
begin
  for r in
    select p.oid::regprocedure as sig, p.proname
    from pg_proc p join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = any(_targets)
  loop
    execute format('revoke all on function %s from authenticated, anon', r.sig);
    execute format('grant execute on function %s to service_role', r.sig);
  end loop;
end $$;

-- بوابة: الحزمة ما تنجحش وهي مش منفّذة فعليًا
do $$
declare _c int; _names text;
begin
  select count(*), string_agg(p.proname, ', ')
    into _c, _names
  from pg_proc p join pg_namespace n on n.oid = p.pronamespace
  where n.nspname = 'public'
    and p.proname = any(array['assign_new_user_role','ensure_credit_note_posting_accounts',
      'purge_old_activity_logs','purge_orphan_activity_logs','recompute_register_balance',
      'state_log_write','log_slow_query','nz_stock_adjust','platform_grant_admin',
      'platform_revoke_admin','platform_set_subscription','save_user_limits',
      'save_user_permission_changes','create_invite'])
    and has_function_privilege('authenticated', p.oid, 'EXECUTE');
  if _c > 0 then
    raise exception 'W2-01 فشل التحقق: % دالة لسه متاحة للمستخدم: %', _c, _names;
  end if;
end $$;
