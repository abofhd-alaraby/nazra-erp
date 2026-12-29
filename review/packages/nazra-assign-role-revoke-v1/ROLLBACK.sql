-- nazra-assign-role-revoke-v1 — ROLLBACK
-- ============================================================================
-- بيرجّع منح EXECUTE على public.assign_new_user_role(uuid, uuid, boolean) من دفتر الحالة السابقة
-- private.fn_exec_acl_before، اللي اتعمله snapshot في الـMIGRATION قبل أي تغيير. مفيش أي منحة مكتوبة كنص ثابت هنا.
--
-- لحظة القياس للسطور المرجعية في الهيدر: 2026-12-29 13:16 (Africa/Cairo).
--
-- تنبيه صريح: الرجوع ده بيرجّع القدرة لأي عميل مسجّل (authenticated) إنه ينادي الدالة ويضيف صف دور
-- لأي مستخدم مالوش صف دور، على أي شركة يسميها، بصلاحية المالك ومتجاوزًا RLS. اللي بيقرر يرجع
-- لازم يعرف الثمن ده قبل ما ينفّذ، مش بعده.
-- الحالة اللي بيرجّعها لو الدفتر فيه snapshot من قبل أول تنفيذ:
--   proacl = {postgres=X/postgres, authenticated=X/postgres, service_role=X/postgres}
--
-- لو الدفتر فاضي للدالة دي، السكربت بيرمي ومش بيلمس حاجة. مفيش «إرجاع تخميني».
-- الشكل: do واحد. لا تحكم معاملات في الملف.
-- ============================================================================

do $rb$
declare
  _fn        regprocedure;
  _owner     oid;
  _rows      int;
  _left      text;
  _exec_auth boolean;
  _exec_anon boolean;
  _exec_svc  boolean;
  _exec_owner boolean;
  r          record;
begin
  select p.oid, p.proowner
    into _fn, _owner
  from pg_proc p join pg_namespace n on n.oid = p.pronamespace
  where n.nspname = 'public' and p.proname = 'assign_new_user_role';

  if _fn is null then
    raise exception 'ABORTED: public.assign_new_user_role مش موجودة — مفيش حاجة تترجع';
  end if;

  if _fn::text <> 'assign_new_user_role(uuid,uuid,boolean)' then
    raise exception 'ABORTED: التوقيع اتغيّر (%) — الدفتر مش بيخص الدالة دي، مفيش تغيير اتعمل', _fn::text;
  end if;

  if to_regclass('private.fn_exec_acl_before') is null then
    raise exception 'ABORTED: private.fn_exec_acl_before مش موجود — مفيش snapshot، مفيش إرجاع';
  end if;

  select count(*) into _rows
  from private.fn_exec_acl_before
  where signature = _fn::text and privilege = 'EXECUTE';

  if _rows = 0 then
    raise exception 'ABORTED: مفيش صفوف في الدفتر للتوقيع % — مفيش إرجاع تخميني', _fn::text;
  end if;

  -- تنظيف الحالة الحالية الأول عشان الإرجاع يبقى مطابق للدفتر بالظبط
  execute 'revoke execute on function public.assign_new_user_role(uuid, uuid, boolean) from public, anon, authenticated, service_role';

  -- الإرجاع من الدفتر: كل صف بيتملى من grantee_oid و is_grantable المسجّلين وقت التنفيذ
  for r in
    select grantee_oid, grantee, is_grantable
    from private.fn_exec_acl_before
    where signature = _fn::text and privilege = 'EXECUTE'
    order by grantee_oid
  loop
    if r.grantee_oid = 0 then
      execute 'grant execute on function public.assign_new_user_role(uuid, uuid, boolean) to public'
        || case when r.is_grantable then ' with grant option' else '' end;
    else
      execute format('grant execute on function public.assign_new_user_role(uuid, uuid, boolean) to %I%s',
                     r.grantee::regrole::text,
                     case when r.is_grantable then ' with grant option' else '' end);
    end if;
  end loop;

  -- فحص 1: الـACL الحالي مطابق للدفتر بالظبط (نفس المجموعة، نفس is_grantable)
  select string_agg(x.g, ', ' order by x.g) into _left
  from (
    (select a.grantee::regrole::text || case when a.is_grantable then '+go' else '' end as g
       from pg_proc p join pg_namespace n on n.oid = p.pronamespace,
            aclexplode(coalesce(p.proacl, acldefault('f', p.proowner))) a
      where n.nspname = 'public' and p.proname = 'assign_new_user_role' and a.privilege_type = 'EXECUTE'
      except
     select b.grantee || case when b.is_grantable then '+go' else '' end
       from private.fn_exec_acl_before b
      where b.signature = _fn::text and b.privilege = 'EXECUTE')
    union all
    (select b.grantee || case when b.is_grantable then '+go' else '' end
       from private.fn_exec_acl_before b
      where b.signature = _fn::text and b.privilege = 'EXECUTE'
      except
     select a.grantee::regrole::text || case when a.is_grantable then '+go' else '' end
       from pg_proc p join pg_namespace n on n.oid = p.pronamespace,
            aclexplode(coalesce(p.proacl, acldefault('f', p.proowner))) a
      where n.nspname = 'public' and p.proname = 'assign_new_user_role' and a.privilege_type = 'EXECUTE')
  ) x;

  if _left is not null then
    raise exception 'CHECK FAILED: الإرجاع مش مطابق للدفتر — فرق: %', _left;
  end if;

  -- فحص 2: الحالة الفعّالة رجعت زي الأول
  select has_function_privilege('authenticated', _fn, 'EXECUTE'),
         has_function_privilege('anon', _fn, 'EXECUTE'),
         has_function_privilege('service_role', _fn, 'EXECUTE'),
         has_function_privilege('postgres', _fn, 'EXECUTE')
    into _exec_auth, _exec_anon, _exec_svc, _exec_owner;

  raise notice 'AFTER ROLLBACK: authenticated=%, anon=%, service_role=%, owner(postgres)=%',
    _exec_auth, _exec_anon, _exec_svc, _exec_owner;

  if not _exec_auth then
    raise exception 'CHECK FAILED: authenticated مرجعش ليه EXECUTE — الدفتر مش مطابق للحالة الأصلية';
  end if;

  if not _exec_owner then
    raise exception 'CHECK FAILED: المالك postgres مش قادر ينفّذ';
  end if;

  raise notice 'OK: المنح رجعت من الدفتر (service_role رجع كمان لو كان مسجّل)';
end
$rb$;
