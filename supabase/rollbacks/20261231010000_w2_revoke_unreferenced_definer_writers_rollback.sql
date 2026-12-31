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
    execute format('revoke all on function %s from authenticated, anon, service_role', r.signature);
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

commit;
