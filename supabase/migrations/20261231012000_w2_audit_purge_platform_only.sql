-- ============================================================================
-- W2-03 · purge_old_audit_records: مسح تدقيق كل الشركات بلا فلتر مستأجر
-- ----------------------------------------------------------------------------
-- القياس على المستودع: الدالة definer وبتمسح من audit_trail على مستوى المنصة،
--   ومنحها على المستودع (postgres, service_role, nazra_retention) — **مش** authenticated.
--   يعني على المستودع مش قابلة للنداء من العميل أصلًا؛ الخطر إن أي grant جديد
--   (زي اللي حصل على المنشورة في بند SEC-03) يفتحها فتبقى مسح تدقيق كل الشركات.
-- القرار المسجّل لمحمد: سجل التدقيق محفوظ ٥ سنين — فالمسح شامل بالتصميم،
--   ومش صح نضيف فلتر شركة (ده هيسيب صفوف الشركات التانية للأبد).
-- الإصلاح: بوابة صريحة — الدالة ترفض أي مستدعٍ بشري (auth.uid غير فاضي)،
--   وتشتغل بس من دور صيانة؛ + بوابة تحقق على المنح.
-- تراجع: supabase/rollbacks/20261231012000_w2_audit_purge_platform_only_rollback.sql
-- ============================================================================
create or replace function public.purge_old_audit_records()
returns void
language plpgsql
security definer
set search_path to 'pg_catalog'
as $function$
begin
  -- W2-03: صيانة منصة فقط — مفيش مستدعٍ بشري
  if auth.uid() is not null then
    raise exception 'W2_PLATFORM_ONLY: مسح سجل التدقيق وظيفة صيانة منصة، مش عملية مستخدم'
      using errcode = '42501';
  end if;
  if current_user not in ('postgres', 'service_role', 'supabase_admin', 'nazra_retention') then
    raise exception 'W2_PLATFORM_ONLY: الدور % مش دور صيانة', current_user using errcode = '42501';
  end if;

  perform set_config('nazra.audit_retention', 'on', true);
  delete from public.audit_trail where created_at < now() - interval '1825 days';
  perform set_config('nazra.audit_retention', 'off', true);
end;
$function$;

-- بوابة تحقق: مفيش grant للمستخدم ولا لـ anon
do $$
begin
  if has_function_privilege('authenticated', 'public.purge_old_audit_records()', 'EXECUTE')
     or has_function_privilege('anon', 'public.purge_old_audit_records()', 'EXECUTE') then
    raise exception 'W2-03 فشل التحقق: الدالة لسه متاحة لـ authenticated/anon';
  end if;
end $$;
