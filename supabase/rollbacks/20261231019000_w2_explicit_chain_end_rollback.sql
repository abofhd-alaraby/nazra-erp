-- تراجع W2-09 · يرجّع سياسة الإدخال من اللقطة ويشيل الشرط، ثم يمسح سجل التشغيل
begin;
do $$
declare r record;
begin
  if to_regclass('private.w2_policy_snapshot') is null then
    raise exception 'W2-09 rollback: مفيش لقطة سياسات — مش هخمّن';
  end if;
  for r in select * from private.w2_policy_snapshot where run_tag='W2-09' loop
    execute format('drop policy if exists %I on %I.%I', r.policyname, r.schemaname, r.tablename);
    if coalesce(r.existed,true) then
      execute format('create policy %I on %I.%I as %s for %s to %s %s %s',
        r.policyname, r.schemaname, r.tablename,
        case when r.permissive='RESTRICTIVE' then 'restrictive' else 'permissive' end,
        case r.cmd when 'ALL' then 'all' when 'SELECT' then 'select' when 'INSERT' then 'insert'
                   when 'UPDATE' then 'update' when 'DELETE' then 'delete' else 'all' end,
        array_to_string(r.roles, ', '),
        case when r.qual is not null then 'using ('||r.qual||')' else '' end,
        case when r.with_check is not null then 'with check ('||r.with_check||')' else '' end);
    end if;
  end loop;
end $$;
do $$
begin
  if to_regprocedure('private.w2_is_admin_equivalent_role(uuid, uuid)') is not null then
    drop function private.w2_is_admin_equivalent_role(uuid, uuid);
  end if;
end $$;
do $w2tag$
declare _tbl text;
  _tables text[] := array['private.w2_definition_snapshot','private.w2_acl_snapshot','private.w2_grant_snapshot',
                          'private.w2_object_snapshot','private.w2_policy_snapshot','private.w2_revoke_decisions'];
begin
  foreach _tbl in array _tables loop
    if to_regclass(_tbl) is null then continue; end if;
    execute format('delete from %s where run_tag = $1', _tbl) using 'W2-09';
  end loop;
  raise notice 'W2-09 rollback: سجل التشغيل اتشال — إعادة التطبيق ممكنة';
end $w2tag$;
commit;
