\set ON_ERROR_STOP on
-- ↑ سطر psql: أي raise بيرجّع rc غير صفري. الملف بيتنفّذ بـpsql فقط (مش SQL Editor)،
--   والمعاملة حواليه مسؤولية الرانر — مفيش begin/commit جوه الملف.
-- nazra-assign-role-revoke-v1 — ROLLBACK
-- ============================================================================
-- بيرجّع منح EXECUTE على public.assign_new_user_role(uuid,uuid,boolean) من خط الأساس
-- private.fn_exec_acl_before، اللي اتكتب مرة واحدة في الـMIGRATION قبل أول تغيير. مفيش منحة نصية ثابتة هنا.
--
-- لحظة القياس للسطور المرجعية في الهيدر: 2026-12-29 13:16 (Africa/Cairo).
--
-- تنبيه صريح: الرجوع ده بيرجّع منح تنفيذ مباشرة على الدالة خارج مسار التجهيز المقصود، وبيرجّع
-- خطر رفع الصلاحية. اللي بيقرر يرجع لازم يعرف الثمن ده قبل ما ينفّذ، مش بعده.
--
-- قاعدة المراجع (2026-12-29): «الرجوع بيرجّع صلاحية الحزمة كانت موجودة عشان تشيلها. مطابقة السجل
-- للحالة السابقة مش دليل أمان.» عشان كده السكربت مش بيرجّع «أي حالة سابقة»: بيتحقق الأول إن خط
-- الأساس نفسه = الحالة المعتمدة {مالك الدالة، authenticated، service_role} بلا grant option وبلا
-- PUBLIC، ولو مش كده بيرمي ومش بيلمس حاجة. والفحوص البعدية بتتشتق من صفوف خط الأساس، مش من قائمة
-- أدوار مكتوبة في السكربت.
--
-- لو الدفتر فاضي للدالة دي، السكربت بيرمي ومش بيلمس حاجة. مفيش «إرجاع تخميني».
-- الشكل: do واحد. لا تحكم معاملات في الملف.
-- ============================================================================

do $rb$
declare
  _fn         regprocedure;
  _owner      oid;
  _qual       text;
  _ledger     oid;
  _ledger_own oid;
  _leaks      text;
  _base       text;
  _base_expect text;
  _rows       int;
  _left       text;
  _missing    text;
  _exec_owner boolean;
  r           record;
