-- تراجع W2-10 · يرجّع ops_check من اللقطة، ويشيل الدالة الجديدة، ويمسح سجل التشغيل
begin;
do $$
declare d text; ex boolean;
begin
  if to_regclass('private.w2_definition_snapshot') is null then
    raise exception 'W2-10 rollback: مفيش لقطة — مش هخمّن';
  end if;
  select definition, coalesce(existed, true) into d, ex
    from private.w2_definition_snapshot
   where run_tag = 'W2-10' and object_name = 'public.ops_check()';
  if d is null then raise exception 'W2-10 rollback: مفيش تعريف محفوظ لـops_check'; end if;
  execute d;
  raise notice 'W2-10 rollback: ops_check اترجع من اللقطة';
end $$;

do $$
begin
  if to_regprocedure('public.custom_roles_without_section_permissions()') is not null then
    drop function public.custom_roles_without_section_permissions();
    raise notice 'W2-10 rollback: الدالة اتشالت';
  end if;
end $$;

do $w2tag$
declare _tbl text;
  _tables text[] := array['private.w2_definition_snapshot','private.w2_acl_snapshot','private.w2_grant_snapshot',
                          'private.w2_object_snapshot','private.w2_policy_snapshot','private.w2_revoke_decisions'];
begin
  foreach _tbl in array _tables loop
    if to_regclass(_tbl) is null then continue; end if;
    execute format('delete from %s where run_tag = $1', _tbl) using 'W2-10';
  end loop;
  raise notice 'W2-10 rollback: سجل التشغيل اتشال — إعادة التطبيق ممكنة';
end $w2tag$;
commit;
