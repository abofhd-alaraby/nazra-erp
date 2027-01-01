-- ============================================================================
-- W2 · تقاعد يدوي لجداول لقطات الموجة ٢ (مراجعة #93، اعتراض ٤)
-- ----------------------------------------------------------------------------
-- مفيش استدعاء من سلسلة الترحيلات. التشغيل يدوي وبقرار صريح:
--   psql "$DB" -v ON_ERROR_STOP=1 -f scripts/w2-retire-snapshots.sql
-- الشرط: **مفيش أي سجل تشغيل قائم** في أي جدول من الستة. أي صف واحد = رفض،
-- لأن السجل القائم هو أساس التراجع. مفيش شرط تاريخ ومفيش اعتماد على الساعة.
-- ============================================================================
begin;

do $$
declare
  _tbl   text;
  _n     bigint;
  _found text := '';
  _tables text[] := array[
    'private.w2_definition_snapshot','private.w2_acl_snapshot','private.w2_grant_snapshot',
    'private.w2_object_snapshot','private.w2_policy_snapshot','private.w2_revoke_decisions'
  ];
begin
  foreach _tbl in array _tables loop
    if to_regclass(_tbl) is null then continue; end if;
    _found := _found || _tbl || ' ';
    execute format('select count(*) from %s', _tbl) into _n;
    if _n > 0 then
      raise exception 'W2_RETIRE_REFUSED: سجل تشغيل قائم في % (% صف) — التقاعد مرفوض. شيل السجل بالتراجعات الأول', _tbl, _n
        using errcode = '42501';
    end if;
  end loop;

  if _found = '' then
    raise notice 'W2 retirement: مفيش جداول لقطات موجودة — مفيش حاجة تتعمل';
    return;
  end if;

  execute 'drop table if exists ' || array_to_string(_tables, ', ');
  raise notice 'W2 retirement: الست جداول اتشالت يدويًا (مفيش سجل تشغيل قائم)';
end $$;

commit;