begin
  -- البند ٢: الهوية بالتوقيع الكامل، والاسم المؤهّل مبني من oid.
  _fn := to_regprocedure('public.assign_new_user_role(uuid,uuid,boolean)');

  if _fn is null then
    raise exception 'ABORTED: public.assign_new_user_role(uuid,uuid,boolean) مش موجودة — مفيش حاجة تترجع';
  end if;

  select p.proowner,
         format('%I.%I(%s)', n.nspname, p.proname, pg_get_function_identity_arguments(p.oid))
    into _owner, _qual
  from pg_proc p join pg_namespace n on n.oid = p.pronamespace
  where p.oid = _fn;

  if to_regclass('private.fn_exec_acl_before') is null then
    raise exception 'ABORTED: private.fn_exec_acl_before مش موجود — مفيش خط أساس، مفيش إرجاع';
  end if;

  select c.oid, c.relowner into _ledger, _ledger_own
  from pg_class c join pg_namespace n on n.oid = c.relnamespace
  where n.nspname = 'private' and c.relname = 'fn_exec_acl_before';

  -- البند ٤: الدفتر مش موثوق إلا لو تحت سيطرة مالك الدالة ومقفول على أدوار التطبيق.
  if _ledger_own is distinct from _owner then
    raise exception 'ABORTED: مالك الدفتر (%) مش مالك الدالة (%) — الدفتر مش موثوق، مفيش إرجاع',
      pg_get_userbyid(_ledger_own), pg_get_userbyid(_owner);
  end if;

  select string_agg(a.grantee::regrole::text || ':' || a.privilege_type, ', ' order by 1)
    into _leaks
  from pg_class c, aclexplode(coalesce(c.relacl, acldefault('r', c.relowner))) a
  where c.oid = _ledger
    and a.grantee in (0, 'anon'::regrole, 'authenticated'::regrole, 'service_role'::regrole);

  if _leaks is not null then
    raise exception 'ABORTED: الدفتر مقروء/مكتوب لأدوار تطبيق (%): خط الأساس مش موثوق، مفيش إرجاع', _leaks;
  end if;

  select count(*) into _rows
  from private.fn_exec_acl_before
  where signature = _qual and privilege = 'EXECUTE';

  if _rows = 0 then
    raise exception 'ABORTED: مفيش صفوف في الدفتر للتوقيع % — مفيش إرجاع تخميني', _qual;
  end if;

  -- البند ٤ + قاعدة المراجع: خط الأساس لازم يكون هو الحالة المعتمدة نفسها.
  select string_agg(b.grantee, ', ' order by b.grantee)
    into _base
  from private.fn_exec_acl_before b
  where b.signature = _qual and b.privilege = 'EXECUTE';

  select string_agg(distinct x.n, ', ' order by x.n)
    into _base_expect
  from (select pg_get_userbyid(_owner)::text as n
        union all select 'authenticated'
        union all select 'service_role') x;

  if _base is distinct from _base_expect then
    raise exception 'ABORTED: خط الأساس (%) مش الحالة المعتمدة (%) — الرجوع ده هيرجّع حالة غير معتمدة، مفيش تغيير اتعمل',
      _base, _base_expect;
  end if;

  if exists (select 1 from private.fn_exec_acl_before b
             where b.signature = _qual and b.privilege = 'EXECUTE' and b.is_grantable) then
    raise exception 'ABORTED: خط الأساس فيه grant option — حالة غير معتمدة، مفيش إرجاع';
  end if;

  -- تنظيف الحالة الحالية عشان الإرجاع يبقى مطابق لخط الأساس بالظبط
  execute format('revoke execute on function %s from public, anon, authenticated, service_role', _qual);

  -- الإرجاع من خط الأساس. صف المالك مش بيتجرّد: الـACL بيسجّله أصلاً.
  for r in
    select grantee_oid, grantee, is_grantable
    from private.fn_exec_acl_before
    where signature = _qual and privilege = 'EXECUTE'
    order by grantee_oid
  loop
    if r.grantee_oid = 0 then
      raise exception 'ABORTED: خط الأساس فيه PUBLIC — حالة غير معتمدة، مفيش إرجاع';
    end if;

    if r.grantee_oid <> _owner then
      execute format('grant execute on function %s to %I%s',
                     _qual,
                     r.grantee::regrole::text,
                     case when r.is_grantable then ' with grant option' else '' end);
    end if;
  end loop;

  -- فحص 1: الـACL الحالي مطابق لخط الأساس بالظبط (نفس المجموعة، نفس is_grantable) — بالـoid.
  select string_agg(x.g, ', ' order by x.g) into _left
  from (
    (select a.grantee::regrole::text || case when a.is_grantable then '+go' else '' end as g
       from pg_proc p, aclexplode(coalesce(p.proacl, acldefault('f', p.proowner))) a
      where p.oid = _fn and a.privilege_type = 'EXECUTE'
      except
     select b.grantee || case when b.is_grantable then '+go' else '' end
       from private.fn_exec_acl_before b
      where b.signature = _qual and b.privilege = 'EXECUTE')
    union all
    (select b.grantee || case when b.is_grantable then '+go' else '' end
       from private.fn_exec_acl_before b
      where b.signature = _qual and b.privilege = 'EXECUTE'
      except
     select a.grantee::regrole::text || case when a.is_grantable then '+go' else '' end
       from pg_proc p, aclexplode(coalesce(p.proacl, acldefault('f', p.proowner))) a
      where p.oid = _fn and a.privilege_type = 'EXECUTE')
  ) x;

  if _left is not null then
    raise exception 'CHECK FAILED: الإرجاع مش مطابق لخط الأساس — فرق: %', _left;
  end if;

  -- فحص 2: الفحوص مشتقة من صفوف خط الأساس نفسها، مش من قائمة أدوار مكتوبة هنا.
  select string_agg(b.grantee, ', ' order by b.grantee) into _missing
  from private.fn_exec_acl_before b
  where b.signature = _qual and b.privilege = 'EXECUTE'
    and not has_function_privilege(b.grantee_oid, _fn, 'EXECUTE');

  if _missing is not null then
    raise exception 'CHECK FAILED: صفوف في خط الأساس مرجعتش فعّالة: %', _missing;
  end if;

  _exec_owner := has_function_privilege(_owner, _fn, 'EXECUTE');
  if not _exec_owner then
    raise exception 'CHECK FAILED: مالك الدالة % مش قادر ينفّذ — مسار handle_new_user هيتكسر', pg_get_userbyid(_owner);
  end if;

  raise notice 'AFTER ROLLBACK: خط الأساس رجع كما هو = {%}، والفحوص مشتقة منه', _base;
end
$rb$;
