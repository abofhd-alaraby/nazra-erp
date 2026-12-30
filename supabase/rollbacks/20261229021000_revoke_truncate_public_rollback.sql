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
  _skipped int := 0;
begin
  if to_regclass('private.truncate_revoke_before') is null then
    raise exception 'ROLLBACK_NO_BASELINE: private.truncate_revoke_before مش موجودة — مفيش «قبل» مسجّل، فالتراجع مش هيفترض';
  end if;

  -- السجل بقى بنفس مدى السحب (r,p,v,m,f). و`grant truncate` مش مقبول على
  -- كل نوع كائن (view مثلًا بيرفض الأمر)، فكل منحة في بلوك استثناء لوحدها:
  -- منحة واحدة مرفوضة ما ينفعش توقف التراجع كله وتسيبه نصّه.
  for _r in select relname, role_name from private.truncate_revoke_before order by relname, role_name loop
    if to_regclass(format('public.%I', _r.relname)) is not null then
      begin
        execute format('grant truncate on public.%I to %I', _r.relname, _r.role_name);
        _n := _n + 1;
      exception when others then
        _skipped := _skipped + 1;
        raise notice 'revoke truncate rollback: تخطّي %.% — %', _r.relname, _r.role_name, sqlerrm;
      end;
    else
      _skipped := _skipped + 1;
    end if;
  end loop;

  raise notice 'revoke truncate rollback: رجّع % منح (جدول × دور) · تخطّي %', _n, _skipped;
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
