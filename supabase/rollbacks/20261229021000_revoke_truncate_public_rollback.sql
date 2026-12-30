-- 20261229021000_revoke_truncate_public_rollback.sql
-- ============================================================================
-- تراجع عن 20261229021000_revoke_truncate_public.sql.
--
-- بيرجّع كل منح (جدول × دور) كان موجود قبل الحزمة، من `private.truncate_revoke_before`
-- اللي اتسجل بالقياس وقت التطبيق. ويرجّع حالة الـdefault المسجّلة في
-- `private.truncate_default_before` — لو كان فيه `D` بيرجّعه، ولو مكانش بيسيبها.
--
-- **مقصود إنه بيرجّع الباب المفتوح:** التراجع معناه «امسح أثر الحزمة»، مش
-- «اختار إعدادًا أحسن».
--
-- **وفرق مقصود:** جدول اتعمل بين التطبيق والتراجع بيفضل بلا تفضية — الـdefault
-- كان مقفول وقت إنشائه، وهو مش في القايمة المسجّلة. ده اتجاه آمن، وبيتقال بدل
-- ما يتخبّى.
--
-- `supabase_admin`: postgres مش عضو فيه، فالـdefault بتاعه ما اتغيّرش وما
-- بيترجّعش — وده مطابق للحالة اللي كان عليها.
--
-- **الذرّية دي من الرانر:** `psql --single-transaction` (-1). من غيره الـ`revoke`
-- بيتطبق والفحص بيفشل بعده، فالقاعدة تبقى مقفولة والحزمة «فاشلة» — مش خطر، بس
-- حد هيعيد التشغيل وهو مش فاهم.
--
-- لا begin ولا commit: الرانر بيملك المعاملة.
-- ============================================================================

do $rb$
declare
  _r record;
  _n int := 0;
  _cur_oid oid;
  _cur_kind "char";
  _cur_acl text;
begin
  if to_regclass('private.truncate_revoke_before') is null then
    raise exception 'ROLLBACK_NO_BASELINE: private.truncate_revoke_before مش موجودة — مفيش «قبل» مسجّل، فالتراجع مش هيفترض';
  end if;

  -- ١) الإرجاع: بالهوية، ووقف فوري عند أول فشل.
  --    كائن اتعمل من جديد بنفس الاسم مش نفس الكائن: الـoid مختلف، فمفيش منحة
  --    عليه. أي فشل هنا بيرمي — مفيش تخطّي بإشعار، لأن رجوع جزئي بيبان كأنه
  --    رجوع كامل.
  for _r in select * from private.truncate_revoke_before order by obj_oid, role_name loop
    _cur_oid := to_regclass(format('%I.%I', _r.nspname, _r.relname));
    if _cur_oid is null then
      raise exception 'ROLLBACK_OBJECT_GONE: %.% مش موجود — البيزلاين بيشير لكائن اتشال', _r.nspname, _r.relname;
    end if;
    if _cur_oid <> _r.obj_oid then
      raise exception 'ROLLBACK_OBJECT_REPLACED: %.% اتعمل من جديد (oid البيزلاين % والحالي %) — مش نفس الكائن، ومش همنح عليه',
        _r.nspname, _r.relname, _r.obj_oid, _cur_oid;
    end if;
    select relkind into _cur_kind from pg_class where oid = _cur_oid;
    if _cur_kind <> _r.relkind then
      raise exception 'ROLLBACK_OBJECT_KIND_CHANGED: %.% كان % وبقى %', _r.nspname, _r.relname, _r.relkind, _cur_kind;
    end if;
    execute format('grant truncate on %I.%I to %I', _r.nspname, _r.relname, _r.role_name);
    _n := _n + 1;
  end loop;

  -- ٢) الفحص بعد الإرجاع: كل منحة في البيزلاين موجودة فعليًا، ونص الـACL مطابق
  --    لنصه المسجّل. أي اختلاف = الرجوع فشل، مش «قريب».
  for _r in select * from private.truncate_revoke_before order by obj_oid, role_name loop
    if not has_table_privilege(_r.role_name, _r.obj_oid, 'TRUNCATE') then
      raise exception 'ROLLBACK_VERIFY_FAILED: %.% — % لسه مش عنده TRUNCATE', _r.nspname, _r.relname, _r.role_name;
    end if;
    select array_to_string(relacl, ' ') into _cur_acl from pg_class where oid = _r.obj_oid;
    if coalesce(_cur_acl, '(null)') <> coalesce(_r.acl_before, '(null)') then
      raise exception 'ROLLBACK_ACL_MISMATCH: %.% — النص الحالي % مش مطابق للبيزلاين %',
        _r.nspname, _r.relname, coalesce(_cur_acl,'(null)'), coalesce(_r.acl_before,'(null)');
    end if;
  end loop;

  raise notice 'revoke truncate rollback: رجّع % منحة (كائن × دور) · والـACL مطابق نصًا للبيزلاين', _n;
end
$rb$;

do $dflt$
declare
  _r record;
begin
  if to_regclass('private.truncate_default_before') is null then
    raise notice 'revoke truncate rollback: مفيش سجل default — الحالة الحالية زي ما هي';
    return;
  end if;

  for _r in select defacl_role, role_name, has_truncate
              from private.truncate_default_before
             order by defacl_role, role_name loop
    if _r.defacl_role = 'postgres' then
      if _r.has_truncate then
        execute format('alter default privileges for role postgres in schema public grant truncate on tables to %I', _r.role_name);
      end if;
    else
      raise notice 'revoke truncate rollback: default بتاع % ما اترجّعش — postgres مش عضو فيه', _r.defacl_role;
    end if;
  end loop;
end
$dflt$;
