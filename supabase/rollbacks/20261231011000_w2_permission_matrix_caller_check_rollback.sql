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
  for r in select definition from private.w2_definition_snapshot where run_tag = 'W2-02' order by object_name
  loop
    execute r.definition;
    _defs := _defs + 1;
  end loop;

  -- الأجسام المنقولة (_base) بتتشال بعد ما الأغلفة اتبدلت بالأصل
  for r in select p.oid::regprocedure::text as sig
           from pg_proc p join pg_namespace n on n.oid = p.pronamespace
           where n.nspname = 'public' and p.proname like '%\_base' escape '\'
  loop
    execute format('drop function if exists %s', r.sig);
  end loop;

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

commit;

-- إزالة مساعدات القاعدة الموحّدة (مش مشتركة مع أي حزمة تانية)
do $$
begin
  if exists (select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace
             where n.nspname='private' and p.proname='w2_can_read_permission_data') then
    drop function private.w2_can_read_permission_data(uuid);
  end if;
  if exists (select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace
             where n.nspname='private' and p.proname='w2_user_tenant') then
    drop function private.w2_user_tenant(uuid);
  end if;
  if exists (select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace
             where n.nspname='private' and p.proname='w2_can_read_tenant_permission_data') then
    drop function private.w2_can_read_tenant_permission_data();
  end if;
end $$;
