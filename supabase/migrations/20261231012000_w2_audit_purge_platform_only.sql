-- ============================================================================
-- W2-03 · purge_old_audit_records: هوية صيانة مثبّتة صريحة، مش ضابط موروث
-- ----------------------------------------------------------------------------
-- مراجعة #93 — الاعتراض ٤: الفحص الأول كان بيعتمد على `current_user` (ضابط
-- موروث جوّه دالة definer بيتغيّر حسب مالك الدالة) و`auth.uid()`. الاتنين مش
-- إثبات هوية صيانة. الإصلاح: شرطين صريحين معًا:
--   (أ) `session_user` = دور صيانة مسمّى (`postgres` أو عضو `nazra_retention`)،
--       وهو اللي بيتحدد وقت الاتصال ومش بيتغيّر جوّه الدالة.
--   (ب) مفيش جلسة PostgREST: `current_setting('request.jwt.claims', true)` فاضي.
-- أي مستدعٍ بشري (auth.uid غير فاضي) بيترفض صراحةً.
-- القياس على المستودع: الدالة مش ممنوحة لـ authenticated أصلًا (postgres /
-- service_role / nazra_retention) — فده تصليب مسار، مش إغلاق ثغرة حيّة.
-- وفلتر الشركة **مش** صح يتضاف: الاحتفاظ ٥ سنين على مستوى المنصة (قرار محمد)،
-- وفلتر شركة كان هيسيب صفوف باقي الشركات للأبد.
-- تراجع: supabase/rollbacks/20261231012000_w2_audit_purge_platform_only_rollback.sql
-- ============================================================================
begin;

create or replace function public.purge_old_audit_records()
returns void
language plpgsql
security definer
set search_path to 'pg_catalog'
as $function$
declare
  v_session_user text := session_user;
  v_claims       text := coalesce(current_setting('request.jwt.claims', true), '');
begin
  -- W2-03 (أ): هوية الصيانة من جلسة الاتصال نفسها
  if v_session_user <> 'postgres'
     and not pg_has_role(v_session_user, 'nazra_retention', 'member') then
    raise exception 'W2_PLATFORM_ONLY: الدالة لدور صيانة فقط (session_user=%)', v_session_user
      using errcode = '42501';
  end if;

  -- W2-03 (ب): مفيش جلسة مستخدم عبر الـAPI
  if auth.uid() is not null or v_claims <> '' then
    raise exception 'W2_PLATFORM_ONLY: مسح سجل التدقيق وظيفة صيانة منصة، مش عملية مستخدم'
      using errcode = '42501';
  end if;

  perform set_config('nazra.audit_retention', 'on', true);
  delete from public.audit_trail where created_at < now() - interval '1825 days';
  perform set_config('nazra.audit_retention', 'off', true);
end;
$function$;

-- بوابة: مفيش منح للمستخدم ولا لـ anon، والجسم فيه الشرطين
do $$
begin
  if has_function_privilege('authenticated', 'public.purge_old_audit_records()', 'EXECUTE')
     or has_function_privilege('anon', 'public.purge_old_audit_records()', 'EXECUTE') then
    raise exception 'W2-03 فشل التحقق: الدالة لسه متاحة لـ authenticated/anon';
  end if;
  if pg_get_functiondef('public.purge_old_audit_records()'::regprocedure)
       !~* 'session_user' then
    raise exception 'W2-03 فشل التحقق: هوية الصيانة مش مثبتة صريحة';
  end if;
end $$;

commit;
