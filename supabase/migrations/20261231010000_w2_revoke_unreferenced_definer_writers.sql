-- ============================================================================
-- W2-01 · سحب تنفيذ دوال SECURITY DEFINER بتكتب ومالهاش مستدعي في التطبيق
-- ----------------------------------------------------------------------------
-- مراجعة #93 — الاعتراض ٥ و٨:
--   (٥) التغطية كانت قايمة أسماء ثابتة، والدالة الحيّة `state_log_write` مش في
--       المستودع فالبوابة ما كانتش بتشوفها. بقى فيه مسح بالاسم (نمط) + بوابة
--       بتتأكد إن مسار كتابة سجل التدقيق مش معتمد على منح العميل **قبل** السحب.
--   (٨) الرجوع كان بيمنح الـ14 كلهم من غير ما يعرف مين كان عنده منح أصلًا.
--       بقى فيه لقطة منح قبل السحب، والرجوع بيرجّع المنح السابقة بالظبط.
-- الترتيب داخل الملف: لقطة → تحقق من مسار التدقيق → سحب → بوابة.
-- كله في معاملة واحدة (مفيش commit في النص).
-- ============================================================================
begin;

-- ١) لقطة المنح السابقة (عشان الرجوع يرجّع الحالة الحقيقية، مش منح جديد)
create schema if not exists private;
create table if not exists private.w2_grant_snapshot (
  run_tag        text not null,
  function_oid   oid  not null,
  signature      text not null,
  grantee        text not null,
  privilege_type text not null,
  primary key (run_tag, function_oid, grantee, privilege_type)
);

delete from private.w2_grant_snapshot where run_tag = 'W2-01';

insert into private.w2_grant_snapshot (run_tag, function_oid, signature, grantee, privilege_type)
select 'W2-01', p.oid, p.oid::regprocedure::text,
       case when a.grantee = 0 then 'PUBLIC' else pg_get_userbyid(a.grantee) end,
       a.privilege_type
from pg_proc p
join pg_namespace n on n.oid = p.pronamespace
join lateral aclexplode(coalesce(p.proacl, acldefault('f', p.proowner))) a on true
where n.nspname = 'public'
  and (p.proname = any (array[
        'assign_new_user_role','ensure_credit_note_posting_accounts','purge_old_activity_logs',
        'purge_orphan_activity_logs','recompute_register_balance','state_log_write','log_slow_query',
        'nz_stock_adjust','platform_grant_admin','platform_revoke_admin','platform_set_subscription',
        'save_user_limits','save_user_permission_changes','create_invite'])
       or p.proname ~ '^(state|audit)_log_(write|insert)$'
       or p.proname ~ '_log_write$');

-- ٢) بوابة قبل السحب: مسار كتابة سجل التدقيق لازم يبقى مشغّل/دالة definer،
--    مش منح نداء من العميل. لو لقيته معتمد على منح العميل، الملف بيفشل هنا
--    وبيتراجع كله — بدل ما نكسر الكتابة ونسكت.
do $$
declare _client_writers int;
begin
  select count(*) into _client_writers
  from pg_proc p
  join pg_namespace n on n.oid = p.pronamespace
  where n.nspname = 'public'
    and p.proname ~ '^(state|audit)_log_(write|insert)$'
    and has_function_privilege('authenticated', p.oid, 'EXECUTE')
    and not exists (
      -- مسموح بس لو الدالة بتتنادى من مشغّل: بنتحقق إن فيه تريجر بيشاور عليها
      select 1 from pg_trigger t
      where not t.tgisinternal
        and t.tgfoid = p.oid
    );
  if _client_writers > 0 then
    raise exception 'W2-01: % دالة كتابة سجل متاحة للمستخدم ومالهاش مشغّل — راجع مسار التدقيق قبل السحب', _client_writers;
  end if;
end $$;

-- ٣) السحب (نفس المسح اللي اتلقط فوق، فالتغطية بتوسّع مع الأسماء الجديدة)
do $$
declare r record;
begin
  for r in
    select distinct p.oid::regprocedure as sig
    from pg_proc p join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public'
      and (p.proname = any (array[
            'assign_new_user_role','ensure_credit_note_posting_accounts','purge_old_activity_logs',
            'purge_orphan_activity_logs','recompute_register_balance','state_log_write','log_slow_query',
            'nz_stock_adjust','platform_grant_admin','platform_revoke_admin','platform_set_subscription',
            'save_user_limits','save_user_permission_changes','create_invite'])
           or p.proname ~ '^(state|audit)_log_(write|insert)$'
           or p.proname ~ '_log_write$')
  loop
    execute format('revoke all on function %s from authenticated, anon', r.sig);
    execute format('grant execute on function %s to service_role', r.sig);
  end loop;
end $$;

-- ٤) بوابة بعد السحب (كتالوج + تنفيذ حقيقي لدالة بلا وسائط لو موجودة)
do $$
declare _c int; _names text; _denied boolean := false;
begin
  select count(*), string_agg(p.proname, ', ') into _c, _names
  from pg_proc p join pg_namespace n on n.oid = p.pronamespace
  where n.nspname = 'public'
    and (p.proname = any (array[
          'assign_new_user_role','ensure_credit_note_posting_accounts','purge_old_activity_logs',
          'purge_orphan_activity_logs','recompute_register_balance','state_log_write','log_slow_query',
          'nz_stock_adjust','platform_grant_admin','platform_revoke_admin','platform_set_subscription',
          'save_user_limits','save_user_permission_changes','create_invite'])
         or p.proname ~ '^(state|audit)_log_(write|insert)$'
         or p.proname ~ '_log_write$')
    and has_function_privilege('authenticated', p.oid, 'EXECUTE');
  if _c > 0 then
    raise exception 'W2-01 فشل التحقق: % دالة لسه متاحة للمستخدم: %', _c, _names;
  end if;

  -- تنفيذ حقيقي (مش نص): محاولة نداء purge_old_activity_logs بهوية مستخدم لازم تترفض
  if exists (select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace
             where n.nspname='public' and p.proname='purge_old_activity_logs' and p.pronargs = 0) then
    begin
      set local role authenticated;
      perform set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000001', true);
      perform public.purge_old_activity_logs();
      _denied := false;
    exception when insufficient_privilege then
      _denied := true;
    end;
    reset role;
    if not _denied then
      raise exception 'W2-01 فشل التحقق التنفيذي: purge_old_activity_logs اتنفذت بهوية مستخدم';
    end if;
  end if;
end $$;

commit;
