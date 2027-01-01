-- ============================================================================
-- W2-06 · بصمة سطح المنح (للبند ٦: الفرق بين المنشورة والمستودع)
-- ----------------------------------------------------------------------------
-- مراجعة #93 — ملاحظة الحزمة السادسة: لازم شرط يحمي أي تعريف موجود قبل
-- الاستبدال أو الحذف. الإصلاح: بنسجّل وجود الدالة وتعريفها قبل أي تغيير في
-- `private.w2_object_snapshot`، والرجوع بيرجّع التعريف القديم لو كان موجود،
-- وبيحذف بس لو الحزمة هي اللي أنشأتها.
-- تراجع: supabase/rollbacks/20261231015000_w2_grant_surface_snapshot_rollback.sql
-- ============================================================================
begin;

create schema if not exists private;
create table if not exists private.w2_object_snapshot (
  run_tag     text not null,
  object_name text not null,
  existed     boolean not null,
  definition  text,
  primary key (run_tag, object_name)
);
revoke all on private.w2_object_snapshot from public, anon, authenticated;

-- (مراجعة #93، البند ٢) خط أساس غير قابل للاستبدال: إعادة تطبيق الحزمة على قاعدة
-- فيها لقطة لنفس التشغيل = خطأ صريح، مش مسح وإعادة كتابة فوق الأساس.
do $$
begin
  if exists (select 1 from private.w2_object_snapshot where run_tag = 'W2-06') then
    raise exception 'W2-06: اللقطة موجودة بالفعل في private.w2_object_snapshot — مش هكتب فوق الأساس';
  end if;
end $$;

insert into private.w2_object_snapshot (run_tag, object_name, existed, definition)
select 'W2-06', 'public.security_grant_snapshot()',
       to_regprocedure('public.security_grant_snapshot()') is not null,
       (select pg_get_functiondef(p.oid) from pg_proc p
         where p.oid = to_regprocedure('public.security_grant_snapshot()'));

do $$
declare _n int;
begin
  select count(*) into _n from private.w2_object_snapshot
   where run_tag = 'W2-06' and object_name = 'public.security_grant_snapshot()';
  if _n <> 1 then raise exception 'W2-06: سجل ناقص — % صف بدل ١ لهدف الحزمة', _n; end if;
end $$;

create or replace function public.security_grant_snapshot()
returns table (
  schema_name text,
  function_name text,
  signature text,
  authenticated_exec boolean,
  anon_exec boolean,
  service_role_exec boolean,
  writes boolean,
  is_definer boolean
)
language sql
stable
security definer
set search_path to 'pg_catalog', 'public', 'private'
as $function$
  select n.nspname::text,
         p.proname::text,
         p.oid::regprocedure::text,
         has_function_privilege('authenticated', p.oid, 'EXECUTE'),
         has_function_privilege('anon', p.oid, 'EXECUTE'),
         has_function_privilege('service_role', p.oid, 'EXECUTE'),
         pg_get_functiondef(p.oid) ~* '(insert\s+into|update\s+[a-z_."]+\s+set|delete\s+from|truncate\s)',
         p.prosecdef
  from pg_proc p
  join pg_namespace n on n.oid = p.pronamespace
  where n.nspname in ('public', 'private') and p.prokind = 'f'
$function$;

revoke all on function public.security_grant_snapshot() from public, anon, authenticated;
grant execute on function public.security_grant_snapshot() to service_role;

do $$
declare _st text; _msg text; _denied boolean := false; _rows int;
begin
  if has_function_privilege('authenticated', 'public.security_grant_snapshot()', 'EXECUTE') then
    raise exception 'W2-06 فشل التحقق: بصمة المنح متاحة للمستخدم';
  end if;

  -- (١) رفض فعلي بسبب محدد
  begin
    set local role authenticated;
    perform count(*) from public.security_grant_snapshot();
    reset role;
    raise exception 'W2-06 فشل التحقق: النداء بهوية مستخدم ما اترفضش';
  exception
    when others then
      get stacked diagnostics _st = returned_sqlstate, _msg = message_text;
      reset role;
      if _st <> '42501' or _msg not like 'permission denied for function%security_grant_snapshot%' then
        raise exception 'W2-06 فشل التحقق: الرفض مش بسبب منع التنفيذ (state=%, msg=%)', _st, _msg;
      end if;
      _denied := true;
  end;
  if not _denied then
    raise exception 'W2-06 فشل التحقق: مفيش رفض';
  end if;

  -- (٢) تحكم موجب: المالك بياخد صفوف فعلية
  _rows := (select count(*) from public.security_grant_snapshot());
  if _rows = 0 then
    raise exception 'W2-06 فشل التحكم الموجب: البصمة رجّعت صفر صفوف';
  end if;

  if not exists (select 1 from private.w2_object_snapshot where run_tag = 'W2-06') then
    raise exception 'W2-06 فشل التحقق: لقطة الكائن مش مكتوبة';
  end if;
  raise notice 'W2-06: الرفض بسبب منع التنفيذ · المالك بياخد % صف', _rows;
end $$;

commit;
