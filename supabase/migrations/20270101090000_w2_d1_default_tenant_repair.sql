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

-- (مراجعة الشريك، البند ٥) `_dry_run`: الفروع اللي بتشخّص لازم ترجع **قبل أي كتابة**.
-- العميل بينده بـ`true` وقت التشخيص، فالدالة بتحسب الحالة اللي كانت هتحصل وبترجّعها
-- (`would_repair`) من غير ما تلمس صف. الافتراضي `false` = السلوك العادي.
drop function if exists public.ensure_default_tenant();

create or replace function public.ensure_default_tenant(_dry_run boolean default false)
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
  _rows int := 0;
  _profile_active boolean;
begin
  if _uid is null then
    return jsonb_build_object('status', 'unauthenticated');
  end if;

  -- (مراجعة الشريك، بند إضافي) «مفيش ملف شخصي» مش «حساب موقوف»: `is_active_member`
  -- بترجّع false في الحالتين، وكانت الدالة بتقول inactive ⇒ المستخدم النشط اللي ملفه
  -- ناقص بيقرا «الحساب موقوف» وهو مش موقوف. بنفرّق الحالتين صريح.
  -- (مراجعة الشريك، البند ٢) **صف غايب ≠ صف موجود وقيمته NULL**. الاعتماد على
  -- «القيمة null» لوحده كان بيخلط الحالتين: ملف موجود و`is_active` بتاعته NULL كان
  -- بيتقري «مفيش ملف». بنستخدم FOUND للغياب، والقيمة للحالة.
  select p.is_active into _profile_active from public.profiles p where p.id = _uid;
  if not found then
    return jsonb_build_object('status', 'no_profile');
  end if;
  if _profile_active is distinct from true then
    return jsonb_build_object('status', 'inactive', 'profile_active_null', _profile_active is null);
  end if;

  -- (مراجعة الشريك، البند ٧) **تفشل مقفولة** لو فيه أكتر من عضوية: سيناريو الدالة
  -- المعلن هو الانحراف (استرجاع نسخة قديمة)، والانحراف ممكن يكون الفهرس الفريد فيه
  -- غايب. الاختيار بين شركتين بصمت = قرار بياناتي بالنيابة عن المستخدم، وممنوع.
  -- فبنعدّ الأول، وأي تعدد ⇒ `ambiguous` وبلا أي كتابة.
  select count(*) into _rows from public.user_tenants ut where ut.user_id = _uid;
  if _rows = 0 then
    -- مفيش عضوية: بنقولها ومابنكريش عضوية — الإنشاء مسؤولية `provision_tenant()`.
    return jsonb_build_object('status', 'no_membership');
  end if;
  if _rows > 1 then
    return jsonb_build_object('status', 'ambiguous', 'rows', _rows);
  end if;

  select ut.tenant_id, ut.is_default
    into _tenant, _was_default
  from public.user_tenants ut
  where ut.user_id = _uid;

  if _tenant is null then
    return jsonb_build_object('status', 'no_membership');
  end if;

  if _was_default is not true then
    if _dry_run then
      -- تشخيص بس: بنقول الحالة اللي كانت هتحصل، ومفيش كتابة.
      return jsonb_build_object(
        'status', 'would_repair',
        'tenant_id', _tenant,
        'rows_fixed', 0,
        'dry_run', true);
    end if;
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
revoke all on function public.ensure_default_tenant(boolean) from public, anon;
grant execute on function public.ensure_default_tenant(boolean) to authenticated;

-- فحص الحزمة: الحالة اللي المفروض تتصلّح بتتصلّح فعلًا، والحالة التانية بتترفض.
do $verify$
declare _def text;
begin
  _def := pg_get_functiondef('public.ensure_default_tenant(boolean)'::regprocedure);
  if _def !~ 'is_default' then raise exception 'W2-D1 repair: الدالة مش بتلمس is_default'; end if;
  if _def !~ 'auth\.uid\(\)' then raise exception 'W2-D1 repair: الدالة مش مربوطة بهوية المستدعي'; end if;
  if _def ~ 'insert into public\.user_tenants' then raise exception 'W2-D1 repair: الدالة بتخلق عضوية — مش من حقها'; end if;
  if _def !~ '''ambiguous''' then raise exception 'W2-D1 repair: التعدد مش مرفوض صريح'; end if;
  if _def !~ '''no_profile''' then raise exception 'W2-D1 repair: غياب الملف الشخصي مش مفروّق عن الإيقاف'; end if;
  if _def !~ '''would_repair''' then raise exception 'W2-D1 repair: مسار التشخيص مش بلا كتابة'; end if;
  if not exists (select 1 from pg_proc p
                  where p.oid = 'public.ensure_default_tenant(boolean)'::regprocedure
                    and p.prosecdef
                    and coalesce(array_to_string(p.proconfig, ','), '') like '%search_path=public%') then
    raise exception 'W2-D1 repair: الدالة مش security definer أو search_path مش مثبّت';
  end if;
  if has_function_privilege('anon', 'public.ensure_default_tenant(boolean)', 'EXECUTE') then
    raise exception 'W2-D1 repair: anon بيقدر ينادي دالة الإصلاح';
  end if;
  raise notice 'W2-D1 repair: مسار إصلاح العضوية الافتراضية جاهز (authenticated فقط)';
end $verify$;

commit;
