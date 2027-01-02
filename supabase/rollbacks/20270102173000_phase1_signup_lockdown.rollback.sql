-- 20270102173000_phase1_signup_lockdown.rollback.sql
--
-- رجوع حزمة المرحلة ١ (إقفال التسجيل). بيرجّع القاعدة للحالة المنشورة:
--   * handle_new_user بنص المنشورة حرفيًا (بصمة 672dc9c51f15e54770de0a4b42e91b7e · 1192)
--   * صلاحيات الكتابة المباشرة على tenants لauthenticated زي ما كانت (arwdxtm)
--   * حذف كل الدوال والجدول اللي الحزمة ضافتهم
-- آمن لو اتشغل مرتين: لو الدالة بنص المنشورة أصلًا بيتخطى الاستبدال.
--
-- مفيش أي كتابة على المنشورة من الملف ده.

-- الحارس بيقيس السلوك مش البصمة: بصمة مثبتة بترفض أي نسخة أحدث من الدالة المقفولة
-- (زي 20270102233000 اللي بتضيف عمود provider)، والرفض هنا معناه إن التراجع بيتوقف
-- على تغيير شرعي. المقبول: نص المنشورة، أو نص الحزمة، أو أي نص بيinsert في profiles
-- ومابيعملش شركة ولا عضوية — وده اللي الحزمة نفسها بتضمنه.
do $rollback_guard$
declare
  v_md5 text;
  v_def text;
begin
  v_md5 := md5(pg_get_functiondef('public.handle_new_user()'::regprocedure));
  v_def := lower(pg_get_functiondef('public.handle_new_user()'::regprocedure));
  raise notice 'ROLLBACK PHASE1: db=%, handle_new_user md5=%', current_database(), v_md5;
  if v_md5 not in ('672dc9c51f15e54770de0a4b42e91b7e', '8f3ce1db88da13ad3cec09116968cf03') then
    if not (position('insert into public.profiles' in v_def) > 0
            and position('insert into public.tenants' in v_def) = 0
            and position('user_tenants' in v_def) = 0) then
      raise exception 'ROLLBACK_GUARD: نص الدالة مش من الحزمة ولا من المنشورة ولا نسخة مقفولة أحدث (md5=%)', v_md5;
    end if;
    raise notice 'ROLLBACK PHASE1: نسخة أحدث من الدالة المقفولة (md5=%) — مسموحة، والاستبدال هيرجّع نص المنشورة', v_md5;
  end if;
end
$rollback_guard$;

-- ١) رجوع دالة التسجيل لنص المنشورة حرفيًا
CREATE OR REPLACE FUNCTION public.handle_new_user()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  tid uuid;
  tname text;
  tslug text;
  created_tenant boolean := false;
  v_owner boolean;
BEGIN
  tname := COALESCE(NULLIF(NEW.raw_user_meta_data ->> 'full_name', ''), split_part(NEW.email, '@', 1));
  tslug := lower(regexp_replace(tname, '[^a-zA-Z0-9]+', '-', 'g')) || '-' || substr(NEW.id::text, 1, 8);
  INSERT INTO public.profiles (id, full_name) VALUES (NEW.id, tname) ON CONFLICT (id) DO NOTHING;

  SELECT ut.tenant_id INTO tid FROM public.user_tenants ut WHERE ut.user_id = NEW.id AND ut.is_default LIMIT 1;
  IF tid IS NULL THEN
    INSERT INTO public.tenants (name, slug) VALUES (tname, tslug) RETURNING id INTO tid;
    INSERT INTO public.user_tenants (user_id, tenant_id, role, is_default) VALUES (NEW.id, tid, 'owner', true);
    created_tenant := true;
  END IF;

  v_owner := created_tenant OR EXISTS (
    SELECT 1 FROM public.user_tenants ut
     WHERE ut.user_id = NEW.id AND ut.tenant_id = tid AND ut.role = 'owner'
  );

  PERFORM public.assign_new_user_role(NEW.id, tid, v_owner);
  RETURN NEW;
END;
$function$;

do $post$
declare
  v_md5 text;
begin
  v_md5 := md5(pg_get_functiondef('public.handle_new_user()'::regprocedure));
  if v_md5 <> '672dc9c51f15e54770de0a4b42e91b7e' then
    raise exception 'ROLLBACK_POST: بصمة الدالة بعد الرجوع مختلفة (md5=%)', v_md5;
  end if;
  raise notice 'ROLLBACK PHASE1: handle_new_user رجعت لنص المنشورة';
end
$post$;

-- ٢) رجوع صلاحيات tenants زي المنشورة (INSERT/SELECT/UPDATE/DELETE/REFERENCES/TRIGGER)
grant insert, update, delete, references, trigger on public.tenants to authenticated;
grant insert, update, delete, truncate, references, trigger on public.tenants to anon;

-- ٣) حذف كائنات الحزمة
drop function if exists public.platform_create_tenant(text, text, text, text);
drop function if exists public.platform_update_tenant(uuid, text, text, text, text, boolean);
drop function if exists public.account_identity();
drop function if exists public.signup_gate(text, inet);
drop function if exists public.record_signup_attempt(text, inet, text);
drop function if exists public.check_signup_rate_limit(text, inet);
drop function if exists public.purge_unconfirmed_signups(integer, boolean, integer);
drop table if exists public.signup_attempts;
