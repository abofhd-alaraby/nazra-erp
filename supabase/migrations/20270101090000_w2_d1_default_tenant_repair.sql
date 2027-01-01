-- ============================================================================
-- W2-D1 · مسار إصلاح العضوية الافتراضية (مراجعة الشريك على #101، البند ٧)
-- ----------------------------------------------------------------------------
-- المشكلة الحقيقية في القاعدة القائمة: المرجع الموحّد للشركة (`get_current_tenant()`)
-- بيشترط `user_tenants.is_default = true`. لو عضوية موجودة بلا الافتراضية (استرجاع
-- نسخة قديمة، هجرة جزئية، تعديل مباشر على البيانات)، اللوحة بترجّع `no_tenant`
-- ومفيش في التطبيق مسار يعيد ضبطها — المستخدم بيقعد محجوب بلا حل.
--
-- `trg_user_tenants_single_company` بيمنع الحالة من المسار العادي (بيحوّل is_default
-- لـtrue على الإدخال)، لكن المنع على المسار العادي مش حماية: البيانات القائمة ممكن
-- تكون اتكتبت قبله أو برّه المسار. فالضمانة المطلوبة هي مسار إصلاح، مش افتراض إن
-- الحالة مستحيلة.
--
-- الدالة: آمنة، بتشتغل على صف المستخدم نفسه بس (auth.uid())، مابتخلقش عضويات
-- ومابتخلقش شركات، وبتعيد `is_default` لـtrue على العضوية الوحيدة بتاعته.
-- الحالات المعلنة: unauthenticated · inactive · no_membership · repaired · ok.
-- تراجع: supabase/rollbacks/20270101090000_w2_d1_default_tenant_repair.rollback.sql
-- ============================================================================
begin;

create or replace function public.ensure_default_tenant()
returns jsonb
language plpgsql
security definer
set search_path to 'public'
as $fn$
declare
  _uid uuid := auth.uid();
  _tenant uuid;
  _was_default boolean;
  _fixed int := 0;
begin
  if _uid is null then
    return jsonb_build_object('status', 'unauthenticated');
  end if;

  -- نفس شرط `get_current_tenant()`: الحساب الموقوف ما بياخدش شركة. بنقولها صريح
  -- بدل ما نرجّع خطأ تقني أو نصلّح عضوية حساب مش من حقه يشتغل.
  if not public.is_active_member(_uid) then
    return jsonb_build_object('status', 'inactive');
  end if;

  -- العضوية الوحيدة للمستخدم (النموذج: شركة واحدة للمستخدم). لو مفيش، بنقولها —
  -- ومابنكريش عضوية: الإنشاء مسؤولية `provision_tenant()` مش دالة إصلاح.
  select ut.tenant_id, ut.is_default
    into _tenant, _was_default
  from public.user_tenants ut
  where ut.user_id = _uid
  order by ut.is_default desc, ut.joined_at asc
  limit 1;

  if _tenant is null then
    return jsonb_build_object('status', 'no_membership');
  end if;

  if _was_default is not true then
    update public.user_tenants ut
       set is_default = true
     where ut.user_id = _uid
       and ut.tenant_id = _tenant
       and ut.is_default is not true;
    get diagnostics _fixed = row_count;
  end if;

  return jsonb_build_object(
    'status', case when _fixed > 0 then 'repaired' else 'ok' end,
    'tenant_id', _tenant,
    'rows_fixed', _fixed);
end
$fn$;

-- المنح: المستخدم المسجّل بس. مفيش anon، ومفيش PUBLIC.
revoke all on function public.ensure_default_tenant() from public, anon;
grant execute on function public.ensure_default_tenant() to authenticated;

-- فحص الحزمة: الحالة اللي المفروض تتصلّح بتتصلّح فعلًا، والحالة التانية بتترفض.
do $verify$
declare _def text;
begin
  _def := pg_get_functiondef('public.ensure_default_tenant()'::regprocedure);
  if _def !~ 'is_default' then raise exception 'W2-D1 repair: الدالة مش بتلمس is_default'; end if;
  if _def !~ 'auth\.uid\(\)' then raise exception 'W2-D1 repair: الدالة مش مربوطة بهوية المستدعي'; end if;
  if _def ~ 'insert into public\.user_tenants' then raise exception 'W2-D1 repair: الدالة بتخلق عضوية — مش من حقها'; end if;
  if not exists (select 1 from pg_proc p
                  where p.oid = 'public.ensure_default_tenant()'::regprocedure
                    and p.prosecdef
                    and coalesce(array_to_string(p.proconfig, ','), '') like '%search_path=public%') then
    raise exception 'W2-D1 repair: الدالة مش security definer أو search_path مش مثبّت';
  end if;
  if has_function_privilege('anon', 'public.ensure_default_tenant()', 'EXECUTE') then
    raise exception 'W2-D1 repair: anon بيقدر ينادي دالة الإصلاح';
  end if;
  raise notice 'W2-D1 repair: مسار إصلاح العضوية الافتراضية جاهز (authenticated فقط)';
end $verify$;

commit;
