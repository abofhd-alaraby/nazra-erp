-- تراجع W2-02 · مراجعة #93 (الدورة الثانية) — اعتراض ٥ و٦:
--   (أ) بيرجّع **تعريف كل كائن** من اللقطة (٨ كائنات)، مش نسخة مكتوبة بخط اليد.
--   (ب) بيرجّع المنح **بالتوقيع الكامل** من اللقطة، وبيسحب أي منحة ضافتها الحزمة.
begin;

do $$
declare r record; _defs int := 0;
begin
  if to_regclass('private.w2_definition_snapshot') is null then
    raise exception 'W2-02 rollback: لقطة التعريف مش موجودة — مش هخمّن';
  end if;

  -- (أ) التعريفات الأصلية ترجع بأسمائها
  -- (مراجعة #93) الهدف اللي ما كانش موجود قبل الحزمة بيتشال؛ اللي كان موجود بيرجع تعريفه.
  for r in select definition, coalesce(existed, true) as existed, object_name
             from private.w2_definition_snapshot where run_tag = 'W2-02' order by object_name
  loop
    if r.existed then
      execute r.definition;
      _defs := _defs + 1;
    else
      execute format('drop function if exists public.%s', r.object_name);
    end if;
  end loop;

  -- (مفيش كائنات منقولة: الحل المعتمد بيحقن البوابة في الجسم نفسه)
  raise notice 'W2-02 rollback: % تعريف اترجع من اللقطة', _defs;
end $$;

-- (ب) المنح: سحب الإضافات ثم الرجوع من اللقطة بالتوقيع
do $$
declare r record; g record; _restored int := 0;
begin
  if to_regclass('private.w2_acl_snapshot') is null then
    raise notice 'W2-02 rollback: مفيش لقطة منح';
    return;
  end if;

  for r in select distinct signature from private.w2_acl_snapshot where run_tag = 'W2-02'
  loop
    execute format('revoke all on function %s from authenticated, anon, service_role', r.signature);
    for g in select grantee, privilege_type from private.w2_acl_snapshot
             where run_tag = 'W2-02' and signature = r.signature
    loop
      if g.grantee = 'PUBLIC' then
        execute format('grant %s on function %s to public', g.privilege_type, r.signature);
      elsif g.grantee = pg_get_userbyid((select proowner from pg_proc p
                                          where p.oid = to_regprocedure(r.signature))) then
        continue;
      else
        execute format('grant %s on function %s to %I', g.privilege_type, r.signature, g.grantee);
      end if;
      _restored := _restored + 1;
    end loop;
  end loop;
  raise notice 'W2-02 rollback: % منح اترجعت من اللقطة', _restored;
end $$;

-- إزالة مساعدات القاعدة الموحّدة — بتوقيعات صريحة، جوّه نفس المعاملة
do $$
declare _sig text;
begin
  -- (مراجعة #102) البوابة بتقيس **كائنات مخطط**، مش صفوف: أي دالة مساعدة
  -- الحزمة بتعملها لازم تتشال بالتراجع، وإلا تفضل في القاعدة بعد الرجوع.
  -- الاتنين دول كانوا ناقصين من القايمة، والبوابة لقطتهم كأثر غير متوقع.
  foreach _sig in array array[
    'private.w2_can_read_permission_data(uuid)',
    'private.w2_user_tenant(uuid)',
    'private.w2_can_read_tenant_permission_data()',
    'private.w2_share_tenant(uuid, uuid)',
    'private.w2_service_identity()'
  ] loop
    if to_regprocedure(_sig) is not null then
      execute format('drop function %s', _sig);
    end if;
  end loop;
end $$;


-- (مراجعة #93، اعتراض ٣) نهاية الرجوع = مفيش سجل تشغيل للحزمة دي في أي جدول لقطات.
-- من غير التنظيف ده، إعادة التطبيق بترفض (خط الأساس غير قابل للاستبدال).
do $w2tag$
declare
  _tbl text;
  _tables text[] := array[
    'private.w2_definition_snapshot','private.w2_acl_snapshot','private.w2_grant_snapshot',
    'private.w2_object_snapshot','private.w2_policy_snapshot','private.w2_revoke_decisions'
  ];
  _tag text := 'W2-02';
begin
  foreach _tbl in array _tables loop
    if to_regclass(_tbl) is null then continue; end if;
    execute format('delete from %s where run_tag = $1', _tbl) using _tag;
  end loop;
  raise notice '% rollback: سجل التشغيل (%) اتشال — إعادة التطبيق ممكنة', _tag, _tag;
end $w2tag$;

commit;
