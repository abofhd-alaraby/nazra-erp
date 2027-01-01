-- تراجع W2-01 · مراجعة #93 اعتراض ٨: الرجوع بيرجّع **المنح السابقة بالظبط**
-- من اللقطة اللي الحزمة لقطتها قبل السحب، مش منح جديد لكل الدوال.
-- لو اللقطة مش موجودة (حزمة ما اشتغلتش) التراجع مابيعملش حاجة وبيقول كده.
begin;

do $$
declare
  r record;
  g record;
  _restored int := 0;
  _fns int := 0;
begin
  if to_regclass('private.w2_grant_snapshot') is null then
    raise notice 'W2-01 rollback: مفيش لقطة منح — مفيش حاجة تترجع';
    return;
  end if;

  for r in select distinct function_oid, signature from private.w2_grant_snapshot where run_tag = 'W2-01'
  loop
    _fns := _fns + 1;
    -- نشيل كل المنح اللي الحزمة ممكن تكون ضافتها
    execute format('revoke all on function %s from public, authenticated, anon, service_role', r.signature);
    for g in select grantee, privilege_type from private.w2_grant_snapshot
             where run_tag = 'W2-01' and function_oid = r.function_oid
    loop
      if g.grantee = 'PUBLIC' then
        execute format('grant %s on function %s to public', g.privilege_type, r.signature);
      elsif g.grantee = pg_get_userbyid((select proowner from pg_proc where oid = r.function_oid)) then
        null;  -- مالك الدالة، مش محتاج منح
      else
        execute format('grant %s on function %s to %I', g.privilege_type, r.signature, g.grantee);
      end if;
      _restored := _restored + 1;
    end loop;
  end loop;

  raise notice 'W2-01 rollback: % دالة · % منح اترجعت من اللقطة', _fns, _restored;
end $$;


-- (مراجعة #93، اعتراض ٢) إرجاع تعريف مشغّل سجل الحالة لو الحزمة حوّلته لـdefiner
do $$
declare d text;
begin
  if to_regclass('private.w2_definition_snapshot') is null then return; end if;
  select definition into d from private.w2_definition_snapshot
   where run_tag = 'W2-01' and object_name = 'private.state_log_trg()';
  if d is not null then
    execute d;
    raise notice 'W2-01 rollback: تعريف مشغّل سجل الحالة اترجع من اللقطة';
  end if;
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
  _tag text := 'W2-01';
begin
  foreach _tbl in array _tables loop
    if to_regclass(_tbl) is null then continue; end if;
    execute format('delete from %s where run_tag = $1', _tbl) using _tag;
  end loop;
  raise notice '% rollback: سجل التشغيل (%) اتشال — إعادة التطبيق ممكنة', _tag, _tag;
end $w2tag$;

commit;
