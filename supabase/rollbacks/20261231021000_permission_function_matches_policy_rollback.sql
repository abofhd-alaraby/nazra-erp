-- تراجع W2-11 · يرجّع تعريف الدالة من اللقطة ويمسح سجل التشغيل
begin;
do $$
declare d text;
begin
  if to_regclass('private.w2_definition_snapshot') is null then
    raise exception 'W2-11 rollback: مفيش لقطة — مش هخمّن';
  end if;
  select definition into d from private.w2_definition_snapshot
   where run_tag = 'W2-11' and object_name like 'effective_section_permission_full%';
  if d is null then raise exception 'W2-11 rollback: مفيش تعريف محفوظ'; end if;
  execute d;
  raise notice 'W2-11 rollback: التعريف اترجع من اللقطة';
end $$;
do $w2tag$
declare _tbl text;
  _tables text[] := array['private.w2_definition_snapshot','private.w2_acl_snapshot','private.w2_grant_snapshot',
                          'private.w2_object_snapshot','private.w2_policy_snapshot','private.w2_revoke_decisions'];
begin
  foreach _tbl in array _tables loop
    if to_regclass(_tbl) is null then continue; end if;
    execute format('delete from %s where run_tag = $1', _tbl) using 'W2-11';
  end loop;
  raise notice 'W2-11 rollback: سجل التشغيل اتشال';
end $w2tag$;
commit;
