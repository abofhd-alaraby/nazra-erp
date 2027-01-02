-- فحص ما بعد الاسترجاع — بوابة، مش تقرير: بترمي استثناء لو أي شرط مش متحقق،
-- فالسكربت بيرجع بكود فشل والمشغّل مش محتاج يقرا الجدول.
-- الاستخدام:  psql -v ON_ERROR_STOP=1 -v expected_ownerless=27 -f verify-rollback.sql
-- التنفيذ يدوي — مفيش مشغّل بيشغّله تلقائيًا في الحزمة.
\if :{?expected_ownerless}
\else
  \set expected_ownerless 27
\endif
\set ON_ERROR_STOP on
-- psql مابيستبدلش المتغيرات جوه $$، فالقيمة بتوصل كـGUC على مستوى الجلسة.
set myapp.expected_ownerless = :'expected_ownerless';
do $verify$
declare
  _expected integer := current_setting('myapp.expected_ownerless')::int;
  _no_key_table boolean := to_regclass('private.posting_key_account') is null;
  _no_guard boolean := not exists (select 1 from pg_trigger where tgname = 'trg_posting_key_guard');
  _check_back boolean := exists (select 1 from pg_constraint where conname = 'posting_account_map_key_chk');
  _ownerless integer := (select count(*) from public.chart_of_accounts where tenant_id is null);
  _failed text[] := '{}';
begin
  raise notice 'ROLLBACK_CHECK key_table_absent=% guard_absent=% constraint_present=% ownerless=% (expected %)',
    _no_key_table, _no_guard, _check_back, _ownerless, _expected;

  if not _no_key_table then _failed := array_append(_failed, 'private.posting_key_account still exists'); end if;
  if not _no_guard     then _failed := array_append(_failed, 'trg_posting_key_guard still exists'); end if;
  if not _check_back   then _failed := array_append(_failed, 'posting_account_map_key_chk was not restored'); end if;
  if _ownerless <> _expected then _failed := array_append(_failed, format('ownerless=%s, expected %s', _ownerless, _expected)); end if;

  if array_length(_failed, 1) > 0 then
    raise exception 'ROLLBACK_CHECK_FAILED: %', array_to_string(_failed, ' · ') using errcode = 'P0001';
  end if;
  raise notice 'ROLLBACK_CHECK_PASS';
end $verify$;
