-- ============================================================================
-- W2 · تقاعد جداول لقطات الموجة ٢
-- ----------------------------------------------------------------------------
-- الموعد: ٢٠٢٧-٠١-١٥ · المسؤول: مالك الموجة ٢ (فريق قاعدة البيانات)
-- الشرط: نافذة التراجع بتقفل بعد قبول الموجة على المنشورة + ١٤ يوم.
-- قبل الموعد: الملف بيتنفّذ كإشعار بس (مفيش حذف) — عشان الترتيب الزمني
-- للترحيلات ما يبقاش سبب في حذف لقطات لسه محتاجينها.
-- بعد الموعد: بيحذف الست جداول. مفيش كائن تاني بيشيلها.
-- ============================================================================
do $$
declare _missing text := ''; _tbl text;
begin
  if current_date < date '2027-01-15' then
    raise notice 'W2 retirement: النافذة مفتوحة لحد ٢٠٢٧-٠١-١٥ — مفيش حذف';
    return;
  end if;

  foreach _tbl in array array[
    'private.w2_definition_snapshot','private.w2_acl_snapshot','private.w2_grant_snapshot',
    'private.w2_object_snapshot','private.w2_policy_snapshot','private.w2_revoke_decisions'
  ] loop
    if to_regclass(_tbl) is null then _missing := _missing || _tbl || ' '; end if;
  end loop;
  if _missing <> '' then
    raise notice 'W2 retirement: كائنات مش موجودة أصلاً (اتشالت قبل كده): %', _missing;
  end if;

  execute 'drop table if exists private.w2_definition_snapshot, private.w2_acl_snapshot, private.w2_grant_snapshot, private.w2_object_snapshot, private.w2_policy_snapshot, private.w2_revoke_decisions';
  raise notice 'W2 retirement: الست جداول اتشالت (الموعد ٢٠٢٧-٠١-١٥)';
end $$;
